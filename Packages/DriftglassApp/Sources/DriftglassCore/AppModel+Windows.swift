import Foundation
import LibraryKit

// Increment 9 in the model: «Перенести с Windows…» (scan, switches, transfer with progress and a
// stop, the result, «Поставить, как было на Windows» on a click), the download plan in batches
// (the console's calibration, the check after a copy), the progress of the plan per item, and
// «Подписки в Steam» / «Избранное в Steam».

/// The two pages of the owner's lists the Steam client is asked to show (`SteamAddresses`).
public enum SteamListPage: String, Sendable, CaseIterable {
    case subscriptions, favourites

    public var address: String {
        switch self {
        case .subscriptions: return SteamAddresses.subscriptionsPage
        case .favourites: return SteamAddresses.favouritesPage
        }
    }
}

/// A console line that was copied and whose ids the log has not answered for yet.
public struct PendingConsoleBatch: Sendable, Equatable {
    public var workshopIDs: [String]
    public var copiedAt: Date
}

extension AppModel {
    /// The log is read for the per-item progress over this many seconds back.
    public static let progressWindowSeconds: TimeInterval = 24 * 3600
    /// A copied line the log has not answered for within this time is no longer waited for.
    public static let batchCheckSeconds: TimeInterval = 30 * 60

    var progressSince: Date { library.environment.now().addingTimeInterval(-AppModel.progressWindowSeconds) }

    /// What the sheet draws.
    public var windowsView: WindowsTransferView {
        WindowsTransferView.make(windows, agentAnswers: snapshot != nil, mask: { LaunchFactsCollector.mask($0, identity: .current) })
    }

    func executeWindows(_ action: Action) async {
        switch action {
        case .windowsScan(let paths):
            await scanWindows(paths)
        case .windowsSetPart(let path, let on):
            await setWindowsPart(path: path, on: on)
        case .windowsTransfer:
            await runWindowsTransfer()
        case .windowsStop:
            stopWindowsTransfer()
        case .windowsApplySelection:
            await applyWindowsSelection()
        case .copyConsoleBatch:
            await copyConsoleBatch()
        case .resetConsoleCalibration:
            await resetConsoleCalibration()
        case .checkConsoleBatch:
            await checkPendingBatch()
            await reloadDownloadState()
        case .openSteamPage(let page):
            openSteamPage(page)
        default:
            break
        }
    }

    // MARK: - The scan

    func scanWindows(_ paths: [String]) async {
        let chosen = paths.filter { $0.hasPrefix("/") }
        guard !chosen.isEmpty, !windows.working, !windows.applying else { return }
        windows = WindowsTransferState()
        windows.paths = chosen
        await rescanWindows(report: true)
    }

    func setWindowsPart(path: String, on: Bool) async {
        guard !windows.working, windows.result == nil, windows.fullScan != nil, windows.parts.contains(where: { $0.path == path }) else { return }
        if on { windows.excluded.remove(path) } else { windows.excluded.insert(path) }
        await rescanWindows(report: false)
    }

    /// Scans what the switches leave in; the first scan of a choice is also the one the switches
    /// are made from.
    private func rescanWindows(report: Bool) async {
        windowsScanGeneration += 1
        let generation = windowsScanGeneration
        let paths = windows.effectivePaths
        windows.failure = nil
        guard !paths.isEmpty else {
            windows.scan = nil
            changed()
            return
        }
        windows.scanning = true
        changed()
        let result = await library.run { try $0.windowsScan(paths) }
        guard generation == windowsScanGeneration else { return }
        windows.scanning = false
        switch result {
        case .success(let scan):
            if windows.fullScan == nil { windows.fullScan = scan }
            windows.scan = scan
            if report {
                if scan.foundAnything { say(Text.windowsScanned(scan)) } else { fail(Text.windowsNothingFound) }
            } else {
                changed()
            }
        case .failure(let failure):
            windows.scan = nil
            windows.failure = Text.windowsScanFailed(Text.failure(failure))
            fail(windows.failure ?? "")
        }
    }

    // MARK: - The transfer

    func runWindowsTransfer() async {
        guard !windows.working, !windows.scanning, windows.result == nil, windows.scan?.foundAnything == true else { return }
        let paths = windows.effectivePaths
        guard !paths.isEmpty else { return }
        let flag = CancelFlag()
        windowsCancel = flag
        windows.working = true
        windows.stopRequested = false
        windows.failure = nil
        windows.progress = nil
        windows.lastProgress = nil
        windows.progressSteps = 0
        windows.applied = nil
        busyCount += 1
        importRunning = true
        beginFileWork()
        let token = beginProgress(Text.windowsStarting)
        say(Text.windowsStarting)
        let result = await library.run { service in
            try service.windowsImport(paths, progress: { step in
                // In the order the transfer reports them.
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.windowsProgressed(step, token: token) }
                }
            }, cancel: flag)
        }
        // Progress queued before the end is drawn first.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        windowsCancel = nil
        endProgress(token)
        importRunning = false
        endFileWork()
        busyCount -= 1
        windows.working = false
        windows.progress = nil
        await reloadLibrary(report: false)
        await reloadWanted()
        switch result {
        case .success(let done):
            windows.result = done
            let summary = LibraryPresentation.windowsMessage(done)
            if summary.isError { fail(summary.text) } else { say(summary.text) }
            // Titles, sizes and pictures of the subscriptions that are not here, for the plan.
            if wanted.needingMetadata > 0 || wanted.needingPreviews > 0 { await refreshMetadata(announce: false, prefix: summary) }
        case .failure(let failure):
            windows.failure = Text.windowsTransferFailed(Text.failure(failure))
            fail(windows.failure ?? "")
        }
    }

    func windowsProgressed(_ step: WindowsTransferProgress, token: Int) {
        guard windows.working else { return }
        windows.progress = step
        windows.lastProgress = step
        windows.progressSteps += 1
        updateProgress(token, text: Text.windowsProgress(step), done: step.done, total: max(step.total, step.done))
    }

    /// «Остановить»: the transfer ends after the item it is copying.
    func stopWindowsTransfer() {
        guard windows.working, let flag = windowsCancel else { return }
        flag.raise()
        windows.stopRequested = true
        say(Text.windowsStopping)
    }

    // MARK: - «Поставить, как было на Windows»

    func applyWindowsSelection() async {
        guard let result = windows.result, !windows.applying, !windows.working else { return }
        windows.applying = true
        windows.applied = nil
        changed()
        await refresh(includeJob: false)
        guard let snapshot, !snapshot.displays.isEmpty else {
            windows.applying = false
            windows.applied = Text.windowsApplyNeedsAgent
            windows.appliedIsError = true
            fail(Text.windowsApplyNeedsAgent)
            return
        }
        await loadWallpaperChoices()
        let plan = WindowsSelectionPlan.make(result, displays: snapshot.displays, currentLayout: snapshot.layout, canLayout: snapshot.can("layout"),
                                             canPlaylist: snapshot.can("playlist"), playlists: playlists, present: Set(wallpaperChoices.map(\.id)))
        var parts: [String] = []
        var failed = false
        if plan.steps.isEmpty {
            failed = true
            parts.append(Text.windowsApplyNothing)
        } else {
            if let layout = plan.layout {
                await setLayout(layout)
                if let message, message.isError {
                    failed = true
                    parts.append(message.text)
                }
            }
            for step in plan.steps {
                switch step.target {
                case .item(let key): await execute(.apply(itemID: key, display: step.display))
                case .playlist(let name): await execute(.assignPlaylist(name, display: step.display))
                }
                if let message { parts.append(message.text) }
                // A warning (a playlist with wallpapers that are not downloaded yet) is no failure:
                // what counts is whether the displays show it now.
                if !inForce(step) { failed = true }
            }
        }
        parts += plan.notes
        windows.applying = false
        windows.applied = parts.joined(separator: " ")
        windows.appliedIsError = failed
        if failed { fail(windows.applied ?? "") } else { say(windows.applied ?? "") }
    }

    /// The agent's last state shows the step: its playlist, or the wallpaper's folder, on the
    /// display (on every display for `nil`).
    func inForce(_ step: WindowsSelectionPlan.Step) -> Bool {
        let shown = displays.filter { step.display == nil || $0.id == step.display }
        guard !shown.isEmpty else { return false }
        switch step.target {
        case .playlist(let name):
            return shown.allSatisfy { display in display.playlist.map { PlaylistInfo.nameKey($0.name) == PlaylistInfo.nameKey(name) } ?? false }
        case .item(let key):
            guard let folder = wallpaperChoices.first(where: { $0.id == key })?.folderPath else { return false }
            return shown.allSatisfy { $0.wallpaper?.source == folder }
        }
    }

    // MARK: - The download plan in batches

    /// The calibration of the console and the progress per item, read again.
    func reloadDownloadState() async {
        let since = progressSince
        guard case .success(let read) = await library.run({ service -> DownloadState in
            DownloadState(calibration: try service.consoleCalibration(), progress: try service.downloadProgress(since: since))
        }) else { return }
        if read.calibration != calibration || read.progress != downloadReport {
            calibration = read.calibration
            downloadReport = read.progress
            changed()
        }
    }

    /// «Скопировать пачку»: the next line of the plan with as many commands as the calibration allows.
    func copyConsoleBatch() async {
        let since = progressSince
        let result = await library.run { try $0.nextConsoleBatch(since: since) }
        switch result {
        case .success(let batch):
            calibration = batch.calibration
            guard !batch.isEmpty else {
                fail(Text.noBatchToCopy(wanted, inProgress: batch.inProgress, notFitting: batch.notFitting))
                return
            }
            guard let copyText, copyText(batch.line) else {
                fail(Text.copyFailed)
                return
            }
            // A line of one command says nothing about the console; it is not waited for.
            pendingBatch = batch.workshopIDs.count > 1 ? PendingConsoleBatch(workshopIDs: batch.workshopIDs, copiedAt: library.environment.now()) : nil
            say(Text.copiedBatch(batch))
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    /// After a copy: does the log show the line's commands asked for? Decides the calibration when
    /// it can; otherwise waits for the next look (up to `batchCheckSeconds`).
    func checkPendingBatch() async {
        guard let pending = pendingBatch else { return }
        if library.environment.now().timeIntervalSince(pending.copiedAt) > AppModel.batchCheckSeconds {
            pendingBatch = nil
            changed()
            return
        }
        let result = await library.run { try $0.checkConsoleBatch(workshopIDs: pending.workshopIDs, copiedAt: pending.copiedAt) }
        guard case .success(let check) = result else { return }
        let changedCalibration = check.calibration != calibration
        calibration = check.calibration
        switch check.outcome {
        case .batches, .single:
            if pendingBatch == pending { pendingBatch = nil }
            say(Text.batchFound(check))
        case .nothingYet, .inconclusive, .noLog:
            if changedCalibration { changed() }
        }
    }

    func resetConsoleCalibration() async {
        let result = await library.run { try $0.resetConsoleCalibration() }
        switch result {
        case .success(let reset):
            calibration = reset
            pendingBatch = nil
            say(Text.calibrationReset)
        case .failure(let failure):
            fail(Text.failure(failure))
        }
    }

    // MARK: - «Подписки в Steam», «Избранное в Steam»

    /// Asks the Steam client to show the owner's subscriptions or favourites of Wallpaper Engine.
    /// Only on his click, only these addresses (`SteamAddresses.isAllowed`).
    func openSteamPage(_ page: SteamListPage) {
        guard SteamAddresses.isAllowed(page.address), let address = URL(string: page.address), let openAddress else {
            fail(Text.steamListNotOpened)
            return
        }
        if openAddress(address) { say(Text.steamListPageOpened(page)) } else { fail(Text.steamListNotOpened) }
    }
}

struct DownloadState: Sendable {
    var calibration: ConsoleCalibration
    var progress: DownloadProgressReport
}

extension LibraryPresentation {
    /// What a transfer did, in one message.
    public static func windowsMessage(_ result: WindowsImportResult) -> Summary {
        let failed = result.skipped.filter { $0.code == .failed }.count
        let notFitting = result.skipped.filter { $0.code == .doesNotFit }.count
        return Summary(text: Text.windowsDone(result, failed: failed, notFitting: notFitting), isError: !result.isComplete)
    }
}

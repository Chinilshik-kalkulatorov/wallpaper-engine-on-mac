import Foundation
import LibraryKit

// Increment 11, round 1, stage A (the skeleton) with the amendment of 2026-12-02: the window is
// seen and used as Wallpaper Engine. The grid acts on one display, a click on an installed tile
// shows it at once, «ОК» keeps what was chosen and «Отмена» puts back what the displays showed
// when the window opened, the wallpapers are started by the application itself, and the Steam
// client (which downloads) is followed in a status bar.

/// What a wallpaper without a saved choice gets for its sound. Rule 8 of the increment 11
/// contract: it plays, at volume 50, as on Windows (it was silent from increment 3 to 10). The
/// agent's own default stays silent at full volume, so the window names both in every `set`.
public struct SoundDefault: Equatable, Sendable {
    /// The sound is on.
    public var on: Bool
    /// The loudness, 0 to 1.
    public var volume: Double

    public init(on: Bool, volume: Double) {
        self.on = on
        self.volume = min(max(volume, OptionValues.volumeRange.lowerBound), OptionValues.volumeRange.upperBound)
    }

    /// Rule 8: sound on at volume 50.
    public static let wallpaperEngine = SoundDefault(on: true, volume: 0.5)
    /// The default of increments 3 to 10, which is also the agent's own: silent, full volume.
    /// For tests and the self-test, whose wallpapers must never be heard on this Mac.
    public static let silent = SoundDefault(on: false, volume: OptionValues.agentDefaultVolume)

    /// The loudness a request has to name; nil when it is the agent's own default.
    var requestVolume: Double? { abs(volume - OptionValues.agentDefaultVolume) < 0.0005 ? nil : volume }
}

/// How the last `set` of a wallpaper ended.
struct ApplyOutcome: Equatable, Sendable {
    var item: String
    var applied: Bool
    /// The serial of the message the `set` left.
    var serial: Int
}

extension AppModel {
    func executeSkeleton(_ action: Action) async {
        switch action {
        case .cancelChanges:
            await cancelChanges()
        case .acceptChanges:
            await acceptChanges()
        case .setTargetDisplay(let display):
            await setTargetDisplay(display)
        case .restartSteam:
            await runSteamRestart(withPanel: false)
        case .setOpenSteamPageOnSubscribe(let on):
            windowState.openSteamPageOnSubscribe = on
            saveWindowState()
            changed()
        default:
            break
        }
    }

    func saveWindowState() {
        guard !frozenForRemoval else { return }
        windowState.save(to: paths.windowState)
    }

    // MARK: - The display the grid acts on

    /// How a display is remembered between runs: its UUID, or its number for an agent that
    /// reports none.
    static func monitorKey(_ display: DisplayInfo) -> String {
        display.uuid ?? "id:\(display.id)"
    }

    /// What `browser.lastselectedmonitor` holds for «Все мониторы».
    static let allMonitorsKey = "all"

    /// The display every action of the grid goes to; nil is "every display". With one display (or
    /// none known) there is nothing to choose and nil is what is sent. With several it is the one
    /// the owner chose last, also in an earlier run, while it is connected; else the main display.
    public var targetDisplay: UInt32? {
        let shown = displays
        guard shown.count > 1 else { return nil }
        if let targetChoice, shown.contains(where: { $0.id == targetChoice }) { return targetChoice }
        if let saved = windowState.lastSelectedMonitor {
            if saved == AppModel.allMonitorsKey { return nil }
            if let display = shown.first(where: { AppModel.monitorKey($0) == saved }) { return display.id }
        }
        return (shown.first { $0.isMain == true } ?? shown[0]).id
    }

    /// «Монитор N», the header of the grid; nil with fewer than two displays (nothing is shown then).
    public var targetHeader: String? {
        let shown = displays
        guard shown.count > 1 else { return nil }
        guard let target = targetDisplay, let index = shown.firstIndex(where: { $0.id == target }) else { return Text.targetHeaderAll }
        return Text.targetHeader(number: index + 1, name: DisplayPresentation.name(shown[index]))
    }

    /// The words of the header before the pop-up of the displays: «Монитор N · Выбрать монитор»
    /// (the contract's), or «Все мониторы · Выбрать монитор»; nil with fewer than two displays.
    public var targetHeaderWords: String? {
        let shown = displays
        guard shown.count > 1 else { return nil }
        guard let target = targetDisplay, let index = shown.firstIndex(where: { $0.id == target }) else { return Text.targetHeaderWords(number: nil) }
        return Text.targetHeaderWords(number: index + 1)
    }

    private func setTargetDisplay(_ display: UInt32?) async {
        if let display {
            guard let known = displays.first(where: { $0.id == display }) else {
                fail(Text.targetDisplayGone)
                return
            }
            targetChoice = display
            windowState.lastSelectedMonitor = AppModel.monitorKey(known)
        } else {
            targetChoice = nil
            windowState.lastSelectedMonitor = AppModel.allMonitorsKey
        }
        changed()
        guard !frozenForRemoval else { return }
        // Kept where Wallpaper Engine keeps it: `browser.lastselectedmonitor` of the library.
        let value = windowState.lastSelectedMonitor
        if case .failure(let failure) = await library.run({ try $0.setBrowserValue(WindowState.monitorKey, value) }) {
            fail(Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// Reads the display the grid acted on last from the library (`browser.lastselectedmonitor`).
    /// A choice that a build of round 1 left in `window-state.json` is moved into the library once.
    func loadTargetDisplay() async {
        guard !frozenForRemoval else { return }
        let fromFile = windowState.monitorFromFile
        let result = await library.run { service -> String? in
            if let stored = try service.browserValue(WindowState.monitorKey) { return stored }
            if let fromFile { try service.setBrowserValue(WindowState.monitorKey, fromFile) }
            return fromFile
        }
        guard case .success(let stored) = result else { return }
        if windowState.monitorFromFile != nil {
            windowState.monitorFromFile = nil
            saveWindowState()
        }
        // A choice made while the library was being read stands.
        guard targetChoice == nil, stored != windowState.lastSelectedMonitor else { return }
        windowState.lastSelectedMonitor = stored
        changed()
    }

    // MARK: - The wallpapers are not running

    /// The one banner of the window about the engine: «Обои не запущены: <причина>» with
    /// «Запустить». nil while the wallpapers run or the first look has not answered yet.
    public struct EngineBanner: Equatable, Sendable {
        public var text: String
        public var canStart: Bool
    }

    public var engineBanner: EngineBanner? {
        guard agent == .notRunning else { return nil }
        var reason = engineFailure ?? Text.engineNoAnswer
        if engineFailure == nil, let job = jobStatus, job.loaded, !job.running { reason = Text.engineJobNotRunning }
        return EngineBanner(text: Text.engineBanner(reason), canStart: !isBusy)
    }

    // MARK: - A click on a tile

    /// True when every display the target names shows this wallpaper already (and no playlist).
    func alreadyShows(_ item: LibraryEntry, target: UInt32?) -> Bool {
        guard let folder = item.folderPath else { return false }
        let wanted = target.map { id in displays.filter { $0.id == id } } ?? displays
        // Round 2: a display that plays its own playlist and shows this wallpaper out of it shows it too.
        return !wanted.isEmpty && wanted.allSatisfy { $0.wallpaper?.source == folder && ($0.playlist == nil || $0.playsStrip) }
    }

    /// A click on a tile of «Установлено», and the arrow keys: a wallpaper that is here and can
    /// play is shown on the target display at once. While a `set` is under way only the tile
    /// clicked last is sent next; a wallpaper that shows there already is not set again.
    /// A tile without files, and a program for Windows, are only selected (the window does that).
    public func tileClicked(_ itemID: String) {
        guard !frozenForRemoval, !sessionEnding, let item = items.first(where: { $0.id == itemID }), item.isPresent,
              Text.kindNotPlayable(item.kind, title: item.title) == nil else { return }
        pendingClick = itemID
        guard !clickLoopRunning else { return }
        clickLoopRunning = true
        let task = Task { [weak self] in
            guard let self else { return }
            while let next = self.pendingClick {
                self.pendingClick = nil
                if let item = self.items.first(where: { $0.id == next }), self.alreadyShows(item, target: self.targetDisplay) { continue }
                await self.execute(.apply(itemID: next, display: self.targetDisplay))
            }
            self.clickLoopRunning = false
            self.clickTask = nil
        }
        clickTask = task
        pending.append(task)
    }

    /// True while a click on a tile is being carried out or waits behind the one before it.
    public var clicksUnsettled: Bool { clickLoopRunning }

    /// Returns when the clicks on tiles have all been carried out: the `set` under way has
    /// answered and the tile clicked last (if another was waiting) has been sent and has answered.
    public func settleClicks() async {
        while clickLoopRunning, let task = clickTask { await task.value }
    }

    /// A double click on a tile whose files are here, in either grid: the wallpaper is shown on
    /// the target display, and `done` hears whether it shows now (the window closes then). The
    /// single click that every double click begins with has sent the `set` already: this waits
    /// for it and sends nothing again. A `set` that just failed for this wallpaper is not tried a
    /// second time either; its message stands.
    @discardableResult
    public func activateTile(_ itemID: String, then done: @escaping @MainActor (Bool) -> Void) -> Task<Void, Never> {
        guard !frozenForRemoval, !sessionEnding else {
            done(false)
            return Task {}
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.settleClicks()
            var item = self.items.first { $0.id == itemID } ?? self.wallpaperChoices.first { $0.id == itemID }
            if item == nil {
                // The grid of «Установлено» follows its filter; a tile of «Мастерская» may be outside it.
                await self.loadWallpaperChoices()
                item = self.wallpaperChoices.first { $0.id == itemID }
            }
            let target = self.targetDisplay
            if let item, item.isPresent, self.alreadyShows(item, target: target) {
                done(true)
                return
            }
            if let last = self.applyOutcome, last.item == itemID, !last.applied, last.serial == self.message?.serial, self.message?.isError == true {
                done(false)
                return
            }
            await self.execute(.apply(itemID: itemID, display: target))
            done(self.applyOutcome?.item == itemID && self.applyOutcome?.applied == true)
        }
        pending.append(task)
        return task
    }

    // MARK: - «ОК» and «Отмена»

    /// Asks the agent to keep what every display shows now. Called when the window opens, and
    /// once more when the wallpapers were started from the banner; an agent without the
    /// capability is not asked.
    public func takeSnapshot() async {
        // The window opens now (or the wallpapers were just started from its banner): what shows
        // at this moment is what «Отмена» goes back to, so nothing counts as changed yet. From
        // now on the first status that answers takes the snapshot (`refresh`), when the
        // wallpapers were still starting at this moment.
        snapshotWanted = true
        if !snapshotTaken {
            changedSinceOpen = false
            snapshotLost = false
        }
        await takeSnapshotIfDue()
    }

    /// Takes the snapshot when the window wants one, none is held, the wallpapers answer with the
    /// capability, and this window has not changed what a display shows yet.
    func takeSnapshotIfDue() async {
        guard snapshotWanted, !snapshotTaken, !snapshotTaking, !changedSinceOpen, !sessionEnding, !frozenForRemoval,
              snapshot?.can("snapshot") == true else { return }
        snapshotTaking = true
        defer { snapshotTaking = false }
        guard case .success(let reply) = await send(.snapshot(.take), timeout: 15) else { return }
        if let state = reply.state { agent = .running(state) }
        if reply.ok {
            snapshotTaken = true
            snapshotLost = false
            changed()
        }
    }

    /// Why «Отмена» cannot put anything back; nil when it can.
    public var cancelBlocked: String? {
        guard let snapshot else { return Text.cancelNeedsEngine }
        guard snapshot.can("snapshot") else { return Text.cancelNotSupported }
        if snapshotTaken { return nil }
        // Started anew since the window opened; or never asked in time (the wallpapers answered
        // only after something had been chosen here already); or simply not answered yet.
        if snapshotLost { return Text.cancelNothingTaken }
        return changedSinceOpen ? Text.cancelNotTaken : Text.cancelNotYetTaken
    }

    /// «Отмена»: a click that still waits is dropped, the `set` under way is awaited (the agent
    /// carries requests out in the order they arrive, and a `set` sent after the restore would
    /// win), then the agent puts back what every display showed when the window opened.
    private func cancelChanges() async {
        sessionEnding = true
        defer { sessionEnding = false }
        pendingClick = nil
        await settleClicks()
        guard cancelBlocked == nil else { return }
        switch await request(.snapshot(.restore)) {
        case .success(let reply):
            if let state = reply.state { agent = .running(state) }
            if reply.ok {
                // Back at what the window opened with: a later «Отмена» goes back to the same.
                changedSinceOpen = false
                say(Text.changesCancelled)
            } else if reply.code == "no-snapshot" {
                // The agent started anew since the window opened: it shows what was saved last.
                snapshotTaken = false
                snapshotLost = true
                say(Text.cancelNothingTaken)
            } else {
                fail(refusalText(reply))
            }
        case .failure(let error):
            if error.meansNotRunning { agent = .notRunning }
            fail(error.description)
        }
    }

    /// «ОК», the red button and Steam's «ЗАКРЫТЬ»: the tile clicked last is shown first (a click
    /// that waits behind a `set` is sent and answered), then the snapshot is let go.
    private func acceptChanges() async {
        sessionEnding = true
        defer { sessionEnding = false }
        await settleClicks()
        // The window lets go: no status takes a snapshot by itself until a window asks again
        // (`takeSnapshot`, which the window calls when its close was held back and it stays open).
        snapshotWanted = false
        guard snapshotTaken, snapshot?.can("snapshot") == true else { return }
        snapshotTaken = false
        _ = await send(.snapshot(.drop), timeout: 3)
    }

    // MARK: - Files that are about to go

    /// Takes the wallpapers in these folders off every display that shows one of them: their
    /// files are about to be deleted. Returns how many displays were cleared and the folders a
    /// display still shows (the agent refused, or did not answer in time): files are never
    /// deleted under a wallpaper that is playing.
    func takeOffDisplays(folders: Set<String>) async -> (stopped: Int, stillShowing: Set<String>) {
        var stopped = 0
        var stillShowing = Set<String>()
        guard !folders.isEmpty else { return (0, []) }
        for display in displays {
            guard let source = display.wallpaper?.source, folders.contains(source) else { continue }
            changedSinceOpen = true
            switch await send(.stop(display: display.id), timeout: 15) {
            case .success(let reply):
                if let state = reply.state { agent = .running(state) }
                if reply.ok {
                    stopped += 1
                } else if reply.state == nil || reply.state?.displays.first(where: { $0.id == display.id })?.wallpaper?.source == source {
                    // Refused, and the display still shows it (or the agent does not say what it shows).
                    stillShowing.insert(source)
                }
            case .failure(let error):
                // No agent, no wallpaper: nothing is playing these files.
                if error.meansNotRunning { agent = .notRunning } else { stillShowing.insert(source) }
            }
        }
        return (stopped, stillShowing)
    }

    /// The keys of the wallpapers of the library that a display shows now, or is about to show
    /// (a `set` under way, a click that waits). The look at the Steam client deletes no copy of these.
    func keysOnDisplays() -> Set<String> {
        var folders = Set(displays.compactMap { $0.wallpaper?.source })
        var keys = Set<String>()
        for id in [applyingItemID, pendingClick].compactMap({ $0 }) { keys.insert(id) }
        guard !folders.isEmpty else { return keys }
        for entry in items + wallpaperChoices {
            guard let folder = entry.folderPath, folders.contains(folder) else { continue }
            keys.insert(entry.id)
            folders.remove(folder)
        }
        // A folder of the library that neither list holds (the grid follows its filter): `items/<key>`.
        let root = library.environment.libraryRoot.appendingPathComponent("items", isDirectory: true).path + "/"
        for folder in folders where folder.hasPrefix(root) {
            let key = String(folder.dropFirst(root.count))
            if !key.isEmpty, !key.contains("/") { keys.insert(key) }
        }
        return keys
    }

    // MARK: - The Steam client

    /// Takes what a look at the client found. True when anything of it differs from the look before.
    func noteClient(_ look: ClientLook?) -> Bool {
        guard let look else { return false }
        let pruned = pruneOneClick(jobs: look.jobs)
        let differs = look != client || look.jobs != downloadJobs || pruned
        client = look
        downloadJobs = look.jobs
        return differs
    }

    /// What follows from a look: an item that arrived and was asked for with a display is shown
    /// there when it is still the selected tile; what Steam did to the list is said once.
    func followClient(_ look: ClientLook) async {
        if !look.unsubscribedInSteam.isEmpty { say(Text.unsubscribedInSteamNote(look.unsubscribedInSteam.map { title(forKey: $0) ?? $0 })) }
        if !look.removedCopies.isEmpty { say(Text.unsubscribedCopiesRemoved(look.removedCopies.count)) }
        // His «Отписаться», confirmed by Steam while a display showed the wallpaper: the look left
        // the copy alone. It goes now, once the display has let go of it.
        if !look.heldOnDisplay.isEmpty { await removeHeldCopies(look.heldOnDisplay, alreadyRemoved: look.removedCopies.count) }
        for job in look.arrived {
            guard let where_ = job.applyDisplay else { continue }
            let id = job.workshopID
            // Applied only while it is still what he has selected, in either grid.
            guard workshop.selection == [id] || settingsItemID == id else { continue }
            // The grid's own list follows its filter; the apply also looks among every wallpaper.
            if !items.contains(where: { $0.id == id && $0.isPresent }) { await loadWallpaperChoices() }
            await execute(.apply(itemID: id, display: where_ == AppModel.allMonitorsKey ? nil : UInt32(where_)))
        }
        await refreshWorkshopMarks()
    }

    /// Copies the look at the Steam client kept because a display showed them: the displays are
    /// cleared (as «Отписаться» itself does) and the copies removed. A copy whose display the
    /// agent does not clear stays, marked «отписано в Steam», and that is said.
    private func removeHeldCopies(_ ids: [String], alreadyRemoved: Int) async {
        var folders: [String: String] = [:]
        if case .success(let found) = await library.run({ service -> [String: String] in
            var result: [String: String] = [:]
            for id in ids { if let folder = try service.entry(key: id)?.folderPath { result[id] = folder } }
            return result
        }) { folders = found }
        beginFileWork()
        let cleared = await takeOffDisplays(folders: Set(folders.values))
        let kept = ids.filter { id in folders[id].map(cleared.stillShowing.contains) == true }
        let going = ids.filter { !kept.contains($0) && folders[$0] != nil }
        var removed = 0
        if !going.isEmpty, case .success(let removals) = await library.run({ $0.remove(keys: going) }) {
            removed = removals.filter(\.deletedFiles).count
        }
        endFileWork()
        await reloadLibrary(report: false)
        if !kept.isEmpty {
            fail(Text.unsubscribedCopyKeptOnDisplay(kept.map { title(forKey: $0) ?? $0 }))
        } else if removed + alreadyRemoved > 0 {
            say(Text.unsubscribedCopiesRemoved(removed + alreadyRemoved))
        }
    }

    /// The row as it stands: the agent's last run of the helper, or the window's own run when
    /// that is newer (after «Перезапустить Steam» the agent may not have looked again yet).
    public var steamRow: SteamRowStatus? {
        let reported = snapshot?.steamRow
        guard let own = ownRowReport else { return reported }
        if let reported, let ran = reported.lastRunAt, ran > own.at.timeIntervalSince1970 { return reported }
        return SteamRowStatus(installed: own.report.installed, patched: own.report.patched, steamRunning: own.report.steamRunning,
                              lastRunAt: own.at.timeIntervalSince1970, lastResult: own.report.result.rawValue, lastDetail: own.report.detail,
                              launcher: own.report.launcher.rawValue, changeNumber: own.report.changeNumber)
    }

    /// The line at the bottom of the window.
    public var steamBar: SteamBar {
        SteamBar.make(row: steamRow, client: client?.state, jobs: presentedJobs, restart: steamRestart, helperAvailable: steamRowHelper != nil)
    }

    /// The lines of «Настройки → Общее» about the row.
    public var steamRowLines: [String] {
        Text.steamRowLines(row: steamRow, client: client?.state)
    }

    /// «Перезапустить Steam»: `steam://exit` on this click, wait until the client has ended (at
    /// most a minute), the helper's `patch`, then the client is started again. Without the helper
    /// nothing is asked of Steam at all.
    ///
    /// 1.1.1: the same flow runs for the panel of a reset row (`withPanel`). Then the panel shows
    /// its steps, a client still there after 60 s gets «Закрыть Steam» (his click only) instead of
    /// the end of the flow, «already» from the helper (the keeper got there first) counts as done,
    /// and the result is read back from the helper's `status` before Steam is started.
    func runSteamRestart(withPanel: Bool) async {
        guard steamRestart == nil else { return }
        if withPanel {
            guard rowPanel != nil else { return }
            rowPanel?.stage = .running
            rowPanel?.note = nil
            rowPanel?.result = nil
            rowPanel?.resultIsError = false
            rowRestartCancelled = false
        }
        guard let helper = steamRowHelper else {
            endRestart(withPanel: withPanel, failedStep: RowResetPanel.quitStep, Text.steamRowHelperMissing)
            return
        }
        guard let openAddress, let exit = URL(string: SteamClientAddresses.exit) else {
            endRestart(withPanel: withPanel, failedStep: RowResetPanel.quitStep, Text.steamExitNotOpened)
            return
        }
        busyCount += 1
        defer {
            busyCount -= 1
            steamRestart = nil
            changed()
            releaseQuitHeldForRestart()
        }
        let isRunning = library.environment.steamIsRunning
        // 1.1.1 touch-up: the «Terminating» this restart causes must not stop the wallpapers.
        let support = paths.supportDirectory
        SteamRowAttach.beginRestart(in: support)
        defer { SteamRowAttach.endRestart(in: support) }
        steamRestart = .quitting
        setRowStep(RowResetPanel.quitStep, .active, withPanel)
        changed()
        if await Task.detached(operation: { isRunning() }).value {
            guard openAddress(exit) else {
                endRestart(withPanel: withPanel, failedStep: RowResetPanel.quitStep, Text.steamExitNotOpened)
                return
            }
            var deadline = Date().addingTimeInterval(steamExitTimeout)
            var watchingAfterCancel = false
            while await Task.detached(operation: { isRunning() }).value {
                if withPanel {
                    if rowRestartCancelled, !watchingAfterCancel {
                        // His «Отмена» (offered only with «Закрыть Steam»): Steam was already asked
                        // to quit on this click and may still close. The panel stops offering and
                        // watches once more as long: a client that ends now is followed by the
                        // patch and Steam started again, as in 1.0.0.
                        watchingAfterCancel = true
                        deadline = Date().addingTimeInterval(steamExitTimeout)
                        rowPanel?.offersCloseSteam = false
                        rowPanel?.note = Text.rowResetCancelWatching(seconds: Int(steamExitTimeout))
                        changed()
                    } else if watchingAfterCancel {
                        if Date() >= deadline {
                            // The client outlasted that too: nothing was touched, Steam still runs.
                            endRestart(withPanel: withPanel, failedStep: RowResetPanel.quitStep, Text.rowResetCancelled)
                            return
                        }
                    } else if Date() >= deadline, rowPanel?.offersCloseSteam == false {
                        // The panel offers «Закрыть Steam»; only his click asks the client to close.
                        rowPanel?.offersCloseSteam = true
                        rowPanel?.note = Text.rowResetNotQuit(seconds: Int(steamExitTimeout))
                        changed()
                    }
                } else if Date() >= deadline {
                    fail(Text.steamDidNotQuit(seconds: Int(steamExitTimeout)))
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(max(0.01, steamExitPoll) * 1_000_000_000))
            }
        }
        if withPanel {
            rowPanel?.offersCloseSteam = false
            rowPanel?.note = nil
        }
        setRowStep(RowResetPanel.quitStep, .done, withPanel)
        setRowStep(RowResetPanel.patchStep, .active, withPanel)
        steamRestart = .patching
        changed()
        let outcome = await Task.detached { helper.run(.patch) }.value
        var problem: String?
        var patchedBy: SteamRowReport.Result?
        switch outcome {
        case .report(let report):
            ownRowReport = OwnRowReport(report: report, at: Date())
            switch report.result {
            // `already`: the keeper (or the agent) patched between the client's end and this run.
            case .ok, .already, .patched, .unpatched: patchedBy = report.result
            default: problem = Text.steamRowResult(report.result.rawValue, detail: report.detail)
            }
        case .unreadable(let why):
            problem = Text.steamRowHelperUnreadable(why)
        }
        // The panel's result is read back from the helper's `status`, before the client starts
        // again (a started client may take Valve's record anew; the patch of the newest change holds).
        var readBack: SteamRowReport?
        if withPanel, problem == nil {
            switch await Task.detached(operation: { helper.run(.status) }).value {
            case .report(let report):
                ownRowReport = OwnRowReport(report: report, at: Date())
                readBack = report
                if !(report.installed && report.patched) { problem = Text.rowResetStatusDisagrees(report) }
            case .unreadable(let why):
                problem = Text.rowResetStatusUnreadable(Text.steamRowHelperUnreadable(why))
            }
        }
        setRowStep(RowResetPanel.patchStep, problem == nil ? .done : .failed, withPanel)
        // Steam was quit on this click: it is started again whatever the helper said.
        steamRestart = .starting
        setRowStep(RowResetPanel.startStep, .active, withPanel)
        changed()
        let started = startSteam?() ?? false
        setRowStep(RowResetPanel.startStep, started ? .done : .failed, withPanel)
        if lookAfterRestart { await steamLook(.statusOnly, quiet: true) }
        if withPanel {
            var parts: [String] = []
            if let problem {
                parts.append(Text.steamRestartPatchFailed(problem))
            } else {
                parts.append(Text.rowResetDone(change: readBack?.changeNumber, keeperFirst: patchedBy == .already))
            }
            parts.append(started ? Text.rowResetSteamStarting : Text.steamNotStarted)
            finishRowPanel(parts.joined(separator: " "), isError: problem != nil || !started)
            return
        }
        if let problem {
            fail([Text.steamRestartPatchFailed(problem), started ? Text.steamStarted : Text.steamNotStarted].joined(separator: " "))
        } else if started {
            say(Text.steamRestartDone)
        } else {
            fail(Text.steamRestartDone + " " + Text.steamNotStarted)
        }
    }

    /// The restart has ended: a quit that was held for it (`answerQuit`, `.afterSteamRestart`) goes
    /// on. With the panel open it goes on when the panel closes (the panel then ends as one of a
    /// process started for it: by itself after a restart that went well, at «Закрыть» otherwise).
    func releaseQuitHeldForRestart() {
        guard quitHeldForRestart else { return }
        quitHeldForRestart = false
        if rowPanel != nil {
            rowPanel?.standalone = true
            quitAfterRowPanel = true
            changed()
            return
        }
        onQuitReady?()
    }

    /// His «ЗАПУСТИТЬ» (the reopen event) or `--show` while a quit is held for the restart: he wants
    /// the window, so the held quit is dropped.
    public func withdrawQuitHeldForRestart() {
        quitHeldForRestart = false
        quitAfterRowPanel = false
    }

    /// A step of the panel's restart; nothing without the panel.
    private func setRowStep(_ index: Int, _ state: RowResetPanel.StepState, _ withPanel: Bool) {
        guard withPanel, rowPanel != nil, index < (rowPanel?.steps.count ?? 0) else { return }
        rowPanel?.steps[index].state = state
    }

    /// The restart stops before the record was touched: said in the window and, with the panel, as
    /// its result with the step that failed.
    private func endRestart(withPanel: Bool, failedStep: Int, _ text: String) {
        guard withPanel else {
            fail(text)
            return
        }
        setRowStep(failedStep, .failed, true)
        finishRowPanel(text, isError: true)
    }

    // MARK: - «Отписаться» from either grid

    /// The question «Отписаться» asks first: which presets of the library build on the wallpaper,
    /// that our copy goes, and for a file Steam no longer serves that it cannot be downloaded
    /// again.
    public struct UnsubscribeQuestion: Equatable, Sendable {
        public var title: String
        public var text: String
        public var button: String
    }

    public func unsubscribeQuestion(id: String) async -> UnsubscribeQuestion {
        var dependents: [String] = []
        if case .success(let found) = await library.run({ try $0.dependents(of: id) }) { dependents = found }
        var entry = items.first { $0.id == id } ?? wallpaperChoices.first { $0.id == id }
        // Not in the grid's list (another page, a playlist): the library's own record.
        if entry == nil, case .success(let found?) = await library.run({ try $0.entry(key: id) }) { entry = found }
        let shownTitle = entry?.title ?? workshop.tile(id)?.item.title ?? title(forKey: id) ?? id
        let hasCopy = entry?.isPresent ?? workshop.tile(id)?.mark.installed ?? false
        return UnsubscribeQuestion(title: Text.unsubscribeTitle(DisplayText.clean(shownTitle)),
                                   text: Text.unsubscribeText(dependents: dependents, hasCopy: hasCopy, gone: entry?.notPublic ?? false,
                                                              rowInstalled: client?.state.row.installed ?? false),
                                   button: Text.unsubscribeButton)
    }
}

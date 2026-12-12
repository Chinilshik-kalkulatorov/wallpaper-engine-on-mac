import Foundation
import LibraryKit

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract", rule 1): «Подписаться» and «Отписаться»
// in one click, through the owner's own signed-in Steam client: LibraryKit's `driftglass-steamugc`
// helper loads the client's Steamworks library under app 431960 and calls SubscribeItem or
// UnsubscribeItem. When it cannot be used (Steam not running, the library missing, untrusted or
// without the interface, a build that is not installed), «Подписаться» opens the file's page in
// Steam as 1.0.0 did, and the message says why.
//
// The library's own records do not change their meaning: a subscription made here stays
// `pending-subscribe` until the client lists the id (LibraryKit's sync confirms it), so a look at
// the client that does not list it yet never takes it for «отписано в Steam». What the window
// shows meanwhile comes from the helper: subscribed, queued, downloading with the share the
// client states.

/// What the client says about a file it fetches after a one-click subscription.
public struct WorkshopDownloadProgress: Sendable, Equatable {
    public var state: SteamUGCItemState?
    public var downloaded: Int64?
    public var total: Int64?

    public init(state: SteamUGCItemState? = nil, downloaded: Int64? = nil, total: Int64? = nil) {
        self.state = state
        self.downloaded = downloaded
        self.total = total
    }

    public init(_ result: SteamUGCResult) {
        self.init(state: result.state, downloaded: result.bytesDownloaded, total: result.bytesTotal)
    }

    /// The share downloaded, when the client states both numbers.
    public var fraction: Double? {
        guard let downloaded, let total, total > 0, downloaded >= 0 else { return nil }
        return min(1, Double(downloaded) / Double(total))
    }

    /// The client has the files and fetches nothing more.
    public var settled: Bool { state?.isSettled ?? false }

    /// The words on the tile.
    public var text: String? {
        if settled { return Text.oneClickDownloaded }
        if let fraction, state?.downloading == true || (fraction > 0 && fraction < 1) {
            return Text.oneClickDownloading(percent: Int((fraction * 100).rounded(.down)))
        }
        if state?.pending == true { return Text.oneClickQueued }
        if state?.downloading == true { return Text.oneClickDownloadingNoShare }
        return Text.oneClickSubscribed
    }
}

/// «Подписаться на оба?»: a preset needs a wallpaper the library has neither as files nor as a
/// subscription.
public struct PresetBaseQuestion: Sendable, Equatable {
    public var preset: String
    public var base: String
    public var baseTitle: String
    public var baseSize: Int64?

    public var title: String { Text.presetBothTitle }
    public var text: String { Text.presetBothText(baseTitle, size: baseSize) }
    public var button: String { Text.presetBothButton }
}

extension AppModel {
    /// The question to ask before a one-click «Подписаться» of a preset, or nil when there is none
    /// to ask: the file is no preset, its base is known to the library already, or the one-click
    /// way is not offered (Steam's own page asks about required items itself).
    public func presetBaseQuestion(for id: String) async -> PresetBaseQuestion? {
        guard steamUGC != nil, let tile = knownBrowseItems.first(where: { $0.workshopID == id }) ?? workshop.tile(id)?.item else { return nil }
        var required: WorkshopRequiredItem?
        let details = workshop.detailsID == id ? workshop.details?.details : nil
        guard details?.isPreset == true || tile.tags.contains("Preset") else { return nil }
        if let first = details?.requiredItems.first {
            required = first
        } else {
            let catalog = library.catalog
            required = try? await catalog.presetBase(id: id)
        }
        guard let required, let base = WorkshopID.normalize(required.workshopID), base != id else { return nil }
        if case .success(let marks) = await library.run({ try $0.workshopMarks(ids: [base]) }), let mark = marks[base] {
            if mark.installed { return nil }
            switch mark.subscription {
            case .subscribed?, .pendingSubscribe?: return nil
            default: break
            }
        }
        let size = knownBrowseItems.first { $0.workshopID == base }?.fileSize
        let title = DisplayText.clean(required.title)
        return PresetBaseQuestion(preset: id, base: base, baseTitle: title.isEmpty ? Text.untitledWorkshopItem(base) : title, baseSize: size)
    }

    enum OneClickOutcome: Equatable {
        /// Done here, successfully or not; the message is said.
        case handled
        /// Nothing to ask Steam (the library has the files, or he is still subscribed).
        case notNeeded
        /// Steam's page is used instead, for this reason.
        case fallback(String)
    }

    /// The one-click way for ids the library now waits for.
    ///
    /// An id he unsubscribed from earlier whose drop the client has not shown yet
    /// (`keptAfterUnsubscribe`: the library turned it back into `subscribed`) is asked of Steam as
    /// well: after a one-click «Отписаться» Steam no longer holds it, and after one on Steam's page
    /// nobody knows whether he clicked there. Subscribing what is subscribed already is harmless.
    func oneClickSubscribe(_ ids: [String], jobs: [DownloadJob], keptAfterUnsubscribe: [String]) async -> OneClickOutcome {
        guard let steamUGC else { return .fallback(Text.oneClickNotOffered) }
        // What the library holds already needs no call, unless he had unsubscribed from it.
        let here = Set(jobs.filter { $0.state == .done }.map(\.workshopID))
        let kept = Set(keptAfterUnsubscribe)
        let wanted = ids.filter { !here.contains($0) || kept.contains($0) }
        guard !wanted.isEmpty else { return .notNeeded }
        busyCount += 1
        changed()
        let results = await steamUGC.subscribe(wanted)
        busyCount -= 1
        if let first = results.first, first.fallsBackToSteamPage {
            changed()
            return .fallback(first.russianText)
        }
        var subscribed: [String] = []
        var refused: [(id: String, text: String)] = []
        var late: [String] = []
        for (id, result) in zip(wanted, results) {
            switch result.result {
            case .ok:
                subscribed.append(id)
                oneClickUnsubscribed.remove(id)
                if !here.contains(id) {
                    workshopProgress[id] = WorkshopDownloadProgress(result)
                    noteOneClickSubscription(id)
                }
            case .timeout:
                late.append(id)
            default:
                refused.append((id, result.russianText))
            }
        }
        // A refusal drops the wait that was only asked for here (it was never a subscription). One
        // he had unsubscribed from goes back to waiting for the client to drop it, as before.
        for entry in refused {
            if kept.contains(entry.id) {
                _ = await library.run { try $0.store().requestUnsubscribe(workshopID: entry.id) }
            } else {
                _ = await library.run { try $0.cancelDownload(id: entry.id) }
            }
        }
        await reloadLibrary(report: false)
        await refreshJobs()
        applyWorkshopProgress()
        await refreshWorkshopMarks()
        let name = { (id: String) -> String in
            DisplayText.clean(self.knownBrowseItems.first { $0.workshopID == id }?.title ?? self.title(forKey: id) ?? id)
        }
        var lines: [String] = []
        if !subscribed.isEmpty { lines.append(Text.oneClickSubscribedMessage(subscribed.map(name))) }
        if !late.isEmpty { lines.append(Text.oneClickLate(late.map(name))) }
        for entry in refused { lines.append(Text.oneClickRefused(name(entry.id), why: entry.text)) }
        let text = lines.joined(separator: " ")
        if refused.isEmpty, late.isEmpty { say(text) } else { fail(text) }
        // The client's progress for the first file (one helper at a time: each run of it shows
        // Wallpaper Engine as running in Steam).
        if let first = subscribed.first(where: { !here.contains($0) && !(workshopProgress[$0]?.settled ?? false) }) { followDownload(first) }
        return .handled
    }

    /// Follows what the client does with one file (a helper run with `--follow`) until it has it,
    /// the window closes, or 30 minutes pass.
    func followDownload(_ id: String) {
        guard let steamUGC, workshopFollowTasks[id] == nil else { return }
        let task = Task { [weak self] in
            let (stream, continuation) = AsyncStream<WorkshopDownloadProgress>.makeStream()
            let run = Task { () -> SteamUGCResult in
                let last = await steamUGC.follow(id) { line in continuation.yield(WorkshopDownloadProgress(line)) }
                continuation.finish()
                return last
            }
            await withTaskCancellationHandler {
                for await progress in stream { self?.noteProgress(id, progress) }
            } onCancel: {
                run.cancel()
            }
            let last = await run.value
            guard let self else { return }
            // Ended from here (the window closes, «Отписаться», «Отменить загрузку»): whoever ended
            // it has set the tile already.
            guard !Task.isCancelled else { return }
            if last.result == .ok, last.state?.isSettled == true {
                self.noteProgress(id, WorkshopDownloadProgress(last))
            } else if let shown = self.workshopProgress[id], !shown.settled {
                // The follow ended before the client had the file (its time ran out, the helper
                // failed, Steam quit): a share from then would stand still, so only the state the
                // client last named stays, without numbers.
                self.noteProgress(id, WorkshopDownloadProgress(state: last.state ?? shown.state))
            }
            self.workshopFollowTasks[id] = nil
            // The files are there: the regular look at the client imports them.
            if self.workshopProgress[id]?.settled == true { await self.refreshJobs() }
        }
        workshopFollowTasks[id] = task
    }

    /// Ends every follow (the window closes): the helper's standard input closes and its Steam
    /// session ends.
    public func endDownloadFollows() {
        for task in workshopFollowTasks.values { task.cancel() }
        workshopFollowTasks = [:]
    }

    func noteProgress(_ id: String, _ progress: WorkshopDownloadProgress) {
        guard workshopProgress[id] != progress else { return }
        workshopProgress[id] = progress
        applyWorkshopProgress()
        changed()
    }

    /// Puts the client's progress on the tiles that show its files.
    func applyWorkshopProgress() {
        for index in workshop.tiles.indices {
            let id = workshop.tiles[index].id
            // Once the library has the files, the tile says nothing more about the download.
            let installed = workshop.tiles[index].mark.installed
            let progress = installed ? nil : workshopProgress[id]
            if workshop.tiles[index].progress != progress { workshop.tiles[index].progress = progress }
            let oneClick = !installed && isOneClickSubscription(id)
            if workshop.tiles[index].oneClick != oneClick { workshop.tiles[index].oneClick = oneClick }
        }
        // «Рекомендации» shows the same files.
        let oneClick = Set(windowState.oneClickSubscribed)
        if explore.progress != workshopProgress { explore.progress = workshopProgress }
        if explore.oneClick != oneClick { explore.oneClick = oneClick }
    }

    /// The one-click «Отписаться»: true when the client took it (the library then waits for the
    /// client to drop the id, as after a click on Steam's own button), false with the reason when
    /// Steam's page has to be used instead, or nil when it was refused (nothing changes).
    func oneClickUnsubscribe(_ id: String) async -> (done: Bool, fallback: String?) {
        guard let steamUGC else { return (false, Text.oneClickNotOffered) }
        let result = await steamUGC.unsubscribe([id]).first ?? SteamUGCResult(result: .failed, id: id)
        if result.fallsBackToSteamPage { return (false, result.russianText) }
        guard result.result == .ok else {
            fail(Text.oneClickUnsubscribeRefused(result.russianText))
            return (false, nil)
        }
        workshopProgress[id] = nil
        workshopFollowTasks[id]?.cancel()
        workshopFollowTasks[id] = nil
        forgetOneClickSubscription(id)
        oneClickUnsubscribed.insert(id)
        return (true, nil)
    }

    /// «Отменить загрузку» of a file subscribed in one click: the subscription is ended in Steam
    /// the same way (no question: nothing of his is here yet), then the library stops waiting.
    /// When the helper cannot be used, the library stops waiting, the subscription in Steam stays,
    /// and its page opens so that he can end it there. A refusal changes nothing.
    func oneClickCancelDownload(_ id: String) async {
        guard let steamUGC else { return }
        busyCount += 1
        changed()
        let result = await steamUGC.unsubscribe([id]).first ?? SteamUGCResult(result: .failed, id: id)
        busyCount -= 1
        if !result.fallsBackToSteamPage, result.result != .ok {
            changed()
            fail(Text.oneClickCancelRefused(result.russianText))
            return
        }
        workshopFollowTasks[id]?.cancel()
        workshopFollowTasks[id] = nil
        workshopProgress[id] = nil
        forgetOneClickSubscription(id)
        let cancelled = await library.run { try $0.cancelDownload(id: id) }
        await reloadLibrary(report: false)
        await refreshJobs()
        applyWorkshopProgress()
        await refreshWorkshopMarks()
        if case .failure(let failure) = cancelled {
            fail(Text.failure(failure))
            return
        }
        if result.fallsBackToSteamPage {
            let opened = openSteamItemPage(id)
            fail(Text.oneClickCancelKeptInSteam(why: result.russianText, opened: opened))
        } else {
            say(Text.oneClickCancelled)
        }
    }

    // MARK: - The files subscribed in one click

    /// Subscribed here in one click, and the library still waits for the file.
    public func isOneClickSubscription(_ id: String) -> Bool {
        windowState.oneClickSubscribed.contains(id)
    }

    func noteOneClickSubscription(_ id: String) {
        guard !windowState.oneClickSubscribed.contains(id) else { return }
        windowState.oneClickSubscribed = WindowState.cleanIDs(windowState.oneClickSubscribed + [id])
        saveWindowState()
    }

    func forgetOneClickSubscription(_ id: String) {
        guard windowState.oneClickSubscribed.contains(id) else { return }
        windowState.oneClickSubscribed.removeAll { $0 == id }
        saveWindowState()
    }

    /// Keeps only the one-click ids the library still waits for (`jobs`: the active rows of
    /// `downloads`, as read just now). True when the list changed.
    @discardableResult
    func pruneOneClick(jobs: [DownloadJob]) -> Bool {
        let waited = Set(jobs.filter(\.isActive).map(\.workshopID))
        let kept = windowState.oneClickSubscribed.filter { waited.contains($0) }
        guard kept != windowState.oneClickSubscribed else { return false }
        windowState.oneClickSubscribed = kept
        saveWindowState()
        applyWorkshopProgress()
        return true
    }
}

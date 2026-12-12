import Foundation

// Playlists: the library keeps them (LibraryKit schema 5), the agent plays them by itself
// (capability `playlist`). The application resolves a playlist into what `set-playlist` takes:
// the folder of every downloaded wallpaper inside the library, what is saved for it, and its item
// key as `key`. A playlist that plays on a display is handed over again whenever it changes or the
// saved settings of one of its wallpapers change.

extension PlaylistOptions {
    /// Why the agent would not take these settings, in the owner's language; nil when it would.
    public var problem: String? {
        if !PlaylistOptions.intervalRange.contains(intervalSeconds) { return Text.playlistBadInterval }
        if !(transitionSeconds.isFinite && PlaylistOptions.transitionRange.contains(transitionSeconds)) { return Text.playlistBadTransitionSeconds }
        if times.contains(where: { PlaylistOptions.normalizedTime($0) == nil }) { return Text.playlistBadTimes }
        if mode == .daily, times.isEmpty { return Text.playlistDailyNeedsTimes }
        return nil
    }

    /// "7:05" and "07:05" as "07:05"; nil for anything that is not a time of the day.
    public static func normalizedTime(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// Times of the day out of what a person types: "8:00, 20:30" or "08:00 20:30". nil when a
    /// part is not a time; the result is in the order of the clock, each time once.
    public static func parseTimes(_ text: String) -> [String]? {
        var result: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0.isNewline }) {
            guard let time = normalizedTime(String(part)) else { return nil }
            if !result.contains(time) { result.append(time) }
        }
        return result.sorted()
    }
}

extension AppModel {
    // MARK: - What the window shows

    public func playlist(named name: String) -> PlaylistInfo? { playlists.first { $0.isNamed(name) } }

    /// The playlist of the library a display plays, when it is one of the library.
    public func libraryPlaylist(of display: DisplayInfo) -> PlaylistInfo? {
        display.playlist.flatMap { playlist(named: $0.name) }
    }

    /// The displays that play this playlist now.
    public func displaysPlaying(playlist name: String) -> [DisplayInfo] {
        displays.filter { $0.playlist.map { PlaylistInfo.nameKey($0.name) == PlaylistInfo.nameKey(name) } == true }
    }

    /// The title of the wallpaper with this item key, for the failures of a playlist.
    public func title(forKey key: String) -> String? {
        if let item = items.first(where: { $0.id == key }) { return item.title }
        for playlist in playlists {
            if let item = playlist.items.first(where: { $0.key == key }) { return item.title }
        }
        return nil
    }

    /// 1.1.1 touch-up: «Включить «X» на мониторе» of the place pop-up: on the display the strip is for.
    public func playPlaylistOnTarget(_ name: String) {
        perform(.assignPlaylist(name, display: stripTarget?.display))
    }

    /// The names of the playlists that hold every one of these wallpapers.
    public func playlistsHoldingAll(_ keys: [String]) -> Set<String> {
        guard !keys.isEmpty else { return [] }
        return Set(playlists.filter { playlist in keys.allSatisfy { playlist.contains($0) } }.map(\.name))
    }

    /// Why a playlist cannot be handed to the agent now; nil when it can.
    public var playlistBlocked: String? {
        guard let snapshot else { return Text.playlistNeedsAgent }
        return snapshot.can("playlist") ? nil : Text.playlistNotInAgent
    }

    // MARK: - Actions

    func executePlaylist(_ action: Action) async {
        switch action {
        case .createPlaylist(let name, let keys):
            // Review fix (1.1.1 touch-up): a ticked wallpaper removed meanwhile is left out, the
            // others still go in.
            await changePlaylists(success: { Text.playlistCreated(name, added: $0) }) { service in
                try service.createPlaylist(name, keys: keys.filter { (try? service.entry(key: $0)) != nil })
            }
        case .createPlaylistFromCollection(let name, let collection):
            await changePlaylists(success: { Text.playlistCreated(name, added: $0) }) { try $0.createPlaylist(name, fromCollection: collection) }
        case .renamePlaylist(let old, let new):
            await changePlaylists(success: { _ in Text.playlistRenamed(old, new) }) {
                try $0.renamePlaylist(old, to: new)
                return 0
            } beforeReload: { [weak self] in
                // The place follows its playlist (1.1.1 touch-up), once the rename was made
                // (review fix: a refused name keeps the place shown).
                guard let self, let current = self.filter.place.playlistName, PlaylistInfo.nameKey(current) == PlaylistInfo.nameKey(old) else { return }
                self.filter.place = .playlist(new.trimmingCharacters(in: .whitespacesAndNewlines))
            } afterwards: { [weak self] in
                // The displays that play it still report the old name: they get it under the new one.
                let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.renamedPlaylists[PlaylistInfo.nameKey(old)] = clean
                self?.playlistsToResend.insert(clean)
            }
        case .deletePlaylist(let name):
            let playing = displaysPlaying(playlist: name).count
            await changePlaylists(success: { _ in Text.playlistDeleted(name, stillPlaying: playing) }) {
                try $0.deletePlaylist(name)
                return 0
            }
        case .addToPlaylist(let name, let keys):
            await changePlaylists(success: { Text.playlistAdded(name, added: $0, asked: keys.count) }) { service in
                try service.addToPlaylist(name, keys: keys.filter { (try? service.entry(key: $0)) != nil })
            }
        case .removeFromPlaylist(let name, let keys):
            await changePlaylists(success: { Text.playlistRemoved(name, removed: $0) }) { try $0.removeFromPlaylist(name, keys: keys) }
        case .movePlaylistItem(let name, let key, let index):
            let title = playlist(named: name)?.items.first { $0.key == key }?.title ?? key
            await changePlaylists(success: { Text.playlistMoved(title, place: $0 + 1) }) { try $0.movePlaylistItem(name, key: key, to: index) }
        case .setPlaylistOptions(let name, let options):
            if let problem = options.problem {
                fail(Text.playlistFailed(problem))
                // The controls go back to what is saved.
                changed()
                return
            }
            await changePlaylists(success: { _ in Text.playlistOptionsSaved(name) }) {
                _ = try $0.updatePlaylist(name, options: options)
                return 0
            }
        case .assignPlaylist(let name, let display):
            await assignPlaylist(name, display: display)
        case .playlistNext(let display):
            await stepPlaylist(.next(display: display), display: display, success: Text.donePlaylistNext)
        case .playlistPrevious(let display):
            await stepPlaylist(.previous(display: display), display: display, success: Text.donePlaylistPrevious)
        default:
            break
        }
    }

    private func changePlaylists(success: @escaping (Int) -> String, _ work: @escaping @Sendable (LibraryService) throws -> Int,
                                 beforeReload: (() -> Void)? = nil, afterwards: (() -> Void)? = nil) async {
        let result = await library.run(work)
        // What follows the change only when it was made, before the library is read again (the
        // place of a renamed playlist, 1.1.1 touch-up).
        if case .success = result { beforeReload?() }
        await reloadLibrary(report: false)
        // After the library was read again, not before: the regular look hands over what is due
        // every two seconds, and a rename recorded before `playlists` knows the new name was
        // taken by a look that found no playlist of that name, and lost.
        if case .success = result { afterwards?() }
        switch result {
        case .success(let count): say(success(count))
        case .failure(let failure): fail(Text.playlistFailed(Text.failure(failure)))
        }
    }

    // MARK: - Handing a playlist to the agent

    /// The `set-playlist` request for a resolved playlist. Options and engines travel only to an
    /// agent that lists the capability.
    /// `legacyOnly` leaves out Wallpaper Engine's options (the second try after an agent
    /// refused a name it does not know).
    func playlistRequest(_ resolved: ResolvedPlaylist, legacyOnly: Bool = false) -> PlaylistRequest {
        let state = snapshot
        let items = resolved.items.compactMap { subject -> PlaylistRequest.Item? in
            guard let folder = subject.folderPath else { return nil }
            let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
            return PlaylistRequest.Item(key: subject.key, path: folder, muted: plan.muted, properties: plan.properties, allowNetwork: plan.allowNetwork,
                                        options: plan.optionValues(for: state, legacyOnly: legacyOnly), engine: plan.engineName(for: state))
        }
        return PlaylistRequest(name: resolved.name, items: items, options: resolved.options)
    }

    enum PlaylistSend {
        case sent(Result<AgentReply, AgentClientError>, ResolvedPlaylist)
        /// None of its wallpapers is downloaded: nothing was sent.
        case nothingToPlay(ResolvedPlaylist)
        case failed(String)
    }

    /// Resolves a playlist of the library and sends it for one display, or for all (`display` nil).
    func sendPlaylist(_ name: String, display: UInt32?) async -> PlaylistSend {
        let resolved: ResolvedPlaylist
        switch await library.run({ try $0.resolvePlaylist(name) }) {
        case .success(let found): resolved = found
        case .failure(let failure): return .failed(Text.failure(failure))
        }
        let playlist = playlistRequest(resolved)
        guard !playlist.items.isEmpty else { return .nothingToPlay(resolved) }
        guard let change = try? AgentRequest.setPlaylist(playlist, display: display) else {
            return .failed(Text.requestNotEncodable("set-playlist"))
        }
        let result = await request(change)
        // An agent that refuses Wallpaper Engine's options by name: once more without them.
        if Self.refusedUnknownOption(result), let older = try? AgentRequest.setPlaylist(playlistRequest(resolved, legacyOnly: true), display: display) {
            return .sent(await request(older), resolved)
        }
        return .sent(result, resolved)
    }

    private func assignPlaylist(_ name: String, display: UInt32?) async {
        // The freshest state, and what it says about the sound of the items: a display that plays
        // this playlist already gets its copy replaced by what the library holds.
        await followBeforeHandover()
        if let blocked = playlistBlocked {
            fail(snapshot == nil ? Text.agentNotRunningError : blocked)
            return
        }
        switch await sendPlaylist(name, display: display) {
        case .sent(let result, let resolved):
            var text = Text.playlistAssigned(resolved.name, displayName(display), count: resolved.items.count,
                                             notDownloaded: resolved.notDownloaded, overLimit: resolved.overLimit)
            if resolved.notPlayable > 0 { text += " " + Text.playlistSkippedWindows(resolved.notPlayable) }
            // A program for Windows that was left out is what is meant to happen and needs
            // nothing from the owner: the message says it, and is no warning for that.
            if conclude(result, success: text, successIsWarning: resolved.notDownloaded > 0 || resolved.overLimit > 0) {
                // What the agent has now is what the library holds.
                playlistsToResend = playlistsToResend.filter { PlaylistInfo.nameKey($0) != PlaylistInfo.nameKey(resolved.name) }
            }
        case .nothingToPlay(let resolved):
            fail(Text.playlistNothingToPlay(resolved.name, notDownloaded: resolved.notDownloaded, windowsPrograms: resolved.notPlayable))
        case .failed(let text):
            fail(Text.playlistFailed(text))
        }
    }

    private func stepPlaylist(_ change: AgentRequest, display: UInt32?, success: String) async {
        await refreshAgentState()
        if let blocked = playlistBlocked {
            fail(snapshot == nil ? Text.agentNotRunningError : blocked)
            return
        }
        let playing = displays.filter { $0.playlist != nil && (display == nil || $0.id == display) }
        guard !playing.isEmpty else {
            fail(Text.playlistNoneOnDisplay)
            return
        }
        _ = conclude(await request(change), success: success)
    }

    // MARK: - Keeping the agent's copy up to date

    /// Called when the library was read again: a playlist whose wallpapers, order or settings
    /// differ from the reading before is due for the displays that play it. (A wallpaper of a
    /// playlist that was downloaded or deleted changes it too.)
    func notePlaylistChanges(from old: [PlaylistInfo], to new: [PlaylistInfo]) {
        guard libraryLoaded else { return }
        for playlist in new {
            if let before = old.first(where: { $0.isNamed(playlist.name) }), before != playlist { playlistsToResend.insert(playlist.name) }
        }
    }

    /// The saved settings of a wallpaper changed: every playlist that holds it is due.
    func markPlaylists(holding key: String) {
        for playlist in playlists where playlist.contains(key) { playlistsToResend.insert(playlist.name) }
        // Round 2: and the playlist of every display that holds it.
        for display in stripsHolding(key) { stripsToResend.insert(display) }
        // The agent's menu holds the settings of the wallpapers shown last and of the saved playlists.
        scheduleCatalogue()
    }

    /// Hands every playlist that is due to the displays that play it, and says so after what the
    /// action itself said. The agent keeps what is showing when its key is still in the list, so
    /// nothing starts over for this.
    ///
    /// `serial` is the serial of the message that stood before the action: when the action said
    /// nothing itself (a regular look at the Steam folders that imported a wallpaper of a
    /// playlist), the note stands alone instead of after an old message.
    ///
    /// A playlist that only one display is due for, because its copy holds the sound of before
    /// (`soundHandovers`), goes to that display without a word; only a failure is said.
    func flushPlaylistResends(since serial: Int?) async {
        guard !playlistsToResend.isEmpty || !renamedPlaylists.isEmpty || !soundHandovers.isEmpty else { return }
        // While no agent answers, what is due stays due: the agent that answers next may play
        // the copy it saved, and gets the playlist as the library holds it now (the regular look
        // at the agent ends here too).
        guard snapshot != nil else { return }
        // The handover replaces the agent's copy of every item with what the library holds, so
        // the library first takes what the owner changed in the agent's menu since the last look.
        await followBeforeHandover()
        guard let state = snapshot else { return }
        let due = Set(playlistsToResend.map(PlaylistInfo.nameKey))
        let renamed = renamedPlaylists
        let single = soundHandovers.mapValues { Set($0.map(PlaylistInfo.nameKey)) }
        playlistsToResend = []
        renamedPlaylists = [:]
        soundHandovers = [:]
        guard state.can("playlist") else { return }
        var sent = 0
        var problems: [String] = []
        for display in state.displays {
            // A display that plays its own playlist (the strip of round 2) is not given a saved
            // playlist of the same name: `flushStripResends` keeps its copy up to date.
            guard let status = display.playlist, !display.playsStrip else { continue }
            // The playlist of the library this display plays: by its name, or by the name it had.
            let reported = PlaylistInfo.nameKey(status.name)
            let name = renamed[reported] ?? status.name
            let forAll = due.contains(PlaylistInfo.nameKey(name))
            // Due for this display alone: nothing changed that the owner would be told about.
            let quiet = !forAll && single[display.id]?.contains(PlaylistInfo.nameKey(name)) == true
            guard forAll || quiet else { continue }
            guard let known = playlist(named: name) else {
                // A renamed playlist the reading of the library in `playlists` does not know yet
                // (a newer reading is under way): it stays due for the look after that reading.
                if let new = renamed[reported], reloadGeneration != playlistsReading {
                    renamedPlaylists[reported] = new
                    playlistsToResend.insert(new)
                }
                continue
            }
            switch await sendPlaylist(known.name, display: display.id) {
            case .sent(.success(let reply), _):
                if let newState = reply.state { agent = .running(newState) }
                if reply.ok {
                    if !quiet { sent += 1 }
                } else {
                    problems.append(Text.playlistResendFailed(known.name, DisplayPresentation.name(display), refusalText(reply)))
                }
            case .sent(.failure(let error), _):
                if error.meansNotRunning {
                    // The agent went away in between: still due for the one that answers next.
                    agent = .notRunning
                    if quiet { soundHandovers[display.id, default: []].insert(known.name) } else { playlistsToResend.insert(known.name) }
                }
                problems.append(Text.playlistResendFailed(known.name, DisplayPresentation.name(display), error.description))
            case .nothingToPlay(let resolved):
                problems.append(Text.playlistResendNothing(resolved.name, DisplayPresentation.name(display)))
            case .failed(let text):
                problems.append(Text.playlistResendFailed(known.name, DisplayPresentation.name(display), text))
            }
        }
        guard sent > 0 || !problems.isEmpty else { return }
        var parts: [String] = []
        let own = message.flatMap { $0.serial != serial && !$0.text.isEmpty ? $0 : nil }
        if let own { parts.append(own.text) }
        if sent > 0 { parts.append(Text.playlistResent(displays: sent)) }
        parts += problems
        if problems.isEmpty, own?.isError != true { say(parts.joined(separator: " ")) } else { fail(parts.joined(separator: " ")) }
    }
}

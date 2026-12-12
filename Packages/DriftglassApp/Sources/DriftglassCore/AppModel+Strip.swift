import Foundation
import LibraryKit

// Increment 11, round 2: the playlist strip of the bottom bar. It belongs to the target display:
// the library keeps one playlist per display (LibraryKit schema 8, `PlaylistRef.display`), with
// entries that may repeat a wallpaper, and every change is sent to the agent at once
// (`set-playlist` for that display). A new playlist starts with Wallpaper Engine's settings
// (timer, 60 minutes, random, fade of 1.5 s). The saved playlists («Загрузить», «Сохранить») are
// copies: a display never plays a saved playlist itself.
//
// What the agent is given: every entry that has files and can be shown on a Mac, each under its
// own key (`PlaylistKey`), so that the status names the entry that shows. In the mode «День
// недели» the entries are laid out over the seven days the way Wallpaper Engine shares the week
// (`PlaylistSettings.weekdaySpans`), one item per day, because the agent gives every item one day.

/// The strip as the window draws it.
public struct StripView: Equatable, Sendable {
    public struct Thumb: Equatable, Sendable, Identifiable {
        public var entryID: Int64
        public var key: String
        public var title: String
        public var previewPath: String?
        /// The video file to take a frame from, for a video without a preview picture.
        public var videoPath: String? = nil
        public var isPresent: Bool
        public var isPlayable: Bool
        /// The local preset of the entry; shown on the thumbnail.
        public var presetName: String?
        /// «Время суток»: «08:00–12:00»; «День недели»: «Пн–Ср»; nil in the other modes.
        public var caption: String?
        /// The display shows this entry now.
        public var isShowing: Bool
        /// The entry carries a day marker of its own (it can be taken away).
        public var hasDayMarker: Bool

        public var id: Int64 { entryID }
    }

    /// The display's key in the library; nil while no display is known.
    public var displayKey: String?
    /// «Плейлист» or «Плейлист — (N)», with the name of the saved playlist it came from.
    public var title: String
    public var thumbs: [Thumb] = []
    /// More entries than a strip can show (Wallpaper Engine's limit of 1000).
    public var tooMany = false
    /// «Загрузить»: the saved playlists.
    public var savedNames: [String] = []
    /// «Сохранить» needs two entries, «Настроить» and «Очистить» one.
    public var canSave = false
    public var canConfigure = false
    public var canClear = false
    /// «Добавить обои» or «Удалить обои», for what is chosen in the grid.
    public var toggleTitle: String
    public var toggleRemoves = false
    public var canToggle = false
    /// The mode in words: «По таймеру: 1 ч · случайно».
    public var modeLine: String?
    /// Why the playlist is not played now; nil while it is (or is empty).
    public var note: String?
    public var options: PlaylistOptions

    public init(displayKey: String? = nil, title: String, toggleTitle: String, options: PlaylistOptions) {
        self.displayKey = displayKey
        self.title = title
        self.toggleTitle = toggleTitle
        self.options = options
    }
}

/// What «Настроить» offers: a control exists only where the agent lists its capability.
public struct StripSettingsView: Equatable, Sendable {
    public var options: PlaylistOptions
    /// The modes of «Сменить обои», in Wallpaper Engine's order.
    public var modes: [PlaylistOptions.Mode]
    /// The four switches of round 2 (`playlist-modes`).
    public var offersSwitches: Bool
    /// More than seven entries: «День недели» keeps the first seven (the window asks first).
    public var entryCount: Int
}

extension AppModel {
    // MARK: - Which display

    /// The display the strip belongs to: the target display; with one display, or «Все
    /// мониторы», the main one. `display` is what a request names: nil (every display) only
    /// while there is one display; with several and «Все мониторы» the main display is named,
    /// so that the playlist plays where the library keeps it and nowhere else.
    var stripTarget: (key: String, display: UInt32?)? {
        let shown = displays
        if let target = targetDisplay, let display = shown.first(where: { $0.id == target }) { return (AppModel.monitorKey(display), display.id) }
        if let display = shown.first(where: { $0.isMain == true }) ?? shown.first {
            return (AppModel.monitorKey(display), shown.count > 1 ? display.id : nil)
        }
        // No display is known (the wallpapers do not run): the strip read last stays.
        return strip.map { ($0.display, nil) }
    }

    /// The display of the agent's state the strip's playlist plays on.
    private var stripDisplayInfo: DisplayInfo? {
        guard let target = stripTarget else { return nil }
        return displays.first { AppModel.monitorKey($0) == target.key }
    }

    /// After a status: the strip follows the target display.
    func followStripDisplay() async {
        guard libraryLoaded, let target = stripTarget, strip?.display != target.key else { return }
        await reloadStrip()
    }

    /// Reads the playlist of the strip's display and the names of the saved playlists.
    func reloadStrip() async {
        guard !frozenForRemoval, let target = stripTarget else { return }
        stripGeneration += 1
        let generation = stripGeneration
        let key = target.key
        let result = await library.run { service in (try service.strip(display: key), try service.savedPlaylistNames()) }
        guard generation == stripGeneration, case .success(let found) = result else { return }
        if strip != found.0 || savedPlaylistNames != found.1 {
            strip = found.0
            savedPlaylistNames = found.1
            changed()
        }
    }

    // MARK: - What the window shows

    /// The entry of the strip the display shows now, by the key the agent reports.
    private func showingEntry(_ display: DisplayInfo?) -> Int64? {
        guard let display, display.playsStrip else { return nil }
        return (display.wallpaper?.playlistKey ?? display.playlist?.key).flatMap(PlaylistKey.parts)?.entryID
    }

    /// Why the strip's playlist cannot be played by this agent; nil when it can.
    func stripBlocked(_ options: PlaylistOptions) -> String? {
        guard let snapshot else { return Text.playlistNeedsAgent }
        guard snapshot.can("playlist") else { return Text.playlistNotInAgent }
        if options.needsPlaylistModes, !snapshot.can("playlist-modes") { return Text.stripNeedsPlaylistModes }
        return nil
    }

    /// The strip. `selection`: the keys chosen in the grid, for «Добавить обои / Удалить обои».
    public func stripView(selection: [String]) -> StripView {
        let data = strip
        let options = data?.options ?? StripData(display: "").options
        var view = StripView(displayKey: data?.display ?? stripTarget?.key, title: Text.stripTitle(count: data?.entries.count ?? 0, name: data?.name ?? ""),
                             toggleTitle: Text.stripAddWallpaper, options: options)
        guard let data else { return view }
        let showing = showingEntry(stripDisplayInfo)
        let captions = AppModel.stripCaptions(data, limit: stripItemLimit)
        view.tooMany = data.entries.count > PlaylistOptions.maximumItemsRoundTwo
        view.thumbs = data.entries.prefix(PlaylistOptions.maximumItemsRoundTwo).enumerated().map { index, entry in
            StripView.Thumb(entryID: entry.entryID, key: entry.key, title: entry.title, previewPath: entry.previewPath, videoPath: entry.videoPath,
                            isPresent: entry.isPresent,
                            isPlayable: entry.isPlayable, presetName: entry.presetName, caption: captions[index], isShowing: entry.entryID == showing,
                            hasDayMarker: entry.dayEnd != nil)
        }
        view.savedNames = savedPlaylistNames
        view.canSave = data.entries.count >= 2
        view.canConfigure = !data.entries.isEmpty
        view.canClear = !data.entries.isEmpty
        let chosen = selection.filter { key in items.contains { $0.id == key && $0.isPresent } }
        view.canToggle = !chosen.isEmpty && view.displayKey != nil
        view.toggleRemoves = !chosen.isEmpty && chosen.allSatisfy { data.contains($0) }
        view.toggleTitle = view.toggleRemoves ? Text.stripRemoveWallpaper : Text.stripAddWallpaper
        if !data.entries.isEmpty {
            view.modeLine = Text.stripModeLine(options)
            if let blocked = stripBlocked(options) {
                view.note = blocked
            } else if let display = stripDisplayInfo, !display.playsStrip {
                view.note = Text.stripNotPlaying
            }
        }
        return view
    }

    /// How many entries the agent is given at most.
    var stripItemLimit: Int {
        snapshot?.can("playlist-modes") == true ? PlaylistOptions.maximumItemsRoundTwo : PlaylistOptions.maximumItems
    }

    /// The entries the agent is given, as indices into `entries`, in the order they are sent:
    /// those with files that can be shown on a Mac, at most `limit` of them. The same rule as
    /// `LibraryService.resolveStrip`, so that the captions name what plays.
    static func playedStripIndices(_ entries: [StripEntry], limit: Int) -> [Int] {
        Array(entries.indices.filter { entries[$0].isPlayable }.prefix(max(0, limit)))
    }

    /// The words under each thumbnail in the modes that follow the clock. They are laid out
    /// over the entries the agent is given, exactly as `stripRequest` sends them; an entry that
    /// is left out (not downloaded, a program for Windows, over the limit) says «пропускается»,
    /// and its part of the day or the week belongs to the entries that play.
    static func stripCaptions(_ data: StripData, limit: Int) -> [String?] {
        let played = playedStripIndices(data.entries, limit: limit)
        var captions = [String?](repeating: Text.stripCaptionSkipped, count: data.entries.count)
        switch data.options.mode {
        case .daytime:
            var ends = played.map { data.entries[$0].dayEnd }
            // The last entry that plays ends at midnight whatever it says, as it is sent.
            if !ends.isEmpty { ends[ends.count - 1] = nil }
            let spans = PlaylistDay.minutes(ends)
            for (place, index) in played.enumerated() where place < spans.count {
                captions[index] = Text.dayTimeSpan(startMinute: spans[place].start, endMinute: spans[place].end)
            }
            return captions
        case .weekday:
            let week = Array(played.prefix(PlaylistOptions.weekdayLimit))
            let spans = PlaylistSettings.weekdaySpans(count: week.count)
            for (place, index) in week.enumerated() where place < spans.count { captions[index] = Text.weekdaySpan(spans[place]) }
            return captions
        default:
            return data.entries.map { _ in nil }
        }
    }

    /// What «Настроить» shows; nil for an empty strip.
    public var stripSettingsView: StripSettingsView? {
        guard let data = strip, !data.entries.isEmpty else { return nil }
        let modes = snapshot?.can("playlist-modes") == true
        var offered: [PlaylistOptions.Mode] = modes ? [.logon, .timer, .daytime, .weekday, .manual] : [.timer, .manual]
        // A mode that is saved and not offered (the times of the day of before, a mode of an
        // agent that had it) stays in the list so that it can be seen and changed.
        if !offered.contains(data.options.mode) { offered.append(data.options.mode) }
        return StripSettingsView(options: data.options, modes: offered, offersSwitches: modes, entryCount: data.entries.count)
    }

    /// True when the wallpaper is in the playlist of the strip's display (the tile's check box).
    public func stripHolds(_ key: String) -> Bool { strip?.contains(key) ?? false }

    /// What a click on the check box of the tile `clicked` does: the box turns over (ticked when
    /// the wallpaper was not in the playlist), and that new state is applied to the selection
    /// when the tile is part of it, otherwise to the tile alone.
    public func stripCheckAction(clicked: String, selection: [String]) -> Action {
        .stripCheck(keys: selection.contains(clicked) ? selection : [clicked], on: !stripHolds(clicked))
    }

    /// The first entry of the strip that holds this wallpaper, when a `set` for `display` is
    /// better carried out as "the playlist plays from here".
    func stripEntry(showing key: String, on display: UInt32?) -> Int64? {
        guard let target = stripTarget, target.display == display || displays.count <= 1, let data = strip, data.display == target.key,
              snapshot?.can("playlist") == true, stripBlocked(data.options) == nil else { return nil }
        return data.entries.first { $0.key == key && $0.isPlayable }?.entryID
    }

    // MARK: - The request

    /// The `set-playlist` of a resolved strip. `start`: the entry to begin with.
    func stripRequest(_ resolved: ResolvedStrip, start: Int64?, legacyOnly: Bool = false) -> PlaylistRequest {
        let state = snapshot
        var items: [PlaylistRequest.Item] = []
        var entryOfItem: [Int64] = []
        func item(_ entry: ResolvedStrip.Item, day: Int?) -> PlaylistRequest.Item? {
            guard let folder = entry.subject.folderPath else { return nil }
            let plan = ApplyPlan(subject: entry.subject, kind: entry.subject.kind, sound: soundDefault)
            return PlaylistRequest.Item(key: PlaylistKey.entry(item: entry.subject.key, entryID: entry.entryID, day: day), path: folder, muted: plan.muted,
                                        properties: plan.properties, allowNetwork: plan.allowNetwork,
                                        options: plan.optionValues(for: state, legacyOnly: legacyOnly), engine: plan.engineName(for: state),
                                        dayEnd: resolved.options.mode == .daytime ? entry.dayEnd : nil)
        }
        if resolved.options.mode == .weekday {
            // One item per day: the entry whose part of the week holds the day.
            let entries = Array(resolved.items.prefix(PlaylistOptions.weekdayLimit))
            let spans = PlaylistSettings.weekdaySpans(count: entries.count)
            for day in 0..<7 {
                guard let place = spans.firstIndex(where: { $0.contains(day) }), let made = item(entries[place], day: day) else { continue }
                items.append(made)
                entryOfItem.append(entries[place].entryID)
            }
        } else {
            for entry in resolved.items {
                guard let made = item(entry, day: nil) else { continue }
                items.append(made)
                entryOfItem.append(entry.entryID)
            }
            // The last item ends at midnight whatever it says: the agent wants no marker there.
            if !items.isEmpty { items[items.count - 1].dayEnd = nil }
        }
        var request = PlaylistRequest(name: resolved.name, items: items, options: resolved.options)
        // In the modes the clock decides, a place to begin with means nothing.
        if let start, resolved.options.mode != .daytime, resolved.options.mode != .weekday { request.start = entryOfItem.firstIndex(of: start) }
        return request
    }

    enum StripSend {
        case sent(Result<AgentReply, AgentClientError>, ResolvedStrip)
        /// No entry has files that can be shown: nothing was sent.
        case nothingToPlay(ResolvedStrip)
        /// This agent cannot play it; the words say why.
        case blocked(String)
        case failed(String)
    }

    /// Resolves the playlist of a display and hands it to the agent.
    func sendStrip(key: String, display: UInt32?, start: Int64? = nil) async -> StripSend {
        let limit = stripItemLimit
        let resolved: ResolvedStrip
        switch await library.run({ try $0.resolveStrip(display: key, limit: limit) }) {
        case .success(let found): resolved = found
        case .failure(let failure): return .failed(Text.failure(failure))
        }
        if let blocked = stripBlocked(resolved.options) { return .blocked(blocked) }
        let playlist = stripRequest(resolved, start: start)
        guard !playlist.items.isEmpty else { return .nothingToPlay(resolved) }
        guard let change = try? AgentRequest.setPlaylist(playlist, display: display) else { return .failed(Text.requestNotEncodable("set-playlist")) }
        let result = await request(change)
        if Self.refusedUnknownOption(result),
           let older = try? AgentRequest.setPlaylist(stripRequest(resolved, start: start, legacyOnly: true), display: display) {
            return .sent(await request(older), resolved)
        }
        return .sent(result, resolved)
    }

    /// Shows a wallpaper on its own with what is saved for it; true when the agent did.
    func setSingle(key: String, display: UInt32?) async -> Bool {
        guard case .success(let found?) = await library.run({ try $0.settingsSubject(key: key) }), let folder = found.folderPath else { return false }
        let plan = ApplyPlan(subject: found, kind: found.kind, sound: soundDefault)
        guard let change = try? AgentRequest.set(path: folder, display: display, muted: plan.muted, properties: plan.properties,
                                                 allowNetwork: plan.allowNetwork, options: plan.optionValues(for: snapshot),
                                                 engine: plan.engineName(for: snapshot)) else { return false }
        guard case .success(let reply) = await request(change) else { return false }
        if let state = reply.state { agent = .running(state) }
        return reply.ok
    }

    /// Hands the strip to the agent after a change and adds what the agent said to `done`, the
    /// words about the change itself. An empty strip leaves the wallpaper that shows on the
    /// display, as a wallpaper on its own.
    private func pushStrip(_ done: String, warning: Bool = false, start: Int64? = nil) async {
        guard let target = stripTarget else {
            if warning { fail(done) } else { say(done) }
            return
        }
        stripsToResend.remove(target.key)
        let empty = strip?.entries.isEmpty ?? true
        if empty {
            // Nothing is left to play: what shows stays, without the playlist behind it.
            if let display = stripDisplayInfo, display.playsStrip, let source = display.wallpaper?.source,
               case .success(let key?) = await library.run({ try $0.key(forFolder: source) }) {
                _ = await setSingle(key: key, display: target.display)
            }
            if warning { fail(done) } else { say(done) }
            return
        }
        guard snapshot != nil else {
            // Kept in the library; the wallpapers get it when they run.
            stripsToStart.insert(target.key)
            say(done + " " + Text.stripSentLater)
            return
        }
        // The freshest state: what shows now stays when its entry is still in the list.
        await followBeforeHandover()
        var begin = start
        if begin == nil, let display = stripDisplayInfo, !display.playsStrip, let source = display.wallpaper?.source,
           case .success(let key?) = await library.run({ try $0.key(forFolder: source) }) {
            // The wallpaper that shows on its own is in the playlist: the playlist begins with it.
            begin = strip?.entries.first { $0.key == key && $0.isPlayable }?.entryID
        }
        switch await sendStrip(key: target.key, display: target.display, start: begin) {
        case .sent(let result, let resolved):
            var words = done
            if resolved.notDownloaded > 0 { words += " " + Text.stripSkippedMissing(resolved.notDownloaded) }
            if resolved.notPlayable > 0 { words += " " + Text.playlistSkippedWindows(resolved.notPlayable) }
            if resolved.overLimit > 0 { words += " " + Text.stripOverLimit(resolved.overLimit) }
            _ = conclude(result, success: words, successIsWarning: warning || resolved.overLimit > 0)
        case .nothingToPlay:
            fail(done + " " + Text.stripNothingToPlay)
        case .blocked(let why):
            fail(done + " " + why)
        case .failed(let text):
            fail(done + " " + Text.playlistFailed(text))
        }
    }

    /// A click on a wallpaper that is in the display's playlist: the playlist plays from that
    /// entry. True when the agent did.
    func playStrip(from entryID: Int64, display: UInt32?, title: String) async -> Bool {
        guard let target = stripTarget else { return false }
        await followBeforeHandover()
        switch await sendStrip(key: target.key, display: display, start: entryID) {
        case .sent(let result, _):
            return conclude(result, success: Text.stripPlaysFrom(title, displayName(display)))
        case .nothingToPlay, .blocked, .failed:
            return false
        }
    }

    // MARK: - Actions

    func executeStrip(_ action: Action) async {
        guard let target = stripTarget, LibraryStore.isDisplayKey(target.key) else {
            fail(Text.stripNeedsDisplay)
            return
        }
        let display = target.key
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        switch action {
        case .stripToggle(let keys):
            let present = keys.filter { key in items.contains { $0.id == key && $0.isPresent } }
            guard !present.isEmpty else {
                fail(Text.stripNothingChosen)
                return
            }
            if present.allSatisfy({ stripHolds($0) }) {
                await removeFromStrip(display: display, keys: present)
            } else {
                await addToStrip(display: display, keys: present.filter { !stripHolds($0) }, at: nil, allowRepeats: false)
            }
        case .stripCheck(let keys, let on):
            // 1.1.1 touch-up (review fix): a ticked wallpaper on another page or in a playlist is
            // not in the grid's list; the library says whether it is here.
            let unseen = keys.filter { key in !items.contains { $0.id == key } }
            var presentElsewhere: Set<String> = []
            if !unseen.isEmpty, case .success(let found) = await library.run({ service in
                Set(unseen.filter { (try? service.entry(key: $0))?.isPresent == true })
            }) {
                presentElsewhere = found
            }
            let present = keys.filter { key in items.contains { $0.id == key && $0.isPresent } || presentElsewhere.contains(key) }
            guard !present.isEmpty else {
                fail(Text.stripNothingChosen)
                return
            }
            if on {
                let missing = present.filter { !stripHolds($0) }
                if missing.isEmpty { changed() } else { await addToStrip(display: display, keys: missing, at: nil, allowRepeats: false) }
            } else {
                let held = present.filter { stripHolds($0) }
                if held.isEmpty { changed() } else { await removeFromStrip(display: display, keys: held) }
            }
        case .stripAdd(let keys, let index):
            await addToStrip(display: display, keys: keys, at: index, allowRepeats: true)
        case .stripRemove(let keys):
            await removeFromStrip(display: display, keys: keys)
        case .stripRemoveEntry(let entryID):
            await changeStrip({ _ in Text.stripEntryRemoved }) { try $0.removeStripEntries(display: display, entryIDs: [entryID]) }
        case .stripMoveEntry(let entryID, let index):
            await changeStrip({ Text.stripEntryMoved(place: $0 + 1) }) { try $0.moveStripEntry(display: display, entryID: entryID, to: index) }
        case .stripClear:
            await changeStrip({ Text.stripCleared($0) }) { try $0.clearStrip(display: display) }
        case .stripLoad(let name):
            let result = await library.run { try $0.loadStrip(name: name, display: display) }
            switch result {
            case .success(let loaded):
                await stripChanged()
                await pushStrip(Text.stripLoaded(name, count: loaded.entries.count))
            case .failure(let failure):
                fail(Text.playlistFailed(Text.failure(failure)))
            }
        case .stripSave(let name):
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let result = await library.run { try $0.saveStrip(display: display, as: clean) }
            await stripChanged()
            // 1.1.1 touch-up (review fix): a saved playlist is a place; its wallpapers leave «Главная».
            if case .success = result { await reloadLibrary(report: false) }
            switch result {
            case .success(let replaced):
                say(Text.stripSaved(clean, replaced: replaced))
                scheduleCatalogue()
            case .failure(let failure):
                fail(Text.playlistFailed(Text.failure(failure)))
            }
        case .stripConfigure(let options, let truncate):
            if let problem = options.problem {
                fail(Text.playlistFailed(problem))
                return
            }
            if let blocked = snapshot.flatMap({ _ in stripBlocked(options) }), options.needsPlaylistModes {
                fail(blocked)
                return
            }
            let result = await library.run { try $0.updateStrip(display: display, options: options, truncatingForWeekday: truncate) }
            await stripChanged()
            switch result {
            case .success: await pushStrip(Text.stripConfigured)
            case .failure(let failure): fail(Text.playlistFailed(Text.failure(failure)))
            }
        case .stripDeleteSaved(let name):
            let result = await library.run { try $0.deletePlaylist(name) }
            await reloadLibrary(report: false)
            switch result {
            case .success: say(Text.stripSavedDeleted(name))
            case .failure(let failure): fail(Text.playlistFailed(Text.failure(failure)))
            }
        case .stripEntryPreset(let entryID, let name):
            await changeStrip({ _ in name.map(Text.stripPresetChosen) ?? Text.stripPresetRemoved }) {
                try $0.setStripEntryPreset(display: display, entryID: entryID, presetName: name)
                return 0
            }
        case .stripEntryDayEnd(let entryID, let dayEnd):
            await changeStrip({ _ in dayEnd == nil ? Text.stripDayEndRemoved : Text.stripDayEndSet }) {
                try $0.setStripEntryDayEnd(display: display, entryID: entryID, dayEnd: dayEnd)
                return 0
            }
        case .stripReplaceEntry(let entryID, let key):
            await changeStrip({ _ in Text.stripEntryReplaced }) {
                try $0.replaceStripEntry(display: display, entryID: entryID, key: key)
                return 0
            }
        case .stripPlayEntry(let entryID):
            guard let entry = strip?.entries.first(where: { $0.entryID == entryID }) else { return }
            guard entry.isPlayable else {
                fail(entry.isPresent ? (Text.kindNotPlayable(entry.kind, title: entry.title) ?? Text.stripNothingToPlay) : Text.itemNotDownloaded(entry.title, command: nil))
                return
            }
            if !(await playStrip(from: entryID, display: target.display, title: entry.title)), let blocked = stripBlocked(strip?.options ?? PlaylistOptions()) {
                fail(blocked)
            }
        default:
            break
        }
    }

    /// The strip and what the tiles show of it, after the library changed.
    private func stripChanged() async {
        await reloadStrip()
        if let data = strip { stripKeys[data.display] = data.entries.map { PlaylistKey.signature(key: $0.key, present: $0.isPresent) } }
    }

    private func changeStrip(_ success: @escaping (Int) -> String, _ work: @escaping @Sendable (LibraryService) throws -> Int) async {
        let result = await library.run(work)
        await stripChanged()
        switch result {
        case .success(let count): await pushStrip(success(count))
        case .failure(let failure): fail(Text.playlistFailed(Text.failure(failure)))
        }
    }

    private func addToStrip(display: String, keys: [String], at index: Int?, allowRepeats: Bool) async {
        let result = await library.run { try $0.addToStrip(display: display, keys: keys, at: index, allowRepeats: allowRepeats) }
        await stripChanged()
        switch result {
        case .success(let outcome):
            let words = Text.stripAdded(outcome.added, alreadyThere: outcome.alreadyThere, overLimit: outcome.overLimit,
                                        weekday: strip?.options.mode == .weekday)
            if outcome.added > 0 {
                await pushStrip(words, warning: outcome.overLimit > 0)
            } else if outcome.overLimit > 0 {
                fail(words)
            } else {
                say(words)
            }
        case .failure(let failure):
            fail(Text.playlistFailed(Text.failure(failure)))
        }
    }

    private func removeFromStrip(display: String, keys: [String]) async {
        await changeStrip({ Text.stripRemoved($0) }) { try $0.removeFromStrip(display: display, keys: keys) }
    }

    // MARK: - Keeping the agent's copy up to date

    /// The display keys whose playlist holds this wallpaper.
    func stripsHolding(_ key: String) -> [String] {
        stripKeys.filter { $0.value.contains { $0.hasPrefix(key + "\t") } }.map(\.key)
    }

    /// Called when the library was read again: a display's playlist whose wallpapers changed
    /// without the strip's doing (one was downloaded, deleted or unsubscribed) is due for it.
    func noteStripChanges(from old: [String: [String]], to new: [String: [String]]) {
        guard libraryLoaded else { return }
        for (display, entries) in new where old[display] != nil && old[display] != entries { stripsToResend.insert(display) }
    }

    /// Hands every playlist that is due to the display that plays it. Without a word: nothing
    /// starts over (the agent keeps what shows when its entry is still in the list); only a
    /// failure is said.
    func flushStripResends() async {
        guard !stripsToResend.isEmpty || !stripsToStart.isEmpty, let state = snapshot, state.can("playlist") else { return }
        let due = stripsToResend
        // A playlist that was changed while no wallpapers answered begins when they do.
        let starting = stripsToStart
        stripsToResend = []
        stripsToStart = []
        for display in state.displays where (display.playsStrip && due.contains(AppModel.monitorKey(display))) || starting.contains(AppModel.monitorKey(display)) {
            let key = AppModel.monitorKey(display)
            switch await sendStrip(key: key, display: display.id) {
            case .sent(.success(let reply), _):
                if let newState = reply.state { agent = .running(newState) }
                if !reply.ok { fail(Text.playlistResendFailed(Text.stripWord, DisplayPresentation.name(display), refusalText(reply))) }
            case .sent(.failure(let error), _):
                if error.meansNotRunning {
                    agent = .notRunning
                    if starting.contains(key) { stripsToStart.insert(key) } else { stripsToResend.insert(key) }
                } else {
                    fail(Text.playlistResendFailed(Text.stripWord, DisplayPresentation.name(display), error.description))
                }
            case .nothingToPlay, .blocked, .failed:
                break
            }
        }
    }
}

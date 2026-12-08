import Foundation
import LibraryKit

// Increment 11, round 2: the door to what LibraryKit's schema 8 keeps for the window as Wallpaper
// Engine: the playlist of a display (the strip of the bottom bar) and the saved playlists, the
// state of «Установлено» (filter column, order, page and tile size), the defaults of «Применить
// ко всем», presets in Wallpaper Engine's flat JSON, and what the agent's menu is told about
// (`agent-catalog.json`). Every call blocks and is meant for `LibraryService.run`.

/// One thumbnail of the strip.
public struct StripEntry: Sendable, Equatable, Identifiable {
    /// The entry's own number in the library: stable, and what every action on it names.
    public var entryID: Int64
    public var key: String
    public var title: String
    public var kind: ItemKind
    public var isPresent: Bool
    /// The preview picture inside the library; nil for a wallpaper without one or without files.
    public var previewPath: String?
    /// The local preset this entry plays with; nil: the saved settings.
    public var presetName: String?
    /// Mode «Время суток»: the share of the day at which the entry ends, when it has a marker.
    public var dayEnd: Double?
    /// The video file of a video wallpaper without a preview picture: a frame of it is shown.
    public var videoPath: String? = nil

    public var id: Int64 { entryID }
    public var isPlayable: Bool { isPresent && Text.kindNotPlayable(kind, title: title) == nil }
}

/// The playlist of one display as the strip shows it.
public struct StripData: Sendable, Equatable {
    /// The display's key in the library: its UUID, or `id:<number>`.
    public var display: String
    /// False until the first change made the playlist.
    public var exists = false
    /// The saved playlist it was loaded from or saved as; empty for none.
    public var name = ""
    public var options = PlaylistOptions(order: .shuffle, mode: .timer, intervalSeconds: 3600, transition: .fade, transitionSeconds: 1.5)
    public var entries: [StripEntry] = []
    /// The local presets of each wallpaper of the playlist that has some, by item key.
    public var presets: [String: [String]] = [:]

    public init(display: String) {
        self.display = display
    }

    public func contains(_ key: String) -> Bool { entries.contains { $0.key == key } }
}

/// The strip as the agent can play it: each entry that has files and can be shown on a Mac, with
/// what is saved for its wallpaper (or what the entry's preset holds).
public struct ResolvedStrip: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var entryID: Int64
        public var subject: SettingsSubject
        public var dayEnd: Double?
    }

    public var display: String
    public var name: String
    public var options: PlaylistOptions
    public var items: [Item]
    public var notDownloaded = 0
    public var notPlayable = 0
    /// Entries past what the agent takes in one playlist.
    public var overLimit = 0
}

/// What adding wallpapers to the strip did.
public struct StripAddOutcome: Sendable, Equatable {
    public var added = 0
    public var alreadyThere = 0
    public var overLimit = 0
}

/// What `agent-catalog.json` is made from.
public struct CatalogueSource: Sendable, Equatable {
    /// The saved playlists, each as the agent can play it.
    public var playlists: [ResolvedPlaylist] = []
    /// The wallpapers shown last, newest first, each once.
    public var recent: [SettingsSubject] = []
}

/// What a text pasted into «Поделиться пресетом» or loaded from a file holds.
public struct PastedPreset: Sendable, Equatable {
    public var properties: [String: PropertyValue]
    public var options: OptionValues
    /// Members that were skipped, each with the reason in LibraryKit's words.
    public var skipped: [String]
    public var wasBase64: Bool
    /// True for Driftglass's own document of before round 2.
    public var isOwnDocument: Bool
    public var name: String?
    public var wallpaperTitle: String?
    public var workshopID: String?
    public var isEmpty: Bool
}

extension LibraryService {
    // MARK: - «Установлено»

    /// The stored state of the tab. `forgetShowOnly`: at the start of the application, as
    /// Wallpaper Engine forgets «Показать только» at every start.
    public func installedState(forgetShowOnly: Bool = false) throws -> (filter: InstalledFilter, tileSize: TileSize, perPage: Int) {
        let store = try store()
        var filter = try store.installedFilter()
        if forgetShowOnly, filter.utilitytags.values.contains(where: { $0 != 0 }) {
            filter = filter.clearingUtilityTags()
            try store.setInstalledFilter(filter)
        }
        return (filter, try store.tileSize(), try store.resultsPerPage())
    }

    public func saveInstalledFilter(_ filter: InstalledFilter) throws { try store().setInstalledFilter(filter) }
    public func saveTileSize(_ size: TileSize) throws { try store().setTileSize(size) }
    public func saveResultsPerPage(_ count: Int) throws { try store().setResultsPerPage(count) }

    // MARK: - The strip

    private func stripEntry(_ entry: PlaylistEntry) -> StripEntry {
        let root = environment.libraryRoot
        let title = DisplayText.clean(entry.title ?? "")
        var preview: String?
        if entry.filesPresent, let folder = entry.relativePath, let file = entry.previewPath, !file.isEmpty {
            preview = root.appendingPathComponent(folder).appendingPathComponent(file).path
        }
        return StripEntry(entryID: entry.entryID, key: entry.itemKey, title: title.isEmpty ? Text.untitled : title, kind: ItemKind(name: entry.kind ?? ""),
                          isPresent: entry.filesPresent && entry.relativePath != nil, previewPath: preview,
                          presetName: entry.presetName.map { DisplayText.clean($0, limit: 200) }, dayEnd: entry.dayEnd)
    }

    private func stripData(_ strip: PlaylistStrip) -> StripData {
        var data = StripData(display: strip.display)
        if let playlist = strip.playlist {
            data.exists = true
            data.name = DisplayText.clean(playlist.name, limit: 200)
            data.options = LibraryService.playlistOptions(playlist.settings)
        }
        data.entries = strip.entries.map(stripEntry)
        return data
    }

    /// The playlist of a display. A key that is none (`LibraryStore.isDisplayKey`) has none.
    public func strip(display: String) throws -> StripData {
        guard LibraryStore.isDisplayKey(display) else { return StripData(display: display) }
        let store = try store()
        var data = stripData(try store.strip(display: display))
        var videos: [String: String?] = [:]
        for key in Set(data.entries.map(\.key)) {
            let names = try store.presets(itemKey: key).map { DisplayText.clean($0.name, limit: 200) }
            if !names.isEmpty { data.presets[key] = names }
        }
        // A video without a preview picture shows a frame of itself, as its tile does.
        for index in data.entries.indices where data.entries[index].previewPath == nil && data.entries[index].isPresent && data.entries[index].kind == .video {
            let key = data.entries[index].key
            if videos[key] == nil { videos[key] = .some(try store.item(key: key).flatMap { LibraryService.entry($0, store: store, hasSavedSettings: false).videoPath }) }
            data.entries[index].videoPath = videos[key] ?? nil
        }
        return data
    }

    /// The entries of every display's playlist, by display key: the item key and whether its
    /// files are here (`PlaylistKey.signature`).
    func stripKeys(store: LibraryStore) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for playlist in try store.displayPlaylists() {
            guard let display = playlist.displayUUID else { continue }
            result[display] = try store.entries(of: .display(display)).map { PlaylistKey.signature(key: $0.itemKey, present: $0.filesPresent) }
        }
        return result
    }

    /// The names of the saved playlists, in the order of a Russian interface.
    public func savedPlaylistNames() throws -> [String] {
        try store().playlists().map { DisplayText.clean($0.name, limit: 200) }.sorted { DisplayText.titleOrder($0, $1) == .orderedAscending }
    }

    /// «Добавить обои», the tile's check box (`allowRepeats` false) and «Добавить в плейлист» (true).
    public func addToStrip(display: String, keys: [String], at index: Int? = nil, allowRepeats: Bool = false) throws -> StripAddOutcome {
        let result = try store().addToPlaylist(.display(display), keys: keys, at: index, allowRepeats: allowRepeats)
        return StripAddOutcome(added: result.added.count, alreadyThere: result.alreadyThere.count, overLimit: result.overLimit.count)
    }

    /// «Удалить обои»: every entry of these wallpapers.
    public func removeFromStrip(display: String, keys: [String]) throws -> Int {
        try store().removeFromPlaylist(.display(display), keys: keys)
    }

    /// The × of a thumbnail.
    public func removeStripEntries(display: String, entryIDs: [Int64]) throws -> Int {
        try store().removeEntries(from: .display(display), entryIDs: entryIDs)
    }

    /// «Очистить»: the entries go, the playlist's name and settings stay.
    public func clearStrip(display: String) throws -> Int {
        guard try store().displayPlaylist(display: display) != nil else { return 0 }
        return try store().clearPlaylist(.display(display))
    }

    /// «Удалить обои» of «Мониторы»: the display's playlist goes altogether.
    public func deleteStrip(display: String) throws { try store().deleteDisplayPlaylist(display: display) }

    public func moveStripEntry(display: String, entryID: Int64, to index: Int) throws -> Int {
        try store().moveEntry(in: .display(display), entryID: entryID, to: index)
    }

    public func setStripEntryPreset(display: String, entryID: Int64, presetName: String?) throws {
        try store().setEntryPreset(in: .display(display), entryID: entryID, presetName: presetName)
    }

    public func setStripEntryDayEnd(display: String, entryID: Int64, dayEnd: Double?) throws {
        try store().setEntryDayEnd(in: .display(display), entryID: entryID, dayEnd: dayEnd)
    }

    public func replaceStripEntry(display: String, entryID: Int64, key: String) throws {
        try store().replaceEntryItem(in: .display(display), entryID: entryID, key: key)
    }

    /// «Настроить». Returns the settings as they are stored. A playlist that does not exist yet
    /// is made by its first wallpaper, so the settings of an empty strip are not kept.
    public func updateStrip(display: String, options: PlaylistOptions, truncatingForWeekday: Bool) throws -> PlaylistOptions {
        LibraryService.playlistOptions(try store().updatePlaylist(.display(display), settings: LibraryService.playlistSettings(options),
                                                                  truncatingForWeekday: truncatingForWeekday))
    }

    /// «Сохранить»: true when a saved playlist of that name was overwritten.
    public func saveStrip(display: String, as name: String) throws -> Bool {
        try store().saveDisplayPlaylist(display: display, as: name).replaced
    }

    /// «Загрузить»: a copy of a saved playlist becomes the display's.
    public func loadStrip(name: String, display: String) throws -> StripData {
        stripData(try store().loadPlaylist(name: name, intoDisplay: display))
    }

    /// The local presets of a wallpaper, by name, for «Выбрать пресет» of a thumbnail.
    public func presetNames(key: String) throws -> [String] {
        try store().presets(itemKey: key).map { DisplayText.clean($0.name, limit: 200) }
    }

    /// The strip as the agent can play it. `limit`: the most items the agent takes.
    public func resolveStrip(display: String, limit: Int) throws -> ResolvedStrip {
        let store = try store()
        let strip = try store.strip(display: display)
        let options = strip.playlist.map { LibraryService.playlistOptions($0.settings) } ?? StripData(display: display).options
        var resolved = ResolvedStrip(display: display, name: strip.playlist?.name ?? "", options: options, items: [])
        var subjects: [String: SettingsSubject?] = [:]
        for entry in strip.entries {
            guard entry.filesPresent, entry.relativePath != nil else {
                resolved.notDownloaded += 1
                continue
            }
            if Text.kindNotPlayable(ItemKind(name: entry.kind ?? ""), title: entry.title ?? "") != nil {
                resolved.notPlayable += 1
                continue
            }
            if resolved.items.count >= max(0, limit) {
                resolved.overLimit += 1
                continue
            }
            if subjects[entry.itemKey] == nil { subjects[entry.itemKey] = .some(try settingsSubject(key: entry.itemKey)) }
            guard var subject = subjects[entry.itemKey] ?? nil, subject.folderPath != nil else {
                resolved.notDownloaded += 1
                continue
            }
            // The entry's own preset; one that was deleted since leaves the saved settings.
            if let name = entry.presetName, let preset = subject.presets.first(where: { $0.name.lowercased() == name.lowercased() }) {
                subject.saved.properties = preset.properties
                subject.saved.options = preset.options
            }
            resolved.items.append(ResolvedStrip.Item(entryID: entry.entryID, subject: subject, dayEnd: entry.dayEnd))
        }
        return resolved
    }

    // MARK: - «Применить ко всем» and the defaults

    /// The ticked options of this wallpaper become every wallpaper's (and the defaults for new
    /// ones), or only the selected wallpapers'. Returns how many wallpapers changed and the keys
    /// that were in the scope.
    public func applyToAll(_ names: Set<SharedOption>, from key: String, selection: [String]?) throws -> (changed: Int, keys: [String]) {
        let store = try store()
        // What the wallpaper plays with: its own choices, and the defaults for the rest.
        let settings = try store.effectiveSettings(key: key)
        let scope: ApplyScope = selection.map { .selection($0) } ?? .allAndDefaults
        let changed = try store.applyToAll(names, options: settings.options, volume: settings.volume, scope: scope)
        return (changed, try selection ?? allKeys())
    }

    /// The defaults «Применить ко всем» stored, as the window's values.
    public func defaultOptionValues() throws -> OptionValues {
        let defaults = try store().defaultOptions()
        return LibraryService.optionValues(defaults.options, volume: defaults.volume)
    }

    // MARK: - Wallpaper Engine's flat preset JSON

    /// «Поделиться JSON'ом»: the flat object, and what of the options has no row in it.
    public static func sharedJSON(properties: [String: PropertyValue], order: [String], options: OptionValues) -> (json: String, notWritten: [String]) {
        WEPresetJSON.encode(properties: libraryValues(properties), order: order, volume: options.volume, options: playbackOptions(options))
    }

    /// What «Копировать» puts on the clipboard: Base64 of the text, as Wallpaper Engine does.
    public static func base64(_ json: String) -> String { WEPresetJSON.base64(json) }

    /// Reads a pasted or loaded text: Wallpaper Engine's flat JSON, Base64 of it, or the own
    /// document of before. `declared`: the names the wallpaper declares, when they are known.
    public static func readPreset(_ text: String, declared: Set<String>?) -> Result<PastedPreset, LibraryFailure> {
        do {
            let values = try WEPresetJSON.decode(text, declared: declared)
            return .success(PastedPreset(properties: windowValues(values.properties), options: optionValues(values.options, volume: values.volume),
                                         skipped: values.skipped.map { "\($0.key): \(Text.presetSkipReason($0.reason))" }, wasBase64: values.wasBase64,
                                         isOwnDocument: values.format == .driftglass, name: values.name, wallpaperTitle: values.wallpaperTitle,
                                         workshopID: values.workshopID, isEmpty: values.isEmpty))
        } catch {
            return .failure(.other(Text.presetReadError(error)))
        }
    }

    // MARK: - What the wallpaper says about the sound

    /// `general.supportsaudioprocessing` of the item's `project.json` (a preset: of its own file;
    /// the wallpaper it builds on is read by the declaration). Only the first megabyte is read.
    static func declaresAudio(folder: URL) -> Bool {
        let file = folder.appendingPathComponent("project.json")
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 20), data.count < 1 << 20,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let general = object["general"] as? [String: Any] else { return false }
        switch general["supportsaudioprocessing"] {
        case let number as NSNumber: return number.boolValue
        case let text as String: return ["true", "1", "yes"].contains(text.lowercased())
        default: return false
        }
    }

    // MARK: - The agent's menu

    /// What `catalogueSource` is made from, read from the database alone (no file of a
    /// wallpaper is opened): the saved playlists with their wallpapers, the history, and for
    /// every wallpaper named there its row, saved settings and presets, and the defaults. The
    /// window builds the catalogue again only when this text changed, so that a click in the
    /// filter column, a page or a search does not resolve every saved playlist again. A change
    /// of a wallpaper's files goes through its row (the import and the scan write it).
    public func catalogueStamp(playlistLimit: Int = 50, historyLimit: Int = 200) throws -> String {
        let store = try store()
        var lines: [String] = []
        var described = Set<String>()
        func describe(_ item: LibraryItem) throws {
            guard described.insert(item.key).inserted else { return }
            lines.append("item \(item.key) \(item.updatedAt) \(item.importedAt ?? 0) \(item.filesPresent) \(item.relativePath ?? "-") \(item.kind) "
                         + "\(item.fingerprint ?? "-") \(item.title)")
            lines.append("settings \(String(describing: try store.settings(key: item.key)))")
            lines.append("presets \(String(describing: try store.presets(itemKey: item.key)))")
        }
        lines.append("defaults \(String(describing: try store.defaultOptions()))")
        for name in try savedPlaylistNames().prefix(playlistLimit) {
            guard let playlist = try store.playlist(name: name) else { continue }
            lines.append("playlist \(String(describing: playlist))")
            for item in try store.items(inPlaylist: playlist.name) {
                lines.append("entry \(item.key)")
                try describe(item)
            }
        }
        for entry in try store.history(limit: historyLimit) {
            lines.append("shown \(entry.itemKey)")
            if !described.contains(entry.itemKey), let item = try store.item(key: entry.itemKey) { try describe(item) }
        }
        return lines.joined(separator: "\n")
    }

    /// The saved playlists and the wallpapers shown last, for `agent-catalog.json`.
    public func catalogueSource(playlistLimit: Int = 50, recentLimit: Int = 20, itemLimit: Int) throws -> CatalogueSource {
        let store = try store()
        var source = CatalogueSource()
        for name in try savedPlaylistNames().prefix(playlistLimit) {
            if let resolved = try? resolvePlaylist(name, limit: itemLimit), !resolved.items.isEmpty { source.playlists.append(resolved) }
        }
        var seen = Set<String>()
        for entry in try store.history(limit: 200) where seen.insert(entry.itemKey).inserted {
            guard source.recent.count < recentLimit else { break }
            guard let subject = try settingsSubject(key: entry.itemKey), subject.folderPath != nil,
                  Text.kindNotPlayable(subject.kind, title: subject.title) == nil else { continue }
            source.recent.append(subject)
        }
        return source
    }
}

import Foundation
import LibraryKit

// `driftglass-library playlists …` and `driftglass-library filters …` (schema 8, round 2 of 1.0.0).

extension LibraryCLI {
    // MARK: playlists

    static let playlistValues: Set<String> = ["--order", "--mode", "--interval", "--times", "--transition", "--transition-seconds", "--from-collection",
                                              "--begin-first", "--intro", "--change-on-video-end", "--change-while-paused", "--display", "--from-display",
                                              "--day-ends"]
    static let playlistSettingNames: Set<String> = ["--order", "--mode", "--interval", "--times", "--transition", "--transition-seconds", "--begin-first",
                                                    "--intro", "--change-on-video-end", "--change-while-paused"]

    /// The settings named on the command line, laid over `base`.
    static func playlistSettings(from arguments: Arguments, base: PlaylistSettings) throws -> PlaylistSettings {
        var settings = base
        if let order = arguments.value("--order") {
            guard let parsed = PlaylistSettings.Order(rawValue: order.lowercased()) else { throw UsageError(message: "--order must be sequence or shuffle") }
            settings.order = parsed
        }
        if let mode = arguments.value("--mode") {
            guard let parsed = PlaylistSettings.Mode(rawValue: mode.lowercased()) else {
                throw UsageError(message: "--mode must be one of \(PlaylistSettings.Mode.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            settings.mode = parsed
        }
        if let interval = try arguments.int("--interval", range: PlaylistSettings.intervalRange) { settings.intervalSeconds = interval }
        if let times = arguments.value("--times") {
            var parsed: [String] = []
            for part in times.split(whereSeparator: { $0 == "," || $0 == " " }) {
                guard let time = PlaylistSettings.normalizedTime(String(part)) else { throw UsageError(message: "--times needs times of the day such as 08:00,20:30") }
                parsed.append(time)
            }
            settings.times = parsed
        }
        if let transition = arguments.value("--transition") {
            guard let parsed = PlaylistSettings.Transition(rawValue: transition.lowercased()) else { throw UsageError(message: "--transition must be none or fade") }
            settings.transition = parsed
        }
        if let seconds = try arguments.double("--transition-seconds", range: PlaylistSettings.transitionRange) { settings.transitionSeconds = seconds }
        if let value = arguments.value("--begin-first") { settings.beginFirst = try switchValue(value, option: "--begin-first") }
        if let value = arguments.value("--intro") { settings.intro = try switchValue(value, option: "--intro") }
        if let value = arguments.value("--change-on-video-end") { settings.changeOnVideoEnd = try switchValue(value, option: "--change-on-video-end") }
        if let value = arguments.value("--change-while-paused") { settings.changeWhilePaused = try switchValue(value, option: "--change-while-paused") }
        return settings
    }

    static func describe(_ settings: PlaylistSettings) -> String {
        var parts = ["order \(settings.order.rawValue)"]
        switch settings.mode {
        case .timer: parts.append("changes every \(settings.intervalSeconds) s")
        case .daily: parts.append("changes daily at \(settings.times.joined(separator: ", "))")
        case .manual: parts.append("changes by hand")
        case .logon: parts.append("changes at every login")
        case .daytime: parts.append("changes by the time of the day")
        case .weekday: parts.append("changes by the day of the week")
        }
        parts.append(settings.transition == .fade ? "fade \(settings.transitionSeconds) s" : "no transition")
        if settings.beginFirst { parts.append("begins with the first") }
        if settings.intro { parts.append("the first only at the start") }
        if settings.changeOnVideoEnd { parts.append("changes when a video ends") }
        if settings.changeWhilePaused { parts.append("changes while paused") }
        return parts.joined(separator: ", ")
    }

    /// What `playlists show` and `playlists save` print in JSON mode.
    struct PlaylistDocument: Encodable {
        var playlist: Playlist
        /// One per entry, in order.
        var entries: [PlaylistEntry]
        /// The wallpapers of the entries, in order (an entry whose row has gone is left out).
        var items: [LibraryItem]
    }

    struct SavedDocument: Encodable {
        var playlist: Playlist
        var entries: [PlaylistEntry]
        /// A playlist of that name was there and was overwritten.
        var replaced: Bool
        /// Keys that were not added because the playlist was full.
        var overLimit: [String]
    }

    /// "0.25", "06:00" or "-" (no marker) as the fraction of the day.
    static func dayEnd(_ text: String) throws -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed == "-" || trimmed.isEmpty { return nil }
        if let time = PlaylistSettings.normalizedTime(trimmed) {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            return Double(parts[0] * 60 + parts[1]) / 1440
        }
        guard let fraction = Double(trimmed), fraction.isFinite, fraction > 0, fraction < 1 else {
            throw UsageError(message: "--day-ends takes fractions of the day above 0 and below 1, times such as 06:00, or - for no marker")
        }
        return fraction
    }

    static func entryLine(_ entry: PlaylistEntry) -> String {
        var line = "\(pad(String(entry.position), 4)) \(pad(entry.itemKey, 12)) \(pad(entry.kind ?? "-", 11)) \(entry.filesPresent ? "present" : "missing") "
        line += entry.title.flatMap { $0.isEmpty ? nil : $0 } ?? "(no title)"
        if let preset = entry.presetName { line += "  [preset \(preset)]" }
        if let end = entry.dayEnd {
            let minute = Int((end * 1440).rounded())
            line += String(format: "  [until %02d:%02d]", minute / 60, minute % 60)
        }
        return line
    }

    static func playlists(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--displays", "--repeat"], values: playlistValues)
        let store = try context.openStore()
        let action = arguments.positional.first ?? "list"
        let rest = Array(arguments.positional.dropFirst())
        let out = context.output
        let display = arguments.value("--display")

        /// The playlist a command names: `--display <uuid>` or one name.
        func target(_ names: [String], _ what: String) throws -> PlaylistRef {
            if let display {
                guard names.isEmpty else { throw UsageError(message: "playlists \(what) takes a name or --display, not both") }
                guard LibraryStore.isDisplayKey(display) else { throw UsageError(message: "--display needs the UUID of a display") }
                return .display(display)
            }
            guard names.count == 1 else { throw UsageError(message: "playlists \(what) needs one name or --display <uuid>") }
            return .saved(names[0])
        }
        func label(_ playlist: Playlist) -> String {
            playlist.kind == .display ? "display \(playlist.displayUUID ?? "?")\(playlist.name.isEmpty ? "" : " (\(playlist.name))")" : playlist.name
        }
        func require(_ ref: PlaylistRef) throws -> Playlist {
            guard let found = try store.playlist(ref) else { throw LibraryError.notFound("there is no such playlist: \(ref)") }
            return found
        }

        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "playlists list takes no arguments") }
            let all = try arguments.has("--displays") ? store.displayPlaylists() : store.playlists()
            try out.emit(all)
            for playlist in all {
                out.say("\(pad(String(playlist.itemCount), 5)) \(label(playlist))  (\(playlist.presentCount) with files; \(describe(playlist.settings)))")
            }
            out.say("\(all.count) playlist\(all.count == 1 ? "" : "s")")
        case "show":
            let playlist = try require(try target(rest, "show"))
            let entries = try store.entries(of: playlist.ref)
            try out.emit(PlaylistDocument(playlist: playlist, entries: entries, items: try store.items(in: playlist.ref)))
            out.say("\(label(playlist)): \(describe(playlist.settings))")
            for entry in entries { out.say(entryLine(entry)) }
            out.say("\(entries.count) entr\(entries.count == 1 ? "y" : "ies"), \(playlist.presentCount) with files")
        case "save":
            if let source = arguments.value("--from-display") {
                guard display == nil, rest.count == 1, playlistSettingNames.isDisjoint(with: arguments.values.keys), arguments.value("--day-ends") == nil else {
                    throw UsageError(message: "playlists save <name> --from-display <uuid> takes nothing else")
                }
                let saved = try store.saveDisplayPlaylist(display: source, as: rest[0])
                let entries = try store.entries(of: .saved(saved.playlist.name))
                try out.emit(SavedDocument(playlist: saved.playlist, entries: entries, replaced: saved.replaced, overLimit: []))
                out.say("\(saved.replaced ? "overwrote" : "saved") the playlist \(saved.playlist.name) with \(entries.count) entr\(entries.count == 1 ? "y" : "ies") (\(describe(saved.playlist.settings)))")
                return
            }
            let ref: PlaylistRef
            let keys: [String]
            if display != nil {
                ref = try target([], "save")
                keys = rest
            } else {
                guard let name = rest.first else { throw UsageError(message: "playlists save needs a name or --display <uuid>") }
                ref = .saved(name)
                keys = Array(rest.dropFirst())
            }
            let before = try store.playlist(ref)
            // A new saved playlist starts with Wallpaper Engine's defaults, as a display's does.
            let settings = try playlistSettings(from: arguments, base: before?.settings ?? PlaylistSettings.windowsDefaults)
            var markers: [Double?] = []
            if let text = arguments.value("--day-ends") {
                guard !keys.isEmpty else { throw UsageError(message: "--day-ends goes with the keys of the entries") }
                markers = try text.split(separator: ",", omittingEmptySubsequences: false).map { try dayEnd(String($0)) }
                guard markers.count <= keys.count else { throw UsageError(message: "--day-ends names more markers than there are entries") }
            }
            // One step of the store, all or nothing: a key that is not there, a marker in a mode
            // without markers, on the last entry or out of order is refused before anything is
            // written, and the playlist stays as it was.
            let saved = try store.savePlaylist(ref, settings: settings, keys: keys.isEmpty ? nil : keys, dayEnds: markers)
            let stored = saved.playlist
            let entries = saved.entries
            let overLimit = saved.overLimit
            try out.emit(SavedDocument(playlist: stored, entries: entries, replaced: saved.replaced, overLimit: overLimit))
            out.say("\(saved.replaced ? "changed" : "made") \(label(stored)): \(entries.count) entr\(entries.count == 1 ? "y" : "ies") (\(describe(stored.settings)))")
            if !overLimit.isEmpty {
                out.say("\(overLimit.count) key\(overLimit.count == 1 ? "" : "s") did not fit")
                out.raise(exitPartial)
            }
        case "load":
            guard rest.count == 1, let display else { throw UsageError(message: "playlists load needs a name and --display <uuid>") }
            let strip = try store.loadPlaylist(name: rest[0], intoDisplay: display)
            try out.emit(strip)
            out.say("loaded \(rest[0]) into the display \(display): \(strip.entries.count) entr\(strip.entries.count == 1 ? "y" : "ies")")
            if strip.overLimit > 0 {
                out.say("\(strip.overLimit) entr\(strip.overLimit == 1 ? "y" : "ies") did not fit (a playlist takes \(Playlist.maximumEntries))")
                out.raise(exitPartial)
            }
        case "create":
            guard rest.count == 1, display == nil else { throw UsageError(message: "playlists create needs one name") }
            let settings = try playlistSettings(from: arguments, base: PlaylistSettings())
            var keys: [String] = []
            if let collection = arguments.value("--from-collection") { keys = try store.items(inCollection: collection).map(\.key) }
            var created = try store.createPlaylist(name: rest[0], settings: settings)
            if !keys.isEmpty {
                try store.addToPlaylist(name: created.name, keys: keys)
                created = try store.requirePlaylist(name: created.name)
            }
            try out.emit(created)
            out.say("created the playlist \(created.name) with \(created.itemCount) item\(created.itemCount == 1 ? "" : "s") (\(describe(created.settings)))")
        case "set":
            let before = try require(try target(rest, "set"))
            let stored = try store.updatePlaylist(before.ref, settings: try playlistSettings(from: arguments, base: before.settings))
            try out.emit(try require(before.ref))
            out.say("\(label(before)): \(describe(stored))")
        case "delete":
            let ref = try target(rest, "delete")
            try store.deletePlaylist(ref)
            switch ref {
            case .saved(let name):
                try out.emit(["deleted": name])
                out.say("deleted the playlist \(name) (the items stay in the library)")
            case .display(let uuid):
                try out.emit(["deletedDisplay": uuid])
                out.say("took the playlist off the display \(uuid) (the items stay in the library)")
            }
        case "rename":
            guard rest.count == 2, display == nil else { throw UsageError(message: "playlists rename needs the old and the new name") }
            try store.renamePlaylist(from: rest[0], to: rest[1])
            try out.emit(["renamed": rest[1]])
            out.say("renamed \(rest[0]) to \(rest[1])")
        case "add", "remove":
            guard rest.count >= 2, display == nil else { throw UsageError(message: "playlists \(action) needs a name and item keys") }
            let keys = Array(rest.dropFirst())
            let count: Int
            if action == "add" {
                let result = try store.addToPlaylist(.saved(rest[0]), keys: keys, allowRepeats: arguments.has("--repeat"))
                count = result.added.count
                if !result.overLimit.isEmpty { out.raise(exitPartial) }
            } else {
                count = try store.removeFromPlaylist(name: rest[0], keys: keys)
            }
            try out.emit(["changed": count])
            out.say("\(count) item\(count == 1 ? "" : "s") \(action == "add" ? "added to" : "removed from") \(rest[0])")
        case "move":
            guard rest.count == 3, display == nil, let position = Int(rest[2]), position >= 1 else {
                throw UsageError(message: "playlists move needs a name, an item key and a position counted from 1")
            }
            let place = try store.movePlaylistItem(name: rest[0], key: rest[1], to: position - 1)
            try out.emit(["position": place + 1])
            out.say("\(rest[1]) is now number \(place + 1) of \(rest[0])")
        default:
            throw UsageError(message: "unknown playlists action \(action)")
        }
    }

    // MARK: filters

    /// What `filters get` and `filters set` print in JSON mode.
    struct FiltersDocument: Encodable {
        /// `browser.filterinfo.installed`, in Wallpaper Engine's shape.
        var installed: InstalledFilter
        /// `browser.viewiconsize`.
        var viewiconsize: String
        /// `browser.resultsperpage`.
        var resultsperpage: Int
        /// Whether the state hides anything.
        var filtering: Bool
    }

    struct FiltersPage: Encodable {
        var keys: [String]
        var filteredCount: Int
        var totalCount: Int
        var page: Int
        var pageCount: Int
        var perPage: Int
        var ratedCount: Int
        var filtering: Bool
    }

    static func groupAndTag(_ text: String, option: String) throws -> (InstalledFilter.Group, String) {
        guard let colon = text.firstIndex(of: ":"), let group = InstalledFilter.Group(rawValue: String(text[text.startIndex..<colon]).lowercased()) else {
            throw UsageError(message: "\(option) needs <group>:<tag>; groups: \(InstalledFilter.Group.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let tag = String(text[text.index(after: colon)...])
        // The tag as the group writes it, whatever the case on the command line.
        guard let known = group.names.first(where: { $0.lowercased() == tag.lowercased() }) else {
            throw UsageError(message: "\(group.rawValue) has no box \(tag); it has \(group.names.joined(separator: ", "))")
        }
        return (group, known)
    }

    static func filters(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--reset", "--favourites"],
                                      values: ["--state", "--sort", "--descending", "--on", "--off", "--only", "--not-only", "--view", "--per-page",
                                               "--page", "--search", "--collection"])
        let store = try context.openStore()
        let action = arguments.positional.first ?? "get"
        guard arguments.positional.count <= 1 else { throw UsageError(message: "filters takes one action: get, set or page") }
        let out = context.output

        func printState() throws {
            let filter = try store.installedFilter()
            let size = try store.tileSize()
            let perPage = try store.resultsPerPage()
            try out.emit(FiltersDocument(installed: filter, viewiconsize: size.rawValue, resultsperpage: perPage, filtering: filter.isFiltering))
            out.say("order \(filter.sort.rawValue)\(filter.descending ? ", descending" : ""); tiles \(size.rawValue); \(perPage) a page")
            for group in InstalledFilter.Group.allCases {
                let off = group.names.filter { !filter.isOn(group, $0) }
                if !off.isEmpty { out.say("\(group.rawValue): off \(off.joined(separator: ", "))") }
            }
            for (name, state) in filter.utilitytags.sorted(by: { $0.key < $1.key }) where state != 0 {
                out.say("only: \(state == 1 ? "" : "not ")\(name)")
            }
            out.say(filter.isFiltering ? "the state hides wallpapers" : "the state shows everything")
        }

        switch action {
        case "get":
            guard arguments.values.isEmpty, arguments.flags.isEmpty else { throw UsageError(message: "filters get takes no options") }
            try printState()
        case "set":
            var filter = try store.installedFilter()
            if let state = arguments.value("--state") {
                do {
                    filter = try InstalledFilter(json: state)
                } catch let error as LibraryError {
                    throw UsageError(message: "--state: \(error.description)")
                }
            }
            if arguments.has("--reset") { filter = filter.resettingFilters() }
            if let sort = arguments.value("--sort") {
                guard let parsed = InstalledFilter.Sort(rawValue: sort.lowercased()) else {
                    throw UsageError(message: "--sort must be one of \(InstalledFilter.Sort.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                filter.sort = parsed
            }
            if let descending = arguments.value("--descending") { filter.descending = try switchValue(descending, option: "--descending") }
            for (option, on) in [("--on", true), ("--off", false)] {
                for text in arguments.all(option) {
                    let (group, tag) = try groupAndTag(text, option: option)
                    filter[group][tag] = on
                }
            }
            for (option, state) in [("--only", 1), ("--not-only", 0)] {
                for text in arguments.all(option) {
                    guard let known = InstalledFilter.utilityNames.first(where: { $0.lowercased() == text.lowercased() }) else {
                        throw UsageError(message: "\(option) takes one of \(InstalledFilter.utilityNames.joined(separator: ", "))")
                    }
                    filter.utilitytags[known] = state == 0 ? nil : state
                }
            }
            var size: TileSize?
            if let view = arguments.value("--view") {
                guard let parsed = TileSize(rawValue: view.lowercased()) else { throw UsageError(message: "--view must be small, medium or large") }
                size = parsed
            }
            var perPage: Int?
            if let text = arguments.value("--per-page") {
                guard let parsed = Int(text), InstalledPageSize.choices.contains(parsed) else { throw UsageError(message: "--per-page must be 50, 100 or 200") }
                perPage = parsed
            }
            try store.setInstalledFilter(filter)
            if let size { try store.setTileSize(size) }
            if let perPage { try store.setResultsPerPage(perPage) }
            try printState()
        case "page":
            var query = InstalledQuery(filter: try store.installedFilter(), text: arguments.value("--search"), favouritesOnly: arguments.has("--favourites"),
                                       collection: arguments.value("--collection"), perPage: try store.resultsPerPage())
            if let page = try arguments.int("--page", range: 1...1_000_000) { query.page = page }
            let listing = try store.installedListing(query)
            try out.emit(FiltersPage(keys: listing.items.map(\.key), filteredCount: listing.filteredCount, totalCount: listing.totalCount, page: listing.page,
                                     pageCount: listing.pageCount, perPage: listing.perPage, ratedCount: listing.ratedCount, filtering: listing.isFiltering))
            for item in listing.items { out.say(itemLine(item)) }
            out.say("\(listing.filteredCount) of \(listing.totalCount); page \(listing.page) of \(listing.pageCount), \(listing.perPage) a page")
        default:
            throw UsageError(message: "unknown filters action \(action)")
        }
    }
}

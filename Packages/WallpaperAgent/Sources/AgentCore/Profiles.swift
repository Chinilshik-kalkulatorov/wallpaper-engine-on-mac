import Foundation

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Profiles»):
// Wallpaper Engine's «Сохранить профиль / Загрузить профиль». A profile is the layout plus, per
// display, a wallpaper or a playlist. The agent saves what shows now under a name, loads one the
// way a start restores (`showSavedState`), and deletes one; the window application keeps the
// profiles it lists in its library and writes them into the catalogue file
// (`agent-catalog.json`, `profiles`), from where the tray, the application rules and the hot keys
// find them by name.
//
// The shape (the request's `profile`, the reply's `profile`, the catalogue's entries, the saved
// state):
//
//     {"layout": "separate" | "clone" | "span",
//      "all": <entry>,                         (optional: every display without an entry of its own)
//      "displays": {"<display uuid>": <entry>}}
//
//     <entry> = {"wallpaper": {<what set takes: path, muted, properties, allowNetwork, options, engine, presetRoot>}}
//             | {"playlist": {<what set-playlist takes>}}
//             | {"none": true}                   (the display shows nothing)

/// What a profile holds for one display (or for every display).
public enum ProfileEntry: Equatable, Sendable {
    /// What `set` takes, kept as a playlist item whose key says nothing.
    case wallpaper(PlaylistItem)
    /// What `set-playlist` takes; its `start` is the item that showed when the profile was saved.
    case playlist(PlaylistSpec)
    /// The display shows nothing (the system wallpaper).
    case none

    /// The key the item of a wallpaper entry carries inside the agent.
    public static let itemKey = "profile"

    public static func parse(_ raw: Any) -> Result<ProfileEntry, Failure> {
        guard let object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "an entry of a profile must be an object with \"wallpaper\", \"playlist\" or \"none\""))
        }
        let named = ["wallpaper", "playlist", "none"].filter { object[$0] != nil && !(object[$0] is NSNull) }
        guard named.count == 1 else {
            return .failure(Failure(.badRequest, "an entry of a profile names exactly one of \"wallpaper\", \"playlist\" and \"none\""))
        }
        switch named[0] {
        case "wallpaper":
            switch LoadTarget.wallpaperItem(object["wallpaper"] as Any, key: itemKey) {
            case .success(let item): return .success(.wallpaper(item))
            case .failure(let failure): return .failure(failure.prefixed("wallpaper: "))
            }
        case "playlist":
            switch PlaylistSpec.parse(object["playlist"] as Any) {
            case .success(let spec): return .success(.playlist(spec))
            case .failure(let failure): return .failure(failure.prefixed("playlist: "))
            }
        default:
            guard let number = object["none"] as? NSNumber, ControlRequest.isBoolean(number), number.boolValue else {
                return .failure(Failure(.badRequest, "\"none\" of a profile entry takes true"))
            }
            return .success(.none)
        }
    }

    public var jsonObject: [String: Any] {
        switch self {
        case .wallpaper(let item):
            var object = item.jsonObject
            object["key"] = nil
            return ["wallpaper": object]
        case .playlist(let spec): return ["playlist": spec.jsonObject]
        case .none: return ["none": true]
        }
    }

    /// What a saved entry of the agent is as a profile entry: a wallpaper with everything it was
    /// set with, a playlist at the item it stands at, or nothing (an explicit stop).
    public init(entry: PersistedState.Entry) {
        if let runner = entry.playlist {
            var spec = runner.spec
            spec.start = runner.current
            self = .playlist(spec)
        } else if let path = entry.path {
            self = .wallpaper(PlaylistItem(key: Self.itemKey, path: path, muted: entry.muted, properties: entry.properties ?? [:],
                                           allowNetwork: entry.allowNetwork ?? false, options: entry.options ?? OptionChanges(),
                                           engine: entry.engine ?? SceneEngines.automatic, presetRoot: entry.presetRoot))
        } else {
            self = .none
        }
    }

    /// The saved entry a load makes of it. A playlist begins anew at its `start` (the item that
    /// showed when the profile was saved), with a fresh order and clock.
    public func entry(at reading: PlaylistClockReading, seed: UInt64, timeZone: TimeZone = .current) -> PersistedState.Entry {
        switch self {
        case .wallpaper(let item):
            return PersistedState.Entry(path: item.path, muted: item.muted, properties: item.properties.isEmpty ? nil : item.properties,
                                        allowNetwork: item.allowNetwork ? true : nil,
                                        engine: item.engine == SceneEngines.automatic ? nil : item.engine,
                                        options: item.options.isEmpty ? nil : item.options, presetRoot: item.presetRoot)
        case .playlist(let spec):
            return PersistedState.Entry(path: nil, playlist: PlaylistRunner(spec: spec, at: reading, seed: seed, timeZone: timeZone))
        case .none:
            return PersistedState.Entry(path: nil)
        }
    }

    /// For the log and the status: a path, a playlist's name, or "nothing".
    public var summary: String {
        switch self {
        case .wallpaper(let item): return item.path
        case .playlist(let spec): return "the playlist \"\(spec.name)\""
        case .none: return "nothing"
        }
    }
}

/// A profile: the layout, and per display (by its UUID) a wallpaper, a playlist or nothing.
public struct ProfileSpec: RequestShaped, Equatable, Sendable {
    public var layout: DisplayLayout
    /// For every display that has no entry of its own (in `clone` and `span`: the one wallpaper
    /// or playlist of every display).
    public var all: ProfileEntry?
    public var displays: [String: ProfileEntry]

    public init(layout: DisplayLayout = .separate, all: ProfileEntry? = nil, displays: [String: ProfileEntry] = [:]) {
        self.layout = layout
        self.all = all
        self.displays = displays
    }

    /// Most displays a profile names.
    public static let maximumDisplays = 32

    public static func parse(_ raw: Any) -> Result<ProfileSpec, Failure> {
        guard let object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "a profile must be an object with \"layout\", \"all\" and \"displays\""))
        }
        let known: Set<String> = ["layout", "all", "displays"]
        if let unknown = object.keys.sorted().first(where: { !known.contains($0) }) {
            return .failure(Failure(.badRequest, "a profile has no field \"\(unknown)\" (it has layout, all and displays)"))
        }
        var profile = ProfileSpec()
        if let rawLayout = object["layout"], !(rawLayout is NSNull) {
            guard let text = rawLayout as? String, let layout = DisplayLayout(rawValue: text) else {
                return .failure(Failure(.invalidProperty, "\"layout\" of a profile takes separate, clone or span"))
            }
            profile.layout = layout
        }
        if let rawAll = object["all"], !(rawAll is NSNull) {
            switch ProfileEntry.parse(rawAll) {
            case .success(let entry): profile.all = entry
            case .failure(let failure): return .failure(failure.prefixed("all: "))
            }
        }
        if let rawDisplays = object["displays"], !(rawDisplays is NSNull) {
            guard let displays = rawDisplays as? [String: Any] else {
                return .failure(Failure(.badRequest, "\"displays\" of a profile must be an object of display UUIDs and entries"))
            }
            guard displays.count <= maximumDisplays else {
                return .failure(Failure(.badRequest, "a profile names at most \(maximumDisplays) displays"))
            }
            for (uuid, rawEntry) in displays {
                guard !uuid.isEmpty, uuid.utf8.count <= 64, !uuid.unicodeScalars.contains(where: { $0.value < 0x20 }) else {
                    return .failure(Failure(.badRequest, "a display of a profile is named by its UUID"))
                }
                switch ProfileEntry.parse(rawEntry) {
                case .success(let entry): profile.displays[uuid] = entry
                case .failure(let failure): return .failure(failure.prefixed("displays.\(uuid): "))
                }
            }
        }
        return .success(profile)
    }

    public var jsonObject: [String: Any] {
        var object: [String: Any] = ["layout": layout.rawValue, "displays": displays.mapValues(\.jsonObject)]
        if let all { object["all"] = all.jsonObject }
        return object
    }

    /// How many entries show something.
    public var shownEntries: Int {
        func shows(_ entry: ProfileEntry?) -> Bool {
            guard let entry else { return false }
            if case .none = entry { return false }
            return true
        }
        return (shows(all) ? 1 : 0) + displays.values.filter(shows).count
    }

    /// What a load puts into the saved state: the layout, the entry for every display and the
    /// displays' own. `separate` is what the layout `separate` gets back when the owner returns to
    /// it from `clone` or `span` (the caller keeps the one the saved state had).
    public func snapshot(at reading: PlaylistClockReading, seed: UInt64, timeZone: TimeZone = .current,
                         separate: SavedWallpapers?) -> WallpaperSnapshot {
        let all = all.map { $0.entry(at: reading, seed: seed, timeZone: timeZone) }
        // In `clone` and `span` only the entry for every display counts (the saved state's rule).
        let displays = layout == .separate ? self.displays.mapValues { $0.entry(at: reading, seed: seed, timeZone: timeZone) } : [:]
        return WallpaperSnapshot(takenAt: reading.wall, all: all, displays: displays, layout: layout == .separate ? nil : layout,
                                 separate: layout == .separate ? nil : separate)
    }

    /// A name a profile can have: 1 to 100 characters, no control character.
    public static func nameProblem(_ name: String) -> String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "a profile needs a name" }
        if name.count > 100 { return "the name of a profile is longer than 100 characters" }
        if name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return "the name of a profile has a control character" }
        return nil
    }
}

/// A profile with its name, as the agent keeps it (`agent-state.json`, `profiles`) and as the
/// catalogue file lists it.
public struct NamedProfile: Codable, Equatable, Sendable {
    public var name: String
    public var profile: ProfileSpec

    public init(name: String, profile: ProfileSpec) {
        self.name = name
        self.profile = profile
    }
}

/// `state.profiles[]`: a profile the tray, the application rules and the hot keys can load.
public struct ProfileSummary: Codable, Equatable, Sendable {
    public var name: String
    public var layout: String
    /// How many of its entries show something.
    public var entries: Int
    /// `catalogue` (the window application's list, `agent-catalog.json`) or `agent` (saved
    /// through the agent and kept in its own state). A name in both is the catalogue's.
    public var origin: String

    public init(name: String, layout: String, entries: Int, origin: String) {
        self.name = name
        self.layout = layout
        self.entries = entries
        self.origin = origin
    }
}

/// What `{"request":"profile","action":...}` asks for (capability `profiles`).
public enum ProfileAction: String, Equatable, Sendable, CaseIterable {
    /// Keeps what shows now under the name (a profile of that name is replaced) and returns it in
    /// the reply's `profile`.
    case save
    /// Shows a profile: the one the request carries, or the one of that name (the catalogue's,
    /// then the agent's own).
    case load
    /// Forgets the agent's own profile of that name. Never an error.
    case delete
}

/// The profiles the agent can load by name: the catalogue's first, then its own.
public enum ProfileBook {
    public static let maximumOwn = 100

    public static func merged(catalogue: [NamedProfile], own: [NamedProfile]) -> [(profile: NamedProfile, origin: String)] {
        var result = catalogue.map { ($0, "catalogue") }
        let names = Set(catalogue.map(\.name))
        result += own.filter { !names.contains($0.name) }.map { ($0, "agent") }
        return result
    }

    public static func find(_ name: String, catalogue: [NamedProfile], own: [NamedProfile]) -> NamedProfile? {
        catalogue.first { $0.name == name } ?? own.first { $0.name == name }
    }

    public static func summaries(catalogue: [NamedProfile], own: [NamedProfile]) -> [ProfileSummary] {
        merged(catalogue: catalogue, own: own).map {
            ProfileSummary(name: $0.profile.name, layout: $0.profile.profile.layout.rawValue, entries: $0.profile.profile.shownEntries,
                           origin: $0.origin)
        }
    }

    /// The own list after a save: the profile of that name replaced in its place, or added at the end.
    public static func saving(_ profile: NamedProfile, into own: [NamedProfile]) -> Result<[NamedProfile], Failure> {
        var list = own
        if let index = list.firstIndex(where: { $0.name == profile.name }) {
            list[index] = profile
            return .success(list)
        }
        guard list.count < maximumOwn else {
            return .failure(Failure(.invalidProperty, "the agent keeps at most \(maximumOwn) profiles of its own; delete one first"))
        }
        list.append(profile)
        return .success(list)
    }
}

/// What an application rule or a hot key loads: a wallpaper (what `set` takes, or a path), a
/// playlist (by its name in the catalogue, or what `set-playlist` takes) or a profile (by name, or
/// the profile itself).
public enum LoadTarget: Equatable, Sendable {
    case wallpaper(PlaylistItem)
    case playlistNamed(String)
    case playlist(PlaylistSpec)
    case profileNamed(String)
    case profile(ProfileSpec)

    public enum Kind: String, Sendable { case wallpaper, playlist, profile }

    /// The key of the item of a wallpaper target.
    public static let itemKey = "load"

    /// A wallpaper: an absolute path, or an object with what `set` takes.
    public static func wallpaperItem(_ raw: Any, key: String) -> Result<PlaylistItem, Failure> {
        if let path = raw as? String {
            return PlaylistItem.parse(["key": key, "path": path])
        }
        guard var object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "a wallpaper is an absolute path or an object with what set takes"))
        }
        object["key"] = key
        // `muted` defaults to true in `set`, and here as well.
        return PlaylistItem.parse(object)
    }

    public static func parse(_ raw: Any, kind: Kind) -> Result<LoadTarget, Failure> {
        switch kind {
        case .wallpaper:
            return wallpaperItem(raw, key: itemKey).map { .wallpaper($0) }
        case .playlist:
            if let name = raw as? String {
                guard !name.isEmpty, name.count <= 200 else { return .failure(Failure(.badRequest, "the name of a playlist must be 1 to 200 characters")) }
                return .success(.playlistNamed(name))
            }
            return PlaylistSpec.parse(raw).map { .playlist($0) }
        case .profile:
            if let name = raw as? String {
                if let problem = ProfileSpec.nameProblem(name) { return .failure(Failure(.badRequest, problem)) }
                return .success(.profileNamed(name))
            }
            return ProfileSpec.parse(raw).map { .profile($0) }
        }
    }

    public var kind: Kind {
        switch self {
        case .wallpaper: return .wallpaper
        case .playlistNamed, .playlist: return .playlist
        case .profileNamed, .profile: return .profile
        }
    }

    public var jsonValue: Any {
        switch self {
        case .wallpaper(let item):
            var object = item.jsonObject
            object["key"] = nil
            return object
        case .playlistNamed(let name), .profileNamed(let name): return name
        case .playlist(let spec): return spec.jsonObject
        case .profile(let profile): return profile.jsonObject
        }
    }

    /// For the log and the status.
    public var summary: String {
        switch self {
        case .wallpaper(let item): return item.path
        case .playlistNamed(let name): return "the playlist \"\(name)\""
        case .playlist(let spec): return "the playlist \"\(spec.name)\""
        case .profileNamed(let name): return "the profile \"\(name)\""
        case .profile: return "a profile"
        }
    }
}

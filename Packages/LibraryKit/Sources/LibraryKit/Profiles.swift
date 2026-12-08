import Foundation

// Profiles, hot keys, application rules and the first-run wizard (increment 11 contract, round
// 3). The library keeps them; the window turns them into the agent's requests (`set`,
// `set-playlist`, `set-layout`, `set-hotkeys`, `set-app-rules`) and into the catalogue file.
// Shapes follow Wallpaper Engine 2.8.42 as the research of 2026-12-01 read its interface code
// (`content/reports/research11/behaviour/report.txt`).

// MARK: Profiles

/// A profile («Сохранить профиль» / «Загрузить профиль»): the layout of the displays and, per
/// display, a wallpaper or a playlist. Saving under a name that exists overwrites it, as in
/// Wallpaper Engine.
public struct WallpaperProfile: Codable, Sendable, Equatable, Identifiable {
    /// The agent's layouts (`set-layout`).
    public enum Layout: String, Codable, Sendable, CaseIterable {
        case separate, clone, span
    }

    /// One entry of a playlist kept in a profile (a copy, so that a later change of the saved
    /// playlist does not change the profile).
    public struct PlaylistEntry: Codable, Sendable, Equatable {
        public var itemKey: String
        public var presetName: String?
        public var dayEnd: Double?

        public init(itemKey: String, presetName: String? = nil, dayEnd: Double? = nil) {
            self.itemKey = itemKey
            self.presetName = presetName
            self.dayEnd = dayEnd
        }
    }

    public struct Playlist: Codable, Sendable, Equatable {
        /// The name of the saved playlist it came from, "" when none.
        public var name: String
        public var settings: PlaylistSettings
        public var entries: [PlaylistEntry]

        public init(name: String = "", settings: PlaylistSettings, entries: [PlaylistEntry]) {
            self.name = name
            self.settings = settings
            self.entries = entries
        }
    }

    /// What one display shows: a wallpaper (with a local preset) or a playlist, or nothing.
    public struct Display: Codable, Sendable, Equatable {
        /// The display's key as the library keeps it (a UUID in capitals, or `id:<n>`), or
        /// `all` for what the layouts clone and span show on every display.
        public var display: String
        public var wallpaper: String?
        public var presetName: String?
        public var playlist: Playlist?

        public init(display: String, wallpaper: String? = nil, presetName: String? = nil, playlist: Playlist? = nil) {
            self.display = display
            self.wallpaper = wallpaper
            self.presetName = presetName
            self.playlist = playlist
        }

        public static let allDisplays = "all"
    }

    public var id: Int64
    public var name: String
    public var layout: Layout
    public var displays: [Display]
    public var createdAt: Int64
    public var updatedAt: Int64

    /// At most this many displays in one profile.
    public static let maximumDisplays = 16
}

/// What `loadProfile` did.
public struct ProfileLoad: Codable, Sendable, Equatable {
    public var profile: WallpaperProfile
    /// The playlists of the displays as they are now (one per display the profile gives a playlist).
    public var strips: [PlaylistStrip]
    /// Item keys the profile names that the library no longer holds (left out of the playlists;
    /// a wallpaper of a display that is missing is reported, not shown).
    public var missingKeys: [String]
}

extension LibraryStore {
    static func profile(from row: SQLRow) -> WallpaperProfile {
        WallpaperProfile(id: row.int("id") ?? 0, name: row.string("name") ?? "",
                         layout: WallpaperProfile.Layout(rawValue: row.string("layout") ?? "") ?? .separate,
                         displays: JSONText.decode([WallpaperProfile.Display].self, from: row.string("displays")) ?? [],
                         createdAt: row.int("created_at") ?? 0, updatedAt: row.int("updated_at") ?? 0)
    }

    func findProfileID(named name: String) throws -> Int64? {
        let wanted = LibraryStore.playlistNameKey(name)
        for row in try database.query("SELECT id, name FROM profiles") {
            if let id = row.int("id"), LibraryStore.playlistNameKey(row.string("name") ?? "") == wanted { return id }
        }
        return nil
    }

    /// Every profile, by name.
    public func profiles() throws -> [WallpaperProfile] {
        try locked {
            try database.query("SELECT * FROM profiles").map(LibraryStore.profile(from:))
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// The profile with this name (case ignored), or nil.
    public func profile(name: String) throws -> WallpaperProfile? {
        try locked {
            guard let id = try findProfileID(named: name) else { return nil }
            return try database.query("SELECT * FROM profiles WHERE id = ?", [.integer(id)]).first.map(LibraryStore.profile(from:))
        }
    }

    static func validProfileDisplays(_ displays: [WallpaperProfile.Display], layout: WallpaperProfile.Layout) throws -> [WallpaperProfile.Display] {
        guard displays.count <= WallpaperProfile.maximumDisplays else { throw LibraryError.invalid("a profile holds at most \(WallpaperProfile.maximumDisplays) displays") }
        var seen: Set<String> = []
        var result: [WallpaperProfile.Display] = []
        for var entry in displays {
            if entry.display != WallpaperProfile.Display.allDisplays { entry.display = try validDisplayKey(entry.display) }
            guard seen.insert(entry.display).inserted else { throw LibraryError.invalid("the display \(entry.display) is named twice in the profile") }
            guard !(entry.wallpaper != nil && entry.playlist != nil) else {
                throw LibraryError.invalid("a display of a profile shows a wallpaper or a playlist, not both")
            }
            if let playlist = entry.playlist {
                entry.playlist?.settings = try playlist.settings.validated()
                guard playlist.entries.count <= Playlist.maximumEntries else { throw LibraryError.invalid("a playlist takes at most \(Playlist.maximumEntries) entries") }
            }
            if entry.wallpaper == nil { entry.presetName = nil }
            result.append(entry)
        }
        if layout != .separate, result.count > 1 {
            throw LibraryError.invalid("with the layout \(layout.rawValue) a profile holds one entry for every display")
        }
        return result
    }

    /// «Сохранить профиль»: stores the profile under this name; a profile of the same name (case
    /// ignored) is overwritten («Если профиль с таким именем уже существует, он будет
    /// перезаписан.»). Every key a display names must be in the library. Returns the profile and
    /// whether one was replaced.
    @discardableResult
    public func saveProfile(name: String, layout: WallpaperProfile.Layout, displays: [WallpaperProfile.Display]) throws -> (profile: WallpaperProfile, replaced: Bool) {
        try locked {
            let name = try LibraryStore.validName(name, what: "a profile")
            let displays = try LibraryStore.validProfileDisplays(displays, layout: layout)
            for entry in displays {
                if let key = entry.wallpaper { _ = try requireItem(key: key) }
                for playlistEntry in entry.playlist?.entries ?? [] { _ = try requireItem(key: playlistEntry.itemKey) }
            }
            let now = nowSeconds
            let text = JSONText.encode(displays)
            return try database.transaction {
                if let id = try findProfileID(named: name) {
                    try database.run("UPDATE profiles SET name = ?, layout = ?, displays = ?, updated_at = ? WHERE id = ?",
                                     [.text(name), .text(layout.rawValue), .text(text), .integer(now), .integer(id)])
                    guard let stored = try database.query("SELECT * FROM profiles WHERE id = ?", [.integer(id)]).first.map(LibraryStore.profile(from:)) else {
                        throw LibraryError.database("the profile \(name) was not stored")
                    }
                    return (stored, true)
                }
                try database.run("INSERT INTO profiles(name, layout, displays, created_at, updated_at) VALUES(?, ?, ?, ?, ?)",
                                 [.text(name), .text(layout.rawValue), .text(text), .integer(now), .integer(now)])
                guard let stored = try database.query("SELECT * FROM profiles WHERE id = last_insert_rowid()").first.map(LibraryStore.profile(from:)) else {
                    throw LibraryError.database("the profile \(name) was not stored")
                }
                return (stored, false)
            }
        }
    }

    /// The entry of a profile for a display that plays its own playlist now: a copy of the
    /// display's playlist (`kind` display) with its entries, presets and markers. Nil when the
    /// display has no playlist or it is empty.
    public func profileDisplay(fromDisplayPlaylist display: String) throws -> WallpaperProfile.Display? {
        try locked {
            let key = try LibraryStore.validDisplayKey(display)
            let strip = try strip(display: key)
            guard let playlist = strip.playlist, !strip.entries.isEmpty else { return nil }
            return WallpaperProfile.Display(display: key, playlist: WallpaperProfile.Playlist(
                name: playlist.name, settings: playlist.settings,
                entries: strip.entries.map { WallpaperProfile.PlaylistEntry(itemKey: $0.itemKey, presetName: $0.presetName, dayEnd: $0.dayEnd) }))
        }
    }

    /// «Загрузить профиль»: the profile, with the playlist of every display it gives a playlist
    /// made a copy of the profile's (entries, presets, markers, settings). The window then sends
    /// `set-layout`, and per display `set` or `set-playlist` (Wallpaper Engine takes the
    /// wallpapers off every display first). Entries whose wallpaper the library no longer holds
    /// are left out and named in `missingKeys`.
    public func loadProfile(name: String) throws -> ProfileLoad {
        try locked {
            guard let profile = try profile(name: name) else { throw LibraryError.notFound("no profile named \(name)") }
            var strips: [PlaylistStrip] = []
            var missing: [String] = []
            try database.transaction {
                for entry in profile.displays {
                    if let key = entry.wallpaper, try item(key: key) == nil, !missing.contains(key) { missing.append(key) }
                    guard let playlist = entry.playlist, entry.display != WallpaperProfile.Display.allDisplays else { continue }
                    var kept: [TransferredEntry] = []
                    for item in playlist.entries {
                        if try self.item(key: item.itemKey) == nil {
                            if !missing.contains(item.itemKey) { missing.append(item.itemKey) }
                            continue
                        }
                        kept.append(TransferredEntry(key: item.itemKey, presetName: item.presetName, dayEnd: item.dayEnd))
                    }
                    _ = try clearPlaylist(.display(entry.display))
                    let saved = try savePlaylist(.display(entry.display), settings: playlist.settings)
                    try database.run("UPDATE playlists SET name = ? WHERE id = ?", [.text(playlist.name), .integer(saved.playlist.id)])
                    try setTransferredEntries(playlistID: saved.playlist.id, kept)
                    strips.append(try strip(display: entry.display))
                }
            }
            return ProfileLoad(profile: profile, strips: strips, missingKeys: missing)
        }
    }

    /// «Удалить» in the list of profiles (at once, without a question, as in Wallpaper Engine);
    /// its hot key goes too. Throws `notFound`.
    public func deleteProfile(name: String) throws {
        try locked {
            guard let id = try findProfileID(named: name) else { throw LibraryError.notFound("no profile named \(name)") }
            let stored = try database.query("SELECT name FROM profiles WHERE id = ?", [.integer(id)]).first?.string("name") ?? name
            try database.run("DELETE FROM profiles WHERE id = ?", [.integer(id)])
            try dropHotkeys { $0.action == .profile && LibraryStore.playlistNameKey($0.value ?? "") == LibraryStore.playlistNameKey(stored) }
            try dropAppRules { $0.action == .loadprofile && LibraryStore.playlistNameKey($0.target ?? "") == LibraryStore.playlistNameKey(stored) }
        }
    }

    /// Renames a profile; its hot key and application rules follow the new name.
    public func renameProfile(from old: String, to new: String) throws {
        try locked {
            guard let id = try findProfileID(named: old) else { throw LibraryError.notFound("no profile named \(old)") }
            let name = try LibraryStore.validName(new, what: "a profile")
            if let other = try findProfileID(named: name), other != id { throw LibraryError.invalid("a profile named \(name) already exists") }
            let stored = try database.query("SELECT name FROM profiles WHERE id = ?", [.integer(id)]).first?.string("name") ?? old
            try database.run("UPDATE profiles SET name = ?, updated_at = ? WHERE id = ?", [.text(name), .integer(nowSeconds), .integer(id)])
            var keys = try hotkeys()
            for index in keys.indices where keys[index].action == .profile && LibraryStore.playlistNameKey(keys[index].value ?? "") == LibraryStore.playlistNameKey(stored) {
                keys[index].value = name
            }
            try setMeta(HotkeyList.metaKey, JSONText.encode(keys))
            var rules = try appRules()
            for index in rules.indices where rules[index].action == .loadprofile && LibraryStore.playlistNameKey(rules[index].target ?? "") == LibraryStore.playlistNameKey(stored) {
                rules[index].target = name
            }
            try setMeta(AppRuleList.metaKey, JSONText.encode(rules))
        }
    }
}

// MARK: Hot keys

/// One global hot key (Wallpaper Engine's `shared.hotkeys[]` `{action, keys, value?, location?}`,
/// with macOS key codes). The agent registers them (capability `hotkeys`); a test agent never does.
public struct Hotkey: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable, CaseIterable {
        // «Воспроизведение»
        case pause, stop, mute, nextwallpaper
        // «Общее» (without «Скрыть ярлыки рабочего стола» and «Сделать снимок экрана»: not in 1.0.0)
        case togglerecord, screensaver
        // «Окна» (without «Редактор»)
        case windowbrowser, windowsettings
        // Assigned in the window: «Выбрать обои / плейлист / профиль»
        case wallpaper, playlist, profile

        /// Russian label of Wallpaper Engine's hot key dialog.
        public var title: String {
            switch self {
            case .pause: return "Приостановить обои"
            case .stop: return "Остановить обои"
            case .mute: return "Заглушить обои"
            case .nextwallpaper: return "Следующие обои"
            case .togglerecord: return "Переключение записи звука"
            case .screensaver: return "Запустить заставку"
            case .windowbrowser: return "Обзор обоев"
            case .windowsettings: return "Настройки"
            case .wallpaper: return "Выбрать обои"
            case .playlist: return "Выбрать плейлист"
            case .profile: return "Выбрать профиль"
            }
        }

        /// The action needs a `value`: an item key, a saved playlist's name or a profile's name.
        public var needsValue: Bool { self == .wallpaper || self == .playlist || self == .profile }
    }

    public enum Modifier: String, Codable, Sendable, CaseIterable, Comparable {
        case control, option, shift, command

        /// Carbon's mask for `RegisterEventHotKey` (controlKey, optionKey, shiftKey, cmdKey).
        public var carbonMask: UInt32 {
            switch self {
            case .command: return 1 << 8
            case .shift: return 1 << 9
            case .option: return 1 << 11
            case .control: return 1 << 12
            }
        }

        public var symbol: String {
            switch self {
            case .control: return "⌃"
            case .option: return "⌥"
            case .shift: return "⇧"
            case .command: return "⌘"
            }
        }

        public static func < (left: Modifier, right: Modifier) -> Bool {
            (allCases.firstIndex(of: left) ?? 0) < (allCases.firstIndex(of: right) ?? 0)
        }
    }

    public var action: Action
    /// The macOS virtual key code (0...127).
    public var keyCode: Int
    /// Sorted, each once.
    public var modifiers: [Modifier]
    /// For `wallpaper`: the item key; `playlist`: the saved playlist's name; `profile`: the profile's name.
    public var value: String?
    /// For `wallpaper` and `playlist`: the display it acts on (its key); nil: the selected display.
    public var location: String?
    /// The name shown in the list (the wallpaper's title); nil for the fixed actions.
    public var title: String?

    public init(action: Action, keyCode: Int, modifiers: [Modifier], value: String? = nil, location: String? = nil, title: String? = nil) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = Array(Set(modifiers)).sorted()
        self.value = value
        self.location = location
        self.title = title
    }

    /// F1 to F20 (Wallpaper Engine accepts a function key without a modifier: «Shift + F1»,
    /// and a function key alone).
    public static let functionKeyCodes: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    /// The combination as a text, e.g. «⌃⇧B» (key names are the window's; here the code).
    public var combination: String { modifiers.map(\.symbol).joined() + "#\(keyCode)" }

    /// The Carbon modifier mask of all modifiers.
    public var carbonModifiers: UInt32 { modifiers.reduce(0) { $0 | $1.carbonMask } }

    /// The same keys as another hot key.
    public func sameKeys(as other: Hotkey) -> Bool { keyCode == other.keyCode && Set(modifiers) == Set(other.modifiers) }

    /// The same target as another (action, value, location): a later assignment replaces it.
    public func sameTarget(as other: Hotkey) -> Bool {
        action == other.action && LibraryStore.playlistNameKey(value ?? "") == LibraryStore.playlistNameKey(other.value ?? "") && location == other.location
    }

    /// «Горячие клавиши должны содержать Ctrl, Shift, Alt» (here also ⌘): a modifier, or a
    /// function key. Nil when valid, else the reason in Russian.
    public var problem: String? {
        guard (0...127).contains(keyCode) else { return "Неизвестная клавиша" }
        if modifiers.isEmpty, !Hotkey.functionKeyCodes.contains(keyCode) {
            return "Горячие клавиши должны содержать Ctrl, Shift, Alt или ⌘. Примеры: Shift + Ctrl + B, Shift + F1."
        }
        if action.needsValue, (value ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "Не выбрано, что включает клавиша" }
        if !action.needsValue, value != nil { return "Это действие не берёт значения" }
        return nil
    }
}

/// The groups of the hot key dialog in Wallpaper Engine's order.
public enum HotkeyList {
    public static let metaKey = "hotkeys"
    public static let groups: [(title: String, actions: [Hotkey.Action])] = [
        ("Воспроизведение", [.pause, .stop, .mute, .nextwallpaper]),
        ("Общее", [.togglerecord, .screensaver]),
        ("Окна", [.windowbrowser, .windowsettings]),
        ("Сменить обои", [.wallpaper, .playlist, .profile]),
    ]
    public static let assignedInBrowserText = "Обоям, плейлистам и профилям можно назначить горячие клавиши в обозревателе обоев."
    public static let maximumCount = 200
}

/// What `setHotkey` did.
public struct HotkeyChange: Sendable, Equatable {
    public var hotkeys: [Hotkey]
    /// Hot keys of other actions with the same keys, removed (Wallpaper Engine does the same).
    public var displaced: [Hotkey]
    /// The earlier hot key of the same target, replaced.
    public var replaced: Hotkey?
}

extension LibraryStore {
    /// Every hot key (`meta` `hotkeys`). A stored text that cannot be read gives none.
    public func hotkeys() throws -> [Hotkey] {
        try locked { JSONText.decode([Hotkey].self, from: try meta(HotkeyList.metaKey)) ?? [] }
    }

    /// Replaces the whole list. Each must be valid and no two may share their keys or their target.
    public func setHotkeys(_ list: [Hotkey]) throws {
        guard list.count <= HotkeyList.maximumCount else { throw LibraryError.invalid("at most \(HotkeyList.maximumCount) hot keys") }
        var normal: [Hotkey] = []
        for key in list {
            let key = Hotkey(action: key.action, keyCode: key.keyCode, modifiers: key.modifiers, value: key.value, location: try key.location.map { try LibraryStore.validDisplayKey($0) }, title: key.title)
            if let problem = key.problem { throw LibraryError.invalid(problem) }
            if normal.contains(where: { $0.sameKeys(as: key) }) { throw LibraryError.invalid("two hot keys share the keys \(key.combination)") }
            if normal.contains(where: { $0.sameTarget(as: key) }) { throw LibraryError.invalid("two hot keys do the same (\(key.action.rawValue))") }
            normal.append(key)
        }
        try locked { try setMeta(HotkeyList.metaKey, JSONText.encode(normal)) }
    }

    /// Assigns one hot key: the earlier key of the same target is replaced, and a key of another
    /// action with the same combination is removed (as in Wallpaper Engine).
    @discardableResult
    public func setHotkey(_ hotkey: Hotkey) throws -> HotkeyChange {
        try locked {
            let key = Hotkey(action: hotkey.action, keyCode: hotkey.keyCode, modifiers: hotkey.modifiers, value: hotkey.value,
                             location: try hotkey.location.map { try LibraryStore.validDisplayKey($0) }, title: hotkey.title)
            if let problem = key.problem { throw LibraryError.invalid(problem) }
            var list = try hotkeys()
            let replaced = list.first { $0.sameTarget(as: key) }
            let displaced = list.filter { $0.sameKeys(as: key) && !$0.sameTarget(as: key) }
            list.removeAll { $0.sameTarget(as: key) || $0.sameKeys(as: key) }
            list.append(key)
            try setHotkeys(list)
            return HotkeyChange(hotkeys: list, displaced: displaced, replaced: replaced)
        }
    }

    /// «Удалить горячую клавишу»; returns how many were removed.
    @discardableResult
    public func removeHotkey(action: Hotkey.Action, value: String? = nil, location: String? = nil) throws -> Int {
        let probe = Hotkey(action: action, keyCode: 0, modifiers: [], value: value, location: location)
        var removed = 0
        try locked {
            var list = try hotkeys()
            let before = list.count
            list.removeAll { $0.sameTarget(as: probe) }
            removed = before - list.count
            if removed > 0 { try setMeta(HotkeyList.metaKey, JSONText.encode(list)) }
        }
        return removed
    }

    /// The hot key of a target, if any.
    public func hotkey(action: Hotkey.Action, value: String? = nil, location: String? = nil) throws -> Hotkey? {
        let probe = Hotkey(action: action, keyCode: 0, modifiers: [], value: value, location: location)
        return try hotkeys().first { $0.sameTarget(as: probe) }
    }

    func dropHotkeys(where predicate: (Hotkey) -> Bool) throws {
        let list = try hotkeys()
        let kept = list.filter { !predicate($0) }
        if kept.count != list.count { try setMeta(HotkeyList.metaKey, JSONText.encode(kept)) }
    }
}

// MARK: Application rules

/// One application rule (capability `app-rules`: `set-app-rules {rules:[{app, name, condition,
/// action, target}]}`). The first rule that matches wins and overrides the playback lists.
public struct AppRule: Codable, Sendable, Equatable {
    public enum Condition: String, Codable, Sendable, CaseIterable {
        case running, focused, covered, fullscreen, playingaudio

        public var title: String {
            switch self {
            case .running: return "Запущено"
            case .focused: return "Выбрано"
            case .covered: return "Развёрнуто"
            case .fullscreen: return "В полный экран"
            case .playingaudio: return "Воспроизводит аудио"
            }
        }

        /// The actions Wallpaper Engine offers for the condition: no «Продолжать работу» while
        /// merely running, no «Остановить» for sound, «Приостановить все» only for the window
        /// conditions (and only with several displays; the window decides that).
        public var actions: [Action] {
            switch self {
            case .running: return [.mute, .pause, .stop, .loadwallpaper, .loadplaylist, .loadprofile]
            case .playingaudio: return [.run, .mute, .pause, .loadwallpaper, .loadplaylist, .loadprofile]
            case .focused, .covered, .fullscreen: return Action.allCases
            }
        }
    }

    public enum Action: String, Codable, Sendable, CaseIterable {
        case run, mute, pause, pauseall, stop, loadwallpaper, loadplaylist, loadprofile

        public var title: String {
            switch self {
            case .run: return "Продолжать работу"
            case .mute: return "Заглушить"
            case .pause: return "Пауза"
            case .pauseall: return "Приостановить все"
            case .stop: return "Остановить (освободить память)"
            case .loadwallpaper: return "Загрузить обои"
            case .loadplaylist: return "Загрузить плейлист"
            case .loadprofile: return "Загрузить профиль"
            }
        }

        /// `loadwallpaper` takes an item key, `loadplaylist` a saved playlist's name,
        /// `loadprofile` a profile's name.
        public var needsTarget: Bool { self == .loadwallpaper || self == .loadplaylist || self == .loadprofile }
    }

    /// The application's bundle identifier.
    public var app: String
    /// Its name as shown.
    public var name: String
    public var condition: Condition
    public var action: Action
    public var target: String?

    public init(app: String, name: String, condition: Condition = .running, action: Action = .pause, target: String? = nil) {
        self.app = app
        self.name = name
        self.condition = condition
        self.action = action
        self.target = target
    }

    /// A bundle identifier: 1 to 255 bytes of letters, digits, `.`, `-` and `_`.
    public static func isBundleIdentifier(_ text: String) -> Bool {
        let bytes = text.utf8
        return !bytes.isEmpty && bytes.count <= 255 && bytes.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x2D || $0 == 0x5F }
    }

    /// 1 to 200 characters and no control character (U+0000 to U+001F, U+007F), as the agent
    /// takes it.
    public static func isValidName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 200 && !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// Nil when the rule is valid, else the reason.
    public var problem: String? {
        guard AppRule.isBundleIdentifier(app) else { return "the application is named by its bundle identifier" }
        // The agent's rule for `name` (WallpaperAgent `AppRule.parse`): it refuses the whole list
        // for one bad name.
        guard AppRule.isValidName(name) else { return "the name of a rule is the application's name, 1 to 200 characters without control characters" }
        guard condition.actions.contains(action) else { return "the action \(action.rawValue) is not offered for the condition \(condition.rawValue)" }
        if action.needsTarget, (target ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "the action \(action.rawValue) needs a target" }
        if !action.needsTarget, target != nil { return "the action \(action.rawValue) takes no target" }
        return nil
    }

    /// «Правило для приложения {name} сейчас активно и перекрывает ваши настройки обоев.»
    public static func activeBanner(name: String) -> String {
        "Правило для приложения \(name) сейчас активно и перекрывает ваши настройки обоев."
    }
}

public enum AppRuleList {
    public static let metaKey = "apprules"
    public static let maximumCount = 100
}

extension LibraryStore {
    /// The rules in order (`meta` `apprules`); the first that matches wins.
    public func appRules() throws -> [AppRule] {
        try locked { JSONText.decode([AppRule].self, from: try meta(AppRuleList.metaKey)) ?? [] }
    }

    /// Replaces the list. Every rule must be valid; the target of a rule that is new or changed
    /// must exist (a `loadwallpaper` target in the library, a `loadplaylist` target a saved
    /// playlist, a `loadprofile` target a profile). A rule already stored unchanged is not
    /// checked again, so one whose target went some other way does not block the editor; such
    /// rules are listed by `staleAppRules()`.
    public func setAppRules(_ rules: [AppRule]) throws {
        guard rules.count <= AppRuleList.maximumCount else { throw LibraryError.invalid("at most \(AppRuleList.maximumCount) application rules") }
        try locked {
            let stored = try appRules()
            for rule in rules {
                if let problem = rule.problem { throw LibraryError.invalid(problem) }
                if stored.contains(rule) { continue }
                switch rule.action {
                case .loadwallpaper: _ = try requireItem(key: rule.target ?? "")
                case .loadplaylist: guard try findPlaylistID(named: rule.target ?? "") != nil else { throw LibraryError.notFound("no playlist named \(rule.target ?? "")") }
                case .loadprofile: guard try findProfileID(named: rule.target ?? "") != nil else { throw LibraryError.notFound("no profile named \(rule.target ?? "")") }
                default: break
                }
            }
            try setMeta(AppRuleList.metaKey, JSONText.encode(rules))
        }
    }

    /// «Создать новое правило»: the new rule goes first (as in Wallpaper Engine).
    @discardableResult
    public func addAppRule(_ rule: AppRule) throws -> [AppRule] {
        try locked {
            let rules = [rule] + (try appRules())
            try setAppRules(rules)
            return rules
        }
    }

    /// «Редактировать»: replaces the rule at `index`.
    @discardableResult
    public func replaceAppRule(at index: Int, with rule: AppRule) throws -> [AppRule] {
        try locked {
            var rules = try appRules()
            guard rules.indices.contains(index) else { throw LibraryError.notFound("no application rule at \(index)") }
            rules[index] = rule
            try setAppRules(rules)
            return rules
        }
    }

    /// «Удалить» (at once, without a question).
    @discardableResult
    public func removeAppRule(at index: Int) throws -> [AppRule] {
        try locked {
            var rules = try appRules()
            guard rules.indices.contains(index) else { throw LibraryError.notFound("no application rule at \(index)") }
            rules.remove(at: index)
            try setMeta(AppRuleList.metaKey, JSONText.encode(rules))
            return rules
        }
    }

    /// Moves a rule (the order decides which matches first).
    @discardableResult
    public func moveAppRule(from index: Int, to newIndex: Int) throws -> [AppRule] {
        try locked {
            var rules = try appRules()
            guard rules.indices.contains(index) else { throw LibraryError.notFound("no application rule at \(index)") }
            let rule = rules.remove(at: index)
            rules.insert(rule, at: min(max(0, newIndex), rules.count))
            try setMeta(AppRuleList.metaKey, JSONText.encode(rules))
            return rules
        }
    }

    /// The indexes of the rules whose target is gone (an item no longer in the library, a
    /// playlist or a profile that no longer exists). The window marks them; the agent should not
    /// be sent them.
    public func staleAppRules() throws -> [Int] {
        try locked {
            var stale: [Int] = []
            for (index, rule) in try appRules().enumerated() {
                let target = rule.target ?? ""
                switch rule.action {
                case .loadwallpaper: if try item(key: target) == nil { stale.append(index) }
                case .loadplaylist: if try findPlaylistID(named: target) == nil { stale.append(index) }
                case .loadprofile: if try findProfileID(named: target) == nil { stale.append(index) }
                default: break
                }
            }
            return stale
        }
    }

    /// Called when an item row is deleted (`remove(key:forget:true)`, a stock template that
    /// went): the hot keys that show it and the rules that load it go too, as they do for a
    /// deleted playlist or profile.
    func itemRowDeleted(key: String) throws {
        try dropHotkeys { $0.action == .wallpaper && $0.value == key }
        try dropAppRules { $0.action == .loadwallpaper && $0.target == key }
    }

    func dropAppRules(where predicate: (AppRule) -> Bool) throws {
        let rules = try appRules()
        let kept = rules.filter { !predicate($0) }
        if kept.count != rules.count { try setMeta(AppRuleList.metaKey, JSONText.encode(kept)) }
    }

    /// Called when a saved playlist goes or is renamed: its hot key and its rules follow.
    func playlistNameChanged(from old: String, to new: String?) throws {
        let oldKey = LibraryStore.playlistNameKey(old)
        var keys = try hotkeys()
        var rules = try appRules()
        if let new {
            for index in keys.indices where keys[index].action == .playlist && LibraryStore.playlistNameKey(keys[index].value ?? "") == oldKey { keys[index].value = new }
            for index in rules.indices where rules[index].action == .loadplaylist && LibraryStore.playlistNameKey(rules[index].target ?? "") == oldKey { rules[index].target = new }
        } else {
            keys.removeAll { $0.action == .playlist && LibraryStore.playlistNameKey($0.value ?? "") == oldKey }
            rules.removeAll { $0.action == .loadplaylist && LibraryStore.playlistNameKey($0.target ?? "") == oldKey }
        }
        if keys != (try hotkeys()) { try setMeta(HotkeyList.metaKey, JSONText.encode(keys)) }
        if rules != (try appRules()) { try setMeta(AppRuleList.metaKey, JSONText.encode(rules)) }
    }
}

// MARK: The first-run wizard

public enum WizardState {
    /// `meta` `wizard.shown`: "1" once the wizard was shown or skipped, and for every library
    /// that existed before schema 9.
    public static let metaKey = "wizard.shown"
}

extension LibraryStore {
    /// Whether the first-run wizard was shown (or this is an existing installation).
    public func wizardShown() throws -> Bool {
        try locked { try meta(WizardState.metaKey) == "1" }
    }

    /// The wizard's «Готово» (or its close) sets it; false shows it again at the next start.
    public func setWizardShown(_ shown: Bool) throws {
        try locked { try setMeta(WizardState.metaKey, shown ? "1" : nil) }
    }
}

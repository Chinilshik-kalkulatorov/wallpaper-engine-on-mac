import Foundation

/// What the agent remembers between runs: the last wallpaper for all displays and per display.
///
/// Displays are keyed by their UUID (`CGDisplayCreateUUIDFromDisplayID`), which survives reboots,
/// unlike the numeric display id.
public struct PersistedState: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// The path given to `set`. `nil` records an explicit `stop` for one display, so that the
        /// display does not fall back to the entry for all displays.
        public var path: String?
        public var muted: Bool
        /// The property overrides in force when the wallpaper was last set or changed. Absent in
        /// files written before user properties existed.
        public var properties: [String: ControlValue]?
        /// The network switch of a web wallpaper. Absent means off.
        public var allowNetwork: Bool?
        /// The scene engine the `set` asked for: a name, or absent for `auto` (increment 4).
        public var engine: String?
        /// The playback options the owner set; a name that is absent has its default (increment 4).
        public var options: OptionChanges?
        /// A playlist with its order, position and schedule (increment 4). `path` is nil then.
        public var playlist: PlaylistRunner?
        /// The preset folder whose `files/` a web wallpaper is served as a second root
        /// (increment 11, capability `preset-files`); absent when the `set` named none.
        public var presetRoot: String?

        public init(path: String?, muted: Bool = true, properties: [String: ControlValue]? = nil, allowNetwork: Bool? = nil,
                    engine: String? = nil, options: OptionChanges? = nil, playlist: PlaylistRunner? = nil,
                    presetRoot: String? = nil) {
            self.presetRoot = presetRoot
            self.playlist = playlist
            self.path = path
            self.muted = muted
            self.properties = properties
            self.allowNetwork = allowNetwork
            self.engine = engine
            self.options = options
        }
    }

    public var version: Int
    /// The wallpaper set without a display id.
    public var all: Entry?
    /// Wallpapers set (or stopped) for one display.
    public var displays: [String: Entry]
    /// What comparing scene engines came to, by item key (increment 4): under `auto` a scene
    /// that one engine loads with defects is loaded once with the next engine too, and the
    /// result is kept here so that it costs that extra load once, not at every start.
    public var sceneOutcomes: [String: SceneEngineOutcome]?
    /// The rules (increment 4); absent until `set-rules` changed one.
    public var rules: AgentRules?
    /// The screensaver's settings (increment 7); absent until `set-screensaver` changed one.
    public var screensaver: ScreensaverSettings?
    /// The layout (increment 7); absent means `separate`. While it is `clone` or `span`, `all`
    /// holds the one wallpaper or playlist of every display (and `displays` the playlist state of
    /// each display in `clone`), and `separate` keeps what `all` and `displays` held in `separate`.
    public var layout: DisplayLayout?
    public var separate: SavedWallpapers?
    /// Round 3 of 1.0.0 (capability `app-rules`): the application rules; absent until
    /// `set-app-rules` set some.
    public var appRules: [AppRule]?
    /// While a loading application rule holds: what was saved before it loaded its target, which
    /// comes back when it ends. Kept here so that it survives a restart of the agent.
    public var appRuleHold: AppRuleHold?
    /// Round 3 (capability `hotkeys`).
    public var hotkeys: [HotkeySpec]?
    /// Round 3 (capability `profiles`): the profiles saved through the agent.
    public var profiles: [NamedProfile]?
    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): present once the saved
    /// rules were moved to `AgentRules.soundDefaults` (`migrateSoundRules`), so that it happens
    /// once and a choice the owner makes afterwards is kept. The value names the version that
    /// did it.
    public var soundRulesMigration: String?

    /// The mark `migrateSoundRules` leaves.
    public static let soundRulesMigrationMark = "1.1.0"

    /// Moves saved rules to the defaults of 1.1.0 once: `whenFocused` run, `whenCovered` run,
    /// `whenFullscreen` pause-picture; every other rule stays. Returns the names that changed
    /// (empty when nothing did: no saved rules, they were the defaults already, or the
    /// migration was done before). The mark is set in every case, so it never runs again.
    @discardableResult
    public mutating func migrateSoundRules() -> [String] {
        guard soundRulesMigration == nil else { return [] }
        soundRulesMigration = Self.soundRulesMigrationMark
        guard let before = rules else { return [] }
        let after = before.withSoundDefaults()
        rules = after
        return after.differences(from: before)
    }

    public init(version: Int = 1, all: Entry? = nil, displays: [String: Entry] = [:],
                sceneOutcomes: [String: SceneEngineOutcome]? = nil, rules: AgentRules? = nil) {
        self.rules = rules
        self.version = version
        self.all = all
        self.displays = displays
        self.sceneOutcomes = sceneOutcomes
    }

    /// Most remembered comparisons; the oldest go first.
    public static let maximumSceneOutcomes = 2000

    /// The remembered comparison for an item, when it still applies: its scene file is the one
    /// that was compared (the same modification time) and every engine has the host executable
    /// it had then (`hosts`, by engine name: `SceneEngines.hostIdentity`). An outcome that says
    /// nothing about its hosts was written before they were recorded and applies to none.
    public func sceneOutcome(itemKey: String, sceneModified: Double, hosts: [String: String]) -> SceneEngineOutcome? {
        guard let outcome = sceneOutcomes?[itemKey], abs(outcome.sceneModified - sceneModified) < 0.001,
              let found = outcome.hosts, found == hosts else { return nil }
        return outcome
    }

    /// Drops what is remembered for an item. True when there was something.
    @discardableResult
    public mutating func forgetSceneOutcome(itemKey: String) -> Bool {
        guard sceneOutcomes?[itemKey] != nil else { return false }
        sceneOutcomes?[itemKey] = nil
        return true
    }

    public mutating func recordSceneOutcome(_ outcome: SceneEngineOutcome, itemKey: String) {
        var outcomes = sceneOutcomes ?? [:]
        outcomes[itemKey] = outcome
        if outcomes.count > Self.maximumSceneOutcomes {
            let oldest = outcomes.sorted { $0.value.decided < $1.value.decided }.prefix(outcomes.count - Self.maximumSceneOutcomes)
            for (key, _) in oldest { outcomes[key] = nil }
        }
        sceneOutcomes = outcomes
    }

    /// The wallpaper (or playlist) to restore on a display, or nil when there is none.
    public func entry(forDisplayUUID uuid: String?) -> Entry? {
        if let uuid, let own = displays[uuid] {
            return own.path == nil && own.playlist == nil ? nil : own
        }
        return all
    }

    /// Records a playlist with its state: for one display, or (`displayUUID` nil) for all
    /// displays, which replaces every other entry, as `recordSet` does. A display that plays the
    /// playlist for all displays keeps its own state in its own entry
    /// (`recordPlaylistState`).
    public mutating func recordPlaylist(_ runner: PlaylistRunner, displayUUID: String?) {
        let entry = Entry(path: nil, playlist: runner)
        if let displayUUID {
            displays[displayUUID] = entry
        } else {
            all = entry
            displays.removeAll()
        }
    }

    /// The state of the playlist of one display after a change (position, failures, schedule).
    /// Nothing happens when the display's entry does not hold a playlist of that name (the
    /// display was given something else meanwhile).
    public mutating func recordPlaylistState(_ runner: PlaylistRunner, displayUUID: String?) {
        if let displayUUID {
            if let own = displays[displayUUID] {
                guard own.playlist?.spec.name == runner.spec.name else { return }
                displays[displayUUID]?.playlist = runner
            } else if all?.playlist?.spec.name == runner.spec.name {
                displays[displayUUID] = Entry(path: nil, playlist: runner)
            }
        } else if all?.playlist?.spec.name == runner.spec.name {
            all?.playlist = runner
        }
    }

    /// `stoppedMeanwhile` names displays that got a `stop` of their own while a `set` for all
    /// displays was still being prepared: their stop stays recorded, although the wallpaper for all
    /// displays replaces every other per-display entry.
    public mutating func recordSet(path: String, muted: Bool, displayUUID: String?, stoppedMeanwhile: [String] = [],
                                   properties: [String: ControlValue] = [:], allowNetwork: Bool = false,
                                   engine: String = SceneEngines.automatic, options: OptionChanges = OptionChanges(),
                                   presetRoot: String? = nil) {
        // Left out of the file when they say nothing, so a file without web wallpapers stays as it was.
        let entry = Entry(path: path, muted: muted, properties: properties.isEmpty ? nil : properties,
                          allowNetwork: allowNetwork ? true : nil,
                          engine: engine == SceneEngines.automatic ? nil : engine, options: options.isEmpty ? nil : options,
                          presetRoot: presetRoot)
        if let displayUUID {
            displays[displayUUID] = entry
        } else {
            all = entry
            displays.removeAll()
            for uuid in stoppedMeanwhile {
                displays[uuid] = Entry(path: nil)
            }
        }
    }

    /// Records the overrides after a `set-properties`. The entry that restores the display is the
    /// one that is updated: its own when it has one, otherwise the entry for all displays. Nothing
    /// happens when that entry names another wallpaper than `path` (the display shows something
    /// that was never saved, for example after a failed restore).
    public mutating func recordProperties(_ properties: [String: ControlValue], path: String, displayUUID: String?) {
        let value = properties.isEmpty ? nil : properties
        if let displayUUID, let own = displays[displayUUID] {
            guard own.path == path else { return }
            displays[displayUUID]?.properties = value
        } else if all?.path == path {
            all?.properties = value
        }
    }

    /// Records the sound switch after a `mute`, in the entry that restores the display (the same
    /// rule as `recordProperties`).
    public mutating func recordMuted(_ muted: Bool, path: String, displayUUID: String?) {
        if let displayUUID, let own = displays[displayUUID] {
            guard own.path == path else { return }
            displays[displayUUID]?.muted = muted
        } else if all?.path == path {
            all?.muted = muted
        }
    }

    /// Records the playback options after a `set-options`, in the entry that restores the
    /// display (the same rule as `recordProperties`).
    public mutating func recordOptions(_ options: OptionChanges, path: String, displayUUID: String?) {
        let value = options.isEmpty ? nil : options
        if let displayUUID, let own = displays[displayUUID] {
            guard own.path == path else { return }
            displays[displayUUID]?.options = value
        } else if all?.path == path {
            all?.options = value
        }
    }

    public mutating func recordStop(displayUUID: String?) {
        if let displayUUID {
            displays[displayUUID] = Entry(path: nil)
        } else {
            all = nil
            displays.removeAll()
        }
    }

    // MARK: Snapshot

    /// What `snapshot take` keeps (capability `snapshot`): the wallpapers and playlists as they
    /// are saved at that moment, with the layout. The rules, the screensaver's settings and what
    /// was found out about scene engines are not part of it.
    ///
    /// Every playlist's clock stands still in it (`PlaylistSchedule.rest`): the time from the
    /// snapshot to its restore is not time the playlist was seen. `notShown` names the displays
    /// that show nothing although something is saved for them (`WallpaperSnapshot.notShown`).
    public func snapshot(takenAt: Double, notShown: Set<String> = []) -> WallpaperSnapshot {
        func rested(_ entry: Entry) -> Entry {
            var entry = entry
            entry.playlist?.schedule.rest()
            return entry
        }
        return WallpaperSnapshot(takenAt: takenAt, all: all.map(rested), displays: displays.mapValues(rested), layout: layout,
                                 separate: separate.map { SavedWallpapers(all: $0.all.map(rested), displays: $0.displays.mapValues(rested)) },
                                 notShown: notShown)
    }

    /// Puts the wallpapers, the playlists and the layout of a snapshot back into the saved
    /// state; everything else stays.
    public mutating func apply(_ snapshot: WallpaperSnapshot) {
        all = snapshot.all
        displays = snapshot.displays
        layout = snapshot.layout
        separate = snapshot.separate
    }

    // MARK: File

    public static func load(from url: URL) throws -> PersistedState {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(PersistedState.self, from: data)
    }

    /// Writes atomically, so a crash never leaves half a file.
    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// The one snapshot the agent holds (capability `snapshot`): what it would have saved when the
/// snapshot was taken: per display the wallpaper or the playlist with its position and clocks,
/// and the layout. Held in memory only: it does not outlive the agent.
public struct WallpaperSnapshot: Codable, Equatable, Sendable {
    /// Seconds since 1970 when it was taken.
    public var takenAt: Double
    public var all: PersistedState.Entry?
    public var displays: [String: PersistedState.Entry]
    /// Absent means `separate`, as in the saved state.
    public var layout: DisplayLayout?
    public var separate: SavedWallpapers?
    /// Displays (by UUID) that showed nothing when the snapshot was taken although the saved
    /// state holds a wallpaper or a playlist for them: the agent was started without a restore,
    /// the restore guard kept the wallpaper away, or it could not be shown. A restore leaves
    /// them empty (the saved state itself comes back as it was, so the next start still restores
    /// it). `everyDisplay` stands for a display without a UUID and for the span, and is also in
    /// the set when displays have the entry for every display for their own (no entry of their
    /// own) and none of them showed it.
    public var notShown: Set<String>

    /// The key in `notShown` of a display without a UUID (the span is one).
    public static let everyDisplay = ""

    public init(takenAt: Double, all: PersistedState.Entry?, displays: [String: PersistedState.Entry],
                layout: DisplayLayout?, separate: SavedWallpapers?, notShown: Set<String> = []) {
        self.takenAt = takenAt
        self.all = all
        self.displays = displays
        self.layout = layout
        self.separate = separate
        self.notShown = notShown
    }

    /// True when the display with this UUID (nil: one without, or the span) is to stay empty.
    public func leavesEmpty(displayUUID: String?) -> Bool {
        notShown.contains(displayUUID ?? Self.everyDisplay)
    }
}

/// What a loading application rule (`loadwallpaper`, `loadplaylist`, `loadprofile`) put aside
/// when it began to hold: the saved state of before, and the activation it belongs to
/// (`AppRuleMatch.identity`).
public struct AppRuleHold: Codable, Equatable, Sendable {
    public var identity: String
    public var saved: WallpaperSnapshot
    /// False once the owner chose something himself while the rule held: what he chose stays
    /// when the rule ends.
    public var restores: Bool

    public init(identity: String, saved: WallpaperSnapshot, restores: Bool = true) {
        self.identity = identity
        self.saved = saved
        self.restores = restores
    }
}

/// `state.snapshot`, present while a snapshot is held.
public struct SnapshotState: Codable, Equatable, Sendable {
    /// Seconds since 1970 when it was taken.
    public var takenAt: Double
    /// The layout it holds: separate, clone or span.
    public var layout: String
    /// How many entries it holds that show something: the one for every display, and one per
    /// display that has its own. An entry that no display showed when the snapshot was taken
    /// (`WallpaperSnapshot.notShown`) is not counted: a restore shows nothing for it.
    public var entries: Int

    public init(takenAt: Double, layout: String, entries: Int) {
        self.takenAt = takenAt
        self.layout = layout
        self.entries = entries
    }

    public init(_ snapshot: WallpaperSnapshot) {
        let shows: (PersistedState.Entry) -> Bool = { $0.path != nil || $0.playlist != nil }
        let forAll = snapshot.all.map(shows) == true && !snapshot.notShown.contains(WallpaperSnapshot.everyDisplay)
        let own = snapshot.displays.filter { shows($0.value) && !snapshot.notShown.contains($0.key) }
        self.init(takenAt: snapshot.takenAt, layout: (snapshot.layout ?? .separate).rawValue, entries: (forAll ? 1 : 0) + own.count)
    }
}

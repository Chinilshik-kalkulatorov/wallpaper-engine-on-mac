import Foundation

// The agent's own screensaver (docs/02-architecture.md, "Increment 7 contract", section "Agent:
// the screensaver"; capability `screensaver`). Not the system's screen saver: the agent covers
// every display with a wallpaper itself after the idle time, and gives everything back at the
// first input. Everything here is free of AppKit, IOKit and the real clock, so the tests drive it
// with readings of their own: the settings (`set-screensaver`, saved), what may keep it from
// starting (`ScreensaverBlock`), the state machine (`ScreensaverMachine`), the status block
// (`ScreensaverStatus`) and what showing it does to the screen (`ScreensaverPresentation`).

/// What the screensaver shows.
public enum ScreensaverSource: Equatable, Sendable {
    /// Each display's own wallpaper: its window is raised, no second renderer is made.
    case current
    /// One wallpaper on every display: what `set` takes (`path`, `muted`, `properties`,
    /// `allowNetwork`, `options`, `engine`). Kept as a playlist item, whose `key` says nothing.
    case item(PlaylistItem)

    /// The text of `current`, as the request and the status write it.
    public static let currentName = "current"
    /// The `key` the item carries inside the agent (the request has none).
    public static let itemKey = "screensaver"

    /// Reads the value of `source`: `"current"`, or an object with what `set` takes. A wrong
    /// shape is `bad-request`, as for a playlist item.
    public static func parse(_ raw: Any) -> Result<ScreensaverSource, Failure> {
        if let text = raw as? String {
            guard text == currentName else {
                return .failure(Failure(.invalidProperty, "\"source\" takes \"current\" or an object with what set takes (path, muted, properties, allowNetwork, options, engine), not \"\(text)\""))
            }
            return .success(.current)
        }
        guard var object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "\"source\" takes \"current\" or an object with what set takes (path, muted, properties, allowNetwork, options, engine)"))
        }
        // The item of the request has no key; the one inside the agent gets a fixed one.
        object["key"] = itemKey
        switch PlaylistItem.parse(object) {
        case .success(let item): return .success(.item(item))
        case .failure(let failure): return .failure(Failure(failure.code, "source: \(failure.message)"))
        }
    }

    /// For `JSONSerialization`: `"current"` or the object of the item without its key.
    public var jsonObject: Any {
        switch self {
        case .current: return Self.currentName
        case .item(let item):
            var object = item.jsonObject
            object["key"] = nil
            return object
        }
    }

    public var item: PlaylistItem? {
        if case .item(let item) = self { return item }
        return nil
    }
}

extension ScreensaverSource: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            guard text == Self.currentName else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "source must be \"current\" or an item")
            }
            self = .current
            return
        }
        var item = try container.decode(ScreensaverItemCoding.self).item
        item.key = Self.itemKey
        self = .item(item)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .current: try container.encode(Self.currentName)
        case .item(let item): try container.encode(ScreensaverItemCoding(item: item))
        }
    }
}

/// The item of a source as the status and the saved file write it: what `set` takes, no key.
struct ScreensaverItemCoding: Codable {
    var path: String
    var muted: Bool
    var properties: [String: ControlValue]?
    var allowNetwork: Bool?
    var options: OptionChanges?
    var engine: String?
    var presetRoot: String?

    init(item: PlaylistItem) {
        presetRoot = item.presetRoot
        path = item.path
        muted = item.muted
        properties = item.properties.isEmpty ? nil : item.properties
        allowNetwork = item.allowNetwork ? true : nil
        options = item.options.isEmpty ? nil : item.options
        engine = item.engine == SceneEngines.automatic ? nil : item.engine
    }

    var item: PlaylistItem {
        PlaylistItem(key: ScreensaverSource.itemKey, path: path, muted: muted, properties: properties ?? [:],
                     allowNetwork: allowNetwork ?? false, options: options ?? OptionChanges(), engine: engine ?? SceneEngines.automatic,
                     presetRoot: presetRoot)
    }
}

/// The settings of the screensaver (`set-screensaver`, `state.screensaver`), every name present.
/// Saved in `agent-state.json` and restored after a restart.
public struct ScreensaverSettings: Codable, Equatable, Sendable {
    /// The screensaver starts by itself after `idleMinutes` without input.
    public var enabled: Bool
    /// Minutes without input before it starts, 1 to 120, whole.
    public var idleMinutes: Int
    /// What it shows.
    public var source: ScreensaverSource
    /// Not while another program holds a display-sleep assertion (a video plays).
    public var respectMedia: Bool
    /// Round 3 of 1.0.0 (capability `screensaver-displays`): what single displays show, by display
    /// UUID («Настраивается отдельно»): `current` or an item. A display without an entry here
    /// shows `source` («Совпадает с обоями» when that is `current`). In the layout `span` the
    /// screensaver shows `source` on every display.
    public var displays: [String: ScreensaverSource]

    public init(enabled: Bool = false, idleMinutes: Int = 10, source: ScreensaverSource = .current, respectMedia: Bool = true,
                displays: [String: ScreensaverSource] = [:]) {
        self.enabled = enabled
        self.idleMinutes = idleMinutes
        self.source = source
        self.respectMedia = respectMedia
        self.displays = displays
    }

    public static let names = ["enabled", "idleMinutes", "source", "respectMedia", "displays"]
    /// Most displays with a source of their own.
    public static let maximumDisplays = 32

    /// What the display with this UUID shows: its own source, or `source`.
    public func source(forDisplayUUID uuid: String?) -> ScreensaverSource {
        uuid.flatMap { displays[$0] } ?? source
    }
    public static let idleRange = 1...120

    /// Seconds without input before it starts.
    public var idleThreshold: Double { Double(idleMinutes) * 60 }

    enum CodingKeys: String, CodingKey { case enabled, idleMinutes, source, respectMedia, displays }

    /// Decodes what an older or damaged file holds name by name: a value that is missing or out of
    /// its range keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ScreensaverSettings()
        enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? defaults.enabled
        let minutes = (try? container.decodeIfPresent(Int.self, forKey: .idleMinutes)) ?? defaults.idleMinutes
        idleMinutes = Self.idleRange.contains(minutes) ? minutes : defaults.idleMinutes
        source = (try? container.decodeIfPresent(ScreensaverSource.self, forKey: .source)) ?? defaults.source
        respectMedia = (try? container.decodeIfPresent(Bool.self, forKey: .respectMedia)) ?? defaults.respectMedia
        displays = (try? container.decodeIfPresent([String: ScreensaverSource].self, forKey: .displays)) ?? defaults.displays
    }

    /// `displays` is left out while it is empty, so a file without it stays as it was.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(idleMinutes, forKey: .idleMinutes)
        try container.encode(source, forKey: .source)
        try container.encode(respectMedia, forKey: .respectMedia)
        if !displays.isEmpty { try container.encode(displays, forKey: .displays) }
    }

    /// The names whose value differs from `other`.
    public func differences(from other: ScreensaverSettings) -> [String] {
        var names: [String] = []
        if enabled != other.enabled { names.append("enabled") }
        if idleMinutes != other.idleMinutes { names.append("idleMinutes") }
        if source != other.source { names.append("source") }
        if respectMedia != other.respectMedia { names.append("respectMedia") }
        if displays != other.displays { names.append("displays") }
        return names
    }

    /// For the log.
    public var summary: String {
        let shown: String
        switch source {
        case .current: shown = "the current wallpapers"
        case .item(let item): shown = item.path
        }
        let own = displays.keys.sorted().map { uuid -> String in
            switch displays[uuid] {
            case .current?: return "\(uuid): its own wallpaper"
            case .item(let item)?: return "\(uuid): \(item.path)"
            case nil: return uuid
            }
        }
        return "enabled \(enabled), after \(idleMinutes) min, shows \(shown), respectMedia \(respectMedia)"
            + (own.isEmpty ? "" : "; displays of their own: " + own.joined(separator: ", "))
    }
}

/// The `screensaver` object of a `set-screensaver` request: the names given, and those set back to
/// their default with JSON null.
public struct ScreensaverChanges: Equatable, Sendable {
    public var enabled: Bool?
    public var idleMinutes: Int?
    public var source: ScreensaverSource?
    public var respectMedia: Bool?
    /// Round 3: the displays whose source changes, by UUID; nil takes a display's own source away
    /// (it shows `source` again). Displays not named keep what they have.
    public var displays: [String: ScreensaverSource?]?
    /// Names given as null: back to the default.
    public var resets: Set<String> = []

    public init(enabled: Bool? = nil, idleMinutes: Int? = nil, source: ScreensaverSource? = nil, respectMedia: Bool? = nil,
                displays: [String: ScreensaverSource?]? = nil, resets: Set<String> = []) {
        self.enabled = enabled
        self.idleMinutes = idleMinutes
        self.source = source
        self.respectMedia = respectMedia
        self.displays = displays
        self.resets = resets
    }

    /// These changes over `settings`.
    public func applied(to settings: ScreensaverSettings) -> ScreensaverSettings {
        var result = settings
        let defaults = ScreensaverSettings()
        if resets.contains("enabled") { result.enabled = defaults.enabled }
        if resets.contains("idleMinutes") { result.idleMinutes = defaults.idleMinutes }
        if resets.contains("source") { result.source = defaults.source }
        if resets.contains("respectMedia") { result.respectMedia = defaults.respectMedia }
        if resets.contains("displays") { result.displays = defaults.displays }
        if let enabled { result.enabled = enabled }
        if let idleMinutes { result.idleMinutes = idleMinutes }
        if let source { result.source = source }
        if let respectMedia { result.respectMedia = respectMedia }
        for (uuid, source) in displays ?? [:] {
            result.displays[uuid] = source
        }
        return result
    }

    /// Reads the `screensaver` object (a value produced by `JSONSerialization`). An unknown name,
    /// or something that is not an object or names nothing, is `bad-request`; a value of the
    /// wrong type or out of its range is `invalid-property`, as for the rules.
    public static func parse(_ raw: Any) -> Result<ScreensaverChanges, Failure> {
        guard let object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "field \"screensaver\" must be an object of setting names and values"))
        }
        guard !object.isEmpty else { return .failure(Failure(.badRequest, "\"screensaver\" names no setting")) }
        let unknown = object.keys.filter { !ScreensaverSettings.names.contains($0) }.sorted()
        guard unknown.isEmpty else {
            return .failure(Failure(.badRequest, "unknown screensaver setting \(unknown.map { "\"\($0)\"" }.joined(separator: ", ")) "
                + "(known: \(ScreensaverSettings.names.joined(separator: ", ")))"))
        }
        var changes = ScreensaverChanges()
        func invalid(_ text: String) -> Result<ScreensaverChanges, Failure> { .failure(Failure(.invalidProperty, text)) }
        func shown(_ name: String) -> String { PlaylistSpec.shown(object[name] as Any) }
        for (name, value) in object where value is NSNull { changes.resets.insert(name) }
        for name in ["enabled", "respectMedia"] {
            guard let value = object[name], !(value is NSNull) else { continue }
            guard let number = value as? NSNumber, ControlRequest.isBoolean(number) else {
                return invalid("screensaver setting \"\(name)\" takes true or false, not \(shown(name))")
            }
            if name == "enabled" { changes.enabled = number.boolValue } else { changes.respectMedia = number.boolValue }
        }
        if let value = object["idleMinutes"], !(value is NSNull) {
            let range = ScreensaverSettings.idleRange
            guard let number = value as? NSNumber, !ControlRequest.isBoolean(number), number.doubleValue.isFinite,
                  number.doubleValue == number.doubleValue.rounded(), range.contains(Int(exactly: number.doubleValue) ?? -1) else {
                return invalid("screensaver setting \"idleMinutes\" takes a whole number from \(range.lowerBound) to \(range.upperBound), not \(shown("idleMinutes"))")
            }
            changes.idleMinutes = Int(number.doubleValue)
        }
        if let value = object["source"], !(value is NSNull) {
            switch ScreensaverSource.parse(value) {
            case .success(let source): changes.source = source
            case .failure(let failure): return .failure(failure)
            }
        }
        if let value = object["displays"], !(value is NSNull) {
            guard let entries = value as? [String: Any] else {
                return .failure(Failure(.badRequest, "screensaver setting \"displays\" is an object of display UUIDs and sources (\"current\", an item, or null)"))
            }
            guard entries.count <= ScreensaverSettings.maximumDisplays else {
                return invalid("screensaver setting \"displays\" names at most \(ScreensaverSettings.maximumDisplays) displays")
            }
            var parsed: [String: ScreensaverSource?] = [:]
            for (uuid, raw) in entries {
                guard !uuid.isEmpty, uuid.utf8.count <= 64, !uuid.unicodeScalars.contains(where: { $0.value < 0x20 }) else {
                    return .failure(Failure(.badRequest, "a display of \"displays\" is named by its UUID"))
                }
                if raw is NSNull {
                    parsed[uuid] = .some(nil)
                    continue
                }
                switch ScreensaverSource.parse(raw) {
                case .success(let source): parsed[uuid] = .some(source)
                case .failure(let failure): return .failure(failure.prefixed("displays.\(uuid): "))
                }
            }
            changes.displays = parsed
        }
        return .success(changes)
    }

    /// For `JSONSerialization`: the names given, nulls for the resets.
    public var jsonObject: [String: Any] {
        var object: [String: Any] = [:]
        for name in resets { object[name] = NSNull() }
        if let enabled { object["enabled"] = enabled }
        if let idleMinutes { object["idleMinutes"] = idleMinutes }
        if let source { object["source"] = source.jsonObject }
        if let respectMedia { object["respectMedia"] = respectMedia }
        if let displays { object["displays"] = displays.mapValues { $0?.jsonObject ?? NSNull() } }
        return object
    }
}

/// Why the screensaver would not start now (`state.screensaver.blockedBy`).
public enum ScreensaverBlock: String, Codable, CaseIterable, Sendable {
    /// `enabled` is false (it can still be shown with `screensaver start`).
    case disabled
    /// The screen is locked (or another user's session is in front).
    case locked
    /// The display (or the whole Mac) sleeps.
    case displayAsleep = "display-asleep"
    /// The system's own screen saver runs.
    case systemScreenSaver = "system-screen-saver"
    /// Another program holds a display-sleep assertion (a video plays), and `respectMedia` is on.
    case media
    /// A power rule pauses wallpapers now: `onBattery` (and `lowPowerMode`, which says the same
    /// in this list).
    case battery
    /// Nothing to show: with `current` no display shows a wallpaper; with an item, its path is
    /// not there.
    case noWallpaper = "no-wallpaper"

    /// What keeps `screensaver start` from showing it: the owner cannot see a screensaver behind
    /// the lock, on a sleeping display or behind the system's screen saver, and with nothing to
    /// show there is nothing to start. `disabled`, `media` and `battery` only concern starting by
    /// itself: a start the owner asks for is his wish.
    public var blocksRequest: Bool {
        switch self {
        case .locked, .displayAsleep, .systemScreenSaver, .noWallpaper: return true
        case .disabled, .media, .battery: return false
        }
    }
}

/// What the agent knows at one moment about the things that keep the screensaver from starting.
/// `media` is read last and only when nothing else blocks (it asks the power manager).
public struct ScreensaverConditions: Equatable, Sendable {
    public var locked: Bool
    public var displayAsleep: Bool
    public var systemScreenSaver: Bool
    /// A power rule holds the wallpapers now (`battery` or `low-power`).
    public var powerRuleHolds: Bool
    /// Something to show: a display shows a wallpaper (`current`), or the item's path is there.
    public var hasWallpaper: Bool

    public init(locked: Bool = false, displayAsleep: Bool = false, systemScreenSaver: Bool = false, powerRuleHolds: Bool = false,
                hasWallpaper: Bool = true) {
        self.locked = locked
        self.displayAsleep = displayAsleep
        self.systemScreenSaver = systemScreenSaver
        self.powerRuleHolds = powerRuleHolds
        self.hasWallpaper = hasWallpaper
    }

    /// The first reason that keeps it from starting by itself, in a fixed order. `media` is asked
    /// for only when nothing before it blocks, and only with `respectMedia`.
    public func block(settings: ScreensaverSettings, mediaHeld: () -> Bool) -> ScreensaverBlock? {
        if !settings.enabled { return .disabled }
        if let block = requestBlock { return block }
        if powerRuleHolds { return .battery }
        if settings.respectMedia, mediaHeld() { return .media }
        return nil
    }

    /// What keeps a start the owner asks for from showing (`ScreensaverBlock.blocksRequest`).
    public var requestBlock: ScreensaverBlock? {
        if locked { return .locked }
        if displayAsleep { return .displayAsleep }
        if systemScreenSaver { return .systemScreenSaver }
        if !hasWallpaper { return .noWallpaper }
        return nil
    }
}

/// Why a screensaver that showed ended (`state.screensaver.endedBy`).
public enum ScreensaverEnd: String, Codable, Sendable {
    /// The idle time dropped: a key, the mouse, the trackpad.
    case input
    case locked
    case displayAsleep = "display-asleep"
    case systemAsleep = "system-asleep"
    case systemScreenSaver = "system-screen-saver"
    /// Another user's session came to the front.
    case sessionInactive = "session-inactive"
    /// `{"request":"screensaver","action":"stop"}` (or the agent ended).
    case request
    /// The wallpaper it showed could not be shown, or failed while it showed.
    case failed
    /// A display came or went while it showed.
    case displaysChanged = "displays-changed"
}

/// The state machine of the screensaver, as a pure value: idle-time readings and requests in,
/// a decision out. The controller carries the decision out and tells the machine when the
/// screensaver shows and when it ended.
///
/// - It starts by itself when it is enabled, armed, nothing blocks and the idle time has reached
///   `idleMinutes`. A start disarms it; an idle time below the threshold arms it again. So after an
///   end that was not input (a `stop` request, a failure) it does not start again until there has
///   been input and the idle time has run up again: no loop of starts.
/// - It ends at the first input: the moment of the last input (now minus the idle time) lies
///   after its start, for a start that was asked for at least `requestGrace` seconds after it, so
///   that the click that asked for it does not end it.
public struct ScreensaverMachine: Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Not showing.
        case idle
        /// Being prepared (a wallpaper of its own is loading); input already ends it.
        case starting
        /// Shows.
        case showing
    }

    public enum Decision: Equatable, Sendable {
        case none
        case start
        case end(ScreensaverEnd)
    }

    public private(set) var phase: Phase = .idle
    /// Monotonic seconds of the start.
    public private(set) var startedAt: Double?
    /// True for a start the owner asked for (`screensaver start`, the menu).
    public private(set) var byRequest = false
    /// False after a start, until the idle time was below the threshold once.
    public private(set) var armed = true
    public private(set) var lastEnd: ScreensaverEnd?
    public private(set) var starts = 0
    public private(set) var ends = 0

    /// Input this soon after a start that was asked for does not end it.
    public static let requestGrace = 0.5
    /// How far apart the idle time and the clocks may drift before an input is counted.
    public static let tolerance = 0.05

    public init() {}

    public var isActive: Bool { phase != .idle }

    /// One reading of the idle time. `block` is asked for only when a start would otherwise
    /// happen (the reading of the assertions costs a request to the power manager).
    public mutating func tick(now: Double, idle: Double, settings: ScreensaverSettings, block: () -> ScreensaverBlock?) -> Decision {
        switch phase {
        case .starting, .showing:
            return inputSinceStart(now: now, idle: idle) ? .end(.input) : .none
        case .idle:
            if idle < settings.idleThreshold { armed = true }
            guard settings.enabled, armed, idle >= settings.idleThreshold, block() == nil else { return .none }
            begin(now: now, byRequest: false)
            return .start
        }
    }

    /// True when the last input (now minus `idle`) came after the start, past the grace of a start
    /// that was asked for.
    public func inputSinceStart(now: Double, idle: Double) -> Bool {
        guard let startedAt else { return false }
        let grace = byRequest ? Self.requestGrace : 0
        return idle + Self.tolerance < now - startedAt - grace
    }

    /// A start asked for. False when it shows already.
    public mutating func requestStart(now: Double) -> Bool {
        guard phase == .idle else { return false }
        begin(now: now, byRequest: true)
        return true
    }

    private mutating func begin(now: Double, byRequest: Bool) {
        phase = .starting
        startedAt = now
        self.byRequest = byRequest
        armed = false
        starts += 1
    }

    /// The screensaver covers the displays now.
    public mutating func didShow() {
        if phase == .starting { phase = .showing }
    }

    /// It ended (or a start was given up). An end by input arms it again (the idle time starts
    /// from nothing); any other end arms it only when the idle time is below the threshold once.
    public mutating func didEnd(_ reason: ScreensaverEnd) {
        guard phase != .idle else { return }
        phase = .idle
        startedAt = nil
        armed = reason == .input
        lastEnd = reason
        ends += 1
    }

    /// Seconds until it starts by itself, when nothing changes: nil while it shows, while it
    /// cannot start (`block`), and while it waits for input after an end.
    public func startsIn(idle: Double, settings: ScreensaverSettings, block: ScreensaverBlock?) -> Double? {
        guard phase == .idle, settings.enabled, block == nil else { return nil }
        guard armed || idle < settings.idleThreshold else { return nil }
        return max(0, settings.idleThreshold - idle)
    }

    /// True while the idle time has passed the threshold but the machine waits for input first.
    public func waitsForInput(idle: Double, settings: ScreensaverSettings) -> Bool {
        phase == .idle && !armed && idle >= settings.idleThreshold
    }
}

/// What showing the screensaver does to the screen, decided in one place. A real agent raises its
/// windows to the screensaver level, joins full-screen Spaces, takes mouse clicks, makes itself
/// the active application (for the keyboard), hides the cursor and gives the front back to the
/// application that had it. A test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`) does none of it:
/// its windows stay at the hidden level below the desktop picture, where the owner cannot see
/// them, and nothing of his screen, keyboard, cursor or front application is touched.
public struct ScreensaverPresentation: Equatable, Sendable {
    /// The level of the screensaver's windows while it shows.
    public var level: Int
    /// The level a real agent uses (`NSWindow.Level.screenSaver`): what a test agent would have
    /// raised its windows to.
    public var intendedLevel: Int
    /// The windows go onto every Space, full-screen ones included.
    public var joinsFullScreenSpaces: Bool
    /// The windows take mouse clicks (they do not pass them through to the desktop).
    public var takesMouse: Bool
    /// The agent makes itself the active application and one of its windows the key window.
    public var activates: Bool
    /// The cursor is hidden.
    public var hidesCursor: Bool
    /// The application that was in front is read at the start and given the front back at the end.
    public var returnsFront: Bool
    /// True for a test agent: nothing above is done.
    public var hidden: Bool

    public static func plan(hiddenTestWindows: Bool, screenSaverLevel: Int, hiddenLevel: Int) -> ScreensaverPresentation {
        if hiddenTestWindows {
            return ScreensaverPresentation(level: hiddenLevel, intendedLevel: screenSaverLevel, joinsFullScreenSpaces: false,
                                           takesMouse: false, activates: false, hidesCursor: false, returnsFront: false, hidden: true)
        }
        return ScreensaverPresentation(level: screenSaverLevel, intendedLevel: screenSaverLevel, joinsFullScreenSpaces: true,
                                       takesMouse: true, activates: true, hidesCursor: true, returnsFront: true, hidden: false)
    }
}

/// `state.screensaver` (capability `screensaver`): the settings, every name present, and the
/// state. Beyond the contract: what the agent did to show it, so that tests can check that a test
/// agent touched nothing of the owner's screen.
public struct ScreensaverStatus: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var idleMinutes: Int
    public var source: ScreensaverSource
    public var respectMedia: Bool
    /// Round 3 (capability `screensaver-displays`): the displays with a source of their own, by
    /// UUID; absent while none has one.
    public var displays: [String: ScreensaverSource]?
    /// True from the moment it starts (also while its own wallpaper is still loading) until it ended.
    public var active: Bool
    /// Seconds since the last input, as the agent reads it now.
    public var idleSeconds: Double
    /// Seconds until it starts by itself; absent while it cannot start, while it shows and while
    /// it waits for input after an end.
    public var startsIn: Double?
    /// Why it would not start now (`ScreensaverBlock`); absent when nothing blocks and while it shows.
    public var blockedBy: String?

    // Beyond the contract.

    /// True while its own wallpaper is still being prepared.
    public var starting: Bool?
    /// While active: `idle` (it started by itself) or `request`.
    public var startedBy: String?
    /// How the last one ended (`ScreensaverEnd`).
    public var endedBy: String?
    /// True after an end that was not input, while the idle time is past the threshold: it starts
    /// again only after input and a new run of `idleMinutes`.
    public var waitsForInput: Bool?
    /// While active: what it shows, `current` or `item`; round 3: `mixed` (some displays their
    /// own wallpaper, others an item: `displays`).
    public var shows: String?
    /// While active: the level its windows are at.
    public var level: Int?
    /// The level of a real agent's screensaver (`NSWindow.Level.screenSaver`).
    public var intendedLevel: Int
    /// True for a test agent: its windows stay below the desktop picture, it never activates
    /// itself, never hides the cursor and never touches the front application.
    public var hiddenTestWindows: Bool
    /// While active: the agent made itself the active application (for the keyboard).
    public var tookKeyboard: Bool
    /// While active: the cursor is hidden.
    public var cursorHidden: Bool
    /// While active: the windows that show it, per display.
    public var windows: [ScreensaverWindow]?
    /// The last time the item could not be shown: why, and its code.
    public var error: String?
    public var errorCode: String?
    /// Review of round 2 of 1.0.0: while it shows its own wallpaper (source item), the rules
    /// that silence it now (`audioOutput`, `whenOtherAudio`); absent while none does.
    public var silencedBy: [String]?
    /// How often it started and ended since the agent started.
    public var starts: Int
    public var ends: Int
    /// `system` (IOKit's HIDIdleTime) or `test-hook`.
    public var idleSource: String
    /// `system` (IOPMCopyAssertionsByProcess) or `test-hook`.
    public var mediaSource: String
    /// With `blockedBy` `media`: the processes that hold a display-sleep assertion.
    public var mediaHeldBy: [String]?

    public init(settings: ScreensaverSettings, active: Bool, idleSeconds: Double, startsIn: Double?, blockedBy: ScreensaverBlock?,
                intendedLevel: Int, hiddenTestWindows: Bool, idleSource: String, mediaSource: String) {
        enabled = settings.enabled
        idleMinutes = settings.idleMinutes
        source = settings.source
        respectMedia = settings.respectMedia
        displays = settings.displays.isEmpty ? nil : settings.displays
        self.active = active
        self.idleSeconds = idleSeconds
        self.startsIn = startsIn
        self.blockedBy = blockedBy?.rawValue
        self.intendedLevel = intendedLevel
        self.hiddenTestWindows = hiddenTestWindows
        tookKeyboard = false
        cursorHidden = false
        starts = 0
        ends = 0
        self.idleSource = idleSource
        self.mediaSource = mediaSource
    }

    /// In words, for the status line of the client and for people (`driftglassctl screensaver`).
    public var summary: String {
        if active {
            return "showing" + (starting == true ? " (its wallpaper is still loading)" : "")
                + (startedBy == "request" ? ", started on request" : ", started after \(idleMinutes) min without input")
        }
        if let blockedBy {
            switch ScreensaverBlock(rawValue: blockedBy) {
            case .disabled?: return "off"
            case .locked?: return "will not start: the screen is locked"
            case .displayAsleep?: return "will not start: the display sleeps"
            case .systemScreenSaver?: return "will not start: the system's screen saver runs"
            case .media?: return "will not start: a video plays (a display-sleep assertion is held"
                + ((mediaHeldBy ?? []).isEmpty ? ")" : " by \((mediaHeldBy ?? []).joined(separator: ", ")))")
            case .battery?: return "will not start: a power rule pauses wallpapers"
            case .noWallpaper?: return "will not start: nothing to show"
            case nil: return "will not start: \(blockedBy)"
            }
        }
        if let startsIn { return "starts in \(Int(startsIn.rounded(.up))) s" }
        if waitsForInput == true { return "waits for input before it can start again" }
        return "waits"
    }
}

/// One window that shows the screensaver.
public struct ScreensaverWindow: Codable, Equatable, Sendable {
    /// The display (CGDirectDisplayID).
    public var display: UInt32
    /// CGWindowID, for single-window captures.
    public var windowNumber: Int?
    public var level: Int

    public init(display: UInt32, windowNumber: Int?, level: Int) {
        self.display = display
        self.windowNumber = windowNumber
        self.level = level
    }
}

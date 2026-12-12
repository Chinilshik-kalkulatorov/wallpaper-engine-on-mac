import Foundation

// Increment 11, round 2: what the window knows of the agent's new rules (the capabilities
// `playback-rules`, `other-audio` and `quality`), of `state.catalogue`, and of the keys the
// strip of a display gives its entries. Written against the contract's message shapes
// (docs/02-architecture.md, "Round 2: the window and the settings as Wallpaper Engine"): every
// name is a member of the `rules` object of `set-rules` and of `state.rules`.

/// One setting of the window «Настройки» that is a rule of the agent. The seven of before round 2
/// are `AgentRules.Name`; the three of them the new window shows are here too, under the same
/// names, so that one request shape serves all.
public enum EngineSetting: String, Sendable, CaseIterable, Equatable {
    // «Производительность» → «Воспроизведение».
    case whenFocused, whenCovered, whenFullscreen, whenOtherAudio, whenDisplayAsleep, onBattery, lowPowerMode
    // «Производительность» → «Качество».
    case fps, msaa, postprocessing, textureResolution, shadows, volumetrics, reflection, sceneScale
    // «Общее».
    case safeMode, audioOutput, audioGain, audioThreshold, clicks

    /// The rules that came with round 2 (the others are fields of `AgentRules`).
    public var isRoundTwo: Bool {
        switch self {
        case .onBattery, .lowPowerMode, .fps, .sceneScale, .clicks: return false
        default: return true
        }
    }

    /// The capability an agent must list, besides `rules`, before the control of this rule exists.
    public var capability: String? {
        switch self {
        case .whenFocused, .whenCovered, .whenFullscreen, .whenDisplayAsleep, .safeMode, .audioOutput, .audioGain, .audioThreshold:
            return "playback-rules"
        case .whenOtherAudio: return "other-audio"
        case .msaa, .postprocessing, .textureResolution, .shadows, .volumetrics, .reflection: return "quality"
        case .clicks: return "clicks"
        case .onBattery, .lowPowerMode, .fps, .sceneScale: return nil
        }
    }

    public enum Kind: Equatable, Sendable {
        /// One of these words, in the order of the list.
        case choice([String])
        case flag
        /// A number between two ends in steps.
        case number(ClosedRange<Double>, step: Double)
    }

    /// What the rule takes. `playbackRules`: the agent lists `playback-rules`, with which the
    /// two power rules also take `stop`.
    ///
    /// 1.1.0 (contract rule 3): `pausePicture` (the agent lists `pause-picture`) adds the value
    /// `pause-picture` to the cover and full-screen rules: the picture is held, the sound plays on.
    public func kind(playbackRules: Bool = true, pausePicture: Bool = true) -> Kind {
        switch self {
        case .whenFocused, .whenOtherAudio: return .choice(["run", "mute", "pause"])
        case .whenCovered, .whenFullscreen:
            return .choice(pausePicture ? ["run", "mute", EngineSetting.pausePictureValue, "pause", "stop"] : ["run", "mute", "pause", "stop"])
        case .whenDisplayAsleep: return .choice(["pause", "stop"])
        case .onBattery, .lowPowerMode: return .choice(playbackRules ? ["keep", "pause", "stop"] : ["keep", "pause"])
        case .msaa: return .choice(["none", "x2", "x4", "x8"])
        case .postprocessing: return .choice(["disabled", "enabled", "ultra"])
        case .textureResolution: return .choice(["full", "half"])
        case .shadows, .volumetrics: return .choice(["disabled", "low", "medium", "high", "ultra"])
        case .reflection, .safeMode, .audioOutput, .clicks: return .flag
        case .fps: return .number(10...120, step: 1)
        case .sceneScale: return .number(0.5...1, step: 0.05)
        case .audioGain: return .number(0...200, step: 1)
        case .audioThreshold: return .number(0...10, step: 0.1)
        }
    }

    /// 1.1.0: the word of «пауза изображения, звук продолжается» (the agent's capability and value
    /// `pause-picture`).
    public static let pausePictureValue = "pause-picture"

    /// The default of the contract for an agent with or without `pause-picture` (1.1.0, rule 3:
    /// another application focused or covering the desktop keeps the wallpaper running, full
    /// screen holds its picture and keeps its sound).
    public func standard(pausePicture: Bool) -> PropertyValue {
        guard pausePicture else { return standard }
        switch self {
        case .whenCovered: return .string("run")
        case .whenFullscreen: return .string(EngineSetting.pausePictureValue)
        default: return standard
        }
    }

    /// The default of the contract, for a control whose rule the agent does not report yet.
    public var standard: PropertyValue {
        switch self {
        case .whenFocused, .whenOtherAudio: return .string("run")
        case .whenCovered, .whenFullscreen, .whenDisplayAsleep: return .string("pause")
        case .onBattery, .lowPowerMode: return .string("keep")
        case .msaa: return .string("none")
        case .postprocessing: return .string("enabled")
        case .textureResolution: return .string("full")
        case .shadows, .volumetrics: return .string("medium")
        case .reflection, .safeMode, .audioOutput, .clicks: return .bool(true)
        case .fps: return .number(30)
        case .sceneScale: return .number(1)
        case .audioGain: return .number(50)
        case .audioThreshold: return .number(0)
        }
    }

    /// The value as the agent takes it, or nil when it would refuse it: a word of the list, a
    /// flag, a number brought into its range and onto its step.
    public func accepted(_ candidate: PropertyValue, playbackRules: Bool = true, pausePicture: Bool = true) -> PropertyValue? {
        switch kind(playbackRules: playbackRules, pausePicture: pausePicture) {
        case .choice(let words):
            guard case .string(let text) = candidate, words.contains(text) else { return nil }
            return candidate
        case .flag:
            if case .bool = candidate { return candidate }
            return nil
        case .number(let range, let step):
            guard case .number(let raw) = candidate, raw.isFinite else { return nil }
            let stepped = (raw / step).rounded() * step
            let clean = (stepped * 1_000_000).rounded() / 1_000_000
            return .number(min(max(clean, range.lowerBound), range.upperBound))
        }
    }

    /// Reads what `state.rules` holds under this name; nil for a value of another kind.
    func read(_ raw: Any?) -> PropertyValue? {
        switch kind() {
        case .choice(let words):
            guard let text = raw as? String, words.contains(text) else { return nil }
            return .string(text)
        case .flag:
            return Lenient.bool(raw).map { .bool($0) }
        case .number(let range, _):
            guard let number = Lenient.double(raw), range.contains(number) else { return nil }
            return .number(number)
        }
    }
}

extension AgentRules {
    /// The value the agent reports for a setting; nil for one it does not report.
    public func value(of setting: EngineSetting) -> PropertyValue? {
        switch setting {
        case .onBattery: return onBattery.map { .string($0) }
        case .lowPowerMode: return lowPowerMode.map { .string($0) }
        case .fps: return fps.map { .number(Double($0)) }
        case .sceneScale: return sceneScale.map { .number($0) }
        case .clicks: return clicks.map { .bool($0) }
        default: return more[setting.rawValue]
        }
    }
}

/// Wallpaper Engine's four buttons of «Качество» and what each writes (its `general.user` values;
/// `resolution` is our `textureResolution`).
public enum QualityPreset: String, Sendable, CaseIterable {
    case low, medium, high, ultra

    public var values: [(setting: EngineSetting, value: PropertyValue)] {
        switch self {
        case .low:
            return [(.msaa, .string("none")), (.textureResolution, .string("full")), (.fps, .number(10)), (.postprocessing, .string("disabled")),
                    (.reflection, .bool(false)), (.shadows, .string("low")), (.volumetrics, .string("low"))]
        case .medium:
            return [(.msaa, .string("none")), (.textureResolution, .string("full")), (.fps, .number(15)), (.postprocessing, .string("enabled")),
                    (.reflection, .bool(true)), (.shadows, .string("medium")), (.volumetrics, .string("medium"))]
        case .high:
            return [(.msaa, .string("x2")), (.textureResolution, .string("full")), (.fps, .number(25)), (.postprocessing, .string("enabled")),
                    (.reflection, .bool(true)), (.shadows, .string("high")), (.volumetrics, .string("high"))]
        case .ultra:
            return [(.msaa, .string("x2")), (.textureResolution, .string("full")), (.fps, .number(30)), (.postprocessing, .string("ultra")),
                    (.reflection, .bool(true)), (.shadows, .string("ultra")), (.volumetrics, .string("ultra"))]
        }
    }
}

/// `state.catalogue`: what the agent has of `agent-catalog.json`.
public struct CatalogueStatus: Sendable, Equatable {
    /// `missing`, `ok` or `unreadable`.
    public var file: String
    public var playlists: Int
    public var recent: Int
    public var problem: String?

    public init(file: String, playlists: Int = 0, recent: Int = 0, problem: String? = nil) {
        self.file = file
        self.playlists = playlists
        self.recent = recent
        self.problem = problem
    }

    static func parse(_ raw: Any?) -> CatalogueStatus? {
        guard let object = raw as? [String: Any], let file = object["file"] as? String else { return nil }
        return CatalogueStatus(file: DisplayText.clean(file, limit: 20), playlists: Lenient.int(object["playlists"]).map(Int.init) ?? 0,
                               recent: Lenient.int(object["recent"]).map(Int.init) ?? 0,
                               problem: (object["problem"] as? String).map { DisplayText.clean($0, limit: 300) })
    }
}

/// The key the strip gives an entry of a display's playlist in `set-playlist`: the item key of
/// the library, a mark, and the entry's own number, so that a wallpaper that is in the list
/// twice has two keys (the agent wants every key once) and the agent's report of what shows
/// names the entry. In the mode `weekday` a third part names the day (see `StripRequest`).
///
/// A key of a playlist of before round 2 (a saved playlist handed over by name) is the plain
/// item key, without the mark: that is how the two are told apart.
public enum PlaylistKey {
    static let mark = "#e"
    static let dayMark = "@d"

    public static func entry(item: String, entryID: Int64, day: Int? = nil) -> String {
        item + mark + String(entryID) + (day.map { dayMark + String($0) } ?? "")
    }

    /// The parts of a key the strip made; nil for any other key.
    public static func parts(_ key: String) -> (item: String, entryID: Int64, day: Int?)? {
        guard let range = key.range(of: mark, options: .backwards) else { return nil }
        var rest = String(key[range.upperBound...])
        var day: Int?
        if let dayRange = rest.range(of: dayMark) {
            day = Int(rest[dayRange.upperBound...])
            guard day != nil else { return nil }
            rest = String(rest[..<dayRange.lowerBound])
        }
        guard let entryID = Int64(rest), !rest.isEmpty, entryID >= 0 else { return nil }
        let item = String(key[..<range.lowerBound])
        return item.isEmpty ? nil : (item, entryID, day)
    }

    public static func isStripKey(_ key: String?) -> Bool { key.flatMap(parts) != nil }

    /// One entry of a display's playlist as the window remembers it between two readings of the
    /// library: the item key and whether its files are here.
    static func signature(key: String, present: Bool) -> String { key + "\t" + (present ? "1" : "0") }

    /// The item key of the library behind a key the agent reports: the part before the mark for
    /// a key of the strip, the key itself otherwise.
    public static func item(of key: String) -> String { parts(key)?.item ?? key }
}

extension DisplayInfo {
    /// True when this display plays the playlist its strip handed over (the key of what shows
    /// carries the strip's mark).
    public var playsStrip: Bool {
        guard let playlist else { return false }
        return PlaylistKey.isStripKey(playlist.key) || PlaylistKey.isStripKey(wallpaper?.playlistKey)
    }

    /// Stopped by the owner or by a rule: the renderer is unloaded, the wallpaper stays chosen.
    public var isStopped: Bool { pauseReasons.contains("stopped") || wallpaper?.stopped != nil }
}

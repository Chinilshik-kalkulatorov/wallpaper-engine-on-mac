import Foundation

/// What the agent does on battery and in Low Power Mode (the rules `onBattery`, `lowPowerMode`).
public enum PowerRule: String, Codable, CaseIterable, Sendable {
    case keep
    case pause
    /// Round 2 of 1.0.0 (capability `playback-rules`): held, and the renderer is unloaded.
    case stop
}

/// The rule `audio` (increment 6): capture system sound for wallpapers that react to it.
public enum AudioRule: String, Codable, CaseIterable, Sendable {
    case on
    case off
}

/// What a playback rule does while its condition holds (capability `playback-rules`; Wallpaper
/// Engine's «Продолжать работу», «Заглушить», «Пауза», «Остановить (освободить память)»).
public enum RuleAction: String, Codable, CaseIterable, Sendable {
    case run
    case mute
    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): only the picture is held.
    /// A wallpaper that plays sound goes on playing it (`PlaybackRules.outcome`, `pictureHeldBy`);
    /// one that plays none is held as by `pause`. Offered for `whenCovered` and `whenFullscreen`.
    case pausePicture = "pause-picture"
    case pause
    /// Held, and the renderer is unloaded; the wallpaper stays chosen and is loaded again when
    /// the condition ends.
    case stop

    /// How much a rule takes away: the strongest of several rules that hold decides.
    public var weight: Int {
        switch self {
        case .run: return 0
        case .mute: return 1
        case .pausePicture: return 2
        case .pause: return 3
        case .stop: return 4
        }
    }
}

/// Wallpaper Engine's «Полноэкранное сглаживание» (capability `quality`).
public enum QualityMSAA: String, Codable, CaseIterable, Sendable {
    case none, x2, x4, x8
    /// Samples per pixel: 0, 2, 4 or 8.
    public var samples: Int {
        switch self {
        case .none: return 0
        case .x2: return 2
        case .x4: return 4
        case .x8: return 8
        }
    }
}

/// «Пост-обработка».
public enum QualityPostProcessing: String, Codable, CaseIterable, Sendable {
    case disabled, enabled, ultra
}

/// «Тени» and «Объёмный свет».
public enum QualityLevel: String, Codable, CaseIterable, Sendable {
    case disabled, low, medium, high, ultra
    /// 0 to 4, as the scene engines count them.
    public var number: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// «Разрешение текстур». Here it is the share of the pixels scenes are drawn with: `full` is 1,
/// `half` is 0.5 (on top of the rule `sceneScale`); textures themselves are not reduced.
public enum QualityTextureResolution: String, Codable, CaseIterable, Sendable {
    case full, half
    public var sceneScale: Double { self == .half ? 0.5 : 1 }
}

/// The six settings of the capability `quality`, as a scene host gets them.
public struct SceneQualitySettings: Codable, Equatable, Sendable {
    public var msaa: QualityMSAA
    public var postprocessing: QualityPostProcessing
    public var shadows: QualityLevel
    public var volumetrics: QualityLevel
    public var reflection: Bool

    /// Wallpaper Engine's first-run preset «Среднее», which is also what the wm engine draws
    /// with when it is told nothing.
    public init(msaa: QualityMSAA = .none, postprocessing: QualityPostProcessing = .enabled, shadows: QualityLevel = .medium,
                volumetrics: QualityLevel = .medium, reflection: Bool = true) {
        self.msaa = msaa
        self.postprocessing = postprocessing
        self.shadows = shadows
        self.volumetrics = volumetrics
        self.reflection = reflection
    }

    /// The names, in the order of the contract.
    public static let names = ["msaa", "postprocessing", "shadows", "volumetrics", "reflection"]
}

/// The rules (docs/02-architecture.md, "Increment 4 contract", section "Rules", the rule `clicks`
/// of the finishing round, and round 2 of "Increment 11 contract": the capabilities
/// `playback-rules` and `quality`; `state.rules`), every name present. Saved in
/// `agent-state.json`.
public struct AgentRules: Codable, Equatable, Sendable {
    /// While the Mac runs on battery: `keep`, `pause` (reason `battery`) or `stop`.
    public var onBattery: PowerRule
    /// While Low Power Mode is on: `keep`, `pause` (reason `low-power`) or `stop`.
    public var lowPowerMode: PowerRule
    /// The default frame-rate limit for scenes and web pages, 10 to 120.
    public var fps: Int
    /// Scenes are drawn at this share of the display's pixels and scaled up, 0.5 to 1.
    public var sceneScale: Double
    /// Forward clicks on the desktop to a wallpaper that takes them (capability `clicks`). With
    /// false the agent installs no monitor for the mouse button at all.
    public var clicks: Bool
    /// 1.1.1: the wallpaper windows sit above the Finder's desktop icons (below every window of an
    /// application), so the wallpaper is seen whole. The Finder and its settings are not touched.
    public var hideIcons: Bool = false
    /// Audio response (capability `audio`): `on` lets wallpapers that read sound have it; `off`
    /// means no capture, and every consumer gets silence.
    public var audio: AudioRule

    // Round 2 of 1.0.0, capability `playback-rules`.

    /// «Другое приложение выбрано»: another application is in front and has a window on the
    /// display. `run`, `mute` or `pause` (reason `app-focused`).
    public var whenFocused: RuleAction
    /// The wallpaper's window is covered, or on another Space. `run`, `mute`, `pause-picture`,
    /// `pause` (reason `occluded`) or `stop`. It replaces `pauseWhenCovered`. Default `run`
    /// since 1.1.0 (Wallpaper Engine's «Другое приложение развёрнуто: Продолжать работу»).
    public var whenCovered: RuleAction
    /// «Другое приложение в полный экран»: a window of another application fills the display.
    /// `run`, `mute`, `pause-picture`, `pause` (reason `fullscreen`) or `stop`. Default
    /// `pause-picture` since 1.1.0: the picture is held, the sound plays on.
    public var whenFullscreen: RuleAction
    /// «Другое приложение проигрывает аудио»: `run`, `mute` or `pause` (reason `other-audio`).
    /// Only an agent that announces `other-audio` has it (`AgentRules.otherAudioSupported`).
    public var whenOtherAudio: RuleAction
    /// «Монитор в спящем режиме»: `pause` (reason `display-asleep`, as before) or `stop`.
    public var whenDisplayAsleep: RuleAction
    /// «Вывод звука»: false silences every wallpaper, whatever its own switch says.
    public var audioOutput: Bool
    /// «Громкость записи», 0 to 200: what audio response multiplies the captured sound with, in
    /// percent of 50 (50 changes nothing, 100 doubles, 0 is silence).
    public var audioGain: Int
    /// «Порог записи», 0 to 10: spectrum values below this many hundredths are delivered as 0.
    public var audioThreshold: Double
    /// «Защита от сбоев»: after two abnormal ends in a row within a minute of starting, the next
    /// start does not restore the saved wallpaper (`state.restoreSkipped`). False restores always.
    public var safeMode: Bool

    // Capability `quality`.

    public var msaa: QualityMSAA
    public var postprocessing: QualityPostProcessing
    public var shadows: QualityLevel
    public var volumetrics: QualityLevel
    public var reflection: Bool
    public var textureResolution: QualityTextureResolution

    /// Whether this build of the agent has the rule `whenOtherAudio`. Probe 4b of step 0 (b)
    /// decides it (NOTES.md, round 2): Core Audio's process objects must say that another
    /// process plays sound, without a permission and without a prompt.
    public static let otherAudioSupported = OtherAudioProbe.passed

    /// `pauseWhenCovered` is taken for one more version: true is `whenCovered` `pause`, false is `run`.
    public init(onBattery: PowerRule = .keep, lowPowerMode: PowerRule = .keep, fps: Int = 30, sceneScale: Double = 1,
                pauseWhenCovered: Bool? = nil, clicks: Bool = true, audio: AudioRule = .on,
                whenFocused: RuleAction = .run, whenCovered: RuleAction = .run, whenFullscreen: RuleAction = .pausePicture,
                whenOtherAudio: RuleAction = .run, whenDisplayAsleep: RuleAction = .pause, audioOutput: Bool = true,
                audioGain: Int = AgentRules.defaultAudioGain, audioThreshold: Double = 0, safeMode: Bool = true,
                quality: SceneQualitySettings = SceneQualitySettings(), textureResolution: QualityTextureResolution = .full) {
        self.audio = audio
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
        self.fps = fps
        self.sceneScale = sceneScale
        self.clicks = clicks
        self.hideIcons = false
        self.whenFocused = whenFocused
        self.whenCovered = pauseWhenCovered.map { $0 ? .pause : .run } ?? whenCovered
        self.whenFullscreen = whenFullscreen
        self.whenOtherAudio = whenOtherAudio
        self.whenDisplayAsleep = whenDisplayAsleep
        self.audioOutput = audioOutput
        self.audioGain = audioGain
        self.audioThreshold = audioThreshold
        self.safeMode = safeMode
        self.msaa = quality.msaa
        self.postprocessing = quality.postprocessing
        self.shadows = quality.shadows
        self.volumetrics = quality.volumetrics
        self.reflection = quality.reflection
        self.textureResolution = textureResolution
    }

    /// The old name of `whenCovered`, kept in `state.rules` for one more version: true while a
    /// covered wallpaper is held (`pause-picture`, `pause` or `stop`; `pause-picture` holds the
    /// picture only, and only of a wallpaper that plays sound).
    public var pauseWhenCovered: Bool { whenCovered.weight >= RuleAction.pausePicture.weight }

    /// 1.1.0 (contract rule 3): the defaults the owner's saved rules are moved to once
    /// (`PersistedState.soundRulesMigration`): another application focused or covering the
    /// desktop keeps the wallpaper running, full screen holds its picture and keeps its sound.
    public static let soundDefaults: (whenFocused: RuleAction, whenCovered: RuleAction, whenFullscreen: RuleAction)
        = (.run, .run, .pausePicture)

    /// These rules with `soundDefaults` in their three places; everything else is kept.
    public func withSoundDefaults() -> AgentRules {
        var rules = self
        rules.whenFocused = Self.soundDefaults.whenFocused
        rules.whenCovered = Self.soundDefaults.whenCovered
        rules.whenFullscreen = Self.soundDefaults.whenFullscreen
        return rules
    }

    /// The quality settings a scene host gets.
    public var quality: SceneQualitySettings {
        SceneQualitySettings(msaa: msaa, postprocessing: postprocessing, shadows: shadows, volumetrics: volumetrics, reflection: reflection)
    }

    /// The share of the pixels scenes are drawn with: the rule `sceneScale` times what
    /// `textureResolution` stands for.
    public var effectiveSceneScale: Double { sceneScale * textureResolution.sceneScale }

    public static let playbackNames = ["whenFocused", "whenCovered", "whenFullscreen"]
        + (otherAudioSupported ? ["whenOtherAudio"] : [])
        + ["whenDisplayAsleep", "audioOutput", "audioGain", "audioThreshold", "safeMode"]
    public static let qualityNames = SceneQualitySettings.names + ["textureResolution"]
    /// Every name a `set-rules` takes. `pauseWhenCovered` is the old spelling of `whenCovered`.
    public static let names = ["onBattery", "lowPowerMode", "fps", "sceneScale", "pauseWhenCovered", "clicks", "audio"]
        + playbackNames + qualityNames + ["hideIcons"]
    public static let fpsRange = 10...120
    public static let sceneScaleRange = 0.5...1.0
    public static let audioGainRange = 0...200
    public static let defaultAudioGain = 50
    public static let audioThresholdRange = 0.0...10.0

    /// The actions each playback rule takes, in the order a message lists them.
    public static func actions(of name: String) -> [RuleAction] {
        switch name {
        case "whenFocused", "whenOtherAudio": return [.run, .mute, .pause]
        case "whenCovered", "whenFullscreen": return [.run, .mute, .pausePicture, .pause, .stop]
        case "whenDisplayAsleep": return [.pause, .stop]
        default: return []
        }
    }

    enum CodingKeys: String, CodingKey {
        case onBattery, lowPowerMode, fps, sceneScale, pauseWhenCovered, clicks, hideIcons, audio
        case whenFocused, whenCovered, whenFullscreen, whenOtherAudio, whenDisplayAsleep, audioOutput, audioGain, audioThreshold, safeMode
        case msaa, postprocessing, shadows, volumetrics, reflection, textureResolution
    }

    /// Decodes what an older or damaged file holds name by name: a value that is missing or out of
    /// its range keeps its default. A file from before round 2 has `pauseWhenCovered` and no
    /// `whenCovered`: false becomes `run`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AgentRules()
        func action(_ key: CodingKeys, _ fallback: RuleAction) -> RuleAction {
            guard let value = (try? container.decodeIfPresent(RuleAction.self, forKey: key)) ?? nil,
                  Self.actions(of: key.rawValue).contains(value) else { return fallback }
            return value
        }
        onBattery = (try? container.decodeIfPresent(PowerRule.self, forKey: .onBattery)) ?? defaults.onBattery
        lowPowerMode = (try? container.decodeIfPresent(PowerRule.self, forKey: .lowPowerMode)) ?? defaults.lowPowerMode
        let fps = (try? container.decodeIfPresent(Int.self, forKey: .fps)) ?? defaults.fps
        self.fps = Self.fpsRange.contains(fps) ? fps : defaults.fps
        let scale = (try? container.decodeIfPresent(Double.self, forKey: .sceneScale)) ?? defaults.sceneScale
        sceneScale = Self.sceneScaleRange.contains(scale) ? scale : defaults.sceneScale
        clicks = (try? container.decodeIfPresent(Bool.self, forKey: .clicks)) ?? defaults.clicks
        hideIcons = (try? container.decodeIfPresent(Bool.self, forKey: .hideIcons)) ?? defaults.hideIcons
        audio = (try? container.decodeIfPresent(AudioRule.self, forKey: .audio)) ?? defaults.audio
        let old = (try? container.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered)) ?? nil
        whenCovered = container.contains(.whenCovered) ? action(.whenCovered, defaults.whenCovered)
            : (old.map { $0 ? .pause : .run } ?? defaults.whenCovered)
        whenFocused = action(.whenFocused, defaults.whenFocused)
        whenFullscreen = action(.whenFullscreen, defaults.whenFullscreen)
        whenOtherAudio = Self.otherAudioSupported ? action(.whenOtherAudio, defaults.whenOtherAudio) : defaults.whenOtherAudio
        whenDisplayAsleep = action(.whenDisplayAsleep, defaults.whenDisplayAsleep)
        audioOutput = (try? container.decodeIfPresent(Bool.self, forKey: .audioOutput)) ?? defaults.audioOutput
        let gain = (try? container.decodeIfPresent(Int.self, forKey: .audioGain)) ?? defaults.audioGain
        audioGain = Self.audioGainRange.contains(gain) ? gain : defaults.audioGain
        let threshold = (try? container.decodeIfPresent(Double.self, forKey: .audioThreshold)) ?? defaults.audioThreshold
        audioThreshold = Self.audioThresholdRange.contains(threshold) ? threshold : defaults.audioThreshold
        safeMode = (try? container.decodeIfPresent(Bool.self, forKey: .safeMode)) ?? defaults.safeMode
        msaa = (try? container.decodeIfPresent(QualityMSAA.self, forKey: .msaa)) ?? defaults.msaa
        postprocessing = (try? container.decodeIfPresent(QualityPostProcessing.self, forKey: .postprocessing)) ?? defaults.postprocessing
        shadows = (try? container.decodeIfPresent(QualityLevel.self, forKey: .shadows)) ?? defaults.shadows
        volumetrics = (try? container.decodeIfPresent(QualityLevel.self, forKey: .volumetrics)) ?? defaults.volumetrics
        reflection = (try? container.decodeIfPresent(Bool.self, forKey: .reflection)) ?? defaults.reflection
        textureResolution = (try? container.decodeIfPresent(QualityTextureResolution.self, forKey: .textureResolution)) ?? defaults.textureResolution
    }

    /// Every name present; `whenOtherAudio` only in a build that has the rule.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(onBattery, forKey: .onBattery)
        try container.encode(lowPowerMode, forKey: .lowPowerMode)
        try container.encode(fps, forKey: .fps)
        try container.encode(sceneScale, forKey: .sceneScale)
        try container.encode(pauseWhenCovered, forKey: .pauseWhenCovered)
        try container.encode(clicks, forKey: .clicks)
        try container.encode(hideIcons, forKey: .hideIcons)
        try container.encode(audio, forKey: .audio)
        try container.encode(whenFocused, forKey: .whenFocused)
        try container.encode(whenCovered, forKey: .whenCovered)
        try container.encode(whenFullscreen, forKey: .whenFullscreen)
        if Self.otherAudioSupported { try container.encode(whenOtherAudio, forKey: .whenOtherAudio) }
        try container.encode(whenDisplayAsleep, forKey: .whenDisplayAsleep)
        try container.encode(audioOutput, forKey: .audioOutput)
        try container.encode(audioGain, forKey: .audioGain)
        try container.encode(audioThreshold, forKey: .audioThreshold)
        try container.encode(safeMode, forKey: .safeMode)
        try container.encode(msaa, forKey: .msaa)
        try container.encode(postprocessing, forKey: .postprocessing)
        try container.encode(shadows, forKey: .shadows)
        try container.encode(volumetrics, forKey: .volumetrics)
        try container.encode(reflection, forKey: .reflection)
        try container.encode(textureResolution, forKey: .textureResolution)
    }

    /// The value of a rule as the log and a message write it.
    public func text(of name: String) -> String {
        switch name {
        case "onBattery": return onBattery.rawValue
        case "lowPowerMode": return lowPowerMode.rawValue
        case "fps": return String(fps)
        case "sceneScale": return ControlValue.number(sceneScale).displayText
        case "pauseWhenCovered": return String(pauseWhenCovered)
        case "clicks": return String(clicks)
        case "hideIcons": return String(hideIcons)
        case "audio": return audio.rawValue
        case "whenFocused": return whenFocused.rawValue
        case "whenCovered": return whenCovered.rawValue
        case "whenFullscreen": return whenFullscreen.rawValue
        case "whenOtherAudio": return whenOtherAudio.rawValue
        case "whenDisplayAsleep": return whenDisplayAsleep.rawValue
        case "audioOutput": return String(audioOutput)
        case "audioGain": return String(audioGain)
        case "audioThreshold": return ControlValue.number(audioThreshold).displayText
        case "safeMode": return String(safeMode)
        case "msaa": return msaa.rawValue
        case "postprocessing": return postprocessing.rawValue
        case "shadows": return shadows.rawValue
        case "volumetrics": return volumetrics.rawValue
        case "reflection": return String(reflection)
        case "textureResolution": return textureResolution.rawValue
        default: return ""
        }
    }

    /// The names whose value differs from `other`, in the order of `names` (`whenCovered` under
    /// its own name only).
    public func differences(from other: AgentRules) -> [String] {
        Self.names.filter { $0 != "pauseWhenCovered" && text(of: $0) != other.text(of: $0) }
    }

    /// The pause reasons the power rules give for this power state: `battery` while on battery
    /// and the rule says pause or stop, `low-power` likewise.
    public func powerReasons(_ power: PowerState) -> Set<PauseReason> {
        var reasons: Set<PauseReason> = []
        if onBattery != .keep, power.onBattery { reasons.insert(.battery) }
        if lowPowerMode != .keep, power.lowPowerMode { reasons.insert(.lowPower) }
        return reasons
    }
}

/// The `rules` object of a `set-rules` request: the names given, and those set back to their
/// default with JSON null.
public struct RuleChanges: Equatable, Sendable {
    public var onBattery: PowerRule?
    public var lowPowerMode: PowerRule?
    public var fps: Int?
    public var sceneScale: Double?
    /// The old spelling of `whenCovered` (true: `pause`, false: `run`); `whenCovered` wins when
    /// both are given.
    public var pauseWhenCovered: Bool?
    public var clicks: Bool?
    public var hideIcons: Bool?
    public var audio: AudioRule?
    public var whenFocused: RuleAction?
    public var whenCovered: RuleAction?
    public var whenFullscreen: RuleAction?
    public var whenOtherAudio: RuleAction?
    public var whenDisplayAsleep: RuleAction?
    public var audioOutput: Bool?
    public var audioGain: Int?
    public var audioThreshold: Double?
    public var safeMode: Bool?
    public var msaa: QualityMSAA?
    public var postprocessing: QualityPostProcessing?
    public var shadows: QualityLevel?
    public var volumetrics: QualityLevel?
    public var reflection: Bool?
    public var textureResolution: QualityTextureResolution?
    /// Names given as null: back to the default.
    public var resets: Set<String> = []

    public init(onBattery: PowerRule? = nil, lowPowerMode: PowerRule? = nil, fps: Int? = nil, sceneScale: Double? = nil,
                pauseWhenCovered: Bool? = nil, clicks: Bool? = nil, hideIcons: Bool? = nil, audio: AudioRule? = nil, resets: Set<String> = []) {
        self.hideIcons = hideIcons
        self.audio = audio
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
        self.fps = fps
        self.sceneScale = sceneScale
        self.pauseWhenCovered = pauseWhenCovered
        self.clicks = clicks
        self.resets = resets
    }

    /// These changes over `rules`.
    public func applied(to rules: AgentRules) -> AgentRules {
        var result = rules
        let defaults = AgentRules()
        if resets.contains("onBattery") { result.onBattery = defaults.onBattery }
        if resets.contains("lowPowerMode") { result.lowPowerMode = defaults.lowPowerMode }
        if resets.contains("fps") { result.fps = defaults.fps }
        if resets.contains("sceneScale") { result.sceneScale = defaults.sceneScale }
        if resets.contains("pauseWhenCovered") || resets.contains("whenCovered") { result.whenCovered = defaults.whenCovered }
        if resets.contains("clicks") { result.clicks = defaults.clicks }
        if resets.contains("hideIcons") { result.hideIcons = defaults.hideIcons }
        if resets.contains("audio") { result.audio = defaults.audio }
        if resets.contains("whenFocused") { result.whenFocused = defaults.whenFocused }
        if resets.contains("whenFullscreen") { result.whenFullscreen = defaults.whenFullscreen }
        if resets.contains("whenOtherAudio") { result.whenOtherAudio = defaults.whenOtherAudio }
        if resets.contains("whenDisplayAsleep") { result.whenDisplayAsleep = defaults.whenDisplayAsleep }
        if resets.contains("audioOutput") { result.audioOutput = defaults.audioOutput }
        if resets.contains("audioGain") { result.audioGain = defaults.audioGain }
        if resets.contains("audioThreshold") { result.audioThreshold = defaults.audioThreshold }
        if resets.contains("safeMode") { result.safeMode = defaults.safeMode }
        if resets.contains("msaa") { result.msaa = defaults.msaa }
        if resets.contains("postprocessing") { result.postprocessing = defaults.postprocessing }
        if resets.contains("shadows") { result.shadows = defaults.shadows }
        if resets.contains("volumetrics") { result.volumetrics = defaults.volumetrics }
        if resets.contains("reflection") { result.reflection = defaults.reflection }
        if resets.contains("textureResolution") { result.textureResolution = defaults.textureResolution }
        if let onBattery { result.onBattery = onBattery }
        if let lowPowerMode { result.lowPowerMode = lowPowerMode }
        if let fps { result.fps = fps }
        if let sceneScale { result.sceneScale = sceneScale }
        if let pauseWhenCovered { result.whenCovered = pauseWhenCovered ? .pause : .run }
        if let whenCovered { result.whenCovered = whenCovered }
        if let clicks { result.clicks = clicks }
        if let hideIcons { result.hideIcons = hideIcons }
        if let audio { result.audio = audio }
        if let whenFocused { result.whenFocused = whenFocused }
        if let whenFullscreen { result.whenFullscreen = whenFullscreen }
        if let whenOtherAudio { result.whenOtherAudio = whenOtherAudio }
        if let whenDisplayAsleep { result.whenDisplayAsleep = whenDisplayAsleep }
        if let audioOutput { result.audioOutput = audioOutput }
        if let audioGain { result.audioGain = audioGain }
        if let audioThreshold { result.audioThreshold = audioThreshold }
        if let safeMode { result.safeMode = safeMode }
        if let msaa { result.msaa = msaa }
        if let postprocessing { result.postprocessing = postprocessing }
        if let shadows { result.shadows = shadows }
        if let volumetrics { result.volumetrics = volumetrics }
        if let reflection { result.reflection = reflection }
        if let textureResolution { result.textureResolution = textureResolution }
        return result
    }

    /// Reads the `rules` object (a value produced by `JSONSerialization`). An unknown name, or
    /// something that is not an object or names nothing, is `bad-request`; a value of the wrong
    /// type or out of its range is `invalid-property`, and the text names the rule and what it
    /// takes.
    public static func parse(_ raw: Any) -> Result<RuleChanges, Failure> {
        guard let object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "field \"rules\" must be an object of rule names and values"))
        }
        guard !object.isEmpty else { return .failure(Failure(.badRequest, "\"rules\" names no rule")) }
        let unknown = object.keys.filter { !AgentRules.names.contains($0) }.sorted()
        guard unknown.isEmpty else {
            return .failure(Failure(.badRequest, "unknown rule \(unknown.map { "\"\($0)\"" }.joined(separator: ", ")) "
                + "(known: \(AgentRules.names.joined(separator: ", ")))"))
        }
        var changes = RuleChanges()
        func invalid(_ text: String) -> Result<RuleChanges, Failure> { .failure(Failure(.invalidProperty, text)) }
        func shown(_ name: String) -> String { PlaylistSpec.shown(object[name] as Any) }
        func given(_ name: String) -> Any? {
            guard let value = object[name], !(value is NSNull) else { return nil }
            return value
        }
        func choice<T: RawRepresentable & CaseIterable>(_ name: String, _ type: T.Type, among allowed: [T]? = nil) -> Result<T?, Failure>
            where T.RawValue == String, T: Equatable {
            guard let value = given(name) else { return .success(nil) }
            let cases = allowed ?? Array(T.allCases)
            guard let text = value as? String, let parsed = T(rawValue: text), cases.contains(parsed) else {
                let known = cases.map(\.rawValue)
                let list = known.count > 1 ? known.dropLast().joined(separator: ", ") + " or " + (known.last ?? "") : known.joined()
                return .failure(Failure(.invalidProperty, "rule \"\(name)\" takes \(list), not \(shown(name))"))
            }
            return .success(parsed)
        }
        func flag(_ name: String) -> Result<Bool?, Failure> {
            guard let value = given(name) else { return .success(nil) }
            guard let number = value as? NSNumber, ControlRequest.isBoolean(number) else {
                return .failure(Failure(.invalidProperty, "rule \"\(name)\" takes true or false, not \(shown(name))"))
            }
            return .success(number.boolValue)
        }
        for (name, value) in object where value is NSNull { changes.resets.insert(name) }
        do {
            changes.onBattery = try choice("onBattery", PowerRule.self).get()
            changes.lowPowerMode = try choice("lowPowerMode", PowerRule.self).get()
            changes.whenFocused = try choice("whenFocused", RuleAction.self, among: AgentRules.actions(of: "whenFocused")).get()
            changes.whenCovered = try choice("whenCovered", RuleAction.self, among: AgentRules.actions(of: "whenCovered")).get()
            changes.whenFullscreen = try choice("whenFullscreen", RuleAction.self, among: AgentRules.actions(of: "whenFullscreen")).get()
            changes.whenOtherAudio = try choice("whenOtherAudio", RuleAction.self, among: AgentRules.actions(of: "whenOtherAudio")).get()
            changes.whenDisplayAsleep = try choice("whenDisplayAsleep", RuleAction.self, among: AgentRules.actions(of: "whenDisplayAsleep")).get()
            changes.msaa = try choice("msaa", QualityMSAA.self).get()
            changes.postprocessing = try choice("postprocessing", QualityPostProcessing.self).get()
            changes.shadows = try choice("shadows", QualityLevel.self).get()
            changes.volumetrics = try choice("volumetrics", QualityLevel.self).get()
            changes.textureResolution = try choice("textureResolution", QualityTextureResolution.self).get()
            changes.pauseWhenCovered = try flag("pauseWhenCovered").get()
            changes.clicks = try flag("clicks").get()
            changes.hideIcons = try flag("hideIcons").get()
            changes.audioOutput = try flag("audioOutput").get()
            changes.safeMode = try flag("safeMode").get()
            changes.reflection = try flag("reflection").get()
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(Failure(.internal, "\(error)"))
        }
        if let value = given("fps") {
            guard let number = value as? NSNumber, !ControlRequest.isBoolean(number), number.doubleValue.isFinite,
                  number.doubleValue == number.doubleValue.rounded(),
                  AgentRules.fpsRange.contains(Int(exactly: number.doubleValue) ?? -1) else {
                return invalid("rule \"fps\" takes a whole number from \(AgentRules.fpsRange.lowerBound) to \(AgentRules.fpsRange.upperBound), not \(shown("fps"))")
            }
            changes.fps = Int(number.doubleValue)
        }
        if let value = given("sceneScale") {
            guard let number = value as? NSNumber, !ControlRequest.isBoolean(number),
                  AgentRules.sceneScaleRange.contains(number.doubleValue) else {
                return invalid("rule \"sceneScale\" takes a number from 0.5 to 1, not \(shown("sceneScale"))")
            }
            changes.sceneScale = number.doubleValue
        }
        if let value = given("audioGain") {
            guard let number = value as? NSNumber, !ControlRequest.isBoolean(number), number.doubleValue.isFinite,
                  number.doubleValue == number.doubleValue.rounded(),
                  AgentRules.audioGainRange.contains(Int(exactly: number.doubleValue) ?? -1) else {
                return invalid("rule \"audioGain\" takes a whole number from 0 to 200, not \(shown("audioGain"))")
            }
            changes.audioGain = Int(number.doubleValue)
        }
        if let value = given("audioThreshold") {
            guard let number = value as? NSNumber, !ControlRequest.isBoolean(number),
                  AgentRules.audioThresholdRange.contains(number.doubleValue) else {
                return invalid("rule \"audioThreshold\" takes a number from 0 to 10, not \(shown("audioThreshold"))")
            }
            changes.audioThreshold = number.doubleValue
        }
        if let value = given("audio") {
            // `on` and `off`, as the contract writes them; true and false are taken too.
            if let text = value as? String, let rule = AudioRule(rawValue: text) {
                changes.audio = rule
            } else if let number = value as? NSNumber, ControlRequest.isBoolean(number) {
                changes.audio = number.boolValue ? .on : .off
            } else {
                return invalid("rule \"audio\" takes on or off, not \(shown("audio"))")
            }
        }
        return .success(changes)
    }

    /// For `JSONSerialization`: the names given, nulls for the resets.
    public var jsonObject: [String: Any] {
        var object: [String: Any] = [:]
        for name in resets { object[name] = NSNull() }
        if let onBattery { object["onBattery"] = onBattery.rawValue }
        if let lowPowerMode { object["lowPowerMode"] = lowPowerMode.rawValue }
        if let fps { object["fps"] = fps }
        if let sceneScale { object["sceneScale"] = sceneScale }
        if let pauseWhenCovered { object["pauseWhenCovered"] = pauseWhenCovered }
        if let clicks { object["clicks"] = clicks }
        if let hideIcons { object["hideIcons"] = hideIcons }
        if let audio { object["audio"] = audio.rawValue }
        if let whenFocused { object["whenFocused"] = whenFocused.rawValue }
        if let whenCovered { object["whenCovered"] = whenCovered.rawValue }
        if let whenFullscreen { object["whenFullscreen"] = whenFullscreen.rawValue }
        if let whenOtherAudio { object["whenOtherAudio"] = whenOtherAudio.rawValue }
        if let whenDisplayAsleep { object["whenDisplayAsleep"] = whenDisplayAsleep.rawValue }
        if let audioOutput { object["audioOutput"] = audioOutput }
        if let audioGain { object["audioGain"] = audioGain }
        if let audioThreshold { object["audioThreshold"] = audioThreshold }
        if let safeMode { object["safeMode"] = safeMode }
        if let msaa { object["msaa"] = msaa.rawValue }
        if let postprocessing { object["postprocessing"] = postprocessing.rawValue }
        if let shadows { object["shadows"] = shadows.rawValue }
        if let volumetrics { object["volumetrics"] = volumetrics.rawValue }
        if let reflection { object["reflection"] = reflection }
        if let textureResolution { object["textureResolution"] = textureResolution.rawValue }
        return object
    }
}

/// Where the Mac's power comes from, and whether Low Power Mode is on. Read by the agent from
/// IOKit's power sources and `ProcessInfo` (or from a test hook).
public struct PowerState: Codable, Equatable, Sendable {
    public var onBattery: Bool
    public var lowPowerMode: Bool

    public init(onBattery: Bool = false, lowPowerMode: Bool = false) {
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
    }

    /// The test hook `DRIFTGLASS_TEST_POWER`: names separated by commas, `battery` or `ac`, and
    /// `low-power`. Nil for anything else.
    public static func parse(testValue text: String) -> PowerState? {
        var state = PowerState()
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
            switch part {
            case "battery": state.onBattery = true
            case "ac": state.onBattery = false
            case "low-power": state.lowPowerMode = true
            case "": continue
            default: return nil
            }
        }
        return state
    }

    public static let testVariable = "DRIFTGLASS_TEST_POWER"
}

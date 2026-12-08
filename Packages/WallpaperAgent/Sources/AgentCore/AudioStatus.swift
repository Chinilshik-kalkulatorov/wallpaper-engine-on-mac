import Foundation

/// `state.audio` (capability `audio`; docs/02-architecture.md, "Agent: audio response",
/// "Status").
public struct AudioStatus: Codable, Equatable, Sendable {
    /// The rule `audio`: `on` or `off`.
    public var rule: String
    /// `granted`, `denied`, `not-determined` or `unknown` (as the audio helper last read it; a
    /// synthetic source and an agent that never ran the helper say `unknown`).
    public var permission: String
    /// `system`, `test-tone`, `test-sweep`, `test-file` or `none`.
    public var source: String
    /// True while sound is captured (the helper's tap delivers, or the synthetic source runs).
    public var capturing: Bool
    /// The audio helper: `not-running`, `starting`, `running` or `failed`.
    public var helper: String
    /// Its process id while it runs.
    public var helperPid: Int32?
    public var sampleRate: Double?
    /// 2 for stereo, 1 for a mono tap.
    public var channels: Int?
    /// The largest band of the newest spectrum (0 when nothing is analysed).
    public var level: Double
    /// The displays whose wallpaper asks for sound now.
    public var demand: [UInt32]
    /// Rebuilds of the tap since the helper started.
    public var rebuilds: Int
    public var lastError: String?

    // Beyond the contract.
    /// Capture is wanted (demand, or the 3 s after it).
    public var wanted: Bool
    /// Web pages that registered an audio listener and play, and how often listeners were
    /// handed values since the agent started.
    public var listeners: Int
    public var deliveries: Int
    /// Frames the source delivered, as far as the agent knows (the synthetic source; for the
    /// system source the helper's own count).
    public var frames: UInt64
    /// The path of the shared ring (`<run-time directory>/audio/pcm.ring`), once the agent made
    /// it; absent without a source of sound.
    public var ring: String?
    /// Round 2 of 1.0.0 (capability `playback-rules`): the rules `audioGain` and
    /// `audioThreshold` as they are in force, and whom they reach: `web` (the 128 values web
    /// pages' audio listeners get). A scene host reads the shared ring itself, unshaped: for
    /// scenes the two rules are accepted and change nothing.
    public var gain: Int?
    public var threshold: Double?
    public var shapes: [String]?

    public init(rule: String, permission: String, source: String, capturing: Bool, helper: String, helperPid: Int32? = nil,
                sampleRate: Double? = nil, channels: Int? = nil, level: Double = 0, demand: [UInt32] = [], rebuilds: Int = 0,
                lastError: String? = nil, wanted: Bool = false, listeners: Int = 0, deliveries: Int = 0, frames: UInt64 = 0) {
        self.rule = rule
        self.permission = permission
        self.source = source
        self.capturing = capturing
        self.helper = helper
        self.helperPid = helperPid
        self.sampleRate = sampleRate
        self.channels = channels
        self.level = level
        self.demand = demand
        self.rebuilds = rebuilds
        self.lastError = lastError
        self.wanted = wanted
        self.listeners = listeners
        self.deliveries = deliveries
        self.frames = frames
    }

    /// One phrase in Russian for the menu-bar item and in English for `driftglassctl status`.
    public enum Summary: String, Sendable {
        case off
        case listening
        case waitingForPermission
        case noPermission
        case nobodyListens
        case noSource
        case failed
    }

    /// What the state comes to, in the order a person needs it.
    public var summary: Summary {
        if rule == AudioRule.off.rawValue { return .off }
        if permission == "denied" { return .noPermission }
        if capturing { return .listening }
        if source == "none" { return demand.isEmpty ? .nobodyListens : .noSource }
        if helper == "failed" { return .failed }
        if demand.isEmpty && !wanted { return .nobodyListens }
        if source == "system", permission == "not-determined" || permission == "unknown" { return .waitingForPermission }
        return .nobodyListens
    }
}

/// The rules `audioGain` («Громкость записи») and `audioThreshold` («Порог записи») applied to
/// the 128 values a web page's audio listeners get (round 2 of 1.0.0).
public enum AudioShaping {
    /// `gain` 0 to 200: the values are multiplied by `gain / 50` (50 changes nothing, 100
    /// doubles, 0 is silence) and stay within 0 to 1. `threshold` 0 to 10: a value below
    /// `threshold / 100` becomes 0.
    public static func shaped(_ values: [Float], gain: Int, threshold: Double) -> [Float] {
        guard gain != AgentRules.defaultAudioGain || threshold > 0 else { return values }
        let factor = Float(max(0, min(200, gain))) / Float(AgentRules.defaultAudioGain)
        let floor = Float(max(0, min(10, threshold)) / 100)
        return values.map { value in
            let scaled = min(1, max(0, value * factor))
            return scaled < floor ? 0 : scaled
        }
    }
}

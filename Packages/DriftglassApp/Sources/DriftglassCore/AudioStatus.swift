import Foundation

/// `state.audio` of an agent that lists the capability `audio` (increment 6 contract, "Agent:
/// audio response"): the rule, the system-audio permission of the helper, the source, whether
/// sound is captured now, the helper, the format, the newest level, which displays ask for sound,
/// rebuilds and the last error. Read leniently: a field this version does not know is ignored,
/// and a value of another type reads as unknown.
public struct AudioStatus: Sendable, Equatable {
    /// `on` or `off`; nil when not reported.
    public var rule: String?
    /// `granted`, `denied`, `not-determined` or `unknown`.
    public var permission: String
    /// `system`, `test-tone`, `test-sweep`, `test-file` or `none`.
    public var source: String
    public var capturing: Bool
    /// `not-running`, `starting`, `running` or `failed`.
    public var helper: String
    public var helperPid: Int32?
    public var sampleRate: Double?
    public var channels: Int?
    /// The largest band of the newest spectrum, 0 to about 1.
    public var level: Double
    /// The displays that ask for sound now.
    public var demand: [UInt32]
    public var rebuilds: Int
    public var lastError: String?

    public init(rule: String? = "on", permission: String = "unknown", source: String = "none", capturing: Bool = false, helper: String = "not-running",
                helperPid: Int32? = nil, sampleRate: Double? = nil, channels: Int? = nil, level: Double = 0, demand: [UInt32] = [], rebuilds: Int = 0,
                lastError: String? = nil) {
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
    }

    public static let permissions = ["granted", "denied", "not-determined", "unknown"]
    public static let sources = ["system", "test-tone", "test-sweep", "test-file", "none"]
    public static let helperStates = ["not-running", "starting", "running", "failed"]

    /// The source is a synthetic signal of a test agent, never the owner's sound.
    public var isTestSource: Bool { source.hasPrefix("test-") }

    /// Reads `state.audio`; nil when it is not an object.
    static func parse(_ raw: Any?) -> AudioStatus? {
        guard let object = raw as? [String: Any] else { return nil }
        var status = AudioStatus()
        status.rule = (object["rule"] as? String).flatMap { $0 == "on" || $0 == "off" ? $0 : nil }
        if let permission = object["permission"] as? String, permissions.contains(permission) { status.permission = permission }
        if let source = object["source"] as? String, sources.contains(source) { status.source = source }
        status.capturing = Lenient.bool(object["capturing"]) ?? false
        // `helper`: a word, or an object with the word and the process id.
        if let word = object["helper"] as? String, helperStates.contains(word) {
            status.helper = word
        } else if let helper = object["helper"] as? [String: Any] {
            if let word = (helper["state"] as? String) ?? (helper["status"] as? String), helperStates.contains(word) { status.helper = word }
            status.helperPid = Lenient.int(helper["pid"]).flatMap { Int32(exactly: $0) }
        }
        if status.helperPid == nil { status.helperPid = Lenient.int(object["helperPid"]).flatMap { Int32(exactly: $0) } }
        status.sampleRate = Lenient.double(object["sampleRate"]).flatMap { $0.isFinite && $0 > 0 && $0 < 1_000_000 ? $0 : nil }
        status.channels = Lenient.int(object["channels"]).flatMap { $0 > 0 && $0 <= 64 ? Int($0) : nil }
        status.level = Lenient.double(object["level"]).flatMap { $0.isFinite ? min(max($0, 0), 2) : nil } ?? 0
        // `demand`: display ids, or objects that carry one.
        status.demand = (object["demand"] as? [Any] ?? []).prefix(64).compactMap { entry -> UInt32? in
            let raw: Any? = (entry as? [String: Any]).map { $0["display"] ?? $0["id"] } ?? entry
            return Lenient.int(raw).flatMap { UInt32(exactly: $0) }
        }
        status.rebuilds = Lenient.int(object["rebuilds"]).map { Int(clamping: $0) } ?? 0
        status.lastError = (object["lastError"] as? String).map { DisplayText.clean($0, limit: 300) }.flatMap { $0.isEmpty ? nil : $0 }
        return status
    }
}

extension AgentReply {
    /// The outcome of `audio-permission` in a reply: its own `permission` field, or the
    /// permission the status in the reply reports.
    public var audioPermission: String? {
        if let permission = permissionField { return permission }
        return state?.audio?.permission
    }
}

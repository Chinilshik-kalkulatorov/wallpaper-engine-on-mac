import Foundation

/// The macOS privacy permission "System Audio Recording Only" (`kTCCServiceAudioCapture`) as
/// the helper reads it (`state.audio.permission`).
public enum AudioPermission: String, Codable, Sendable, CaseIterable {
    case granted
    case denied
    case notDetermined = "not-determined"
    /// Not known: the private symbol is missing, or nobody has asked (a synthetic source).
    case unknown
}

/// What the helper is doing, in its status file.
public enum HelperPhase: String, Codable, Sendable {
    /// Started, nothing decided yet.
    case starting
    /// Running, device stopped (nothing is wanted, or it waits for the permission).
    case idle
    /// The tap delivers.
    case capturing
    /// The last start or rebuild failed; `errorCode` says why. It stays running and tries again
    /// at the next change of the wanted flag.
    case failed
    /// `--request-permission`: the system prompt is up.
    case requesting
    /// The helper has ended (written as its last word).
    case ended
}

/// The helper's mode, from its command line.
public enum HelperMode: String, Codable, Sendable {
    case capture
    case requestPermission = "request-permission"
}

/// The words of the helper (`<audio directory>/helper-status.json`, and for a permission request
/// `permission-request.json`). Until the shared ring of SceneHostKit exists this file also
/// carries what the contract puts into the ring header (state, permission, error code).
public struct HelperReport: Codable, Equatable, Sendable {
    public var version = 1
    public var pid: Int32
    public var mode: HelperMode
    public var phase: HelperPhase
    public var permission: AudioPermission
    /// A stable code (`HelperError`), nil when nothing failed.
    public var errorCode: String?
    /// The text for people.
    public var error: String?
    /// The OSStatus Core Audio answered for that failure, when it answered one (the ring's
    /// `error_code`).
    public var osStatus: Int32?
    public var sampleRate: Double?
    /// 2 for a stereo tap, 1 for the mono fallback.
    public var channels: Int?
    /// Frames delivered by the tap since the helper started.
    public var frames: UInt64 = 0
    /// The loudest sample since the report before (0…1).
    public var peak: Double = 0
    /// Rebuilds of the tap (device changes and stalls) since the helper started.
    public var rebuilds: Int = 0
    /// For a permission request: what the system prompt answered (`granted`, `denied`), or
    /// `failed` when it could not be asked.
    public var requestOutcome: String?
    /// Seconds since 1970 when this was written.
    public var updated: Double

    public init(pid: Int32, mode: HelperMode, phase: HelperPhase, permission: AudioPermission, updated: Double = Date().timeIntervalSince1970) {
        self.pid = pid
        self.mode = mode
        self.phase = phase
        self.permission = permission
        self.updated = updated
    }
}

/// What the agent wants from the helper (`<audio directory>/helper-control.json`). Until the
/// ring exists this file also carries the contract's `wanted` flag of the ring header.
public struct HelperControl: Codable, Equatable, Sendable {
    public var wanted: Bool
    /// End now (the agent is shutting down).
    public var quit: Bool
    public var agentPid: Int32
    /// Processes the tap leaves out besides the helper and the agent (the agent's scene hosts).
    public var excludePids: [Int32]
    /// Raised by the agent with every write.
    public var serial: Int

    public init(wanted: Bool, quit: Bool = false, agentPid: Int32, excludePids: [Int32] = [], serial: Int = 0) {
        self.wanted = wanted
        self.quit = quit
        self.agentPid = agentPid
        self.excludePids = excludePids
        self.serial = serial
    }
}

/// The stable error codes of the helper (`HelperReport.errorCode`, `state.audio.lastError`
/// starts with one in brackets).
public enum HelperError: String, Sendable {
    case permissionDenied = "permission-denied"
    case tapUnavailable = "tap-unavailable"
    case tapFailed = "tap-failed"
    case aggregateFailed = "aggregate-failed"
    case ioProcFailed = "ioproc-failed"
    case startFailed = "start-failed"
    case startTimeout = "start-timeout"
    case stallLimit = "stall-limit"
    case rebuildFailed = "rebuild-failed"
    case teardownFailed = "teardown-failed"
    case requestUnavailable = "request-unavailable"
    case badArguments = "bad-arguments"
    case busy
}

/// Where the files of audio response are: `<run-time directory>/audio/`.
public struct AudioFiles: Equatable, Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The files next to a ring.
    public init(ring: URL) {
        directory = ring.deletingLastPathComponent()
    }

    public static func inRuntime(_ runtime: URL) -> AudioFiles {
        AudioFiles(directory: runtime.appendingPathComponent("audio", isDirectory: true))
    }

    /// The shared ring of the contract (made by the second stage).
    public var ring: URL { directory.appendingPathComponent("pcm.ring") }
    public var control: URL { directory.appendingPathComponent("helper-control.json") }
    public var status: URL { directory.appendingPathComponent("helper-status.json") }
    public var permissionRequest: URL { directory.appendingPathComponent("permission-request.json") }
    /// Held with `flock` by the capture helper (one at a time per directory).
    public var lock: URL { directory.appendingPathComponent("helper.lock") }

    /// Creates the directory, owner-only.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

/// Small JSON files written in one piece (a temporary file renamed over the old one, mode 0600),
/// so a reader never sees half of one.
public enum JSONFile {
    public static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(getpid()).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw SyntheticAudioError("cannot write \(temporary.path)")
        }
        guard rename(temporary.path, url.path) == 0 else {
            let reason = String(cString: strerror(errno))
            unlink(temporary.path)
            throw SyntheticAudioError("cannot replace \(url.path): \(reason)")
        }
    }

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = FileManager.default.contents(atPath: url.path), data.count < 65_536 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// The helper's side of the link to its agent.
public protocol HelperSideLink: AnyObject {
    func readControl() -> HelperControl?
    func publish(_ report: HelperReport)
}

/// The agent's side of the link to its helper.
public protocol AgentSideLink: AnyObject {
    func writeControl(_ control: HelperControl) throws
    func readReport() -> HelperReport?
    func readPermissionReport() -> HelperReport?
    func removePermissionReport()
}

/// The link through the files of `AudioFiles` (until the ring header of the second stage
/// carries the flags).
public final class FileHelperLink: HelperSideLink, AgentSideLink {
    public let files: AudioFiles
    /// A permission request writes its own file, so that it never mixes with a capture helper.
    public let mode: HelperMode

    public init(files: AudioFiles, mode: HelperMode = .capture) {
        self.files = files
        self.mode = mode
    }

    public func readControl() -> HelperControl? { JSONFile.read(HelperControl.self, from: files.control) }

    public func publish(_ report: HelperReport) {
        try? JSONFile.write(report, to: mode == .capture ? files.status : files.permissionRequest)
    }

    public func writeControl(_ control: HelperControl) throws {
        try files.prepare()
        try JSONFile.write(control, to: files.control)
    }

    public func readReport() -> HelperReport? { JSONFile.read(HelperReport.self, from: files.status) }

    public func readPermissionReport() -> HelperReport? { JSONFile.read(HelperReport.self, from: files.permissionRequest) }

    public func removePermissionReport() { try? FileManager.default.removeItem(at: files.permissionRequest) }
}

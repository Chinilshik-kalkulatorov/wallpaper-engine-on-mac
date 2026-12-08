import Foundation
import SceneHostAudio

/// Whether capture is wanted (docs/02-architecture.md, "Agent: audio response", "Demand"):
/// while the rule is on and at least one display plays a wallpaper that reads sound, and for
/// 3 s after the last such display stopped asking, so that a playlist fade or a pause toggle does
/// not stop and start the tap. The rule off ends it at once.
public struct AudioDemand: Equatable, Sendable {
    public static let grace: TimeInterval = 3

    /// The displays that ask now.
    public private(set) var displays: [UInt32] = []
    /// When the last display stopped asking, while the grace runs.
    public private(set) var endedAt: TimeInterval?
    public private(set) var rule = true

    public init() {}

    /// Takes the displays that ask now (playing, not held, reading sound) and the rule. Returns
    /// whether capture is wanted.
    @discardableResult
    public mutating func update(rule: Bool, asking: [UInt32], now: TimeInterval) -> Bool {
        let sorted = Array(Set(asking)).sorted()
        if !displays.isEmpty, sorted.isEmpty { endedAt = now }
        if !sorted.isEmpty { endedAt = nil }
        displays = sorted
        self.rule = rule
        return wanted(at: now)
    }

    public func wanted(at now: TimeInterval) -> Bool {
        guard rule else { return false }
        if !displays.isEmpty { return true }
        guard let endedAt else { return false }
        return now - endedAt < Self.grace
    }

    /// When the grace ends, while it runs.
    public var graceEnds: TimeInterval? {
        guard rule, displays.isEmpty, let endedAt else { return nil }
        return endedAt + Self.grace
    }
}

/// When a web page's audio listener is called, and with what (docs/02-architecture.md, "Web
/// pages"): a new spectrum when there is one, at most 30 a second; while capture runs but no new
/// block is ready, nothing; when nothing is captured (the rule is off, the permission is missing,
/// the source is silent of frames), 128 zeros once a second, except for the 1.5 s after the
/// last new spectrum, during which zeros go at every tick so that a page that smooths in its
/// listener finishes its decay.
public struct ListenerCadence: Equatable, Sendable {
    public static let interval = 1.0 / 30
    public static let silenceTail: TimeInterval = 1.5
    public static let beat: TimeInterval = 1
    /// A little slack for a timer that fires a few milliseconds early.
    static let slack: TimeInterval = 0.004

    public enum Delivery: Equatable, Sendable {
        case spectrum
        case zeros
    }

    private var nextDue: TimeInterval?
    private var lastSpectrum: TimeInterval?
    private var lastBeat: TimeInterval?

    public init() {}

    /// One tick. `fresh`: a new spectrum is ready. `capturing`: frames arrive (a stream that is
    /// merely between two blocks gets nothing).
    public mutating func decide(now: TimeInterval, fresh: Bool, capturing: Bool) -> Delivery? {
        if let nextDue, now < nextDue - Self.slack { return nil }
        let delivery: Delivery
        if fresh {
            delivery = .spectrum
            lastSpectrum = now
        } else if capturing {
            return nil
        } else if let lastSpectrum, now - lastSpectrum < Self.silenceTail {
            delivery = .zeros
            lastBeat = now
        } else if lastBeat == nil || now - lastBeat! >= Self.beat - Self.slack {
            delivery = .zeros
            lastBeat = now
            lastSpectrum = nil
        } else {
            return nil
        }
        // Phase-locked to 30 a second; a late tick does not earn a burst.
        let due = (nextDue ?? now) + Self.interval
        nextDue = due < now ? now + Self.interval : due
        return delivery
    }
}

/// Which agent may start the audio helper (docs/02-architecture.md, "Safety interlock for every
/// test"): only one whose run-time directory is the application's own folder, or one started
/// with `DRIFTGLASS_AUDIO_ALLOW_REAL=1`. Every other agent (tests, `tools/real-pass.sh`, the
/// self-test) never touches system sound and never makes macOS show a prompt.
public enum AudioInterlock {
    public static let allowVariable = "DRIFTGLASS_AUDIO_ALLOW_REAL"

    public static func mayStartHelper(defaultRuntime: Bool, environment: [String: String]) -> Bool {
        defaultRuntime || environment[allowVariable] == "1"
    }

    /// The source of an agent: a synthetic one when `DRIFTGLASS_TEST_AUDIO` names one, system
    /// sound through the helper when the interlock allows it, otherwise none. The error is a
    /// `DRIFTGLASS_TEST_AUDIO` that could not be read (the source is then none).
    public static func source(defaultRuntime: Bool, environment: [String: String])
        -> (kind: AudioSourceKind, synthetic: SyntheticAudioSpec?, error: String?) {
        if let text = environment[SyntheticAudioSpec.variable] {
            switch SyntheticAudioSpec.parse(text) {
            case .success(.off): return (.none, nil, nil)
            case .success(let spec): return (AudioSourceKind(rawValue: spec.sourceName) ?? .none, spec, nil)
            case .failure(let error): return (.none, nil, error.description)
            }
        }
        if mayStartHelper(defaultRuntime: defaultRuntime, environment: environment) { return (.system, nil, nil) }
        return (.none, nil, nil)
    }
}

/// Starts the helper application. The agent's real one goes through LaunchServices
/// (`NSWorkspace.openApplication`), never as its own child: the helper must be its own
/// responsible code for macOS's privacy service.
@MainActor
public protocol HelperLauncher: AnyObject {
    /// Starts `application` with `arguments`; `completion` gets its process id or the error.
    func launch(application: URL, arguments: [String], completion: @escaping @MainActor (Result<Int32, Error>) -> Void)
    /// True while that process lives.
    func isRunning(pid: Int32) -> Bool
}

/// The agent's handle on its audio helper: it writes the wanted flag, starts the helper when it
/// is wanted and not running (only when the interlock allows), reads its reports, and asks it for
/// the permission prompt. Every decision of the interlock is made here, so tests prove it with
/// a fake launcher.
@MainActor
public final class HelperController {
    public enum State: String, Sendable {
        case notRunning = "not-running"
        case starting
        case running
        case failed
    }

    public let files: AudioFiles
    public let mayStart: Bool
    public let application: URL?
    public let agentPid: Int32
    private let launcher: any HelperLauncher
    private var link: any AgentSideLink
    /// True when the link was handed in (a test's): `useRing` leaves it alone.
    private let linkGiven: Bool
    private let log: (String) -> Void
    private let now: () -> TimeInterval

    public private(set) var state: State = .notRunning
    public private(set) var pid: Int32?
    public private(set) var report: HelperReport?
    public private(set) var lastError: String?
    /// The permission last reported by a helper, kept after it ended.
    public private(set) var permission: AudioPermission = .unknown
    public private(set) var launches = 0
    private var wanted = false
    private var excludePids: [Int32] = []
    private var serial = 0
    private var launchedAt: TimeInterval?
    private var retryAfter: TimeInterval = 0
    /// A helper that reports nothing within this time after it was started has failed to start.
    public static let startLimit: TimeInterval = 15
    /// After a failed start the helper is not started again for this long.
    public static let retryDelay: TimeInterval = 30
    /// How long a permission request may wait for the owner's answer in the system prompt.
    public static let requestLimit: TimeInterval = 300

    public init(files: AudioFiles, mayStart: Bool, application: URL?, agentPid: Int32, launcher: any HelperLauncher,
                link: (any AgentSideLink)? = nil, log: @escaping (String) -> Void = { _ in },
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.files = files
        self.mayStart = mayStart
        self.application = application
        self.agentPid = agentPid
        self.launcher = launcher
        self.link = link ?? FileHelperLink(files: files)
        linkGiven = link != nil
        self.log = log
        self.now = now
    }

    /// The agent made the ring: from now on the wanted flag goes into its header too, and the
    /// helper's state and permission are read from it (`RingHelperLink`).
    public func useRing(_ ring: AudioRingFile) {
        guard !linkGiven else { return }
        link = RingHelperLink(files: files, ring: ring)
        // What was written before the ring existed is written again into its header.
        if wanted { writeControl(quit: false) }
    }

    /// The arguments of a helper start: the ring, the agent, the mode.
    public func arguments(mode: HelperMode) -> [String] {
        var list = ["--ring", files.ring.path, "--agent-pid", String(agentPid)]
        list.append(mode == .capture ? "--capture" : "--request-permission")
        return list
    }

    /// Capture is wanted (or not). Writes the flag; starts the helper when it is wanted, allowed
    /// and not running.
    public func setWanted(_ wanted: Bool, excludePids: [Int32] = []) {
        let changed = wanted != self.wanted || excludePids != self.excludePids
        self.wanted = wanted
        self.excludePids = excludePids
        if changed { writeControl(quit: false) }
        if wanted { startIfNeeded() }
    }

    private func writeControl(quit: Bool) {
        guard mayStart else { return }
        serial += 1
        do {
            try link.writeControl(HelperControl(wanted: wanted && !quit, quit: quit, agentPid: agentPid, excludePids: excludePids, serial: serial))
        } catch {
            lastError = "[\(HelperError.startFailed.rawValue)] the wanted flag could not be written: \(error)"
            log("audio: \(lastError ?? "")")
        }
    }

    private func startIfNeeded() {
        guard mayStart else { return }
        // A helper that lives is never started a second time, whatever it reports: one that
        // reports `failed` (permission denied, stall limit, a rebuild that failed) still runs,
        // looks at the permission again every 5 s and starts its tap again by itself. A second
        // instance would only wait for its lock and leave, and hide the real error.
        if let pid, launcher.isRunning(pid: pid) { return }
        guard state == .notRunning || state == .failed else { return }
        guard now() >= retryAfter else { return }
        guard let application else {
            state = .failed
            lastError = "[\(HelperError.startFailed.rawValue)] the audio helper application was not found next to the agent (Contents/Helpers/Driftglass Audio.app)"
            retryAfter = now() + Self.retryDelay
            log("audio: \(lastError ?? "")")
            return
        }
        state = .starting
        launchedAt = now()
        launches += 1
        log("audio: starting the audio helper \(application.path) (\(arguments(mode: .capture).joined(separator: " ")))")
        launcher.launch(application: application, arguments: arguments(mode: .capture)) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let pid):
                self.pid = pid
                self.log("audio: the audio helper runs as pid \(pid)")
            case .failure(let error):
                self.state = .failed
                self.lastError = "[\(HelperError.startFailed.rawValue)] the audio helper could not be started: \(error.localizedDescription)"
                self.retryAfter = self.now() + Self.retryDelay
                self.log("audio: \(self.lastError ?? "")")
            }
        }
    }

    /// Reads the helper's report and whether it lives. Called about once a second while the
    /// helper runs or is wanted.
    public func poll() {
        guard mayStart else { return }
        let fresh = link.readReport()
        if let fresh, fresh.mode == .capture {
            // A report of an earlier helper (another pid that is gone) says nothing about this one.
            let alive = launcher.isRunning(pid: fresh.pid) && fresh.phase != .ended
            if pid == nil || fresh.pid == pid || state == .notRunning {
                report = fresh
                if fresh.permission != .unknown { permission = fresh.permission }
                if alive {
                    pid = fresh.pid
                    state = fresh.phase == .failed ? .failed : .running
                    lastError = fresh.error.map { "[\(fresh.errorCode ?? "failed")] \($0)" }
                }
            }
        }
        if let pid, state == .running || state == .failed, !launcher.isRunning(pid: pid) {
            log("audio: the audio helper (pid \(pid)) has ended")
            self.pid = nil
            state = .notRunning
            if wanted { startIfNeeded() }
        }
        if state == .starting, let launchedAt, now() - launchedAt > Self.startLimit {
            let alive = pid.map { launcher.isRunning(pid: $0) } ?? false
            if !alive {
                state = .failed
                lastError = "[\(HelperError.startFailed.rawValue)] the audio helper did not report within \(Int(Self.startLimit)) s of its start"
                retryAfter = now() + Self.retryDelay
                log("audio: \(lastError ?? "")")
            }
        }
    }

    /// True while the helper captures system sound by its own report.
    public var capturing: Bool { state == .running && report?.phase == .capturing }

    /// The agent ends: the helper is told to end too (it also watches the agent's pid).
    public func shutdown() {
        guard mayStart else { return }
        wanted = false
        writeControl(quit: true)
    }

    public enum RequestOutcome: Equatable, Sendable {
        case answered(AudioPermission)
        case refused(String)
    }

    /// `audio-permission`: starts the helper with `--request-permission` and waits for what the
    /// system prompt answered. Never for an agent the interlock keeps away from system sound.
    public func requestPermission() async -> RequestOutcome {
        guard mayStart else {
            return .refused("this agent does not touch system sound: its run-time directory is not the application's own "
                + "and \(AudioInterlock.allowVariable)=1 is not set, so the audio helper is never started and no permission is asked for")
        }
        guard let application else {
            return .refused("the audio helper application was not found next to the agent (Contents/Helpers/Driftglass Audio.app)")
        }
        link.removePermissionReport()
        log("audio: starting the audio helper to ask for the permission")
        let started: Result<Int32, Error> = await withCheckedContinuation { continuation in
            launcher.launch(application: application, arguments: arguments(mode: .requestPermission)) { result in
                continuation.resume(returning: result)
            }
        }
        guard case .success(let requestPid) = started else {
            if case .failure(let error) = started { return .refused("the audio helper could not be started: \(error.localizedDescription)") }
            return .refused("the audio helper could not be started")
        }
        let deadline = now() + Self.requestLimit
        while now() < deadline {
            if let answer = link.readPermissionReport(), answer.phase == .ended {
                link.removePermissionReport()
                if answer.permission != .unknown { permission = answer.permission }
                if answer.requestOutcome == "failed" {
                    return .refused(answer.error ?? "the helper could not ask for the permission")
                }
                return .answered(answer.permission)
            }
            if !launcher.isRunning(pid: requestPid), link.readPermissionReport()?.phase != .ended {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if link.readPermissionReport()?.phase == .ended { continue }
                return .refused("the audio helper ended without an answer")
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return .refused("no answer from the permission prompt within \(Int(Self.requestLimit)) s")
    }
}

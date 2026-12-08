import AudioCore
import Foundation

/// The command line of `driftglass-audio`:
/// `--ring <path> --agent-pid <pid> [--capture | --request-permission]` (capture is the default).
public struct HelperArguments: Equatable, Sendable {
    public var ring: URL
    public var agentPid: Int32
    public var mode: HelperMode

    public init(ring: URL, agentPid: Int32, mode: HelperMode) {
        self.ring = ring
        self.agentPid = agentPid
        self.mode = mode
    }

    public struct Invalid: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    public static let usage = "usage: driftglass-audio --ring <path> --agent-pid <pid> [--capture | --request-permission]"

    /// LaunchServices may add arguments of its own (`-psn_…`, `-NSDocumentRevisionsDebugMode …`):
    /// arguments that start with a single dash are skipped with their value.
    public static func parse(_ arguments: [String]) throws -> HelperArguments {
        var ring: String?
        var pid: Int32?
        var mode = HelperMode.capture
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            func value() throws -> String {
                index += 1
                guard index < arguments.count else { throw Invalid(description: "\(argument) needs a value") }
                return arguments[index]
            }
            switch argument {
            case "--ring": ring = try value()
            case "--agent-pid":
                let text = try value()
                guard let number = Int32(text), number > 1 else { throw Invalid(description: "--agent-pid needs a process id, not \"\(text)\"") }
                pid = number
            case "--capture": mode = .capture
            case "--request-permission": mode = .requestPermission
            default:
                if argument.hasPrefix("-psn_") { break }
                if argument.hasPrefix("-"), !argument.hasPrefix("--") {
                    // A system argument with its value.
                    if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") { index += 1 }
                    break
                }
                throw Invalid(description: "unknown argument \"\(argument)\"")
            }
            index += 1
        }
        guard let ring, ring.hasPrefix("/") else { throw Invalid(description: "--ring needs an absolute path") }
        guard let pid else { throw Invalid(description: "--agent-pid is missing") }
        return HelperArguments(ring: URL(fileURLWithPath: ring), agentPid: pid, mode: mode)
    }
}

/// Whether a process lives, and a call when it ends.
@MainActor
public protocol ProcessWatcher: AnyObject {
    func isAlive(_ pid: Int32) -> Bool
    func watchExit(of pid: Int32, _ ended: @escaping @MainActor () -> Void)
}

/// The real watcher: `kill(pid, 0)` and a dispatch source for the process's exit (which works
/// for any process of the same user, not only children).
@MainActor
public final class SystemProcessWatcher: ProcessWatcher {
    private var sources: [DispatchSourceProcess] = []

    public init() {}

    public func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    public func watchExit(of pid: Int32, _ ended: @escaping @MainActor () -> Void) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { ended() } }
        source.resume()
        sources.append(source)
        // It may have ended before the source was made.
        if !isAlive(pid) { ended() }
    }
}

/// The audio helper's life (docs/02-architecture.md, "Agent and helper"):
///
/// - **capture**: it reads the agent's wanted flag four times a second and runs the tap while it
///   is set; it reports its phase, the permission (read without a prompt), its errors and its
///   figures once a second and at every change; it ends when the agent ends, when the agent says
///   `quit`, and after 10 minutes without demand;
/// - **request-permission**: it asks for the permission (the system prompt), reports the
///   answer and ends. Only this mode ever calls `TCCAccessRequest`. It also ends when the agent
///   ends or says `quit`, and after `requestLimit` (the agent's own limit) without an answer,
///   reporting the outcome `failed` with the reason.
@MainActor
public final class HelperRuntime {
    public static let idleLimit: TimeInterval = 600
    public static let controlInterval: TimeInterval = 0.25
    public static let reportInterval: TimeInterval = 1
    public static let permissionInterval: TimeInterval = 5
    /// How long a permission request waits for the owner's answer: the agent's limit
    /// (`HelperController.requestLimit`, 300 s; a test holds the two equal), after which the
    /// agent has given up anyway.
    public static let requestLimit: TimeInterval = 300

    public let arguments: HelperArguments
    private let link: any HelperSideLink
    private let engine: CaptureEngine?
    private let meter: PCMMeter?
    private let permission: PermissionAccess
    private let clock: any CaptureClock
    private let processes: any ProcessWatcher
    private let exit: @MainActor (Int32) -> Void
    private let log: (String) -> Void

    public private(set) var finished: String?
    private var lastDemand: TimeInterval = 0
    private var lastSerial = -1
    private var wanted = false
    private var knownPermission: AudioPermission = .unknown
    private var permissionReadAt: TimeInterval = -.infinity
    private var reportTimer: (any CaptureTimer)?
    private var controlTimer: (any CaptureTimer)?
    private var requestTimer: (any CaptureTimer)?

    /// `engine` and `meter` for capture; nil for a permission request.
    public init(arguments: HelperArguments, link: any HelperSideLink, engine: CaptureEngine?, meter: PCMMeter?,
                permission: PermissionAccess, clock: any CaptureClock, processes: any ProcessWatcher,
                exit: @escaping @MainActor (Int32) -> Void, log: @escaping (String) -> Void = { _ in }) {
        self.arguments = arguments
        self.link = link
        self.engine = engine
        self.meter = meter
        self.permission = permission
        self.clock = clock
        self.processes = processes
        self.exit = exit
        self.log = log
    }

    public func start() {
        log("driftglass-audio \(arguments.mode.rawValue) for the agent \(arguments.agentPid), ring \(arguments.ring.path)")
        guard processes.isAlive(arguments.agentPid) else {
            finish("the agent \(arguments.agentPid) is not running", status: 0)
            return
        }
        processes.watchExit(of: arguments.agentPid) { [weak self] in self?.finish("the agent ended", status: 0) }
        switch arguments.mode {
        case .capture: startCapture()
        case .requestPermission: startRequest()
        }
    }

    // MARK: Capture

    private func startCapture() {
        guard let engine else {
            finish("no capture engine", status: 1)
            return
        }
        engine.onChange = { [weak self] in self?.publish() }
        lastDemand = clock.now
        readPermission(force: true)
        publish(phase: .starting)
        readControl()
        scheduleReport()
    }

    private func readControl() {
        controlTimer = clock.after(Self.controlInterval) { [weak self] in self?.readControl() }
        guard finished == nil, let engine else { return }
        let control = link.readControl()
        // A flag written for another agent is no wish of this one's.
        let mine = control.flatMap { $0.agentPid == arguments.agentPid ? $0 : nil }
        if mine?.quit == true {
            finish("the agent asked the helper to end", status: 0)
            return
        }
        let wanted = mine?.wanted ?? false
        if let mine, mine.serial != lastSerial {
            lastSerial = mine.serial
            engine.excludePids = mine.excludePids.filter { $0 > 1 && $0 != arguments.agentPid } + [arguments.agentPid]
        }
        if wanted || engine.isWanted { lastDemand = clock.now }
        if wanted != self.wanted {
            self.wanted = wanted
            log(wanted ? "capture wanted" : "capture no longer wanted")
            if wanted { readPermission(force: true) }
            engine.setWanted(wanted)
            publish()
        }
        if !wanted, clock.now - lastDemand >= Self.idleLimit {
            finish("10 minutes without demand", status: 0)
        }
    }

    private func scheduleReport() {
        reportTimer = clock.after(Self.reportInterval) { [weak self] in
            guard let self, self.finished == nil else { return }
            self.readPermission(force: false)
            self.publish()
            self.scheduleReport()
        }
    }

    private func readPermission(force: Bool) {
        guard force || clock.now - permissionReadAt >= Self.permissionInterval else { return }
        permissionReadAt = clock.now
        knownPermission = permission.preflight()
    }

    /// The report for the agent.
    public func publish(phase override: HelperPhase? = nil) {
        guard finished == nil || override == .ended else { return }
        // Sound that arrived proves the permission: macOS keeps it for Driftglass.app, the
        // application that contains this helper, so the helper's own preflight cannot see it.
        let permissionNow = engine?.soundHeard == true ? AudioPermission.granted : knownPermission
        var report = HelperReport(pid: getpid(), mode: arguments.mode, phase: override ?? phaseNow, permission: permissionNow)
        if let engine {
            report.errorCode = engine.errorCode?.rawValue
            report.error = engine.error
            report.osStatus = engine.errorStatus == 0 ? nil : engine.errorStatus
            report.rebuilds = engine.rebuilds
            report.sampleRate = engine.format?.sampleRate
            report.channels = engine.format.map { $0.isStereo ? 2 : 1 }
        }
        if let meter {
            report.frames = meter.framesCounted
            report.peak = Double(meter.takePeak())
        }
        link.publish(report)
    }

    private var phaseNow: HelperPhase {
        guard let engine else { return .starting }
        switch engine.phase {
        case .idle: return .idle
        case .capturing: return .capturing
        case .failed: return .failed
        }
    }

    // MARK: Permission request

    private func startRequest() {
        let before = permission.preflight()
        knownPermission = before
        if before == .granted {
            var report = HelperReport(pid: getpid(), mode: .requestPermission, phase: .ended, permission: .granted)
            report.requestOutcome = "granted"
            link.publish(report)
            finish("the permission is granted already", status: 0, report: false)
            return
        }
        link.publish(HelperReport(pid: getpid(), mode: .requestPermission, phase: .requesting, permission: before))
        log("asking for the permission (system prompt)")
        // An unanswered prompt does not keep this helper: after the agent's limit it ends, and
        // it ends when the agent says `quit`.
        requestTimer = clock.after(Self.requestLimit) { [weak self] in
            self?.finish("no answer from the permission prompt within \(Int(Self.requestLimit)) s", status: 0)
        }
        watchRequestControl()
        permission.request { [weak self] granted, reason in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.answered(granted, reason) }
            }
        }
    }

    /// While the prompt is up: the agent's `quit` ends this helper too. (Only `quit` is read; the
    /// wanted flag is the capture helper's.)
    private func watchRequestControl() {
        guard finished == nil else { return }
        controlTimer = clock.after(Self.controlInterval) { [weak self] in self?.watchRequestControl() }
        if let control = link.readControl(), control.agentPid == arguments.agentPid, control.quit {
            finish("the agent asked the helper to end", status: 0)
        }
    }

    private func answered(_ granted: Bool?, _ reason: String?) {
        guard finished == nil else { return }
        var report = HelperReport(pid: getpid(), mode: .requestPermission, phase: .ended, permission: knownPermission)
        if let granted {
            report.permission = granted ? .granted : .denied
            report.requestOutcome = granted ? "granted" : "denied"
        } else {
            report.permission = permission.preflight()
            report.requestOutcome = "failed"
            report.errorCode = HelperError.requestUnavailable.rawValue
            report.error = reason
        }
        link.publish(report)
        finish("the permission prompt answered \(report.requestOutcome ?? "?")", status: 0, report: false)
    }

    // MARK: End

    /// Releases the tap, writes the last report and ends the process.
    public func finish(_ reason: String, status: Int32, report: Bool = true) {
        guard finished == nil else { return }
        controlTimer?.cancel()
        reportTimer?.cancel()
        requestTimer?.cancel()
        engine?.setWanted(false)
        if report, arguments.mode == .capture {
            publish(phase: .ended)
        } else if report {
            var last = HelperReport(pid: getpid(), mode: arguments.mode, phase: .ended, permission: knownPermission)
            last.requestOutcome = "failed"
            last.error = reason
            link.publish(last)
        }
        finished = reason
        log("ending: \(reason)")
        exit(status)
    }
}

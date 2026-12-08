import Darwin
import Foundation

// Increment 11, amendment of 2026-12-02, capability `steam-row` (docs/02-architecture.md, "The
// real Steam row, and the Steam client downloads"). The purchased row of Wallpaper Engine in the
// owner's Steam shows «ЗАПУСТИТЬ» and opens our window because one record of the client's
// application cache is patched. Valve's newer record replaces the patch now and then, and it can
// only be written again while no Steam client runs. So the agent, which is always there, runs the
// row helper `driftglass-steamrow patch --if-needed --json` at its start and after the last
// `steam_osx` process has ended, at most once a minute.
//
// The agent itself reads no file of Steam and writes none: it lists processes by name, starts the
// helper that lies next to its own executable and reads the one JSON object the helper prints.

/// `state.steamRow`: what the row helper said the last time it ran, and whether a Steam client
/// runs now. Every field of the contract is always present, so a client can decode them plainly;
/// `installed` and `patched` are false until a run of the helper has said otherwise, and
/// `lastResult` says whether one has.
public struct SteamRowStatus: Codable, Equatable, Sendable {
    /// The row is installed in the client (the helper's `installed`). False until the helper said so.
    public var installed: Bool
    /// The record carries our launch entry (the helper's `patched`). False until the helper said so.
    public var patched: Bool
    /// A `steam_osx` process runs now, by the agent's own look at the process list.
    public var steamRunning: Bool
    /// Seconds since 1970 when the helper was last started; absent before the first run.
    public var lastRunAt: Double?
    /// The helper's `result` of the last run (`ok`, `already`, `patched`, `unpatched`,
    /// `steam-running`, `not-installed`, `format-changed`, `failed`), or one of the agent's own:
    /// `not-run` (no run yet), `disabled` (this agent does not touch Steam: its run-time
    /// directory is not the application's own), `helper-missing`, `helper-failed` (it could not
    /// be started, ran too long, or printed nothing that can be read).
    public var lastResult: String
    /// The helper's `detail`, or the agent's own words for its own results.
    public var lastDetail: String?

    // Beyond the contract.

    /// How often the helper was started by this agent.
    public var runs: Int
    /// True while a run is under way.
    public var running: Bool
    /// The helper's `launcher` of the last run: present, missing or written.
    public var launcher: String?
    /// The helper's `changeNumber` of the last run.
    public var changeNumber: Int?
    /// The exit status of the last run; absent before the first one and when it could not start.
    public var lastExit: Int?

    public init(installed: Bool = false, patched: Bool = false, steamRunning: Bool = false, lastRunAt: Double? = nil,
                lastResult: String = SteamRowResult.notRun, lastDetail: String? = nil, runs: Int = 0, running: Bool = false,
                launcher: String? = nil, changeNumber: Int? = nil, lastExit: Int? = nil) {
        self.installed = installed
        self.patched = patched
        self.steamRunning = steamRunning
        self.lastRunAt = lastRunAt
        self.lastResult = lastResult
        self.lastDetail = lastDetail
        self.runs = runs
        self.running = running
        self.launcher = launcher
        self.changeNumber = changeNumber
        self.lastExit = lastExit
    }
}

/// The agent's own values of `state.steamRow.lastResult`, next to the helper's.
public enum SteamRowResult {
    public static let notRun = "not-run"
    public static let disabled = "disabled"
    public static let helperMissing = "helper-missing"
    public static let helperFailed = "helper-failed"
}

/// What the helper printed: one JSON object on its standard output
/// (`{"installed","patched","steamRunning","changeNumber","launcher","result","detail","backup"}`).
public struct SteamRowHelperOutput: Equatable, Sendable {
    public var installed: Bool
    public var patched: Bool
    public var steamRunning: Bool
    public var changeNumber: Int?
    public var launcher: String?
    public var result: String
    public var detail: String?

    /// Most bytes of output that are looked at (the object is a few hundred bytes).
    public static let maximumBytes = 64 * 1024

    /// Reads the object. The three flags and `result` must be there in their types; anything
    /// else may be absent or null. Text around the object (a stray line before it) is tolerated:
    /// the first `{` to the last `}` is what is parsed. `backup` is a path below the owner's
    /// support folder and is not kept.
    public static func parse(_ data: Data) -> Result<SteamRowHelperOutput, Failure> {
        func bad(_ why: String) -> Result<SteamRowHelperOutput, Failure> {
            .failure(Failure(.internal, "the row helper's output cannot be read: \(why)"))
        }
        guard !data.isEmpty else { return bad("it printed nothing") }
        let bytes = data.prefix(maximumBytes)
        guard let open = bytes.firstIndex(of: UInt8(ascii: "{")), let close = bytes.lastIndex(of: UInt8(ascii: "}")), open < close else {
            return bad("no JSON object")
        }
        guard let object = (try? JSONSerialization.jsonObject(with: bytes[open...close])) as? [String: Any] else {
            return bad("not a JSON object")
        }
        func flag(_ name: String) -> Bool? {
            guard let number = object[name] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        guard let installed = flag("installed"), let patched = flag("patched"), let steamRunning = flag("steamRunning") else {
            return bad("installed, patched and steamRunning must be true or false")
        }
        guard let result = object["result"] as? String, !result.isEmpty, result.utf8.count <= 64 else {
            return bad("no result")
        }
        var changeNumber: Int?
        if let number = object["changeNumber"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue == number.doubleValue.rounded(), abs(number.doubleValue) < 9.0e15 {
            changeNumber = number.intValue
        }
        let launcher = (object["launcher"] as? String).map { LogText.sanitized($0, limit: 32) }
        let detail = (object["detail"] as? String).flatMap { $0.isEmpty ? nil : LogText.sanitized($0, limit: 500) }
        return .success(SteamRowHelperOutput(installed: installed, patched: patched, steamRunning: steamRunning,
                                             changeNumber: changeNumber, launcher: launcher,
                                             result: LogText.sanitized(result, limit: 64), detail: detail))
    }
}

/// When the helper is run: at the start, and after the last Steam client process has ended, at
/// most once in `minimumInterval`. Pure, so that it can be tested with a clock of its own.
public struct SteamRowSchedule: Equatable, Sendable {
    /// At most one run of the helper in this many seconds.
    public static let minimumInterval: TimeInterval = 60
    /// How often the process list is looked at. With it a run begins within a few seconds of the
    /// client's end, well inside the minute the contract gives.
    public static let pollInterval: TimeInterval = 5

    public let minimumInterval: TimeInterval
    /// A run is wanted: at the start, and since the client ended.
    public private(set) var due = true
    /// Whether a client ran at the last look; nil before the first one.
    public private(set) var steamWasRunning: Bool?
    /// When the last run began (monotonic seconds).
    public private(set) var lastRunStarted: TimeInterval?
    public private(set) var running = false

    public init(minimumInterval: TimeInterval = SteamRowSchedule.minimumInterval) {
        self.minimumInterval = minimumInterval
    }

    /// One look at the process list. A client that was running and is gone makes a run due.
    ///
    /// A client that is seen running again before that run began takes it back (review of
    /// increment 11): the helper could only answer `steam-running`, and the last result worth
    /// reading would be lost for it. The client's next end makes a run due again. The run of the
    /// start is made whatever the client does: it is how the state is first known.
    public mutating func observe(steamRunning: Bool) {
        if steamWasRunning == true, !steamRunning {
            due = true
        } else if steamRunning, lastRunStarted != nil {
            due = false
        }
        steamWasRunning = steamRunning
    }

    /// Seconds from `now` until the run that is due may begin: 0 for at once, nil when none is
    /// due or one is under way.
    public func delay(at now: TimeInterval) -> TimeInterval? {
        guard due, !running else { return nil }
        guard let last = lastRunStarted else { return 0 }
        return max(0, last + minimumInterval - now)
    }

    /// True when a run should begin now.
    public func shouldRun(at now: TimeInterval) -> Bool {
        delay(at: now) == 0
    }

    public mutating func began(at now: TimeInterval) {
        due = false
        running = true
        lastRunStarted = now
    }

    /// The run is over. Nothing makes another one due but the start of the agent and the end of
    /// a client: a helper that is missing or fails is state, never a loop.
    public mutating func ended() {
        running = false
    }
}

/// The processes of this Mac by name, read with `proc_listallpids` and `proc_name` (libproc; no
/// permission, no other application addressed).
public enum ProcessList {
    /// The name of the Steam client's process on macOS.
    public static let steamClient = "steam_osx"

    /// How many processes carry exactly this name now.
    public static func count(named name: String) -> Int {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return 0 }
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return 0 }
        var found = 0
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            let length = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0 else { continue }
            // `proc_name` gives the length without the terminating zero.
            let bytes = buffer.prefix(min(Int(length), buffer.count)).map { UInt8(bitPattern: $0) }
            if String(decoding: bytes, as: UTF8.self) == name { found += 1 }
        }
        return found
    }
}

/// Where the row helper is and whether this agent may run it.
public enum SteamRowHelper {
    /// The helper's file name, next to the agent's executable (in the bundle: `Contents/Helpers`).
    public static let executableName = "driftglass-steamrow"
    /// What it is started with.
    public static let arguments = ["patch", "--if-needed", "--json"]
    /// Test mode only (`DRIFTGLASS_TEST_HOOKS=1`, and never the owner's agent): the path of a
    /// helper to run instead of the one next to the agent.
    public static let helperVariable = "DRIFTGLASS_STEAMROW_HELPER"
    /// For an agent that is not the owner's (a self-test of the bundle): the fake Steam root the
    /// helper next to the agent is run against (`--steam-root <path>`, an absolute path).
    /// Without it such an agent never runs the helper.
    public static let rootVariable = "DRIFTGLASS_STEAMROW_ROOT"
    /// Test mode only: the shortest time between two runs, in seconds (0.2 to 60), and with it
    /// how often the process list is looked at.
    public static let intervalVariable = "DRIFTGLASS_TEST_STEAMROW_INTERVAL"
    /// Test mode only: how many `steam_osx` processes count as running at the start (the test
    /// hook `steam-processes` changes it). A test agent never reads the real list.
    public static let processesVariable = "DRIFTGLASS_TEST_STEAM_PROCESSES"
    /// A run of the helper may take this long.
    public static let timeout: TimeInterval = 60

    public struct Plan: Equatable, Sendable {
        /// The helper to run; nil when this agent runs none (`reason` says why).
        public var executable: URL?
        public var arguments: [String]
        /// Why no helper is run (`SteamRowResult.disabled`), in words for `lastDetail`.
        public var reason: String?
        /// True when the process list is a test's, not the system's.
        public var injectedProcesses: Bool
        public var initialProcesses: Int
        public var minimumInterval: TimeInterval
        public var pollInterval: TimeInterval
    }

    /// Decides for one agent. The owner's agent (the default run-time directory) runs the
    /// helper next to its own executable against the real Steam: nothing in its environment
    /// changes that. Any other agent runs a helper only when it is told a fake Steam root, or,
    /// with the test hooks, a helper of the test's own.
    public static func plan(agentExecutable: URL?, defaultRuntime: Bool, testHooks: Bool, environment: [String: String]) -> Plan {
        let beside = agentExecutable.map { $0.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent(executableName) }
        var plan = Plan(executable: nil, arguments: arguments, reason: nil, injectedProcesses: false, initialProcesses: 0,
                        minimumInterval: SteamRowSchedule.minimumInterval, pollInterval: SteamRowSchedule.pollInterval)
        if defaultRuntime {
            plan.executable = beside
            if beside == nil { plan.reason = "the agent's own executable is not known" }
            return plan
        }
        if testHooks {
            plan.injectedProcesses = true
            if let text = environment[processesVariable], let count = Int(text), (0...64).contains(count) { plan.initialProcesses = count }
            if let text = environment[intervalVariable], let seconds = Double(text), seconds >= 0.2, seconds <= 60 {
                plan.minimumInterval = seconds
                plan.pollInterval = min(SteamRowSchedule.pollInterval, max(0.1, seconds / 4))
            }
        }
        if let root = environment[rootVariable], root.hasPrefix("/") {
            plan.arguments = ["patch", "--steam-root", root, "--if-needed", "--json"]
            plan.executable = beside
        }
        if testHooks, let path = environment[helperVariable], path.hasPrefix("/") {
            plan.executable = URL(fileURLWithPath: path)
        }
        if plan.executable == nil {
            plan.reason = "this agent does not touch Steam: its run-time directory is not the application's own"
        }
        return plan
    }
}

/// Runs the row helper as a child and collects what it prints. Blocking: called off the main
/// thread. A helper that does not end is ended, so a run never lasts longer than its limit.
public enum SteamRowRunner {
    public struct Outcome: Equatable, Sendable {
        /// The exit status; nil when the helper could not be started.
        public var exit: Int32?
        /// What it wrote to its standard output (at most `SteamRowHelperOutput.maximumBytes`).
        public var output: Data
        public var timedOut: Bool
        /// Why it could not be started.
        public var startError: String?

        public init(exit: Int32?, output: Data = Data(), timedOut: Bool = false, startError: String? = nil) {
            self.exit = exit
            self.output = output
            self.timedOut = timedOut
            self.startError = startError
        }
    }

    /// The helpers that run now, so that they can be ended with the agent.
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var running: Set<pid_t> = []
        private var late: Set<pid_t> = []
        func add(_ pid: pid_t) { lock.lock(); running.insert(pid); lock.unlock() }
        func remove(_ pid: pid_t) -> Bool {
            lock.lock(); defer { lock.unlock() }
            running.remove(pid)
            return late.remove(pid) != nil
        }
        /// Marks a helper that ran too long; false when it has ended meanwhile.
        func markLate(_ pid: pid_t) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard running.contains(pid) else { return false }
            late.insert(pid)
            return true
        }
        func contains(_ pid: pid_t) -> Bool { lock.lock(); defer { lock.unlock() }; return running.contains(pid) }
        func all() -> [pid_t] { lock.lock(); defer { lock.unlock() }; return Array(running) }
    }

    private static let registry = Registry()

    /// Ends every helper that still runs (the agent quits).
    public static func terminateAll() {
        for pid in registry.all() { kill(pid, SIGTERM) }
    }

    public static func run(executable: URL, arguments: [String], timeout: TimeInterval) -> Outcome {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            return Outcome(exit: nil, startError: error.localizedDescription)
        }
        let pid = process.processIdentifier
        registry.add(pid)
        // Our copy of the writing end is closed, so that the end of the helper ends the reading.
        try? pipe.fileHandleForWriting.close()
        let registry = Self.registry
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard registry.markLate(pid) else { return }
            kill(pid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if registry.contains(pid) { kill(pid, SIGKILL) }
            }
        }
        // Read until the helper closes its output; never beyond the limit plus the grace (a
        // grandchild that kept the pipe open must not hold the agent's run for ever).
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout + 4)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while Date() < deadline {
            var watched = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&watched, 1, 200)
            if ready < 0, errno != EINTR { break }
            if ready <= 0 {
                // Nothing to read: go on while the helper lives, stop once it is gone.
                if !process.isRunning { break }
                continue
            }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            if output.count < SteamRowHelperOutput.maximumBytes {
                output.append(contentsOf: buffer.prefix(min(count, SteamRowHelperOutput.maximumBytes - output.count)))
            }
        }
        if Date() >= deadline, process.isRunning {
            // Past the limit and the grace with its output still open: it is ended now.
            _ = registry.markLate(pid)
            kill(pid, SIGKILL)
        }
        // A helper that closed its output and lives on is ended by the limit above.
        process.waitUntilExit()
        let late = registry.remove(pid)
        return Outcome(exit: process.terminationStatus, output: output, timedOut: late)
    }
}

extension SteamRowStatus {
    /// Takes over what a run of the helper came to. A run that could not be read leaves
    /// `installed` and `patched` as the last readable run left them and says so in `lastResult`.
    public mutating func record(_ outcome: SteamRowRunner.Outcome, limit: TimeInterval = SteamRowHelper.timeout) {
        running = false
        lastExit = outcome.exit.map(Int.init)
        if let startError = outcome.startError {
            lastResult = SteamRowResult.helperFailed
            lastDetail = "the row helper could not be started: " + LogText.sanitized(startError, limit: 300)
            return
        }
        if outcome.timedOut {
            lastResult = SteamRowResult.helperFailed
            lastDetail = "the row helper ran longer than \(Int(limit)) s and was ended"
            return
        }
        switch SteamRowHelperOutput.parse(outcome.output) {
        case .success(let said):
            installed = said.installed
            patched = said.patched
            launcher = said.launcher
            changeNumber = said.changeNumber
            lastResult = said.result
            lastDetail = said.detail
        case .failure(let failure):
            lastResult = SteamRowResult.helperFailed
            lastDetail = failure.message + (outcome.exit.map { " (exit status \($0))" } ?? "")
        }
    }
}

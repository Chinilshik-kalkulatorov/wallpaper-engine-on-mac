import Darwin
import Foundation

// The agent runs under launchd, never as a child of the application. The application writes a job
// description into its own Application Support folder and loads it into the GUI domain of the user
// with `launchctl bootstrap`. "Start at login" is a second copy of the same description under
// ~/Library/LaunchAgents, which launchd reads at login.

public enum JobLabel {
    /// The label of the real job. Tests, the self-test and experiments never use it.
    public static let real = "local.driftglass.agent"
    public static let labelVariable = "DRIFTGLASS_JOB_LABEL"

    /// The label for a set of paths. With a run-time directory named by the environment the label
    /// is never the real one: it is the one named by `DRIFTGLASS_JOB_LABEL`, or one derived from
    /// the directory, so two throw-away runs cannot collide either.
    public static func resolve(paths: AppPaths, environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        guard paths.isOverridden else { return real }
        if let named = environment[labelVariable], isValid(named), named != real { return named }
        return real + ".dev-" + shortHash(paths.supportDirectory.path)
    }

    static func isValid(_ label: String) -> Bool {
        guard !label.isEmpty, label.utf8.count <= 120 else { return false }
        return label.utf8.allSatisfy { byte in
            let digit = byte >= 0x30 && byte <= 0x39
            let upper = byte >= 0x41 && byte <= 0x5A
            let lower = byte >= 0x61 && byte <= 0x7A
            return digit || upper || lower || byte == 0x2E || byte == 0x2D || byte == 0x5F
        }
    }

    /// FNV-1a, eight hexadecimal digits: stable between runs, unlike `hashValue`.
    static func shortHash(_ text: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return String(format: "%08x", hash)
    }
}

/// The launchd job description of the agent.
public struct AgentJobDescription: Sendable, Equatable {
    public let label: String
    /// Absolute path of the agent executable.
    public let program: String
    /// Arguments after the program.
    public let arguments: [String]
    public let logPath: String
    /// The restart rule: launchd starts the agent again unless it exited with status 0. Only for
    /// an agent that says it is safe to restart (capability `restart-safe`: exit status 0 for a
    /// requested stop, and a guard against a wallpaper that crashes it in a loop).
    public var restartOnFailure: Bool
    /// Environment variables launchd gives the agent. Empty for every job but the one of a
    /// self-test run (see `make`).
    public let environment: [String: String]

    /// The agent's test hook that puts its wallpaper windows below the system's desktop picture,
    /// where nobody sees them (Packages/WallpaperAgent, "Test hooks").
    public static let hiddenWindowVariable = "DRIFTGLASS_TEST_HIDDEN_WINDOW"

    public init(label: String, program: String, arguments: [String], logPath: String, restartOnFailure: Bool = false,
                environment: [String: String] = [:]) {
        self.label = label
        self.program = program
        self.arguments = arguments
        self.logPath = logPath
        self.restartOnFailure = restartOnFailure
        self.environment = environment
    }

    /// The job for these paths. The real job runs the agent without arguments. A job for a
    /// run-time directory named by the environment passes that directory on and asks for no
    /// menu-bar item, so a test agent shows nothing of its own in the menu bar.
    ///
    /// `hiddenWindows` is what a self-test run asks for: its agent gets the test hook
    /// `DRIFTGLASS_TEST_HIDDEN_WINDOW=1` through the job, so the test wallpapers are not seen on
    /// the desktop. The job of the real run-time directory never carries it, whatever is asked.
    public static func make(paths: AppPaths, agentPath: String, label: String, hiddenWindows: Bool = false) -> AgentJobDescription {
        var arguments: [String] = []
        if paths.isOverridden {
            arguments = ["--runtime-dir", paths.supportDirectory.path, "--no-status-item"]
        }
        let environment = hiddenWindows && paths.isOverridden && label != JobLabel.real ? [hiddenWindowVariable: "1"] : [:]
        return AgentJobDescription(label: label, program: agentPath, arguments: arguments, logPath: paths.agentJobLog.path, environment: environment)
    }

    public var propertyList: [String: Any] {
        var list = basePropertyList
        if restartOnFailure { list["KeepAlive"] = ["SuccessfulExit": false] }
        if !environment.isEmpty { list["EnvironmentVariables"] = environment }
        return list
    }

    private var basePropertyList: [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [program] + arguments,
            "RunAtLoad": true,
            // The agent draws on the desktop: it belongs to the graphical session only.
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath,
            "AssociatedBundleIdentifiers": ["local.driftglass.app"],
        ]
    }

    public func data() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0)
    }
}

public struct CommandResult: Sendable, Equatable {
    public let status: Int32
    /// Standard output and standard error together.
    public let output: String
    /// The runner ended the command at its time limit (SIGTERM). Its status then says nothing:
    /// a program that ends with 0 on SIGTERM (the agent) would look as if it had finished.
    public let timedOut: Bool

    public init(status: Int32, output: String, timedOut: Bool = false) {
        self.status = status
        self.output = output
        self.timedOut = timedOut
    }
}

public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String]) -> CommandResult
}

/// Runs a command and waits for it, at most `timeout` seconds (20 unless said otherwise); a
/// command still running then is sent SIGTERM and its result says `timedOut`.
public struct SystemCommandRunner: CommandRunning {
    public let timeout: TimeInterval

    public init(timeout: TimeInterval = 20) {
        self.timeout = timeout
    }

    /// Set by the watchdog when it ended the command.
    private final class Fired: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        var value: Bool {
            get { lock.lock(); defer { lock.unlock() }; return fired }
            set { lock.lock(); fired = newValue; lock.unlock() }
        }
    }

    public func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }
        let fired = Fired()
        let watchdog = DispatchWorkItem { [process] in
            if process.isRunning {
                fired.value = true
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return CommandResult(status: process.terminationStatus,
                             output: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                             timedOut: fired.value)
    }
}

/// What `launchctl print` says about a loaded job.
public struct LoadedJob: Sendable, Equatable {
    /// The job description file it was loaded from.
    public var path: String?
    public var program: String?
    /// All arguments, the program first.
    public var arguments: [String]
    public var state: String?
    public var pid: Int32?
    public var lastExitCode: String?
    /// The job has the restart rule (`KeepAlive` with `SuccessfulExit` false): launchd lists it as
    /// the semaphore `successful exit => 0`.
    public var restartsOnFailure = false

    /// A job with a process. Right after loading launchd reports the state `xpcproxy` (seen on
    /// macOS 26.5.2) with the process id already there, so the id counts as much as the state.
    public var isRunning: Bool { pid != nil || state == "running" }

    public init(path: String? = nil, program: String? = nil, arguments: [String] = [], state: String? = nil,
                pid: Int32? = nil, lastExitCode: String? = nil) {
        self.path = path
        self.program = program
        self.arguments = arguments
        self.state = state
        self.pid = pid
        self.lastExitCode = lastExitCode
    }

    /// Reads the top-level keys of the `launchctl print gui/<uid>/<label>` output (macOS 26.5.2:
    /// one tab, `key = value`; the arguments one per line between `arguments = {` and `}`).
    public static func parse(printOutput: String) -> LoadedJob {
        var job = LoadedJob()
        var inArguments = false
        var inSemaphores = false
        for line in printOutput.split(separator: "\n", omittingEmptySubsequences: false) {
            if inSemaphores {
                if line == "\t}" {
                    inSemaphores = false
                } else if line.trimmingCharacters(in: .whitespaces) == "successful exit => 0" {
                    job.restartsOnFailure = true
                }
                continue
            }
            if inArguments {
                if line == "\t}" {
                    inArguments = false
                } else if line.hasPrefix("\t\t") {
                    job.arguments.append(String(line.dropFirst(2)))
                }
                continue
            }
            guard line.hasPrefix("\t"), !line.hasPrefix("\t\t") else { continue }
            let body = line.dropFirst()
            if body == "arguments = {" {
                inArguments = true
                continue
            }
            if body == "semaphores = {" {
                inSemaphores = true
                continue
            }
            guard let separator = body.range(of: " = ") else { continue }
            let key = body[body.startIndex..<separator.lowerBound]
            let value = String(body[separator.upperBound...])
            switch key {
            case "path": job.path = value
            case "program": job.program = value
            case "state": job.state = value
            case "pid": job.pid = Int32(value)
            case "last exit code": job.lastExitCode = value
            default: break
            }
        }
        return job
    }
}

public enum AgentJobError: Error, Equatable, Sendable, CustomStringConvertible {
    case agentMissing(String)
    case cannotWrite(String, String)
    case launchctl(command: String, status: Int32, output: String)
    case stillLoaded(String)

    public var description: String {
        switch self {
        case .agentMissing(let path): return Text.agentExecutableMissing(path)
        case .cannotWrite(let path, let reason): return Text.cannotWriteFile(path, reason)
        case .launchctl(let command, let status, let output): return Text.launchctlFailed(command, status, output)
        case .stillLoaded(let label): return Text.jobStillLoaded(label)
        }
    }
}

/// Loads, checks and unloads the agent's launchd job, and keeps the "start at login" copy.
public struct AgentJobManager: Sendable {
    /// Label, program and arguments of the job. Whether it carries the restart rule is decided each
    /// time the description is written: see `currentDescription`.
    public let job: AgentJobDescription
    /// The description in the application's own folder.
    public let descriptionFile: URL
    /// What the agent at `job.program` said about itself the last time it answered (next to the
    /// description file). The restart rule is written only for the very file it was said by.
    public var factsFile: URL { descriptionFile.deletingPathExtension().appendingPathExtension("facts.plist") }
    /// The copy under ~/Library/LaunchAgents; it exists only while "start at login" is on.
    public let loginFile: URL
    /// `gui/<uid>`.
    public let domain: String
    let runner: any CommandRunning
    /// Seconds between two looks at launchd while waiting for a job to appear or to go.
    let pollInterval: TimeInterval

    public static let launchctl = "/bin/launchctl"

    public init(job: AgentJobDescription, descriptionFile: URL, loginFile: URL,
                domain: String = "gui/\(getuid())", runner: any CommandRunning = SystemCommandRunner(),
                pollInterval: TimeInterval = 0.2) {
        self.job = job
        self.descriptionFile = descriptionFile
        self.loginFile = loginFile
        self.domain = domain
        self.runner = runner
        self.pollInterval = pollInterval
    }

    public init(paths: AppPaths, agentPath: String, label: String, runner: any CommandRunning = SystemCommandRunner(),
                hiddenWindows: Bool = false) {
        self.init(job: AgentJobDescription.make(paths: paths, agentPath: agentPath, label: label, hiddenWindows: hiddenWindows),
                  descriptionFile: paths.jobDescription(label: label),
                  loginFile: paths.loginJobDescription(label: label), runner: runner)
    }

    public var target: String { domain + "/" + job.label }

    // MARK: - The restart rule

    /// What identifies the agent executable the facts were learned from: its path, size and
    /// modification time. A rebuilt or replaced agent has to say again what it can do.
    func programIdentity() -> [String: String]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: job.program),
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return ["program": job.program, "size": size.stringValue, "modified": String(format: "%.6f", modified.timeIntervalSince1970)]
    }

    /// True when the agent that is at `job.program` now has said that it is safe to restart.
    public func recordedRestartSafe() -> Bool {
        guard let data = try? Data(contentsOf: factsFile),
              let facts = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
              let identity = programIdentity() else { return false }
        return facts["restartSafe"] == "yes" && identity.allSatisfy { facts[$0.key] == $0.value }
    }

    func recordFacts(restartSafe: Bool) throws {
        var facts = programIdentity() ?? ["program": job.program]
        facts["restartSafe"] = restartSafe ? "yes" : "no"
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0)
            if let existing = try? Data(contentsOf: factsFile), existing == data { return }
            try FileManager.default.createDirectory(at: factsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: factsFile, options: .atomic)
        } catch {
            throw AgentJobError.cannotWrite(factsFile.path, error.localizedDescription)
        }
    }

    /// The description that is written and loaded: `job`, with the restart rule when this agent
    /// has said it is safe to restart.
    public var currentDescription: AgentJobDescription {
        var wanted = job
        wanted.restartOnFailure = recordedRestartSafe()
        return wanted
    }

    /// Makes the loaded job follow what the running agent says about itself: the restart rule is
    /// there exactly when the agent lists `restart-safe`. The answer is remembered for this agent
    /// executable, so the next load has the rule from the start. Returns true when the job was
    /// loaded again for it (the agent then starts anew).
    public func reconcileRestartRule(agentRestartSafe: Bool) throws -> Bool {
        try recordFacts(restartSafe: agentRestartSafe)
        guard let current = loaded(), pointsAtCurrentAgent(current) else { return false }
        try writeDescription(to: descriptionFile)
        if loginItemEnabled { try writeDescription(to: loginFile) }
        guard current.restartsOnFailure != agentRestartSafe else { return false }
        try bootout()
        try bootstrap()
        return true
    }

    /// The job as launchd has it, or nil when it is not loaded.
    public func loaded() -> LoadedJob? {
        let result = runner.run(Self.launchctl, ["print", target])
        guard result.status == 0 else { return nil }
        return LoadedJob.parse(printOutput: result.output)
    }

    /// True when the loaded job runs the agent this application would start, with the same arguments.
    public func pointsAtCurrentAgent(_ loaded: LoadedJob) -> Bool {
        func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        // launchd lists the program as the first argument; an older print layout may give only `program`.
        guard let program = loaded.arguments.first ?? loaded.program else { return false }
        guard resolved(program) == resolved(job.program) else { return false }
        return Array(loaded.arguments.dropFirst()) == job.arguments
    }

    public enum Outcome: Sendable, Equatable {
        /// The job was loaded, pointed at this agent and was running.
        case alreadyRunning
        /// The job was loaded but its process had ended; it was started again.
        case restarted
        /// The job was not loaded; it is now.
        case loaded
        /// The job pointed at another agent (the old program is given); it was replaced.
        case reloaded(previous: String)
    }

    /// Writes the job description and makes sure launchd runs this agent.
    public func ensureRunning() throws -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: job.program) else {
            throw AgentJobError.agentMissing(job.program)
        }
        try writeDescription(to: descriptionFile)
        if loginItemEnabled { try writeDescription(to: loginFile) }
        guard let current = loaded() else {
            try bootstrap()
            return .loaded
        }
        if pointsAtCurrentAgent(current) {
            if current.isRunning { return .alreadyRunning }
            // A job with the restart rule whose agent has not said (as this very file) that it is
            // safe to restart, and whose process is gone: loaded again without the rule, so an
            // agent that fails at start is not started every ten seconds.
            if current.restartsOnFailure, !recordedRestartSafe() {
                try bootout()
                try bootstrap()
                return .restarted
            }
            let result = runner.run(Self.launchctl, ["kickstart", target])
            guard result.status == 0 else {
                throw AgentJobError.launchctl(command: "kickstart", status: result.status, output: result.output)
            }
            return .restarted
        }
        try bootout()
        try bootstrap()
        return .reloaded(previous: current.arguments.first ?? current.program ?? "?")
    }

    /// Unloads the job, which ends the agent. Returns false when no job was loaded.
    @discardableResult
    public func stop() throws -> Bool {
        guard loaded() != nil else { return false }
        try bootout()
        return true
    }

    public var loginItemEnabled: Bool {
        FileManager.default.fileExists(atPath: loginFile.path)
    }

    /// Turns "start at login" on (the job description is copied under ~/Library/LaunchAgents) or
    /// off (the copy is removed; a job that launchd loaded from that copy is loaded again from the
    /// application's own folder, so nothing refers to the removed file).
    public func setLoginItem(_ enabled: Bool) throws {
        if enabled {
            guard FileManager.default.isExecutableFile(atPath: job.program) else {
                throw AgentJobError.agentMissing(job.program)
            }
            try writeDescription(to: loginFile)
            return
        }
        guard loginItemEnabled else { return }
        // Compared before the file goes: launchd reports the path with symbolic links resolved
        // (/private/var for /var), and a path can only be resolved while it exists.
        let loadedFromCopy = loaded()?.path.map { Self.sameFile($0, loginFile.path) } ?? false
        do {
            try FileManager.default.removeItem(at: loginFile)
        } catch {
            throw AgentJobError.cannotWrite(loginFile.path, error.localizedDescription)
        }
        if loadedFromCopy {
            try writeDescription(to: descriptionFile)
            try bootout()
            try bootstrap()
        }
    }

    /// What `removeJob` did.
    public struct Removal: Sendable, Equatable {
        /// launchd had the job and unloaded it (the agent got SIGTERM and ended).
        public var unloaded = false
        /// The files that were removed: the "start at login" copy, the description, the facts.
        public var removed: [URL] = []
        /// The folder of the descriptions was empty afterwards and is gone.
        public var removedFolder = false

        public init(unloaded: Bool = false, removed: [URL] = [], removedFolder: Bool = false) {
            self.unloaded = unloaded
            self.removed = removed
            self.removedFolder = removedFolder
        }
    }

    /// «Удалить Driftglass…»: unloads the job (launchd ends the agent and waits for it, as for
    /// «Остановить агент») and removes the job's files: the "start at login" copy, the job
    /// description in the application's folder and what the agent said about itself. Nothing is
    /// loaded again (unlike `setLoginItem(false)`, which loads the job from the application's
    /// folder when it was loaded from the copy). Only these three files are touched; a symbolic
    /// link among them is removed itself, never what it points at. The folder of the descriptions
    /// goes when it is empty. A failure stops at once and says which file.
    public func removeJob() throws -> Removal {
        var removal = Removal()
        if loaded() != nil {
            try bootout()
            removal.unloaded = true
        }
        for file in [loginFile, descriptionFile, factsFile] {
            var info = stat()
            guard lstat(file.path, &info) == 0 else { continue }
            let type = info.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFLNK else {
                throw AgentJobError.cannotWrite(file.path, Text.jobFileNotAFile)
            }
            guard unlink(file.path) == 0 else {
                throw AgentJobError.cannotWrite(file.path, String(cString: strerror(errno)))
            }
            removal.removed.append(file)
        }
        removal.removedFolder = rmdir(descriptionFile.deletingLastPathComponent().path) == 0
        return removal
    }

    /// True when two paths name the same file, whichever way their folders are spelled.
    static func sameFile(_ left: String, _ right: String) -> Bool {
        func resolved(_ path: String) -> String {
            let url = URL(fileURLWithPath: path)
            return url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
        }
        return resolved(left) == resolved(right)
    }

    // MARK: - Steps

    func writeDescription(to url: URL) throws {
        do {
            let data = try currentDescription.data()
            if let existing = try? Data(contentsOf: url), existing == data { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            // launchd refuses a job description that others may write.
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        } catch {
            throw AgentJobError.cannotWrite(url.path, error.localizedDescription)
        }
    }

    /// Loads the job from the "start at login" copy when there is one (the path launchd itself
    /// would use at login), otherwise from the application's folder. `bootstrap` right after a
    /// `bootout` can fail while the old job is still being taken down, so it is tried a few times.
    func bootstrap() throws {
        let source = loginItemEnabled ? loginFile : descriptionFile
        var last = CommandResult(status: 0, output: "")
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: pollInterval * 2) }
            last = runner.run(Self.launchctl, ["bootstrap", domain, source.path])
            if last.status == 0 { return }
            if let current = loaded(), pointsAtCurrentAgent(current) { return }
        }
        throw AgentJobError.launchctl(command: "bootstrap", status: last.status, output: last.output)
    }

    /// Unloads the job and waits until launchd no longer knows it (the agent gets SIGTERM and
    /// five seconds to end).
    func bootout() throws {
        let result = runner.run(Self.launchctl, ["bootout", target])
        if result.status != 0, loaded() != nil {
            throw AgentJobError.launchctl(command: "bootout", status: result.status, output: result.output)
        }
        let attempts = Int(10 / max(pollInterval, 0.01))
        for _ in 0..<attempts {
            if loaded() == nil { return }
            Thread.sleep(forTimeInterval: pollInterval)
        }
        throw AgentJobError.stillLoaded(job.label)
    }
}

import Foundation
import Testing
@testable import DriftglassCore

/// A stand-in for `launchctl` that keeps loaded jobs in memory and answers `print`, `bootstrap`,
/// `bootout` and `kickstart` with the status codes and the output layout seen on macOS 26.5.2.
final class FakeLaunchd: CommandRunning, @unchecked Sendable {
    struct Job {
        var path: String
        var arguments: [String]
        var running: Bool
        /// The description had `KeepAlive` with `SuccessfulExit` false.
        var restarts = false
    }

    private let lock = NSLock()
    private var jobs: [String: Job] = [:]
    private var log: [[String]] = []
    /// `bootstrap` fails this many times before it works (the job is still being taken down).
    var bootstrapFailures = 0
    /// `print` keeps finding the job this many times after a `bootout`.
    var lingeringPrints = 0
    private var lingering: [String: (Job, Int)] = [:]

    var commands: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func job(_ target: String) -> Job? {
        lock.lock()
        defer { lock.unlock() }
        return jobs[target]
    }

    func load(target: String, path: String, arguments: [String], running: Bool = true, restarts: Bool = false) {
        lock.lock()
        jobs[target] = Job(path: path, arguments: arguments, running: running, restarts: restarts)
        lock.unlock()
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        defer { lock.unlock() }
        log.append(arguments)
        guard executable == "/bin/launchctl", let verb = arguments.first else { return CommandResult(status: 64, output: "usage") }
        switch verb {
        case "print":
            let target = arguments[1]
            if let (job, left) = lingering[target] {
                lingering[target] = left > 1 ? (job, left - 1) : nil
                return CommandResult(status: 0, output: Self.printOutput(target: target, job: job))
            }
            guard let job = jobs[target] else {
                return CommandResult(status: 113, output: "Bad request.\nCould not find service \"x\" in domain for user gui: 502")
            }
            return CommandResult(status: 0, output: Self.printOutput(target: target, job: job))
        case "bootstrap":
            let domain = arguments[1]
            let path = arguments[2]
            if bootstrapFailures > 0 {
                bootstrapFailures -= 1
                return CommandResult(status: 5, output: "Bootstrap failed: 5: Input/output error")
            }
            guard let data = FileManager.default.contents(atPath: path),
                  let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let label = plist["Label"] as? String, let program = plist["ProgramArguments"] as? [String] else {
                return CommandResult(status: 5, output: "Bootstrap failed: 5: Input/output error")
            }
            let target = domain + "/" + label
            if jobs[target] != nil { return CommandResult(status: 5, output: "Bootstrap failed: 5: Input/output error") }
            let rule = (plist["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false
            jobs[target] = Job(path: path, arguments: program, running: plist["RunAtLoad"] as? Bool ?? false, restarts: rule)
            return CommandResult(status: 0, output: "")
        case "bootout":
            let target = arguments[1]
            guard let job = jobs.removeValue(forKey: target) else {
                return CommandResult(status: 3, output: "Boot-out failed: 3: No such process")
            }
            if lingeringPrints > 0 { lingering[target] = (job, lingeringPrints) }
            return CommandResult(status: 0, output: "")
        case "kickstart":
            let target = arguments[1]
            guard jobs[target] != nil else { return CommandResult(status: 113, output: "Could not find service") }
            jobs[target]?.running = true
            return CommandResult(status: 0, output: "")
        default:
            return CommandResult(status: 64, output: "unknown")
        }
    }

    static func printOutput(target: String, job: Job) -> String {
        var lines = ["\(target) = {", "\tactive count = \(job.running ? 1 : 0)", "\tpath = \(job.path)", "\ttype = LaunchAgent",
                     "\tstate = \(job.running ? "running" : "not running")", "", "\tprogram = \(job.arguments[0])", "\targuments = {"]
        lines += job.arguments.map { "\t\t\($0)" }
        lines += ["\t}", "", "\tdefault environment = {", "\t\tPATH => /usr/bin:/bin:/usr/sbin:/sbin", "\t}", ""]
        if job.running { lines.append("\tpid = 53610") }
        lines += ["\tlast exit code = (never exited)", ""]
        // As macOS 26.5.2 prints a job with the restart rule.
        if job.restarts { lines += ["\tsemaphores = {", "\t\tsuccessful exit => 0", "\t}", ""] }
        lines += ["\tresource coalition = {", "\t\tID = 69282", "\t\tstate = active", "\t}", "}"]
        return lines.joined(separator: "\n")
    }
}

/// The folders and the fake launchd of one test.
struct JobFixture {
    let sandbox: Sandbox
    let launchd = FakeLaunchd()
    let agent: URL
    let manager: AgentJobManager
    let label = "local.driftglass.agent.dev-test"

    init() throws {
        sandbox = try Sandbox()
        agent = try sandbox.file("Driftglass.app/Contents/Helpers/driftglass-agent", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agent.path)
        manager = AgentJobManager(job: AgentJobDescription.make(paths: sandbox.paths, agentPath: agent.path, label: label),
                                  descriptionFile: sandbox.paths.jobDescription(label: label),
                                  loginFile: sandbox.paths.loginJobDescription(label: label),
                                  domain: "gui/502", runner: launchd, pollInterval: 0.01)
    }

    var verbs: [String] { launchd.commands.compactMap(\.first).filter { $0 != "print" } }
}

@Suite struct JobLabelTests {
    @Test func theRealLabelIsOnlyForTheRealFolder() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let real = AppPaths.resolve(environment: [:], home: home)
        #expect(JobLabel.resolve(paths: real, environment: [:]) == "local.driftglass.agent")
        // The variable alone never renames the real job.
        #expect(JobLabel.resolve(paths: real, environment: ["DRIFTGLASS_JOB_LABEL": "x.y"]) == "local.driftglass.agent")

        let moved = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-a"], home: home)
        let derived = JobLabel.resolve(paths: moved, environment: [:])
        #expect(derived.hasPrefix("local.driftglass.agent.dev-") && derived.count == "local.driftglass.agent.dev-".count + 8)
        #expect(derived == JobLabel.resolve(paths: moved, environment: [:]))
        let other = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg-b"], home: home)
        #expect(JobLabel.resolve(paths: other, environment: [:]) != derived)
        #expect(JobLabel.resolve(paths: moved, environment: ["DRIFTGLASS_JOB_LABEL": "local.test.job-1"]) == "local.test.job-1")
        // A throw-away folder can never be given the real label, nor a label launchctl would misread.
        #expect(JobLabel.resolve(paths: moved, environment: ["DRIFTGLASS_JOB_LABEL": "local.driftglass.agent"]) == derived)
        #expect(JobLabel.resolve(paths: moved, environment: ["DRIFTGLASS_JOB_LABEL": "a/b c"]) == derived)
        #expect(JobLabel.resolve(paths: moved, environment: ["DRIFTGLASS_JOB_LABEL": ""]) == derived)
    }
}

@Suite struct AgentJobDescriptionTests {
    @Test func theRealJobRunsTheBundledAgentWithoutArguments() throws {
        let paths = AppPaths.resolve(environment: [:], home: URL(fileURLWithPath: "/Users/someone", isDirectory: true))
        let agent = "/Applications/Driftglass.app/Contents/Helpers/driftglass-agent"
        let job = AgentJobDescription.make(paths: paths, agentPath: agent, label: JobLabel.real)
        let plist = try #require(try PropertyListSerialization.propertyList(from: job.data(), format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == "local.driftglass.agent")
        #expect(plist["ProgramArguments"] as? [String] == [agent])
        #expect(plist["RunAtLoad"] as? Bool == true)
        #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(plist["ProcessType"] as? String == "Interactive")
        #expect(plist["StandardErrorPath"] as? String == "/Users/someone/Library/Application Support/Driftglass/agent-launchd.log")
        #expect(plist["StandardOutPath"] as? String == plist["StandardErrorPath"] as? String)
        #expect(plist["AssociatedBundleIdentifiers"] as? [String] == ["local.driftglass.app"])
        // No restart rule: an agent that fails at start must not be started again every ten seconds.
        #expect(plist["KeepAlive"] == nil)
        #expect(String(decoding: try job.data(), as: UTF8.self).hasPrefix("<?xml"))
    }

    @Test func aThrowAwayJobPassesItsDirectoryOnAndShowsNoMenuBarItem() {
        let paths = AppPaths.resolve(environment: ["DRIFTGLASS_RUNTIME_DIR": "/tmp/dg x"],
                                     home: URL(fileURLWithPath: "/Users/someone", isDirectory: true))
        let job = AgentJobDescription.make(paths: paths, agentPath: "/b/driftglass-agent", label: "l")
        #expect(job.arguments == ["--runtime-dir", "/tmp/dg x", "--no-status-item"])
        #expect(job.logPath == "/tmp/dg x/agent-launchd.log")
    }
}

@Suite struct LoadedJobTests {
    /// Output of `launchctl print gui/502/local.driftglass.experiment.sleep` on macOS 26.5.2, shortened.
    static let sample = """
    gui/502/local.driftglass.experiment.sleep = {
    \tactive count = 1
    \tpath = /private/tmp/scratch dir/exp1/job.plist
    \ttype = LaunchAgent
    \tstate = running

    \tprogram = /bin/sleep
    \targuments = {
    \t\t/bin/sleep
    \t\t45
    \t\t--name=a = b
    \t}

    \tstderr path = /private/tmp/exp1/err.log
    \tinherited environment = {
    \t\tSSH_AUTH_SOCK => /var/run/com.apple.launchd.x/Listeners
    \t}

    \tenvironment = {
    \t\tpath = /not/the/job/path
    \t\tXPC_SERVICE_NAME => local.driftglass.experiment.sleep
    \t}

    \tdomain = gui/502 [100023]
    \truns = 1
    \tpid = 53610
    \tlast exit code = (never exited)

    \tresource coalition = {
    \t\tID = 69282
    \t\tstate = active
    \t\tname = local.driftglass.experiment.sleep
    \t}

    \tproperties = runatload | inferred program
    }
    """

    @Test func readsTheTopLevelKeysOnly() {
        let job = LoadedJob.parse(printOutput: Self.sample)
        #expect(job.path == "/private/tmp/scratch dir/exp1/job.plist")
        #expect(job.program == "/bin/sleep")
        #expect(job.arguments == ["/bin/sleep", "45", "--name=a = b"])
        #expect(job.state == "running")
        #expect(job.isRunning)
        #expect(job.pid == 53610)
        #expect(job.lastExitCode == "(never exited)")
    }

    @Test func aJobWhoseProcessEndedIsNotRunning() {
        let text = "gui/502/x = {\n\tpath = /a.plist\n\tstate = not running\n\n\tprogram = /b\n\targuments = {\n\t\t/b\n\t}\n\n\tlast exit code = 3\n}"
        let job = LoadedJob.parse(printOutput: text)
        #expect(!job.isRunning && job.pid == nil && job.lastExitCode == "3" && job.arguments == ["/b"])
        #expect(LoadedJob.parse(printOutput: "") == LoadedJob())
        // Right after `bootstrap` the state is not yet "running", but the process is there.
        let spawning = LoadedJob.parse(printOutput: "gui/502/x = {\n\tpath = /a.plist\n\tstate = xpcproxy\n\n\tprogram = /b\n\tpid = 67030\n}")
        #expect(spawning.isRunning && spawning.state == "xpcproxy" && spawning.pid == 67030)
    }
}

@Suite struct AgentJobManagerTests {
    @Test func aJobThatIsNotLoadedIsWrittenAndBootstrapped() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        #expect(fixture.manager.loaded() == nil)
        #expect(try fixture.manager.ensureRunning() == .loaded)
        #expect(fixture.verbs == ["bootstrap"])
        #expect(fixture.launchd.commands.last { $0.first == "bootstrap" } == ["bootstrap", "gui/502", fixture.manager.descriptionFile.path])
        let written = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: fixture.manager.descriptionFile), format: nil) as? [String: Any])
        #expect(written["Label"] as? String == fixture.label)
        #expect((written["ProgramArguments"] as? [String])?.first == fixture.agent.path)
        // The description lies in the application's own folder, not under LaunchAgents.
        #expect(fixture.manager.descriptionFile.path.hasPrefix(fixture.sandbox.root.path + "/launchd/"))
        #expect(!fixture.manager.loginItemEnabled)
        let loaded = try #require(fixture.manager.loaded())
        #expect(loaded.isRunning && fixture.manager.pointsAtCurrentAgent(loaded))
        // A second call finds it running and changes nothing.
        #expect(try fixture.manager.ensureRunning() == .alreadyRunning)
        #expect(fixture.verbs == ["bootstrap"])
    }

    @Test func aLoadedJobWhoseProcessEndedIsStartedAgain() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        fixture.launchd.load(target: fixture.manager.target, path: fixture.manager.descriptionFile.path,
                             arguments: [fixture.agent.path] + fixture.manager.job.arguments, running: false)
        #expect(try fixture.manager.ensureRunning() == .restarted)
        #expect(fixture.verbs == ["kickstart"])
        #expect(fixture.launchd.job(fixture.manager.target)?.running == true)
    }

    @Test func aJobThatPointsAtAnotherBundleIsReplaced() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        let old = "/Users/someone/old/Driftglass.app/Contents/Helpers/driftglass-agent"
        fixture.launchd.load(target: fixture.manager.target, path: "/somewhere/old.plist",
                             arguments: [old] + fixture.manager.job.arguments)
        fixture.launchd.lingeringPrints = 2
        fixture.launchd.bootstrapFailures = 1
        #expect(try fixture.manager.ensureRunning() == .reloaded(previous: old))
        #expect(fixture.verbs == ["bootout", "bootstrap", "bootstrap"])
        let now = try #require(fixture.launchd.job(fixture.manager.target))
        #expect(now.arguments.first == fixture.agent.path && now.path == fixture.manager.descriptionFile.path)
    }

    @Test func sameProgramWithOtherArgumentsIsAlsoReplaced() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        fixture.launchd.load(target: fixture.manager.target, path: "/x.plist", arguments: [fixture.agent.path, "--runtime-dir", "/elsewhere"])
        let loaded = try #require(fixture.manager.loaded())
        #expect(!fixture.manager.pointsAtCurrentAgent(loaded))
        #expect(try fixture.manager.ensureRunning() == .reloaded(previous: fixture.agent.path))
    }

    @Test func aMissingAgentIsAnErrorBeforeAnythingIsLoaded() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        try FileManager.default.removeItem(at: fixture.agent)
        #expect(throws: AgentJobError.agentMissing(fixture.agent.path)) { _ = try fixture.manager.ensureRunning() }
        #expect(fixture.verbs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.manager.descriptionFile.path))
        #expect(throws: AgentJobError.agentMissing(fixture.agent.path)) { try fixture.manager.setLoginItem(true) }
        #expect(!fixture.manager.loginItemEnabled)
    }

    @Test func aBootstrapThatKeepsFailingIsReportedWithLaunchctlsWords() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        fixture.launchd.bootstrapFailures = 99
        #expect(throws: AgentJobError.launchctl(command: "bootstrap", status: 5, output: "Bootstrap failed: 5: Input/output error")) {
            _ = try fixture.manager.ensureRunning()
        }
    }

    @Test func stopUnloadsTheJobAndWaitsUntilItIsGone() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        #expect(try fixture.manager.stop() == false)
        #expect(fixture.verbs.isEmpty)
        _ = try fixture.manager.ensureRunning()
        fixture.launchd.lingeringPrints = 3
        #expect(try fixture.manager.stop() == true)
        #expect(fixture.manager.loaded() == nil)
        #expect(fixture.verbs == ["bootstrap", "bootout"])
    }

    @Test func startAtLoginIsACopyUnderLaunchAgentsAndLeavesNoTrace() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        let manager = fixture.manager
        _ = try manager.ensureRunning()
        #expect(!manager.loginItemEnabled)

        try manager.setLoginItem(true)
        #expect(manager.loginItemEnabled)
        #expect(manager.loginFile.path == fixture.sandbox.root.path + "/LaunchAgents/\(fixture.label).plist")
        #expect(try Data(contentsOf: manager.loginFile) == manager.job.data())
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: manager.loginFile.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o644)
        // Switching it on does not disturb the running job.
        #expect(fixture.verbs == ["bootstrap"])

        // Loaded from the application's folder: switching off only removes the file.
        try manager.setLoginItem(false)
        #expect(!manager.loginItemEnabled)
        #expect(fixture.verbs == ["bootstrap"])
        try manager.setLoginItem(false)  // off twice is fine

        // Loaded from the copy (as at login): switching off loads the job again from the
        // application's folder, so nothing refers to the removed file.
        try manager.setLoginItem(true)
        _ = try manager.stop()
        #expect(try manager.ensureRunning() == .loaded)
        #expect(fixture.launchd.job(manager.target)?.path == manager.loginFile.path)
        try manager.setLoginItem(false)
        #expect(!FileManager.default.fileExists(atPath: manager.loginFile.path))
        #expect(fixture.launchd.job(manager.target)?.path == manager.descriptionFile.path)
        #expect(fixture.verbs == ["bootstrap", "bootout", "bootstrap", "bootout", "bootstrap"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.sandbox.root.path + "/LaunchAgents")
        #expect(leftovers.isEmpty)
    }

    @Test func launchdSpellingOfAPathIsRecognised() throws {
        // launchd reports /private/var/... for a description that was given as /var/...
        #expect(AgentJobManager.sameFile("/private/var/tmp/a.plist", "/var/tmp/a.plist"))
        #expect(AgentJobManager.sameFile("/private/tmp/a.plist", "/tmp/a.plist"))
        #expect(!AgentJobManager.sameFile("/tmp/a.plist", "/tmp/b.plist"))
        #expect(!AgentJobManager.sameFile("/tmp/a.plist", "/var/tmp/a.plist"))

        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        let manager = fixture.manager
        try manager.setLoginItem(true)
        let reported = "/private" + manager.loginFile.path
        try #require(FileManager.default.fileExists(atPath: reported))
        fixture.launchd.load(target: manager.target, path: reported, arguments: [fixture.agent.path] + manager.job.arguments)
        try manager.setLoginItem(false)
        #expect(fixture.launchd.job(manager.target)?.path == manager.descriptionFile.path)
        #expect(fixture.verbs == ["bootout", "bootstrap"])
    }

    @Test func theCopyFollowsTheBundleWhenTheJobIsReplaced() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        // A copy written by an older bundle.
        let stale = AgentJobDescription(label: fixture.label, program: "/old/driftglass-agent", arguments: [], logPath: "/old/log")
        try FileManager.default.createDirectory(at: fixture.manager.loginFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try stale.data().write(to: fixture.manager.loginFile)
        fixture.launchd.load(target: fixture.manager.target, path: fixture.manager.loginFile.path, arguments: ["/old/driftglass-agent"])
        #expect(try fixture.manager.ensureRunning() == .reloaded(previous: "/old/driftglass-agent"))
        #expect(try Data(contentsOf: fixture.manager.loginFile) == fixture.manager.job.data())
        #expect(fixture.launchd.job(fixture.manager.target)?.arguments.first == fixture.agent.path)
    }
}

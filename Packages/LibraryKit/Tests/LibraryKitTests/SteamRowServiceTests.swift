import Darwin
import Foundation
import Testing
@testable import LibraryKit

// 1.1.1: the keeper's launchd job (`service`), the content log's running applications, and the
// process list with start times. The service is tested with a stand-in for launchctl; one test,
// only when DRIFTGLASS_TEST_LAUNCHD=1, loads a real job of a test label into gui/<uid> and takes
// it out again in every outcome. Logs are written here by hand with invented values.

/// launchctl as far as `service` uses it, in memory.
final class FakeLaunchctl: SteamRowLaunchctlRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [String: (program: String, pid: Int32)] = [:]
    private var recorded: [[String]] = []
    var bootstrapFails = false
    private var nextPid: Int32 = 900

    var calls: [[String]] { lock.lock(); defer { lock.unlock() }; return recorded }
    func verbs() -> [String] { calls.map { $0[0] } }
    func load(_ target: String, program: String, pid: Int32) { lock.lock(); jobs[target] = (program, pid); lock.unlock() }
    func isLoaded(_ target: String) -> Bool { lock.lock(); defer { lock.unlock() }; return jobs[target] != nil }

    func run(_ arguments: [String]) -> (status: Int32, output: String) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(arguments)
        switch arguments.first {
        case "print":
            guard let job = jobs[arguments[1]] else { return (113, "Could not find service \"x\" in domain for user gui: 501\n") }
            return (0, """
            \(arguments[1]) = {
            \tactive count = 1
            \tpath = /invented/path.plist
            \ttype = LaunchAgent
            \tstate = running

            \tprogram = \(job.program)
            \targuments = {
            \t\t\(job.program)
            \t\twatch
            \t}

            \tdefault environment = {
            \t\tPATH => /usr/bin:/bin
            \t\tpid = 1
            \t}

            \(job.pid > 0 ? "\tpid = \(job.pid)" : "\tlast exit code = 0")
            \tsemaphores = {
            \t\tsuccessful exit => 0
            \t}
            }

            """)
        case "bootstrap":
            guard !bootstrapFails else { return (5, "Bootstrap failed: 5: Input/output error\n") }
            guard let data = FileManager.default.contents(atPath: arguments[2]),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String, let program = (plist["ProgramArguments"] as? [String])?.first else { return (22, "bad plist") }
            let target = arguments[1] + "/" + label
            guard jobs[target] == nil else { return (5, "Bootstrap failed: 5: Input/output error (already loaded)") }
            nextPid += 1
            jobs[target] = (program, nextPid)
            return (0, "")
        case "bootout":
            return jobs.removeValue(forKey: arguments[1]) == nil ? (3, "Boot-out failed: 3: No such process") : (0, "")
        default:
            return (64, "unknown")
        }
    }
}

@Suite struct SteamRowServiceTests {
    struct Stage {
        let scratch = Scratch("rowsvc")
        let launchctl = FakeLaunchctl()
        var support: URL { scratch.sub("support") }
        var agents: URL { scratch.sub("LaunchAgents") }
        var root: URL { scratch.sub("Steam") }
        let label = "local.driftglass.steamrow.test-unit"
        let helper = "/tmp/build/driftglass-steamrow"

        func environment(executable: String? = nil) -> SteamRowCommand.Environment {
            var environment = SteamRowCommand.Environment(variables: [:], executablePath: executable ?? helper)
            environment.realSteamRoot = scratch.sub("the-real-root")
            environment.defaultSupportDirectory = scratch.sub("default-support")
            environment.launchAgentsDirectory = scratch.sub("default-agents")
            environment.userID = 501
            environment.launchctl = launchctl
            return environment
        }

        func run(_ arguments: [String], executable: String? = nil) throws -> (code: Int32, json: [String: Any]) {
            let result = SteamRowCommand.run(["service"] + arguments, environment: environment(executable: executable))
            #expect(result.output.hasSuffix("\n") && result.output.split(separator: "\n").count == 1)
            return (result.exitCode, try #require(try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any]))
        }

        var common: [String] { ["--json", "--label", label, "--support", support.path, "--launch-agents", agents.path] }
        var description: URL { support.appendingPathComponent("launchd/\(label).plist") }
        var loginCopy: URL { agents.appendingPathComponent("\(label).plist") }
    }

    static let names: Set<String> = ["action", "label", "result", "loaded", "pid", "program", "description", "descriptionPresent", "loginCopyPath", "loginCopy", "settings", "detail"]

    @Test func installWritesTheDescriptionTwiceAndLoadsTheLoginCopy() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        let install = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(install.code == 0 && install.json["result"] as? String == "installed", "\(install.json)")
        #expect(Set(install.json.keys) == SteamRowServiceTests.names)
        #expect(install.json["loaded"] as? Bool == true && install.json["pid"] as? Int == 901 && install.json["program"] as? String == stage.helper)
        #expect(install.json["description"] as? String == stage.description.path && install.json["loginCopyPath"] as? String == stage.loginCopy.path)
        #expect(install.json["descriptionPresent"] as? Bool == true && install.json["loginCopy"] as? Bool == true)
        #expect((install.json["settings"] as? [String: Any])?["keep"] as? Bool == true && (install.json["settings"] as? [String: Any])?["onReset"] as? String == "ask")
        #expect(install.json["detail"] is NSNull)
        // The same bytes in both places, and exactly the contract's keys.
        let data = try Data(contentsOf: stage.description)
        #expect(try Data(contentsOf: stage.loginCopy) == data)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(plist.keys) == ["Label", "ProgramArguments", "RunAtLoad", "KeepAlive", "ProcessType", "LowPriorityIO", "LimitLoadToSessionType", "StandardOutPath", "StandardErrorPath"])
        #expect(plist["Label"] as? String == stage.label)
        #expect(plist["ProgramArguments"] as? [String] == [stage.helper, "watch", "--steam-root", PathTools.canonical(stage.root), "--support-dir", stage.support.path])
        #expect(plist["RunAtLoad"] as? Bool == true && (plist["KeepAlive"] as? [String: Bool]) == ["SuccessfulExit": false])
        #expect(plist["ProcessType"] as? String == "Background" && plist["LowPriorityIO"] as? Bool == true && plist["LimitLoadToSessionType"] as? String == "Aqua")
        let output = stage.support.appendingPathComponent("steamrow-launchd.log").path
        #expect(plist["StandardOutPath"] as? String == output && plist["StandardErrorPath"] as? String == output)
        #expect(stage.launchctl.calls.contains(["bootstrap", "gui/501", stage.loginCopy.path]))

        // Loaded with this program already: nothing is loaded again.
        let again = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(again.code == 0 && again.json["result"] as? String == "already" && again.json["pid"] as? Int == 901)
        #expect(stage.launchctl.verbs().filter { $0 == "bootstrap" }.count == 1)
        // --reload: out and in.
        let reloaded = try stage.run(["install", "--reload"] + stage.common + ["--steam-root", stage.root.path])
        #expect(reloaded.code == 0 && reloaded.json["result"] as? String == "reloaded" && reloaded.json["pid"] as? Int == 902)
        // Loaded with this program but not running (its keeper ended with 0): loaded again.
        _ = stage.launchctl.run(["bootout", "gui/501/\(stage.label)"])
        stage.launchctl.load("gui/501/\(stage.label)", program: stage.helper, pid: 0)
        let dead = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(dead.code == 0 && dead.json["result"] as? String == "reloaded" && dead.json["pid"] as? Int == 903)
        // Loaded with another program path: booted out first.
        _ = stage.launchctl.run(["bootout", "gui/501/\(stage.label)"])
        stage.launchctl.load("gui/501/\(stage.label)", program: "/Old Build.app/Contents/Helpers/driftglass-steamrow", pid: 77)
        let replaced = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(replaced.code == 0 && replaced.json["result"] as? String == "reloaded" && replaced.json["program"] as? String == stage.helper)
        let verbs = stage.launchctl.verbs()
        let lastBootout = try #require(verbs.lastIndex(of: "bootout"))
        let lastBootstrap = try #require(verbs.lastIndex(of: "bootstrap"))
        #expect(lastBootout < lastBootstrap)
    }

    @Test func removeBootsOutAndDeletesBothFilesAndStatusReads() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        _ = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        try SteamRowSettings(keep: false, onReset: .nothing).write(supportDirectory: stage.support)
        let status = try stage.run(["status"] + stage.common)
        #expect(status.code == 0 && status.json["result"] as? String == "ok" && status.json["action"] as? String == "status")
        #expect(status.json["loaded"] as? Bool == true && status.json["loginCopy"] as? Bool == true)
        #expect((status.json["settings"] as? [String: Any])?["keep"] as? Bool == false && (status.json["settings"] as? [String: Any])?["onReset"] as? String == "nothing")
        let removed = try stage.run(["remove"] + stage.common)
        #expect(removed.code == 0 && removed.json["result"] as? String == "removed")
        #expect(removed.json["loaded"] as? Bool == false && removed.json["pid"] is NSNull && removed.json["loginCopy"] as? Bool == false)
        #expect(!exists(stage.description) && !exists(stage.loginCopy) && !stage.launchctl.isLoaded("gui/501/\(stage.label)"))
        let absent = try stage.run(["remove"] + stage.common)
        #expect(absent.code == 0 && absent.json["result"] as? String == "absent")
        // Files without a loaded job are removed too.
        write("x", to: stage.loginCopy)
        #expect(try stage.run(["remove"] + stage.common).json["result"] as? String == "removed" && !exists(stage.loginCopy))
        // A failing bootstrap is a failure with launchctl's words.
        stage.launchctl.bootstrapFails = true
        let failed = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(failed.code == 1 && failed.json["result"] as? String == "failed" && (failed.json["detail"] as? String)?.contains("Input/output error") == true)
    }

    @Test func theRealLabelAndTheRealFoldersAreRefusedToAnyoneButTheInstalledHelper() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        func refused(_ arguments: [String], executable: String? = nil, because words: String) throws {
            let answer = try stage.run(arguments, executable: executable)
            #expect(answer.code == 2 && answer.json["result"] as? String == "refused", "\(arguments)")
            #expect((answer.json["detail"] as? String)?.contains(words) == true, "\(arguments): \(answer.json["detail"] ?? "")")
            #expect(Set(answer.json.keys) == SteamRowServiceTests.names)
        }
        // The real label from a build folder: install and remove (status reads; see below).
        try refused(["install", "--json"], because: "only by the helper inside the installed application")
        try refused(["remove", "--label", SteamRowService.realLabel], because: "only by the helper inside the installed application")
        try refused(["status", "--support", stage.support.path], because: "only with the real folders")
        // The real label from an installed helper, but with folders of a test.
        let installed = "/Applications/Invented.app/Contents/Helpers/driftglass-steamrow"
        try refused(["install", "--support", stage.support.path], executable: installed, because: "only with the real folders")
        try refused(["remove", "--launch-agents", stage.agents.path], executable: installed, because: "only with the real folders")
        try refused(["install", "--steam-root", stage.root.path], executable: installed, because: "only with the real folders")
        // Test labels: their own folders, never ~/Library/LaunchAgents, never the real Steam folder.
        try refused(["install", "--label", stage.label, "--support", stage.support.path], because: "needs --support and --launch-agents")
        try refused(["install", "--label", stage.label, "--support", stage.support.path, "--launch-agents", SteamRowService.defaultLaunchAgents.path, "--steam-root", stage.root.path],
                    because: "never uses ~/Library/LaunchAgents")
        try refused(["install", "--label", stage.label, "--support", LibraryPaths.applicationSupport.path, "--launch-agents", stage.agents.path, "--steam-root", stage.root.path],
                    because: "application's own support folder")
        try refused(["install"] + stage.common, because: "needs --steam-root")
        try refused(["install"] + stage.common + ["--steam-root", SteamGate.defaultSteamRoot.path], because: "never watches the real Steam folder")
        try refused(["install"] + stage.common + ["--steam-root", stage.scratch.sub("the-real-root").path], because: "never watches the real Steam folder")
        // Review of 1.1.1: inside, not only equal.
        try refused(["install"] + stage.common + ["--steam-root", stage.scratch.sub("the-real-root/sub").path], because: "or a folder inside it")
        let underAgents = SteamRowService.defaultLaunchAgents.appendingPathComponent("dg-test-\(UUID().uuidString.prefix(6))").path
        try refused(["install", "--label", stage.label, "--support", stage.support.path, "--launch-agents", underAgents, "--steam-root", stage.root.path],
                    because: "never uses ~/Library/LaunchAgents or a folder inside it (--launch-agents)")
        try refused(["install", "--label", stage.label, "--support", stage.scratch.sub("default-agents/x").path, "--launch-agents", stage.agents.path, "--steam-root", stage.root.path],
                    because: "never uses ~/Library/LaunchAgents or a folder inside it (--support)")
        let underSupport = LibraryPaths.applicationSupport.appendingPathComponent("dg-test-\(UUID().uuidString.prefix(6))").path
        try refused(["install", "--label", stage.label, "--support", underSupport, "--launch-agents", stage.agents.path, "--steam-root", stage.root.path],
                    because: "application's own support folder or a folder inside it (--support)")
        try refused(["status", "--label", stage.label, "--support", stage.agents.path, "--launch-agents", stage.scratch.sub("default-support/agents").path],
                    because: "application's own support folder or a folder inside it (--launch-agents)")
        try refused(["install", "--label", stage.label, "--support", stage.root.appendingPathComponent("x").path, "--launch-agents", stage.agents.path, "--steam-root", stage.root.path],
                    because: "inside the Steam folder (--support)")
        try refused(["install", "--label", stage.label, "--support", stage.support.path, "--launch-agents", stage.scratch.sub("the-real-root/LaunchAgents").path, "--steam-root", stage.root.path],
                    because: "inside the Steam folder (--launch-agents)")
        try refused(["remove", "--label", stage.label, "--support", stage.scratch.sub("the-real-root/x").path, "--launch-agents", stage.agents.path],
                    because: "inside the Steam folder (--support)")
        // Other labels and other words.
        try refused(["install", "--label", "local.driftglass.agent", "--support", stage.support.path, "--launch-agents", stage.agents.path], because: "starts with")
        try refused(["install", "--label", "local.driftglass.steamrow.test-", "--support", stage.support.path, "--launch-agents", stage.agents.path], because: "starts with")
        try refused(["install", "--label", "local.driftglass.steamrow.test-a/b"], because: "letters, digits")
        try refused([], because: "usage")
        try refused(["install", "remove"], because: "one action only")
        try refused(["start"], because: "unknown: start")
        // Nothing was asked of launchctl and nothing was written.
        #expect(stage.launchctl.calls.isEmpty)
        #expect(!exists(stage.support) && !exists(stage.agents) && !exists(stage.root) && !exists(stage.scratch.sub("the-real-root")))
        #expect(!exists(URL(fileURLWithPath: underAgents)) && !exists(URL(fileURLWithPath: underSupport)))
    }

    /// Review of 1.1.1: `status` of the real label only reads, so any helper may ask it (the
    /// installer asks the new bundle's helper before it is installed); install and remove stay with
    /// the installed helper. The real folders are the environment's (folders of the test here).
    @Test func statusOfTheRealLabelIsAnsweredFromAnyHelperAndWritesNothing() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        let support = stage.scratch.sub("default-support")
        try SteamRowSettings(keep: false, onReset: .restart).write(supportDirectory: support)
        let status = try stage.run(["status", "--json"])
        #expect(status.code == 0 && status.json["result"] as? String == "ok" && status.json["label"] as? String == SteamRowService.realLabel, "\(status.json)")
        #expect(Set(status.json.keys) == SteamRowServiceTests.names)
        #expect(status.json["loaded"] as? Bool == false && status.json["loginCopy"] as? Bool == false && status.json["descriptionPresent"] as? Bool == false)
        #expect(status.json["description"] as? String == support.appendingPathComponent("launchd/\(SteamRowService.realLabel).plist").path)
        #expect(status.json["loginCopyPath"] as? String == stage.scratch.sub("default-agents").appendingPathComponent("\(SteamRowService.realLabel).plist").path)
        #expect((status.json["settings"] as? [String: Any])?["keep"] as? Bool == false && (status.json["settings"] as? [String: Any])?["onReset"] as? String == "restart")
        // A loaded job is seen.
        stage.launchctl.load("gui/501/\(SteamRowService.realLabel)", program: "/Applications/Invented.app/Contents/Helpers/driftglass-steamrow", pid: 4711)
        let loaded = try stage.run(["status", "--json", "--label", SteamRowService.realLabel])
        #expect(loaded.code == 0 && loaded.json["loaded"] as? Bool == true && loaded.json["pid"] as? Int == 4711)
        #expect(loaded.json["program"] as? String == "/Applications/Invented.app/Contents/Helpers/driftglass-steamrow")
        // Only `print` was asked of launchctl; nothing was written or loaded.
        #expect(Set(stage.launchctl.verbs()) == ["print"])
        #expect(!exists(support.appendingPathComponent("launchd")) && !exists(stage.scratch.sub("default-agents")))
        // The installed helper with the same folders: install works as before.
        _ = stage.launchctl.run(["bootout", "gui/501/\(SteamRowService.realLabel)"])
        let installed = "/Applications/Invented.app/Contents/Helpers/driftglass-steamrow"
        let install = try stage.run(["install", "--json"], executable: installed)
        #expect(install.code == 0 && install.json["result"] as? String == "installed" && install.json["program"] as? String == installed, "\(install.json)")
        #expect(exists(stage.scratch.sub("default-agents").appendingPathComponent("\(SteamRowService.realLabel).plist")))
    }

    /// Review of 1.1.1: install ran at every start of the window and replaced both files each time.
    /// Now a file is written only when it is missing or its bytes differ.
    @Test func installWritesAFileOnlyWhenItIsMissingOrDifferent() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        func inode(_ url: URL) -> UInt64? {
            var info = stat()
            return lstat(url.path, &info) == 0 ? UInt64(info.st_ino) : nil
        }
        _ = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        let first = (try #require(inode(stage.description)), try #require(inode(stage.loginCopy)))
        let bytes = try Data(contentsOf: stage.loginCopy)
        let again = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(again.json["result"] as? String == "already")
        #expect(inode(stage.description) == first.0 && inode(stage.loginCopy) == first.1)
        let reloaded = try stage.run(["install", "--reload"] + stage.common + ["--steam-root", stage.root.path])
        #expect(reloaded.json["result"] as? String == "reloaded")
        #expect(inode(stage.description) == first.0 && inode(stage.loginCopy) == first.1)
        // A missing login copy is written again; the description stays.
        try FileManager.default.removeItem(at: stage.loginCopy)
        _ = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path])
        #expect(try Data(contentsOf: stage.loginCopy) == bytes && inode(stage.description) == first.0)
        // Different bytes (another helper): both written, and the job loaded with the new program.
        let other = "/tmp/other-build/driftglass-steamrow"
        let moved = try stage.run(["install"] + stage.common + ["--steam-root", stage.root.path], executable: other)
        #expect(moved.json["result"] as? String == "reloaded" && moved.json["program"] as? String == other)
        let newBytes = try Data(contentsOf: stage.loginCopy)
        let newDescription = try Data(contentsOf: stage.description)
        #expect(newBytes != bytes && newDescription == newBytes)
        let plist = try #require(try PropertyListSerialization.propertyList(from: newBytes, format: nil) as? [String: Any])
        #expect((plist["ProgramArguments"] as? [String])?.first == other)
    }

    @Test func thePrintOfLaunchctlIsReadForProgramAndPid() {
        let text = "gui/501/x = {\n\tactive count = 1\n\tstate = running\n\n\tprogram = /a/b\n\targuments = {\n\t\t/a/b\n\t\twatch\n\t}\n\n\tendpoints = {\n\t\t\"x\" = {\n\t\t\tpid = 5\n\t\t}\n\t}\n\tpid = 4711\n}\n"
        let job = SteamRowService.Loaded.parse(text)
        #expect(job == SteamRowService.Loaded(program: "/a/b", arguments: ["/a/b", "watch"], pid: 4711, state: "running"))
        #expect(SteamRowService.Loaded.parse("gui/501/x = {\n\tstate = not running\n\tprogram = /c\n}\n").programPath == "/c")
        #expect(SteamRowService.Loaded.parse("gui/501/x = {\n\tstate = not running\n\tprogram = /c\n}\n").pid == nil)
    }

    /// The one test that loads a real job: a test label, folders under $TMPDIR, a fake Steam root;
    /// out again and its files deleted in every outcome. Runs only with DRIFTGLASS_TEST_LAUNCHD=1
    /// (macOS announces every new background job to the owner).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DRIFTGLASS_TEST_LAUNCHD"] == "1"))
    func aRealTestJobIsLoadedIntoTheSessionAndTakenOutAgain() throws {
        let helper = builtSteamRowHelper()
        try #require(FileManager.default.isExecutableFile(atPath: helper), "build the package first: \(helper)")
        let scratch = Scratch("rowjob")
        let label = SteamRowService.testLabelPrefix + "launchd"
        let target = "gui/\(getuid())/\(label)"
        defer {
            _ = SystemLaunchctl().run(["bootout", target])
            scratch.remove()
        }
        let steam = FakeRowSteam(scratch)
        #expect(steam.gate().patch().result == .patched)
        let agents = scratch.sub("LaunchAgents")
        var environment = SteamRowCommand.Environment(variables: [:], executablePath: helper)
        environment.defaultSupportDirectory = scratch.sub("default-support")
        let common = ["--json", "--label", label, "--support", steam.support.path, "--launch-agents", agents.path]
        func object(_ output: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]) ?? [:]
        }
        let install = SteamRowCommand.run(["service", "install", "--steam-root", steam.root.path] + common, environment: environment)
        let installed = object(install.output)
        #expect(install.exitCode == 0 && installed["result"] as? String == "installed", "\(install.output)")
        #expect(installed["loaded"] as? Bool == true && installed["program"] as? String == helper)
        let pid = installed["pid"] as? Int
        #expect(pid != nil && pid! > 0)
        // The keeper itself started and wrote its log.
        let log = steam.support.appendingPathComponent("steamrow.log")
        #expect(waitUntil(seconds: 10) { readText(log)?.contains("keeper started") == true }, "\(readText(log) ?? "no log")")
        let status = object(SteamRowCommand.run(["service", "status"] + common, environment: environment).output)
        #expect(status["loaded"] as? Bool == true && status["pid"] as? Int == pid && status["loginCopy"] as? Bool == true)
        let remove = SteamRowCommand.run(["service", "remove"] + common, environment: environment)
        let removed = object(remove.output)
        #expect(remove.exitCode == 0 && removed["result"] as? String == "removed" && removed["loaded"] as? Bool == false, "\(remove.output)")
        #expect(!exists(agents.appendingPathComponent(label + ".plist")) && !exists(steam.support.appendingPathComponent("launchd/\(label).plist")))
        #expect(SystemLaunchctl().run(["print", target]).status != 0)
        // TERM from launchd: the keeper ended cleanly.
        #expect(waitUntil(seconds: 5) { readText(log)?.contains("keeper ended: TERM") == true })
        // The job's watch never touched the root beyond what was there (patched before).
        #expect(steam.backups.count == 1)
    }
}

// MARK: The content log

@Suite struct SteamContentLogTests {
    static let sample = [
        "[2030-01-02 03:04:05] AppID 111 state changed : Fully Installed,App Running,",
        "[2030-01-02 03:04:06] AppID 222 state changed : Fully Installed,Update Queued,",
        "[2030-01-02 03:04:07] AppID 333 state changed : Fully Installed,App Running,Terminating,",
        "[2030-01-02 03:04:08] AppID 222 state changed : Fully Installed,Update Queued,Update Running,",
        "[2030-01-02 03:04:09] AppID 111 state changed : Fully Installed,",
        "[2030-01-02 03:04:10] AppID 444 update started : download 0/100",
        "[2030-01-02 03:04:11] AppID abc state changed : App Running,",
        "[2030-01-02 03:04:12] Invented line App Running without an id",
        "[2030-01-02 03:04:13] AppID 555 state changed : Update Required,Fully Installed, (Update delayed for 100 secs)",
    ]

    @Test func theLastStateLineOfEachAppDecides() {
        // Steam writes CR LF.
        let text = SteamContentLogTests.sample.joined(separator: "\r\n") + "\r\n"
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: text) == [222, 333])
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: SteamContentLogTests.sample.joined(separator: "\n")) == [222, 333])
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: "") == [])
        // Updated, then finished.
        let finished = text + "[2030-01-02 03:05:00] AppID 222 state changed : Fully Installed,\r\n"
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: finished) == [333])
        // 1.1.1 touch-up: the last state text of each app, for the keeper's wait.
        let states = SteamContentLog.lastStates(bytes: Array(finished.utf8))
        #expect(states[222] == "Fully Installed," && states[111] == "Fully Installed," && states[333] == "Fully Installed,App Running,Terminating,")
        #expect(states[555] == "Update Required,Fully Installed, (Update delayed for 100 secs)" && states[444] == nil)
        #expect(SteamRowUpdateState.of(state: states[555]) == .required)
    }

    /// The sequence of Valve's update of 2026-12-11 as the content log wrote it (times invented,
    /// the states as they were): the keeper waits while it runs and not after it.
    @Test func theStatesOfAnUpdateFromStartToEnd() throws {
        let scratch = Scratch("contentlog-update")
        defer { scratch.remove() }
        let root = scratch.sub("Steam")
        let log = root.appendingPathComponent("logs/content_log.txt")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(SteamRowUpdateState.read(steamRoot: root) == .idle)
        let steps: [(String, SteamRowUpdateState)] = [
            ("Fully Installed,", .idle),
            ("Update Required,Fully Installed,", .required),
            ("Update Required,Fully Installed,Update Queued,", .active),
            ("Update Required,Fully Installed,Update Queued,Update Running,", .active),
            ("Update Required,Fully Installed,Update Queued,Update Running,Update Started,", .active),
            ("Fully Installed,Update Queued,Update Running,", .active),
            ("Fully Installed,Update Queued,", .active),
            ("Fully Installed,", .idle),
        ]
        var text = "[2030-01-02 02:59:00] Client version: 1234567890\r\n"
        for (index, step) in steps.enumerated() {
            text += "[2030-01-02 03:00:0\(index)] AppID 431960 state changed : \(step.0)\r\n"
            text += "[2030-01-02 03:00:0\(index)] AppID 431960 App update changed : Running Update,\r\n"
            try Data(text.utf8).write(to: log)
            #expect(SteamRowUpdateState.read(steamRoot: root) == step.1, "step \(index): \(step.0)")
        }
    }

    /// Review of 1.1.1: a game's last state line was lost behind 256 KiB of Workshop download
    /// lines, and «Перезапускать Steam сразу» would have closed Steam under it. The log is read
    /// whole now, up to 16 MiB (invented values throughout).
    @Test func aRunningAppIsFoundBehindABurstOfDownloadLines() throws {
        let scratch = Scratch("contentlog")
        defer { scratch.remove() }
        let root = scratch.sub("Steam")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(try SteamContentLog.appsRunningOrUpdating(steamRoot: root) == [])
        let log = root.appendingPathComponent("logs/content_log.txt")
        var text = "[2030-01-02 02:59:00] Client version: 1234567890\r\n"
        text += "[2030-01-02 03:00:00] AppID 777 state changed : Fully Installed,App Running,\r\n"
        let fillers = [
            "[2030-01-02 03:00:01] AppID 555 Workshop update changed : Running Update,Downloading,\r\n",
            "[2030-01-02 03:00:01] AppID 555 scheduler update : Priority First, not played for 100 seconds\r\n",
            "[2030-01-02 03:00:02] Downloading 12 chunks for depot 556 (3 MB)\r\n",
        ]
        var index = 0
        while text.utf8.count < 3 * 1024 * 1024 {
            text += fillers[index % fillers.count]
            index += 1
        }
        text += "[2030-01-02 03:10:00] AppID 888 state changed : Fully Installed,Update Running,\r\n"
        write(text, to: log)
        #expect(SteamContentLog.tailBytes == 16 * 1024 * 1024)
        let started = Date()
        #expect(try SteamContentLog.appsRunningOrUpdating(steamRoot: root) == [777, 888])
        #expect(Date().timeIntervalSince(started) < 5)
        // The game ends: only the update is left.
        text += "[2030-01-02 03:11:00] AppID 777 state changed : Fully Installed,\r\n"
        write(text, to: log)
        #expect(try SteamContentLog.appsRunningOrUpdating(steamRoot: root) == [888])

        // Larger than the bound: its end is read when it holds a start of the client.
        let bounded = 64 * 1024
        var big = "[2030-01-01 00:00:00] AppID 111 state changed : Fully Installed,App Running,\n"
        while big.utf8.count < 200 * 1024 { big += fillers[1] }
        big += "[2030-01-02 00:00:00] Client version: 1234567891\n"
        big += "[2030-01-02 00:00:01] AppID 222 state changed : Fully Installed,App Running,\n"
        for _ in 0..<100 { big += fillers[0] }
        write(big, to: log)
        #expect(try SteamContentLog.appsRunningOrUpdating(steamRoot: root, maximumBytes: bounded) == [222])
        #expect(try SteamContentLog.appsRunningOrUpdating(steamRoot: root) == [111, 222])
        // Larger than the bound and no start of the client in its end: cannot be told; it throws.
        for _ in 0..<2000 { big += fillers[0] }
        write(big, to: log)
        #expect(throws: (any Error).self) { try SteamContentLog.appsRunningOrUpdating(steamRoot: root, maximumBytes: bounded) }

        // A link under the log's name is not followed.
        try FileManager.default.removeItem(at: log)
        let elsewhere = scratch.url.appendingPathComponent("elsewhere.txt")
        write("[2030-01-02 03:00:00] AppID 999 state changed : App Running,\n", to: elsewhere)
        try FileManager.default.createSymbolicLink(atPath: log.path, withDestinationPath: elsewhere.path)
        #expect(throws: (any Error).self) { try SteamContentLog.appsRunningOrUpdating(steamRoot: root) }
    }

    @Test func theByteReaderKeepsTheLineRules() {
        // CR alone, LF, CR LF; ids of more than 10 digits; a line without " state changed : ".
        let text = "AppID 1 state changed : App Running,\rAppID 2 state changed : Update Running,\nAppID 12345678901 state changed : App Running,\r\n"
            + "AppID 3 state changed: App Running,\nxx AppID 4 state changed : Fully Installed,App Running,\nAppID 5 state changed : \nAppID  6 state changed : App Running,"
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: text) == [1, 2, 4])
        #expect(SteamContentLog.appsRunningOrUpdating(inLog: "AppID 7 state changed : App Running") == [7])
    }
}

// MARK: The gate refuses support folders and roots in the account's Steam folder

@Suite struct SteamRowGatePlacesTests {
    /// Review of 1.1.1: the gate checked the support folder only against the root it was given.
    @Test func aSupportFolderOrATestRootInsideTheAccountsSteamFolderIsNotWritten() throws {
        let scratch = Scratch("rowplaces")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let realRoot = scratch.sub("the-real-root")
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        let before = steam.everything()
        func gate(root: URL, support: URL) -> SteamRowGate {
            var configuration = SteamRowGate.Configuration(steamRoot: root, supportDirectory: support, bundle: URL(fileURLWithPath: "/Applications/Invented.app"))
            configuration.realSteamRoot = realRoot
            configuration.steamIsRunning = { false }
            return SteamRowGate(configuration)
        }
        let inReal = realRoot.appendingPathComponent("backups", isDirectory: true)
        let patch = gate(root: steam.root, support: inReal).patch()
        #expect(patch.result == .failed && patch.detail?.contains("inside the Steam folder") == true, "\(patch)")
        #expect(gate(root: steam.root, support: inReal).unpatch().result == .failed)
        #expect(!exists(inReal) && steam.everything() == before)
        // A test root inside the account's Steam folder.
        let nested = realRoot.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let nestedPatch = gate(root: nested, support: steam.support).patch()
        #expect(nestedPatch.result == .failed && nestedPatch.detail?.contains("inside the account's Steam folder") == true, "\(nestedPatch)")
        #expect((try FileManager.default.contentsOfDirectory(atPath: nested.path)).isEmpty && !exists(steam.support))
        // The same gate with its own folders works.
        #expect(gate(root: steam.root, support: steam.support).patch().result == .patched)
    }
}

// MARK: The process list with start times

@Suite struct ProcessStartTests {
    @Test func ownProcessIsFoundWithItsStart() throws {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = buffer.withUnsafeMutableBytes { proc_name(getpid(), $0.baseAddress, UInt32($0.count)) }
        try #require(length > 0)
        let name = String(decoding: buffer[0..<Int(length)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let found = try #require(ProcessList.processes(named: name))
        let own = try #require(found.first { $0.pid == getpid() })
        let now = Date().timeIntervalSince1970
        #expect(own.started > now - 24 * 3600 && own.started <= now + 1, "\(own.started) vs \(now)")
        #expect(ProcessList.processes(named: "no-such-process-\(UUID().uuidString.prefix(6))") == [])
        // The same answer twice: the identity of a run is stable.
        #expect(ProcessList.processes(named: name)?.first { $0.pid == getpid() } == own)
    }
}

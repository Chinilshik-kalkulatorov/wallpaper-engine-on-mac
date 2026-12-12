import Darwin
import Foundation

/// Runs `launchctl`: the real `/bin/launchctl`, or a stand-in in tests.
public protocol SteamRowLaunchctlRunning: Sendable {
    /// The exit status and what it printed (standard output and error together).
    func run(_ arguments: [String]) -> (status: Int32, output: String)
}

/// `/bin/launchctl`, waited for at most 20 s (then TERM, status -1).
public struct SystemLaunchctl: SteamRowLaunchctlRunning {
    public static let path = "/bin/launchctl"
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 20) {
        self.timeout = timeout
    }

    public func run(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: SystemLaunchctl.path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        // Read while it runs (a long print must not fill the pipe), with a watchdog.
        let deadline = DispatchTime.now() + timeout
        let watchdog = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: deadline, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// The launchd job of the keeper (1.1.1, rule 4): `driftglass-steamrow service
/// install|remove|status --json`.
///
/// - `install` writes the description `<support>/launchd/<label>.plist` (ProgramArguments: the
///   helper itself and `watch`; RunAtLoad; KeepAlive with SuccessfulExit false; ProcessType
///   Background; LowPriorityIO; LimitLoadToSessionType Aqua; standard output and error to
///   `<support>/steamrow-launchd.log`), the same bytes as the login copy
///   `<LaunchAgents>/<label>.plist`, and loads the login copy with `launchctl bootstrap
///   gui/<uid>`. Each file is written only when it is missing or its bytes differ. A job of the label loaded with another program path is booted out first; one
///   loaded with this program and running stays (`already`), unless `--reload`; one loaded with
///   this program but not running (its keeper ended) is booted out and loaded again (`reloaded`).
/// - `remove` boots the job out (and waits until launchd no longer knows it) and deletes both files.
/// - `status` reads: loaded, pid, program, the login copy, the settings.
///
/// The real label `local.driftglass.steamrow` only with the real folders; `install` and `remove`
/// of it only from the installed helper (`SteamRowCommand.isInstalledHelper`), `status`, which
/// only reads, from any helper. Tests use labels that start with
/// `local.driftglass.steamrow.test-`, a support folder and a LaunchAgents folder of their own
/// (neither inside the real ones nor inside a Steam folder) and a Steam root that is not the real
/// one and not inside it, which the job's
/// `watch` is given.
public enum SteamRowService {
    public static let realLabel = "local.driftglass.steamrow"
    public static let testLabelPrefix = "local.driftglass.steamrow.test-"
    public static let launchdFolderName = "launchd"
    public static let launchdLogName = "steamrow-launchd.log"

    public static var defaultLaunchAgents: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    /// One service as `install`, `remove` and `status` see it.
    public struct Configuration: Sendable {
        public var label: String
        /// The helper the job runs (`ProgramArguments[0]`).
        public var helperPath: String
        public var supportDirectory: URL
        public var launchAgentsDirectory: URL
        /// What follows `watch` in `ProgramArguments`: nothing for the real label; for a test
        /// label `--steam-root <root> --support-dir <support>`.
        public var watchArguments: [String] = []
        public var userID: uid_t = getuid()
        public var launchctl: any SteamRowLaunchctlRunning = SystemLaunchctl()
        /// Between two looks while waiting for launchd.
        public var pollInterval: TimeInterval = 0.1
        /// How long `bootout` may take until launchd no longer knows the job.
        public var bootoutTimeout: TimeInterval = 10

        public init(label: String, helperPath: String, supportDirectory: URL, launchAgentsDirectory: URL) {
            self.label = label
            self.helperPath = helperPath
            self.supportDirectory = supportDirectory
            self.launchAgentsDirectory = launchAgentsDirectory
        }

        public var descriptionFile: URL {
            supportDirectory.appendingPathComponent(SteamRowService.launchdFolderName, isDirectory: true).appendingPathComponent(label + ".plist")
        }
        public var loginCopy: URL { launchAgentsDirectory.appendingPathComponent(label + ".plist") }
        public var outputLog: URL { supportDirectory.appendingPathComponent(SteamRowService.launchdLogName) }
        public var domain: String { "gui/\(userID)" }
        public var target: String { "\(domain)/\(label)" }
        public var programArguments: [String] { [helperPath, "watch"] + watchArguments }
    }

    /// What `launchctl print gui/<uid>/<label>` says (macOS 26.5.2: one tab, `key = value`; the
    /// arguments one per line between `arguments = {` and `}`).
    public struct Loaded: Sendable, Equatable {
        public var program: String?
        public var arguments: [String] = []
        public var pid: Int32?
        public var state: String?

        public init(program: String? = nil, arguments: [String] = [], pid: Int32? = nil, state: String? = nil) {
            self.program = program
            self.arguments = arguments
            self.pid = pid
            self.state = state
        }

        /// The program launchd starts: the first argument, else `program`.
        public var programPath: String? { arguments.first ?? program }

        public static func parse(_ output: String) -> Loaded {
            var job = Loaded()
            var inArguments = false
            for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
                if inArguments {
                    if line == "\t}" {
                        inArguments = false
                    } else if line.hasPrefix("\t\t") {
                        job.arguments.append(String(line.dropFirst(2)))
                    }
                    continue
                }
                // Only the job's own keys (one tab); what nested blocks hold has two or more.
                guard line.hasPrefix("\t"), !line.hasPrefix("\t\t") else { continue }
                let body = line.dropFirst()
                if body == "arguments = {" {
                    inArguments = true
                    continue
                }
                guard let separator = body.range(of: " = ") else { continue }
                let key = body[body.startIndex..<separator.lowerBound]
                let value = String(body[separator.upperBound...])
                switch key {
                case "program": job.program = value
                case "state": job.state = value
                case "pid": job.pid = Int32(value)
                default: break
                }
            }
            return job
        }
    }

    /// The JSON of `service`: one object on one line, always with these names.
    public struct Report: Sendable, Equatable, Codable {
        public enum Result: String, Sendable, Codable {
            /// install: loaded now.
            case installed
            /// install: a job of the label with another program (or `--reload`) was booted out and this one loaded.
            case reloaded
            /// install: loaded with this program and running already; a file was written again only when its bytes differed.
            case already
            /// remove: booted out and/or files deleted.
            case removed
            /// remove: nothing was there.
            case absent
            /// status.
            case ok
            /// The label, the folders or the helper are not allowed; nothing was done.
            case refused
            case failed
        }

        public var action: String
        public var label: String
        public var result: Result
        public var loaded: Bool
        public var pid: Int32?
        /// The program the loaded job runs.
        public var program: String?
        /// `<support>/launchd/<label>.plist`.
        public var description: String
        public var descriptionPresent: Bool
        /// `<LaunchAgents>/<label>.plist`.
        public var loginCopyPath: String
        public var loginCopy: Bool
        public var settings: SteamRowSettings
        public var detail: String?

        /// 0 for installed, reloaded, already, removed, absent, ok; 2 refused; 1 failed.
        public var exitCode: Int32 {
            switch result {
            case .installed, .reloaded, .already, .removed, .absent, .ok: return 0
            case .refused: return 2
            case .failed: return 1
            }
        }

        private enum CodingKeys: String, CodingKey {
            case action, label, result, loaded, pid, program, description, descriptionPresent, loginCopyPath, loginCopy, settings, detail
        }

        /// Every name is always there; what is unknown is `null`.
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(action, forKey: .action)
            try container.encode(label, forKey: .label)
            try container.encode(result, forKey: .result)
            try container.encode(loaded, forKey: .loaded)
            try container.encode(pid, forKey: .pid)
            try container.encode(program, forKey: .program)
            try container.encode(description, forKey: .description)
            try container.encode(descriptionPresent, forKey: .descriptionPresent)
            try container.encode(loginCopyPath, forKey: .loginCopyPath)
            try container.encode(loginCopy, forKey: .loginCopy)
            try container.encode(settings, forKey: .settings)
            try container.encode(detail, forKey: .detail)
        }

        public var json: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"result\":\"failed\"}"
        }
    }

    // MARK: The description

    /// The job description as a property list (XML).
    public static func descriptionData(_ configuration: Configuration) throws -> Data {
        let description: [String: Any] = [
            "Label": configuration.label,
            "ProgramArguments": configuration.programArguments,
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "LimitLoadToSessionType": "Aqua",
            "StandardOutPath": configuration.outputLog.path,
            "StandardErrorPath": configuration.outputLog.path,
        ]
        return try PropertyListSerialization.data(fromPropertyList: description, format: .xml, options: 0)
    }

    // MARK: The three actions

    public static func loaded(_ configuration: Configuration) -> Loaded? {
        let result = configuration.launchctl.run(["print", configuration.target])
        guard result.status == 0 else { return nil }
        return Loaded.parse(result.output)
    }

    static func sameFile(_ left: String, _ right: String) -> Bool {
        func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }
        return resolved(left) == resolved(right)
    }

    private static func isRegularFile(_ url: URL) -> Bool { FileTree.entryKind(atPath: url.path) == .file }

    /// A refused answer looks at nothing (no launchctl, no file, no settings): `loaded` and the
    /// presences are false and `settings` the defaults, which are then no facts.
    private static func makeReport(_ action: String, _ configuration: Configuration, _ result: Report.Result, detail: String? = nil) -> Report {
        if result == .refused {
            return Report(action: action, label: configuration.label, result: result, loaded: false, pid: nil, program: nil,
                          description: configuration.descriptionFile.path, descriptionPresent: false,
                          loginCopyPath: configuration.loginCopy.path, loginCopy: false, settings: SteamRowSettings(), detail: detail)
        }
        let job = loaded(configuration)
        return Report(action: action, label: configuration.label, result: result, loaded: job != nil, pid: job?.pid, program: job?.programPath,
                      description: configuration.descriptionFile.path, descriptionPresent: isRegularFile(configuration.descriptionFile),
                      loginCopyPath: configuration.loginCopy.path, loginCopy: isRegularFile(configuration.loginCopy),
                      settings: SteamRowSettings.read(supportDirectory: configuration.supportDirectory), detail: detail)
    }

    private static func short(_ output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        return text.count > 300 ? String(text.prefix(300)) + "…" : text
    }

    /// Boots the job out and waits until launchd no longer knows it. Nil when gone; else why not.
    static func bootout(_ configuration: Configuration) -> String? {
        let result = configuration.launchctl.run(["bootout", configuration.target])
        let deadline = ProcessInfo.processInfo.systemUptime + configuration.bootoutTimeout
        while loaded(configuration) != nil {
            if ProcessInfo.processInfo.systemUptime >= deadline {
                return "launchctl bootout \(configuration.target) ended with \(result.status) and the job is still loaded after \(Int(configuration.bootoutTimeout)) s: \(short(result.output))"
            }
            Thread.sleep(forTimeInterval: configuration.pollInterval)
        }
        return nil
    }

    /// Writes both files and loads the login copy.
    public static func install(_ configuration: Configuration, reload: Bool = false) -> Report {
        let data: Data
        do {
            data = try descriptionData(configuration)
            try FileManager.default.createDirectory(at: configuration.descriptionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: configuration.launchAgentsDirectory, withIntermediateDirectories: true)
            for file in [configuration.descriptionFile, configuration.loginCopy] {
                let kind = FileTree.entryKind(atPath: file.path)
                if let kind, kind != .file {
                    return makeReport("install", configuration, .failed, detail: "\(file.path) is taken by something that is not a regular file")
                }
                // Written only when missing or different: the window installs at every start, and
                // the folder of login items is watched by macOS (Background Task Management).
                if kind == .file, FileManager.default.contents(atPath: file.path) == data { continue }
                try data.write(to: file, options: .atomic)
            }
        } catch {
            return makeReport("install", configuration, .failed, detail: "the job description could not be written: \(error.localizedDescription)")
        }
        var bootedOut = false
        if let current = loaded(configuration) {
            // Loaded with this program and running: left alone. Loaded but not running (the keeper
            // ended with 0 when `keep` was off, which launchd does not restart): loaded again.
            if !reload, current.pid != nil, let program = current.programPath, sameFile(program, configuration.helperPath) {
                return makeReport("install", configuration, .already)
            }
            if let why = bootout(configuration) { return makeReport("install", configuration, .failed, detail: why) }
            bootedOut = true
        }
        // Right after a bootout launchd may still be taking the old job down: tried a few times.
        var last = (status: Int32(0), output: "")
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: configuration.pollInterval * 4) }
            last = configuration.launchctl.run(["bootstrap", configuration.domain, configuration.loginCopy.path])
            if last.status == 0 { break }
            if let current = loaded(configuration), let program = current.programPath, sameFile(program, configuration.helperPath) {
                last.status = 0
                break
            }
        }
        guard last.status == 0 else {
            return makeReport("install", configuration, .failed, detail: "launchctl bootstrap \(configuration.domain) \(configuration.loginCopy.path) ended with \(last.status): \(short(last.output))")
        }
        // The process shows up a moment after the bootstrap.
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while loaded(configuration)?.pid == nil, ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: configuration.pollInterval)
        }
        return makeReport("install", configuration, bootedOut ? .reloaded : .installed)
    }

    /// Boots the job out and deletes both files (regular files only).
    public static func remove(_ configuration: Configuration) -> Report {
        var removedSomething = false
        if loaded(configuration) != nil {
            if let why = bootout(configuration) { return makeReport("remove", configuration, .failed, detail: why) }
            removedSomething = true
        }
        for file in [configuration.descriptionFile, configuration.loginCopy] {
            switch FileTree.entryKind(atPath: file.path) {
            case nil:
                continue
            case .file?:
                do {
                    try FileManager.default.removeItem(at: file)
                    removedSomething = true
                } catch {
                    return makeReport("remove", configuration, .failed, detail: "\(file.path) could not be deleted: \(error.localizedDescription)")
                }
            default:
                return makeReport("remove", configuration, .failed, detail: "\(file.path) is not a regular file; left as it is")
            }
        }
        return makeReport("remove", configuration, removedSomething ? .removed : .absent)
    }

    public static func status(_ configuration: Configuration) -> Report {
        makeReport("status", configuration, .ok)
    }

    // MARK: The command line

    /// Label characters: letters, digits, `.`, `-`, `_`; at most 128.
    static func isUsableLabel(_ label: String) -> Bool {
        !label.isEmpty && label.count <= 128 && label.unicodeScalars.allSatisfy {
            ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A)
                || $0 == "." || $0 == "-" || $0 == "_"
        }
    }

    static func sameFolder(_ left: URL, _ right: URL) -> Bool {
        PathTools.comparisonKey(PathTools.canonical(left)) == PathTools.comparisonKey(PathTools.canonical(right))
    }

    /// `service install|remove|status [--json] [--label <label>] [--support <dir>]
    /// [--launch-agents <dir>] [--steam-root <dir>] [--reload]` (the arguments after `service`).
    public static func run(_ arguments: [String], environment: SteamRowCommand.Environment) -> (exitCode: Int32, output: String) {
        let usage = "usage: driftglass-steamrow service install|remove|status [--json] [--label <label>] [--support <dir>] [--launch-agents <dir>] [--steam-root <dir>] [--reload]"
        var action: String?
        var label: String?
        var support: String?
        var launchAgents: String?
        var steamRoot: String?
        var reload = false
        var problem: String?
        var index = 0
        while index < arguments.count, problem == nil {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--json": continue
            case "--reload": reload = true
            case "install", "remove", "status":
                if action != nil { problem = "\(usage); one action only" } else { action = argument }
            case "--label", "--support", "--support-dir", "--launch-agents", "--steam-root":
                guard index < arguments.count else {
                    problem = "\(usage); \(argument) needs a value"
                    break
                }
                let value = argument == "--label" ? arguments[index] : (arguments[index] as NSString).expandingTildeInPath
                index += 1
                switch argument {
                case "--label": label = value
                case "--launch-agents": launchAgents = value
                case "--steam-root": steamRoot = value
                default: support = value
                }
            default:
                problem = "\(usage); unknown: \(argument)"
            }
        }
        let chosenLabel = label ?? realLabel
        let supportURL = support.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.defaultSupportDirectory
        let agentsURL = launchAgents.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.launchAgentsDirectory
        var configuration = Configuration(label: chosenLabel, helperPath: environment.executablePath, supportDirectory: supportURL, launchAgentsDirectory: agentsURL)
        configuration.userID = environment.userID
        if let runner = environment.launchctl { configuration.launchctl = runner }

        func refused(_ detail: String) -> (exitCode: Int32, output: String) {
            let report = makeReport(action ?? "none", configuration, .refused, detail: detail)
            return (report.exitCode, report.json + "\n")
        }
        if let problem { return refused(problem) }
        guard let action else { return refused(usage) }
        guard isUsableLabel(chosenLabel) else { return refused("the label may hold letters, digits, '.', '-' and '_' only") }

        if chosenLabel == realLabel {
            // `status` only reads (launchctl print, two stats, the settings): any helper may ask,
            // so that the installer can ask the new bundle's helper before it is installed.
            // `install` and `remove` belong to the installed helper.
            guard action == "status" || SteamRowCommand.isInstalledHelper(environment.executablePath) else {
                return refused("the label \(realLabel) is installed and removed only by the helper inside the installed application (/Applications/<name>.app/Contents/Helpers/driftglass-steamrow); tests use \(testLabelPrefix)<name>")
            }
            // The real folders are the environment's defaults (the account's support folder and
            // ~/Library/LaunchAgents in the program; folders of the test in a test).
            guard support == nil || sameFolder(supportURL, environment.defaultSupportDirectory),
                  launchAgents == nil || sameFolder(agentsURL, environment.launchAgentsDirectory), steamRoot == nil else {
                return refused("the label \(realLabel) is used only with the real folders (no --support, --launch-agents or --steam-root)")
            }
            configuration.supportDirectory = environment.defaultSupportDirectory
            configuration.launchAgentsDirectory = environment.launchAgentsDirectory
        } else if chosenLabel.hasPrefix(testLabelPrefix), chosenLabel.count > testLabelPrefix.count {
            guard support != nil, launchAgents != nil else {
                return refused("a test label needs --support and --launch-agents, folders of the test")
            }
            // Inside, not only equal: nothing of a test lands in the login items, the
            // application's own folder or a Steam folder.
            let loginItems = [defaultLaunchAgents, environment.launchAgentsDirectory]
            let ownSupport = [LibraryPaths.applicationSupport, environment.defaultSupportDirectory]
            var steamFolders = [environment.realSteamRoot, SteamGate.defaultSteamRoot]
            if let steamRoot { steamFolders.append(URL(fileURLWithPath: steamRoot, isDirectory: true)) }
            for (name, folder) in [("--launch-agents", agentsURL), ("--support", supportURL)] {
                guard !SteamRowGate.isInsideAny(folder, loginItems) else {
                    return refused("a test label never uses ~/Library/LaunchAgents or a folder inside it (\(name))")
                }
                guard !SteamRowGate.isInsideAny(folder, ownSupport) else {
                    return refused("a test label never uses the application's own support folder or a folder inside it (\(name))")
                }
                guard !SteamRowGate.isInsideAny(folder, steamFolders) else {
                    return refused("a test label never uses a folder inside the Steam folder (\(name))")
                }
            }
            if action == "install" {
                guard let steamRoot else { return refused("a test label's keeper needs --steam-root, a Steam root that is not the real one") }
                let root = URL(fileURLWithPath: steamRoot, isDirectory: true)
                guard !SteamRowGate.isInsideAny(root, [environment.realSteamRoot, SteamGate.defaultSteamRoot]) else {
                    return refused("a test label's keeper never watches the real Steam folder or a folder inside it")
                }
                configuration.watchArguments = ["--steam-root", PathTools.canonical(root), "--support-dir", supportURL.path]
            }
        } else {
            return refused("the label is \(realLabel) (installed helper only) or starts with \(testLabelPrefix)")
        }

        let report: Report
        switch action {
        case "install": report = install(configuration, reload: reload)
        case "remove": report = remove(configuration)
        default: report = status(configuration)
        }
        return (report.exitCode, report.json + "\n")
    }
}

import Foundation

/// A scene engine the agent can start a host for.
public struct SceneEngineEntry: Equatable, Sendable {
    /// The registry name, lower case: "mirage".
    public let name: String
    /// The option of the engine's host that sets the host's own memory budget in megabytes, for
    /// a host that has one (see `hostArguments`). Nil: the host has none.
    public let budgetOption: String?

    public init(name: String, budgetOption: String? = nil) {
        self.name = name
        self.budgetOption = budgetOption
    }

    /// What the agent adds to the command line of every host of this engine.
    ///
    /// A host with a budget of its own gets it from the agent, as two thirds of the limit above
    /// which the agent's client kills a host (`SceneSetup.memoryLimitBytes`; 1024 MB for the
    /// default 1536 MB). The two limits do different things and are kept in that order on
    /// purpose. The host's budget is the polite one: a host that stays above it for a few
    /// seconds gives the scene up itself and says why in words the status can show. The
    /// client's limit is the hard one: read twenty times a second and enforced at once with a
    /// kill, for a script that takes gigabytes in a second, where a host is in no state to say
    /// anything. Without a limit of the client the host keeps its own default.
    public func hostArguments(memoryLimitBytes: UInt64?) -> [String] {
        guard let budgetOption, let limit = memoryLimitBytes else { return [] }
        return [budgetOption, String(max(1, limit / 1_048_576 * 2 / 3))]
    }

    /// The executable of the engine's host: `driftglass-scenehost-<name>`.
    public var executableName: String { "driftglass-scenehost-\(name)" }

    /// The environment variable that names the executable directly:
    /// `DRIFTGLASS_SCENEHOST_<NAME>`, the name in upper case with anything but letters and digits
    /// written as `_`.
    public var environmentVariable: String {
        let upper = name.uppercased().unicodeScalars.map { scalar -> String in
            (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))) ? String(scalar) : "_"
        }.joined()
        return "DRIFTGLASS_SCENEHOST_\(upper)"
    }
}

/// Everything a scene renderer needs to start one engine's host for an item: which host and where its files go.
/// Worked out by the agent when a scene is set, so that a missing host or missing base files are
/// reported with their own codes before anything is started.
public struct SceneSetup: Equatable, Sendable {
    /// The registry name of the engine.
    public var engine: String
    public var hostExecutable: URL
    /// Extra arguments for the host (a test hook; empty otherwise).
    public var hostArguments: [String]
    /// The Wallpaper Engine `assets` folder.
    public var assets: URL
    /// The engine's cache: `<run-time directory>/cache/scenehost/<engine>/`.
    public var cacheDirectory: URL
    /// The item's script storage: `<run-time directory>/storage/scene/<item key>/`.
    public var storageDirectory: URL
    public var itemKey: String
    /// A hold without a picture lasts this long before the host is ended.
    public var idleSeconds: TimeInterval
    /// Most physical memory the host process may use, in bytes; one above it is killed and the
    /// wallpaper fails with that reason. Nil: no limit.
    public var memoryLimitBytes: UInt64?

    public init(engine: String, hostExecutable: URL, hostArguments: [String] = [], assets: URL, cacheDirectory: URL,
                storageDirectory: URL, itemKey: String, idleSeconds: TimeInterval = SceneEngines.defaultIdleSeconds,
                memoryLimitBytes: UInt64? = SceneEngines.defaultMemoryLimitBytes) {
        self.engine = engine
        self.hostExecutable = hostExecutable
        self.hostArguments = hostArguments
        self.assets = assets
        self.cacheDirectory = cacheDirectory
        self.storageDirectory = storageDirectory
        self.itemKey = itemKey
        self.idleSeconds = idleSeconds
        self.memoryLimitBytes = memoryLimitBytes
    }
}

/// One engine in `state.sceneEngines`: its registry name, whether its host executable was found,
/// and where.
public struct SceneEngineState: Codable, Equatable, Sendable {
    public var name: String
    public var available: Bool
    /// The host executable, when it was found.
    public var path: String?

    public init(name: String, available: Bool, path: String? = nil) {
        self.name = name
        self.available = available
        self.path = path
    }
}

/// One engine that was tried for a scene and is not the one that shows it
/// (`renderer.scene.tried`): which, the code of what happened, and the text for people.
public struct SceneEngineAttempt: Codable, Equatable, Sendable {
    public var engine: String
    /// An `ErrorCode` raw value: why the engine could not show the scene, `scene-incomplete`
    /// for an engine that loaded it with parts missing while another one did at least as well,
    /// or `scene-blank` for an engine that loaded it and drew one flat colour.
    public var code: String
    public var error: String

    public init(engine: String, code: String, error: String) {
        self.engine = engine
        self.code = code
        self.error = error
    }

    public init(engine: String, failure: Failure) {
        self.init(engine: engine, code: failure.code.rawValue, error: failure.message)
    }
}

/// What a load left out: the measure by which two engines are compared for one scene.
public struct SceneDefects: Codable, Equatable, Sendable {
    public var issues: Int
    public var unresolved: Int

    public init(issues: Int, unresolved: Int) {
        self.issues = issues
        self.unresolved = unresolved
    }

    public var isEmpty: Bool { issues == 0 && unresolved == 0 }

    /// True when this load has fewer defects than `other`: issues first, then unresolved files.
    /// Equal counts are not fewer, so the earlier engine wins a tie.
    public func isFewer(than other: SceneDefects) -> Bool {
        issues != other.issues ? issues < other.issues : unresolved < other.unresolved
    }

    public var description: String {
        "\(issues) issue\(issues == 1 ? "" : "s") and \(unresolved) unresolved file\(unresolved == 1 ? "" : "s")"
    }
}

/// The remembered result of comparing engines for one scene (docs/02-architecture.md, "Scene
/// engines": a load that succeeds with defects is compared with the next engine once).
public struct SceneEngineOutcome: Codable, Equatable, Sendable {
    /// The engine that was kept.
    public var engine: String
    /// What the other engine reported, for `renderer.scene.tried`.
    public var others: [SceneEngineAttempt]
    /// Modification time of the item's scene file when the comparison was made (seconds since
    /// 1970). A scene file that changed is compared again.
    public var sceneModified: Double
    /// When the comparison was made (seconds since 1970).
    public var decided: Double
    /// Increment 5: what the picture check found for the engine that was kept, when engines
    /// were compared by their pictures (`ok`: this engine draws and another one drew nothing;
    /// `blank`: no engine draws the scene). Absent when only load reports were compared; a
    /// blank picture then still leads to the other engine once.
    public var picture: String?
    /// Review of increment 5: which host executables the engines had when this was found, by
    /// engine name (`SceneEngines.hostIdentity`: size and modification time of the file). What
    /// one build of an engine did with a scene says nothing about the next build, so an outcome
    /// is used only while every engine of the order still has the same host; an outcome without
    /// this member (written by an agent before 0.5.0) is never used.
    public var hosts: [String: String]?

    public init(engine: String, others: [SceneEngineAttempt], sceneModified: Double, decided: Double, picture: String? = nil,
                hosts: [String: String]? = nil) {
        self.engine = engine
        self.others = others
        self.sceneModified = sceneModified
        self.decided = decided
        self.picture = picture
        self.hosts = hosts
    }
}

/// Which engines a scene is tried with, in order, and what is already known.
public struct ScenePlan: Equatable, Sendable {
    /// What the `set` asked for: `auto` or an engine name. Saved with the wallpaper.
    public var request: String
    /// The engines to try, in order, each with its host executable. Never empty.
    public var candidates: [SceneSetup]
    /// Engines that come before a candidate in the order of preference and have no host
    /// executable: they are not tried, and `tried` says so.
    public var unavailable: [SceneEngineAttempt]
    /// The remembered comparison for this item, when there is one that still applies: its engine
    /// is the first candidate then, and nothing is compared again.
    public var remembered: SceneEngineOutcome?
    /// Modification time of the item's scene file, for a comparison that is made now.
    public var sceneModified: Double
    /// The host executable of every engine of the order that has one, by engine name
    /// (`SceneEngines.hostIdentity`), for a comparison that is made now: it is remembered with
    /// the outcome, and an outcome found with other hosts is not used.
    public var hosts: [String: String]

    public init(request: String, candidates: [SceneSetup], unavailable: [SceneEngineAttempt] = [],
                remembered: SceneEngineOutcome? = nil, sceneModified: Double = 0, hosts: [String: String] = [:]) {
        self.request = request
        self.candidates = candidates
        self.unavailable = unavailable
        self.remembered = remembered
        self.sceneModified = sceneModified
        self.hosts = hosts
    }

    /// A plan with one engine and no fallback.
    public init(setup: SceneSetup) {
        self.init(request: setup.engine, candidates: [setup])
    }

    public var isAutomatic: Bool { request == SceneEngines.automatic }

    /// The same plan with `engine` first (a rebuild starts with the engine that was showing the
    /// scene) and without the engines in `excluded` (the engine that kept failing, when the
    /// next one gets its one try). Nil when nothing would be left.
    public func reordered(preferring engine: String?, excluding excluded: Set<String> = []) -> ScenePlan? {
        var list = candidates.filter { !excluded.contains($0.engine) }
        guard !list.isEmpty else { return nil }
        if let engine, let index = list.firstIndex(where: { $0.engine == engine }), index > 0 {
            list.insert(list.remove(at: index), at: 0)
        }
        var plan = self
        plan.candidates = list
        // A plan that was reordered by hand does not follow a remembered comparison any more.
        if engine != nil || !excluded.isEmpty { plan.remembered = remembered.flatMap { $0.engine == list[0].engine ? $0 : nil } }
        return plan
    }
}

/// The one registry of scene engines. Nothing outside it names an engine: the renderer, the
/// status and the paths all work from an entry of this list.
public enum SceneEngines {
    /// Every engine the agent knows, in the default order of preference. This one line is the
    /// default order; `DRIFTGLASS_SCENE_ENGINE_ORDER` overrides it.
    ///
    /// `wm` first (2026-11-18): on the synthetic scenes it needs a quarter of the memory of
    /// `mirage` and its engine covers more of the format. Both facts come from scenes written
    /// for the tests; the order is to be decided again when real scenes can be compared.
    public static let all: [SceneEngineEntry] = [SceneEngineEntry(name: "wm", budgetOption: "--footprint-budget"), SceneEngineEntry(name: "mirage")]

    /// What a `set` says when it leaves the choice to the agent.
    public static let automatic = "auto"
    /// Names exactly one engine, without fallback (`DRIFTGLASS_SCENE_ENGINE`).
    public static let engineVariable = "DRIFTGLASS_SCENE_ENGINE"
    /// The order of preference, names separated by commas, instead of the order of `all`
    /// (`DRIFTGLASS_SCENE_ENGINE_ORDER`). An engine that is not named is not used under `auto`.
    public static let orderVariable = "DRIFTGLASS_SCENE_ENGINE_ORDER"
    /// Names the Wallpaper Engine assets folder instead of `<run-time directory>/library/base/assets`.
    public static let assetsVariable = "DRIFTGLASS_ASSETS"
    /// The hold threshold in seconds, when `--scene-idle` is not given.
    public static let idleVariable = "DRIFTGLASS_SCENE_IDLE_SECONDS"
    /// Most memory a scene host may use, in megabytes, instead of the default.
    public static let memoryVariable = "DRIFTGLASS_SCENE_MEMORY_MB"
    /// Test hook: extra arguments for every scene host, separated by spaces.
    public static let testArgumentsVariable = "DRIFTGLASS_TEST_SCENEHOST_ARGS"

    /// A scene host costs 120 to 480 MB and more on a Mac with 8 GB, and a wallpaper that nobody
    /// can see needs none: after this many seconds of a hold without a picture the host is ended.
    public static let defaultIdleSeconds: TimeInterval = 20
    /// The shortest threshold that is accepted (a host that is ended and started in a tight loop
    /// would cost more than one that stays).
    public static let minimumIdleSeconds: TimeInterval = 0.5
    /// The longest threshold that is accepted: one day. (There is no value for "never": a host
    /// that is never ended is what the memory rule for scenes forbids, and a number of seconds
    /// beyond about 1.8e10 cannot be turned into a timer at all.)
    public static let maximumIdleSeconds: TimeInterval = 86_400

    /// A scene host above this physical footprint is killed: 1536 MB. A scene script can
    /// allocate without end (one grew a host to 25 GB in 28 s on this 8 GB Mac before the kernel
    /// chose a process to kill); the largest synthetic scene needs under 500 MB.
    public static let defaultMemoryLimitBytes: UInt64 = 1536 * 1_048_576
    /// The limits a value of `DRIFTGLASS_SCENE_MEMORY_MB` must keep.
    public static let memoryLimitRangeMB = 64...65_536

    /// True when the text is a hold threshold that is accepted.
    public static func isAcceptableIdle(_ seconds: TimeInterval) -> Bool {
        seconds.isFinite && seconds >= minimumIdleSeconds && seconds <= maximumIdleSeconds
    }

    /// The text for a threshold that is not accepted; `name` is the option or the variable.
    static func idleRefusal(_ name: String, _ text: String) -> UsageError {
        UsageError("\(name) needs a number of seconds from \(minimumIdleSeconds) to \(Int(maximumIdleSeconds)) (one day), not \"\(text)\"")
    }

    public static func entry(named name: String) -> SceneEngineEntry? {
        all.first { $0.name == name.lowercased() }
    }

    private static var registered: String { all.map(\.name).joined(separator: ", ") }

    /// The order of preference in force: the one engine named by `DRIFTGLASS_SCENE_ENGINE`
    /// (no fallback then), else the list in `DRIFTGLASS_SCENE_ENGINE_ORDER`, else `all`.
    public static func order(environment: [String: String]) -> Result<[SceneEngineEntry], Failure> {
        if let wanted = environment[engineVariable], !wanted.isEmpty {
            guard let entry = entry(named: wanted) else {
                return .failure(Failure(.sceneHostMissing, "\(engineVariable) names the scene engine \"\(wanted)\", which is not registered "
                    + "(registered: \(registered))"))
            }
            return .success([entry])
        }
        if let text = environment[orderVariable], !text.isEmpty {
            var entries: [SceneEngineEntry] = []
            for name in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
                guard let entry = entry(named: name) else {
                    return .failure(Failure(.sceneHostMissing, "\(orderVariable) names the scene engine \"\(name)\", which is not registered "
                        + "(registered: \(registered))"))
                }
                if !entries.contains(entry) { entries.append(entry) }
            }
            guard !entries.isEmpty else {
                return .failure(Failure(.sceneHostMissing, "\(orderVariable) names no scene engine (registered: \(registered))"))
            }
            return .success(entries)
        }
        guard !all.isEmpty else { return .failure(Failure(.sceneHostMissing, "no scene engine is registered")) }
        return .success(all)
    }

    /// What is wrong with the two variables that choose engines, or nil. Checked at the start of
    /// the agent, so that a misspelled name is a usage error and not a scene that never shows.
    public static func orderProblem(environment: [String: String]) -> UsageError? {
        if case .failure(let failure) = order(environment: environment) { return UsageError(failure.message) }
        return nil
    }

    /// The first engine of the order (what a `set` with `auto` tries first).
    public static func choose(environment: [String: String]) -> Result<SceneEngineEntry, Failure> {
        order(environment: environment).map { $0[0] }
    }

    /// `state.sceneEngines`: the engines of the order in force, each with whether its host
    /// executable was found and where. Empty when the order itself is unusable.
    public static func states(environment: [String: String], agentExecutable: URL?, hostsDirectory: URL,
                              fileManager: FileManager = .default) -> [SceneEngineState] {
        guard case .success(let entries) = order(environment: environment) else { return [] }
        return entries.map { entry in
            switch locateHost(entry, environment: environment, agentExecutable: agentExecutable,
                              hostsDirectory: hostsDirectory, fileManager: fileManager) {
            case .success(let url): return SceneEngineState(name: entry.name, available: true, path: url.path)
            case .failure: return SceneEngineState(name: entry.name, available: false)
            }
        }
    }

    /// The engines a `set` uses, in order: for a name, that engine alone (it must be registered);
    /// for `auto`, the order in force.
    public static func entries(for request: String, environment: [String: String]) -> Result<[SceneEngineEntry], Failure> {
        if request == automatic { return order(environment: environment) }
        guard let entry = entry(named: request) else {
            return .failure(Failure(.sceneHostMissing, "the scene engine \"\(request)\" is not registered (registered: \(registered); "
                + "\"\(automatic)\" leaves the choice to the agent)"))
        }
        return .success([entry])
    }

    /// The modification time of the file a scene item is read from (`scene.pkg`, or the loose
    /// scene file), as seconds since 1970; 0 when it cannot be read.
    /// What tells one build of a host executable from another without starting it: the size
    /// and the modification time of the file behind the path (links followed). "missing" when
    /// it cannot be read. Remembered with an outcome (`SceneEngineOutcome.hosts`): a host that
    /// was replaced, by an update of the application or by a build, is another engine as far
    /// as remembered comparisons go.
    public static func hostIdentity(_ executable: URL, fileManager: FileManager = .default) -> String {
        let path = executable.resolvingSymlinksInPath().path
        guard let attributes = try? fileManager.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return "missing" }
        return "\(size) bytes, modified \(String(format: "%.3f", modified))"
    }

    public static func sceneModified(payload: URL, fileManager: FileManager = .default) -> Double {
        let date = (try? fileManager.attributesOfItem(atPath: payload.path))?[.modificationDate] as? Date
        return date?.timeIntervalSince1970 ?? 0
    }

    /// Finds the host executable of an engine: the path in `DRIFTGLASS_SCENEHOST_<NAME>`, else
    /// `driftglass-scenehost-<name>` next to the agent executable (inside the app bundle that is
    /// `Contents/Helpers/`), else the same name in `<run-time directory>/hosts/`.
    public static func locateHost(_ entry: SceneEngineEntry, environment: [String: String], agentExecutable: URL?,
                                  hostsDirectory: URL, fileManager: FileManager = .default) -> Result<URL, Failure> {
        if let override = environment[entry.environmentVariable], !override.isEmpty {
            guard override.hasPrefix("/"), fileManager.isExecutableFile(atPath: override), !isDirectory(override, fileManager) else {
                return .failure(Failure(.sceneHostMissing, "\(entry.environmentVariable) names \(override), which is not an executable file; "
                    + "no host for the scene engine \"\(entry.name)\""))
            }
            return .success(URL(fileURLWithPath: override))
        }
        var candidates: [URL] = []
        if let agentExecutable {
            candidates.append(agentExecutable.resolvingSymlinksInPath().deletingLastPathComponent()
                .appendingPathComponent(entry.executableName))
        }
        candidates.append(hostsDirectory.appendingPathComponent(entry.executableName))
        for candidate in candidates
        where fileManager.isExecutableFile(atPath: candidate.path) && !isDirectory(candidate.path, fileManager) {
            return .success(candidate)
        }
        return .failure(Failure(.sceneHostMissing, "the host of the scene engine \"\(entry.name)\" was not found (looked for "
            + candidates.map(\.path).joined(separator: " and ") + "; \(entry.environmentVariable) can name it)"))
    }

    /// The Wallpaper Engine assets folder: `DRIFTGLASS_ASSETS`, else `library/base/assets` of the
    /// run-time directory. A scene is not started without it.
    public static func locateAssets(environment: [String: String], libraryAssets: URL,
                                    fileManager: FileManager = .default) -> Result<URL, Failure> {
        if let override = environment[assetsVariable], !override.isEmpty {
            guard override.hasPrefix("/"), isDirectory(override, fileManager) else {
                return .failure(Failure(.assetsMissing, "the Wallpaper Engine base files are not available: \(assetsVariable) names "
                    + "\(override), which is not a folder"))
            }
            return .success(URL(fileURLWithPath: override, isDirectory: true))
        }
        guard isDirectory(libraryAssets.path, fileManager) else {
            return .failure(Failure(.assetsMissing, "the Wallpaper Engine base files are not in the library yet: a scene needs the "
                + "assets folder of Wallpaper Engine, and \(libraryAssets.path) does not exist (import the base installation first)"))
        }
        return .success(libraryAssets)
    }

    /// The hold threshold: the option, else the environment variable, else the default. A value
    /// that is not a number from `minimumIdleSeconds` to `maximumIdleSeconds` is refused with the
    /// reason.
    public static func idleSeconds(option: TimeInterval?, environment: [String: String]) -> Result<TimeInterval, UsageError> {
        if let option {
            guard isAcceptableIdle(option) else { return .failure(idleRefusal("--scene-idle", "\(option)")) }
            return .success(option)
        }
        guard let text = environment[idleVariable], !text.isEmpty else { return .success(defaultIdleSeconds) }
        guard let seconds = TimeInterval(text), isAcceptableIdle(seconds) else {
            return .failure(idleRefusal(idleVariable, text))
        }
        return .success(seconds)
    }

    /// The memory limit of a scene host in bytes: `DRIFTGLASS_SCENE_MEMORY_MB` megabytes, else
    /// the default. A value that is not a whole number within `memoryLimitRangeMB` is refused.
    public static func memoryLimitBytes(environment: [String: String]) -> Result<UInt64, UsageError> {
        guard let text = environment[memoryVariable], !text.isEmpty else { return .success(defaultMemoryLimitBytes) }
        guard let megabytes = Int(text), memoryLimitRangeMB.contains(megabytes) else {
            return .failure(UsageError("\(memoryVariable) needs a whole number of megabytes from \(memoryLimitRangeMB.lowerBound) to "
                + "\(memoryLimitRangeMB.upperBound), not \"\(text)\""))
        }
        return .success(UInt64(megabytes) * 1_048_576)
    }

    /// True when a `set` of a scene would find a host to start: at least one engine of the order
    /// in force has its executable where `locateHost` looks. (The Wallpaper Engine base files
    /// are a separate matter, reported per request as `assets-missing`.)
    public static func hostAvailable(environment: [String: String], agentExecutable: URL?, hostsDirectory: URL,
                                     fileManager: FileManager = .default) -> Bool {
        states(environment: environment, agentExecutable: agentExecutable, hostsDirectory: hostsDirectory,
               fileManager: fileManager).contains { $0.available }
    }

    /// The extra host arguments of the test hook: `DRIFTGLASS_TEST_SCENEHOST_ARGS` for every
    /// host, then `DRIFTGLASS_TEST_SCENEHOST_ARGS_<ENGINE>` for the hosts of one engine.
    public static func testArguments(environment: [String: String], engine: SceneEngineEntry? = nil) -> [String] {
        var arguments = (environment[testArgumentsVariable] ?? "").split(separator: " ").map(String.init)
        if let engine {
            let name = engine.environmentVariable.replacingOccurrences(of: "DRIFTGLASS_SCENEHOST_", with: testArgumentsVariable + "_")
            arguments += (environment[name] ?? "").split(separator: " ").map(String.init)
        }
        return arguments
    }

    private static func isDirectory(_ path: String, _ fileManager: FileManager) -> Bool {
        var directory: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
}

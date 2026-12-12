import Darwin
import Foundation
import LibraryKit

/// Where the application keeps its files: `~/Library/Application Support/Driftglass/`, the same
/// folder the agent uses for its socket and state. `DRIFTGLASS_RUNTIME_DIR` moves all of it (tests,
/// the self-test, experiments), exactly as it does for the agent, and with it the folder the
/// "start at login" copy goes to: a run with a moved folder never writes into the real
/// `~/Library/LaunchAgents` unless `DRIFTGLASS_LOGIN_AGENTS_DIR` names that folder explicitly.
public struct AppPaths: Equatable, Sendable {
    public let supportDirectory: URL
    /// True when the folder was named by the environment and is therefore not the real one.
    public let isOverridden: Bool
    /// Where a "start at login" job description goes: `~/Library/LaunchAgents` for the real folder,
    /// `<run-time dir>/LaunchAgents` when `DRIFTGLASS_RUNTIME_DIR` moved it, or the folder named by
    /// `DRIFTGLASS_LOGIN_AGENTS_DIR`.
    public let loginAgentsDirectory: URL

    public static let runtimeVariable = "DRIFTGLASS_RUNTIME_DIR"
    public static let loginAgentsVariable = "DRIFTGLASS_LOGIN_AGENTS_DIR"

    public init(supportDirectory: URL, isOverridden: Bool, loginAgentsDirectory: URL) {
        self.supportDirectory = supportDirectory
        self.isOverridden = isOverridden
        self.loginAgentsDirectory = loginAgentsDirectory
    }

    /// The folder launchd reads at login: `~/Library/LaunchAgents`.
    public static func realLoginAgentsDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AppPaths {
        var named: URL?
        if let override = environment[loginAgentsVariable], override.hasPrefix("/") {
            named = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        if let override = environment[runtimeVariable], override.hasPrefix("/") {
            let support = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
            return AppPaths(supportDirectory: support, isOverridden: true,
                            loginAgentsDirectory: named ?? support.appendingPathComponent("LaunchAgents", isDirectory: true))
        }
        let directory = home.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Driftglass", isDirectory: true)
        return AppPaths(supportDirectory: directory, isOverridden: false,
                        loginAgentsDirectory: named ?? realLoginAgentsDirectory(home: home))
    }

    /// The agent's control socket.
    public var socket: URL { supportDirectory.appendingPathComponent("agent.sock") }
    /// How the application was started, one block per start.
    public var launchLog: URL { supportDirectory.appendingPathComponent("launch.log") }
    /// Held with `flock` while the application runs (one instance per folder).
    public var instanceLock: URL { supportDirectory.appendingPathComponent("app.lock") }
    /// Standard output and error of the agent when launchd runs it.
    public var agentJobLog: URL { supportDirectory.appendingPathComponent("agent-launchd.log") }
    public var jobDirectory: URL { supportDirectory.appendingPathComponent("launchd", isDirectory: true) }
    public func jobDescription(label: String) -> URL { jobDirectory.appendingPathComponent(label + ".plist") }
    public func loginJobDescription(label: String) -> URL { loginAgentsDirectory.appendingPathComponent(label + ".plist") }

    /// The library of LibraryKit: the database, the imported items, the base installation.
    /// Tests and the self-test get a temporary one with the moved folder.
    public var libraryRoot: URL { supportDirectory.appendingPathComponent("library", isDirectory: true) }

    /// What the window remembers between runs besides the library (`WindowState`).
    public var windowState: URL { supportDirectory.appendingPathComponent("window-state.json") }
    /// The row helper's backups of Steam's application cache and its record of what it added
    /// (`driftglass-steamrow`, LibraryKit's `SteamRowGate`).
    public var steamBackupDirectory: URL { supportDirectory.appendingPathComponent("steam-backup", isDirectory: true) }
    /// Valve's SteamCMD with the owner's cached login: the coordinator's tool, never run by the
    /// application; «Удалить…» names it and takes it with the folder.
    public var steamCMDDirectory: URL { supportDirectory.appendingPathComponent("steamcmd", isDirectory: true) }
    /// 1.1.1: the keeper's files (LibraryKit's `SteamRowSettings`, `SteamRowLog`, `SteamRowService`,
    /// `SteamRowWatch`): its two settings (the window writes them), its log (rotated to
    /// `steamrow.log.1`), launchd's output of its job, and its one-keeper lock. Its job description
    /// lies in `launchd/` with the agent's.
    public var steamRowSettings: URL { SteamRowSettings.file(in: supportDirectory) }
    public var steamRowLog: URL { supportDirectory.appendingPathComponent(SteamRowLog.fileName) }
    public var steamRowJobLog: URL { supportDirectory.appendingPathComponent(SteamRowService.launchdLogName) }
    public var steamRowWatchLock: URL { supportDirectory.appendingPathComponent(SteamRowWatch.instanceLockName) }

    // What the agent keeps in the same folder (its README, "Run-time directory"). Named here once,
    // so that «Удалить Driftglass…» says what each file is without spelling a path twice.
    /// Held with `flock` while the agent runs.
    public var agentLock: URL { supportDirectory.appendingPathComponent("agent.lock") }
    /// Increment 11, round 2 (capability `catalogue`): what the agent's menu offers under
    /// «Недавние обои» and «Сохраненные списки воспроизведения». The window writes it (0600).
    public var agentCatalogue: URL { supportDirectory.appendingPathComponent("agent-catalog.json") }
    /// The agent's own log (rotated to `agent.log.1`).
    public var agentLog: URL { supportDirectory.appendingPathComponent("agent.log") }
    /// The last wallpaper per display, the rules, the screensaver.
    public var agentState: URL { supportDirectory.appendingPathComponent("agent-state.json") }
    /// Which runs of the agent ended how (the restore guard).
    public var agentRuns: URL { supportDirectory.appendingPathComponent("agent-runs.json") }
    /// Remuxed media, scene-engine caches, the web rule list and the index of web data stores.
    public var cacheDirectory: URL { supportDirectory.appendingPathComponent("cache", isDirectory: true) }
    /// 1.1.0: the Workshop's pages and pictures on disk (`<support>/cache/workshop`, LibraryKit's
    /// `WorkshopDiskCache` keeps them in its `v1` folder; public Steam data only, 240 MiB at most).
    public var workshopCacheDirectory: URL { cacheDirectory.appendingPathComponent("workshop", isDirectory: true) }
    /// Which persistent web data stores this folder's agent created (item key to identifier). The
    /// stores themselves are where WebKit keeps them, outside this folder; the agent removes them
    /// (`driftglass-agent --remove-web-data`).
    public var webStoreIndex: URL {
        cacheDirectory.appendingPathComponent("web", isDirectory: true).appendingPathComponent("stores.json")
    }
    /// What the scripts of scenes keep between runs (`storage/scene/<item key>/`).
    public var storageDirectory: URL { supportDirectory.appendingPathComponent("storage", isDirectory: true) }
    /// The audio ring and the helper's files (increment 6).
    public var audioDirectory: URL { supportDirectory.appendingPathComponent("audio", isDirectory: true) }
    /// Scene hosts put there for the agent when they are not next to its program (the agent's
    /// `RuntimePaths.sceneHosts`).
    public var sceneHostsDirectory: URL { supportDirectory.appendingPathComponent("hosts", isDirectory: true) }

    public struct PrepareError: Error, Equatable, Sendable, CustomStringConvertible {
        public let description: String
    }

    /// Makes sure the folder exists. A folder this call creates is owner-only (mode 0700), which is
    /// what the agent requires of its run-time directory. An existing folder is left as it is.
    public func prepare() throws {
        let parent = supportDirectory.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            throw PrepareError(description: Text.cannotCreateFolder(parent.path, error.localizedDescription))
        }
        if mkdir(supportDirectory.path, 0o700) == 0 { return }
        let code = errno
        var isDirectory: ObjCBool = false
        if code == EEXIST, FileManager.default.fileExists(atPath: supportDirectory.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return
        }
        throw PrepareError(description: Text.cannotCreateFolder(supportDirectory.path, String(cString: strerror(code))))
    }
}

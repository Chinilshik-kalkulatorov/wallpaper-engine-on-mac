import Foundation

/// Where the agent keeps its run-time files: `~/Library/Application Support/Driftglass/`.
public struct RuntimePaths: Equatable, Sendable {
    public let directory: URL
    /// True for the application's own folder in Application Support, false for a directory named
    /// with `--runtime-dir` or `DRIFTGLASS_RUNTIME_DIR`. Only the application's own folder may have
    /// its permissions changed by the agent.
    public let isDefaultLocation: Bool

    public init(directory: URL, isDefaultLocation: Bool = false) {
        self.directory = directory
        self.isDefaultLocation = isDefaultLocation
    }

    public struct PrepareError: Error, Equatable, Sendable, CustomStringConvertible {
        public let description: String
    }

    /// Environment variable that moves the whole run-time directory (tests, experiments).
    public static let overrideVariable = "DRIFTGLASS_RUNTIME_DIR"

    /// The run-time directory: `DRIFTGLASS_RUNTIME_DIR` when it names an absolute path, otherwise
    /// the application's own folder.
    ///
    /// Only a process in whose environment `DRIFTGLASS_RUNTIME_DIR` is not set at all gets
    /// `isDefaultLocation` true: the audio interlock rests on it (only the owner's own agent may
    /// start the audio helper). A value that is set but not absolute (empty, relative) still
    /// points at the application's folder, so that `driftglassctl` finds the owner's agent, but it
    /// never counts as the default; the agent refuses to start with it (`overrideProblem`).
    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> RuntimePaths {
        if let override = environment[overrideVariable], override.hasPrefix("/") {
            return RuntimePaths(directory: URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL)
        }
        let directory = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Driftglass", isDirectory: true)
        return RuntimePaths(directory: directory, isDefaultLocation: environment[overrideVariable] == nil)
    }

    /// Why `DRIFTGLASS_RUNTIME_DIR` cannot be used by an agent, or nil: it is set but does not
    /// name an absolute path (an empty or relative value is a mistake of a script or a test, and
    /// must not quietly make that agent the owner's own).
    public static func overrideProblem(environment: [String: String]) -> String? {
        guard let value = environment[overrideVariable], !value.hasPrefix("/") else { return nil }
        return "\(overrideVariable) is set to \"\(value)\", which is not an absolute path. Name an absolute directory, "
            + "or leave the variable out to use the application's own folder"
    }

    /// The control socket (JSON lines).
    public var socket: URL { directory.appendingPathComponent("agent.sock") }
    /// Held with `flock` for the lifetime of the one running agent.
    public var lock: URL { directory.appendingPathComponent("agent.lock") }
    public var log: URL { directory.appendingPathComponent("agent.log") }
    /// The last wallpaper per display, restored at start.
    public var state: URL { directory.appendingPathComponent("agent-state.json") }
    /// Remuxed copies of media AVFoundation cannot open directly.
    public var remuxCache: URL {
        directory.appendingPathComponent("cache", isDirectory: true).appendingPathComponent("remux", isDirectory: true)
    }

    /// Everything the agent keeps for web wallpapers besides WebKit's own stores.
    public var webCache: URL {
        directory.appendingPathComponent("cache", isDirectory: true).appendingPathComponent("web", isDirectory: true)
    }
    /// The compiled content rule list that blocks network loads.
    public var webRules: URL { webCache.appendingPathComponent("rules", isDirectory: true) }
    /// Which persistent web data stores this run-time directory has created (item key to identifier).
    public var webStoreIndex: URL { webCache.appendingPathComponent("stores.json") }
    /// Imported items by their key (written by the library; the agent only reads it).
    public var libraryItems: URL {
        directory.appendingPathComponent("library", isDirectory: true).appendingPathComponent("items", isDirectory: true)
    }

    /// Which runs of the agent ended how (`RunHistory`, the restore guard).
    public var runs: URL { directory.appendingPathComponent("agent-runs.json") }
    /// The Wallpaper Engine assets folder, where LibraryKit puts it (`library/base/assets`).
    public var baseAssets: URL {
        directory.appendingPathComponent("library", isDirectory: true)
            .appendingPathComponent("base", isDirectory: true).appendingPathComponent("assets", isDirectory: true)
    }
    /// Scene hosts that are not next to the agent executable.
    public var sceneHosts: URL { directory.appendingPathComponent("hosts", isDirectory: true) }
    /// The cache of one scene engine (compiled shaders and the like): `cache/scenehost/<engine>/`.
    public func sceneCache(engine: String) -> URL {
        directory.appendingPathComponent("cache", isDirectory: true)
            .appendingPathComponent("scenehost", isDirectory: true).appendingPathComponent(engine, isDirectory: true)
    }
    /// What the scripts of one scene keep between runs: `storage/scene/<item key>/`.
    public func sceneStorage(itemKey: String) -> URL {
        directory.appendingPathComponent("storage", isDirectory: true)
            .appendingPathComponent("scene", isDirectory: true).appendingPathComponent(itemKey, isDirectory: true)
    }

    /// Makes sure the run-time directory exists and is owner-only.
    ///
    /// A directory the agent creates gets mode 0700. An existing one must be a directory of this
    /// user without any access for others. If it is not, the agent tightens it only when it is the
    /// application's own folder; a directory named by an option or the environment (which may be a
    /// shared folder, or the home directory) is never changed: the agent refuses it instead.
    public func prepare(fileManager: FileManager = .default) throws {
        let path = directory.path
        do {
            try fileManager.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw PrepareError(description: "cannot create \(directory.deletingLastPathComponent().path): \(error.localizedDescription)")
        }
        if mkdir(path, 0o700) == 0 {
            // mkdir honours the umask, which can only take bits away; no group or other bits were asked for.
            return
        }
        let code = errno
        guard code == EEXIST else {
            throw PrepareError(description: "cannot create \(path): \(String(cString: strerror(code)))")
        }
        var info = stat()
        guard stat(path, &info) == 0 else {
            throw PrepareError(description: "cannot examine \(path): \(String(cString: strerror(errno)))")
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw PrepareError(description: "\(path) exists and is not a directory")
        }
        guard info.st_uid == getuid() else {
            throw PrepareError(description: "\(path) belongs to another user")
        }
        let mode = info.st_mode & 0o7777
        guard mode & 0o077 != 0 else { return }
        if isDefaultLocation {
            guard chmod(path, 0o700) == 0 else {
                throw PrepareError(description: "cannot make \(path) owner-only: \(String(cString: strerror(errno)))")
            }
            return
        }
        throw PrepareError(description: "\(path) is open to other users (mode \(String(mode, radix: 8))). "
            + "The agent keeps its socket, log and cache in an owner-only directory and does not change the "
            + "permissions of a directory it did not create: run `chmod 700` on it yourself, or name another directory")
    }
}

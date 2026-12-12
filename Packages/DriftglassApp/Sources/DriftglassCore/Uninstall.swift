import Darwin
import Foundation

// «Удалить Driftglass…» (increment 8 contract, "Removing it"). What goes: the agent and its launchd
// job (unloaded), the job's files (`launchd/` in the support folder and the "start at login" copy),
// the run-time files of the support folder (sockets, logs, state, caches, web storage, the audio
// ring and its files), the library only when its own switch is on, and the application, moved to
// the Trash (never emptied). What stays: every file of Steam, the system-audio permission in System
// Settings, the non-Steam shortcut in Steam.
//
// Every path comes from the application's own path objects (`AppPaths`, the job manager, the
// bundle the program runs from); none is spelled here. The support folder is walked through file
// descriptors that never follow a symbolic link (a link is removed itself, never what it points
// at) and never step onto another volume, so nothing outside the folder can be reached from it.

/// What one entry at the top of the support folder is.
public enum UninstallCategory: String, Sendable, CaseIterable, Equatable {
    /// `launchd/`: the job description and what the agent said about itself.
    case jobFiles
    case socketsAndLocks
    case logs
    case state
    /// `cache/`: remuxed media, scene-engine caches, the web rule list and the web store index.
    case caches
    /// `storage/`: what scene scripts keep between runs.
    case sceneStorage
    /// `audio/`: the audio ring and the helper's files.
    case audio
    /// `hosts/`: scene hosts put there for the agent.
    case sceneHosts
    /// Increment 11: the row helper's backups of Steam's application cache (`steam-backup…`) and
    /// Valve's SteamCMD with the owner's cached login (`steamcmd`, the coordinator's tool).
    case steam
    /// A name the application and the agent never give an entry: not Driftglass's. It is left
    /// where it is and named under «Останется» (so the folder itself stays too).
    case foreign
    /// `library/`: the copies of the wallpapers and their database. Only with its own switch.
    case library

    /// The kinds of run-time files, in the order in which the sheet names them.
    public static let shownOrder: [UninstallCategory] = [.socketsAndLocks, .logs, .state, .caches, .sceneStorage, .audio, .sceneHosts, .steam]
}

/// A file or folder that macOS or WebKit keeps for Driftglass outside the support folder (the
/// window's saved frame, caches, the data of web pages). The removal leaves it; the sheet names it.
public struct OutsideEntry: Sendable, Equatable {
    public let path: URL
    public let bytes: Int64

    public init(path: URL, bytes: Int64) {
        self.path = path
        self.bytes = bytes
    }
}

/// Whether a running agent holds `agent.lock` (an exclusive `flock`, the agent's single-instance
/// lock: the kernel drops it when the agent ends).
public enum AgentLockState: Sendable, Equatable {
    case free
    /// Held by another process; the process id the holder wrote into the file, when readable.
    case held(pid: Int32?)
}

/// One entry at the top of the support folder.
public struct SupportEntry: Sendable, Equatable {
    public let name: String
    public let category: UninstallCategory
    /// The sum of the sizes of the regular files in it (symbolic links are not followed).
    public let bytes: Int64
    public let isSymbolicLink: Bool

    public init(name: String, category: UninstallCategory, bytes: Int64, isSymbolicLink: Bool = false) {
        self.name = name
        self.category = category
        self.bytes = bytes
        self.isSymbolicLink = isSymbolicLink
    }
}

/// Paths the removal may use, and the refusals.
public enum UninstallGuard {
    /// The fewest levels below the root a support folder may lie at
    /// (`~/Library/Application Support/Driftglass` is five).
    public static let minimumLevels = 4

    /// Why this folder must not be emptied, or nil: it must be absolute and at least four levels
    /// below the root (`/a/b/c/d`), never the root, the home folder or a folder above it, and never
    /// a folder directly inside the home folder or directly inside `~/Library` (Documents,
    /// Desktop, Downloads, Library/Application Support, Library/Caches and the like).
    public static func problem(support: URL, home: URL) -> String? {
        let folder = support.standardizedFileURL
        let path = folder.path
        let homeFolder = home.standardizedFileURL
        let homePath = homeFolder.path
        // `pathComponents` of an absolute path begins with "/": the levels are the rest.
        let levels = folder.pathComponents.dropFirst().filter { $0 != "/" }.count
        guard folder.isFileURL, path.hasPrefix("/"), levels >= minimumLevels, !folder.lastPathComponent.isEmpty,
              path != homePath, !homePath.hasPrefix(path + "/") else {
            return Text.uninstallUnsafeFolder(path)
        }
        let parent = folder.deletingLastPathComponent().standardizedFileURL.path
        if parent == homePath || parent == homeFolder.appendingPathComponent("Library", isDirectory: true).standardizedFileURL.path {
            return Text.uninstallUnsafeFolder(path)
        }
        return nil
    }

    /// Why the support folder cannot be emptied as it is, or nil: it must be a real folder, not a
    /// symbolic link (to another disk, for example) nor a file. A folder that does not exist has
    /// nothing to remove and is no problem.
    public static func folderProblem(_ support: URL) -> String? {
        let path = support.standardizedFileURL.path
        var info = stat()
        guard lstat(path, &info) == 0 else {
            return errno == ENOENT ? nil : Text.uninstallFolderUnreadable(LaunchFactsCollector.mask(path, identity: .current))
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            return nil
        case S_IFLNK:
            let destination = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?"
            let resolved = URL(fileURLWithPath: destination, relativeTo: support.standardizedFileURL.deletingLastPathComponent()).standardizedFileURL.path
            return Text.uninstallFolderIsLink(LaunchFactsCollector.mask(path, identity: .current), LaunchFactsCollector.mask(resolved, identity: .current))
        default:
            return Text.uninstallFolderNotAFolder(LaunchFactsCollector.mask(path, identity: .current))
        }
    }

    /// The names whose presence shows that an agent of Driftglass has used a folder.
    static func markerNames(_ paths: AppPaths) -> [String] {
        [paths.jobDirectory, paths.agentLock, paths.socket, paths.agentState, paths.agentRuns].compactMap { childName($0, of: paths.supportDirectory) }
    }

    /// A folder moved with `DRIFTGLASS_RUNTIME_DIR` is emptied only when it shows that Driftglass
    /// used it: at least one of `launchd/`, `agent.lock`, `agent.sock`, `agent-state.json`,
    /// `agent-runs.json` is in it (`app.lock` and `launch.log` do not count: the window writes them
    /// into any folder it is started with). nil for the real folder and for a folder without entries.
    static func markerProblem(_ paths: AppPaths, entries: [SupportEntry]) -> String? {
        guard paths.isOverridden, !entries.isEmpty else { return nil }
        let markers = markerNames(paths)
        guard !entries.contains(where: { markers.contains($0.name) }) else { return nil }
        return Text.uninstallNoMarker(LaunchFactsCollector.mask(paths.supportDirectory.path, identity: .current), markers)
    }

    /// Whether another process holds the agent's lock file. The file is never created and never
    /// written; a missing file is free.
    public static func agentLockState(_ lock: URL) -> AgentLockState {
        // O_NONBLOCK: a FIFO in its place must not block the open.
        let descriptor = open(lock.standardizedFileURL.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .free }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return .free
        }
        guard errno == EWOULDBLOCK else { return .free }
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = pread(descriptor, &buffer, buffer.count, 0)
        let text = count > 0 ? String(decoding: buffer.prefix(count), as: UTF8.self) : ""
        return .held(pid: Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Where an application is that cannot be moved to the Trash from where it runs, or nil: a
    /// copy macOS runs from a temporary place of its own (App Translocation, which happens to an
    /// application opened straight from a disk image or the Downloads folder), or one on a volume
    /// that is read-only (the mounted disk image «Driftglass <version>»).
    public static func locationProblem(_ bundle: URL, readOnly: Bool) -> String? {
        let path = bundle.standardizedFileURL.path
        if path.contains("/AppTranslocation/") { return Text.uninstallTranslocated(LaunchFactsCollector.mask(path, identity: .current)) }
        if readOnly { return Text.uninstallReadOnlyVolume(LaunchFactsCollector.mask(path, identity: .current)) }
        return nil
    }

    /// True when the volume a path lies on is mounted read-only (`statfs`, `MNT_RDONLY`).
    @Sendable public static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        var info = statfs()
        guard statfs(url.standardizedFileURL.path, &info) == 0 else { return false }
        return info.f_flags & UInt32(MNT_RDONLY) != 0
    }

    /// The name of `url` when it is an entry directly inside `support` (one component, not `.` or
    /// `..`), nil otherwise.
    public static func childName(_ url: URL, of support: URL) -> String? {
        let child = url.standardizedFileURL
        let parent = support.standardizedFileURL
        guard child.deletingLastPathComponent().standardizedFileURL.pathComponents == parent.pathComponents else { return nil }
        let name = child.lastPathComponent
        return isPlainName(name) ? name : nil
    }

    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// The names the application gives the entries of its support folder, each checked to lie
    /// directly inside it; nil (and the path that does not) when one of them does not.
    static func knownNames(_ paths: AppPaths) -> Result<[UninstallCategory: [String]], UninstallFailure> {
        let support = paths.supportDirectory
        let named: [(UninstallCategory, [URL])] = [
            (.jobFiles, [paths.jobDirectory]),
            (.library, [paths.libraryRoot]),
            (.socketsAndLocks, [paths.socket, paths.agentLock, paths.instanceLock, paths.steamRowWatchLock]),
            (.logs, [paths.agentLog, paths.launchLog, paths.agentJobLog, paths.steamRowLog, paths.steamRowJobLog]),
            (.state, [paths.agentState, paths.agentRuns, paths.windowState, paths.steamRowSettings]),
            (.steam, [paths.steamBackupDirectory, paths.steamCMDDirectory]),
            (.caches, [paths.cacheDirectory]),
            (.sceneStorage, [paths.storageDirectory]),
            (.audio, [paths.audioDirectory]),
            (.sceneHosts, [paths.sceneHostsDirectory]),
        ]
        var names: [UninstallCategory: [String]] = [:]
        for (category, urls) in named {
            for url in urls {
                guard let name = childName(url, of: support) else { return .failure(UninstallFailure(Text.uninstallOutside(url.path))) }
                names[category, default: []].append(name)
            }
        }
        // With a moved folder the "start at login" folder is `<support>/LaunchAgents` (AppPaths):
        // the job's too. The real one, `~/Library/LaunchAgents`, is never inside the support folder.
        if let login = childName(paths.loginAgentsDirectory, of: support) { names[.jobFiles, default: []].append(login) }
        // The web store index is read from inside the cache folder.
        guard paths.webStoreIndex.standardizedFileURL.path.hasPrefix(paths.cacheDirectory.standardizedFileURL.path + "/") else {
            return .failure(UninstallFailure(Text.uninstallOutside(paths.webStoreIndex.path)))
        }
        return .success(names)
    }

    /// Which category an entry at the top of the support folder belongs to.
    static func category(of name: String, known: [UninstallCategory: [String]]) -> UninstallCategory {
        for category in [UninstallCategory.jobFiles, .library, .socketsAndLocks, .caches, .sceneStorage, .audio, .sceneHosts, .steam]
            where known[category]?.contains(name) == true {
            return category
        }
        // The backups made by hand before the helper existed are named after their day.
        if let backups = known[.steam]?.first, name.hasPrefix(backups + "-") { return .steam }
        // A log rotates once to `<name>.1`.
        if let logs = known[.logs], logs.contains(where: { name == $0 || name == $0 + ".1" }) { return .logs }
        // The agent writes its state through `.<name>.<pid>.tmp` files.
        if let states = known[.state], states.contains(where: { name == $0 || name.hasPrefix("." + $0 + ".") }) {
            return .state
        }
        // Anything else is not Driftglass's: it stays.
        return .foreign
    }

    /// Why this bundle must not be moved to the Trash, or nil: it must be a folder named `*.app`
    /// (not a symbolic link) whose Info.plist names the application's own identifier.
    public static func applicationProblem(_ bundle: URL, identifier: String) -> String? {
        let path = bundle.standardizedFileURL.path
        var info = stat()
        guard bundle.pathExtension == "app", lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            return Text.uninstallNotABundle(LaunchFactsCollector.mask(path, identity: .current))
        }
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let found = (NSDictionary(contentsOf: plist) as? [String: Any])?["CFBundleIdentifier"] as? String
        guard found == identifier else {
            return Text.uninstallForeignBundle(LaunchFactsCollector.mask(path, identity: .current), found ?? "")
        }
        return nil
    }
}

public struct UninstallFailure: LocalizedError, Sendable, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
    public var errorDescription: String? { description }
}

/// The support folder, read and emptied through file descriptors only: no symbolic link is ever
/// followed and no other volume is entered.
public enum SupportFolder {
    /// Opens a folder whose last component is a real directory (a symbolic link there is refused).
    static func open(_ url: URL) -> Int32 {
        Darwin.open(url.standardizedFileURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }

    /// The names in an open folder, `.` and `..` left out, sorted.
    static func names(_ folder: Int32) -> [String]? {
        let copy = dup(folder)
        guard copy >= 0, let directory = fdopendir(copy) else {
            if copy >= 0 { close(copy) }
            return nil
        }
        defer { closedir(directory) }
        rewinddir(directory)
        var names: [String] = []
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names.sorted()
    }

    /// The size of an entry: regular files summed, links not followed, other volumes not entered.
    static func size(of name: String, in folder: Int32, device: dev_t, depth: Int = 0) -> Int64 {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return 0 }
        switch info.st_mode & S_IFMT {
        case S_IFREG:
            return Int64(info.st_size)
        case S_IFDIR:
            guard info.st_dev == device, depth < 256 else { return 0 }
            let inner = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard inner >= 0 else { return 0 }
            defer { close(inner) }
            return (names(inner) ?? []).reduce(Int64(0)) { $0 + size(of: $1, in: inner, device: device, depth: depth + 1) }
        default:
            return 0
        }
    }

    /// The entries at the top of the folder with their categories and sizes; nil when the folder
    /// does not exist or cannot be opened as a real directory.
    static func entries(_ paths: AppPaths, known: [UninstallCategory: [String]]) -> [SupportEntry]? {
        let folder = open(paths.supportDirectory)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        var root = stat()
        guard fstat(folder, &root) == 0, let names = names(folder) else { return nil }
        return names.map { name in
            var info = stat()
            let isLink = fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFLNK
            return SupportEntry(name: name, category: UninstallGuard.category(of: name, known: known),
                                bytes: size(of: name, in: folder, device: root.st_dev), isSymbolicLink: isLink)
        }
    }

    public struct Removal: Sendable, Equatable {
        /// Every path that was removed (files, links and folders), deepest first.
        public var removed: [String] = []
        /// What could not be removed, with the reason.
        public var failed: [String: String] = [:]
    }

    /// Removes these entries at the top of the folder. Each name is one plain component; a
    /// directory is emptied through descriptors opened without following links, a symbolic link
    /// is unlinked itself, and a folder on another volume (a mount point) is refused.
    public static func remove(names: [String], from support: URL) -> Removal {
        var removal = Removal()
        let folder = open(support)
        guard folder >= 0 else {
            for name in names { removal.failed[name] = String(cString: strerror(errno)) }
            return removal
        }
        defer { close(folder) }
        var root = stat()
        guard fstat(folder, &root) == 0 else {
            for name in names { removal.failed[name] = String(cString: strerror(errno)) }
            return removal
        }
        let base = support.standardizedFileURL.path
        for name in names {
            guard UninstallGuard.isPlainName(name) else {
                removal.failed[name] = Text.uninstallBadName
                continue
            }
            do {
                try removeEntry(name, in: folder, device: root.st_dev, path: base + "/" + name, removal: &removal)
            } catch {
                removal.failed[error.path] = error.reason
            }
        }
        return removal
    }

    struct EntryFailure: Error {
        let path: String
        let reason: String
    }

    private static func removeEntry(_ name: String, in folder: Int32, device: dev_t, path: String, removal: inout Removal,
                                    depth: Int = 0) throws(EntryFailure) {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return }
            throw EntryFailure(path: path, reason: String(cString: strerror(errno)))
        }
        if info.st_mode & S_IFMT == S_IFDIR {
            guard info.st_dev == device else { throw EntryFailure(path: path, reason: Text.uninstallOtherVolume) }
            guard depth < 256 else { throw EntryFailure(path: path, reason: Text.uninstallTooDeep) }
            let inner = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard inner >= 0 else { throw EntryFailure(path: path, reason: String(cString: strerror(errno))) }
            defer { close(inner) }
            // The folder that was opened is the one that was looked at (nothing swapped in between).
            var opened = stat()
            guard fstat(inner, &opened) == 0, opened.st_ino == info.st_ino, opened.st_dev == info.st_dev else {
                throw EntryFailure(path: path, reason: Text.uninstallChanged)
            }
            for child in names(inner) ?? [] {
                try removeEntry(child, in: inner, device: device, path: path + "/" + child, removal: &removal, depth: depth + 1)
            }
            guard unlinkat(folder, name, AT_REMOVEDIR) == 0 else {
                throw EntryFailure(path: path, reason: String(cString: strerror(errno)))
            }
        } else {
            guard unlinkat(folder, name, 0) == 0 else {
                if errno == ENOENT { return }
                throw EntryFailure(path: path, reason: String(cString: strerror(errno)))
            }
        }
        removal.removed.append(path)
    }
}

/// What the sheet shows: measured before anything is removed.
public struct UninstallSurvey: Sendable, Equatable {
    public var supportDirectory: URL
    /// The support folder exists and was read.
    public var supportExists = false
    public var entries: [SupportEntry] = []
    public var jobLabel: String
    public var jobLoaded = false
    /// `launchd/` of the support folder, as a path for the sheet.
    public var jobDirectory: URL
    /// The "start at login" copy while it exists.
    public var loginCopy: URL?
    public var loginCopyBytes: Int64 = 0
    /// The library folder, as a path for the sheet.
    public var libraryRoot: URL
    /// How many web data stores the agent's index lists (they lie where WebKit keeps them,
    /// outside the support folder; the agent removes them itself).
    public var webStores = 0
    /// The application that goes to the Trash, with its size; nil when there is none.
    public var application: URL?
    public var applicationBytes: Int64 = 0
    /// Why no application is moved to the Trash (the program does not run from a bundle), or why
    /// the removal is refused (a bundle that is not Driftglass).
    public var applicationProblem: String?
    /// Why nothing can be removed (a layout that is not the application's own); nil normally.
    public var problem: String?
    /// What macOS and WebKit keep for Driftglass outside the support folder: it stays.
    public var outside: [OutsideEntry] = []
    /// Increment 11: what the row helper says about the Steam row (`status`, read only); nil
    /// without a helper or when it could not be read.
    public var row: SteamRowReport?
    /// The launch entry or the launcher of ours is in the Steam folder: «Удалить…» takes them back.
    public var rowGoes: Bool { row.map { $0.installed && ($0.patched || $0.launcher != .missing) } ?? false }
    /// 1.1.1: the keeper's service is managed by this application (the installed bundle): it goes
    /// first. `service` is its `status` (nil when that could not be read).
    public var serviceManaged = false
    public var service: SteamRowServiceReport?

    public func entries(_ category: UninstallCategory) -> [SupportEntry] { entries.filter { $0.category == category } }
    public func bytes(_ category: UninstallCategory) -> Int64 { entries(category).reduce(0) { $0 + $1.bytes } }
    /// The run-time files: the entries of the folder that are Driftglass's, but the job's files and the library.
    public var runtimeBytes: Int64 { UninstallCategory.shownOrder.reduce(0) { $0 + bytes($1) } }
    public var hasLibrary: Bool { !entries(.library).isEmpty }
    /// Entries that are not Driftglass's: they stay, and so does the folder.
    public var foreignEntries: [SupportEntry] { entries(.foreign) }

    /// The entries that go, by name: Driftglass's, the library only when it goes too.
    public func namesToRemove(includeLibrary: Bool) -> [String] {
        entries.filter { $0.category != .foreign && (includeLibrary || $0.category != .library) }.map(\.name)
    }

    /// The support folder itself goes too: nothing is left in it.
    public func folderGoes(includeLibrary: Bool) -> Bool {
        foreignEntries.isEmpty && (includeLibrary || !hasLibrary)
    }

    /// Reads the support folder, the job and the bundle. Nothing is changed.
    public static func make(_ target: UninstallTarget) -> UninstallSurvey {
        let paths = target.paths
        var survey = UninstallSurvey(supportDirectory: paths.supportDirectory, jobLabel: target.jobs.jobLabel,
                                     jobDirectory: paths.jobDirectory, libraryRoot: paths.libraryRoot)
        if let problem = UninstallGuard.problem(support: paths.supportDirectory, home: target.home)
            ?? UninstallGuard.folderProblem(paths.supportDirectory) {
            survey.problem = problem
            return survey
        }
        switch UninstallGuard.knownNames(paths) {
        case .failure(let failure):
            survey.problem = failure.description
            return survey
        case .success(let known):
            if let entries = SupportFolder.entries(paths, known: known) {
                survey.supportExists = true
                survey.entries = entries
            }
        }
        survey.problem = UninstallGuard.markerProblem(paths, entries: survey.entries)
        survey.jobLoaded = target.jobs.loaded() != nil
        let login = target.jobs.loginFile
        var info = stat()
        if lstat(login.path, &info) == 0 {
            survey.loginCopy = login
            survey.loginCopyBytes = info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_size) : 0
        }
        survey.webStores = webStoreCount(paths)
        survey.row = target.rowHelper?.run(.status).report
        if let service = target.rowService {
            survey.serviceManaged = true
            survey.service = service.run(.status).report
        }
        survey.outside = outsideEntries(home: target.home, identifier: target.applicationIdentifier)
        if let application = target.application {
            if let problem = UninstallGuard.applicationProblem(application, identifier: target.applicationIdentifier)
                ?? UninstallGuard.locationProblem(application, readOnly: target.volumeIsReadOnly(application)) {
                survey.applicationProblem = problem
                survey.problem = survey.problem ?? problem
            } else {
                survey.application = application
                survey.applicationBytes = size(of: application)
            }
        } else {
            survey.applicationProblem = Text.uninstallNoBundle
        }
        return survey
    }

    /// The size of a file or folder (links not followed, no other volume); 0 when it is not there.
    static func size(of url: URL) -> Int64 {
        let parent = SupportFolder.open(url.deletingLastPathComponent())
        guard parent >= 0 else { return 0 }
        defer { close(parent) }
        var root = stat()
        guard fstat(parent, &root) == 0 else { return 0 }
        return SupportFolder.size(of: url.lastPathComponent, in: parent, device: root.st_dev)
    }

    /// The places macOS and WebKit use for an application with this identifier and for the
    /// processes of Driftglass (the window is the process `Driftglass`, the agent `driftglass-agent`).
    public static func outsidePlaces(home: URL, identifier: String) -> [URL] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return [
            library.appendingPathComponent("Preferences/\(identifier).plist"),
            library.appendingPathComponent("Saved Application State/\(identifier).savedState", isDirectory: true),
            library.appendingPathComponent("Caches/\(identifier)", isDirectory: true),
            library.appendingPathComponent("Caches/Driftglass", isDirectory: true),
            library.appendingPathComponent("HTTPStorages/\(identifier)", isDirectory: true),
            library.appendingPathComponent("WebKit/\(identifier)", isDirectory: true),
            library.appendingPathComponent("WebKit/Driftglass", isDirectory: true),
            library.appendingPathComponent("WebKit/driftglass-agent", isDirectory: true),
        ]
    }

    /// Those of `outsidePlaces` that exist, with their sizes.
    static func outsideEntries(home: URL, identifier: String) -> [OutsideEntry] {
        outsidePlaces(home: home, identifier: identifier).compactMap { url in
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            return OutsideEntry(path: url, bytes: size(of: url))
        }
    }

    /// The number of stores the agent's index lists (`{"stores": {"<item key>": "<identifier>"}}`).
    static func webStoreCount(_ paths: AppPaths) -> Int {
        var info = stat()
        guard lstat(paths.webStoreIndex.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = FileManager.default.contents(atPath: paths.webStoreIndex.path),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let stores = object["stores"] as? [String: Any] else { return 0 }
        return stores.count
    }

    /// The parts the confirmation names, in the order they go.
    public func confirmationParts(includeLibrary: Bool) -> [String] {
        var parts: [String] = []
        parts.append(jobLoaded ? Text.uninstallPartAgent(jobLabel) : Text.uninstallPartJob(jobLabel))
        if loginCopy != nil { parts.append(Text.uninstallPartLoginCopy) }
        parts.append(Text.uninstallPartRuntime(Text.bytes(runtimeBytes + bytes(.jobFiles))))
        if webStores > 0 { parts.append(Text.uninstallPartWebStores(webStores)) }
        if includeLibrary, hasLibrary { parts.append(Text.uninstallPartLibrary(Text.bytes(bytes(.library)))) }
        if let application { parts.append(Text.uninstallPartApplication(LaunchFactsCollector.mask(application.path, identity: .current))) }
        return parts
    }
}

/// Everything the removal works on, from the application's own objects. The self-test and the
/// tests give it a throw-away folder, label and bundle, and a Trash of their own.
public struct UninstallTarget: Sendable {
    public var paths: AppPaths
    public var jobs: any AgentJobControlling
    public var transport: any AgentTransport
    /// The bundle the program runs from (it goes to the Trash); nil outside a bundle.
    public var application: URL?
    /// The identifier that bundle must carry (`local.driftglass.app`).
    public var applicationIdentifier: String
    /// Runs the agent's own remover of web storage (`driftglass-agent --remove-web-data`).
    public var runner: any CommandRunning
    /// Moves the bundle to the Trash and says where it went (`NSWorkspace.recycle` in the
    /// application; never emptied).
    public var trash: @Sendable (URL) async throws -> URL?
    /// The home folder: the support folder may never be it or above it.
    public var home: URL
    /// Seconds to wait for an agent and the audio helper to end.
    public var waitSeconds: Double
    /// Whether the volume a bundle lies on is read-only (a mounted disk image): such a bundle
    /// cannot go to the Trash, so the removal is refused before anything goes. Tests put a stand-in in.
    public var volumeIsReadOnly: @Sendable (URL) -> Bool
    /// Increment 11: the row helper next to the application (`driftglass-steamrow`), which takes
    /// the launch entry and the launcher back out of the Steam folder; nil outside a bundle.
    public var rowHelper: (any SteamRowHelping)?
    /// 1.1.1: the keeper's service (`driftglass-steamrow service remove`), removed before anything
    /// else goes, so that it cannot put the button back; nil when this build does not manage it.
    public var rowService: (any SteamRowServiceRunning)?

    public init(paths: AppPaths, jobs: any AgentJobControlling, transport: any AgentTransport, application: URL?,
                applicationIdentifier: String, runner: any CommandRunning, trash: @escaping @Sendable (URL) async throws -> URL?,
                home: URL = FileManager.default.homeDirectoryForCurrentUser, waitSeconds: Double = 10,
                volumeIsReadOnly: @escaping @Sendable (URL) -> Bool = UninstallGuard.isOnReadOnlyVolume) {
        self.paths = paths
        self.jobs = jobs
        self.transport = transport
        self.application = application
        self.applicationIdentifier = applicationIdentifier
        self.runner = runner
        self.trash = trash
        self.home = home
        self.waitSeconds = waitSeconds
        self.volumeIsReadOnly = volumeIsReadOnly
    }
}

/// What the removal did, step by step.
public struct UninstallReport: Sendable, Equatable {
    public var supportDirectory: URL
    /// Everything that was to go is gone and the application is in the Trash (or there was none).
    public var completed = false
    /// The step that stopped it; nothing after it was done.
    public var failure: String?
    /// What happened, in Russian, in order.
    public var lines: [String] = []
    /// The library was asked to go too.
    public var includedLibrary = false
    public var unloaded = false
    /// The job's files (the copy, the description, the facts).
    public var jobFilesRemoved: [URL] = []
    /// The agent's remover of web storage, as it was run and answered.
    public var webStorageCommand: [String]?
    public var webStorageResult: CommandResult?
    /// Every path the emptying of the support folder removed.
    public var removedPaths: [String] = []
    /// The names left at the top of the support folder (the library when it stays).
    public var keptNames: [String] = []
    public var supportFolderRemoved = false
    /// Where the application went.
    public var trashedApplication: URL?
    /// Entries of the support folder that were not Driftglass's and were left in it.
    public var foreignKept: [String] = []

    public init(supportDirectory: URL) {
        self.supportDirectory = supportDirectory
    }
}

public enum Uninstaller {
    /// Carries the removal out. Order: refusals first (a folder that is not ours or is a link, a
    /// bundle that is not ours or cannot go to the Trash from where it is), the job (unloaded and
    /// its files removed through `AgentJobManager.removeJob`), an agent that still answers is
    /// asked to quit, the audio helper is waited for, no process may hold the agent's lock any
    /// more, the agent's own remover of web storage (its last line must say that every store
    /// went), then the entries of the support folder that are Driftglass's (the library only when
    /// asked), the folder itself when it is empty, and last the bundle into the Trash. A step that
    /// fails stops everything after it, so the application is still there to try again.
    public static func perform(_ target: UninstallTarget, includeLibrary: Bool) async -> UninstallReport {
        let paths = target.paths
        let support = paths.supportDirectory
        var report = UninstallReport(supportDirectory: support)
        report.includedLibrary = includeLibrary
        func stop(_ text: String) -> UninstallReport {
            report.failure = text
            return report
        }
        if let problem = UninstallGuard.problem(support: support, home: target.home) ?? UninstallGuard.folderProblem(support) {
            return stop(problem)
        }
        let known: [UninstallCategory: [String]]
        switch UninstallGuard.knownNames(paths) {
        case .failure(let failure): return stop(failure.description)
        case .success(let names): known = names
        }
        if let problem = UninstallGuard.markerProblem(paths, entries: SupportFolder.entries(paths, known: known) ?? []) { return stop(problem) }
        if let application = target.application,
           let problem = UninstallGuard.applicationProblem(application, identifier: target.applicationIdentifier)
            ?? UninstallGuard.locationProblem(application, readOnly: target.volumeIsReadOnly(application)) {
            return stop(problem)
        }
        let webStores = UninstallSurvey.webStoreCount(paths)
        // Increment 11: the launch entry of the Steam row can only be taken back while no Steam
        // client runs (the client writes its application cache when it ends). Asked before
        // anything goes, so that he can quit Steam and press «Удалить…» again.
        let rowHelper = target.rowHelper
        if let rowHelper, let row = await Task.detached(operation: { rowHelper.run(.status).report }).value,
           row.installed, row.patched || row.launcher != .missing, row.steamRunning {
            return stop(Text.uninstallRowSteamRunning)
        }

        // 1.1.1: the keeper's service goes first: left running it would put the button «ЗАПУСТИТЬ»
        // back after the helper took it out. A service that cannot be removed stops everything.
        if let service = target.rowService {
            switch await Task.detached(operation: { service.run(.remove) }).value {
            case .report(let removed) where removed.exitCode == 0:
                report.lines.append(removed.result == .absent ? Text.uninstallServiceAbsent(removed.label) : Text.uninstallServiceRemoved(removed.label))
            case .report(let removed):
                return stop(Text.uninstallServiceFailed(Text.steamRowServiceDetail(removed)))
            case .unreadable(let why):
                return stop(Text.uninstallServiceFailed(why))
            }
        }

        // The helper that captures sound for this agent ends after the agent; its process id is
        // in the agent's status.
        let transport = target.transport
        let before = await Task.detached { try? transport.send(.status, timeout: 3) }.value
        var helperPid: Int32?
        if let audio = before?.state?.audio, audio.helper != "not-running", let pid = audio.helperPid, pid > 0 { helperPid = pid }

        // The job: unloaded (launchd ends the agent and waits for it), its files removed.
        let jobs = target.jobs
        let job = await Task.detached { () -> Result<AgentJobManager.Removal, UninstallFailure> in
            do {
                return .success(try jobs.removeJob())
            } catch {
                return .failure(UninstallFailure("\(error)"))
            }
        }.value
        switch job {
        case .failure(let failure):
            return stop(Text.uninstallJobFailed(failure.description))
        case .success(let removal):
            report.unloaded = removal.unloaded
            report.jobFilesRemoved = removal.removed
            report.lines.append(removal.unloaded ? Text.uninstallJobUnloaded(jobs.jobLabel) : Text.uninstallJobNotLoaded(jobs.jobLabel))
            if !removal.removed.isEmpty {
                report.lines.append(Text.uninstallJobFilesRemoved(removal.removed.map { LaunchFactsCollector.mask($0.path, identity: .current) }))
            }
        }

        // An agent that answers although launchd no longer has it was started by hand: it is asked
        // to quit, because its files are about to go.
        let deadline = Date().addingTimeInterval(target.waitSeconds)
        if await answers(transport) {
            _ = await Task.detached { try? transport.send(try AgentRequest(name: "quit"), timeout: 5) }.value
            while await answers(transport) {
                if Date() >= deadline { return stop(Text.uninstallAgentStillAnswers) }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            report.lines.append(Text.uninstallAgentQuit)
        }
        if let helperPid {
            while isAlive(helperPid), Date() < deadline {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if isAlive(helperPid) { report.lines.append(Text.uninstallHelperStillRuns(helperPid)) }
        }
        // No agent may still run on this folder, answering or not: its lock tells (the kernel
        // drops it when the agent ends). The agent's remover takes the same lock, so this is also
        // what lets the remover run at all.
        if let holder = await waitForAgentLock(paths.agentLock, seconds: target.waitSeconds) {
            return stop(Text.uninstallAgentHoldsLock(holder))
        }

        // Increment 11: the Steam row. The helper removes exactly what it added (its record of
        // that is still in the support folder) and the launcher. The installed row itself, its
        // folder and its manifest stay: Steam's own «Удалить» removes them.
        if let rowHelper {
            switch await Task.detached(operation: { rowHelper.run(.unpatch) }).value {
            case .report(let row):
                switch row.result {
                case .unpatched:
                    // A detail with `unpatched` means the helper could not take everything back
                    // (no record and no backup of the patch): that is said, not «как у Valve».
                    let detail = (row.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    report.lines.append(detail.isEmpty ? Text.uninstallRowUnpatched : Text.uninstallRowUnpatchedPartly(detail))
                case .ok, .already, .notInstalled: report.lines.append(Text.uninstallRowNothing)
                case .steamRunning: return stop(Text.uninstallRowSteamRunning)
                default: report.lines.append(Text.uninstallRowKept(Text.steamRowResult(row.result.rawValue, detail: row.detail)))
                }
            case .unreadable(let why):
                report.lines.append(Text.uninstallRowKept(Text.steamRowHelperUnreadable(why)))
            }
        }

        // Web storage lies where WebKit keeps it, outside the support folder: the agent's own
        // remover takes the stores its index lists, before the index goes with the folder.
        let agent = jobs.agentProgram
        if FileManager.default.isExecutableFile(atPath: agent) {
            let arguments = ["--remove-web-data", "--runtime-dir", support.path]
            report.webStorageCommand = [agent] + arguments
            let runner = target.runner
            let result = await Task.detached { runner.run(agent, arguments) }.value
            report.webStorageResult = result
            // Status 0 alone is not proof: the agent also ends with 0 when another agent holds the
            // lock, and when a SIGTERM (the runner's time limit) arrives early. Its last line
            // "<removed> of <recorded> web data store(s) removed" must say that every store went.
            guard !result.timedOut else { return stop(Text.uninstallWebStorageTimedOut(DisplayText.clean(result.output, limit: 400))) }
            guard result.status == 0 else { return stop(Text.uninstallWebStorageFailed(result.status, DisplayText.clean(result.output, limit: 400))) }
            guard let summary = removerSummary(result.output), summary.removed == summary.recorded else {
                return stop(Text.uninstallWebStorageUnconfirmed(DisplayText.clean(result.output, limit: 400)))
            }
            report.lines.append(Text.uninstallWebStorageRemoved(summary.removed))
        } else if webStores > 0 {
            return stop(Text.uninstallWebStorageNoAgent(LaunchFactsCollector.mask(agent, identity: .current), webStores))
        } else {
            report.lines.append(Text.uninstallWebStorageNoProgram)
        }

        // The agent is gone; one started now would take the lock again.
        if case .held(let pid) = UninstallGuard.agentLockState(paths.agentLock) { return stop(Text.uninstallAgentHoldsLock(pid)) }

        // The support folder, read again now that nothing of ours writes into it. Only entries
        // whose names Driftglass gives go; anything else stays where it is.
        let emptied = await Task.detached { () -> Result<(SupportFolder.Removal, [SupportEntry], Bool), UninstallFailure> in
            guard let entries = SupportFolder.entries(paths, known: known) else {
                // A folder that is not there has nothing to remove.
                var info = stat()
                if lstat(support.path, &info) != 0, errno == ENOENT { return .success((SupportFolder.Removal(), [], true)) }
                return .failure(UninstallFailure(Text.uninstallFolderUnreadable(support.path)))
            }
            let names = entries.filter { $0.category != .foreign && (includeLibrary || $0.category != .library) }.map(\.name)
            let removal = SupportFolder.remove(names: names, from: support)
            // The folder goes when nothing is left in it (the library or entries not ours stayed otherwise).
            let gone = rmdir(support.path) == 0
            var left: [SupportEntry] = []
            if !gone { left = SupportFolder.entries(paths, known: known) ?? [] }
            return .success((removal, left, gone))
        }.value
        switch emptied {
        case .failure(let failure):
            return stop(failure.description)
        case .success(let (removal, left, gone)):
            report.removedPaths = removal.removed
            report.keptNames = left.map(\.name)
            report.foreignKept = left.filter { $0.category == .foreign }.map(\.name)
            report.supportFolderRemoved = gone
            guard removal.failed.isEmpty else {
                let failures = removal.failed.sorted { $0.key < $1.key }.map { "\(LaunchFactsCollector.mask($0.key, identity: .current)) (\($0.value))" }
                return stop(Text.uninstallFilesFailed(failures))
            }
            let unexpected = left.filter { $0.category != .foreign && (includeLibrary || $0.category != .library) }.map(\.name)
            guard unexpected.isEmpty else { return stop(Text.uninstallFolderNotEmpty(unexpected)) }
            let masked = LaunchFactsCollector.mask(support.path, identity: .current)
            report.lines.append(Text.uninstallFilesRemoved(removal.removed.count, masked))
            if gone {
                report.lines.append(Text.uninstallFolderRemoved)
            } else {
                if left.contains(where: { $0.category == .library }) {
                    report.lines.append(Text.uninstallLibraryKept(LaunchFactsCollector.mask(paths.libraryRoot.path, identity: .current)))
                }
                if !report.foreignKept.isEmpty { report.lines.append(Text.uninstallForeignKept(masked, report.foreignKept)) }
            }
        }

        // The application, last: into the Trash, which is never emptied.
        if let application = target.application {
            if let problem = UninstallGuard.applicationProblem(application, identifier: target.applicationIdentifier)
                ?? UninstallGuard.locationProblem(application, readOnly: target.volumeIsReadOnly(application)) {
                return stop(problem)
            }
            do {
                let went = try await target.trash(application)
                report.trashedApplication = went ?? application
                report.lines.append(Text.uninstallTrashed(LaunchFactsCollector.mask((went ?? application).path, identity: .current)))
            } catch {
                return stop(Text.uninstallTrashFailed(error.localizedDescription))
            }
        } else {
            report.lines.append(Text.uninstallNoBundle)
        }
        report.completed = true
        return report
    }

    /// Waits until no process holds the agent's lock; the holder's process id (or nil when
    /// unknown) wrapped in an optional when it is still held after `seconds`, nil when it is free.
    static func waitForAgentLock(_ lock: URL, seconds: Double) async -> Int32?? {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            guard case .held(let pid) = UninstallGuard.agentLockState(lock) else { return nil }
            if Date() >= deadline { return .some(pid) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// The last line of `driftglass-agent --remove-web-data`: "<removed> of <recorded> web data
    /// store(s) removed". nil when the output has no such line.
    public static func removerSummary(_ output: String) -> (removed: Int, recorded: Int)? {
        let suffix = " web data store(s) removed"
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasSuffix(suffix) else { continue }
            let words = text.dropLast(suffix.count).split(separator: " ")
            guard words.count == 3, words[1] == "of", let removed = Int(words[0]), let recorded = Int(words[2]) else { return nil }
            return (removed, recorded)
        }
        return nil
    }

    static func answers(_ transport: any AgentTransport) async -> Bool {
        await Task.detached { (try? transport.send(.status, timeout: 2)) != nil }.value
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

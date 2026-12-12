import CryptoKit
import Darwin
import Foundation

/// The only code of this project that writes into a Steam folder (amendment of 2026-12-02 to the
/// increment 11 contract, "Rules changed", 3).
///
/// It writes exactly two files below a Steam root and nothing else, ever:
///
/// | File | What is written | When |
/// |---|---|---|
/// | `appcache/appinfo.vdf` | entry 431960 and the string-table offset of the header | only while no `steam_osx` process runs; the file before each write is kept in `<support>/steam-backup` |
/// | `steamapps/common/wallpaper_engine/launch-driftglass.sh` | the launcher the patched entry names | while the client's app manifest says the row is installed; removed again by `unpatch` |
///
/// The launcher reads the new lines of `logs/content_log.txt` while it runs (Steam's «ЗАКРЫТЬ»
/// shows there as «Terminating», 1.1.0) and keeps nothing of them; that file is read, never written.
/// A launcher of an older text is replaced by temporary file and rename, also while Steam runs: a
/// launcher that runs keeps its old text, because the rename keeps the old file for it.
///
/// A test checks that no other source file of the package spells these two paths. The real Steam
/// folder of the account is written only by the helper inside the installed application
/// (`/Applications/….app/Contents/Helpers/`) or with `DRIFTGLASS_STEAMROW_ALLOW_REAL=1`; every
/// other caller gets a refusal before anything is opened for writing.
///
/// Reading for `status` is plain reading: the application cache file through this gate (regular
/// file, no link followed), the app manifest through `SteamGate`.
public struct SteamRowGate: Sendable {
    /// The two files, relative to the Steam root.
    public static let appInfoRelativePath = "appcache/appinfo.vdf"
    public static let launcherName = "launch-driftglass.sh"
    public static let launcherRelativePath = "steamapps/common/" + SteamGate.rowInstallFolderName + "/" + launcherName
    /// The folder below the support folder that keeps the file as it was before each write.
    public static let backupFolderName = "steam-backup"
    public static let backupsKept = 3
    static let recordName = "patch-record.json"
    static let temporarySuffix = ".driftglass-tmp"
    public static let allowRealVariable = "DRIFTGLASS_STEAMROW_ALLOW_REAL"

    public struct Configuration: Sendable {
        public var steamRoot: URL
        /// `<support>`: backups go to `<support>/steam-backup`.
        public var supportDirectory: URL
        /// The application bundle the launcher starts.
        public var bundle: URL
        /// The Steam folder of the account, which the interlock protects.
        public var realSteamRoot: URL = SteamGate.defaultSteamRoot
        /// True lifts the interlock for the real Steam folder.
        public var allowRealRoot = false
        public var steamIsRunning: @Sendable () -> Bool = { ProcessList.steamClientIsRunning() }
        public var now: @Sendable () -> Date = { Date() }
        /// The tool the launcher starts the bundle with. Tests name a stand-in.
        public var openTool = "/usr/bin/open"
        public var maximumFileBytes = 256 * 1024 * 1024
        /// How long `patch` and `unpatch` wait for the lock another process holds (1.1.1, rule 2)
        /// before they give up with `failed` and write nothing.
        public var lockTimeout: TimeInterval = 30
        /// Tests: runs while the lock is held, right after the application cache was read.
        var whileLocked: (@Sendable () -> Void)?

        public init(steamRoot: URL, supportDirectory: URL, bundle: URL) {
            self.steamRoot = steamRoot
            self.supportDirectory = supportDirectory
            self.bundle = bundle
        }
    }

    public let configuration: Configuration
    private let rootPath: String
    private let readGate: SteamGate

    public init(_ configuration: Configuration) {
        self.configuration = configuration
        rootPath = PathTools.canonical(configuration.steamRoot)
        readGate = SteamGate(steamRoot: configuration.steamRoot, alsoGuard: [])
    }

    private var appInfoPath: String { rootPath + "/" + SteamRowGate.appInfoRelativePath }
    private var launcherPath: String { rootPath + "/" + SteamRowGate.launcherRelativePath }
    public var backupFolder: URL { configuration.supportDirectory.appendingPathComponent(SteamRowGate.backupFolderName, isDirectory: true) }

    /// True when this gate points at the Steam folder of the account.
    public var isRealRoot: Bool {
        PathTools.comparisonKey(rootPath) == PathTools.comparisonKey(PathTools.canonical(configuration.realSteamRoot))
    }

    private struct Refusal: Error {
        var result: SteamRowReport.Result
        var detail: String
    }

    // MARK: The launcher

    /// A text inside single quotes for `sh`.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The client's content log, relative to the Steam root. The launcher reads its new lines (and
    /// keeps nothing of them); it is not a file this gate writes.
    public static let contentLogRelativePath = "logs/content_log.txt"

    /// The launcher the patched entry names. It belongs to the helper: nobody else writes it.
    ///
    /// It starts the bundle through `open -W` in the background and waits for it. Steam's
    /// «ЗАКРЫТЬ» sends no signal on the Mac (1.1.0 research: the client asks the process it started
    /// to terminate as an application through `NSRunningApplication`, which a script is not, and
    /// gives up), but the client writes «AppID 431960 state changed : …Terminating,» into
    /// `content_log.txt`. The launcher follows that log from its end (`tail -n 0 -F`, which also
    /// follows a log that is renamed, truncated or created later) and on that line asks the window
    /// app to close its window, waits at most 10 s for `open` to end (a deadline by the clock), ends
    /// `open` with KILL when it is still there, and exits 0. The wallpapers keep playing: they belong
    /// to the agent. Steam may start it with signals blocked, so nothing relies on a signal reaching
    /// it; TERM and INT still close the window when they do arrive. ⌘Q ends `open` and with it the
    /// launcher. Its own children end by KILL.
    ///
    /// 1.1.1 touch-up (the owner's word, 2026-12-11: «ЗАКРЫТЬ» must stop the wallpapers, and Steam
    /// must say «ЗАКРЫТЬ» while they play, as on Windows): «ЗАКРЫТЬ» starts the window app with
    /// `--steam-close`, which closes the window and stops the wallpapers (unless Steam is being
    /// restarted by the program itself). When the keeper asked for the start (`SteamRowAttach`:
    /// a fresh `<support>/steam-attach.request`, taken and removed here), no window opens: the
    /// launcher only stands for the wallpapers in Steam while the agent runs (`agentCheck`).
    public static func launcherText(bundle: String, contentLog: String, support: String? = nil, openTool: String = "/usr/bin/open",
                                    agentCheck: String = SteamRowAttach.agentCheck) -> String {
        let attach = support.map { folder in
            """
            # The keeper asked for this start (a request of at most \(SteamRowAttach.requestFreshSeconds) s): the wallpapers already play,
            # no window opens, this script only stands for them in Steam while the agent runs.
            REQUEST=\(shellQuoted(folder + "/" + SteamRowAttach.requestName))
            if [ -f "$REQUEST" ]; then
                age=$(( $(/bin/date +%s) - $(/usr/bin/stat -f %m "$REQUEST" 2>/dev/null || echo 0) ))
                /bin/rm -f "$REQUEST"
                [ "$age" -ge 0 ] && [ "$age" -le \(SteamRowAttach.requestFreshSeconds) ] && MODE=attach
            fi

            """
        } ?? ""
        // A running window app gets Steam's «ЗАПУСТИТЬ» without arguments: the request says it.
        let launchRequest = support.map { folder in
            "/usr/bin/touch \(shellQuoted(folder + "/" + SteamRowAttach.launchRequestName)) 2>/dev/null\n    "
        } ?? ""
        return """
        #!/bin/sh
        # Wallpaper Engine on this Mac: Steam starts this for app \(SteamGate.appID).
        # Written by driftglass-steamrow, which replaces it when its text changes. Do not edit.
        # Steam's «ЗАКРЫТЬ» sends no signal: the Mac client asks the process it started to terminate as an
        # application (NSRunningApplication), which this script is not, and gives up. It logs «Terminating»
        # for the app in content_log.txt; that line closes the window and stops the wallpapers (--steam-close).
        # Steam may start this script with signals blocked, so nothing here relies on a signal reaching it;
        # its own children end by KILL.
        APP=\(shellQuoted(bundle))
        LOG=\(shellQuoted(contentLog))
        LAUNCHER=$$
        MODE=window
        \(attach)if [ "$MODE" = attach ]; then
            ( while \(agentCheck); do /bin/sleep 2; done ) &
        else
            \(launchRequest)\(shellQuoted(openTool)) -W -a "$APP" --args --show installed &
        fi
        OPENER=$!
        # Nothing below has anything to tell Steam (job notices such as "Killed: 9" included).
        exec 2>/dev/null
        WATCHER=
        close_window() {
            "$APP/Contents/MacOS/Driftglass" \(SteamRowAttach.closeArgument) >/dev/null 2>&1 &
            deadline=$(( $(/bin/date +%s) + 10 ))
            while kill -0 "$OPENER" 2>/dev/null && [ "$(/bin/date +%s)" -lt "$deadline" ]; do
                /bin/sleep 0.1
            done
            # The window did not close in time: open ends here, and with it this launcher.
            kill -KILL "$OPENER" 2>/dev/null
        }
        finish() {
            trap '' TERM INT
            [ -n "$WATCHER" ] && kill -KILL "$WATCHER" 2>/dev/null
            /usr/bin/pkill -KILL -P "$LAUNCHER" -x tail 2>/dev/null
            exit 0
        }
        closing() {
            trap '' TERM INT
            close_window
            finish
        }
        trap closing TERM INT
        /usr/bin/tail -n 0 -F "$LOG" 2>/dev/null | while IFS= read -r line; do
            case "$line" in
                *"AppID \(SteamGate.appID) state changed : "*Terminating*) close_window; exit 0 ;;
            esac
        done &
        WATCHER=$!
        wait "$OPENER"
        finish

        """
    }

    private var launcherText: String {
        SteamRowGate.launcherText(bundle: configuration.bundle.path, contentLog: rootPath + "/" + SteamRowGate.contentLogRelativePath,
                                  support: configuration.supportDirectory.path, openTool: configuration.openTool)
    }

    private enum LauncherState { case current, different, missing, notAFile }

    private func launcherState() -> LauncherState {
        switch FileTree.entryKind(atPath: launcherPath) {
        case nil: return .missing
        case .file?:
            guard let data = try? readRegularFile(launcherPath, maximumBytes: 1024 * 1024) else { return .different }
            return data == Data(launcherText.utf8) ? .current : .different
        default: return .notAFile
        }
    }

    // MARK: Reading

    /// The bytes of a regular file; a link under the name is not followed.
    private func readRegularFile(_ path: String, maximumBytes: Int) throws -> Data {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot open", path) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw LibraryError.steamAccessDenied("\(path) is not a regular file")
        }
        guard Int(info.st_size) <= maximumBytes else { throw LibraryError.invalid("\(path) is larger than \(maximumBytes) bytes") }
        var data = Data(count: Int(info.st_size))
        var total = 0
        while total < data.count {
            let count = data.count
            let result = data.withUnsafeMutableBytes { buffer in read(descriptor, buffer.baseAddress.map { $0 + total }, count - total) }
            if result < 0 {
                if errno == EINTR { continue }
                throw PathTools.posixError("cannot read", path)
            }
            if result == 0 { break }
            total += result
        }
        data.count = total
        return data
    }

    /// What the client's app manifest says, and whether the install folder is a real folder.
    private func installed() -> Bool {
        guard let location = readGate.appManifestLocation(in: readGate.steamRoot), readGate.entryKind(location) == .file,
              let text = try? readGate.readText(location), let tree = try? VDF.parse(text) else { return false }
        let manifest = SteamAppManifest(root: tree)
        guard manifest.isInstalled, manifest.installDir?.lowercased() == SteamGate.rowInstallFolderName,
              let folder = readGate.rowInstallLocation(in: readGate.steamRoot) else { return false }
        return readGate.entryKind(folder) == .directory
    }

    private func readAppInfo() throws -> AppInfoFile {
        guard FileTree.entryKind(atPath: appInfoPath) != nil else {
            throw Refusal(result: .failed, detail: "the application cache of the Steam client is not there")
        }
        let data: Data
        do {
            data = try readRegularFile(appInfoPath, maximumBytes: configuration.maximumFileBytes)
        } catch {
            throw Refusal(result: .failed, detail: "the application cache could not be read: \(error)")
        }
        do {
            return try AppInfoFile(data: data)
        } catch let error as AppInfoError {
            throw Refusal(result: .formatChanged, detail: error.description)
        }
    }

    private func entryState(_ file: AppInfoFile) throws -> (changeNumber: UInt32, patched: Bool) {
        do {
            return try AppInfoRowPatch.state(of: file, executable: SteamRowGate.launcherName)
        } catch AppInfoError.noEntry(let appID) {
            throw Refusal(result: .failed, detail: AppInfoError.noEntry(appID).description)
        } catch let error as AppInfoError {
            throw Refusal(result: .formatChanged, detail: error.description)
        }
    }

    private func baseReport() -> SteamRowReport {
        let launcher: SteamRowReport.Launcher = FileTree.entryKind(atPath: launcherPath) == .file ? .present : .missing
        return SteamRowReport(installed: installed(), patched: false, steamRunning: configuration.steamIsRunning(), changeNumber: nil,
                              launcher: launcher, result: .ok, detail: nil, backup: nil)
    }

    /// What is there now. Reads only, and takes no lock: the gate replaces the file by rename, so
    /// a reader sees the old or the new file whole. The client may write it in place, though. A
    /// file that does not parse comes back as `format-changed` (or `failed` when it cannot be
    /// read or is not there) with `changeNumber` null: `isRetryable` is true for exactly these,
    /// and the caller asks again 2 s later. Only the same answer for an unchanged file
    /// (`applicationCacheStamp()`) is final.
    public func status() -> SteamRowReport {
        var report = baseReport()
        do {
            let state = try entryState(try readAppInfo())
            report.patched = state.patched
            report.changeNumber = Int(state.changeNumber)
        } catch let refusal as Refusal {
            report.result = refusal.result
            report.detail = refusal.detail
        } catch {
            report.result = .failed
            report.detail = "\(error)"
        }
        return report
    }

    /// The size, modification time and identity of the application cache, without reading it
    /// (`lstat`, no link followed); nil when there is nothing under its name. The keeper
    /// (`SteamRowKeeper`, 1.1.1) compares two of these every 2 s while a client runs.
    public func applicationCacheStamp() -> FileStamp? {
        var info = stat()
        guard lstat(appInfoPath, &info) == 0 else { return nil }
        return FileStamp(size: Int64(info.st_size),
                         modified: Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec),
                         inode: UInt64(info.st_ino), device: Int64(info.st_dev))
    }

    /// What `applicationCacheStamp()` returns: two equal stamps mean an unchanged file.
    public struct FileStamp: Sendable, Equatable, Hashable {
        public var size: Int64
        /// Nanoseconds since 1970.
        public var modified: Int64
        public var inode: UInt64
        public var device: Int64

        public init(size: Int64, modified: Int64, inode: UInt64, device: Int64) {
            self.size = size
            self.modified = modified
            self.inode = inode
            self.device = device
        }
    }

    // MARK: The lock (1.1.1, rule 2)

    /// The file every `patch` and `unpatch`, in any process (keeper, agent, window), holds an
    /// exclusive `flock` on while it reads, backs up and writes: `<support>/steam-backup/patch.lock`.
    public static let lockName = "patch.lock"
    public var lockFile: URL { backupFolder.appendingPathComponent(SteamRowGate.lockName) }

    /// Opens (creates when missing) the lock file and takes the exclusive `flock`, waiting at most
    /// `lockTimeout`. The lock belongs to the open file: it goes with `close`, and the kernel
    /// releases it when the process that holds it dies.
    private func acquireLock() throws -> Int32 {
        do {
            try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        } catch {
            throw Refusal(result: .failed, detail: "the folder of the lock \(lockFile.path) could not be created; nothing was written: \(error.localizedDescription)")
        }
        let descriptor = open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw Refusal(result: .failed, detail: "the lock \(lockFile.path) could not be opened; nothing was written: \(String(cString: strerror(errno)))")
        }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, configuration.lockTimeout)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EINTR { continue }
            guard code == EWOULDBLOCK, ProcessInfo.processInfo.systemUptime < deadline else {
                close(descriptor)
                if code == EWOULDBLOCK {
                    throw Refusal(result: .failed, detail: "another patch or unpatch held the lock \(lockFile.path) for more than \(Int(configuration.lockTimeout)) s; nothing was written")
                }
                throw Refusal(result: .failed, detail: "the lock \(lockFile.path) could not be taken; nothing was written: \(String(cString: strerror(code)))")
            }
            usleep(20_000)
        }
        return descriptor
    }

    private func releaseLock(_ descriptor: Int32) {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }

    /// Runs `body` under the lock. A root that may not be written is refused before the lock file
    /// is created; a lock that cannot be had is `failed` with nothing written.
    private func underLock(_ body: () -> SteamRowReport) -> SteamRowReport {
        let descriptor: Int32
        do {
            try requireWritableRoot()
            descriptor = try acquireLock()
        } catch let refusal as Refusal {
            var report = baseReport()
            report.result = refusal.result
            report.detail = refusal.detail
            return report
        } catch {
            var report = baseReport()
            report.result = .failed
            report.detail = "\(error)"
            return report
        }
        defer { releaseLock(descriptor) }
        return body()
    }

    // MARK: Writing

    private func requireWritableRoot() throws {
        if isRealRoot, !configuration.allowRealRoot {
            throw Refusal(result: .failed, detail: "interlock: the real Steam folder is written only by the helper inside the installed application (or with \(SteamRowGate.allowRealVariable)=1)")
        }
        // A test root inside the account's Steam folder would be a write into it.
        if !isRealRoot, SteamRowGate.isInsideAny(configuration.steamRoot, [configuration.realSteamRoot, SteamGate.defaultSteamRoot]) {
            throw Refusal(result: .failed, detail: "a Steam root inside the account's Steam folder is not written")
        }
        // Neither in the Steam folder given nor in the account's (a test root's backups must not
        // land in the real one either).
        if SteamRowGate.isInsideAny(configuration.supportDirectory, [configuration.steamRoot, configuration.realSteamRoot, SteamGate.defaultSteamRoot]) {
            throw Refusal(result: .failed, detail: "the support folder lies inside the Steam folder")
        }
    }

    /// True when `url` is one of `folders` or lies below one of them (links resolved, case and
    /// Unicode normalisation ignored).
    static func isInsideAny(_ url: URL, _ folders: [URL]) -> Bool {
        let path = PathTools.canonical(url)
        return folders.contains { PathTools.isInside(path, folder: PathTools.canonical($0)) }
    }

    /// One of the two folders the gate writes in, opened and checked: it is a real folder (no
    /// link under its name) and its real path is exactly `<root>/<the folder of the file>`, so a
    /// link anywhere above it cannot lead a write or a delete out of the Steam root that was
    /// given. Everything that changes a file then goes through this descriptor (`openat`,
    /// `renameat`, `unlinkat`), never through a path again.
    private func openFolder(of path: String) throws -> Int32 {
        precondition(path == appInfoPath || path == launcherPath, "SteamRowGate writes two files only")
        let folder = (path as NSString).deletingLastPathComponent
        let descriptor = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw LibraryError.steamAccessDenied("\(folder) is not a folder inside the Steam folder") }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else {
            close(descriptor)
            throw LibraryError.steamAccessDenied("\(folder) is not a folder inside the Steam folder")
        }
        let real = PathTools.canonical(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        guard PathTools.comparisonKey(real) == PathTools.comparisonKey(folder), PathTools.isInside(real, folder: rootPath) else {
            close(descriptor)
            throw LibraryError.steamAccessDenied("\(folder) is not a folder inside the Steam folder (it leads to \(real))")
        }
        return descriptor
    }

    private func kind(of name: String, in folder: Int32) -> TreeEntry.Kind? {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        case S_IFLNK: return .symlink
        default: return .other
        }
    }

    /// Writes `data` over `path` (one of the two files): a temporary file in the same folder,
    /// fsync, rename, fsync of the folder. The folder must be the real folder inside the Steam root.
    private func writeAtomically(_ data: Data, to path: String, mode: mode_t) throws {
        let folder = try openFolder(of: path)
        defer { close(folder) }
        let name = (path as NSString).lastPathComponent
        if let kind = kind(of: name, in: folder), kind != .file {
            throw LibraryError.steamAccessDenied("\(path) is not a regular file")
        }
        let temporaryName = name + SteamRowGate.temporarySuffix
        let temporary = path + SteamRowGate.temporarySuffix
        // A leftover of a run that was cut short carries our own suffix.
        if kind(of: temporaryName, in: folder) == .file { unlinkat(folder, temporaryName, 0) }
        let descriptor = openat(folder, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot create", temporary) }
        var done = false
        defer { if !done { unlinkat(folder, temporaryName, 0) } }
        var failure: LibraryError?
        var total = 0
        while total < data.count, failure == nil {
            let result = data.withUnsafeBytes { buffer in write(descriptor, buffer.baseAddress.map { $0 + total }, data.count - total) }
            if result < 0 {
                if errno == EINTR { continue }
                failure = PathTools.posixError("cannot write", temporary)
            } else {
                total += result
            }
        }
        if failure == nil, fchmod(descriptor, mode) != 0 { failure = PathTools.posixError("cannot set the mode of", temporary) }
        if failure == nil, fsync(descriptor) != 0 { failure = PathTools.posixError("cannot flush", temporary) }
        close(descriptor)
        if let failure { throw failure }
        guard renameat(folder, temporaryName, folder, name) == 0 else { throw PathTools.posixError("cannot move into place", path) }
        done = true
        fsync(folder)
    }

    /// Deletes the launcher: only a regular file of exactly that name, in the checked folder.
    private func removeLauncher() throws {
        let folder = try openFolder(of: launcherPath)
        defer { close(folder) }
        guard kind(of: SteamRowGate.launcherName, in: folder) == .file else {
            throw LibraryError.steamAccessDenied("\(launcherPath) is not a regular file")
        }
        guard unlinkat(folder, SteamRowGate.launcherName, 0) == 0 else { throw PathTools.posixError("cannot remove", launcherPath) }
        fsync(folder)
    }

    /// Removes what a run that was cut between creating its temporary file and the rename left
    /// behind: a regular file with our own suffix next to one of the two files. The one next to
    /// the application cache is touched only while no client runs.
    private func removeLeftovers(steamRunning: Bool) {
        for path in [launcherPath] + (steamRunning ? [] : [appInfoPath]) {
            guard let folder = try? openFolder(of: path) else { continue }
            let name = (path as NSString).lastPathComponent + SteamRowGate.temporarySuffix
            if kind(of: name, in: folder) == .file { unlinkat(folder, name, 0) }
            close(folder)
        }
    }

    private func fileMode(_ path: String, fallback: mode_t) -> mode_t {
        var info = stat()
        return lstat(path, &info) == 0 ? (info.st_mode & 0o777) : fallback
    }

    /// A backup's place in time, read from its name: `appinfo-<UTC>-<change>.vdf` is the first
    /// of its second, `appinfo-<UTC>-<change>-<n>.vdf` the n-th (n from 2). Nil for another name.
    static func backupOrder(_ name: String) -> (stamp: String, counter: Int)? {
        guard name.hasPrefix("appinfo-"), name.hasSuffix(".vdf") else { return nil }
        let parts = name.dropFirst(8).dropLast(4).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, parts[0].count == 16, UInt32(parts[1]) != nil else { return nil }
        if parts.count == 2 { return (String(parts[0]), 1) }
        guard let counter = Int(parts[2]), counter >= 2 else { return nil }
        return (String(parts[0]), counter)
    }

    /// The backups of the folder, oldest first.
    private func backupNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: backupFolder.path)) ?? [])
            .compactMap { name in SteamRowGate.backupOrder(name).map { (name, $0) } }
            .sorted { ($0.1.stamp, $0.1.counter, $0.0) < ($1.1.stamp, $1.1.counter, $1.0) }
            .map(\.0)
    }

    /// Keeps `data` (the file before a write) as `appinfo-<UTC>-<change>.vdf` and removes all but
    /// the newest three. The new backup is written and read back under a working name first; only
    /// then do older ones go, and only then does it get its name: there are never more than three
    /// backups, and never fewer good ones than before.
    private func backUp(_ data: Data, changeNumber: UInt32) throws -> String {
        let folder = backupFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw LibraryError.io("cannot create \(folder.path): \(error.localizedDescription)")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = formatter.string(from: configuration.now())
        // Several writes in one second: the next number after the highest of that second, whatever
        // the change number, so that the order of the names is the order of the writes.
        // What a write that was cut short left under a working name is no backup.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("appinfo-") && name.hasSuffix(".vdf.writing") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        let existing = backupNames()
        let taken = existing.compactMap { SteamRowGate.backupOrder($0) }.filter { $0.stamp == stamp }.map(\.counter).max() ?? 0
        let name = taken == 0 ? "appinfo-\(stamp)-\(changeNumber).vdf" : "appinfo-\(stamp)-\(changeNumber)-\(taken + 1).vdf"
        let target = folder.appendingPathComponent(name)
        let working = folder.appendingPathComponent(name + ".writing")
        guard FileTree.entryKind(atPath: target.path) == nil else { throw LibraryError.io("the backup name \(target.path) is taken") }
        do {
            try? FileManager.default.removeItem(at: working)
            try data.write(to: working)
        } catch {
            try? FileManager.default.removeItem(at: working)
            throw LibraryError.io("cannot write the backup \(target.path): \(error.localizedDescription)")
        }
        guard (try? Data(contentsOf: working)) == data else {
            try? FileManager.default.removeItem(at: working)
            throw LibraryError.io("the backup \(target.path) does not read back")
        }
        for old in existing.dropLast(SteamRowGate.backupsKept - 1) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
        }
        guard rename(working.path, target.path) == 0 else {
            try? FileManager.default.removeItem(at: working)
            throw PathTools.posixError("cannot name the backup", target.path)
        }
        return target.path
    }

    private func readRecord() -> AppInfoRowPatch.Record? {
        guard let data = try? Data(contentsOf: backupFolder.appendingPathComponent(SteamRowGate.recordName)) else { return nil }
        return try? JSONDecoder().decode(AppInfoRowPatch.Record.self, from: data)
    }

    /// What a patch of this change number added, worked out from the newest backup that holds
    /// the entry with the same change number and without the patch: the file a patch was written
    /// over. Used when the record file is lost.
    private func recordFromBackups(changeNumber: UInt32) -> AppInfoRowPatch.Record? {
        for name in backupNames().reversed() {
            let path = backupFolder.appendingPathComponent(name).path
            guard FileTree.entryKind(atPath: path) == .file, let data = try? readRegularFile(path, maximumBytes: configuration.maximumFileBytes),
                  let file = try? AppInfoFile(data: data),
                  let record = AppInfoRowPatch.record(forPatchOver: file, executable: SteamRowGate.launcherName), record.changeNumber == changeNumber else { continue }
            return record
        }
        return nil
    }

    private func writeRecord(_ record: AppInfoRowPatch.Record?) {
        let url = backupFolder.appendingPathComponent(SteamRowGate.recordName)
        guard let record, let data = try? JSONEncoder().encode(record) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    /// Exchanges the application cache: backup, the last checks, atomic write, read back. When the
    /// file on disk afterwards is not what was meant, the bytes of before are written back.
    ///
    /// Read back: the bytes that were meant, a file that reads, and every entry's binary SHA-1.
    /// An entry of another application whose stored SHA-1 was already stale in the file as it was
    /// read (`staleBefore`; the gate never touches such an entry) is allowed to be exactly as
    /// stale afterwards: any other difference is a failed write.
    private func replaceAppInfo(original: AppInfoFile, with bytes: [UInt8], changeNumber: UInt32) throws -> String {
        let before = Data(original.bytes)
        let staleBefore = original.entriesWithWrongDigest()
        // Decided before anything is written: the bytes that are about to be written must read,
        // and must not make a digest wrong that was right.
        guard let meant = try? AppInfoFile(bytes: bytes), meant.entriesWithWrongDigest() == staleBefore else {
            throw Refusal(result: .failed, detail: "the edited application cache does not read back as meant; nothing was written")
        }
        // The folder is checked before the backup is made, so that a refusal leaves nothing behind.
        do {
            close(try openFolder(of: appInfoPath))
        } catch {
            throw Refusal(result: .failed, detail: "the application cache could not be written: \(error)")
        }
        let backup: String
        do {
            backup = try backUp(before, changeNumber: changeNumber)
        } catch {
            throw Refusal(result: .failed, detail: "no backup could be made, nothing was written: \(error)")
        }
        // The client writes this file when it exits: it must still be what was read, and no
        // client may have started in the meantime.
        guard (try? readRegularFile(appInfoPath, maximumBytes: configuration.maximumFileBytes)) == before else {
            throw Refusal(result: .failed, detail: "the application cache changed while it was being patched; nothing was written")
        }
        guard !configuration.steamIsRunning() else {
            throw Refusal(result: .steamRunning, detail: "a Steam client started; nothing was written")
        }
        let mode = fileMode(appInfoPath, fallback: 0o644)
        do {
            try writeAtomically(Data(bytes), to: appInfoPath, mode: mode)
        } catch {
            throw Refusal(result: .failed, detail: "the application cache could not be written: \(error)")
        }
        let written = try? readRegularFile(appInfoPath, maximumBytes: configuration.maximumFileBytes)
        let reread = written.flatMap { try? AppInfoFile(data: $0) }
        if written != Data(bytes) || reread == nil || reread?.entriesWithWrongDigest() != staleBefore {
            try? writeAtomically(before, to: appInfoPath, mode: mode)
            throw Refusal(result: .failed, detail: "the written application cache did not read back as meant; the file of before was put back (backup: \(backup))")
        }
        return backup
    }

    /// Makes the row launchable: the launcher where it is missing or stale, then the launch entry.
    ///
    /// Idempotent: a row that is patched and has the current launcher gives `already` and nothing
    /// is written, whether a Steam client runs or not (`--if-needed` asks for exactly this and
    /// changes nothing). The application cache is written only while no client runs.
    ///
    /// Nothing at all is written, the launcher included, when the application cache cannot be
    /// read, the entry cannot be patched (a key missing from the string table) or the folder of
    /// the application cache is not the real folder inside the Steam root.
    ///
    /// The whole run holds the exclusive lock `<support>/steam-backup/patch.lock` (1.1.1, rule 2),
    /// so that two patchers at once (keeper, agent, window) give one patch and one `already`.
    public func patch() -> SteamRowReport {
        underLock { patchLocked() }
    }

    private func patchLocked() -> SteamRowReport {
        var report = baseReport()
        do {
            try requireWritableRoot()
            removeLeftovers(steamRunning: report.steamRunning)
            guard report.installed else {
                throw Refusal(result: .notInstalled, detail: "the client's app manifest does not say that app \(SteamGate.appID) is installed")
            }
            let file = try readAppInfo()
            configuration.whileLocked?()
            let state = try entryState(file)
            report.patched = state.patched
            report.changeNumber = Int(state.changeNumber)

            // Whether the entry can be patched is settled before the launcher is written.
            var patched: (bytes: [UInt8], record: AppInfoRowPatch.Record)?
            if !state.patched {
                do {
                    patched = try AppInfoRowPatch.patch(file, executable: SteamRowGate.launcherName)
                } catch let error as AppInfoError {
                    throw Refusal(result: .formatChanged, detail: error.description)
                }
                do {
                    close(try openFolder(of: appInfoPath))
                } catch {
                    throw Refusal(result: .failed, detail: "the application cache could not be written: \(error)")
                }
            }

            switch launcherState() {
            case .current:
                report.launcher = .present
            case .notAFile:
                throw Refusal(result: .failed, detail: "the launcher's name is taken by something that is not a regular file")
            case .missing, .different:
                do {
                    try writeAtomically(Data(launcherText.utf8), to: launcherPath, mode: 0o755)
                } catch {
                    throw Refusal(result: .failed, detail: "the launcher could not be written: \(error)")
                }
                report.launcher = .written
            }

            guard let patched else {
                report.result = .already
                return report
            }
            guard !report.steamRunning else {
                throw Refusal(result: .steamRunning, detail: "the application cache is written only while no Steam client runs: the client writes it when it exits")
            }
            report.backup = try replaceAppInfo(original: file, with: patched.bytes, changeNumber: state.changeNumber)
            writeRecord(patched.record)
            report.patched = true
            report.result = .patched
        } catch let refusal as Refusal {
            report.result = refusal.result
            report.detail = refusal.detail
        } catch {
            report.result = .failed
            report.detail = "\(error)"
        }
        return report
    }

    /// Removes exactly what `patch` added, and the launcher. Only while no Steam client runs.
    ///
    /// What the patch added is known from its record (`patch-record.json`), or, when that is
    /// lost, from the newest backup that holds the entry with the same change number and without
    /// the patch. With neither, the launch entry and an `osextended` that is exactly a patch's go,
    /// `common/oslist` is left as it is (nothing says whether its `macos` is Valve's), and
    /// `detail` says so.
    ///
    /// Holds the same lock as `patch`.
    public func unpatch() -> SteamRowReport {
        underLock { unpatchLocked() }
    }

    private func unpatchLocked() -> SteamRowReport {
        var report = baseReport()
        do {
            try requireWritableRoot()
            removeLeftovers(steamRunning: report.steamRunning)
            let file = try readAppInfo()
            configuration.whileLocked?()
            let state = try entryState(file)
            report.patched = state.patched
            report.changeNumber = Int(state.changeNumber)
            let launcherThere = FileTree.entryKind(atPath: launcherPath) != nil
            guard state.patched || launcherThere else {
                report.result = .already
                return report
            }
            guard !report.steamRunning else {
                throw Refusal(result: .steamRunning, detail: "the patch is removed only while no Steam client runs: the client writes the application cache when it exits")
            }
            // The launcher's folder is checked before anything is written: a launcher that is seen
            // only through a link, or is no regular file, is refused with the patch still in place.
            if launcherThere {
                do {
                    let folder = try openFolder(of: launcherPath)
                    defer { close(folder) }
                    guard kind(of: SteamRowGate.launcherName, in: folder) == .file else {
                        throw LibraryError.steamAccessDenied("\(launcherPath) is not a regular file")
                    }
                } catch {
                    throw Refusal(result: .failed, detail: "the launcher cannot be removed, nothing was written: \(error)")
                }
            }
            var note: String?
            if state.patched {
                var record = readRecord()
                if record?.changeNumber != state.changeNumber { record = recordFromBackups(changeNumber: state.changeNumber) }
                let bytes: [UInt8]?
                do {
                    bytes = try AppInfoRowPatch.unpatch(file, executable: SteamRowGate.launcherName, record: record)
                } catch let error as AppInfoError {
                    throw Refusal(result: .formatChanged, detail: error.description)
                }
                if let bytes {
                    report.backup = try replaceAppInfo(original: file, with: bytes, changeNumber: state.changeNumber)
                    writeRecord(nil)
                    report.patched = false
                    if record == nil {
                        note = "no record of the patch and no backup of change \(state.changeNumber) from before it: the launch entry and the patch's osextended were removed, common/oslist was left as it is"
                    }
                }
            }
            if launcherThere {
                do {
                    try removeLauncher()
                } catch {
                    throw Refusal(result: .failed, detail: "\(state.patched ? "the patch is gone, " : "")the launcher could not be removed: \(error)")
                }
            }
            report.launcher = .missing
            report.result = .unpatched
            report.detail = note
        } catch let refusal as Refusal {
            report.result = refusal.result
            report.detail = refusal.detail
        } catch {
            report.result = .failed
            report.detail = "\(error)"
        }
        return report
    }
}

/// What `driftglass-steamrow` prints: one JSON object with exactly these eight names.
public struct SteamRowReport: Sendable, Equatable, Codable {
    public enum Launcher: String, Sendable, Codable { case present, missing, written }

    public enum Result: String, Sendable, Codable {
        case ok, already, patched, unpatched
        case steamRunning = "steam-running"
        case notInstalled = "not-installed"
        case formatChanged = "format-changed"
        case failed
    }

    /// The client's app manifest has StateFlags with bit 4 and the install folder is there.
    public var installed: Bool
    /// Entry 431960 has a launch entry for macOS that names the launcher.
    public var patched: Bool
    public var steamRunning: Bool
    /// The change number of entry 431960; nil when the application cache could not be read.
    public var changeNumber: Int?
    public var launcher: Launcher
    public var result: Result
    public var detail: String?
    /// The backup this run made; nil when it wrote nothing.
    public var backup: String?

    public init(installed: Bool, patched: Bool, steamRunning: Bool, changeNumber: Int?, launcher: Launcher, result: Result, detail: String?, backup: String?) {
        self.installed = installed
        self.patched = patched
        self.steamRunning = steamRunning
        self.changeNumber = changeNumber
        self.launcher = launcher
        self.result = result
        self.detail = detail
        self.backup = backup
    }

    /// True for an answer that may come from a file that was being written when it was read: the
    /// application cache did not parse (`format-changed`) or could not be read (`failed`), so no
    /// change number is known. Ask again 2 s later (1.1.1, rule 3). Not part of the JSON.
    public var isRetryable: Bool {
        changeNumber == nil && (result == .formatChanged || result == .failed)
    }

    /// 0 for ok, already, patched and unpatched; 3 steam-running; 4 not-installed; 5
    /// format-changed; 1 otherwise.
    public var exitCode: Int32 {
        switch result {
        case .ok, .already, .patched, .unpatched: return 0
        case .steamRunning: return 3
        case .notInstalled: return 4
        case .formatChanged: return 5
        case .failed: return 1
        }
    }

    private enum CodingKeys: String, CodingKey { case installed, patched, steamRunning, changeNumber, launcher, result, detail, backup }

    /// Every name is always there; what is unknown is `null`.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(installed, forKey: .installed)
        try container.encode(patched, forKey: .patched)
        try container.encode(steamRunning, forKey: .steamRunning)
        try container.encode(changeNumber, forKey: .changeNumber)
        try container.encode(launcher, forKey: .launcher)
        try container.encode(result, forKey: .result)
        try container.encode(detail, forKey: .detail)
        try container.encode(backup, forKey: .backup)
    }

    /// The object on one line.
    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"result\":\"failed\"}"
    }
}

/// The command line of `driftglass-steamrow`, kept here so that tests run it in-process.
///
/// `driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] [--json]`
/// and, beyond the contract, `[--support-dir <path>] [--bundle <path>]`.
public enum SteamRowCommand {
    /// The run-time directory of an agent (`DRIFTGLASS_RUNTIME_DIR`): the support folder when
    /// `--support-dir` is not given, so that a test agent's helper keeps its backups in the
    /// agent's throw-away folder.
    public static let runtimeVariable = "DRIFTGLASS_RUNTIME_DIR"
    public static let steamRootVariable = "DRIFTGLASS_STEAM_ROOT"
    /// `0` or `1` stands in for the look at the process table; since 1.1.1 also the absolute path
    /// of a file read at each look (`testClients`). Honoured only for a Steam root that is not the
    /// real one, so that it can never let a write through next to a running client.
    public static let testRunningVariable = "DRIFTGLASS_STEAMROW_TEST_RUNNING"

    /// The stand-in for the process table that a value of `DRIFTGLASS_STEAMROW_TEST_RUNNING`
    /// names, or nil for a value it does not take: `0` no client; `1` one client (pid 1, started
    /// 0); an absolute path: the file is read at each look, and a missing or empty file, or one
    /// that says `0`, is no client; otherwise each line `<pid> [<started>]` (pid above 0, started
    /// in seconds since 1970, 0 when left out) is one client.
    public static func testClients(_ value: String) -> (@Sendable () -> [ProcessList.Entry]?)? {
        if value == "0" { return { [] } }
        if value == "1" { return { [ProcessList.Entry(pid: 1, started: 0)] } }
        guard value.hasPrefix("/") else { return nil }
        return {
            guard let data = FileManager.default.contents(atPath: value), data.count <= 64 * 1024 else { return [] }
            return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard let first = parts.first, let pid = Int32(first), pid > 0 else { return nil }
                return ProcessList.Entry(pid: pid, started: parts.count > 1 ? Double(parts[1]) ?? 0 : 0)
            }
        }
    }

    public struct Environment: Sendable {
        public var variables: [String: String]
        /// The path of the running executable, links resolved.
        public var executablePath: String
        public var realSteamRoot: URL = SteamGate.defaultSteamRoot
        public var defaultSupportDirectory: URL = LibraryPaths.applicationSupport
        /// Replaces the look at the process table (tests).
        public var steamIsRunning: (@Sendable () -> Bool)?
        public var now: @Sendable () -> Date = { Date() }
        /// `service`: the folder of the login copies (`~/Library/LaunchAgents`), the user whose
        /// `gui/<uid>` domain gets the job, and the runner of `launchctl` (nil: `/bin/launchctl`).
        public var launchAgentsDirectory: URL = SteamRowService.defaultLaunchAgents
        public var userID: uid_t = getuid()
        public var launchctl: (any SteamRowLaunchctlRunning)?

        public init(variables: [String: String], executablePath: String) {
            self.variables = variables
            self.executablePath = executablePath
        }

        public static func process() -> Environment {
            let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments.first ?? ""
            return Environment(variables: ProcessInfo.processInfo.environment, executablePath: path)
        }
    }

    /// The bundle that holds a helper at `<bundle>/Contents/Helpers/<name>`.
    public static func enclosingBundle(ofHelper executablePath: String) -> URL? {
        let helpers = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let bundle = contents.deletingLastPathComponent()
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents", bundle.pathExtension == "app" else { return nil }
        return bundle
    }

    /// True for a helper inside an application installed in `/Applications`.
    public static func isInstalledHelper(_ executablePath: String) -> Bool {
        guard let bundle = enclosingBundle(ofHelper: executablePath) else { return false }
        return bundle.deletingLastPathComponent().path == "/Applications"
    }

    private static func failure(_ detail: String) -> (exitCode: Int32, output: String) {
        let report = SteamRowReport(installed: false, patched: false, steamRunning: false, changeNumber: nil, launcher: .missing,
                                    result: .failed, detail: detail, backup: nil)
        return (report.exitCode, report.json + "\n")
    }

    /// Runs one command line (without the program name). The output is one JSON object and a line break.
    public static func run(_ arguments: [String], environment: Environment) -> (exitCode: Int32, output: String) {
        // `--version` alone: the one answer that is not a JSON object (tools/build-app.sh compares
        // it with the version of the bundle). Nothing is read for it.
        if arguments == ["--version"] { return (0, "driftglass-steamrow \(LibraryBuild.text)\n") }
        // 1.1.1: the service of the keeper; `watch` is the program's own loop.
        if arguments.first == "service" { return SteamRowService.run(Array(arguments.dropFirst()), environment: environment) }
        if SteamRowWatch.isWatch(arguments) {
            return failure("watch is the keeper's long-running loop: run the program driftglass-steamrow watch (SteamRowWatch.prepare for the parts)")
        }
        var action: String?
        var steamRoot: String? = environment.variables[steamRootVariable].flatMap { $0.isEmpty ? nil : $0 }
        var support: String? = environment.variables[runtimeVariable].flatMap { $0.isEmpty ? nil : $0 }
        var bundle: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--json", "--if-needed":
                continue
            case "--steam-root", "--support-dir", "--bundle":
                guard index < arguments.count else { return failure("usage: \(argument) needs a value") }
                let value = (arguments[index] as NSString).expandingTildeInPath
                index += 1
                if argument == "--steam-root" { steamRoot = value } else if argument == "--support-dir" { support = value } else { bundle = value }
            case "status", "patch", "unpatch":
                guard action == nil else { return failure("usage: one of status, patch, unpatch") }
                action = argument
            default:
                return failure("usage: driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] [--json] [--support-dir <path>] [--bundle <path>] | watch [...] | service install|remove|status [...]; unknown: \(argument)")
            }
        }
        guard let action else { return failure("usage: driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] --json") }

        let root = steamRoot.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.realSteamRoot
        let bundleURL = bundle.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? enclosingBundle(ofHelper: environment.executablePath) ?? URL(fileURLWithPath: "/Applications/Driftglass.app", isDirectory: true)
        guard bundleURL.path.hasPrefix("/"), !bundleURL.path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return failure("the bundle path cannot be used in the launcher")
        }
        var configuration = SteamRowGate.Configuration(
            steamRoot: root,
            supportDirectory: support.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.defaultSupportDirectory,
            bundle: bundleURL)
        configuration.realSteamRoot = environment.realSteamRoot
        configuration.allowRealRoot = environment.variables[SteamRowGate.allowRealVariable] == "1" || isInstalledHelper(environment.executablePath)
        configuration.now = environment.now
        let gate = SteamRowGate(configuration)
        if let running = environment.steamIsRunning {
            configuration.steamIsRunning = running
        } else if !gate.isRealRoot, let text = environment.variables[testRunningVariable], let clients = testClients(text) {
            configuration.steamIsRunning = { clients().map { !$0.isEmpty } ?? true }
        }
        // A Steam root that is not the real one never keeps its backups in the real support folder.
        if action != "status", !gate.isRealRoot,
           PathTools.comparisonKey(PathTools.canonical(configuration.supportDirectory)) == PathTools.comparisonKey(PathTools.canonical(LibraryPaths.applicationSupport)) {
            return failure("name --support-dir (or \(runtimeVariable)) for a Steam root that is not the real one: its backups do not belong into the application's own folder")
        }
        let configured = SteamRowGate(configuration)
        let report: SteamRowReport
        switch action {
        case "patch": report = configured.patch()
        case "unpatch": report = configured.unpatch()
        default: report = configured.status()
        }
        return (report.exitCode, report.json + "\n")
    }
}

// MARK: Steam stands for the wallpapers (1.1.1 touch-up)

/// The owner's word (2026-12-11): while the wallpapers play, Steam's row says «ЗАКРЫТЬ», and
/// «ЗАКРЫТЬ» stops them, as on Windows (where Wallpaper Engine registers itself with Steam). Here
/// the keeper starts the row through Steam (`steam://rungameid/431960`, `open -g`) when the agent
/// runs and Steam does not list the app as running; it first leaves a request in the support
/// folder, so that the launcher opens no window and only stands for the wallpapers. The window
/// leaves `steamRestartMarker` while it restarts Steam itself (to bring the button back): the
/// «Terminating» of that restart closes the window, but stops no wallpaper.
public enum SteamRowAttach {
    public static let requestName = "steam-attach.request"
    /// A request older than this is not the keeper's own any more (the start it asked for did not
    /// come): the next start is his, with the window.
    public static let requestFreshSeconds = 30
    public static let restartMarkerName = "steam-restart.marker"
    /// A marker older than this is left from a restart that ended badly.
    public static let restartMarkerFreshSeconds: TimeInterval = 300
    /// What the launcher starts the window app with on «ЗАКРЫТЬ».
    public static let closeArgument = "--steam-close"
    /// The address that starts the row through Steam.
    public static var runAddress: String { "steam://rungameid/" + SteamGate.appID }
    /// The launchd label of the installed agent (the window app's `JobLabel.real`).
    public static let agentLabel = "local.driftglass.agent"
    /// While this command succeeds, the agent runs (the launcher of an attach waits on it). Review
    /// fix: the real job's process, not any process of that name (a self-test agent is one too).
    public static let agentCheck = "/bin/launchctl list \(agentLabel) 2>/dev/null | /usr/bin/grep -q '\"PID\" = '"
    public static let agentProcessName = "driftglass-agent"

    /// Review fix: Steam's «ЗАПУСТИТЬ» while the window app already runs reaches it as a reopen
    /// event without arguments; the launcher leaves this request first, so the window knows the
    /// reopen was Steam's and starts the wallpapers that are stopped.
    public static let launchRequestName = "steam-launch.request"
    public static let launchRequestFreshSeconds: TimeInterval = 15

    /// Review fix: «ЗАКРЫТЬ» stopped the wallpapers at this time. Steam's own exit (⌘Q, a restart
    /// of the client for its update) ends the row the same way; when the client is gone within
    /// `quitWindowSeconds` of the stop, the keeper takes it for that exit and starts them again.
    public static let closeStoppedName = "steam-close.stopped"
    /// Steam's exit took about 11 s from its «Terminating» on this Mac; 20 s leaves less room for
    /// «ЗАКРЫТЬ» followed soon by his own quit of Steam (review: that brings them back).
    public static let quitWindowSeconds: TimeInterval = 20

    public static func requestFile(in support: URL) -> URL { support.appendingPathComponent(requestName) }
    public static func launchRequestFile(in support: URL) -> URL { support.appendingPathComponent(launchRequestName) }
    public static func closeStoppedFile(in support: URL) -> URL { support.appendingPathComponent(closeStoppedName) }

    /// Takes the launcher's request: true when it was there and fresh (it is removed either way).
    public static func takeLaunchRequest(in support: URL, now: Date = Date()) -> Bool {
        let file = launchRequestFile(in: support)
        guard let modified = modificationDate(file) else { return false }
        try? FileManager.default.removeItem(at: file)
        let age = now.timeIntervalSince(modified)
        return age >= -5 && age <= launchRequestFreshSeconds
    }

    /// «ЗАКРЫТЬ» is about to stop the wallpapers.
    public static func markCloseStopped(in support: URL) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? Data("\(Int(Date().timeIntervalSince1970))\n".utf8).write(to: closeStoppedFile(in: support), options: .atomic)
    }

    public static func closeStoppedAt(in support: URL) -> Date? { modificationDate(closeStoppedFile(in: support)) }

    public static func clearCloseStopped(in support: URL) {
        try? FileManager.default.removeItem(at: closeStoppedFile(in: support))
    }

    private static func modificationDate(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    /// Starts the agent's launchd job again from its description (the login copy when there is
    /// one, as launchd itself would): nil when it runs, else why not.
    public static func restoreAgentJob(support: URL, launchAgents: URL, uid: uid_t = getuid()) -> String? {
        let login = launchAgents.appendingPathComponent(agentLabel + ".plist")
        let own = support.appendingPathComponent("launchd").appendingPathComponent(agentLabel + ".plist")
        let source = FileManager.default.fileExists(atPath: login.path) ? login : own
        guard FileManager.default.fileExists(atPath: source.path) else { return "no description of the agent's job at \(source.path)" }
        let launchctl = SystemLaunchctl(timeout: 20)
        let result = launchctl.run(["bootstrap", "gui/\(uid)", source.path])
        if result.status == 0 { return nil }
        // Loaded meanwhile (by the window, or launchd's own restart): it runs.
        if launchctl.run(["list", agentLabel]).output.contains("\"PID\" = ") { return nil }
        return "launchctl bootstrap: status \(result.status) \(result.output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))"
    }
    public static func restartMarker(in support: URL) -> URL { support.appendingPathComponent(restartMarkerName) }

    /// Leaves the request (a new file each time, so that its age is the request's).
    public static func writeRequest(in support: URL) throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("\(Int(Date().timeIntervalSince1970))\n".utf8).write(to: requestFile(in: support), options: .atomic)
    }

    /// The window restarts Steam: the marker stands until `endRestart`.
    public static func beginRestart(in support: URL) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? Data("\(Int(Date().timeIntervalSince1970))\n".utf8).write(to: restartMarker(in: support), options: .atomic)
    }

    public static func endRestart(in support: URL) {
        try? FileManager.default.removeItem(at: restartMarker(in: support))
    }

    /// True while a restart of Steam by the program is under way (a marker younger than five minutes).
    public static func restartUnderWay(in support: URL, now: Date = Date()) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: restartMarker(in: support).path),
              let modified = attributes[.modificationDate] as? Date else { return false }
        let age = now.timeIntervalSince(modified)
        return age >= -5 && age <= restartMarkerFreshSeconds
    }
}

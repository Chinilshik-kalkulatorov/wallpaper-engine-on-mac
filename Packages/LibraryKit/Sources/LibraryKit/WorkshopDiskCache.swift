import CryptoKit
import Darwin
import Foundation

/// The Workshop tab's replies on disk (1.1.0, the Workshop's speed): parsed pages and pictures,
/// so that a page he saw shows at once, also after a relaunch from the Steam row.
///
/// Layout below `<directory>/v1` (the window passes `<support>/cache/workshop`; the uninstall
/// category «caches» already removes `<support>/cache`):
///
/// | Folder | Holds | Limit |
/// |---|---|---|
/// | `pages/<sha256(key)>.json` | `{key, kind, storedAt, value}`: the parsed page as the catalogue keeps it, never the HTML | 16 MiB |
/// | `pictures/<sha256(address)>.<ext>` | a tile's picture as received (a GIF cut behind its first frame) | 160 MiB |
/// | `previews/<sha256(address)>.<ext>` | the large picture of the details, the same way | 64 MiB |
///
/// Folders are 0700, files 0600, written under a temporary name and renamed. Reading touches the
/// access time; trimming removes the least recently used down to 80 % of each limit: a folder as
/// soon as a write takes it over its limit (a running byte count per folder, set again by every
/// trim), and everything, lifetimes included, when the cache is opened and every 64 writes. A file
/// stamped more than a minute in the future (a clock that was ahead) is deleted when it is read
/// or trimmed. Nothing is written while the volume has less than 2 GiB free. A
/// file that cannot be read back is deleted. A cache error never fails a request: every method
/// returns nil or does nothing instead. Only public Steam data is kept: no cookie, no account,
/// nothing from the Steam folder.
public final class WorkshopDiskCache: @unchecked Sendable {
    public static let versionFolder = "v1"

    /// `<cache directory>/workshop`, the folder the window hands to `init(directory:)`.
    public static func directory(inCacheDirectory cacheDirectory: URL) -> URL {
        cacheDirectory.appendingPathComponent("workshop", isDirectory: true)
    }

    public enum PageKind: String, Codable, Sendable, CaseIterable {
        /// Browse pages, the rows of «Рекомендации», preset queries, collections.
        case browse
        /// An item page and the details made from it.
        case item
        /// An author's page and the files read from it.
        case author
    }

    public enum PictureKind: String, Sendable, CaseIterable {
        /// The small picture of a tile.
        case tile
        /// The large picture of the details.
        case preview

        var folder: String { self == .tile ? "pictures" : "previews" }
    }

    public struct Limits: Sendable, Equatable {
        public var pageBytes: Int64 = 16 * 1024 * 1024
        public var pictureBytes: Int64 = 160 * 1024 * 1024
        public var previewBytes: Int64 = 64 * 1024 * 1024
        /// Trimming goes down to this share of a folder's limit.
        public var trimTarget: Double = 0.8
        /// Trimmed every this many writes (and when opened).
        public var writesBetweenTrims = 64
        /// Nothing is written while the volume has less free space than this.
        public var minimumFreeBytes: Int64 = 2 * 1024 * 1024 * 1024
        /// A single file larger than this is not kept.
        public var maximumFileBytes: Int64 = 8 * 1024 * 1024

        public init() {}

        func limit(of folder: String) -> Int64 {
            switch folder {
            case "pages": return pageBytes
            case "pictures": return pictureBytes
            default: return previewBytes
            }
        }

        public var total: Int64 { pageBytes + pictureBytes + previewBytes }
    }

    /// Seconds. A page younger than `fresh` is used without asking Steam; one younger than
    /// `usable` is shown at once while it is asked again; an older one is not used and is deleted.
    public struct Lifetimes: Sendable, Equatable {
        public var browseFresh: Double = 600
        public var browseUsable: Double = 86_400
        public var itemFresh: Double = 3_600
        public var itemUsable: Double = 7 * 86_400
        public var authorFresh: Double = 3_600
        public var authorUsable: Double = 86_400
        /// Pictures are never asked again while kept (a Workshop picture address carries its
        /// content's hash); they go after this long without use.
        public var tileUnused: Double = 30 * 86_400
        public var previewUnused: Double = 7 * 86_400

        public init() {}

        public func fresh(_ kind: PageKind) -> Double {
            switch kind {
            case .browse: return browseFresh
            case .item: return itemFresh
            case .author: return authorFresh
            }
        }

        public func usable(_ kind: PageKind) -> Double {
            switch kind {
            case .browse: return browseUsable
            case .item: return itemUsable
            case .author: return authorUsable
            }
        }

        public func unused(_ kind: PictureKind) -> Double { kind == .tile ? tileUnused : previewUnused }
    }

    /// What one folder holds.
    public struct Usage: Sendable, Equatable {
        public var files: Int
        public var bytes: Int64
    }

    public let root: URL
    public let limits: Limits
    public let lifetimes: Lifetimes
    private let now: @Sendable () -> Date
    private let freeSpace: @Sendable (URL) -> Int64?
    private let lock = NSLock()
    private var writes = 0
    private var usable = true
    /// The bytes of each folder as of the last trim plus the writes since (under `lock`).
    private var folderBytes: [String: Int64] = [:]

    /// A file stamped later than now by more than this was written under a clock that was ahead.
    public static let futureToleranceSeconds: Double = 60

    static let folders = ["pages", "pictures", "previews"]

    /// `directory` is `<support>/cache/workshop`; the cache lives in its `v1` folder, which is made
    /// when missing. `freeSpace` answers the free bytes of the volume (nil: unknown, no write).
    public init(directory: URL, limits: Limits = Limits(), lifetimes: Lifetimes = Lifetimes(),
                now: @escaping @Sendable () -> Date = { Date() },
                freeSpace: @escaping @Sendable (URL) -> Int64? = WorkshopDiskCache.volumeFreeBytes) {
        root = directory.appendingPathComponent(WorkshopDiskCache.versionFolder, isDirectory: true)
        self.limits = limits
        self.lifetimes = lifetimes
        self.now = now
        self.freeSpace = freeSpace
        usable = makeFolders()
        if usable { trim() }
    }

    /// The free bytes of the volume that holds `url` (`statfs`), nil when it cannot be asked.
    public static func volumeFreeBytes(_ url: URL) -> Int64? {
        var info = statfs()
        var probe = url
        // The folder may not exist yet: ask the nearest one that does.
        for _ in 0..<8 {
            if statfs(probe.path, &info) == 0 { return Int64(info.f_bavail) * Int64(info.f_bsize) }
            probe = probe.deletingLastPathComponent()
        }
        return nil
    }

    private func makeFolders() -> Bool {
        for folder in [root.path] + ["pages", "pictures", "previews"].map({ root.appendingPathComponent($0).path }) {
            if FileTree.entryKind(atPath: folder) == .directory {
                chmod(folder, 0o700)
                continue
            }
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                return false
            }
            guard FileTree.entryKind(atPath: folder) == .directory else { return false }
        }
        // The parents the window made for it (`cache`, `workshop`) are left as they are.
        return true
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func pagePath(_ key: String) -> String { root.appendingPathComponent("pages/\(WorkshopDiskCache.hash(key)).json").path }

    private func picturePath(_ address: String, kind: PictureKind, fileExtension: String) -> String {
        root.appendingPathComponent("\(kind.folder)/\(WorkshopDiskCache.hash(address)).\(fileExtension)").path
    }

    static let pictureExtensions = ["jpg", "png", "gif", "webp"]

    // MARK: Pages

    private struct Envelope<Value: Codable>: Codable {
        var key: String
        var kind: PageKind
        var storedAt: Double
        var value: Value
    }

    /// A page kept under `key`, with its kind and the moment it was stored, when it is younger
    /// than the usable lifetime of its kind. An older page, one stored more than
    /// `futureToleranceSeconds` in the future, and one that cannot be read, is deleted. (A page
    /// stored slightly in the future is returned; the catalogue counts it stale.)
    public func page<Value: Codable>(key: String, as type: Value.Type) -> (value: Value, kind: PageKind, storedAt: Date)? {
        guard usable else { return nil }
        let path = pagePath(key)
        guard let data = readFile(path) else { return nil }
        guard let envelope = try? JSONDecoder().decode(Envelope<Value>.self, from: data), envelope.key == key else {
            // A torn or outdated file (or, next to impossible, another key with the same hash):
            // it goes, and the page is asked again.
            unlink(path)
            return nil
        }
        let storedAt = Date(timeIntervalSince1970: envelope.storedAt)
        let age = now().timeIntervalSince(storedAt)
        guard age < lifetimes.usable(envelope.kind), age >= -WorkshopDiskCache.futureToleranceSeconds else {
            unlink(path)
            return nil
        }
        touch(path)
        return (envelope.value, envelope.kind, storedAt)
    }

    /// Keeps a page. `storedAt` is now unless given.
    public func storePage<Value: Codable>(_ value: Value, key: String, kind: PageKind, storedAt: Date? = nil) {
        let envelope = Envelope(key: key, kind: kind, storedAt: (storedAt ?? now()).timeIntervalSince1970, value: value)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        write(data, to: pagePath(key))
    }

    /// Forgets a page.
    public func removePage(key: String) {
        unlink(pagePath(key))
    }

    // MARK: Pictures

    /// A picture kept for this address, when one is there and has not gone unused too long.
    public func picture(address: String, kind: PictureKind) -> WorkshopPicture? {
        guard usable else { return nil }
        for fileExtension in WorkshopDiskCache.pictureExtensions {
            let path = picturePath(address, kind: kind, fileExtension: fileExtension)
            guard let info = fileInfo(path) else { continue }
            let moment = now().timeIntervalSince1970
            if moment - info.lastUse >= lifetimes.unused(kind) || info.modified - moment > WorkshopDiskCache.futureToleranceSeconds {
                unlink(path)
                return nil
            }
            guard let data = readFile(path), WorkshopClient.imageExtension(data) == fileExtension else {
                unlink(path)
                return nil
            }
            touch(path)
            return WorkshopPicture(data: data, fileExtension: fileExtension)
        }
        return nil
    }

    public func storePicture(_ picture: WorkshopPicture, address: String, kind: PictureKind) {
        guard WorkshopDiskCache.pictureExtensions.contains(picture.fileExtension),
              WorkshopClient.imageExtension(picture.data) == picture.fileExtension else { return }
        write(picture.data, to: picturePath(address, kind: kind, fileExtension: picture.fileExtension))
    }

    /// Forgets a picture (the window could not decode it): the next ask fetches it again.
    public func removePicture(address: String, kind: PictureKind) {
        for fileExtension in WorkshopDiskCache.pictureExtensions {
            unlink(picturePath(address, kind: kind, fileExtension: fileExtension))
        }
    }

    // MARK: Files

    private struct FileInfo {
        var size: Int64
        /// The access time, which a read moves forward.
        var lastUse: Double
        var modified: Double
    }

    private func fileInfo(_ path: String) -> FileInfo? {
        var info = Darwin.stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let access = Double(info.st_atimespec.tv_sec) + Double(info.st_atimespec.tv_nsec) / 1e9
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        return FileInfo(size: Int64(info.st_size), lastUse: max(access, modified), modified: modified)
    }

    private func readFile(_ path: String) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = Darwin.stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, Int64(info.st_size) <= limits.maximumFileBytes else { return nil }
        var data = Data(count: Int(info.st_size))
        var total = 0
        while total < data.count {
            let wanted = data.count - total
            let result = data.withUnsafeMutableBytes { buffer in read(descriptor, buffer.baseAddress! + total, wanted) }
            if result < 0, errno == EINTR { continue }
            guard result > 0 else { return nil }
            total += result
        }
        return data
    }

    /// Moves the access time to now and leaves the modification time (the moment of writing).
    private func touch(_ path: String) {
        let moment = now().timeIntervalSince1970
        var times = [timespec(tv_sec: Int(moment), tv_nsec: Int((moment - floor(moment)) * 1e9)), timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT))]
        _ = utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
    }

    private func write(_ data: Data, to path: String) {
        guard usable, Int64(data.count) <= limits.maximumFileBytes else { return }
        guard let free = freeSpace(root), free >= limits.minimumFreeBytes + Int64(data.count) else { return }
        let folder = (path as NSString).deletingLastPathComponent
        let folderName = (folder as NSString).lastPathComponent
        let temporary = folder + "/.tmp-" + UUID().uuidString
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return }
        var written = 0
        var failed = false
        data.withUnsafeBytes { buffer in
            while written < buffer.count {
                let result = Darwin.write(descriptor, buffer.baseAddress! + written, buffer.count - written)
                if result < 0, errno == EINTR { continue }
                guard result > 0 else {
                    failed = true
                    return
                }
                written += result
            }
        }
        close(descriptor)
        let replaced = fileInfo(path)?.size ?? 0
        guard !failed, rename(temporary, path) == 0 else {
            unlink(temporary)
            return
        }
        // The file was just written: its use is now (also under a clock a test moves).
        let moment = now().timeIntervalSince1970
        var times = [timespec(tv_sec: Int(moment), tv_nsec: 0), timespec(tv_sec: Int(moment), tv_nsec: 0)]
        _ = utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
        let (due, over): (Bool, Bool) = lock.withLock {
            writes += 1
            let bytes = max(0, (folderBytes[folderName] ?? 0) - replaced) + Int64(data.count)
            folderBytes[folderName] = bytes
            return (writes % max(1, limits.writesBetweenTrims) == 0, bytes > limits.limit(of: folderName))
        }
        if due {
            trim()
        } else if over {
            lock.withLock { trimFolder(folderName, moment: now().timeIntervalSince1970) }
        }
    }

    /// Removes what is past its lifetime or stamped in the future, then the least recently used
    /// files of every folder that is over its limit, down to `trimTarget` of it. Called when the
    /// cache is opened, every `writesBetweenTrims` writes, and for one folder as soon as a write
    /// takes it over its limit; callable at any time.
    public func trim() {
        guard usable else { return }
        lock.withLock {
            let moment = now().timeIntervalSince1970
            for folder in WorkshopDiskCache.folders { trimFolder(folder, moment: moment) }
        }
    }

    /// One folder; called with `lock` held. Sets the folder's running byte count to what is left.
    private func trimFolder(_ folder: String, moment: Double) {
        let path = root.appendingPathComponent(folder).path
        var entries: [(path: String, info: FileInfo)] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            let file = path + "/" + name
            guard let info = fileInfo(file) else { continue }
            if name.hasPrefix(".tmp-") {
                // Left by a write that was cut short a while ago.
                if moment - info.modified > 60 { unlink(file) }
                continue
            }
            // Written under a clock that was ahead: its age cannot be known.
            if info.modified - moment > WorkshopDiskCache.futureToleranceSeconds {
                unlink(file)
                continue
            }
            if folder == "pictures", moment - info.lastUse >= lifetimes.tileUnused {
                unlink(file)
                continue
            }
            if folder == "previews", moment - info.lastUse >= lifetimes.previewUnused {
                unlink(file)
                continue
            }
            // A page is never kept longer than the longest usable lifetime of any kind.
            if folder == "pages", moment - info.modified >= PageKind.allCases.map(lifetimes.usable).max()! {
                unlink(file)
                continue
            }
            entries.append((file, info))
        }
        let limit = limits.limit(of: folder)
        var total = entries.reduce(Int64(0)) { $0 + $1.info.size }
        if total > limit {
            let target = Int64(Double(limit) * limits.trimTarget)
            for entry in entries.sorted(by: { $0.info.lastUse < $1.info.lastUse }) {
                guard total > target else { break }
                if unlink(entry.path) == 0 { total -= entry.info.size }
            }
        }
        folderBytes[folder] = total
    }

    /// What each folder holds now ("pages", "pictures", "previews").
    public func usage() -> [String: Usage] {
        var result: [String: Usage] = [:]
        for folder in ["pages", "pictures", "previews"] {
            let path = root.appendingPathComponent(folder).path
            var usage = Usage(files: 0, bytes: 0)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where !name.hasPrefix(".tmp-") {
                guard let info = fileInfo(path + "/" + name) else { continue }
                usage.files += 1
                usage.bytes += info.size
            }
            result[folder] = usage
        }
        return result
    }

    /// Removes everything the cache holds (its `v1` folder stays).
    public func removeAll() {
        lock.withLock {
            for folder in WorkshopDiskCache.folders {
                let path = root.appendingPathComponent(folder).path
                for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
                    unlink(path + "/" + name)
                }
                folderBytes[folder] = 0
            }
        }
    }
}

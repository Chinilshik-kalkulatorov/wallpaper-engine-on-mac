import CryptoKit
import Foundation

/// One entry of a folder tree, as `lstat` sees it. Symbolic links are never followed.
struct TreeEntry: Sendable, Equatable {
    enum Kind: Sendable, Equatable { case file, directory, symlink, other }
    /// The path relative to the root of the walk, with `/` separators.
    let path: String
    let kind: Kind
    let size: Int64
    let modifiedNanos: Int64
    /// The text of a symbolic link.
    let linkTarget: String?
}

/// What a folder tree looked like at one moment.
struct TreeSnapshot: Sendable, Equatable {
    /// Sorted by path.
    var entries: [TreeEntry] = []
    /// The modification time of the newest entry, the root folder included (seconds since 1970).
    var newestChange: Double = 0

    var files: [TreeEntry] { entries.filter { $0.kind == .file } }
    var fileCount: Int { entries.reduce(0) { $0 + ($1.kind == .file ? 1 : 0) } }
    var totalBytes: Int64 { entries.reduce(0) { $0 + ($1.kind == .file ? $1.size : 0) } }

    /// A digest of the names, sizes and modification times of the files and of the link texts.
    /// Folder times are left out: Finder touching a folder is not a change of the item.
    var digest: String {
        var hasher = SHA256()
        for entry in entries {
            let line: String
            switch entry.kind {
            case .file: line = "f\u{0}\(entry.path)\u{0}\(entry.size)\u{0}\(entry.modifiedNanos)\n"
            case .directory: line = "d\u{0}\(entry.path)\n"
            case .symlink: line = "l\u{0}\(entry.path)\u{0}\(entry.linkTarget ?? "")\n"
            case .other: line = "o\u{0}\(entry.path)\n"
            }
            hasher.update(data: Data(line.utf8))
        }
        return FileTree.hex(hasher.finalize())
    }

    /// The same entries with `prefix/` in front of every path.
    func prefixed(_ prefix: String) -> [TreeEntry] {
        entries.map {
            TreeEntry(path: prefix + "/" + $0.path, kind: $0.kind, size: $0.size, modifiedNanos: $0.modifiedNanos, linkTarget: $0.linkTarget)
        }
    }
}

enum FileTree {
    struct Limits: Sendable {
        var maximumEntries = 500_000
        var maximumDepth = 64
    }

    /// Names that are not part of an item: Finder creates them when a folder is looked at.
    static let ignoredNames: Set<String> = [".DS_Store"]

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        for byte in digest {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func entryKind(atPath path: String) -> TreeEntry.Kind? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return kind(of: info)
    }

    private static func kind(of info: stat) -> TreeEntry.Kind {
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        case S_IFLNK: return .symlink
        default: return .other
        }
    }

    private static func nanos(_ info: stat) -> Int64 {
        Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
    }

    static func readLink(_ path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = readlink(path, &buffer, Int(PATH_MAX))
        guard length >= 0 else { return nil }
        return String(decoding: buffer[0..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Walks the tree below `root` without following any symbolic link.
    static func snapshot(root: String, limits: Limits = Limits()) throws -> TreeSnapshot {
        var rootInfo = stat()
        guard lstat(root, &rootInfo) == 0 else { throw PathTools.posixError("cannot read", root) }
        guard kind(of: rootInfo) == .directory else { throw LibraryError.io("not a folder: \(root)") }
        var snapshot = TreeSnapshot()
        var newest = nanos(rootInfo)
        var pending: [(absolute: String, relative: String, depth: Int)] = [(root, "", 0)]
        while let folder = pending.popLast() {
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: folder.absolute)
            } catch {
                throw LibraryError.io("cannot list \(folder.absolute): \(error.localizedDescription)")
            }
            for name in names where !ignoredNames.contains(name) {
                let absolute = folder.absolute + "/" + name
                let relative = folder.relative.isEmpty ? name : folder.relative + "/" + name
                var info = stat()
                guard lstat(absolute, &info) == 0 else {
                    // It was listed a moment ago and is gone: the tree is changing.
                    throw LibraryError.sourceChanged("\(relative) disappeared while the folder was read")
                }
                let entryKind = kind(of: info)
                let modified = nanos(info)
                newest = max(newest, modified)
                snapshot.entries.append(TreeEntry(
                    path: relative, kind: entryKind, size: entryKind == .file ? Int64(info.st_size) : 0,
                    modifiedNanos: modified, linkTarget: entryKind == .symlink ? readLink(absolute) : nil))
                if snapshot.entries.count > limits.maximumEntries {
                    throw LibraryError.invalid("more than \(limits.maximumEntries) entries in \(root)")
                }
                if entryKind == .directory {
                    guard folder.depth + 1 <= limits.maximumDepth else {
                        throw LibraryError.invalid("folders nested deeper than \(limits.maximumDepth) in \(root)")
                    }
                    pending.append((absolute, relative, folder.depth + 1))
                }
            }
        }
        snapshot.entries.sort { $0.path < $1.path }
        snapshot.newestChange = Double(newest) / 1_000_000_000
        return snapshot
    }

    /// The SHA-256 of a regular file, read in pieces. Refuses a symbolic link.
    static func sha256(ofFile path: String) throws -> String {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot open", path) }
        defer { close(descriptor) }
        let capacity = 1 << 20
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        while true {
            let count = read(descriptor, buffer.baseAddress, capacity)
            if count < 0 {
                if errno == EINTR { continue }
                throw PathTools.posixError("cannot read", path)
            }
            if count == 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[0..<count]))
        }
        return hex(hasher.finalize())
    }

    enum CopyMethod: Sendable { case cloned, copied }

    /// Copies one regular file to a path that must not exist. An APFS clone is tried first (it
    /// shares the blocks and takes no space); when the volume or the pair of volumes cannot clone,
    /// the bytes are copied. `beforeCopy` is asked before a byte-for-byte copy starts, so that the
    /// caller can check the free space for it.
    static func copyFile(from source: String, to destination: String, allowClone: Bool,
                         beforeCopy: (Int64) throws -> Void) throws -> CopyMethod {
        if allowClone, clonefile(source, destination, UInt32(CLONE_NOFOLLOW)) == 0 {
            var info = stat()
            if lstat(destination, &info) == 0, kind(of: info) == .file {
                // A clone carries the file flags of the source. "Locked" (uchg) or append-only
                // flags would make our copy impossible to replace or remove, so they are cleared
                // first (a locked file also refuses chmod); then our copy is made writable by us.
                clearBlockingFlags(destination, info)
                chmod(destination, (info.st_mode & 0o777) | 0o600)
                return .cloned
            }
            // The source was replaced by something else between the walk and the clone.
            unlink(destination)
            throw LibraryError.sourceChanged("\(source) is no longer a regular file")
        }
        let input = open(source, O_RDONLY | O_NOFOLLOW)
        guard input >= 0 else { throw PathTools.posixError("cannot open", source) }
        defer { close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, kind(of: info) == .file else {
            throw LibraryError.sourceChanged("\(source) is no longer a regular file")
        }
        try beforeCopy(Int64(info.st_size))
        let output = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard output >= 0 else { throw PathTools.posixError("cannot create", destination) }
        var succeeded = false
        defer {
            close(output)
            if !succeeded { unlink(destination) }
        }
        let capacity = 1 << 20
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            let count = read(input, buffer.baseAddress, capacity)
            if count < 0 {
                if errno == EINTR { continue }
                throw PathTools.posixError("cannot read", source)
            }
            if count == 0 { break }
            var written = 0
            while written < count {
                let result = write(output, buffer.baseAddress.map { $0 + written }, count - written)
                if result < 0 {
                    if errno == EINTR { continue }
                    throw PathTools.posixError("cannot write", destination)
                }
                written += result
            }
        }
        succeeded = true
        return .copied
    }

    /// The user flags that stop a file from being changed, renamed or removed.
    static let blockingFlags = UInt32(UF_IMMUTABLE | UF_APPEND)

    /// Clears `uchg` and `uappnd` on one entry (never following a link). Other flags stay.
    static func clearBlockingFlags(_ path: String, _ info: stat) {
        if info.st_flags & blockingFlags != 0 {
            lchflags(path, info.st_flags & ~blockingFlags)
        }
    }

    /// Removes a folder tree. Folders are made writable and locked entries unlocked first, so
    /// that a tree with read-only folders or `uchg` files (copied from a source) can go.
    static func removeTree(_ path: String) throws {
        guard let kind = entryKind(atPath: path) else { return }
        var rootInfo = stat()
        if lstat(path, &rootInfo) == 0 { clearBlockingFlags(path, rootInfo) }
        if kind == .directory, let snapshot = try? snapshot(root: path) {
            chmod(path, 0o755)
            for entry in snapshot.entries {
                let entryPath = path + "/" + entry.path
                var info = stat()
                if lstat(entryPath, &info) == 0 { clearBlockingFlags(entryPath, info) }
                if entry.kind == .directory { chmod(entryPath, 0o755) }
            }
        }
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            throw LibraryError.io("cannot remove \(path): \(error.localizedDescription)")
        }
    }
}

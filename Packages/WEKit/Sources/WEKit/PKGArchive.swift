import Foundation

/// The PKG container of Wallpaper Engine (`scene.pkg`, `gifscene.pkg`).
///
/// Layout, little-endian, the same for every version (RePKG `PackageReader.cs`):
/// ```
/// int32  length of the version string, then the string ("PKGV0001" ... "PKGV0023" were seen by others)
/// int32  entry count
/// per entry:  int32 name length, the name (UTF-8, relative path), int32 offset, int32 length
/// payload:    the files, uncompressed; an entry's offset counts from the first byte after the table
/// ```
/// The file is memory-mapped; an entry is served as a slice of the mapping, nothing is unpacked
/// unless `extract` is called.
public final class PKGArchive: Sendable {
    public struct Entry: Sendable, Equatable {
        /// The path as stored, with `/` separators on every file seen in the references.
        public let name: String
        /// Offset from the first byte after the entry table.
        public let offset: Int
        public let length: Int
        /// False when offset and length do not lie inside the file. Such an entry is listed but cannot be read.
        public let isInsideFile: Bool
        /// The position in the entry table.
        public let index: Int
    }

    public struct ExtractOptions: Sendable {
        /// Replace files that already exist. Off by default: an existing file is an error.
        public var overwrite = false
        /// Leave out entries with unsafe names, colliding names or ranges outside the file instead of failing.
        public var skipInvalidEntries = false
        /// Allow the entries to add up to more bytes than the payload holds (overlapping ranges).
        public var allowOverlappingEntries = false
        /// Bytes that must stay free on the volume after extraction.
        public var freeSpaceReserve: Int64 = 512 * 1024 * 1024

        public init() {}
    }

    public struct ExtractionReport: Sendable, Equatable {
        public struct Skipped: Sendable, Equatable {
            public let name: String
            public let reason: String
        }
        public var filesWritten = 0
        public var bytesWritten: Int64 = 0
        public var skipped: [Skipped] = []
    }

    public static let maximumVersionBytes = 32
    public static let maximumNameBytes = 4096
    public static let maximumEntryCount = 1_000_000

    /// The version string, for example "PKGV0019".
    public let version: String
    public let entries: [Entry]
    /// The position of the first payload byte in the file.
    public let dataStart: Int
    public let fileSize: Int
    public let url: URL?

    private let data: Data
    private let exactIndex: [String: Int]
    private let foldedIndex: [String: Int]

    /// Opens a package file through a memory mapping.
    public convenience init(url: URL) throws {
        try self.init(data: try readFile(url, mapped: true), url: url)
    }

    public convenience init(data: Data) throws {
        try self.init(data: data, url: nil)
    }

    private init(data: Data, url: URL?) throws {
        self.data = data
        self.url = url
        fileSize = data.count
        var reader = ByteReader(data)

        let versionLength = try reader.readInt32("PKG version length")
        guard versionLength >= 4, versionLength <= PKGArchive.maximumVersionBytes else {
            // Not a length a package can start with: show the first bytes instead.
            throw WEKitError.badMagic(expected: "PKGV", found: data.prefix(12).printableStamp)
        }
        let versionBytes = try reader.readBytes(Int(versionLength), "PKG version string")
        guard versionBytes.starts(with: Array("PKGV".utf8)) else {
            throw WEKitError.badMagic(expected: "PKGV", found: versionBytes.printableStamp)
        }
        version = String(decoding: versionBytes.prefix { $0 != 0 }, as: UTF8.self)

        let entryCount = try reader.readInt32("PKG entry count")
        guard entryCount >= 0 else { throw WEKitError.invalid("PKG entry count \(entryCount)") }
        guard entryCount <= PKGArchive.maximumEntryCount else {
            throw WEKitError.limitExceeded("PKG entry count \(entryCount), limit \(PKGArchive.maximumEntryCount)")
        }
        // Even an entry with an empty name takes twelve bytes of table.
        guard Int(entryCount) <= reader.remaining / 12 else {
            throw WEKitError.truncated("PKG entry table: \(entryCount) entries do not fit in \(reader.remaining) bytes")
        }

        struct RawEntry {
            let name: String
            let offset: Int
            let length: Int
        }
        var rawEntries: [RawEntry] = []
        rawEntries.reserveCapacity(Int(entryCount))
        for index in 0..<Int(entryCount) {
            let nameLength = try reader.readInt32("PKG entry \(index) name length")
            guard nameLength >= 0 else { throw WEKitError.invalid("PKG entry \(index): name length \(nameLength)") }
            guard nameLength <= PKGArchive.maximumNameBytes else {
                throw WEKitError.limitExceeded("PKG entry \(index): name of \(nameLength) bytes, limit \(PKGArchive.maximumNameBytes)")
            }
            let nameBytes = try reader.readBytes(Int(nameLength), "PKG entry \(index) name")
            let offset = try reader.readUInt32("PKG entry \(index) offset")
            let length = try reader.readUInt32("PKG entry \(index) length")
            rawEntries.append(RawEntry(name: String(decoding: nameBytes, as: UTF8.self), offset: Int(offset), length: Int(length)))
        }
        dataStart = reader.position
        let payloadSize = data.count - dataStart

        var built: [Entry] = []
        built.reserveCapacity(rawEntries.count)
        var exact: [String: Int] = [:]
        var folded: [String: Int] = [:]
        for (index, entry) in rawEntries.enumerated() {
            let inside = entry.offset <= payloadSize && entry.length <= payloadSize - entry.offset
            built.append(Entry(name: entry.name, offset: entry.offset, length: entry.length, isInsideFile: inside, index: index))
            let key = PKGArchive.normalized(entry.name)
            // The first entry of a name wins, as a reader that scans the table in order would find it.
            if exact[key] == nil { exact[key] = index }
            let lower = key.lowercased()
            if folded[lower] == nil { folded[lower] = index }
        }
        entries = built
        exactIndex = exact
        foldedIndex = folded
    }

    /// The number in the version string ("PKGV0019" gives 19), when it has one.
    public var versionNumber: Int? {
        let digits = version.dropFirst(4)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    /// Bytes of payload the file holds after the entry table.
    public var payloadSize: Int { fileSize - dataStart }

    /// `/` separators, no leading slash, no empty or `.` components: "\\a\\.\\b" and "./a//b" give "a/b".
    static func normalized(_ name: String) -> String {
        let text = name.replacingOccurrences(of: "\\", with: "/")
        // Nearly every name is already in this form.
        guard text.hasPrefix("/") || text.hasPrefix(".") || text.hasSuffix("/") || text.contains("//") || text.contains("/.") else {
            return text
        }
        return text.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }.joined(separator: "/")
    }

    /// Finds an entry by path. Separators are normalised, and when no entry matches exactly the
    /// comparison is repeated without regard to case, as the files come from a case-insensitive system.
    public func entry(named name: String) -> Entry? {
        let key = PKGArchive.normalized(name)
        if let index = exactIndex[key] ?? foldedIndex[key.lowercased()], index < entries.count {
            return entries[index]
        }
        return nil
    }

    public func contains(_ name: String) -> Bool { entry(named: name) != nil }

    /// The bytes of an entry as a slice of the mapped file (no copy). The slice keeps the indices of
    /// the file: use `startIndex`, not zero.
    public func data(for entry: Entry) throws -> Data {
        let payload = fileSize - dataStart
        guard entry.offset >= 0, entry.length >= 0, entry.offset <= payload, entry.length <= payload - entry.offset else {
            throw WEKitError.invalid("PKG entry \(WEKitError.quoted(entry.name)): bytes \(entry.offset)+\(entry.length) lie outside the \(payload) payload bytes of the file")
        }
        let start = data.startIndex + dataStart + entry.offset
        return data[start..<(start + entry.length)]
    }

    public func data(named name: String) throws -> Data {
        guard let entry = entry(named: name) else {
            throw WEKitError.notFound("PKG entry \(WEKitError.quoted(name))")
        }
        return try data(for: entry)
    }

    // MARK: - Extraction

    private struct PlannedFile {
        let entry: Entry
        let components: [String]
    }

    /// Writes the entries below `directory`.
    ///
    /// Nothing is created unless the whole table passes these checks (or `skipInvalidEntries` is set):
    /// every name is a relative path without `..`, drive letters or control characters; no two names
    /// collide under `SafePath.collisionKey`; no entry is both a file and a directory of another;
    /// every range lies inside the file; the entries do not add up to more than the payload; the
    /// volume has room.
    ///
    /// The files are then written into a fresh staging folder inside the destination
    /// (`.wekit-extract-<random>`), each created exclusively. A name the volume itself takes for one
    /// that is already there (its own case and normalisation rules, whatever the key above thinks)
    /// therefore fails as a collision instead of replacing a file of the same run. Only when every
    /// file is written are they moved to their places, one rename each, and the staging folder is
    /// removed. A failure before that point leaves the destination as it was.
    ///
    /// Directories are opened one component at a time without following symbolic links, so a link
    /// planted in the destination cannot redirect a write. Without `overwrite`, a name that exists in
    /// the destination is an error, found before the first file is written. With `overwrite`, the
    /// rename replaces what is there: a symbolic or hard link is replaced, never written through.
    @discardableResult
    public func extract(to directory: URL, options: ExtractOptions = ExtractOptions()) throws -> ExtractionReport {
        try extract(to: directory, options: options, collisionKey: SafePath.collisionKey)
    }

    /// `collisionKey` is a parameter so that tests can weaken the check before writing and prove
    /// that the exclusive creation in the staging folder catches what the key misses.
    func extract(to directory: URL, options: ExtractOptions, collisionKey: ([String]) -> String) throws -> ExtractionReport {
        var report = ExtractionReport()
        var planned: [PlannedFile] = []
        var fileKeys: [String: String] = [:]

        func reject(_ entry: Entry, _ error: WEKitError) throws {
            guard options.skipInvalidEntries else { throw error }
            report.skipped.append(.init(name: entry.name, reason: error.description))
        }

        for entry in entries {
            let components: [String]
            do {
                components = try SafePath.components(of: entry.name)
            } catch let error as WEKitError {
                try reject(entry, error)
                continue
            }
            guard entry.isInsideFile else {
                try reject(entry, .invalid("PKG entry \(WEKitError.quoted(entry.name)): bytes \(entry.offset)+\(entry.length) lie outside the \(payloadSize) payload bytes of the file"))
                continue
            }
            let key = collisionKey(components)
            if let earlier = fileKeys[key] {
                try reject(entry, .invalid("PKG entry \(WEKitError.quoted(entry.name)) collides with \(WEKitError.quoted(earlier))"))
                continue
            }
            fileKeys[key] = entry.name
            planned.append(PlannedFile(entry: entry, components: components))
        }

        // An entry cannot be a file and, for another entry, a directory.
        var directoryKeys: Set<String> = []
        for file in planned where file.components.count > 1 {
            for depth in 1..<file.components.count {
                directoryKeys.insert(collisionKey(Array(file.components.prefix(depth))))
            }
        }
        var accepted: [PlannedFile] = []
        for file in planned {
            if directoryKeys.contains(collisionKey(file.components)) {
                try reject(file.entry, .invalid("PKG entry \(WEKitError.quoted(file.entry.name)) is also used as a directory by another entry"))
            } else {
                accepted.append(file)
            }
        }

        let total = accepted.reduce(Int64(0)) { $0 + Int64($1.entry.length) }
        if !options.allowOverlappingEntries, total > Int64(payloadSize) {
            throw WEKitError.invalid("the PKG entries add up to \(total) bytes but the file holds \(payloadSize): overlapping entries are refused")
        }

        let destinationExisted = FileManager.default.fileExists(atPath: directory.path)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw WEKitError.io("cannot create \(directory.path): \(error.localizedDescription)")
        }
        var finished = false
        defer {
            // A destination made for a run that failed is not left behind (rmdir removes it only when empty).
            if !finished, !destinationExisted { rmdir(directory.path) }
        }
        if let available = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            let needed = total + max(0, options.freeSpaceReserve)
            guard Int64(available) >= needed else {
                throw WEKitError.io("not enough free space in \(directory.path): \(available) bytes available, \(total) to write plus a reserve of \(options.freeSpaceReserve)")
            }
        }

        let root = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else {
            throw WEKitError.io("cannot open \(directory.path): \(String(cString: strerror(errno)))")
        }
        defer { close(root) }

        // 1. The destination is looked at before anything is written: a name that is already there
        //    (unless it may be replaced) or a symbolic link among the directories ends the run here.
        for file in accepted {
            try PKGArchive.checkDestination(components: file.components, below: root, entryName: file.entry.name, overwrite: options.overwrite)
        }

        // 2. Everything is written into a fresh folder, where an existing name can only come from
        //    this run.
        let stagingName = ".wekit-extract-\(UUID().uuidString)"
        guard mkdirat(root, stagingName, 0o700) == 0 else {
            throw WEKitError.io("cannot create a staging folder in \(directory.path): \(String(cString: strerror(errno)))")
        }
        defer { try? FileManager.default.removeItem(at: directory.appendingPathComponent(stagingName, isDirectory: true)) }
        let staging = openat(root, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard staging >= 0 else {
            throw WEKitError.io("cannot open the staging folder in \(directory.path): \(String(cString: strerror(errno)))")
        }
        defer { close(staging) }

        var staged: [PlannedFile] = []
        for file in accepted {
            let bytes = try data(for: file.entry)
            do {
                try PKGArchive.stage(bytes, components: file.components, below: staging, entryName: file.entry.name)
                staged.append(file)
            } catch let error as WEKitError {
                // Only a collision on the volume is something `skipInvalidEntries` may pass over; a
                // full disk or a permission problem ends the run.
                guard case .invalid = error else { throw error }
                try reject(file.entry, error)
            }
        }

        // 3. Every file is moved to its place.
        for file in staged {
            try PKGArchive.move(components: file.components, from: staging, to: root, entryName: file.entry.name, overwrite: options.overwrite)
            report.filesWritten += 1
            report.bytesWritten += Int64(file.entry.length)
        }
        finished = true
        return report
    }

    private enum Place {
        case staging, destination
    }

    /// Opens the directories `components` name below the open directory `root`, one at a time and
    /// never through a symbolic link, creating them when `create` is set. The caller closes the
    /// result. Returns nil when `create` is off and a directory does not exist.
    private static func openDirectories(_ components: ArraySlice<String>, below root: Int32, create: Bool,
                                        in place: Place, entryName: String) throws -> Int32? {
        var current = dup(root)
        guard current >= 0 else { throw WEKitError.io("cannot duplicate a directory descriptor: \(String(cString: strerror(errno)))") }
        for component in components {
            if create, mkdirat(current, component, 0o755) != 0, errno != EEXIST {
                let code = errno
                close(current)
                throw WEKitError.io("cannot create the directory \(WEKitError.quoted(component)) for \(WEKitError.quoted(entryName)): \(String(cString: strerror(code)))")
            }
            let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(current)
            guard next >= 0 else {
                if code == ENOENT, !create { return nil }
                if code == ELOOP || code == ENOTDIR {
                    switch place {
                    case .staging:
                        // Nothing but this run writes there: the name is taken by a file of another entry.
                        throw WEKitError.invalid("PKG entry \(WEKitError.quoted(entryName)): on this volume the directory \(WEKitError.quoted(component)) has the same name as a file of another entry")
                    case .destination:
                        throw WEKitError.unsafePath(name: entryName, reason: "\(WEKitError.quoted(component)) in the destination is a symbolic link or not a directory")
                    }
                }
                throw WEKitError.io("cannot open the directory \(WEKitError.quoted(component)) for \(WEKitError.quoted(entryName)): \(String(cString: strerror(code)))")
            }
            current = next
        }
        return current
    }

    /// Writes one file into the staging folder. The file is created exclusively; a name that is
    /// already there belongs to another entry of the same package and is reported as `invalid`.
    private static func stage(_ bytes: Data, components: [String], below staging: Int32, entryName: String) throws {
        guard let fileName = components.last else {
            throw WEKitError.unsafePath(name: entryName, reason: "the name has no file name")
        }
        guard let folder = try openDirectories(components.dropLast(), below: staging, create: true, in: .staging, entryName: entryName) else {
            throw WEKitError.io("cannot open the staging folder for \(WEKitError.quoted(entryName))")
        }
        defer { close(folder) }

        let descriptor = openat(folder, fileName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            let code = errno
            if code == EEXIST {
                throw WEKitError.invalid("PKG entry \(WEKitError.quoted(entryName)) has the same name as another entry on this volume (the names differ only in case or Unicode form)")
            }
            throw WEKitError.io("cannot create \(WEKitError.quoted(entryName)): \(String(cString: strerror(code)))")
        }
        defer { close(descriptor) }

        do {
            try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                guard let base = buffer.baseAddress else { return }
                var written = 0
                while written < buffer.count {
                    let chunk = min(buffer.count - written, 8 * 1024 * 1024)
                    let result = Darwin.write(descriptor, base + written, chunk)
                    if result < 0 {
                        if errno == EINTR { continue }
                        throw WEKitError.io("cannot write \(WEKitError.quoted(entryName)): \(String(cString: strerror(errno)))")
                    }
                    if result == 0 {
                        throw WEKitError.io("cannot write \(WEKitError.quoted(entryName)): the file system accepted no bytes")
                    }
                    written += result
                }
            }
        } catch {
            // A half-written file is not kept.
            unlinkat(folder, fileName, 0)
            throw error
        }
    }

    /// Looks at the place a file will be moved to, without changing anything: a symbolic link
    /// or a file among its directories is refused, and so is an existing name unless `overwrite` is set.
    private static func checkDestination(components: [String], below root: Int32, entryName: String, overwrite: Bool) throws {
        guard let fileName = components.last else {
            throw WEKitError.unsafePath(name: entryName, reason: "the name has no file name")
        }
        guard let folder = try openDirectories(components.dropLast(), below: root, create: false, in: .destination, entryName: entryName) else {
            return
        }
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, fileName, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            let code = errno
            if code == ENOENT { return }
            throw WEKitError.io("cannot look at \(WEKitError.quoted(entryName)) in the destination: \(String(cString: strerror(code)))")
        }
        guard overwrite else {
            throw WEKitError.io("\(WEKitError.quoted(entryName)) already exists in the destination (overwriting is off)")
        }
        guard info.st_mode & S_IFMT != S_IFDIR else {
            throw WEKitError.io("cannot replace \(WEKitError.quoted(entryName)): a directory of that name is in the destination")
        }
    }

    /// Moves one staged file to its place with a rename, which replaces a symbolic or hard link at
    /// the target instead of writing through it. Without `overwrite` the rename is exclusive.
    private static func move(components: [String], from staging: Int32, to root: Int32, entryName: String, overwrite: Bool) throws {
        guard let fileName = components.last else {
            throw WEKitError.unsafePath(name: entryName, reason: "the name has no file name")
        }
        guard let source = try openDirectories(components.dropLast(), below: staging, create: false, in: .staging, entryName: entryName) else {
            throw WEKitError.io("the staged copy of \(WEKitError.quoted(entryName)) disappeared")
        }
        defer { close(source) }
        guard let target = try openDirectories(components.dropLast(), below: root, create: true, in: .destination, entryName: entryName) else {
            throw WEKitError.io("cannot open the destination directory of \(WEKitError.quoted(entryName))")
        }
        defer { close(target) }

        if overwrite {
            guard renameat(source, fileName, target, fileName) == 0 else {
                throw WEKitError.io("cannot replace \(WEKitError.quoted(entryName)): \(String(cString: strerror(errno)))")
            }
            return
        }
        if renameatx_np(source, fileName, target, fileName, UInt32(RENAME_EXCL)) == 0 { return }
        var code = errno
        if code == ENOTSUP || code == EINVAL {
            // A file system without exclusive renames: look, then rename.
            var info = stat()
            if fstatat(target, fileName, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                code = EEXIST
            } else if renameat(source, fileName, target, fileName) == 0 {
                return
            } else {
                code = errno
            }
        }
        if code == EEXIST {
            throw WEKitError.io("\(WEKitError.quoted(entryName)) already exists in the destination (overwriting is off)")
        }
        throw WEKitError.io("cannot move \(WEKitError.quoted(entryName)) into the destination: \(String(cString: strerror(code)))")
    }
}

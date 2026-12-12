import Foundation

/// The only door to Steam's folders.
///
/// The gate owns the allow-list. A path inside a Steam folder becomes a `Location` only by passing
/// `location(in:_:)`, and `Location` has no public initialiser, so code outside this file cannot
/// make one for a path that is not on the list. Every read of a Steam file in this package is a
/// method of the gate that takes a `Location`. There is no method that writes.
///
/// What is on the list (relative to the Steam root, to the folder inside the client bundle and to
/// every library folder named by `libraryfolders.vdf`):
///
/// | Rule | Path | Use |
/// |---|---|---|
/// | `libraryFolders` | `steamapps/libraryfolders.vdf` (Steam root only) | where the library folders are |
/// | `workshopManifest` | `steamapps/workshop/appworkshop_431960.acf` | which items Steam calls installed |
/// | `workshopContent` | `steamapps/workshop/content/431960/` and below | downloaded Workshop items |
/// | `depotContent` | `steamapps/content/app_431960/` and below | `item_<id>` and `depot_431961` |
/// | `downloadLog` | `logs/content_log.txt`, `logs/workshop_log.txt`, `logs/console_log.txt` (Steam root only) | is a download still running, has it ended |
/// | `workshopDownloads` | `steamapps/workshop/downloads/431960/<id>` and below | what the client is downloading now: names and sizes only, no file is opened |
/// | `appManifest` | `steamapps/appmanifest_431960.acf` | is the row of app 431960 installed, which build |
/// | `rowInstall` | `steamapps/common/wallpaper_engine` and below | the installed row: a second source of the base installation |
///
/// The last three and the reading of the whole Workshop manifest (`WorkshopItemDetails` too) came
/// with the amendment of 2026-12-02 (`docs/02-architecture.md`): the Steam client on this Mac keeps
/// the owner's subscriptions itself. The subscribing account that the manifest names is never
/// kept, logged or stored (`WorkshopManifest`).
///
/// `console_log.txt` is on the list since real downloads were seen on this Mac (2026-11-28): the
/// client writes the end of `download_depot` there and nowhere else. Of that log only the lines
/// about depot downloads are looked at (`SteamLogSignals.readConsoleLog`); nothing else of it is
/// kept, shown or stored.
///
/// `docs/02-architecture.md` also lists `registry.vdf`, `config/loginusers.vdf` and the two
/// `appcache` files. The library has no use for them, so this gate does not open them.
public struct SteamGate: Sendable {
    public static let appID = "431960"
    public static let baseDepotID = "431961"
    /// The folder name of the installed row below `steamapps/common` (the `installdir` of app 431960).
    public static let rowInstallFolderName = "wallpaper_engine"

    /// The three logs of the allow-list.
    public enum Log: String, Sendable, CaseIterable { case workshop = "workshop_log.txt", content = "content_log.txt", console = "console_log.txt" }
    /// The second place where the client can put `steamapps`: inside its own bundle.
    public static let bundleInternalComponents = ["Steam.AppBundle", "Steam", "Contents", "MacOS"]

    public enum RootKind: String, Sendable, Codable { case steamRoot, bundleInternal, libraryFolder }

    /// A folder below which the allow-list applies.
    public struct Root: Sendable, Hashable, Codable {
        /// Canonical (links resolved).
        public let path: String
        public let kind: RootKind
    }

    public enum Rule: String, Sendable, Codable {
        case libraryFolders, workshopManifest, workshopContent, depotContent, downloadLog
        /// `steamapps/workshop/downloads/431960/…`: sizes only.
        case workshopDownloads
        /// `steamapps/appmanifest_431960.acf`.
        case appManifest
        /// `steamapps/common/wallpaper_engine/…`: the installed row of app 431960.
        case rowInstall

        public var isContent: Bool { self == .workshopContent || self == .depotContent }
        /// How many path components name the content folder itself.
        var contentBaseDepth: Int { self == .workshopContent ? 4 : 3 }
    }

    /// A path that passed the allow-list.
    public struct Location: Sendable, Hashable, CustomStringConvertible {
        public let root: Root
        public let components: [String]
        public let rule: Rule

        fileprivate init(root: Root, components: [String], rule: Rule) {
            self.root = root
            self.components = components
            self.rule = rule
        }

        /// For display and for records. Opening it is the gate's business.
        public var path: String { root.path + "/" + components.joined(separator: "/") }
        public var description: String { path }
        public var name: String { components.last ?? "" }
        /// True for `…/content/431960` or `…/app_431960` itself, false for what lies inside.
        public var isContentBase: Bool { rule.isContent && components.count == rule.contentBaseDepth }
        /// True for an item or depot folder directly inside a content folder.
        public var isContentEntry: Bool { rule.isContent && components.count == rule.contentBaseDepth + 1 }
        /// True for the install folder of the row itself (`…/common/wallpaper_engine`).
        public var isRowInstallFolder: Bool { rule == .rowInstall && components.count == 3 }
        /// True for the folder of one item inside the client's downloads folder.
        public var isDownloadEntry: Bool { rule == .workshopDownloads && components.count == 5 }
    }

    public enum Classification: Sendable, Equatable {
        /// The path is not inside any Steam folder this gate knows.
        case outside
        case allowed(Location)
        /// Inside a Steam folder and not on the allow-list.
        case denied(String)
    }

    public enum EntryKind: Sendable, Equatable { case absent, file, directory, symlink, other }

    /// The roots that are searched for downloads.
    public private(set) var roots: [Root]
    /// Steam folders that are protected by the allow-list but not searched (the real Steam folder,
    /// when the gate was pointed at another root).
    public private(set) var guardedRoots: [Root]

    public static var defaultSteamRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Steam", isDirectory: true)
    }

    /// The gate for the Steam installation of this account.
    public static var standard: SteamGate { SteamGate(steamRoot: defaultSteamRoot) }

    /// No file is touched here. Library folders are added by `addLibraryFolders()`.
    public init(steamRoot: URL, alsoGuard: [URL] = [SteamGate.defaultSteamRoot]) {
        let rootPath = PathTools.canonical(steamRoot)
        roots = SteamGate.pair(rootPath)
        var guarded: [Root] = []
        for url in alsoGuard {
            let path = PathTools.canonical(url)
            if PathTools.comparisonKey(path) != PathTools.comparisonKey(rootPath) {
                guarded += SteamGate.pair(path)
            }
        }
        guardedRoots = guarded
    }

    private static func pair(_ rootPath: String) -> [Root] {
        [Root(path: rootPath, kind: .steamRoot),
         Root(path: rootPath + "/" + bundleInternalComponents.joined(separator: "/"), kind: .bundleInternal)]
    }

    public var steamRoot: Root { roots[0] }

    // MARK: The allow-list

    private static func rule(for kind: RootKind, _ components: [String]) -> Rule? {
        for component in components {
            if component.isEmpty || component == "." || component == ".." { return nil }
            if component.utf8.contains(where: { $0 == 0x2F || $0 == 0 }) { return nil }
        }
        let lower = components.map { $0.lowercased() }
        if kind == .steamRoot {
            if lower == ["steamapps", "libraryfolders.vdf"] { return .libraryFolders }
            if lower == ["logs", "content_log.txt"] || lower == ["logs", "workshop_log.txt"] || lower == ["logs", "console_log.txt"] { return .downloadLog }
        }
        if lower == ["steamapps", "workshop", "appworkshop_\(appID).acf"] { return .workshopManifest }
        if lower.count >= 4, Array(lower[0..<4]) == ["steamapps", "workshop", "content", appID] { return .workshopContent }
        if lower.count >= 3, Array(lower[0..<3]) == ["steamapps", "content", "app_\(appID)"] { return .depotContent }
        if lower.count >= 4, Array(lower[0..<4]) == ["steamapps", "workshop", "downloads", appID] { return .workshopDownloads }
        if lower == ["steamapps", "appmanifest_\(appID).acf"] { return .appManifest }
        if lower.count >= 3, Array(lower[0..<3]) == ["steamapps", "common", rowInstallFolderName] { return .rowInstall }
        return nil
    }

    /// The location of `relative` below one of this gate's roots, when the allow-list has it.
    public func location(in root: Root, _ relative: String) throws -> Location {
        guard roots.contains(root) || guardedRoots.contains(root) else {
            throw LibraryError.steamAccessDenied("\(root.path) is not a Steam folder of this gate")
        }
        let components = relative.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let rule = SteamGate.rule(for: root.kind, components) else {
            throw LibraryError.steamAccessDenied("\(relative) is not on the allow-list")
        }
        return Location(root: root, components: components, rule: rule)
    }

    // MARK: The places of the allow-list, by name
    //
    // So that code outside this file never spells a path inside a Steam folder.

    /// `steamapps/workshop/appworkshop_431960.acf` of a root.
    public func workshopManifestLocation(in root: Root) -> Location? {
        try? location(in: root, "steamapps/workshop/appworkshop_\(SteamGate.appID).acf")
    }

    /// `steamapps/appmanifest_431960.acf` of a root.
    public func appManifestLocation(in root: Root) -> Location? {
        try? location(in: root, "steamapps/appmanifest_\(SteamGate.appID).acf")
    }

    /// The install folder of the row in a root.
    public func rowInstallLocation(in root: Root) -> Location? {
        try? location(in: root, "steamapps/common/\(SteamGate.rowInstallFolderName)")
    }

    /// The client's downloads folder of app 431960 in a root.
    public func workshopDownloadsLocation(in root: Root) -> Location? {
        try? location(in: root, "steamapps/workshop/downloads/\(SteamGate.appID)")
    }

    /// The folder of downloaded Workshop items in a root.
    public func workshopContentLocation(in root: Root) -> Location? {
        try? location(in: root, "steamapps/workshop/content/\(SteamGate.appID)")
    }

    /// One of the three logs (Steam root only).
    public func logLocation(_ log: Log) -> Location? {
        try? location(in: steamRoot, "logs/" + log.rawValue)
    }

    /// A child of a content location (an item folder, a file inside an item).
    public func child(of location: Location, named name: String) throws -> Location {
        guard location.rule.isContent else {
            throw LibraryError.steamAccessDenied("\(location.path) is not a content folder")
        }
        let components = location.components + [name]
        guard SteamGate.rule(for: location.root.kind, components) == location.rule else {
            throw LibraryError.steamAccessDenied("\(name) is not a usable name inside \(location.path)")
        }
        return Location(root: location.root, components: components, rule: location.rule)
    }

    /// Says where an arbitrary path stands: outside every Steam folder, on the allow-list, or
    /// inside a Steam folder and off the list. Links in the path are resolved first, so a link
    /// that leads into the Steam folder is judged by where it leads.
    public func classify(_ url: URL) -> Classification {
        let path = PathTools.canonical(url)
        let candidates = (roots + guardedRoots).sorted { $0.path.count > $1.path.count }
        for root in candidates where PathTools.isInside(path, folder: root.path) {
            let rootComponents = root.path.split(separator: "/", omittingEmptySubsequences: true)
            let pathComponents = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            let relative = Array(pathComponents.dropFirst(rootComponents.count))
            if let rule = SteamGate.rule(for: root.kind, relative) {
                return .allowed(Location(root: root, components: relative, rule: rule))
            }
            if root.kind == .bundleInternal { continue }
            return .denied("\(path) is inside a Steam folder and not on the allow-list")
        }
        return .outside
    }

    /// Throws unless `url` is outside every Steam folder of this gate (the Steam root, the folder
    /// inside the client bundle, the guarded folders and every library folder that
    /// `addLibraryFolders()` added). For everything this package writes.
    public func requireOutside(_ url: URL, what: String) throws {
        if classify(url) != .outside {
            throw LibraryError.steamAccessDenied("\(what) must not be inside a Steam folder: \(url.path)")
        }
    }

    /// A Steam folder of this gate that is `url` itself or lies inside it, if there is one. A
    /// folder that holds a Steam folder must not be copied as a whole.
    public func steamFolder(inside url: URL) -> Root? {
        let path = PathTools.canonical(url)
        return (roots + guardedRoots).first { PathTools.isInside($0.path, folder: path) }
    }

    // MARK: Reading

    public func entryKind(_ location: Location) -> EntryKind {
        guard let kind = FileTree.entryKind(atPath: location.path) else { return .absent }
        switch kind {
        case .file: return .file
        case .directory: return .directory
        case .symlink: return .symlink
        case .other: return .other
        }
    }

    private func openRegularFile(_ location: Location) throws -> (descriptor: Int32, size: Int64) {
        // O_NOFOLLOW: a link planted under an allowed name is not followed to another file.
        let descriptor = open(location.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot open", location.path) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            throw LibraryError.steamAccessDenied("\(location.path) is not a regular file")
        }
        return (descriptor, Int64(info.st_size))
    }

    private func readBytes(_ descriptor: Int32, offset: Int64, count: Int, path: String) throws -> Data {
        var data = Data(count: count)
        var total = 0
        while total < count {
            let result = data.withUnsafeMutableBytes { buffer in
                pread(descriptor, buffer.baseAddress.map { $0 + total }, count - total, off_t(offset) + off_t(total))
            }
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

    /// The whole text of `libraryfolders.vdf`, of the Workshop manifest or of the app manifest.
    public func readText(_ location: Location, maximumBytes: Int = 8 * 1024 * 1024) throws -> String {
        guard location.rule == .libraryFolders || location.rule == .workshopManifest || location.rule == .appManifest else {
            throw LibraryError.steamAccessDenied("\(location.path) is not a file this gate reads as a whole")
        }
        let (descriptor, size) = try openRegularFile(location)
        defer { close(descriptor) }
        guard size <= Int64(maximumBytes) else {
            throw LibraryError.invalid("\(location.path) is larger than \(maximumBytes) bytes")
        }
        let data = try readBytes(descriptor, offset: 0, count: Int(size), path: location.path)
        return String(decoding: data, as: UTF8.self)
    }

    /// The last lines of one of the download logs. The first line is dropped when the read
    /// started in the middle of it.
    public func readTail(_ location: Location, maximumBytes: Int = 256 * 1024) throws -> String {
        guard location.rule == .downloadLog else {
            throw LibraryError.steamAccessDenied("\(location.path) is not a download log")
        }
        let (descriptor, size) = try openRegularFile(location)
        defer { close(descriptor) }
        let count = Int(min(size, Int64(maximumBytes)))
        let data = try readBytes(descriptor, offset: size - Int64(count), count: count, path: location.path)
        var text = String(decoding: data, as: UTF8.self)
        if Int64(count) < size, let lineBreak = text.firstIndex(where: \.isNewline) {
            text = String(text[text.index(after: lineBreak)...])
        }
        return text
    }

    /// The last bytes of one of the download logs, and whether they are the whole file. When they
    /// are not, the first (cut) line is dropped.
    func readTailBytes(_ location: Location, maximumBytes: Int) throws -> (bytes: [UInt8], isWhole: Bool) {
        guard location.rule == .downloadLog else {
            throw LibraryError.steamAccessDenied("\(location.path) is not a download log")
        }
        let (descriptor, size) = try openRegularFile(location)
        defer { close(descriptor) }
        let count = Int(min(size, Int64(max(0, maximumBytes))))
        let data = try readBytes(descriptor, offset: size - Int64(count), count: count, path: location.path)
        var bytes = [UInt8](data)
        let isWhole = Int64(count) >= size
        if !isWhole {
            if let lineBreak = bytes.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                bytes.removeSubrange(0...lineBreak)
            } else {
                bytes.removeAll()
            }
        }
        return (bytes, isWhole)
    }

    /// The names inside a content folder, sorted. Links are listed like everything else and are
    /// recognised by `entryKind`.
    public func children(of location: Location) throws -> [Location] {
        guard location.rule.isContent else {
            throw LibraryError.steamAccessDenied("\(location.path) is not a content folder")
        }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: location.path)
        } catch {
            throw LibraryError.io("cannot list \(location.path): \(error.localizedDescription)")
        }
        return names.sorted().compactMap { try? child(of: location, named: $0) }
    }

    func snapshot(of location: Location) throws -> TreeSnapshot {
        guard (location.rule.isContent && !location.isContentBase) || location.isRowInstallFolder else {
            throw LibraryError.steamAccessDenied("\(location.path) is not an item or depot folder")
        }
        return try FileTree.snapshot(root: location.path)
    }

    /// The folder of a downloaded item or depot, or the install folder of the row, for the
    /// importer. Nothing else has one.
    public func contentFolderURL(_ location: Location) throws -> URL {
        guard location.isContentEntry || location.isRowInstallFolder else {
            throw LibraryError.steamAccessDenied("\(location.path) is not an item or depot folder")
        }
        return URL(fileURLWithPath: location.path, isDirectory: true)
    }

    /// What lies in one item's folder of the client's downloads: how many files, how many bytes
    /// and when the newest of them changed. Names and sizes only (`lstat`); no file is opened and
    /// no link is followed. Steam preallocates files, so the bytes say nothing about progress.
    public struct DownloadFolder: Sendable, Equatable, Codable {
        public var workshopID: String
        public var fileCount: Int
        public var bytes: Int64
        /// Seconds since 1970.
        public var newestChange: Double
    }

    /// The item folders of the client's downloads folder in a root, sorted by id. A name that is
    /// not a Workshop id, a link and a file are passed over.
    public func downloadFolders(in root: Root) -> [DownloadFolder] {
        guard let base = workshopDownloadsLocation(in: root), entryKind(base) == .directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return [] }
        var found: [DownloadFolder] = []
        for name in names.sorted() {
            guard let id = WorkshopID.normalize(name), id == name,
                  let entry = try? location(in: root, base.components.joined(separator: "/") + "/" + name),
                  entry.isDownloadEntry, entryKind(entry) == .directory,
                  let snapshot = try? FileTree.snapshot(root: entry.path) else { continue }
            found.append(DownloadFolder(workshopID: id, fileCount: snapshot.fileCount, bytes: snapshot.totalBytes, newestChange: snapshot.newestChange))
        }
        return found
    }

    // MARK: Library folders

    /// Reads `steamapps/libraryfolders.vdf` and adds every other library folder it names as a
    /// root. Returns notes about what could not be used.
    @discardableResult
    public mutating func addLibraryFolders() -> [String] {
        var notes: [String] = []
        let primary = roots[0]
        guard let location = try? self.location(in: primary, "steamapps/libraryfolders.vdf") else { return notes }
        switch entryKind(location) {
        case .absent:
            notes.append("steamapps/libraryfolders.vdf does not exist; only the Steam root is searched")
            return notes
        case .file:
            break
        default:
            notes.append("steamapps/libraryfolders.vdf is not a regular file; ignored")
            return notes
        }
        let paths: [String]
        do {
            paths = SteamLibraryFolders.paths(from: try VDF.parse(try readText(location)))
        } catch {
            notes.append("steamapps/libraryfolders.vdf could not be read: \(error)")
            return notes
        }
        for raw in paths {
            guard raw.hasPrefix("/") else {
                notes.append("library folder \(raw) is not an absolute path; ignored")
                continue
            }
            let path = PathTools.canonical(raw)
            // A library folder that holds the home folder (`/`, `/Users`) would make every place
            // a "Steam folder"; Steam never puts a library there.
            if PathTools.isInside(PathTools.canonical(FileManager.default.homeDirectoryForCurrentUser), folder: path) {
                notes.append("library folder \(path) holds the home folder; ignored")
                continue
            }
            let key = PathTools.comparisonKey(path)
            if (roots + guardedRoots).contains(where: { PathTools.comparisonKey($0.path) == key }) { continue }
            guard FileTree.entryKind(atPath: path) == .directory else {
                notes.append("library folder \(path) is not there (a disk that is not connected?)")
                continue
            }
            roots.append(Root(path: path, kind: .libraryFolder))
        }
        return notes
    }
}

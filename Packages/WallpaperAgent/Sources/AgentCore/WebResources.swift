import CryptoKit
import Foundation
import WEKit

/// Who a web wallpaper is, for the web engine: the origin its files are served under and the
/// identifier of its own storage. Both are derived from the item key, so two wallpapers never
/// share an origin or a store, and the same wallpaper gets the same ones after a restart.
public struct WebItemIdentity: Equatable, Sendable {
    /// The scheme the item folder is served under. Never `file`.
    public static let scheme = "dgitem"

    /// The name of the folder for an item of the library (`library/items/<item key>/`), otherwise
    /// `path-` and a digest of the folder's real path.
    public let itemKey: String
    /// The host part of the origin: `item-` and a digest of the item key.
    public let host: String
    /// Identifier of the wallpaper's persistent web data store.
    public let storeIdentifier: UUID

    public var origin: String { "\(Self.scheme)://\(host)" }

    /// The key is taken from where the item lies, never from what its `project.json` says: an item
    /// could otherwise name another item's Workshop id and read that item's storage.
    public static func derive(folder: URL, libraryItems: URL?, runtimeDirectory: URL) -> WebItemIdentity {
        let real = SafePath.canonicalPath(folder)
        var key = "path-" + String(digest(real).prefix(16))
        if let libraryItems {
            let library = SafePath.canonicalPath(libraryItems)
            let parent = (real as NSString).deletingLastPathComponent
            let name = (real as NSString).lastPathComponent
            if parent == library, isPlainName(name) { key = name }
        }
        return WebItemIdentity(itemKey: key, runtimeDirectory: runtimeDirectory)
    }

    public init(itemKey: String, runtimeDirectory: URL) {
        self.itemKey = itemKey
        host = "item-" + String(Self.digest(itemKey).prefix(20))
        // The run-time directory is part of the identifier, so an agent started with a throw-away
        // directory never opens the stores of the real one.
        let seed = "driftglass-web-store\n\(SafePath.canonicalPath(runtimeDirectory))\n\(itemKey)"
        var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50  // version 5 layout: a name-based identifier
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        storeIdentifier = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                                      bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The URL of a file of the item, given its path relative to the item folder.
    public func url(forRelativePath components: [String]) -> URL? {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = host
        parts.path = "/" + components.joined(separator: "/")
        return parts.url
    }

    /// The path of `file` relative to `folder`, when it lies inside it.
    public static func relativeComponents(of file: URL, in folder: URL) -> [String]? {
        let root = folder.standardizedFileURL.pathComponents
        let path = file.standardizedFileURL.pathComponents
        guard path.count > root.count, Array(path.prefix(root.count)) == root else { return nil }
        return Array(path.dropFirst(root.count))
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isPlainName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 128, name != ".", name != ".." else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == ".")
        }
    }
}

// MARK: - Paths

public enum WebResourceError: Error, Equatable, Sendable {
    /// The request cannot be understood (a broken escape, a control character). HTTP 400.
    case badRequest(String)
    /// The path leaves the item folder, or names something that is not a file. HTTP 403.
    case forbidden(String)
    /// HTTP 404.
    case notFound

    public var status: Int {
        switch self {
        case .badRequest: return 400
        case .forbidden: return 403
        case .notFound: return 404
        }
    }

    public var reason: String {
        switch self {
        case .badRequest(let reason): return "bad request: \(reason)"
        case .forbidden(let reason): return "refused: \(reason)"
        case .notFound: return "not found"
        }
    }
}

/// A second, read-only root for a web wallpaper (capability `preset-files`): the folder of a
/// Workshop preset, whose own `files/` hold what the preset's property values name
/// (`"files/picture.png"`). A request under `files/` that the item folder does not answer is
/// answered from here; nothing else of the preset's folder is ever served.
public struct WebPresetFiles: Equatable, Sendable {
    /// The first path component of a request that may be answered from the preset.
    public static let prefix = "files"

    /// The folder that is served under `files/`: what follows `files/` in a request is resolved
    /// in it, so nothing of the preset outside this folder can be named, also not through a
    /// symbolic link inside it.
    public let filesFolder: URL

    public init(filesFolder: URL) {
        self.filesFolder = filesFolder.standardizedFileURL
    }

    /// From the `presetRoot` of a `set`. It names the preset's folder, the one that holds
    /// `files/`; a path whose last component is `files` and that holds no `files` of its own is
    /// taken as that folder itself, so that both readings of "the preset root" work.
    public init(presetRoot: URL) {
        let folder = presetRoot.standardizedFileURL
        let inner = folder.appendingPathComponent(Self.prefix, isDirectory: true)
        var info = stat()
        if lstat(inner.path, &info) != 0, folder.lastPathComponent.lowercased() == Self.prefix {
            self.init(filesFolder: folder)
        } else {
            self.init(filesFolder: inner)
        }
    }

    /// True while the folder is there as a real folder. A preset without it serves nothing,
    /// which is no error (some presets hold values only); a symbolic link in its place is never
    /// followed.
    public var isServable: Bool { Self.isRealFolder(filesFolder) }

    /// Round 2 of 1.0.0: the preset's `directories/`, beside its `files/`: what the values of
    /// its `directory` properties name (`"directories/pictures"`). Served the same way, under
    /// the first path component `directories`.
    public static let directoriesPrefix = "directories"
    public var directoriesFolder: URL {
        filesFolder.deletingLastPathComponent().appendingPathComponent(Self.directoriesPrefix, isDirectory: true)
    }

    /// The folder a request under `prefix` (`files` or `directories`, lower case) is resolved
    /// in, when it is there as a real folder; nil otherwise.
    public func folder(forPrefix prefix: String) -> URL? {
        let folder: URL
        switch prefix {
        case Self.prefix: folder = filesFolder
        case Self.directoriesPrefix: folder = directoriesFolder
        default: return nil
        }
        return Self.isRealFolder(folder) ? folder : nil
    }

    static func isRealFolder(_ folder: URL) -> Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    /// The regular files below `directories/<relative>` of the preset, as addresses the item
    /// scheme serves (`PresetAddress`), sorted, at most `limit`: what a page is handed for a
    /// `directory` property. Nothing outside the folder is listed: a symbolic link is skipped,
    /// whatever it points to, and so is everything whose name starts with a dot.
    public func directoryListing(address: String, limit: Int = 2000) -> [String] {
        guard let relative = PresetAddress.relativePath(ofAddress: address),
              let rest = WebPathResolver.presetRemainder(relative), rest.prefix == Self.directoriesPrefix,
              let root = folder(forPrefix: Self.directoriesPrefix) else { return [] }
        let resolved = SafePath.resolve(rest.remainder, in: root)
        guard let folder = resolved.url, Self.isRealFolder(folder) else { return [] }
        let base = folder.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { continue }
            // A link is no file of the folder, wherever it points (the walk does not follow one).
            if values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            let inside = String(path.dropFirst(base.count + 1))
            found.append(PresetAddress.encoded(Self.directoriesPrefix + "/" + rest.remainder + "/" + inside))
            if found.count >= limit * 4 { break }
        }
        return Array(found.sorted().prefix(limit))
    }
}

/// A `directory` property whose value names a folder of the preset: the address of the folder,
/// and whether the page is handed all of its files (`"mode": "fetchall"`, Wallpaper Engine's
/// `userDirectoryFilesAddedOrChanged`) or asks for one at a time (`"ondemand"`,
/// `wallpaperRequestRandomFileForProperty`).
public struct PresetDirectory: Equatable, Sendable {
    public var address: String
    public var fetchAll: Bool
    /// Round 3 of 1.0.0: the absolute path of a folder the owner chose (`WebUserFiles`); nil for
    /// a folder of the preset.
    public var userFolder: String?

    public init(address: String, fetchAll: Bool, userFolder: String? = nil) {
        self.address = address
        self.fetchAll = fetchAll
        self.userFolder = userFolder
    }
}

/// The value of a preset's `file` or `directory` property as the page gets it (round 2 of
/// 1.0.0): an address relative to the page that the item scheme serves from the preset's folder,
/// `files/picture.png` or `directories/pictures`, percent-encoded component by component. A
/// page that asks for it relatively gets the file; one that builds `'file:///' + value`, as
/// Wallpaper Engine's own guide does, is helped by the page script that turns exactly such
/// addresses into the relative ones (`WebScripts.presetAddresses`).
public enum PresetAddress {
    /// The address for what a preset wrote, or nil when that is not a path inside the preset's
    /// `files/` (for a `file` property) or `directories/` (for a `directory` property): an
    /// absolute path of the Windows PC it was made on, `..`, a drive letter, a control
    /// character, or another folder.
    public static func address(forPresetValue text: String, directory: Bool) -> String? {
        relative(forPresetValue: text, directory: directory).map(encoded)
    }

    /// The same path as plain text (`files/my picture.png`): what is kept as the property's
    /// value, shown in the status and saved. `encoded` makes the address of it.
    public static func relative(forPresetValue text: String, directory: Bool) -> String? {
        let prefix = directory ? WebPresetFiles.directoriesPrefix : WebPresetFiles.prefix
        // A preset written on Windows may use either separator.
        let unified = text.replacingOccurrences(of: "\\", with: "/")
        guard !unified.isEmpty, unified.utf8.count <= 1024, !unified.hasPrefix("/"),
              !unified.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        let parts = unified.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == prefix,
              parts.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains(":") }) else { return nil }
        return ([prefix] + parts.dropFirst()).joined(separator: "/")
    }

    /// Unreserved characters stay; everything else is percent-encoded (a space, a bracket and a
    /// quote would end an unquoted `url(...)` in a style sheet).
    static let plain: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return set
    }()

    public static func encoded(_ relative: String) -> String {
        relative.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: plain) ?? String($0) }
            .joined(separator: "/")
    }

    /// The decoded relative path of an address made by `address(forPresetValue:directory:)`.
    public static func relativePath(ofAddress address: String) -> String? {
        guard let decoded = address.removingPercentEncoding, !decoded.isEmpty, !decoded.hasPrefix("/") else { return nil }
        return decoded
    }
}

/// A file a request was resolved to, and which root it came from.
public struct WebFile: Equatable, Sendable {
    /// The real path of an existing regular file.
    public let file: URL
    /// True when the item folder had no such file and the preset's `files/` answered.
    public let fromPreset: Bool
    /// Round 3 of 1.0.0: true when a file or folder the owner chose answered (`WebUserFiles`).
    public let fromUser: Bool

    public init(file: URL, fromPreset: Bool, fromUser: Bool = false) {
        self.file = file
        self.fromPreset = fromPreset
        self.fromUser = fromUser
    }
}

/// Maps the path of a request to a file inside the item folder, or refuses it. Nothing outside the
/// folder can be named: not with `..`, not with an absolute path, not with either of them in an
/// encoded form, and not through a symbolic link that leads out. The same holds for the second
/// root of a preset (`WebPresetFiles`), which is asked only for a path under `files/` that the
/// item folder does not have.
public enum WebPathResolver {
    /// `encodedPath` is the path of the request URL as it was sent (still percent-encoded, starting
    /// with `/`). The result is the real path of an existing regular file below `root`.
    public static func resolve(encodedPath: String, root: URL) -> Result<URL, WebResourceError> {
        switch relativePath(encodedPath: encodedPath) {
        case .success(let relative): return file(relative: relative, root: root)
        case .failure(let error): return .failure(error)
        }
    }

    /// The same with a preset's files behind the item folder. A request the item folder answers
    /// is never passed on, and neither is one it refuses (an unsafe path is unsafe for both):
    /// only "not found" under `files/` asks the preset.
    ///
    /// Round 3 of 1.0.0: while the owner chose files or folders (`userFiles`), a request under
    /// `~user/` is answered only from them, never from the item folder or the preset.
    public static func resolve(encodedPath: String, root: URL, preset: WebPresetFiles?,
                               userFiles: WebUserFiles? = nil) -> Result<WebFile, WebResourceError> {
        let relative: String
        switch relativePath(encodedPath: encodedPath) {
        case .success(let path): relative = path
        case .failure(let error): return .failure(error)
        }
        // (Without chosen files such a path is what it always was: a path of the item folder.)
        if let userFiles, !userFiles.isEmpty, WebUserFiles.isUnderUserFiles(relative: relative) {
            return userFiles.resolve(relative: relative).map { WebFile(file: $0, fromPreset: false, fromUser: true) }
        }
        switch file(relative: relative, root: root) {
        case .success(let url): return .success(WebFile(file: url, fromPreset: false))
        case .failure(.notFound):
            // Only a real folder is a root: a link in its place could lead anywhere.
            guard let preset, let rest = presetRemainder(relative), let folder = preset.folder(forPrefix: rest.prefix) else {
                return .failure(.notFound)
            }
            return file(relative: rest.remainder, root: folder).map { WebFile(file: $0, fromPreset: true) }
        case .failure(let error): return .failure(error)
        }
    }

    /// True when the decoded path of a request lies under `files/` or, since round 2 of 1.0.0,
    /// under `directories/` (for the counts of the status).
    public static func isUnderFiles(encodedPath: String) -> Bool {
        guard case .success(let relative) = relativePath(encodedPath: encodedPath) else { return false }
        return presetRemainder(relative) != nil
    }

    /// What follows `files/` or `directories/` in a relative path whose first component is one
    /// of the two (compared without regard to case), with that component in lower case; nil for
    /// any other path.
    static func presetRemainder(_ relative: String) -> (prefix: String, remainder: String)? {
        guard let slash = relative.firstIndex(of: "/") else { return nil }
        let first = relative[..<slash].lowercased()
        guard first == WebPresetFiles.prefix || first == WebPresetFiles.directoriesPrefix else { return nil }
        let rest = String(relative[relative.index(after: slash)...])
        return rest.isEmpty ? nil : (first, rest)
    }

    /// What follows `files/` in a relative path whose first component is `files` (compared
    /// without regard to case, as the volume compares names); nil for any other path.
    static func filesRemainder(_ relative: String) -> String? {
        guard let slash = relative.firstIndex(of: "/") else { return nil }
        guard relative[..<slash].lowercased() == WebPresetFiles.prefix else { return nil }
        let rest = String(relative[relative.index(after: slash)...])
        return rest.isEmpty ? nil : rest
    }

    /// The decoded path of a request without its leading slash, or why it cannot be used.
    static func relativePath(encodedPath: String) -> Result<String, WebResourceError> {
        // Decoded exactly once. `%252e%252e` therefore stays the odd file name `%2e%2e`, and
        // `%2e%2e%2f` becomes `../`, which the checks below refuse like the plain spelling.
        guard let decoded = encodedPath.removingPercentEncoding else {
            return .failure(.badRequest("the path has a broken percent escape"))
        }
        guard decoded.hasPrefix("/") else {
            return .failure(.badRequest("the path does not start with a slash"))
        }
        let relative = String(decoded.dropFirst())
        guard !relative.isEmpty else { return .failure(.notFound) }
        // An encoded slash could have hidden a second leading separator ("/%2Fetc/passwd").
        guard !relative.hasPrefix("/"), !relative.hasPrefix("\\") else {
            return .failure(.forbidden("the path is absolute"))
        }
        return .success(relative)
    }

    /// The existing regular file `relative` names below `root`, by its real path.
    static func file(relative: String, root: URL) -> Result<URL, WebResourceError> {
        // WEKit's rules for paths from untrusted data: no `..`, no absolute path, no drive letter,
        // no control character, and no symbolic link that leads outside the folder.
        let resolved = SafePath.resolve(relative, in: root)
        guard let url = resolved.url else {
            return .failure(.forbidden(resolved.problem ?? "unsafe path"))
        }
        var info = stat()
        guard stat(url.path, &info) == 0 else { return .failure(.notFound) }
        switch info.st_mode & S_IFMT {
        case S_IFREG: break
        case S_IFDIR: return .failure(.notFound)
        default: return .failure(.forbidden("not a regular file"))
        }
        // The real path: what is opened is what was checked.
        return .success(URL(fileURLWithPath: SafePath.canonicalPath(url)))
    }

    /// Checks scheme and host as well, so a request for another item's origin is never answered
    /// from this item's folder.
    public static func resolve(url: URL, identity: WebItemIdentity, root: URL) -> Result<URL, WebResourceError> {
        resolve(url: url, identity: identity, root: root, preset: nil).map(\.file)
    }

    /// The same with a preset's files behind the item folder.
    public static func resolve(url: URL, identity: WebItemIdentity, root: URL, preset: WebPresetFiles?,
                               userFiles: WebUserFiles? = nil) -> Result<WebFile, WebResourceError> {
        guard url.scheme?.lowercased() == WebItemIdentity.scheme else {
            return .failure(.forbidden("not the scheme of a wallpaper item"))
        }
        guard url.host?.lowercased() == identity.host else {
            return .failure(.forbidden("another origin"))
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.badRequest("the URL cannot be taken apart"))
        }
        return resolve(encodedPath: components.percentEncodedPath, root: root, preset: preset, userFiles: userFiles)
    }
}

// MARK: - Content types

public enum WebContentType {
    private static let table: [String: String] = [
        "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8", "xhtml": "application/xhtml+xml",
        "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8", "json": "application/json", "map": "application/json",
        "txt": "text/plain; charset=utf-8", "xml": "application/xml", "csv": "text/csv; charset=utf-8",
        "glsl": "text/plain; charset=utf-8", "frag": "text/plain; charset=utf-8", "vert": "text/plain; charset=utf-8",
        "vs": "text/plain; charset=utf-8", "fs": "text/plain; charset=utf-8", "md": "text/plain; charset=utf-8",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "svg": "image/svg+xml", "ico": "image/x-icon", "bmp": "image/bmp", "avif": "image/avif", "apng": "image/apng",
        "mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime", "webm": "video/webm", "ogv": "video/ogg",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav", "ogg": "audio/ogg",
        "oga": "audio/ogg", "opus": "audio/ogg", "flac": "audio/flac", "weba": "audio/webm",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf", "eot": "application/vnd.ms-fontobject",
        "wasm": "application/wasm", "pdf": "application/pdf", "zip": "application/zip",
    ]

    /// The content type for a file name, by its extension. Unknown extensions are plain bytes.
    public static func forFile(named name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        return table[ext] ?? "application/octet-stream"
    }

    public static func isHTML(_ contentType: String) -> Bool {
        contentType.hasPrefix("text/html") || contentType.hasPrefix("application/xhtml")
    }
}

// MARK: - Byte ranges

/// The part of a file a request asks for (`Range: bytes=...`, RFC 9110 section 14).
public enum WebRange: Equatable, Sendable {
    /// No usable range header: the whole file, status 200.
    case whole
    /// Status 206.
    case partial(offset: Int64, length: Int64)
    /// The range lies behind the end of the file: status 416.
    case unsatisfiable

    public static func parse(header: String?, size: Int64) -> WebRange {
        guard let header else { return .whole }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return .whole }
        let spec = trimmed.dropFirst("bytes=".count).trimmingCharacters(in: .whitespaces)
        // Several ranges would need a multipart answer; the whole file is a correct answer too.
        guard !spec.contains(","), let dash = spec.firstIndex(of: "-") else { return .whole }
        let first = spec[..<dash].trimmingCharacters(in: .whitespaces)
        let last = spec[spec.index(after: dash)...].trimmingCharacters(in: .whitespaces)
        func number(_ text: String) -> Int64? {
            guard !text.isEmpty, text.count <= 18, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int64(text)
        }
        if first.isEmpty {
            // "-n": the last n bytes.
            guard let suffix = number(last) else { return .whole }
            guard suffix > 0, size > 0 else { return .unsatisfiable }
            let length = min(suffix, size)
            return .partial(offset: size - length, length: length)
        }
        guard let start = number(first) else { return .whole }
        guard start < size else { return .unsatisfiable }
        if last.isEmpty { return .partial(offset: start, length: size - start) }
        guard let end = number(last), end >= start else { return .whole }
        return .partial(offset: start, length: min(end, size - 1) - start + 1)
    }
}

// MARK: - Network block

/// The two static halves of the network block of a web wallpaper. The third half, refusing
/// navigations, lives in the renderer's navigation delegate.
public enum WebNetworkBlock {
    /// A WebKit content rule list that blocks every load over http, https, ws and wss, whatever
    /// asks for it. (The rule language has no alternation, hence two rules.)
    public static let ruleListIdentifier = "driftglass-block-network-1"
    public static let ruleListJSON = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """

    /// The `Content-Security-Policy` sent with every file of the item while the network is off.
    /// Everything the item brings itself keeps working (inline script and style, `eval`, `data:`
    /// and `blob:` URLs); nothing else may be loaded, connected to or posted to. It is the part of
    /// the block that reports: each refused request raises a `securitypolicyviolation` event, which
    /// is what the status counts.
    public static let contentSecurityPolicy: String = {
        let own = "'self' \(WebItemIdentity.scheme):"
        return "default-src \(own) data: blob: 'unsafe-inline' 'unsafe-eval'; form-action \(own); base-uri \(own)"
    }()
}

// MARK: - Files and folders the owner chose (round 3 of 1.0.0)

/// The files and folders the owner chose for the `file` and `directory` properties of a web
/// wallpaper (capability `web-user-files`): the window passes an absolute path, and the item
/// scheme serves exactly that file, or the files below that folder, read-only behind the first
/// path component `~user`. The page never learns where they are on the disk (review of round 3:
/// a path holds the account's name and the layout of the owner's folders, and a page that may
/// use the network could send it anywhere). Its addresses are opaque: `~user/f<n>/<file name>`
/// for the n-th chosen file and `~user/d<n>/<path inside the folder>` for a file below the n-th
/// chosen folder, n counted in the sorted lists of paths. Nothing else of the disk can be named:
/// not a sibling, not a parent, not a hidden file of a chosen folder, not through a symbolic link
/// that leads out of a chosen folder. A chosen file or folder that is itself a symbolic link is
/// followed, as he chose it (its real path is what is served and listed).
public struct WebUserFiles: Equatable, Sendable {
    /// The first path component of the addresses.
    public static let prefix = "~user"

    /// The chosen files and folders, by their absolute paths as the owner gave them (what the
    /// status shows), sorted: their places are the numbers of the addresses.
    public private(set) var files: [String]
    public private(set) var folders: [String]
    /// The real path of each of `folders`, taken when the choice was made.
    private var realFolders: [String]

    public init(files: [String] = [], folders: [String] = []) {
        self.files = Array(Set(files)).sorted()
        self.folders = Array(Set(folders)).sorted()
        realFolders = self.folders.map { SafePath.canonicalPath(URL(fileURLWithPath: $0, isDirectory: true)) }
    }

    public var isEmpty: Bool { files.isEmpty && folders.isEmpty }

    /// A path the owner may choose: absolute, at most 4096 bytes, no control character, no `.` or
    /// `..` component.
    public static func isUsablePath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        return !parts.isEmpty && !parts.contains { $0 == "." || $0 == ".." }
    }

    /// The address the page gets for a chosen file: `~user/f0/my%20picture.png`. Nil for a path
    /// that was not chosen.
    public func address(forFile path: String) -> String? {
        guard let index = files.firstIndex(of: path) else { return nil }
        return PresetAddress.encoded("\(Self.prefix)/f\(index)/" + (path as NSString).lastPathComponent)
    }

    /// The address the page gets for a chosen folder: `~user/d0`. Nil for a path that was not chosen.
    public func address(forFolder path: String) -> String? {
        folders.firstIndex(of: path).map { "\(Self.prefix)/d\($0)" }
    }

    /// True when a decoded relative request path lies under `~user/`.
    public static func isUnderUserFiles(relative: String) -> Bool {
        relative.hasPrefix(prefix + "/")
    }

    static let notChosen = WebResourceError.forbidden("not a file or folder chosen for this wallpaper")

    /// The real path of an existing regular file the request names, or why it is refused: one of
    /// the chosen files, or a file below one of the chosen folders.
    public func resolve(relative: String) -> Result<URL, WebResourceError> {
        guard Self.isUnderUserFiles(relative: relative) else { return .failure(.notFound) }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: true).dropFirst().map(String.init)
        guard let slot = parts.first, let kind = slot.first, kind == "f" || kind == "d" else { return .failure(Self.notChosen) }
        let digits = String(slot.dropFirst())
        // One spelling per number: no sign, no leading zero.
        guard let index = Int(digits), index >= 0, String(index) == digits else { return .failure(Self.notChosen) }
        let rest = Array(parts.dropFirst())
        if kind == "f" {
            // A chosen file: exactly its own name behind its number.
            guard files.indices.contains(index), rest == [(files[index] as NSString).lastPathComponent] else {
                return .failure(Self.notChosen)
            }
            let path = files[index]
            var info = stat()
            guard stat(path, &info) == 0 else { return .failure(.notFound) }
            guard (info.st_mode & S_IFMT) == S_IFREG else { return .failure(.forbidden("not a regular file")) }
            return .success(URL(fileURLWithPath: SafePath.canonicalPath(URL(fileURLWithPath: path))))
        }
        // Below a chosen folder: the rest is resolved inside it with the rules for untrusted paths
        // (no link that leads out of it), and no hidden file.
        guard realFolders.indices.contains(index), !rest.isEmpty else { return .failure(Self.notChosen) }
        if rest.contains(where: { $0.hasPrefix(".") }) { return .failure(.forbidden("a hidden file")) }
        return WebPathResolver.file(relative: rest.joined(separator: "/"), root: URL(fileURLWithPath: realFolders[index], isDirectory: true))
    }

    /// The regular files below a chosen folder, as addresses (`~user/d<n>/…`), sorted, at most
    /// `limit`: what a page is handed for a `directory` property. Hidden files and symbolic
    /// links inside the folder are skipped.
    public func directoryListing(folder path: String, limit: Int = 2000) -> [String] {
        guard let index = folders.firstIndex(of: path), Self.isUsablePath(path) else { return [] }
        let folder = URL(fileURLWithPath: realFolders[index], isDirectory: true)
        guard WebPresetFiles.isRealFolder(folder) else { return [] }
        let base = folder.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { continue }
            if values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true else { continue }
            let file = url.standardizedFileURL.path
            guard file.hasPrefix(base + "/") else { continue }
            found.append(PresetAddress.encoded("\(Self.prefix)/d\(index)/" + String(file.dropFirst(base.count + 1))))
            if found.count >= limit * 4 { break }
        }
        return Array(found.sorted().prefix(limit))
    }
}

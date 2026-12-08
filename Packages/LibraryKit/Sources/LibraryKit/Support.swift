import Foundation
import WEKit

/// Every failure this package reports.
public enum LibraryError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    /// SQLite refused an operation, or the database file is not usable.
    case database(String)
    /// The file system refused an operation.
    case io(String)
    /// Something that was asked for does not exist (an item key, a list, a collection).
    case notFound(String)
    /// The input cannot be used (not an item folder, a malformed id, a page without items).
    case invalid(String)
    /// The import would leave less free space than the floor allows.
    case insufficientSpace(needed: Int64, free: Int64, floor: Int64)
    /// The source changed while it was being copied; nothing was imported.
    case sourceChanged(String)
    /// Our copy is not the same as the source, or not the same as what was recorded.
    case verificationFailed(String)
    /// A path inside a Steam folder that is not on the allow-list, or an attempt to write there.
    case steamAccessDenied(String)
    /// A request to the Steam Web API or an image host failed.
    case network(String)
    /// The database was written by a newer version of this package.
    case schemaTooNew(found: Int, supported: Int)
    /// Another process holds the library's import lock.
    case busy(String)

    /// How many bytes are missing for an import that was refused for space; nil for other errors.
    public var missingBytes: Int64? {
        guard case .insufficientSpace(let needed, let free, let floor) = self else { return nil }
        return max(0, needed + floor - free)
    }

    public var description: String {
        switch self {
        case .database(let message): return "database: \(message)"
        case .io(let message): return message
        case .notFound(let what): return "not found: \(what)"
        case .invalid(let what): return what
        case .insufficientSpace(let needed, let free, let floor):
            let missing = max(0, needed + floor - free)
            return "not enough free space: the import needs \(ByteCount.text(needed)), \(ByteCount.text(free)) is free "
                + "and \(ByteCount.text(floor)) must stay free; \(ByteCount.text(missing)) is missing"
        case .sourceChanged(let what): return "the source changed during the import: \(what)"
        case .verificationFailed(let what): return "verification failed: \(what)"
        case .steamAccessDenied(let what): return "Steam folder access refused: \(what)"
        case .network(let what): return "network: \(what)"
        case .schemaTooNew(let found, let supported):
            return "the library database has schema version \(found); this program supports up to \(supported)"
        case .busy(let what): return "busy: \(what)"
        }
    }

    public var errorDescription: String? { description }
}

/// Byte counts as text, in binary units.
public enum ByteCount {
    public static let gibibyte: Int64 = 1024 * 1024 * 1024
    public static let mebibyte: Int64 = 1024 * 1024

    /// `a + b`, held at the limits of `Int64` instead of trapping.
    public static func sum(_ a: Int64, _ b: Int64) -> Int64 {
        let (result, overflow) = a.addingReportingOverflow(b)
        guard overflow else { return result }
        return b > 0 ? Int64.max : Int64.min
    }

    public static func text(_ bytes: Int64) -> String {
        let magnitude = Double(bytes.magnitude)
        let sign = bytes < 0 ? "-" : ""
        if magnitude >= Double(gibibyte) { return sign + String(format: "%.2f GiB", magnitude / Double(gibibyte)) }
        if magnitude >= Double(mebibyte) { return sign + String(format: "%.1f MiB", magnitude / Double(mebibyte)) }
        if magnitude >= 1024 { return sign + String(format: "%.0f KiB", magnitude / 1024) }
        return "\(bytes) B"
    }
}

/// Workshop ids: decimal text of 1 to 20 digits.
public enum WorkshopID {
    /// The id in its canonical spelling (no surrounding space, no leading zeros), or nil when the
    /// text is not an id.
    public static func normalize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 20 else { return nil }
        guard trimmed.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        let stripped = String(trimmed.drop(while: { $0 == "0" }))
        return stripped.isEmpty ? nil : stripped
    }

    /// The id inside an address such as `https://steamcommunity.com/sharedfiles/filedetails/?id=123`,
    /// `steam://url/CommunityFilePage/123`, a console line `workshop_download_item 431960 123`, or a
    /// bare id.
    public static func fromAddressOrID(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = normalize(trimmed) { return id }
        let lower = trimmed.lowercased()
        if lower.contains("filedetails") || lower.contains("sharedfiles") || lower.contains("workshop") {
            if let id = digits(after: "id=", in: trimmed, boundaryBefore: true) { return id }
        }
        if let id = digits(after: "communityfilepage/", in: trimmed, boundaryBefore: false) { return id }
        for command in ["workshop_download_item", "download_item"] {
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if parts.count >= 3, parts[0].lowercased() == command, let id = normalize(parts[2]) { return id }
        }
        return nil
    }

    /// The run of digits that follows `marker` (compared without regard to case). With
    /// `boundaryBefore`, the marker must not be the tail of a longer parameter name ("appid=").
    static func digits(after marker: String, in text: String, boundaryBefore: Bool) -> String? {
        let lower = Array(text.lowercased().utf8)
        let needle = Array(marker.lowercased().utf8)
        guard !needle.isEmpty, lower.count >= needle.count else { return nil }
        var index = 0
        while index + needle.count <= lower.count {
            if Array(lower[index..<(index + needle.count)]) == needle {
                let before: UInt8? = index > 0 ? lower[index - 1] : nil
                let boundaryOK = !boundaryBefore || before == nil || !isWordByte(before ?? 0)
                if boundaryOK {
                    var end = index + needle.count
                    var digits: [UInt8] = []
                    while end < lower.count, lower[end] >= 0x30, lower[end] <= 0x39 {
                        digits.append(lower[end])
                        end += 1
                    }
                    if !digits.isEmpty, let id = normalize(String(decoding: digits, as: UTF8.self)) { return id }
                }
            }
            index += 1
        }
        return nil
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }
}

/// Item keys: the Workshop id, `stock-<folder name>` or `local-<uuid>`. A key is also the name of
/// the item's folder, so it has to be one harmless path component.
public enum ItemKey {
    public static func isValid(_ key: String) -> Bool {
        guard !key.isEmpty, key.utf8.count <= 200, key != ".", key != "..", !key.hasPrefix(".") else { return false }
        for scalar in key.unicodeScalars {
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar.value < 0x20 || scalar.value == 0x7F { return false }
        }
        return true
    }

    public static func local() -> String { "local-" + UUID().uuidString.lowercased() }

    /// The key of a stock wallpaper; nil when the folder name cannot be a key.
    public static func stock(folderName: String) -> String? {
        let key = "stock-" + folderName
        return isValid(key) ? key : nil
    }
}

enum JSONText {
    static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, from text: String?) -> T? {
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func strings(_ text: String?) -> [String] {
        decode([String].self, from: text) ?? []
    }
}

/// What makes a folder the same folder whatever path names it.
struct FileIdentity: Hashable, Sendable {
    var device: dev_t
    var inode: ino_t
}

enum PathTools {
    /// The real path with every symbolic link resolved; for a path that does not exist yet the
    /// deepest existing ancestor is resolved.
    ///
    /// A path through the Data volume's own mount point (`/System/Volumes/Data/Users/…`) names the
    /// same folder as the firmlinked one (`/Users/…`), but `realpath` keeps it as it is; such a
    /// path is written the firmlinked way when both name the same folder (device and inode), so
    /// that comparing canonical paths as text cannot be passed by the other spelling.
    static func canonical(_ url: URL) -> String { withoutDataVolumePrefix(SafePath.canonicalPath(url)) }
    static func canonical(_ path: String) -> String { canonical(URL(fileURLWithPath: path)) }

    static let dataVolumePrefix = "/System/Volumes/Data"

    /// `/System/Volumes/Data/<rest>` as `/<rest>` when the deepest existing folder of both
    /// spellings is the same (device and inode); otherwise the path unchanged.
    static func withoutDataVolumePrefix(_ path: String) -> String {
        let prefix = dataVolumePrefix + "/"
        guard comparisonKey(String(path.prefix(prefix.count))) == comparisonKey(prefix) else { return path }
        let rest = "/" + path.dropFirst(prefix.count)
        var longer = path
        var shorter = rest
        while true {
            var a = stat()
            var b = stat()
            if lstat(longer, &a) == 0 {
                guard lstat(shorter, &b) == 0, a.st_dev == b.st_dev, a.st_ino == b.st_ino else { return path }
                return rest
            }
            let parentLonger = (longer as NSString).deletingLastPathComponent
            let parentShorter = (shorter as NSString).deletingLastPathComponent
            guard parentLonger.count > dataVolumePrefix.count, parentShorter != shorter else { return path }
            longer = parentLonger
            shorter = parentShorter
        }
    }

    /// Device and inode of a folder or file, without following a link at its end.
    static func identity(_ path: String) -> FileIdentity? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileIdentity(device: info.st_dev, inode: info.st_ino)
    }

    /// A key for comparing paths the way the default macOS volume does: without regard to case
    /// and to the Unicode form. Used only to decide whether a path lies inside a folder, where a
    /// false "inside" is the safe mistake.
    static func comparisonKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// True when `path` is `folder` itself or lies below it. Both must be canonical.
    static func isInside(_ path: String, folder: String) -> Bool {
        let a = comparisonKey(path)
        var b = comparisonKey(folder)
        while b.count > 1, b.hasSuffix("/") { b.removeLast() }
        if a == b { return true }
        return a.hasPrefix(b == "/" ? "/" : b + "/")
    }

    /// The bytes that are free for an unprivileged process on the volume that holds `url`, as `df`
    /// shows them; nil when no ancestor of the path exists.
    static func volumeFreeBytes(at url: URL) -> Int64? {
        var candidate = url.standardizedFileURL
        while true {
            var info = statfs()
            if statfs(candidate.path, &info) == 0 {
                return Int64(info.f_bavail) * Int64(info.f_bsize)
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { return nil }
            candidate = parent
        }
    }

    /// The device number of the volume that holds `path`, looking at the deepest existing ancestor.
    static func device(of url: URL) -> dev_t? {
        var candidate = url.standardizedFileURL
        while true {
            var info = stat()
            if stat(candidate.path, &info) == 0 { return info.st_dev }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { return nil }
            candidate = parent
        }
    }

    /// `realpath(3)`: nil when the path does not exist or a link in it is broken.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func posixError(_ what: String, _ path: String) -> LibraryError {
        .io("\(what) \(path): \(String(cString: strerror(errno)))")
    }
}

import Foundation

/// Turns a path that comes from untrusted data (a PKG entry name, the `file` field of a
/// project.json) into components that are safe to create below a chosen directory.
public enum SafePath {
    public static let maximumComponentBytes = 255
    public static let maximumDepth = 64
    public static let maximumPathBytes = 4096

    /// The components of a relative path. Backslashes count as separators because the files are
    /// authored on Windows. `.` components and repeated separators carry no meaning and are dropped,
    /// so `./a//b` gives `["a", "b"]`. Throws `WEKitError.unsafePath` for anything that could leave
    /// the directory or cannot be a file name: an empty name, an absolute path, a drive letter, a
    /// `..` component, a component that is only `~`, a NUL or other control character, and over-long
    /// names.
    public static func components(of rawName: String) throws -> [String] {
        func refuse(_ reason: String) -> WEKitError { .unsafePath(name: rawName, reason: reason) }

        guard !rawName.isEmpty else { throw refuse("the name is empty") }
        guard rawName.utf8.count <= maximumPathBytes else { throw refuse("the name is longer than \(maximumPathBytes) bytes") }
        for scalar in rawName.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F {
            throw refuse("the name contains a control character")
        }
        let name = rawName.replacingOccurrences(of: "\\", with: "/")
        guard !name.hasPrefix("/") else { throw refuse("the path is absolute") }

        var components: [String] = []
        for part in name.split(separator: "/", omittingEmptySubsequences: false) {
            // "a//b", "./a" and a trailing slash carry no meaning; an entry that is only these does.
            if part.isEmpty || part == "." { continue }
            let component = String(part)
            guard component != ".." else { throw refuse("the path contains a \"..\" component") }
            // Nothing here expands "~" ("~clip.mp4" is an ordinary Windows file name), but a file or
            // folder named just "~" is one careless shell command away from the home directory.
            guard component != "~" else { throw refuse("the path contains a component that is only \"~\"") }
            guard !component.contains(":") else { throw refuse("the path contains a drive letter or a colon") }
            guard component.utf8.count <= maximumComponentBytes else {
                throw refuse("a path component is longer than \(maximumComponentBytes) bytes")
            }
            components.append(component)
        }
        guard !components.isEmpty else { throw refuse("the name has no file name") }
        guard components.count <= maximumDepth else { throw refuse("the path is deeper than \(maximumDepth) directories") }
        return components
    }

    /// A key under which two names are taken to collide on a volume that compares names without
    /// regard to case and Unicode normalisation, such as the default APFS. Case is folded by mapping
    /// to lower case, to upper case and to lower case again, which also catches the pairs a single
    /// mapping misses ("straße" and "STRASSE", "ſ" and "s", "ς" and "σ", "ﬁ" and "fi").
    ///
    /// This is an approximation of what a file system does, good for a clear message before
    /// anything is written. It is not the authority: `PKGArchive.extract` creates every file
    /// exclusively in a fresh folder, so the volume itself has the last word.
    public static func collisionKey(_ components: [String]) -> String {
        components.map { component in
            component.decomposedStringWithCanonicalMapping
                .lowercased().uppercased().lowercased()
                .precomposedStringWithCanonicalMapping
        }.joined(separator: "/")
    }

    /// Resolves a relative path from untrusted data below `folder` for reading. Returns nil with a
    /// reason when the path is unsafe or when symbolic links lead outside the folder. The file does
    /// not have to exist.
    public static func resolve(_ rawName: String, in folder: URL) -> (url: URL?, problem: String?) {
        let components: [String]
        do {
            components = try SafePath.components(of: rawName)
        } catch let error as WEKitError {
            return (nil, error.description)
        } catch {
            return (nil, "unsafe path")
        }
        var url = folder
        for component in components { url.appendPathComponent(component) }
        let root = canonicalPath(folder)
        let target = canonicalPath(url)
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard target.hasPrefix(prefix) else {
            return (nil, "\(WEKitError.quoted(rawName)) leads outside the item folder through a symbolic link")
        }
        return (url, nil)
    }

    /// The real path of a file or folder with every symbolic link resolved, as `realpath(3)` gives it.
    /// For a path that does not exist yet, the deepest existing ancestor is resolved and the rest is
    /// appended, since what does not exist cannot be a link.
    ///
    /// `URL.resolvingSymlinksInPath()` is not used for this: it drops a leading `/private` only when
    /// the whole path exists, so a folder and a missing file inside it would not compare equal.
    public static func canonicalPath(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        while true {
            if let real = realpath(existing.path, nil) {
                defer { free(real) }
                var path = String(cString: real)
                for component in missing.reversed() {
                    path = (path as NSString).appendingPathComponent(component)
                }
                return path
            }
            let parent = existing.deletingLastPathComponent()
            if parent.path == existing.path || existing.path == "/" { break }
            missing.append(existing.lastPathComponent)
            existing = parent
        }
        return url.standardizedFileURL.path
    }
}

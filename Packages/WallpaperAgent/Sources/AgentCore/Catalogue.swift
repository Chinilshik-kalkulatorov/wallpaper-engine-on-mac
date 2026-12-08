import Foundation

// Capability `catalogue` (docs/02-architecture.md, "Increment 11 contract", round 2): the window
// application writes `<run-time>/agent-catalog.json` (0600, atomically):
//
//     {"playlists": [{"name": "Вечер", "playlist": {<what set-playlist takes>}}],
//      "recent":    [{"title": "Море", "kind": "wallpaper", "payload": {<what set takes, without "request">}},
//                    {"title": "Вечер", "kind": "playlist", "payload": {<what set-playlist takes>}}]}
//
// and the agent's menu gets «Недавние обои ▸» and «Сохраненные списки воспроизведения ▸» from
// it. Round 3 of 1.0.0 (capability `profiles`) adds
//
//     "profiles": [{"name": "Работа", "profile": {<a profile: Profiles.swift>}}]
//
// for «Сохраненные профили ▸», the application rules and the hot keys. The agent only reads the file. A missing file, a file that is not this shape, and an entry
// that cannot be used give empty submenus and a word in `state.catalogue`; never a failure of
// anything else.

/// What a click on an entry of one of the two submenus asks the agent for.
public enum CatalogueChoice: Equatable, Sendable {
    /// What a `set` takes (as a playlist item whose key says nothing).
    case wallpaper(PlaylistItem)
    case playlist(PlaylistSpec)
}

public struct CatalogueEntry: Equatable, Sendable {
    public var title: String
    public var choice: CatalogueChoice

    public init(title: String, choice: CatalogueChoice) {
        self.title = title
        self.choice = choice
    }
}

/// The file as the agent understood it.
public struct AgentCatalogue: Equatable, Sendable {
    public var playlists: [CatalogueEntry]
    public var recent: [CatalogueEntry]
    /// Round 3 of 1.0.0: the window application's profiles.
    public var profiles: [NamedProfile] = []
    /// Entries that were left out, in words (an entry of an unknown kind, a playlist the agent
    /// would refuse). At most `maximumNotes`.
    public var skipped: [String]

    public init(playlists: [CatalogueEntry] = [], recent: [CatalogueEntry] = [], skipped: [String] = []) {
        self.playlists = playlists
        self.recent = recent
        self.skipped = skipped
    }

    public static let empty = AgentCatalogue()
    public static let fileName = "agent-catalog.json"
    /// The largest file that is read: 32 MiB. It has to hold what the menu may show, 50 saved
    /// playlists of up to 1000 items each and 20 recent entries (a recent playlist carries its
    /// whole payload again); 4 MiB, the first limit, was less than one playlist that fills a
    /// request line (review of round 2).
    public static let maximumBytes = 32 << 20
    /// The most entries a submenu shows; what follows is left out and said so.
    public static let maximumPlaylists = 50
    public static let maximumRecent = 20
    public static let maximumProfiles = 50
    public static let maximumNotes = 20
    /// The key of the playlist item a wallpaper entry is kept as.
    public static let itemKey = "catalogue"

    /// Reads the JSON text of the file. Throws `CatalogueError` for a text that is not the
    /// shape; an entry that cannot be used is skipped with a note and the others stay.
    public static func parse(_ data: Data) throws -> AgentCatalogue {
        guard data.count <= maximumBytes else { throw CatalogueError("the file is larger than \(maximumBytes) bytes") }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CatalogueError("the file is not a JSON object")
        }
        var catalogue = AgentCatalogue()
        func note(_ text: String) {
            if catalogue.skipped.count < maximumNotes { catalogue.skipped.append(text) }
        }
        func title(_ raw: Any?, fallback: String) -> String {
            let text = (raw as? String).map { LogText.sanitized($0, limit: 80) } ?? ""
            return text.isEmpty ? fallback : text
        }
        if let raw = object["playlists"], !(raw is NSNull) {
            guard let list = raw as? [Any] else { throw CatalogueError("\"playlists\" is not an array") }
            for (index, element) in list.enumerated() {
                guard catalogue.playlists.count < maximumPlaylists else {
                    note("playlists: \(list.count - maximumPlaylists) more than the \(maximumPlaylists) the menu shows")
                    break
                }
                guard let entry = element as? [String: Any], let rawPlaylist = entry["playlist"] else {
                    note("playlists[\(index)]: not an object with \"playlist\"")
                    continue
                }
                switch PlaylistSpec.parse(rawPlaylist) {
                case .success(let spec):
                    catalogue.playlists.append(CatalogueEntry(title: title(entry["name"], fallback: title(spec.name, fallback: "—")),
                                                              choice: .playlist(spec)))
                case .failure(let failure):
                    note("playlists[\(index)]: \(failure.message)")
                }
            }
        }
        if let raw = object["recent"], !(raw is NSNull) {
            guard let list = raw as? [Any] else { throw CatalogueError("\"recent\" is not an array") }
            for (index, element) in list.enumerated() {
                guard catalogue.recent.count < maximumRecent else {
                    note("recent: \(list.count - maximumRecent) more than the \(maximumRecent) the menu shows")
                    break
                }
                guard let entry = element as? [String: Any], let kind = entry["kind"] as? String, let payload = entry["payload"] else {
                    note("recent[\(index)]: not an object with \"kind\" and \"payload\"")
                    continue
                }
                switch kind {
                case "wallpaper":
                    guard var fields = payload as? [String: Any] else {
                        note("recent[\(index)]: the payload of a wallpaper is not an object")
                        continue
                    }
                    fields["key"] = itemKey
                    switch PlaylistItem.parse(fields) {
                    case .success(let item):
                        catalogue.recent.append(CatalogueEntry(title: title(entry["title"], fallback: (item.path as NSString).lastPathComponent),
                                                               choice: .wallpaper(item)))
                    case .failure(let failure):
                        note("recent[\(index)]: \(failure.message)")
                    }
                case "playlist":
                    switch PlaylistSpec.parse(payload) {
                    case .success(let spec):
                        catalogue.recent.append(CatalogueEntry(title: title(entry["title"], fallback: title(spec.name, fallback: "—")),
                                                               choice: .playlist(spec)))
                    case .failure(let failure):
                        note("recent[\(index)]: \(failure.message)")
                    }
                default:
                    note("recent[\(index)]: unknown kind \"\(LogText.sanitized(kind, limit: 40))\"")
                }
            }
        }
        if let raw = object["profiles"], !(raw is NSNull) {
            guard let list = raw as? [Any] else { throw CatalogueError("\"profiles\" is not an array") }
            for (index, element) in list.enumerated() {
                guard catalogue.profiles.count < maximumProfiles else {
                    note("profiles: \(list.count - maximumProfiles) more than the \(maximumProfiles) the menu shows")
                    break
                }
                guard let entry = element as? [String: Any], let name = entry["name"] as? String, let rawProfile = entry["profile"] else {
                    note("profiles[\(index)]: not an object with \"name\" and \"profile\"")
                    continue
                }
                if let problem = ProfileSpec.nameProblem(name) {
                    note("profiles[\(index)]: \(problem)")
                    continue
                }
                guard !catalogue.profiles.contains(where: { $0.name == name }) else {
                    note("profiles[\(index)]: the name \"\(LogText.sanitized(name, limit: 60))\" is there already")
                    continue
                }
                switch ProfileSpec.parse(rawProfile) {
                case .success(let profile): catalogue.profiles.append(NamedProfile(name: name, profile: profile))
                case .failure(let failure): note("profiles[\(index)]: \(failure.message)")
                }
            }
        }
        return catalogue
    }

    /// A saved playlist by its name (the entry's or the playlist's own).
    public func playlist(named name: String) -> PlaylistSpec? {
        for entry in playlists {
            guard case .playlist(let spec) = entry.choice else { continue }
            if entry.title == name || spec.name == name { return spec }
        }
        return nil
    }
}

public struct CatalogueError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// `state.catalogue`: what the agent has of the file now.
public struct CatalogueState: Codable, Equatable, Sendable {
    /// `missing` (no file: empty submenus), `ok`, or `unreadable` (the file is there and cannot
    /// be used: empty submenus, `problem` says why).
    public var file: String
    public var playlists: Int
    public var recent: Int
    public var problem: String?
    /// Entries of the file that were left out, in words.
    public var skipped: [String]?
    /// Round 3 of 1.0.0: the profiles it lists (absent for a file that lists none).
    public var profiles: Int?

    public init(file: String, playlists: Int = 0, recent: Int = 0, problem: String? = nil, skipped: [String]? = nil) {
        self.file = file
        self.playlists = playlists
        self.recent = recent
        self.problem = problem
        self.skipped = skipped
    }
}

/// Reads the file when it has changed, and keeps what the last reading came to. A file that
/// cannot be used is looked at again only when it changes, so nothing loops on it; what it
/// said is logged once.
public final class CatalogueReader {
    public let url: URL
    private var signature: String?
    public private(set) var catalogue = AgentCatalogue.empty
    public private(set) var state = CatalogueState(file: "missing")
    private let log: (String) -> Void

    public init(directory: URL, log: @escaping (String) -> Void = { _ in }) {
        url = directory.appendingPathComponent(AgentCatalogue.fileName)
        self.log = log
    }

    /// Brings `catalogue` and `state` up to date. One `lstat`, and a read only when the file
    /// is another one than last time (size, modification time, inode). What is then believed
    /// is what was opened: the file is opened without following a link and without waiting
    /// (`O_NOFOLLOW | O_NONBLOCK`), its kind, owner, mode and size are read from that
    /// descriptor, and at most `maximumBytes` are read from it.
    @discardableResult
    public func refresh() -> AgentCatalogue {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if signature != nil || state.file != "missing" {
                signature = nil
                catalogue = .empty
                state = CatalogueState(file: "missing")
                log("catalogue: \(url.lastPathComponent) is gone; the menu's lists are empty")
            }
            return catalogue
        }
        let now = "\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_mode):\(info.st_uid)"
        guard now != signature else { return catalogue }
        signature = now
        func refuse(_ problem: String) -> AgentCatalogue {
            catalogue = .empty
            state = CatalogueState(file: "unreadable", problem: problem)
            log("catalogue: \(url.lastPathComponent) is not used: \(problem); the menu's lists are empty")
            return catalogue
        }
        // The file names wallpapers to show: only a plain file of this user that nobody else
        // can write is believed. The name is looked at first (a link, a pipe or a folder is
        // never opened), then the same is asked of the descriptor, so that what is checked is
        // what is read.
        guard (info.st_mode & S_IFMT) == S_IFREG else { return refuse("it is not a regular file") }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return refuse("it cannot be read") }
        defer { close(descriptor) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0 else { return refuse("it cannot be read") }
        guard (opened.st_mode & S_IFMT) == S_IFREG else { return refuse("it is not a regular file") }
        guard opened.st_uid == getuid() else { return refuse("it belongs to another user") }
        guard opened.st_mode & 0o022 == 0 else { return refuse("others may write it (its mode should be 0600)") }
        guard opened.st_size <= AgentCatalogue.maximumBytes else { return refuse("it is larger than \(AgentCatalogue.maximumBytes) bytes") }
        guard let data = Self.read(descriptor, atMost: AgentCatalogue.maximumBytes) else { return refuse("it cannot be read") }
        guard data.count <= AgentCatalogue.maximumBytes else { return refuse("it is larger than \(AgentCatalogue.maximumBytes) bytes") }
        do {
            let parsed = try AgentCatalogue.parse(data)
            catalogue = parsed
            state = CatalogueState(file: "ok", playlists: parsed.playlists.count, recent: parsed.recent.count,
                                   skipped: parsed.skipped.isEmpty ? nil : parsed.skipped)
            if !parsed.profiles.isEmpty { state.profiles = parsed.profiles.count }
            log("catalogue: \(parsed.playlists.count) saved playlist(s), \(parsed.recent.count) recent wallpaper(s)"
                + (parsed.profiles.isEmpty ? "" : ", \(parsed.profiles.count) profile(s)")
                + (parsed.skipped.isEmpty ? "" : "; left out: " + parsed.skipped.joined(separator: "; ")))
        } catch {
            return refuse("\(error)")
        }
        return catalogue
    }

    /// Everything the descriptor holds, up to one byte more than `limit` (so that a file that
    /// grew after it was measured is told from one that fits); nil when a read fails.
    static func read(_ descriptor: Int32, atMost limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 256 << 10)
        while data.count <= limit {
            let wanted = min(buffer.count, limit + 1 - data.count)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, wanted) }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

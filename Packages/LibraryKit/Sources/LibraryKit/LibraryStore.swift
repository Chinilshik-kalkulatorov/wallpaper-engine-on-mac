import Foundation
import WEKit

/// The library: a folder with `library.sqlite`, the imported items and the base installation.
///
/// One object may be shared between threads; every method takes the store's lock for as long as it
/// runs. Two processes may open the same root: the database is in WAL mode with a busy timeout,
/// and imports take a file lock.
public final class LibraryStore: @unchecked Sendable {
    public struct Options: Sendable {
        /// An import is refused when it would leave less than this free on the library's volume.
        public var minimumFreeBytes: Int64 = 5 * ByteCount.gibibyte
        /// The free bytes of the volume that holds a path. Replaceable for tests.
        public var freeSpace: @Sendable (URL) -> Int64? = { PathTools.volumeFreeBytes(at: $0) }
        public var now: @Sendable () -> Date = { Date() }
        public var previewCache: URL?
        /// The Steam folders that the library must stay out of and may import from only through
        /// the allow-list.
        public var steamGate: SteamGate = .standard
        /// `syncClient`: an id that is missing from the Steam client's Workshop list is believed
        /// gone (marked «отписано в Steam», or its copy removed after his own «Отписаться») only
        /// when a look at least this many seconds after the first look that missed it still
        /// misses it. 0: the first look is believed.
        public var clientAbsenceSeconds: Int64 = 10
        /// The same for a client list that is empty while more than one subscription would end.
        public var clientEmptyListSeconds: Int64 = 600

        public init() {}
    }

    public let paths: LibraryPaths
    public let options: Options
    let database: SQLiteDatabase
    let lock = NSRecursiveLock()
    /// How many calls of this object hold the import lock right now.
    let fileWork = FileWorkCount()

    /// Opens the library at `root`, creating the folder and the database when they do not exist
    /// and bringing an older database up to the current schema.
    public init(root: URL, options: Options = Options()) throws {
        paths = LibraryPaths(root: root, previewCache: options.previewCache)
        self.options = options
        try options.steamGate.requireOutside(paths.root, what: "the library")
        do {
            try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: paths.items, withIntermediateDirectories: true)
        } catch {
            throw LibraryError.io("cannot create the library folder \(paths.root.path): \(error.localizedDescription)")
        }
        // Several processes (the window app, the agent, the command) may open a new library at the
        // same moment. Creating the database, switching it to WAL and migrating it happen under a
        // file lock, one process after the other; the next one finds the work done.
        let openLock = try LibraryStore.lockFile(paths.openLockFile, timeout: 60, what: "another process is opening the library at \(paths.root.path)")
        defer { close(openLock) }
        database = try SQLiteDatabase(path: paths.database.path)
        try database.execRetryingWhileBusy("PRAGMA journal_mode = WAL")
        try database.exec("PRAGMA synchronous = NORMAL")
        try database.exec("PRAGMA foreign_keys = ON")
        let applied = try Schema.migrate(database)
        if applied.contains(3) || applied.contains(4) {
            try rebuildSearchIndex()
        }
    }

    /// Opens `url` and takes an exclusive `flock` on it, waiting up to `timeout` seconds. The lock
    /// ends when the returned descriptor is closed (or the process ends).
    static func lockFile(_ url: URL, timeout: Double, what: String) throws -> Int32 {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot open", url.path) }
        var waited = 0.0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else {
                let error = PathTools.posixError("cannot lock", url.path)
                close(descriptor)
                throw error
            }
            if waited >= timeout {
                close(descriptor)
                throw LibraryError.busy(what)
            }
            usleep(20_000)
            waited += 0.02
        }
        return descriptor
    }

    var nowSeconds: Int64 { Int64(options.now().timeIntervalSince1970) }

    /// True while this object copies or deletes files of the library (an import, a removal, a
    /// rescan, clearing up leftovers). Never waits, whatever the store is doing: a program asks it
    /// to decide whether it may end now without leaving half a copy behind.
    public var isWritingFiles: Bool { fileWork.value > 0 }

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        try lock.withLock(body)
    }

    public var schemaVersion: Int {
        locked { (try? Schema.version(of: database)) ?? 0 }
    }

    // MARK: Meta

    func meta(_ key: String) throws -> String? {
        try database.query("SELECT value FROM meta WHERE key = ?", [.text(key)]).first?.string("value")
    }

    func setMeta(_ key: String, _ value: String?) throws {
        if let value {
            try database.run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
        } else {
            try database.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    // MARK: Items

    static let itemColumns = "i.*, (f.item_key IS NOT NULL) AS is_favourite"
    static let itemFrom = "items i LEFT JOIN favourites f ON f.item_key = i.key"

    static func item(from row: SQLRow) -> LibraryItem {
        LibraryItem(
            key: row.string("key") ?? "",
            origin: ItemOrigin(rawValue: row.string("origin") ?? "") ?? .local,
            workshopID: row.string("workshop_id"),
            kind: row.string("kind") ?? "unknown",
            title: row.string("title") ?? "",
            description: row.string("description") ?? "",
            tags: JSONText.strings(row.string("tags")),
            contentRating: row.string("content_rating"),
            payloadFile: row.string("payload_file"),
            previewPath: row.string("preview_path"),
            dependency: row.string("dependency"),
            relativePath: row.string("relative_path"),
            filesPresent: row.bool("files_present"),
            sizeBytes: row.int("size_bytes") ?? 0,
            fileCount: Int(row.int("file_count") ?? 0),
            fingerprint: row.string("fingerprint"),
            sourcePath: row.string("source_path"),
            sourceDigest: row.string("source_digest"),
            scanSummary: JSONText.decode(ScanSummary.self, from: row.string("scan_summary")),
            issues: JSONText.strings(row.string("issues")),
            addedAt: row.int("added_at") ?? 0,
            importedAt: row.int("imported_at"),
            updatedAt: row.int("updated_at") ?? 0,
            isFavourite: row.bool("is_favourite"),
            installedManifest: row.string("installed_manifest"))
    }

    public func item(key: String) throws -> LibraryItem? {
        try locked {
            try database.query("SELECT \(LibraryStore.itemColumns) FROM \(LibraryStore.itemFrom) WHERE i.key = ?", [.text(key)])
                .first.map(LibraryStore.item(from:))
        }
    }

    /// The item with this key; throws `notFound` when there is none.
    public func requireItem(key: String) throws -> LibraryItem {
        guard let item = try item(key: key) else { throw LibraryError.notFound("no item with the key \(key)") }
        return item
    }

    /// The item whose files lie at this path below the library root (`items/<key>`,
    /// `base/projects/<group>/<name>`), when there is one.
    public func item(relativePath: String) throws -> LibraryItem? {
        try locked {
            try database.query("SELECT \(LibraryStore.itemColumns) FROM \(LibraryStore.itemFrom) WHERE i.relative_path = ? ORDER BY i.key LIMIT 1", [.text(relativePath)])
                .first.map(LibraryStore.item(from:))
        }
    }

    /// The folder of an item's files, when the library holds them.
    public func folder(of item: LibraryItem) -> URL? {
        guard item.filesPresent, let relative = item.relativePath, !relative.isEmpty else { return nil }
        return paths.root.appendingPathComponent(relative, isDirectory: true)
    }

    /// The preview image of an item: the one inside its folder, or the cached Workshop preview.
    public func previewURL(of item: LibraryItem) -> URL? {
        if let folder = folder(of: item), let preview = item.previewPath {
            let resolved = SafePath.resolve(preview, in: folder)
            if let url = resolved.url, FileManager.default.fileExists(atPath: url.path) { return url }
        }
        guard let id = item.workshopID,
              let file = try? locked({ try database.query("SELECT preview_file FROM workshop_metadata WHERE workshop_id = ?", [.text(id)]).first?.string("preview_file") }),
              !file.isEmpty else { return nil }
        let url = paths.previewCache.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The text for a full-text query: every word of `text` as a quoted prefix. Returns nil when
    /// the text holds no letter or digit. Quoting each word keeps FTS5's own syntax (operators,
    /// column filters, parentheses, quotes) out of the query whatever the text contains.
    ///
    /// Words are built from Unicode scalars, not from characters: a character (grapheme cluster)
    /// can join a letter with a following quote or colon, and that quote must never reach FTS5.
    /// A word holds only letters, digits and combining marks, so it cannot contain a quote.
    static func ftsQuery(_ text: String) -> String? {
        func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
            let properties = scalar.properties
            if properties.isAlphabetic || properties.numericType != nil { return true }
            switch properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: return true
            default: return false
            }
        }
        var words: [String] = []
        var current = String.UnicodeScalarView()
        var currentCount = 0
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if isWordScalar(scalar), scalar != "\"" {
                if currentCount < 64 {
                    current.append(scalar)
                    currentCount += 1
                }
            } else if currentCount > 0 {
                words.append(String(current))
                current = String.UnicodeScalarView()
                currentCount = 0
            }
            if words.count >= 16 { break }
        }
        if currentCount > 0, words.count < 16 { words.append(String(current)) }
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    static func likePattern(_ text: String) -> String {
        var pattern = "%"
        for character in text {
            if character == "%" || character == "_" || character == "\\" { pattern.append("\\") }
            pattern.append(character)
        }
        return pattern + "%"
    }

    public func search(_ query: ItemQuery = ItemQuery()) throws -> [LibraryItem] {
        try locked {
            var prefix = ""
            var sql = "SELECT \(LibraryStore.itemColumns)"
            var joins = " FROM \(LibraryStore.itemFrom)"
            var conditions: [String] = []
            var joinParameters: [SQLValue] = []
            var parameters: [SQLValue] = []
            var ranked = false

            let text = query.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty {
                let like = LibraryStore.likePattern(String(text.prefix(200)))
                if let match = LibraryStore.ftsQuery(text) {
                    // Materialised, so that the ranking function stays inside a plain query on the index.
                    prefix = "WITH r AS MATERIALIZED (SELECT key AS fts_key, bm25(items_fts, 0.0, 10.0, 1.0, 4.0) AS fts_rank FROM items_fts WHERE items_fts MATCH ?) "
                    joins += " LEFT JOIN r ON r.fts_key = i.key"
                    joinParameters.append(.text(match))
                    sql += ", r.fts_rank AS fts_rank"
                    ranked = true
                    conditions.append("(r.fts_key IS NOT NULL OR i.title LIKE ? ESCAPE '\\' OR i.key = ?)")
                } else {
                    conditions.append("(i.title LIKE ? ESCAPE '\\' OR i.key = ?)")
                }
                parameters.append(.text(like))
                parameters.append(.text(text))
            }
            if !query.kinds.isEmpty {
                conditions.append("i.kind IN (" + query.kinds.map { _ in "?" }.joined(separator: ", ") + ")")
                parameters += query.kinds.map { .text($0.lowercased()) }
            }
            for tag in query.tags {
                conditions.append("EXISTS (SELECT 1 FROM item_tags t WHERE t.item_key = i.key AND t.tag = ?)")
                parameters.append(.text(tag))
            }
            if let favourite = query.favourite {
                conditions.append(favourite ? "f.item_key IS NOT NULL" : "f.item_key IS NULL")
            }
            if let collection = query.collection {
                conditions.append("EXISTS (SELECT 1 FROM collection_items ci JOIN collections c ON c.id = ci.collection_id WHERE ci.item_key = i.key AND c.name = ?)")
                parameters.append(.text(collection))
            }
            if !query.ratings.isEmpty {
                conditions.append("LOWER(COALESCE(i.content_rating, '')) IN (" + query.ratings.map { _ in "?" }.joined(separator: ", ") + ")")
                parameters += query.ratings.map { .text($0.lowercased()) }
            }
            if let presence = query.presence {
                conditions.append(presence == .present ? "i.files_present = 1" : "i.files_present = 0")
            }
            if let origin = query.origin {
                conditions.append("i.origin = ?")
                parameters.append(.text(origin.rawValue))
            }
            sql += joins
            if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
            switch query.sort {
            case .relevance:
                sql += ranked ? " ORDER BY (r.fts_rank IS NULL), r.fts_rank, i.title COLLATE NOCASE, i.key" : " ORDER BY i.title COLLATE NOCASE, i.key"
            case .title: sql += " ORDER BY i.title COLLATE NOCASE, i.key"
            case .added: sql += " ORDER BY i.added_at DESC, i.key"
            case .size: sql += " ORDER BY i.size_bytes DESC, i.key"
            case .updated:
                sql += " ORDER BY COALESCE((SELECT m.time_updated FROM workshop_metadata m WHERE m.workshop_id = i.workshop_id AND m.result = 1), i.updated_at) DESC, i.key"
            case .recent:
                sql += " ORDER BY COALESCE((SELECT MAX(h.applied_at) FROM history h WHERE h.item_key = i.key), -1) DESC, i.title COLLATE NOCASE, i.key"
            }
            if let limit = query.limit {
                sql += " LIMIT \(max(0, limit)) OFFSET \(max(0, query.offset))"
            } else if query.offset > 0 {
                sql += " LIMIT -1 OFFSET \(query.offset)"
            }
            return try database.query(prefix + sql, joinParameters + parameters).map(LibraryStore.item(from:))
        }
    }

    /// Every tag in use with the number of items that carry it.
    public func tagCounts() throws -> [(tag: String, count: Int)] {
        try locked {
            try database.query("SELECT tag, COUNT(*) AS n FROM item_tags GROUP BY tag ORDER BY n DESC, tag").map {
                ($0.string("tag") ?? "", Int($0.int("n") ?? 0))
            }
        }
    }

    // MARK: Search index

    /// Rewrites the full-text row of one item from its row and from the Workshop metadata.
    ///
    /// The row of an item in `items_fts` has the rowid that `search_rows` gives its key, so it is
    /// found and replaced without scanning the index.
    func reindex(key: String) throws {
        let existing = try database.scalarInt("SELECT id FROM search_rows WHERE key = ?", [.text(key)])
        if let existing {
            try database.run("DELETE FROM items_fts WHERE rowid = ?", [.integer(existing)])
        }
        guard let row = try database.query("""
            SELECT i.title, i.description, i.tags, i.workshop_id, m.title AS m_title, m.description AS m_description, m.tags AS m_tags
            FROM items i LEFT JOIN workshop_metadata m ON m.workshop_id = i.workshop_id WHERE i.key = ?
            """, [.text(key)]).first else {
            if let existing { try database.run("DELETE FROM search_rows WHERE id = ?", [.integer(existing)]) }
            return
        }
        let rowID: Int64
        if let existing {
            rowID = existing
        } else {
            try database.run("INSERT INTO search_rows(key) VALUES(?)", [.text(key)])
            rowID = database.lastInsertRowID
        }
        var title = row.string("title") ?? ""
        if let other = row.string("m_title"), !other.isEmpty, other != title { title += title.isEmpty ? other : "\n" + other }
        var description = row.string("description") ?? ""
        if let other = row.string("m_description"), !other.isEmpty, other != description { description += description.isEmpty ? other : "\n" + other }
        var tags = JSONText.strings(row.string("tags"))
        for tag in JSONText.strings(row.string("m_tags")) where !tags.contains(where: { $0.lowercased() == tag.lowercased() }) {
            tags.append(tag)
        }
        try database.run("INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(?, ?, ?, ?, ?)",
                         [.integer(rowID), .text(key), .text(title), .text(description), .text(tags.joined(separator: " , "))])
    }

    /// Drops the search row of an item that no longer exists.
    func removeFromSearchIndex(key: String) throws {
        guard let existing = try database.scalarInt("SELECT id FROM search_rows WHERE key = ?", [.text(key)]) else { return }
        try database.run("DELETE FROM items_fts WHERE rowid = ?", [.integer(existing)])
        try database.run("DELETE FROM search_rows WHERE id = ?", [.integer(existing)])
    }

    public func rebuildSearchIndex() throws {
        try locked {
            try database.transaction {
                try database.run("DELETE FROM items_fts")
                try database.run("DELETE FROM search_rows")
                for row in try database.query("SELECT key FROM items") {
                    if let key = row.string("key") { try reindex(key: key) }
                }
            }
        }
    }

    func replaceTags(key: String, tags: [String]) throws {
        try database.run("DELETE FROM item_tags WHERE item_key = ?", [.text(key)])
        for tag in tags where !tag.isEmpty {
            try database.run("INSERT OR IGNORE INTO item_tags(item_key, tag) VALUES(?, ?)", [.text(key), .text(tag)])
        }
    }

    // MARK: Favourites

    public func favourites() throws -> [LibraryItem] {
        try locked {
            try database.query("SELECT \(LibraryStore.itemColumns) FROM favourites f JOIN items i ON i.key = f.item_key ORDER BY f.position, f.item_key")
                .map(LibraryStore.item(from:))
        }
    }

    /// Marks an item as a favourite; returns false when it already was one.
    @discardableResult
    public func addFavourite(key: String) throws -> Bool {
        try locked {
            _ = try requireItem(key: key)
            return try database.transaction {
                let next = (try database.scalarInt("SELECT COALESCE(MAX(position), 0) + 1 FROM favourites")) ?? 1
                return try database.run("INSERT OR IGNORE INTO favourites(item_key, position, added_at) VALUES(?, ?, ?)",
                                        [.text(key), .integer(next), .integer(nowSeconds)]) > 0
            }
        }
    }

    @discardableResult
    public func removeFavourite(key: String) throws -> Bool {
        try locked { try database.run("DELETE FROM favourites WHERE item_key = ?", [.text(key)]) > 0 }
    }

    // MARK: Collections

    public func collections() throws -> [LibraryCollection] {
        try locked {
            try database.query("""
                SELECT c.id, c.name, c.workshop_collection_id, c.created_at,
                       (SELECT COUNT(*) FROM collection_items ci WHERE ci.collection_id = c.id) AS n
                FROM collections c ORDER BY c.name COLLATE NOCASE
                """).map {
                LibraryCollection(id: $0.int("id") ?? 0, name: $0.string("name") ?? "", workshopCollectionID: $0.string("workshop_collection_id"),
                                  createdAt: $0.int("created_at") ?? 0, itemCount: Int($0.int("n") ?? 0))
            }
        }
    }

    static func validName(_ name: String, what: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 200, !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw LibraryError.invalid("\(what) name must be 1 to 200 bytes of printable text")
        }
        return trimmed
    }

    func collectionID(named name: String) throws -> Int64 {
        guard let id = try database.scalarInt("SELECT id FROM collections WHERE name = ?", [.text(name.trimmingCharacters(in: .whitespacesAndNewlines))]) else {
            throw LibraryError.notFound("no collection named \(name)")
        }
        return id
    }

    @discardableResult
    public func createCollection(name: String, workshopCollectionID: String? = nil) throws -> LibraryCollection {
        try locked {
            let name = try LibraryStore.validName(name, what: "a collection")
            if try database.scalarInt("SELECT id FROM collections WHERE name = ?", [.text(name)]) != nil {
                throw LibraryError.invalid("a collection named \(name) already exists")
            }
            try database.run("INSERT INTO collections(name, workshop_collection_id, created_at) VALUES(?, ?, ?)",
                             [.text(name), .optional(workshopCollectionID), .integer(nowSeconds)])
            return LibraryCollection(id: database.lastInsertRowID, name: name, workshopCollectionID: workshopCollectionID, createdAt: nowSeconds, itemCount: 0)
        }
    }

    public func deleteCollection(name: String) throws {
        try locked {
            let id = try collectionID(named: name)
            try database.transaction {
                try database.run("DELETE FROM collection_items WHERE collection_id = ?", [.integer(id)])
                try database.run("DELETE FROM collections WHERE id = ?", [.integer(id)])
            }
        }
    }

    public func renameCollection(from old: String, to new: String) throws {
        try locked {
            let id = try collectionID(named: old)
            let name = try LibraryStore.validName(new, what: "a collection")
            if let other = try database.scalarInt("SELECT id FROM collections WHERE name = ?", [.text(name)]), other != id {
                throw LibraryError.invalid("a collection named \(name) already exists")
            }
            try database.run("UPDATE collections SET name = ? WHERE id = ?", [.text(name), .integer(id)])
        }
    }

    /// Adds items at the end of a collection, in the order given. Returns how many were new.
    @discardableResult
    public func addToCollection(name: String, keys: [String]) throws -> Int {
        try locked {
            let id = try collectionID(named: name)
            for key in keys { _ = try requireItem(key: key) }
            return try database.transaction {
                var position = (try database.scalarInt("SELECT COALESCE(MAX(position), 0) FROM collection_items WHERE collection_id = ?", [.integer(id)])) ?? 0
                var added = 0
                for key in keys {
                    position += 1
                    added += try database.run("INSERT OR IGNORE INTO collection_items(collection_id, item_key, position, added_at) VALUES(?, ?, ?, ?)",
                                              [.integer(id), .text(key), .integer(position), .integer(nowSeconds)])
                }
                return added
            }
        }
    }

    @discardableResult
    public func removeFromCollection(name: String, keys: [String]) throws -> Int {
        try locked {
            let id = try collectionID(named: name)
            var removed = 0
            for key in keys {
                removed += try database.run("DELETE FROM collection_items WHERE collection_id = ? AND item_key = ?", [.integer(id), .text(key)])
            }
            return removed
        }
    }

    /// The names of the collections that hold an item.
    public func collectionNames(holding key: String) throws -> [String] {
        try locked {
            try database.query("""
                SELECT c.name FROM collection_items ci JOIN collections c ON c.id = ci.collection_id
                WHERE ci.item_key = ? ORDER BY c.name COLLATE NOCASE
                """, [.text(key)]).compactMap { $0.string("name") }
        }
    }

    public func items(inCollection name: String) throws -> [LibraryItem] {
        try locked {
            let id = try collectionID(named: name)
            return try database.query("""
                SELECT \(LibraryStore.itemColumns) FROM collection_items ci JOIN items i ON i.key = ci.item_key
                LEFT JOIN favourites f ON f.item_key = i.key WHERE ci.collection_id = ? ORDER BY ci.position, ci.item_key
                """, [.integer(id)]).map(LibraryStore.item(from:))
        }
    }

    // MARK: History

    public static let maximumHistoryEntries = 1000

    /// Records that a wallpaper was applied. The oldest entries beyond the limit are dropped.
    public func recordApplied(key: String, display: String? = nil, at date: Date? = nil) throws {
        try locked {
            _ = try requireItem(key: key)
            let moment = date.map { Int64($0.timeIntervalSince1970) } ?? nowSeconds
            try database.transaction {
                try database.run("INSERT INTO history(item_key, applied_at, display) VALUES(?, ?, ?)", [.text(key), .integer(moment), .optional(display)])
                try database.run("DELETE FROM history WHERE id NOT IN (SELECT id FROM history ORDER BY applied_at DESC, id DESC LIMIT \(LibraryStore.maximumHistoryEntries))")
            }
        }
    }

    public func history(limit: Int = 50) throws -> [HistoryEntry] {
        try locked {
            try database.query("""
                SELECT h.id, h.item_key, h.applied_at, h.display, i.title FROM history h LEFT JOIN items i ON i.key = h.item_key
                ORDER BY h.applied_at DESC, h.id DESC LIMIT ?
                """, [.int(max(0, limit))]).map {
                HistoryEntry(id: $0.int("id") ?? 0, itemKey: $0.string("item_key") ?? "", appliedAt: $0.int("applied_at") ?? 0,
                             display: $0.string("display"), title: $0.string("title"))
            }
        }
    }

    public func clearHistory() throws {
        try locked { _ = try database.run("DELETE FROM history") }
    }

    // MARK: Per-wallpaper settings

    /// The settings of an item; the defaults when nothing was stored.
    public func settings(key: String) throws -> ItemSettings {
        try locked {
            guard let row = try database.query("""
                SELECT properties, volume, network_allowed, updated_at, muted, options, engine FROM item_settings WHERE item_key = ?
                """, [.text(key)]).first else {
                return ItemSettings(itemKey: key)
            }
            return ItemSettings(itemKey: key,
                                properties: JSONText.decode([String: PropertyValue].self, from: row.string("properties")) ?? [:],
                                volume: row.double("volume"), networkAllowed: row.bool("network_allowed"), updatedAt: row.int("updated_at"),
                                muted: row.int("muted").map { $0 != 0 },
                                options: JSONText.decode(PlaybackOptions.self, from: row.string("options")) ?? PlaybackOptions(),
                                engine: row.string("engine").flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    public func saveSettings(_ settings: ItemSettings) throws {
        try locked {
            _ = try requireItem(key: settings.itemKey)
            if let volume = settings.volume, !(volume >= 0 && volume <= 1) {
                throw LibraryError.invalid("the volume must be between 0 and 1")
            }
            for name in settings.properties.keys where name.isEmpty || name.utf8.count > 200 {
                throw LibraryError.invalid("a property name must be 1 to 200 bytes")
            }
            try settings.options.validate()
            if let engine = settings.engine {
                // An engine is named as the agent names its scene hosts: a short word.
                let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
                guard !engine.isEmpty, engine.utf8.count <= 40, engine.unicodeScalars.allSatisfy(allowed.contains), engine != "auto" else {
                    throw LibraryError.invalid("the engine must be a name of 1 to 40 letters, digits, - or _ (leave it out for auto)")
                }
            }
            try database.run("""
                INSERT INTO item_settings(item_key, properties, volume, network_allowed, updated_at, muted, options, engine) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(item_key) DO UPDATE SET properties = excluded.properties, volume = excluded.volume,
                    network_allowed = excluded.network_allowed, updated_at = excluded.updated_at, muted = excluded.muted,
                    options = excluded.options, engine = excluded.engine
                """, [.text(settings.itemKey), .text(JSONText.encode(settings.properties)), .optional(settings.volume),
                      .bool(settings.networkAllowed), .integer(nowSeconds), settings.muted.map { SQLValue.bool($0) } ?? .null,
                      .text(JSONText.encode(settings.options)), .optional(settings.engine)])
        }
    }

    /// The keys of the items the owner saved something for: a property value, a sound choice, a
    /// loudness, a playback option, a scene engine or the permission to reach the network. A row
    /// that holds only defaults does not count.
    public func keysWithSettings() throws -> Set<String> {
        try locked {
            Set(try database.query("""
                SELECT item_key FROM item_settings
                WHERE volume IS NOT NULL OR muted IS NOT NULL OR network_allowed != 0 OR engine IS NOT NULL
                   OR (properties IS NOT NULL AND properties NOT IN ('', '{}'))
                   OR (options IS NOT NULL AND options NOT IN ('', '{}'))
                """).compactMap { $0.string("item_key") })
        }
    }

    public func resetSettings(key: String) throws {
        try locked { _ = try database.run("DELETE FROM item_settings WHERE item_key = ?", [.text(key)]) }
    }

    // MARK: Workshop metadata

    public func metadata(workshopID: String) throws -> WorkshopFileDetails? {
        try locked {
            try database.query("SELECT * FROM workshop_metadata WHERE workshop_id = ?", [.text(workshopID)]).first.map(LibraryStore.details(from:))
        }
    }

    static func details(from row: SQLRow) -> WorkshopFileDetails {
        var details = WorkshopFileDetails(workshopID: row.string("workshop_id") ?? "", result: Int(row.int("result") ?? 0), fetchedAt: row.int("fetched_at") ?? 0)
        details.title = row.string("title")
        details.description = row.string("description")
        details.fileSize = row.int("file_size")
        details.previewURL = row.string("preview_url")
        details.previewFile = row.string("preview_file")
        details.timeCreated = row.int("time_created")
        details.timeUpdated = row.int("time_updated")
        details.visibility = row.int("visibility").map { Int($0) }
        details.banned = row.bool("banned")
        details.tags = JSONText.strings(row.string("tags"))
        details.kind = row.string("kind")
        details.contentRating = row.string("content_rating")
        details.creatorAppID = row.int("creator_app_id").map { Int($0) }
        details.consumerAppID = row.int("consumer_app_id").map { Int($0) }
        details.creator = WorkshopFileDetails.steamID(row.string("creator"))
        details.subscriptions = row.int("subscriptions")
        details.favorited = row.int("favorited")
        details.views = row.int("views")
        details.hcontentFile = row.string("hcontent_file")
        details.starRating = row.double("star_rating")
        details.totalVotes = row.int("total_votes")
        details.numComments = row.int("num_comments")
        details.numChildren = row.int("num_children")
        details.authorName = row.string("author_name")
        details.shortDescription = row.string("short_description")
        return details
    }

    /// Stores what the Web API returned. A reply without details (result 9) keeps the title and
    /// the other fields of an earlier reply, so that an item that was removed from the Workshop
    /// keeps its name here.
    public func saveMetadata(_ records: [WorkshopFileDetails]) throws {
        try locked {
            try database.transaction {
                for record in records {
                    try database.run("""
                        INSERT INTO workshop_metadata(workshop_id, result, title, description, file_size, preview_url, time_created, time_updated,
                            visibility, banned, tags, kind, content_rating, creator_app_id, consumer_app_id, subscriptions, favorited, views, fetched_at, creator,
                            hcontent_file, star_rating, total_votes, num_comments, num_children, author_name, short_description)
                        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(workshop_id) DO UPDATE SET
                            result = excluded.result,
                            title = COALESCE(excluded.title, title),
                            description = COALESCE(excluded.description, description),
                            file_size = COALESCE(excluded.file_size, file_size),
                            preview_url = COALESCE(excluded.preview_url, preview_url),
                            time_created = COALESCE(excluded.time_created, time_created),
                            time_updated = COALESCE(excluded.time_updated, time_updated),
                            visibility = COALESCE(excluded.visibility, visibility),
                            banned = excluded.banned,
                            tags = CASE WHEN excluded.result = 1 THEN excluded.tags ELSE tags END,
                            kind = COALESCE(excluded.kind, kind),
                            content_rating = COALESCE(excluded.content_rating, content_rating),
                            creator_app_id = COALESCE(excluded.creator_app_id, creator_app_id),
                            consumer_app_id = COALESCE(excluded.consumer_app_id, consumer_app_id),
                            subscriptions = COALESCE(excluded.subscriptions, subscriptions),
                            favorited = COALESCE(excluded.favorited, favorited),
                            views = COALESCE(excluded.views, views),
                            fetched_at = excluded.fetched_at,
                            creator = COALESCE(excluded.creator, creator),
                            hcontent_file = COALESCE(excluded.hcontent_file, hcontent_file),
                            star_rating = COALESCE(excluded.star_rating, star_rating),
                            total_votes = COALESCE(excluded.total_votes, total_votes),
                            num_comments = COALESCE(excluded.num_comments, num_comments),
                            num_children = COALESCE(excluded.num_children, num_children),
                            author_name = COALESCE(excluded.author_name, author_name),
                            short_description = COALESCE(excluded.short_description, short_description)
                        """, [
                            .text(record.workshopID), .int(record.result), .optional(record.title), .optional(record.description),
                            .optional(record.fileSize), .optional(record.previewURL), .optional(record.timeCreated), .optional(record.timeUpdated),
                            .optional(record.visibility), .bool(record.banned), .text(JSONText.encode(record.tags)), .optional(record.kind),
                            .optional(record.contentRating), .optional(record.creatorAppID), .optional(record.consumerAppID),
                            .optional(record.subscriptions), .optional(record.favorited), .optional(record.views), .integer(record.fetchedAt),
                            .optional(WorkshopFileDetails.steamID(record.creator)),
                            .optional(record.hcontentFile), .optional(record.starRating), .optional(record.totalVotes),
                            .optional(record.numComments), .optional(record.numChildren), .optional(record.authorName),
                            .optional(record.shortDescription),
                        ])
                    try applyMetadata(workshopID: record.workshopID)
                }
            }
        }
    }

    /// Copies Workshop title, description, tags, kind and rating into the item row of an item
    /// whose files are not here (for an imported item `project.json` is the authority), and
    /// refreshes the search index either way.
    func applyMetadata(workshopID: String) throws {
        guard let metadata = try database.query("SELECT * FROM workshop_metadata WHERE workshop_id = ?", [.text(workshopID)]).first.map(LibraryStore.details(from:)) else { return }
        for row in try database.query("SELECT key, files_present, title, tags, content_rating FROM items WHERE workshop_id = ?", [.text(workshopID)]) {
            guard let key = row.string("key") else { continue }
            if !row.bool("files_present") {
                let tags = metadata.tags.isEmpty ? JSONText.strings(row.string("tags")) : metadata.tags
                let existingTitle = row.string("title") ?? ""
                try database.run("""
                    UPDATE items SET title = ?, description = COALESCE(?, description), tags = ?, kind = COALESCE(?, kind),
                        content_rating = COALESCE(?, content_rating), updated_at = ? WHERE key = ?
                    """, [.text(metadata.title.flatMap { $0.isEmpty ? nil : $0 } ?? existingTitle), .optional(metadata.description), .text(JSONText.encode(tags)),
                          .optional(metadata.kind), .optional(metadata.contentRating), .integer(nowSeconds), .text(key)])
                try replaceTags(key: key, tags: tags)
            } else {
                // Fill what project.json left empty.
                if (row.string("title") ?? "").isEmpty, let title = metadata.title, !title.isEmpty {
                    try database.run("UPDATE items SET title = ? WHERE key = ?", [.text(title), .text(key)])
                }
                if row.string("content_rating") == nil, let rating = metadata.contentRating {
                    try database.run("UPDATE items SET content_rating = ? WHERE key = ?", [.text(rating), .text(key)])
                }
                if JSONText.strings(row.string("tags")).isEmpty, !metadata.tags.isEmpty {
                    try database.run("UPDATE items SET tags = ? WHERE key = ?", [.text(JSONText.encode(metadata.tags)), .text(key)])
                    try replaceTags(key: key, tags: metadata.tags)
                }
            }
            try reindex(key: key)
        }
    }

    func setPreviewFile(workshopID: String, file: String?) throws {
        try locked { _ = try database.run("UPDATE workshop_metadata SET preview_file = ? WHERE workshop_id = ?", [.optional(file), .text(workshopID)]) }
    }

    /// The ids whose metadata is missing or older than `maximumAge` seconds, out of `ids`. A record
    /// that is not a clear answer (a result other than 1 and 9, which an earlier version stored
    /// for ids a reply left out) counts as missing.
    public func idsNeedingMetadata(among ids: [String], maximumAge: Int64?) throws -> [String] {
        try locked {
            var result: [String] = []
            for id in ids {
                let fetched = try database.scalarInt("SELECT fetched_at FROM workshop_metadata WHERE workshop_id = ? AND result IN (1, 9)", [.text(id)])
                if let fetched {
                    if let maximumAge, nowSeconds - fetched > maximumAge { result.append(id) }
                } else {
                    result.append(id)
                }
            }
            return result
        }
    }

    /// The ids of available Workshop files that have a preview address and no image in the cache.
    public func idsWithoutPreview() throws -> [String] {
        try locked {
            try database.query("SELECT workshop_id, preview_file FROM workshop_metadata WHERE result = 1 AND preview_url IS NOT NULL ORDER BY workshop_id").compactMap { row in
                guard let id = row.string("workshop_id") else { return nil }
                if let file = row.string("preview_file"), !file.isEmpty,
                   FileManager.default.fileExists(atPath: paths.previewCache.appendingPathComponent(file).path) {
                    return nil
                }
                return id
            }
        }
    }

    /// Every Workshop id the library knows: items and wanted lists.
    public func knownWorkshopIDs() throws -> [String] {
        try locked {
            try database.query("""
                SELECT workshop_id FROM items WHERE workshop_id IS NOT NULL
                UNION SELECT workshop_id FROM wanted_items ORDER BY 1
                """).compactMap { $0.string("workshop_id") }
        }
    }

    // MARK: Wanted lists

    public struct WantedImportSummary: Codable, Sendable, Equatable {
        public var list: String
        public var kind: WantedList.Kind
        public var total: Int
        public var added: Int
        public var alreadyListed: Int
        public var present: Int
        public var favouritesMarked: Int
    }

    public func wantedLists() throws -> [WantedList] {
        try locked {
            try database.query("""
                SELECT l.*, (SELECT COUNT(*) FROM wanted_items w WHERE w.list_id = l.id) AS n,
                       (SELECT COUNT(*) FROM wanted_items w JOIN items i ON i.key = w.workshop_id WHERE w.list_id = l.id AND i.files_present = 1) AS present
                FROM wanted_lists l ORDER BY l.name COLLATE NOCASE
                """).map {
                WantedList(id: $0.int("id") ?? 0, name: $0.string("name") ?? "", kind: WantedList.Kind(rawValue: $0.string("kind") ?? "") ?? .custom,
                           source: $0.string("source"), declaredTotal: $0.int("declared_total").map { Int($0) },
                           createdAt: $0.int("created_at") ?? 0, updatedAt: $0.int("updated_at") ?? 0,
                           itemCount: Int($0.int("n") ?? 0), presentCount: Int($0.int("present") ?? 0))
            }
        }
    }

    public func wantedItems(list name: String) throws -> [WantedItem] {
        try locked {
            guard let id = try database.scalarInt("SELECT id FROM wanted_lists WHERE name = ?", [.text(name)]) else {
                throw LibraryError.notFound("no wanted list named \(name)")
            }
            return try database.query("""
                SELECT w.workshop_id, w.position, COALESCE(NULLIF(i.title, ''), w.title) AS title, COALESCE(i.files_present, 0) AS present
                FROM wanted_items w LEFT JOIN items i ON i.key = w.workshop_id WHERE w.list_id = ? ORDER BY w.position
                """, [.integer(id)]).map {
                WantedItem(workshopID: $0.string("workshop_id") ?? "", position: Int($0.int("position") ?? 0), title: $0.string("title"), present: $0.bool("present"))
            }
        }
    }

    /// The wanted lists that hold a Workshop id, ordered by name. Nothing is counted for them:
    /// `itemCount` and `presentCount` are those of the whole list, as `wantedLists()` gives them.
    public func wantedLists(containing workshopID: String) throws -> [WantedList] {
        guard let id = WorkshopID.normalize(workshopID) else { return [] }
        let names: Set<String> = try locked {
            Set(try database.query("""
                SELECT l.name FROM wanted_lists l JOIN wanted_items w ON w.list_id = l.id WHERE w.workshop_id = ?
                """, [.text(id)]).compactMap { $0.string("name") })
        }
        guard !names.isEmpty else { return [] }
        return try wantedLists().filter { names.contains($0.name) }
    }

    /// Takes a Workshop id off every wanted list. The item row, its favourite mark and its
    /// collections stay. Returns how many list entries went.
    @discardableResult
    public func dropWanted(workshopID: String) throws -> Int {
        try locked { try database.run("DELETE FROM wanted_items WHERE workshop_id = ?", [.text(workshopID)]) }
    }

    /// The moment each item was last applied, by item key (seconds since 1970), from the history.
    public func lastApplied() throws -> [String: Int64] {
        try locked {
            var result: [String: Int64] = [:]
            for row in try database.query("SELECT item_key, MAX(applied_at) AS moment FROM history GROUP BY item_key") {
                if let key = row.string("item_key"), let moment = row.int("moment") { result[key] = moment }
            }
            return result
        }
    }

    public func deleteWantedList(name: String) throws {
        try locked {
            guard let id = try database.scalarInt("SELECT id FROM wanted_lists WHERE name = ?", [.text(name)]) else {
                throw LibraryError.notFound("no wanted list named \(name)")
            }
            try database.transaction {
                try database.run("DELETE FROM wanted_items WHERE list_id = ?", [.integer(id)])
                try database.run("DELETE FROM wanted_lists WHERE id = ?", [.integer(id)])
            }
        }
    }

    /// Stores a wanted list in the order given. Without `append` the list is replaced; with it,
    /// ids that are not listed yet go to the end. Every id gets an item row (without files) so
    /// that it can be searched, collected and marked; ids of a `favourites` list are marked as
    /// favourites in the same order unless `markFavourites` is false.
    @discardableResult
    public func saveWantedList(name: String, kind: WantedList.Kind, source: String?, declaredTotal: Int?,
                               entries: [WantedEntry], append: Bool = false, markFavourites: Bool = true) throws -> WantedImportSummary {
        try locked {
            let name = try LibraryStore.validName(name, what: "a wanted list")
            var seen: Set<String> = []
            var clean: [WantedEntry] = []
            for entry in entries {
                guard let id = WorkshopID.normalize(entry.workshopID) else {
                    throw LibraryError.invalid("\(entry.workshopID) is not a Workshop id")
                }
                if seen.insert(id).inserted { clean.append(WantedEntry(workshopID: id, title: entry.title)) }
            }
            return try database.transaction {
                let moment = nowSeconds
                let listID: Int64
                if let existing = try database.scalarInt("SELECT id FROM wanted_lists WHERE name = ?", [.text(name)]) {
                    listID = existing
                    try database.run("UPDATE wanted_lists SET kind = ?, source = ?, declared_total = COALESCE(?, declared_total), updated_at = ? WHERE id = ?",
                                     [.text(kind.rawValue), .optional(source), .optional(declaredTotal), .integer(moment), .integer(listID)])
                    if !append { try database.run("DELETE FROM wanted_items WHERE list_id = ?", [.integer(listID)]) }
                } else {
                    try database.run("INSERT INTO wanted_lists(name, kind, source, declared_total, created_at, updated_at) VALUES(?, ?, ?, ?, ?, ?)",
                                     [.text(name), .text(kind.rawValue), .optional(source), .optional(declaredTotal), .integer(moment), .integer(moment)])
                    listID = database.lastInsertRowID
                }
                var position = (try database.scalarInt("SELECT COALESCE(MAX(position), 0) FROM wanted_items WHERE list_id = ?", [.integer(listID)])) ?? 0
                var added = 0
                var favouritesMarked = 0
                var nextFavourite = (try database.scalarInt("SELECT COALESCE(MAX(position), 0) FROM favourites")) ?? 0
                for entry in clean {
                    if try database.scalarInt("SELECT 1 FROM wanted_items WHERE list_id = ? AND workshop_id = ?", [.integer(listID), .text(entry.workshopID)]) != nil {
                        if let title = entry.title, !title.isEmpty {
                            try database.run("UPDATE wanted_items SET title = ? WHERE list_id = ? AND workshop_id = ?", [.text(title), .integer(listID), .text(entry.workshopID)])
                        }
                        continue
                    }
                    position += 1
                    added += 1
                    try database.run("INSERT INTO wanted_items(list_id, workshop_id, position, title) VALUES(?, ?, ?, ?)",
                                     [.integer(listID), .text(entry.workshopID), .integer(position), .optional(entry.title)])
                    try ensurePlaceholder(workshopID: entry.workshopID, title: entry.title, moment: moment)
                    if kind == .favourites, markFavourites {
                        nextFavourite += 1
                        favouritesMarked += try database.run("INSERT OR IGNORE INTO favourites(item_key, position, added_at) VALUES(?, ?, ?)",
                                                             [.text(entry.workshopID), .integer(nextFavourite), .integer(moment)])
                    }
                }
                let total = Int((try database.scalarInt("SELECT COUNT(*) FROM wanted_items WHERE list_id = ?", [.integer(listID)])) ?? 0)
                let present = Int((try database.scalarInt("""
                    SELECT COUNT(*) FROM wanted_items w JOIN items i ON i.key = w.workshop_id WHERE w.list_id = ? AND i.files_present = 1
                    """, [.integer(listID)])) ?? 0)
                return WantedImportSummary(list: name, kind: kind, total: total, added: added, alreadyListed: clean.count - added,
                                           present: present, favouritesMarked: favouritesMarked)
            }
        }
    }

    /// Makes sure a Workshop id has an item row. A new row has no files; its title comes from the
    /// source of the wanted list or from metadata that is already stored.
    func ensurePlaceholder(workshopID: String, title: String?, moment: Int64) throws {
        if let row = try database.query("SELECT title FROM items WHERE key = ?", [.text(workshopID)]).first {
            if (row.string("title") ?? "").isEmpty, let title, !title.isEmpty {
                try database.run("UPDATE items SET title = ?, updated_at = ? WHERE key = ?", [.text(title), .integer(moment), .text(workshopID)])
                try reindex(key: workshopID)
            }
            return
        }
        try database.run("INSERT INTO items(key, origin, workshop_id, kind, title, added_at, updated_at) VALUES(?, 'workshop', ?, 'unknown', ?, ?, ?)",
                         [.text(workshopID), .text(workshopID), .text(title ?? ""), .integer(moment), .integer(moment)])
        try applyMetadata(workshopID: workshopID)
        try reindex(key: workshopID)
    }

    // MARK: Status

    public func status() throws -> LibraryStatus {
        try locked {
            let kinds = try database.query("""
                SELECT kind, SUM(files_present) AS present, SUM(1 - files_present) AS missing, SUM(CASE WHEN files_present = 1 THEN size_bytes ELSE 0 END) AS bytes
                FROM items GROUP BY kind ORDER BY kind
                """).map {
                LibraryStatus.KindCount(kind: $0.string("kind") ?? "", present: Int($0.int("present") ?? 0), missing: Int($0.int("missing") ?? 0), bytes: $0.int("bytes") ?? 0)
            }
            func count(_ sql: String) throws -> Int { Int((try database.scalarInt(sql)) ?? 0) }
            let present = kinds.reduce(0) { $0 + $1.present }
            let missing = kinds.reduce(0) { $0 + $1.missing }
            return LibraryStatus(
                root: paths.root.path,
                schemaVersion: try Schema.version(of: database),
                sqliteVersion: SQLiteDatabase.libraryVersion,
                itemCount: present + missing, presentCount: present, missingCount: missing,
                itemBytes: (try database.scalarInt("SELECT COALESCE(SUM(size_bytes), 0) FROM items WHERE files_present = 1 AND origin != 'stock'")) ?? 0,
                kinds: kinds,
                basePresent: FileTree.entryKind(atPath: paths.baseAssets.path) == .directory,
                baseBytes: Int64(try meta("base.size_bytes") ?? "") ?? 0,
                baseFileCount: Int(try meta("base.file_count") ?? "") ?? 0,
                baseImportedAt: Int64(try meta("base.imported_at") ?? ""),
                baseProvisional: try meta("base.provisional"),
                stockCount: try count("SELECT COUNT(*) FROM items WHERE origin = 'stock' AND files_present = 1"),
                favouriteCount: try count("SELECT COUNT(*) FROM favourites"),
                collectionCount: try count("SELECT COUNT(*) FROM collections"),
                playlistCount: try count("SELECT COUNT(*) FROM playlists WHERE kind = 'saved'"),
                historyCount: try count("SELECT COUNT(*) FROM history"),
                wantedLists: try wantedLists(),
                metadataCount: try count("SELECT COUNT(*) FROM workshop_metadata"),
                metadataUnavailableCount: try count("SELECT COUNT(*) FROM workshop_metadata WHERE result = 9"),
                freeBytes: options.freeSpace(paths.root),
                minimumFreeBytes: options.minimumFreeBytes)
        }
    }
}

/// A counter that can be read from any thread without waiting for the store.
final class FileWorkCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func enter() { lock.withLock { count += 1 } }
    func leave() { lock.withLock { count -= 1 } }
}

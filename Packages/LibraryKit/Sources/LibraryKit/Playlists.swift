import Foundation

// Playlists: ordered lists of entries with the settings the agent's `set-playlist` request takes.
// The library only keeps them; the window resolves a playlist into paths and settings and hands
// it to the agent, which plays it by itself.
//
// Since schema 8 (round 2 of 1.0.0) there are two kinds, as in Wallpaper Engine:
// - a **saved** playlist («Сохраненные списки воспроизведения»), named, the name unique among
//   the saved ones (case ignored in any script);
// - the playlist of a **display**: the strip in the bottom bar of the window, one per display,
//   tied to the display's UUID. It carries the name of the saved playlist it was loaded from or
//   saved as ("" when it never was). A display that is not connected keeps its playlist.
//
// A playlist is a list of **entries**. An entry names a wallpaper and may carry the name of a
// local preset and, in the mode `daytime`, the fraction of the day at which it ends. The same
// wallpaper may have several entries. A wallpaper that is not downloaded (a row without files)
// may be in a playlist; it is left out when the playlist is resolved.
//
// A playlist is named by a `PlaylistRef`. The functions that take a `name:` are those of before
// schema 8; they act on the saved playlists and keep their meaning for a playlist without
// repeats.

extension LibraryStore {
    static func playlist(from row: SQLRow) -> Playlist {
        let settings = PlaylistSettings(
            order: PlaylistSettings.Order(rawValue: row.string("item_order") ?? "") ?? .sequence,
            mode: PlaylistSettings.Mode(rawValue: row.string("mode") ?? "") ?? .timer,
            intervalSeconds: Int(row.int("interval_seconds") ?? 1800),
            times: JSONText.strings(row.string("times")),
            transition: PlaylistSettings.Transition(rawValue: row.string("transition") ?? "") ?? .fade,
            transitionSeconds: row.double("transition_seconds") ?? 1,
            beginFirst: row.bool("begin_first"), intro: row.bool("intro"),
            changeOnVideoEnd: row.bool("change_on_video_end"), changeWhilePaused: row.bool("change_while_paused"))
        return Playlist(id: row.int("id") ?? 0, name: row.string("name") ?? "", settings: settings,
                        createdAt: row.int("created_at") ?? 0, updatedAt: row.int("updated_at") ?? 0,
                        itemCount: Int(row.int("n") ?? 0), presentCount: Int(row.int("present") ?? 0),
                        kind: PlaylistKind(rawValue: row.string("kind") ?? "") ?? .saved, displayUUID: row.string("display_uuid"))
    }

    static let playlistSelect = """
        SELECT p.*, (SELECT COUNT(*) FROM playlist_items pi WHERE pi.playlist_id = p.id) AS n,
               (SELECT COUNT(*) FROM playlist_items pi JOIN items i ON i.key = pi.item_key WHERE pi.playlist_id = p.id AND i.files_present = 1) AS present
        FROM playlists p
        """

    // MARK: Naming

    /// How two playlist names are compared: without regard to case in any script and to the
    /// Unicode form. (SQLite's own NOCASE knows only the Latin letters of ASCII, and the names
    /// here are Russian.)
    static func playlistNameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }

    /// A display is named by its UUID as the agent reports it, or by `id:<number>` for a display
    /// without one: 1 to 96 bytes of ASCII letters, digits, `-`, `_`, `.` and `:`.
    public static func isDisplayKey(_ text: String) -> Bool {
        let bytes = text.utf8
        return !bytes.isEmpty && bytes.count <= 96 && bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2D || byte == 0x5F || byte == 0x2E || byte == 0x3A
        }
    }

    /// Whether a text has the form of a UUID: 8-4-4-4-12 hexadecimal digits.
    static func isUUID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if index == 8 || index == 13 || index == 18 || index == 23 {
                guard byte == 0x2D else { return false }
            } else {
                guard (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46) || (byte >= 0x61 && byte <= 0x66) else { return false }
            }
        }
        return true
    }

    /// The key of a display as the library keeps it. A UUID is one display whatever the case of
    /// its letters: it is kept in capitals, as the agent reports it (`CFUUIDCreateString`), so
    /// that the same display asked for in small letters is not given a second playlist. Every
    /// other key (`id:<number>`) is kept as it is. Throws `invalid` for a text that is no key.
    static func validDisplayKey(_ text: String) throws -> String {
        guard isDisplayKey(text) else {
            throw LibraryError.invalid("a display is named by its UUID (1 to 96 letters, digits, '-', '_', '.' or ':')")
        }
        return isUUID(text) ? text.uppercased() : text
    }

    /// The id of the saved playlist with this name, case ignored; nil when there is none.
    func findPlaylistID(named name: String) throws -> Int64? {
        let wanted = LibraryStore.playlistNameKey(name)
        for row in try database.query("SELECT id, name FROM playlists WHERE kind = 'saved'") {
            if let id = row.int("id"), LibraryStore.playlistNameKey(row.string("name") ?? "") == wanted { return id }
        }
        return nil
    }

    func findDisplayPlaylistID(_ display: String) throws -> Int64? {
        try database.scalarInt("SELECT id FROM playlists WHERE kind = 'display' AND display_uuid = ?", [.text(try LibraryStore.validDisplayKey(display))])
    }

    func findPlaylistID(_ ref: PlaylistRef) throws -> Int64? {
        switch ref {
        case .saved(let name): return try findPlaylistID(named: name)
        case .display(let display): return try findDisplayPlaylistID(display)
        }
    }

    func playlistID(_ ref: PlaylistRef) throws -> Int64 {
        guard let id = try findPlaylistID(ref) else {
            switch ref {
            case .saved(let name): throw LibraryError.notFound("no playlist named \(name)")
            case .display(let display): throw LibraryError.notFound("the display \(display) has no playlist")
            }
        }
        return id
    }

    func playlistID(named name: String) throws -> Int64 { try playlistID(.saved(name)) }

    func playlistRow(id: Int64) throws -> Playlist? {
        try database.query(LibraryStore.playlistSelect + " WHERE p.id = ?", [.integer(id)]).first.map(LibraryStore.playlist(from:))
    }

    private func touchPlaylist(_ id: Int64) throws {
        try database.run("UPDATE playlists SET updated_at = ? WHERE id = ?", [.integer(nowSeconds), .integer(id)])
    }

    // MARK: Reading

    /// Every saved playlist, by name.
    public func playlists() throws -> [Playlist] {
        try locked {
            try database.query(LibraryStore.playlistSelect + " WHERE p.kind = 'saved' ORDER BY p.name COLLATE NOCASE, p.id").map(LibraryStore.playlist(from:))
        }
    }

    /// The playlist of every display that has one, by the display's UUID: also of displays that
    /// are not connected now.
    public func displayPlaylists() throws -> [Playlist] {
        try locked {
            try database.query(LibraryStore.playlistSelect + " WHERE p.kind = 'display' ORDER BY p.display_uuid").map(LibraryStore.playlist(from:))
        }
    }

    /// The playlist a reference names; nil when there is none.
    public func playlist(_ ref: PlaylistRef) throws -> Playlist? {
        try locked {
            guard let id = try findPlaylistID(ref) else { return nil }
            return try playlistRow(id: id)
        }
    }

    /// The saved playlist of this name, case ignored.
    public func playlist(name: String) throws -> Playlist? { try playlist(.saved(name)) }

    /// The playlist of a display; nil when it has none.
    public func displayPlaylist(display: String) throws -> Playlist? { try playlist(.display(display)) }

    /// The saved playlist with this name; throws `notFound` when there is none.
    public func requirePlaylist(name: String) throws -> Playlist {
        guard let found = try playlist(name: name) else { throw LibraryError.notFound("no playlist named \(name)") }
        return found
    }

    func entryRows(_ id: Int64, mode: PlaylistSettings.Mode) throws -> [PlaylistEntry] {
        let rows = try database.query("""
            SELECT pi.entry_id, pi.item_key, pi.preset_name, pi.day_end, pi.added_at, i.title, i.kind,
                   COALESCE(i.files_present, 0) AS present, i.relative_path, i.preview_path
            FROM playlist_items pi LEFT JOIN items i ON i.key = pi.item_key
            WHERE pi.playlist_id = ? ORDER BY pi.position, pi.entry_id
            """, [.integer(id)])
        let markers: [Double?] = mode == .daytime ? PlaylistDay.normalized(rows.map { $0.double("day_end") }) : rows.map { _ in nil }
        return rows.enumerated().map { index, row in
            PlaylistEntry(entryID: row.int("entry_id") ?? 0, itemKey: row.string("item_key") ?? "", position: index + 1,
                          presetName: row.string("preset_name"), dayEnd: markers[index], addedAt: row.int("added_at") ?? 0,
                          title: row.string("title"), kind: row.string("kind"), filesPresent: row.bool("present"),
                          relativePath: row.string("relative_path"), previewPath: row.string("preview_path"))
        }
    }

    private func mode(of id: Int64) throws -> PlaylistSettings.Mode {
        let text = try database.query("SELECT mode FROM playlists WHERE id = ?", [.integer(id)]).first?.string("mode") ?? ""
        return PlaylistSettings.Mode(rawValue: text) ?? .timer
    }

    /// The entries of a playlist in its order. Throws `notFound` for a saved playlist that does
    /// not exist; a display without a playlist has no entries.
    public func entries(of ref: PlaylistRef) throws -> [PlaylistEntry] {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return [] }
            let id = try playlistID(ref)
            return try entryRows(id, mode: try mode(of: id))
        }
    }

    /// The strip of a display: its playlist and the entries in order. `playlist` is nil and
    /// `entries` empty for a display that has none yet.
    public func strip(display: String) throws -> PlaylistStrip {
        try locked {
            let display = try LibraryStore.validDisplayKey(display)
            guard let id = try findDisplayPlaylistID(display), let playlist = try playlistRow(id: id) else {
                return PlaylistStrip(display: display, playlist: nil, entries: [])
            }
            return PlaylistStrip(display: display, playlist: playlist, entries: try entryRows(id, mode: playlist.settings.mode))
        }
    }

    /// The wallpapers of a saved playlist in its order, downloaded or not (one per entry).
    public func items(inPlaylist name: String) throws -> [LibraryItem] { try items(in: .saved(name)) }

    /// The wallpapers of a playlist in its order, one per entry; an entry whose row has gone is
    /// left out.
    public func items(in ref: PlaylistRef) throws -> [LibraryItem] {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return [] }
            let id = try playlistID(ref)
            return try database.query("""
                SELECT \(LibraryStore.itemColumns) FROM playlist_items pi JOIN items i ON i.key = pi.item_key
                LEFT JOIN favourites f ON f.item_key = i.key WHERE pi.playlist_id = ? ORDER BY pi.position, pi.entry_id
                """, [.integer(id)]).map(LibraryStore.item(from:))
        }
    }

    /// The item keys of a saved playlist in its order, one per entry (also keys whose row has gone).
    public func keys(inPlaylist name: String) throws -> [String] { try keys(in: .saved(name)) }

    public func keys(in ref: PlaylistRef) throws -> [String] {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return [] }
            return try entryKeys(try playlistID(ref)).map(\.key)
        }
    }

    private func entryKeys(_ id: Int64) throws -> [(entryID: Int64, key: String)] {
        try database.query("SELECT entry_id, item_key FROM playlist_items WHERE playlist_id = ? ORDER BY position, entry_id", [.integer(id)])
            .map { ($0.int("entry_id") ?? 0, $0.string("item_key") ?? "") }
    }

    /// The names of the saved playlists that hold an item.
    public func playlistNames(holding key: String) throws -> [String] {
        try locked {
            try database.query("""
                SELECT DISTINCT p.name FROM playlist_items pi JOIN playlists p ON p.id = pi.playlist_id
                WHERE pi.item_key = ? AND p.kind = 'saved' ORDER BY p.name COLLATE NOCASE
                """, [.text(key)]).compactMap { $0.string("name") }
        }
    }

    /// Every playlist that holds an item, the displays' ones included (the window sends each of
    /// them to the agent again after the item has gone from the library). Saved ones first, by
    /// name; then the displays' ones, by UUID.
    public func playlistRefs(holding key: String) throws -> [PlaylistRef] {
        try locked {
            try database.query("""
                SELECT DISTINCT p.id, p.kind, p.name, p.display_uuid FROM playlist_items pi JOIN playlists p ON p.id = pi.playlist_id
                WHERE pi.item_key = ? ORDER BY p.kind DESC, p.name COLLATE NOCASE, p.display_uuid
                """, [.text(key)]).compactMap { row -> PlaylistRef? in
                if row.string("kind") == PlaylistKind.display.rawValue { return row.string("display_uuid").map { PlaylistRef.display($0) } }
                return row.string("name").map { PlaylistRef.saved($0) }
            }
        }
    }

    // MARK: Creating, deleting, settings

    private func insertPlaylist(name: String, kind: PlaylistKind, display: String?, settings: PlaylistSettings) throws -> Int64 {
        let moment = nowSeconds
        try database.run("""
            INSERT INTO playlists(name, kind, display_uuid, item_order, mode, interval_seconds, times, transition, transition_seconds,
                                  begin_first, intro, change_on_video_end, change_while_paused, created_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(name), .text(kind.rawValue), .optional(display), .text(settings.order.rawValue), .text(settings.mode.rawValue),
                  .int(settings.intervalSeconds), .text(JSONText.encode(settings.times)), .text(settings.transition.rawValue),
                  .real(settings.transitionSeconds), .bool(settings.beginFirst), .bool(settings.intro), .bool(settings.changeOnVideoEnd),
                  .bool(settings.changeWhilePaused), .integer(moment), .integer(moment)])
        return database.lastInsertRowID
    }

    private func writeSettings(_ id: Int64, _ settings: PlaylistSettings) throws {
        try database.run("""
            UPDATE playlists SET item_order = ?, mode = ?, interval_seconds = ?, times = ?, transition = ?, transition_seconds = ?,
                                 begin_first = ?, intro = ?, change_on_video_end = ?, change_while_paused = ?, updated_at = ?
            WHERE id = ?
            """, [.text(settings.order.rawValue), .text(settings.mode.rawValue), .int(settings.intervalSeconds),
                  .text(JSONText.encode(settings.times)), .text(settings.transition.rawValue), .real(settings.transitionSeconds),
                  .bool(settings.beginFirst), .bool(settings.intro), .bool(settings.changeOnVideoEnd), .bool(settings.changeWhilePaused),
                  .integer(nowSeconds), .integer(id)])
    }

    /// Creates an empty saved playlist. A name that is taken (case ignored) is refused.
    @discardableResult
    public func createPlaylist(name: String, settings: PlaylistSettings = PlaylistSettings()) throws -> Playlist {
        try locked {
            let name = try LibraryStore.validName(name, what: "a playlist")
            let settings = try settings.validated()
            if try findPlaylistID(named: name) != nil {
                throw LibraryError.invalid("a playlist named \(name) already exists")
            }
            let id = try insertPlaylist(name: name, kind: .saved, display: nil, settings: settings)
            guard let made = try playlistRow(id: id) else { throw LibraryError.database("the playlist \(name) was not stored") }
            return made
        }
    }

    /// The playlist of a display, made empty with Wallpaper Engine's defaults for a new playlist
    /// (`PlaylistSettings.windowsDefaults`) when the display has none.
    private func ensureDisplayPlaylistID(_ display: String) throws -> Int64 {
        let display = try LibraryStore.validDisplayKey(display)
        if let id = try findDisplayPlaylistID(display) { return id }
        return try insertPlaylist(name: "", kind: .display, display: display, settings: PlaylistSettings.windowsDefaults)
    }

    /// The id of the playlist a reference names; a display's playlist is made when it has none.
    private func writablePlaylistID(_ ref: PlaylistRef) throws -> Int64 {
        switch ref {
        case .saved(let name): return try playlistID(named: name)
        case .display(let display): return try ensureDisplayPlaylistID(display)
        }
    }

    /// Deletes a saved playlist. Its wallpapers stay in the library, and a display that was
    /// loaded from it keeps its own copy.
    public func deletePlaylist(name: String) throws { try deletePlaylist(.saved(name)) }

    /// Takes the playlist off a display (settings and entries). Nothing happens when it has none.
    public func deleteDisplayPlaylist(display: String) throws {
        try locked {
            guard try findDisplayPlaylistID(display) != nil else { return }
            try deletePlaylist(.display(display))
        }
    }

    /// Deletes a playlist with its entries; throws `notFound` when there is none.
    public func deletePlaylist(_ ref: PlaylistRef) throws {
        try locked {
            let id = try playlistID(ref)
            let stored = try playlistRow(id: id)
            try database.transaction {
                try database.run("DELETE FROM playlist_items WHERE playlist_id = ?", [.integer(id)])
                try database.run("DELETE FROM playlists WHERE id = ?", [.integer(id)])
                // Round 3: a saved playlist's hot key and application rules go with it.
                if let stored, stored.kind == .saved { try playlistNameChanged(from: stored.name, to: nil) }
            }
        }
    }

    public func renamePlaylist(from old: String, to new: String) throws {
        try locked {
            let id = try playlistID(named: old)
            let name = try LibraryStore.validName(new, what: "a playlist")
            if let other = try findPlaylistID(named: name), other != id {
                throw LibraryError.invalid("a playlist named \(name) already exists")
            }
            let before = try playlistRow(id: id)?.name ?? old
            try database.run("UPDATE playlists SET name = ?, updated_at = ? WHERE id = ?", [.text(name), .integer(nowSeconds), .integer(id)])
            // Round 3: its hot key and application rules follow the new name.
            try playlistNameChanged(from: before, to: name)
        }
    }

    /// Replaces the settings of a saved playlist; returns them as they are stored (times in order).
    @discardableResult
    public func updatePlaylist(name: String, settings: PlaylistSettings) throws -> PlaylistSettings {
        try updatePlaylist(.saved(name), settings: settings)
    }

    /// Replaces the settings of a playlist; returns them as they are stored. A display's
    /// playlist is made when it has none.
    ///
    /// The mode `weekday` takes at most seven entries: for a playlist with more, the change is
    /// refused (`invalid`) unless `truncatingForWeekday` is set, which keeps the first seven
    /// (Wallpaper Engine asks «Удалить лишние сейчас?»). Leaving the mode `daytime` drops the
    /// day markers of the entries, as Wallpaper Engine does.
    @discardableResult
    public func updatePlaylist(_ ref: PlaylistRef, settings: PlaylistSettings, truncatingForWeekday: Bool = false) throws -> PlaylistSettings {
        try locked {
            let settings = try settings.validated()
            return try database.transaction {
                let id = try writablePlaylistID(ref)
                let entries = try entryKeys(id)
                if settings.mode == .weekday, entries.count > PlaylistSettings.weekdayLimit {
                    guard truncatingForWeekday else {
                        throw LibraryError.invalid("a playlist that changes by the day of the week takes at most \(PlaylistSettings.weekdayLimit) wallpapers; this one has \(entries.count)")
                    }
                    for entry in entries.dropFirst(PlaylistSettings.weekdayLimit) {
                        try database.run("DELETE FROM playlist_items WHERE entry_id = ?", [.integer(entry.entryID)])
                    }
                }
                if settings.mode != .daytime {
                    try database.run("UPDATE playlist_items SET day_end = NULL WHERE playlist_id = ? AND day_end IS NOT NULL", [.integer(id)])
                }
                try writeSettings(id, settings)
                return settings
            }
        }
    }

    // MARK: Entries

    /// Writes the positions 1, 2, 3… in the order given, and puts the day markers right for the
    /// new order (`PlaylistDay.normalized`: a marker that no longer grows, or sits on the last
    /// entry, is dropped).
    private func writeOrder(_ id: Int64, _ entryIDs: [Int64]) throws {
        for (index, entryID) in entryIDs.enumerated() {
            try database.run("UPDATE playlist_items SET position = ? WHERE entry_id = ? AND playlist_id = ?", [.int(index + 1), .integer(entryID), .integer(id)])
        }
        try settleDayMarkers(id)
        try touchPlaylist(id)
    }

    private func settleDayMarkers(_ id: Int64) throws {
        let rows = try database.query("SELECT entry_id, day_end FROM playlist_items WHERE playlist_id = ? ORDER BY position, entry_id", [.integer(id)])
        guard rows.contains(where: { $0.double("day_end") != nil }) else { return }
        let stored = rows.map { $0.double("day_end") }
        let wanted: [Double?] = try mode(of: id) == .daytime ? PlaylistDay.normalized(stored) : stored.map { _ in nil }
        for (index, row) in rows.enumerated() where stored[index] != wanted[index] {
            try database.run("UPDATE playlist_items SET day_end = ? WHERE entry_id = ?", [.optional(wanted[index]), .integer(row.int("entry_id") ?? 0)])
        }
    }

    /// Adds wallpapers to a playlist, in the order given: at the end, or before the entry that is
    /// at `index` now (counted from 0). A display's playlist is made when it has none (with
    /// Wallpaper Engine's defaults for a new playlist).
    ///
    /// Without `allowRepeats` a wallpaper the playlist holds is not added again («Добавить
    /// обои», the checkbox of a tile); with it every key gets a new entry («Добавить в
    /// плейлист» of the context menu, which makes repeats). A playlist takes at most
    /// `Playlist.maximumEntries` entries, seven in the mode `weekday`; what does not fit is
    /// named in the result. Every key must be in the library (`notFound` otherwise, and nothing
    /// is added).
    @discardableResult
    public func addToPlaylist(_ ref: PlaylistRef, keys: [String], at index: Int? = nil, allowRepeats: Bool = false) throws -> PlaylistAddResult {
        try locked {
            // Nothing to add changes nothing: a display that has no playlist is not given an
            // empty one. (A saved playlist that does not exist is still `notFound`, and a text
            // that names no display still `invalid`.)
            if keys.isEmpty {
                switch ref {
                case .saved(let name): _ = try playlistID(named: name)
                case .display(let display): _ = try LibraryStore.validDisplayKey(display)
                }
                return PlaylistAddResult(added: [], alreadyThere: [], overLimit: [])
            }
            for key in keys { _ = try requireItem(key: key) }
            return try database.transaction {
                let id = try writablePlaylistID(ref)
                let playlistMode = try mode(of: id)
                let limit = playlistMode == .weekday ? PlaylistSettings.weekdayLimit : Playlist.maximumEntries
                let before = try entryKeys(id)
                var order = before.map(\.entryID)
                var held = Set(before.map(\.key))
                var place = min(max(0, index ?? order.count), order.count)
                var added: [Int64] = []
                var alreadyThere: [String] = []
                var overLimit: [String] = []
                let moment = nowSeconds
                for key in keys {
                    if !allowRepeats, held.contains(key) {
                        alreadyThere.append(key)
                        continue
                    }
                    guard order.count < limit else {
                        overLimit.append(key)
                        continue
                    }
                    try database.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at) VALUES(?, ?, 0, ?)",
                                     [.integer(id), .text(key), .integer(moment)])
                    let entryID = database.lastInsertRowID
                    order.insert(entryID, at: place)
                    place += 1
                    held.insert(key)
                    added.append(entryID)
                }
                if !added.isEmpty { try writeOrder(id, order) }
                let entries = try entryRows(id, mode: playlistMode)
                let new = Set(added)
                return PlaylistAddResult(added: entries.filter { new.contains($0.entryID) }, alreadyThere: alreadyThere, overLimit: overLimit)
            }
        }
    }

    /// Adds items at the end of a saved playlist, in the order given; a wallpaper the playlist
    /// holds is not added again. Returns how many were new.
    @discardableResult
    public func addToPlaylist(name: String, keys: [String]) throws -> Int {
        try addToPlaylist(.saved(name), keys: keys).added.count
    }

    /// Removes single entries (the × on a thumbnail: the other entries of the same wallpaper
    /// stay). Returns how many went. Entry ids that are not in this playlist are ignored.
    @discardableResult
    public func removeEntries(from ref: PlaylistRef, entryIDs: [Int64]) throws -> Int {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return 0 }
            let id = try playlistID(ref)
            return try database.transaction {
                var removed = 0
                for entryID in entryIDs {
                    removed += try database.run("DELETE FROM playlist_items WHERE playlist_id = ? AND entry_id = ?", [.integer(id), .integer(entryID)])
                }
                if removed > 0 { try writeOrder(id, try entryKeys(id).map(\.entryID)) }
                return removed
            }
        }
    }

    /// Removes every entry of these wallpapers («Удалить обои», «Удалить из плейлиста»).
    /// Returns how many entries went.
    @discardableResult
    public func removeFromPlaylist(_ ref: PlaylistRef, keys: [String]) throws -> Int {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return 0 }
            let id = try playlistID(ref)
            return try database.transaction {
                var removed = 0
                for key in Set(keys) {
                    removed += try database.run("DELETE FROM playlist_items WHERE playlist_id = ? AND item_key = ?", [.integer(id), .text(key)])
                }
                if removed > 0 { try writeOrder(id, try entryKeys(id).map(\.entryID)) }
                return removed
            }
        }
    }

    @discardableResult
    public func removeFromPlaylist(name: String, keys: [String]) throws -> Int {
        try removeFromPlaylist(.saved(name), keys: keys)
    }

    /// «Очистить»: removes every entry. The playlist itself, its name and its settings stay.
    /// Returns how many entries went.
    @discardableResult
    public func clearPlaylist(_ ref: PlaylistRef) throws -> Int {
        try locked {
            if case .display = ref, try findPlaylistID(ref) == nil { return 0 }
            let id = try playlistID(ref)
            let removed = try database.run("DELETE FROM playlist_items WHERE playlist_id = ?", [.integer(id)])
            if removed > 0 { try touchPlaylist(id) }
            return removed
        }
    }

    /// Puts the entries of a playlist into a new order. `entryIDs` must name every entry of the
    /// playlist exactly once.
    public func reorderEntries(in ref: PlaylistRef, entryIDs: [Int64]) throws {
        try locked {
            let id = try playlistID(ref)
            let current = try entryKeys(id).map(\.entryID)
            guard Set(entryIDs).count == entryIDs.count, Set(entryIDs) == Set(current) else {
                throw LibraryError.invalid("the new order must name every entry of the playlist exactly once")
            }
            if entryIDs != current { try database.transaction { try writeOrder(id, entryIDs) } }
        }
    }

    /// Moves one entry to a place counted from 0; a place past the end is the end. Returns the
    /// place it now has. As in Wallpaper Engine, an entry that is moved loses its day marker.
    @discardableResult
    public func moveEntry(in ref: PlaylistRef, entryID: Int64, to index: Int) throws -> Int {
        try locked {
            let id = try playlistID(ref)
            var current = try entryKeys(id).map(\.entryID)
            guard let from = current.firstIndex(of: entryID) else {
                throw LibraryError.notFound("\(ref) has no entry \(entryID)")
            }
            current.remove(at: from)
            let place = min(max(0, index), current.count)
            current.insert(entryID, at: place)
            if place != from {
                try database.transaction {
                    try database.run("UPDATE playlist_items SET day_end = NULL WHERE entry_id = ?", [.integer(entryID)])
                    try writeOrder(id, current)
                }
            }
            return place
        }
    }

    /// Puts the items of a saved playlist into a new order. `keys` must name every entry of the
    /// playlist exactly once (a wallpaper that is there twice is named twice; its entries keep
    /// their order among themselves).
    public func reorderPlaylist(name: String, keys: [String]) throws {
        try locked {
            let id = try playlistID(named: name)
            let current = try entryKeys(id)
            guard keys.sorted() == current.map(\.key).sorted() else {
                throw LibraryError.invalid("the new order must name every item of the playlist exactly once")
            }
            var waiting: [String: [Int64]] = [:]
            for entry in current { waiting[entry.key, default: []].append(entry.entryID) }
            let order = keys.map { waiting[$0]!.removeFirst() }
            if order != current.map(\.entryID) { try database.transaction { try writeOrder(id, order) } }
        }
    }

    /// Moves the first entry of a wallpaper in a saved playlist to a place counted from 0; a
    /// place past the end is the end. Returns the place it now has.
    @discardableResult
    public func movePlaylistItem(name: String, key: String, to index: Int) throws -> Int {
        try locked {
            let id = try playlistID(named: name)
            guard let entry = try entryKeys(id).first(where: { $0.key == key }) else {
                throw LibraryError.notFound("the playlist \(name) does not hold the item \(key)")
            }
            return try moveEntry(in: .saved(name), entryID: entry.entryID, to: index)
        }
    }

    private func requireEntry(_ id: Int64, _ entryID: Int64, in ref: PlaylistRef) throws -> String {
        guard let key = try database.query("SELECT item_key FROM playlist_items WHERE playlist_id = ? AND entry_id = ?", [.integer(id), .integer(entryID)])
            .first?.string("item_key") else {
            throw LibraryError.notFound("\(ref) has no entry \(entryID)")
        }
        return key
    }

    /// «Выбрать пресет» and «Удалить пресет» of an entry: the local preset of its wallpaper the
    /// entry plays with, or nil for the saved settings. The preset must exist (`notFound`
    /// otherwise). An entry keeps the name when the preset is deleted later; the window then
    /// plays the entry with the saved settings.
    public func setEntryPreset(in ref: PlaylistRef, entryID: Int64, presetName: String?) throws {
        try locked {
            let id = try playlistID(ref)
            let key = try requireEntry(id, entryID, in: ref)
            var stored: String?
            if let presetName {
                guard let found = try preset(itemKey: key, name: presetName) else {
                    throw LibraryError.notFound("no preset named \(presetName) for \(key)")
                }
                stored = found.name
            }
            try database.run("UPDATE playlist_items SET preset_name = ? WHERE entry_id = ?", [.optional(stored), .integer(entryID)])
            try touchPlaylist(id)
        }
    }

    /// Sets or removes the day marker of an entry of a playlist in the mode `daytime`: the
    /// fraction of the day at which the entry ends, more than 0 and less than 1. Refused
    /// (`invalid`) in another mode, on the last entry (it always runs to midnight), and for a
    /// value that is not after the marker before it and before the marker after it.
    public func setEntryDayEnd(in ref: PlaylistRef, entryID: Int64, dayEnd: Double?) throws {
        try locked {
            let id = try playlistID(ref)
            _ = try requireEntry(id, entryID, in: ref)
            guard try mode(of: id) == .daytime else {
                throw LibraryError.invalid("only a playlist that changes by the time of the day has day markers")
            }
            let entries = try entryRows(id, mode: .daytime)
            guard let index = entries.firstIndex(where: { $0.entryID == entryID }) else { return }
            if let dayEnd {
                guard dayEnd.isFinite, dayEnd > 0, dayEnd < 1 else {
                    throw LibraryError.invalid("a day marker is a fraction of the day, more than 0 and less than 1")
                }
                guard index < entries.count - 1 else {
                    throw LibraryError.invalid("the last wallpaper of the day runs to midnight and takes no marker")
                }
                let before = entries[..<index].compactMap(\.dayEnd).last ?? 0
                let after = entries[(index + 1)...].compactMap(\.dayEnd).first ?? 1
                guard dayEnd > before, dayEnd < after else {
                    throw LibraryError.invalid("a day marker must lie between the markers around it (\(before) and \(after))")
                }
            }
            try database.transaction {
                try database.run("UPDATE playlist_items SET day_end = ? WHERE entry_id = ?", [.optional(dayEnd), .integer(entryID)])
                try settleDayMarkers(id)
                try touchPlaylist(id)
            }
        }
    }

    /// «Заменить подборкой»: the entry shows another wallpaper; its place, its day marker and
    /// its preset name stay, as in Wallpaper Engine.
    public func replaceEntryItem(in ref: PlaylistRef, entryID: Int64, key: String) throws {
        try locked {
            let id = try playlistID(ref)
            _ = try requireEntry(id, entryID, in: ref)
            _ = try requireItem(key: key)
            try database.run("UPDATE playlist_items SET item_key = ? WHERE entry_id = ?", [.text(key), .integer(entryID)])
            try touchPlaylist(id)
        }
    }

    /// Replaces the entries of a playlist by these, in their order, with their preset names
    /// and day markers as they are (the Windows transfer writes a playlist it has just made
    /// with this; a preset name is kept even when the library has no such preset yet). The
    /// markers are then put right for the playlist's mode.
    func setTransferredEntries(playlistID id: Int64, _ entries: [TransferredEntry]) throws {
        try database.transaction {
            try database.run("DELETE FROM playlist_items WHERE playlist_id = ?", [.integer(id)])
            let moment = nowSeconds
            for (index, entry) in entries.enumerated() {
                let marker = entry.dayEnd.flatMap { $0.isFinite ? $0 : nil }
                try database.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at, preset_name, day_end) VALUES(?, ?, ?, ?, ?, ?)",
                                 [.integer(id), .text(entry.key), .int(index + 1), .integer(moment), .optional(entry.presetName), .optional(marker)])
            }
            try settleDayMarkers(id)
            try touchPlaylist(id)
        }
    }

    // MARK: Save and load («Сохранить», «Загрузить»)

    /// Replaces the entries of `target` by copies of those of `source`, in their order, up to
    /// what a playlist takes (`Playlist.maximumEntries`; seven in the mode `weekday`, which is
    /// the mode `target` has now): a playlist of before schema 8 may hold more, and the agent
    /// takes no more. Returns how many were skipped because the library has no row for their
    /// wallpaper, and how many were left out because the playlist was full.
    private func copyEntries(from source: Int64, to target: Int64, skippingUnknown: Bool) throws -> (skipped: Int, overLimit: Int) {
        let limit = try mode(of: target) == .weekday ? PlaylistSettings.weekdayLimit : Playlist.maximumEntries
        try database.run("DELETE FROM playlist_items WHERE playlist_id = ?", [.integer(target)])
        let rows = try database.query("""
            SELECT pi.item_key, pi.preset_name, pi.day_end, pi.added_at, (i.key IS NOT NULL) AS known
            FROM playlist_items pi LEFT JOIN items i ON i.key = pi.item_key WHERE pi.playlist_id = ? ORDER BY pi.position, pi.entry_id
            """, [.integer(source)])
        var position = 0
        var skipped = 0
        var overLimit = 0
        for row in rows {
            if skippingUnknown, !row.bool("known") {
                skipped += 1
                continue
            }
            guard position < limit else {
                overLimit += 1
                continue
            }
            position += 1
            try database.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at, preset_name, day_end) VALUES(?, ?, ?, ?, ?, ?)",
                             [.integer(target), .text(row.string("item_key") ?? ""), .int(position), .integer(row.int("added_at") ?? nowSeconds),
                              .optional(row.string("preset_name")), .optional(row.double("day_end"))])
        }
        try settleDayMarkers(target)
        return (skipped, overLimit)
    }

    /// «Сохранить»: the playlist of a display is kept under a name. A saved playlist of that name
    /// (case ignored) is overwritten, settings and entries, and `replaced` says so; the
    /// display's playlist takes the name. Throws `notFound` when the display has no playlist.
    /// (Wallpaper Engine offers the button from two entries on; the store does not insist.) A
    /// playlist takes `Playlist.maximumEntries` entries; a display's playlist never holds more.
    @discardableResult
    public func saveDisplayPlaylist(display: String, as name: String) throws -> (playlist: Playlist, replaced: Bool) {
        try locked {
            let name = try LibraryStore.validName(name, what: "a playlist")
            let source = try playlistID(.display(display))
            return try database.transaction { () -> (playlist: Playlist, replaced: Bool) in
                guard let from = try playlistRow(id: source) else { throw LibraryError.notFound("the display \(display) has no playlist") }
                let target: Int64
                let replaced: Bool
                if let existing = try findPlaylistID(named: name) {
                    target = existing
                    replaced = true
                    try database.run("UPDATE playlists SET name = ? WHERE id = ?", [.text(name), .integer(existing)])
                    try writeSettings(existing, from.settings)
                } else {
                    target = try insertPlaylist(name: name, kind: .saved, display: nil, settings: from.settings)
                    replaced = false
                }
                _ = try copyEntries(from: source, to: target, skippingUnknown: false)
                try database.run("UPDATE playlists SET name = ?, updated_at = ? WHERE id = ?", [.text(name), .integer(nowSeconds), .integer(source)])
                guard let saved = try playlistRow(id: target) else { throw LibraryError.database("the playlist \(name) was not stored") }
                return (saved, replaced)
            }
        }
    }

    /// «Загрузить»: a copy of a saved playlist (name, settings, entries with their presets and
    /// day markers) replaces the playlist of a display. Entries whose wallpaper the library has
    /// no row for are skipped, as Wallpaper Engine skips wallpapers it does not find; wallpapers
    /// that are known but not downloaded stay (they are left out when the playlist is resolved,
    /// and play once they arrive). A playlist takes `Playlist.maximumEntries` entries (seven in
    /// the mode `weekday`): of a saved playlist of before schema 8 that holds more, the first
    /// ones are loaded and `overLimit` of the strip says how many were not. Returns the
    /// display's strip.
    @discardableResult
    public func loadPlaylist(name: String, intoDisplay display: String) throws -> PlaylistStrip {
        try locked {
            let source = try playlistID(named: name)
            let overLimit = try database.transaction { () -> Int in
                guard let from = try playlistRow(id: source) else { throw LibraryError.notFound("no playlist named \(name)") }
                let target = try ensureDisplayPlaylistID(display)
                try writeSettings(target, from.settings)
                try database.run("UPDATE playlists SET name = ? WHERE id = ?", [.text(from.name), .integer(target)])
                return try copyEntries(from: source, to: target, skippingUnknown: true).overLimit
            }
            var loaded = try strip(display: display)
            loaded.overLimit = overLimit
            return loaded
        }
    }

    // MARK: A whole playlist in one step

    /// Makes or changes a playlist in one step, all or nothing: the settings and, when `keys` is
    /// given, the entries (these keys in their order, repeats as they are, replacing what the
    /// playlist held; `nil` leaves the entries alone). A saved playlist that does not exist is
    /// made, a display's too. Everything is checked before the first write and written in one
    /// transaction, so that a refusal leaves the playlist exactly as it was.
    ///
    /// `dayEnds` gives the day markers of the entries, in their order (nil: no marker; fewer
    /// than entries is fine). Refused (`invalid`): markers without `keys`, more markers than
    /// keys, a marker in another mode than `daytime`, one that is not more than 0 and less than
    /// 1, one on the last entry, and markers that do not grow from entry to entry. Every key
    /// must be in the library (`notFound`). Keys past what the playlist takes (1000; 7 in the
    /// mode `weekday`) are not added and are named in `overLimit`; the markers count for the
    /// entries that are added. Without `keys` the rules of `updatePlaylist` hold (more than
    /// seven entries cannot become `weekday`; leaving `daytime` drops the markers).
    @discardableResult
    public func savePlaylist(_ ref: PlaylistRef, settings: PlaylistSettings, keys: [String]? = nil, dayEnds: [Double?] = []) throws -> PlaylistSaveResult {
        try locked {
            let settings = try settings.validated()
            var entries: [TransferredEntry]?
            var overLimit: [String] = []
            if let keys {
                for key in keys { _ = try requireItem(key: key) }
                guard dayEnds.count <= keys.count else {
                    throw LibraryError.invalid("there are more day markers (\(dayEnds.count)) than entries (\(keys.count))")
                }
                let limit = settings.mode == .weekday ? PlaylistSettings.weekdayLimit : Playlist.maximumEntries
                let taken = Array(keys.prefix(limit))
                overLimit = Array(keys.dropFirst(limit))
                let markers: [Double?] = taken.indices.map { $0 < dayEnds.count ? dayEnds[$0] : nil }
                if markers.contains(where: { $0 != nil }) {
                    guard settings.mode == .daytime else {
                        throw LibraryError.invalid("only a playlist that changes by the time of the day has day markers")
                    }
                    guard markers.allSatisfy({ $0.map { $0.isFinite && $0 > 0 && $0 < 1 } ?? true }) else {
                        throw LibraryError.invalid("a day marker is a fraction of the day, more than 0 and less than 1")
                    }
                    guard markers.last.map({ $0 == nil }) ?? true else {
                        throw LibraryError.invalid("the last wallpaper of the day runs to midnight and takes no marker")
                    }
                    guard PlaylistDay.normalized(markers) == markers else {
                        throw LibraryError.invalid("the day markers must grow from entry to entry")
                    }
                }
                entries = zip(taken, markers).map { TransferredEntry(key: $0.0, presetName: nil, dayEnd: $0.1) }
            } else if !dayEnds.isEmpty {
                throw LibraryError.invalid("day markers go with the keys of the entries")
            }
            return try database.transaction {
                let existing = try findPlaylistID(ref)
                let id: Int64
                if let existing {
                    id = existing
                } else {
                    switch ref {
                    case .saved(let name):
                        id = try insertPlaylist(name: try LibraryStore.validName(name, what: "a playlist"), kind: .saved, display: nil, settings: settings)
                    case .display(let display):
                        id = try insertPlaylist(name: "", kind: .display, display: try LibraryStore.validDisplayKey(display), settings: settings)
                    }
                }
                if let entries {
                    try writeSettings(id, settings)
                    try setTransferredEntries(playlistID: id, entries)
                } else if existing != nil {
                    _ = try updatePlaylist(ref, settings: settings)
                }
                guard let stored = try playlistRow(id: id) else { throw LibraryError.database("\(ref) was not stored") }
                return PlaylistSaveResult(playlist: stored, entries: try entryRows(id, mode: stored.settings.mode), replaced: existing != nil, overLimit: overLimit)
            }
        }
    }
}

import Foundation

/// The database schema as a list of numbered steps. The number of the last applied step is kept in
/// SQLite's `user_version`. A step is never edited after it has shipped; changes are new steps.
enum Schema {
    static let currentVersion = 9

    static func version(of database: SQLiteDatabase) throws -> Int {
        Int(try database.scalarInt("PRAGMA user_version") ?? 0)
    }

    /// Brings the database up to `target`. A database that is already newer is refused, never
    /// downgraded. Returns the steps that were applied.
    ///
    /// Every step reads the version again inside its own `BEGIN IMMEDIATE` transaction and skips
    /// itself when another connection applied it in the meantime, so two processes that open a new
    /// library at the same moment cannot both run a step. (`LibraryStore` also takes a file lock
    /// around opening, so this is the second line of defence.)
    @discardableResult
    static func migrate(_ database: SQLiteDatabase, upTo target: Int = currentVersion) throws -> [Int] {
        let found = try version(of: database)
        if found > currentVersion {
            throw LibraryError.schemaTooNew(found: found, supported: currentVersion)
        }
        var applied: [Int] = []
        guard found < target else { return applied }
        for step in (found + 1)...target {
            let didApply = try database.transaction { () -> Bool in
                let now = try version(of: database)
                if now > currentVersion {
                    throw LibraryError.schemaTooNew(found: now, supported: currentVersion)
                }
                if now >= step { return false }
                guard now == step - 1 else {
                    throw LibraryError.database("schema version \(now) found where step \(step) was due")
                }
                for statement in statements(for: step) {
                    try database.exec(statement)
                }
                // Step 9: a library that existed before this program opened it is an existing
                // installation, and the first-run wizard is not shown to it. A database found at
                // version 0 was made just now: a fresh library, which gets the wizard.
                if step == 9, found >= 1 {
                    try database.exec("INSERT OR IGNORE INTO meta(key, value) VALUES('\(WizardState.metaKey)', '1')")
                }
                try database.exec("PRAGMA user_version = \(step)")
                return true
            }
            if didApply { applied.append(step) }
        }
        return applied
    }

    static func statements(for step: Int) -> [String] {
        switch step {
        case 1:
            // Items, their tags and files, favourites, collections.
            return [
                "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID",
                """
                CREATE TABLE items (
                    key TEXT PRIMARY KEY,
                    origin TEXT NOT NULL,
                    workshop_id TEXT,
                    kind TEXT NOT NULL DEFAULT 'unknown',
                    title TEXT NOT NULL DEFAULT '',
                    description TEXT NOT NULL DEFAULT '',
                    tags TEXT NOT NULL DEFAULT '[]',
                    content_rating TEXT,
                    payload_file TEXT,
                    preview_path TEXT,
                    dependency TEXT,
                    relative_path TEXT,
                    files_present INTEGER NOT NULL DEFAULT 0,
                    size_bytes INTEGER NOT NULL DEFAULT 0,
                    file_count INTEGER NOT NULL DEFAULT 0,
                    fingerprint TEXT,
                    source_path TEXT,
                    source_digest TEXT,
                    scan_summary TEXT,
                    issues TEXT NOT NULL DEFAULT '[]',
                    added_at INTEGER NOT NULL,
                    imported_at INTEGER,
                    updated_at INTEGER NOT NULL
                )
                """,
                "CREATE INDEX items_workshop_id ON items(workshop_id)",
                "CREATE INDEX items_kind ON items(kind)",
                """
                CREATE TABLE item_tags (
                    item_key TEXT NOT NULL,
                    tag TEXT NOT NULL COLLATE NOCASE,
                    PRIMARY KEY (item_key, tag)
                ) WITHOUT ROWID
                """,
                "CREATE INDEX item_tags_tag ON item_tags(tag)",
                """
                CREATE TABLE files (
                    owner TEXT NOT NULL,
                    path TEXT NOT NULL,
                    size INTEGER NOT NULL,
                    sha256 TEXT,
                    PRIMARY KEY (owner, path)
                ) WITHOUT ROWID
                """,
                """
                CREATE TABLE favourites (
                    item_key TEXT PRIMARY KEY,
                    position INTEGER NOT NULL,
                    added_at INTEGER NOT NULL
                ) WITHOUT ROWID
                """,
                """
                CREATE TABLE collections (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    workshop_collection_id TEXT,
                    created_at INTEGER NOT NULL
                )
                """,
                """
                CREATE TABLE collection_items (
                    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                    item_key TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    added_at INTEGER NOT NULL,
                    PRIMARY KEY (collection_id, item_key)
                ) WITHOUT ROWID
                """,
            ]
        case 2:
            // History, per-wallpaper settings, Workshop metadata, wanted lists.
            return [
                """
                CREATE TABLE history (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    item_key TEXT NOT NULL,
                    applied_at INTEGER NOT NULL,
                    display TEXT
                )
                """,
                "CREATE INDEX history_applied_at ON history(applied_at)",
                """
                CREATE TABLE item_settings (
                    item_key TEXT PRIMARY KEY,
                    properties TEXT NOT NULL DEFAULT '{}',
                    volume REAL,
                    network_allowed INTEGER NOT NULL DEFAULT 0,
                    updated_at INTEGER NOT NULL
                ) WITHOUT ROWID
                """,
                """
                CREATE TABLE workshop_metadata (
                    workshop_id TEXT PRIMARY KEY,
                    result INTEGER NOT NULL,
                    title TEXT,
                    description TEXT,
                    file_size INTEGER,
                    preview_url TEXT,
                    preview_file TEXT,
                    time_created INTEGER,
                    time_updated INTEGER,
                    visibility INTEGER,
                    banned INTEGER NOT NULL DEFAULT 0,
                    tags TEXT NOT NULL DEFAULT '[]',
                    kind TEXT,
                    content_rating TEXT,
                    creator_app_id INTEGER,
                    consumer_app_id INTEGER,
                    subscriptions INTEGER,
                    favorited INTEGER,
                    views INTEGER,
                    fetched_at INTEGER NOT NULL
                ) WITHOUT ROWID
                """,
                """
                CREATE TABLE wanted_lists (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    kind TEXT NOT NULL,
                    source TEXT,
                    declared_total INTEGER,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """,
                """
                CREATE TABLE wanted_items (
                    list_id INTEGER NOT NULL REFERENCES wanted_lists(id) ON DELETE CASCADE,
                    workshop_id TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    title TEXT,
                    PRIMARY KEY (list_id, workshop_id)
                ) WITHOUT ROWID
                """,
                "CREATE INDEX wanted_items_workshop_id ON wanted_items(workshop_id)",
            ]
        case 3:
            // Full-text index over title, description and tags. The store fills it after this step
            // (`rebuildSearchIndex`), because the text of a row is put together in Swift.
            return [
                """
                CREATE VIRTUAL TABLE items_fts USING fts5(
                    key UNINDEXED, title, description, tags,
                    tokenize = 'unicode61 remove_diacritics 2'
                )
                """,
            ]
        case 4:
            // `search_rows` gives every item a stable number that is the rowid of its row in
            // `items_fts`, so that one item's text is replaced by rowid instead of by a scan of the
            // whole index (the `key` column of the index is not indexed). The store rebuilds the
            // index after this step. `forgotten` keeps what `remove --forget` dropped (the Workshop
            // id and the digest of the Steam copy), so that the Steam bridge does not pull the
            // same files in again by itself.
            return [
                "CREATE TABLE search_rows (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE)",
                """
                CREATE TABLE forgotten (
                    workshop_id TEXT PRIMARY KEY,
                    source_digest TEXT,
                    forgotten_at INTEGER NOT NULL
                ) WITHOUT ROWID
                """,
            ]
        case 5:
            // Increment 4. The sound switch gets a column of its own, so that `volume` can be a
            // real level: until now the window app wrote 1 for "sound on" and 0 for "sound off"
            // into `volume`. Nothing is lost: a row with a volume above 0 becomes "not muted" and
            // keeps the number as its level; a row with 0 becomes "muted" and its level goes back
            // to the default (0 never was a level the owner chose); a row without a volume stays
            // "not chosen". `options` holds the other playback options (rate, scaling, background,
            // flip, frame-rate limit) as a JSON object, `engine` the scene engine the owner asked
            // for (NULL: the agent chooses). Playlists are ordered lists of item keys with their
            // settings; an item is in a playlist at most once.
            return [
                "ALTER TABLE item_settings ADD COLUMN muted INTEGER",
                "UPDATE item_settings SET muted = CASE WHEN volume IS NULL THEN NULL WHEN volume > 0 THEN 0 ELSE 1 END",
                "UPDATE item_settings SET volume = NULL WHERE volume IS NOT NULL AND volume <= 0",
                "ALTER TABLE item_settings ADD COLUMN options TEXT NOT NULL DEFAULT '{}'",
                "ALTER TABLE item_settings ADD COLUMN engine TEXT",
                """
                CREATE TABLE playlists (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    item_order TEXT NOT NULL DEFAULT 'sequence',
                    mode TEXT NOT NULL DEFAULT 'timer',
                    interval_seconds INTEGER NOT NULL DEFAULT 1800,
                    times TEXT NOT NULL DEFAULT '[]',
                    transition TEXT NOT NULL DEFAULT 'fade',
                    transition_seconds REAL NOT NULL DEFAULT 1,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """,
                """
                CREATE TABLE playlist_items (
                    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
                    item_key TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    added_at INTEGER NOT NULL,
                    PRIMARY KEY (playlist_id, item_key)
                ) WITHOUT ROWID
                """,
                "CREATE INDEX playlist_items_item_key ON playlist_items(item_key)",
            ]
        case 6:
            // Increment 6. Presets («Ваши пресеты»): named sets of a wallpaper's property values
            // and playback options, several per item, a name at most once per item (case ignored,
            // checked in Swift because NOCASE knows only ASCII). The playback options of increment
            // 6 (colour sliders, filter, parallax) live in the existing JSON column `options` of
            // `item_settings` and need no step. `creator` keeps the author's public Steam id of a
            // Workshop file, for «Другие работы автора».
            return [
                """
                CREATE TABLE presets (
                    id INTEGER PRIMARY KEY,
                    item_key TEXT NOT NULL,
                    name TEXT NOT NULL,
                    properties TEXT NOT NULL DEFAULT '{}',
                    volume REAL,
                    options TEXT NOT NULL DEFAULT '{}',
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """,
                "CREATE INDEX presets_item_key ON presets(item_key)",
                "ALTER TABLE workshop_metadata ADD COLUMN creator TEXT",
            ]
        case 7:
            // Increment 11, round 1, as amended on 2026-12-02 (the Steam client downloads).
            // - What the Workshop's public pages say about a file beyond the keyless API: the
            //   manifest of its content, the star rating (-1: not rated yet), votes, comments, how
            //   many presets build on it, the author by name, the short description.
            // - `items.installed_manifest`: the manifest of the files our copy was made from, as
            //   the client's Workshop manifest named it at the import. NULL: not known (a copy
            //   from before this step, or one that did not come from the client).
            // - `downloads`: one row per Workshop id the library is waiting for. The client
            //   downloads; the row follows it. `state` is pending-subscribe, waiting, downloading,
            //   importing, done, failed or cancelled; `reason_code` says what a waiting row waits
            //   for (steam, row) and why a failed one failed; `origin` is client or sync.
            // - `subscriptions`: the owner's subscriptions as far as the library knows them.
            //   `state` is subscribed, pending-subscribe, pending-unsubscribe, unsubscribed or
            //   gone; `source` is client (the client's Workshop manifest lists the id) or wanted
            //   (a wanted list of kind subscriptions does). Seeded here from those lists.
            // - `meta`: the Workshop tab's filter state in Wallpaper Engine's own JSON shape with
            //   its defaults (only Everyone, the genre Unspecified off, sort trend_year), and
            //   whether the age question was answered.
            return [
                "ALTER TABLE workshop_metadata ADD COLUMN hcontent_file TEXT",
                "ALTER TABLE workshop_metadata ADD COLUMN star_rating REAL",
                "ALTER TABLE workshop_metadata ADD COLUMN total_votes INTEGER",
                "ALTER TABLE workshop_metadata ADD COLUMN num_comments INTEGER",
                "ALTER TABLE workshop_metadata ADD COLUMN num_children INTEGER",
                "ALTER TABLE workshop_metadata ADD COLUMN author_name TEXT",
                "ALTER TABLE workshop_metadata ADD COLUMN short_description TEXT",
                "ALTER TABLE items ADD COLUMN installed_manifest TEXT",
                """
                CREATE TABLE downloads (
                    workshop_id TEXT PRIMARY KEY,
                    state TEXT NOT NULL,
                    origin TEXT NOT NULL,
                    reason_code TEXT,
                    reason_text TEXT,
                    bytes_total INTEGER,
                    bytes_done INTEGER,
                    requested_at INTEGER NOT NULL,
                    started_at INTEGER,
                    finished_at INTEGER,
                    apply_display TEXT
                ) WITHOUT ROWID
                """,
                "CREATE INDEX downloads_state ON downloads(state)",
                """
                CREATE TABLE subscriptions (
                    workshop_id TEXT PRIMARY KEY,
                    state TEXT NOT NULL,
                    time_subscribed INTEGER,
                    last_seen INTEGER,
                    source TEXT NOT NULL
                ) WITHOUT ROWID
                """,
                "CREATE INDEX subscriptions_state ON subscriptions(state)",
                """
                INSERT OR IGNORE INTO subscriptions(workshop_id, state, time_subscribed, last_seen, source)
                SELECT w.workshop_id, 'subscribed', NULL, CAST(strftime('%s', 'now') AS INTEGER), 'wanted'
                FROM wanted_items w JOIN wanted_lists l ON l.id = w.list_id
                WHERE l.kind = 'subscriptions'
                """,
                "INSERT OR IGNORE INTO meta(key, value) VALUES('browser.filterinfo.workshop', '\(WorkshopFilterDefaults.json)')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('browser.agegateconfirmed', '0')",
            ]
        case 8:
            // Increment 11, round 2: the window as Wallpaper Engine.
            // - `playlists` is made again, because the name can no longer be unique for the whole
            //   table: a display's own playlist (`kind` display, `display_uuid` the display it
            //   belongs to) carries the name of the saved playlist it was loaded from or saved as.
            //   A saved name stays unique among the saved ones and a display has at most one
            //   playlist (two partial indexes; names are compared in Swift as before). New
            //   columns: `begin_first`, `intro`, `change_on_video_end`, `change_while_paused`
            //   (Wallpaper Engine's beginfirst, playintro, videosequence, updateonpause). `mode`
            //   also takes logon, daytime and weekday.
            // - `playlist_items` is made again with `entry_id` as its key, so that a wallpaper
            //   may be in a playlist more than once; `preset_name` (the local preset an entry
            //   plays with) and `day_end` (the fraction of the day at which the entry ends in the
            //   mode daytime; NULL: no marker).
            // The old tables are renamed first and dropped last, children before parents: with
            // foreign keys on, dropping a parent deletes its rows first and that would cascade
            // into a child that still named it. Every row is copied with its id, its position and
            // its times; the old order (position, then key) becomes the order of the entry ids.
            // (An item row whose playlist does not exist, which only a hand edit with foreign
            // keys off could have left, belongs to no playlist and is not copied: with foreign
            // keys on it would stop the step, and the library would not open.)
            // - `meta`: the filter state of «Установлено» in Wallpaper Engine's own shape with
            //   its defaults (everything shown, by name, ascending), the tile size, the page
            //   size and the defaults of «Применить ко всем» for new wallpapers (none yet).
            return [
                "ALTER TABLE playlists RENAME TO playlists_v7",
                "ALTER TABLE playlist_items RENAME TO playlist_items_v7",
                """
                CREATE TABLE playlists (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL,
                    kind TEXT NOT NULL DEFAULT 'saved',
                    display_uuid TEXT,
                    item_order TEXT NOT NULL DEFAULT 'sequence',
                    mode TEXT NOT NULL DEFAULT 'timer',
                    interval_seconds INTEGER NOT NULL DEFAULT 1800,
                    times TEXT NOT NULL DEFAULT '[]',
                    transition TEXT NOT NULL DEFAULT 'fade',
                    transition_seconds REAL NOT NULL DEFAULT 1,
                    begin_first INTEGER NOT NULL DEFAULT 0,
                    intro INTEGER NOT NULL DEFAULT 0,
                    change_on_video_end INTEGER NOT NULL DEFAULT 0,
                    change_while_paused INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """,
                """
                INSERT INTO playlists(id, name, kind, display_uuid, item_order, mode, interval_seconds, times, transition, transition_seconds,
                                      created_at, updated_at)
                SELECT id, name, 'saved', NULL, item_order, mode, interval_seconds, times, transition, transition_seconds, created_at, updated_at
                FROM playlists_v7 ORDER BY id
                """,
                """
                CREATE TABLE playlist_items (
                    entry_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
                    item_key TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    added_at INTEGER NOT NULL,
                    preset_name TEXT,
                    day_end REAL
                )
                """,
                """
                INSERT INTO playlist_items(playlist_id, item_key, position, added_at)
                SELECT playlist_id, item_key, position, added_at FROM playlist_items_v7
                WHERE playlist_id IN (SELECT id FROM playlists) ORDER BY playlist_id, position, item_key
                """,
                "DROP TABLE playlist_items_v7",
                "DROP TABLE playlists_v7",
                "CREATE UNIQUE INDEX playlists_saved_name ON playlists(name COLLATE NOCASE) WHERE kind = 'saved'",
                "CREATE UNIQUE INDEX playlists_display ON playlists(display_uuid) WHERE kind = 'display'",
                "CREATE INDEX playlist_items_item_key ON playlist_items(item_key)",
                "CREATE INDEX playlist_items_order ON playlist_items(playlist_id, position)",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(InstalledFilter.metaKey)', '\(InstalledFilter.defaultJSON)')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(TileSize.metaKey)', '\(TileSize.medium.rawValue)')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(InstalledPageSize.metaKey)', '\(InstalledPageSize.standard)')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(DefaultOptions.metaKey)', '{}')",
            ]
        case 9:
            // Increment 11, round 3: the rest of one to one.
            // - `profiles`: Wallpaper Engine's profiles («Сохранить профиль» / «Загрузить профиль»):
            //   a name (unique, case ignored in Swift for every script; the index catches ASCII),
            //   the layout of the displays and, per display, a wallpaper or a playlist (JSON,
            //   `WallpaperProfile.Display`).
            // - `blocked_authors`: the local author block list (Wallpaper Engine's
            //   `general.browser.authorblocklistnames`): the public Steam id, the name shown when
            //   it was blocked, the moment.
            // - `meta`: `browser.explore` (the «Рекомендации» tab: followed, liked and disliked
            //   rows and his own rows, in Wallpaper Engine's shape `{favorites, liked, disliked,
            //   custom, hasLikedAny}`), `hotkeys` and `apprules` (JSON arrays, empty), and
            //   `wizard.shown`, which `migrate` sets for a library that existed before this step
            //   (an existing installation never sees the first-run wizard).
            return [
                """
                CREATE TABLE profiles (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL,
                    layout TEXT NOT NULL DEFAULT 'separate',
                    displays TEXT NOT NULL DEFAULT '[]',
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """,
                "CREATE UNIQUE INDEX profiles_name ON profiles(name COLLATE NOCASE)",
                """
                CREATE TABLE blocked_authors (
                    steam_id TEXT PRIMARY KEY,
                    name TEXT NOT NULL DEFAULT '',
                    blocked_at INTEGER NOT NULL
                ) WITHOUT ROWID
                """,
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(ExploreState.metaKey)', '\(ExploreState.defaultJSON)')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(HotkeyList.metaKey)', '[]')",
                "INSERT OR IGNORE INTO meta(key, value) VALUES('\(AppRuleList.metaKey)', '[]')",
            ]
        default:
            return []
        }
    }
}

/// The filter state of the Workshop tab as Wallpaper Engine keeps it in `config.json`
/// (`general.browser.filterinfo.workshop`), with the values a fresh installation has: both
/// categories, every type but Application, only the rating Everyone, every resolution, every genre
/// but Unspecified, sort `trend_year`. Source: the interface code of Wallpaper Engine 2.8.42 as read
/// by the research of 2026-12-01 (`content/reports/research11/workshop/report.txt`).
public enum WorkshopFilterDefaults {
    /// 1.1.1 touch-up (the owner's word): wallpapers for a portrait (phone) display are of no
    /// interest to him, so Driftglass hides them everywhere: the Workshop is never asked for them,
    /// «Рекомендации» drop them, and the library's own stay on disk but are not listed.
    public static func isPortrait(_ tag: String) -> Bool { tag.lowercased().hasPrefix("portrait") }
    public static var portraitResolutions: [String] { resolutions.filter(isPortrait) }

    public static let metaKey = "browser.filterinfo.workshop"
    public static let ageGateKey = "browser.agegateconfirmed"

    public static let resolutions = [
        "Standard Definition", "1280 x 720", "1366 x 768", "1920 x 1080", "2560 x 1440", "3840 x 2160",
        "Ultrawide Standard Definition", "Ultrawide 2560 x 1080", "Ultrawide 3440 x 1440",
        "Dual Standard Definition", "Dual 3840 x 1080", "Dual 5120 x 1440", "Dual 7680 x 2160",
        "Triple Standard Definition", "Triple 4096 x 768", "Triple 5760 x 1080", "Triple 7680 x 1440", "Triple 11520 x 2160",
        "Portrait Standard Definition", "Portrait 720 x 1280", "Portrait 1080 x 1920", "Portrait 1440 x 2560", "Portrait 2160 x 3840",
        "Dynamic resolution", "Other resolution",
    ]
    public static let genres = [
        "Abstract", "Animal", "Anime", "CGI", "Cartoon", "Cyberpunk", "Fantasy", "Game", "Girls", "Guys", "Landscape", "MMD", "Medieval",
        "Memes", "Music", "Nature", "Pixel art", "Relaxing", "Retro", "Sci-Fi", "Sports", "Technology", "Television", "Vehicle", "Unspecified",
    ]

    /// One line of JSON without a single quote in it (it is written into an SQL text).
    public static let json: String = {
        func object(_ pairs: [(String, Bool)]) -> String {
            "{" + pairs.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}"
        }
        let parts = [
            "\"categorytags\":" + object([("Preset", true), ("Wallpaper", true)]),
            "\"descending\":false",
            "\"filterTitle\":true",
            "\"ratingtags\":" + object([("Everyone", true), ("Mature", false), ("Questionable", false)]),
            "\"resolutiontags\":" + object(resolutions.map { ($0, true) }),
            "\"sort\":\"trend_year\"",
            "\"sourcetags\":" + object([("Local", true), ("Official", true), ("Workshop", true)]),
            "\"tags\":" + object(genres.map { ($0, $0 != "Unspecified") }),
            "\"type\":\"\"",
            "\"typetags\":" + object([("Application", false), ("Scene", true), ("Video", true), ("Web", true)]),
            "\"utilitytags\":{}",
        ]
        return "{" + parts.joined(separator: ",") + "}"
    }()
}

import Foundation
import Testing
@testable import LibraryKit

// Schema 8 (increment 11, round 2): playlists of two kinds with entries that may repeat, the four
// switches of Wallpaper Engine's playlist settings, the modes logon, daytime and weekday, and the
// `meta` values of «Установлено» and of «Применить ко всем».

/// A library database exactly as the committed code of round 1 wrote it (schema 7): made on
/// 2026-12-02 with that code's `driftglass-library`, built from `git archive increment-11-r1` of
/// Packages/LibraryKit and Packages/WEKit (commit cb76eea) in a scratch folder: seven invented web
/// items imported (one local with a property, six keyed by invented Workshop ids), a wanted list
/// of kind subscriptions (three ids, two of them without files), two favourites, a collection,
/// `settings set` with a level, options, a property and the network switch, a scene engine, a
/// history entry, and five playlists: «Вечер» (daily at two times, four items of which one has
/// no files and one was moved to the front), "Timer shuffle" (six items added in reverse order,
/// no transition), "By hand", "Empty" and "From collection" (made from the collection); then a
/// pending subscription job and one item removed (its row stays). One preset was added with
/// sqlite3 in that version's table layout (the command line has no preset command). Dumped with
/// `sqlite3 .dump`; the sources were under /private/tmp/dg-r1-sources; `PRAGMA user_version=7`
/// (which `.dump` leaves out) was appended, and the full-text table, which `.dump` writes through
/// `writable_schema` (refused by the defensive mode of the system's SQLite), is made with its own
/// `CREATE VIRTUAL TABLE` of schema step 3 and filled with the same rows.
let databaseOfRoundOne = #"""
/* WARNING: Script requires that SQLITE_DBCONFIG_DEFENSIVE be disabled */
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
INSERT INTO meta VALUES('browser.agegateconfirmed','0');
INSERT INTO meta VALUES('browser.filterinfo.workshop','{"categorytags":{"Preset":true,"Wallpaper":true},"descending":false,"filterTitle":true,"ratingtags":{"Everyone":true,"Mature":false,"Questionable":false},"resolutiontags":{"Standard Definition":true,"1280 x 720":true,"1366 x 768":true,"1920 x 1080":true,"2560 x 1440":true,"3840 x 2160":true,"Ultrawide Standard Definition":true,"Ultrawide 2560 x 1080":true,"Ultrawide 3440 x 1440":true,"Dual Standard Definition":true,"Dual 3840 x 1080":true,"Dual 5120 x 1440":true,"Dual 7680 x 2160":true,"Triple Standard Definition":true,"Triple 4096 x 768":true,"Triple 5760 x 1080":true,"Triple 7680 x 1440":true,"Triple 11520 x 2160":true,"Portrait Standard Definition":true,"Portrait 720 x 1280":true,"Portrait 1080 x 1920":true,"Portrait 1440 x 2560":true,"Portrait 2160 x 3840":true,"Dynamic resolution":true,"Other resolution":true},"sort":"trend_year","sourcetags":{"Local":true,"Official":true,"Workshop":true},"tags":{"Abstract":true,"Animal":true,"Anime":true,"CGI":true,"Cartoon":true,"Cyberpunk":true,"Fantasy":true,"Game":true,"Girls":true,"Guys":true,"Landscape":true,"MMD":true,"Medieval":true,"Memes":true,"Music":true,"Nature":true,"Pixel art":true,"Relaxing":true,"Retro":true,"Sci-Fi":true,"Sports":true,"Technology":true,"Television":true,"Vehicle":true,"Unspecified":false},"type":"","typetags":{"Application":false,"Scene":true,"Video":true,"Web":true},"utilitytags":{}}');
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
, installed_manifest TEXT);
INSERT INTO items VALUES('local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','local',NULL,'web','Round one page','','["Abstract"]','Everyone','index.html',NULL,NULL,'items/local-9c19e1a8-f91a-473e-b2c7-61b954a2292a',1,245,2,'sha256:0ca05f27e5cbf0a0de60fac0a61acd1d7924200fd05ebec3d0e9de21bf755670','/private/tmp/dg-r1-sources/page','d07d23f08ec95f771059fea30c7fede21695b23f9aaea40c9625aaaf6caeb0e2','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000011','workshop','2900000011','web','Round one item 1','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000011',1,246,2,'sha256:1f13c527c1f48ed3ec347b0a22ab915a45fbf9a5b72265eff3d0b57071f352cd','/private/tmp/dg-r1-sources/2900000011','309f2b9a7198c5e6baa6c13e4c1dd0462f105ef412a55f3216fec3d375136ac9','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000012','workshop','2900000012','web','Round one item 2','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000012',1,246,2,'sha256:1aa85a9c79fb4e11018c250e74daee7ed929a03082c0e4583e8cbc4ac67313d6','/private/tmp/dg-r1-sources/2900000012','94828cb00d1039a97be348ae05635a180b33056b87da8e22a74a8aebb02685a7','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000013','workshop','2900000013','web','Round one item 3','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000013',1,246,2,'sha256:e022f0c77df60eee0636a98ce0a81abe8aa9863f5e4c3b1c2a307510bb39f111','/private/tmp/dg-r1-sources/2900000013','3bfb7657871844a33f5430dab9056c0031967cf7dd6d5ea69079dac67e8e1de7','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000014','workshop','2900000014','web','Round one item 4','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000014',0,0,0,NULL,'/private/tmp/dg-r1-sources/2900000014','f8eca978fedff9130d2369dfd7cfe6d575c1a690946402e5de2627de535bff3a','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000015','workshop','2900000015','web','Round one item 5','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000015',1,246,2,'sha256:5a17cf3ffffc5d1265b378cbf5b3b0a13417b60bd3f446ceaa43de9972775fe5','/private/tmp/dg-r1-sources/2900000015','80683077a7895270444a558f6db6ac10176d2f31524a0cb3f5f6d5540133231c','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000016','workshop','2900000016','web','Round one item 6','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000016',1,246,2,'sha256:236a7f7f7b4fe4feaef50adc1eaa3bb03d6759ac9e5663ca23f08f31f0a0ad2e','/private/tmp/dg-r1-sources/2900000016','e7c0e4fc3e2cb7cfda0b99a957937f26411a36ca7235e91cac6be1f4afb03c1d','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796205220,1796205220,1796205220,NULL);
INSERT INTO items VALUES('2900000017','workshop','2900000017','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796205220,NULL,1796205220,NULL);
INSERT INTO items VALUES('2900000018','workshop','2900000018','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796205220,NULL,1796205220,NULL);
INSERT INTO items VALUES('2900000019','workshop','2900000019','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796205220,NULL,1796205220,NULL);
CREATE TABLE item_tags (
    item_key TEXT NOT NULL,
    tag TEXT NOT NULL COLLATE NOCASE,
    PRIMARY KEY (item_key, tag)
) WITHOUT ROWID;
INSERT INTO item_tags VALUES('local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','Abstract');
INSERT INTO item_tags VALUES('2900000011','Music');
INSERT INTO item_tags VALUES('2900000012','Music');
INSERT INTO item_tags VALUES('2900000013','Music');
INSERT INTO item_tags VALUES('2900000014','Music');
INSERT INTO item_tags VALUES('2900000015','Music');
INSERT INTO item_tags VALUES('2900000016','Music');
CREATE TABLE files (
    owner TEXT NOT NULL,
    path TEXT NOT NULL,
    size INTEGER NOT NULL,
    sha256 TEXT,
    PRIMARY KEY (owner, path)
) WITHOUT ROWID;
INSERT INTO files VALUES('2900000011','index.html',46,'e10d1a51874ef102bde178dc229fe33e1c5920341578f800db7495323a816799');
INSERT INTO files VALUES('2900000011','project.json',200,'10229125963d6f528c88a3bb5f79b809b06b88c5772a35b2dc9217777930a4ef');
INSERT INTO files VALUES('2900000012','index.html',46,'1a9b8ce968643833957ca9f705754d023b8595669381a9449d0b61f8b56b89a9');
INSERT INTO files VALUES('2900000012','project.json',200,'ad66efa192cc8fd892b008940f9beec33c45271e570496b218477cebe4fbd40e');
INSERT INTO files VALUES('2900000013','index.html',46,'fe3734eeb2983de400300fb0e8116a078cbe52f7f0773a5ec1e96a9fb3fcfa12');
INSERT INTO files VALUES('2900000013','project.json',200,'99bb02ddc637a8fdca56f5c727df9ee1476f5b5fd8e0da00329e798f38b3a8ad');
INSERT INTO files VALUES('2900000015','index.html',46,'50b9f69d3fac581d4d5ba3627c03dda3ee1e0e794cc8345cffe24bf4ba187c47');
INSERT INTO files VALUES('2900000015','project.json',200,'8edaef890cec5ebdbeda7d76f06278af9224d2e1464161344108938331571c15');
INSERT INTO files VALUES('2900000016','index.html',46,'b5d210e3b7f2bb7515aa9bfc2c69ee65fa1290051263245b63d543e8455ade2e');
INSERT INTO files VALUES('2900000016','project.json',200,'852aec04126fc7d3121645f366674c1a13910887c7427df8dd8900de275b34e7');
INSERT INTO files VALUES('local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','index.html',44,'b0b0d858c1e118ed56bd64a8d26ee99473abe1551fb7866831427173e12e2c51');
INSERT INTO files VALUES('local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','project.json',201,'bae63ea0518140b8055bf2467422309e3ad2259324440906a9c0774067635e68');
CREATE TABLE favourites (
    item_key TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL
) WITHOUT ROWID;
INSERT INTO favourites VALUES('2900000011',1,1796205220);
INSERT INTO favourites VALUES('2900000017',2,1796205220);
CREATE TABLE collections (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    workshop_collection_id TEXT,
    created_at INTEGER NOT NULL
);
INSERT INTO collections VALUES(1,'Ночь',NULL,1796205220);
CREATE TABLE collection_items (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (collection_id, item_key)
) WITHOUT ROWID;
INSERT INTO collection_items VALUES(1,'2900000012',2,1796205220);
INSERT INTO collection_items VALUES(1,'2900000013',1,1796205220);
INSERT INTO collection_items VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a',3,1796205220);
CREATE TABLE history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_key TEXT NOT NULL,
    applied_at INTEGER NOT NULL,
    display TEXT
);
INSERT INTO history VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a',1796205220,'1');
CREATE TABLE item_settings (
    item_key TEXT PRIMARY KEY,
    properties TEXT NOT NULL DEFAULT '{}',
    volume REAL,
    network_allowed INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
, muted INTEGER, options TEXT NOT NULL DEFAULT '{}', engine TEXT) WITHOUT ROWID;
INSERT INTO item_settings VALUES('2900000011','{}',NULL,0,1796205220,1,'{}','wm');
INSERT INTO item_settings VALUES('local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','{"speed":7}',0.4000000000000000222,1,1796205220,0,'{"background":"0.1 0.2 0.3","flip":true,"fps":24,"rate":0.5,"scaling":"fit"}',NULL);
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
, creator TEXT, hcontent_file TEXT, star_rating REAL, total_votes INTEGER, num_comments INTEGER, num_children INTEGER, author_name TEXT, short_description TEXT) WITHOUT ROWID;
CREATE TABLE wanted_lists (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    kind TEXT NOT NULL,
    source TEXT,
    declared_total INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
INSERT INTO wanted_lists VALUES(1,'subs','subscriptions','1 text file',NULL,1796205220,1796205220);
CREATE TABLE wanted_items (
    list_id INTEGER NOT NULL REFERENCES wanted_lists(id) ON DELETE CASCADE,
    workshop_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    title TEXT,
    PRIMARY KEY (list_id, workshop_id)
) WITHOUT ROWID;
INSERT INTO wanted_items VALUES(1,'2900000011',1,NULL);
INSERT INTO wanted_items VALUES(1,'2900000017',2,NULL);
INSERT INTO wanted_items VALUES(1,'2900000018',3,NULL);
CREATE VIRTUAL TABLE items_fts USING fts5(
    key UNINDEXED, title, description, tags,
    tokenize = 'unicode61 remove_diacritics 2'
);
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','Round one page','','Abstract');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(2,'2900000011','Round one item 1','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(3,'2900000012','Round one item 2','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(4,'2900000013','Round one item 3','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(5,'2900000014','Round one item 4','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(6,'2900000015','Round one item 5','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(7,'2900000016','Round one item 6','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(8,'2900000017','','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(9,'2900000018','','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(10,'2900000019','','','');
CREATE TABLE search_rows (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
INSERT INTO search_rows VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a');
INSERT INTO search_rows VALUES(2,'2900000011');
INSERT INTO search_rows VALUES(3,'2900000012');
INSERT INTO search_rows VALUES(4,'2900000013');
INSERT INTO search_rows VALUES(5,'2900000014');
INSERT INTO search_rows VALUES(6,'2900000015');
INSERT INTO search_rows VALUES(7,'2900000016');
INSERT INTO search_rows VALUES(8,'2900000017');
INSERT INTO search_rows VALUES(9,'2900000018');
INSERT INTO search_rows VALUES(10,'2900000019');
CREATE TABLE forgotten (
    workshop_id TEXT PRIMARY KEY,
    source_digest TEXT,
    forgotten_at INTEGER NOT NULL
) WITHOUT ROWID;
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
);
INSERT INTO playlists VALUES(1,'Вечер','sequence','daily',1800,'["08:00","20:30"]','fade',2.5,1796205220,1796205220);
INSERT INTO playlists VALUES(2,'Timer shuffle','shuffle','timer',900,'[]','none',1.0,1796205220,1796205220);
INSERT INTO playlists VALUES(3,'By hand','sequence','manual',1800,'[]','fade',1.0,1796205220,1796205220);
INSERT INTO playlists VALUES(4,'Empty','sequence','timer',1800,'[]','fade',1.0,1796205220,1796205220);
INSERT INTO playlists VALUES(5,'From collection','sequence','timer',86400,'[]','fade',1.0,1796205220,1796205220);
CREATE TABLE playlist_items (
    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (playlist_id, item_key)
) WITHOUT ROWID;
INSERT INTO playlist_items VALUES(1,'2900000011',4,1796205220);
INSERT INTO playlist_items VALUES(1,'2900000013',2,1796205220);
INSERT INTO playlist_items VALUES(1,'2900000017',1,1796205220);
INSERT INTO playlist_items VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a',3,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000011',6,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000012',5,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000013',4,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000014',3,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000015',2,1796205220);
INSERT INTO playlist_items VALUES(2,'2900000016',1,1796205220);
INSERT INTO playlist_items VALUES(3,'2900000012',1,1796205220);
INSERT INTO playlist_items VALUES(5,'2900000012',2,1796205220);
INSERT INTO playlist_items VALUES(5,'2900000013',1,1796205220);
INSERT INTO playlist_items VALUES(5,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a',3,1796205220);
CREATE TABLE presets (
    id INTEGER PRIMARY KEY,
    item_key TEXT NOT NULL,
    name TEXT NOT NULL,
    properties TEXT NOT NULL DEFAULT '{}',
    volume REAL,
    options TEXT NOT NULL DEFAULT '{}',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
INSERT INTO presets VALUES(1,'local-9c19e1a8-f91a-473e-b2c7-61b954a2292a','Тихо','{"speed":1}',0.2000000000000000111,'{"rate":0.1}',1796200000,1796200000);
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
) WITHOUT ROWID;
INSERT INTO downloads VALUES('2900000019','pending-subscribe','client',NULL,NULL,NULL,NULL,1796205220,NULL,NULL,'1');
CREATE TABLE subscriptions (
    workshop_id TEXT PRIMARY KEY,
    state TEXT NOT NULL,
    time_subscribed INTEGER,
    last_seen INTEGER,
    source TEXT NOT NULL
) WITHOUT ROWID;
INSERT INTO subscriptions VALUES('2900000019','pending-subscribe',NULL,1796205220,'client');
INSERT INTO sqlite_sequence VALUES('history',1);
CREATE INDEX items_workshop_id ON items(workshop_id);
CREATE INDEX items_kind ON items(kind);
CREATE INDEX item_tags_tag ON item_tags(tag);
CREATE INDEX history_applied_at ON history(applied_at);
CREATE INDEX wanted_items_workshop_id ON wanted_items(workshop_id);
CREATE INDEX playlist_items_item_key ON playlist_items(item_key);
CREATE INDEX presets_item_key ON presets(item_key);
CREATE INDEX downloads_state ON downloads(state);
CREATE INDEX subscriptions_state ON subscriptions(state);
COMMIT;
PRAGMA user_version=7;
"""#

@Suite struct SchemaEightTests {
    static let pageKey = "local-9c19e1a8-f91a-473e-b2c7-61b954a2292a"

    func libraryOfRoundOne(_ scratch: Scratch) throws -> URL {
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
        try old.exec(databaseOfRoundOne)
        #expect(try Schema.version(of: old) == 7)
        return root
    }

    static let tables = ["meta", "items", "item_tags", "files", "favourites", "collections", "collection_items", "history", "item_settings",
                         "workshop_metadata", "wanted_lists", "wanted_items", "items_fts", "search_rows", "forgotten", "playlists", "playlist_items",
                         "presets", "downloads", "subscriptions"]

    /// The number of rows of every table a schema-7 database has.
    func counts(_ database: SQLiteDatabase) throws -> [String: Int64] {
        var counts: [String: Int64] = [:]
        for table in SchemaEightTests.tables { counts[table] = try database.scalarInt("SELECT COUNT(*) FROM \(table)") ?? -1 }
        return counts
    }

    /// Every row of a table as one line, in a stable order.
    func lines(_ database: SQLiteDatabase, _ sql: String) throws -> [String] {
        try database.query(sql).compactMap { $0.string("line") }
    }

    static let playlistLines = """
        SELECT id || '|' || name || '|' || item_order || '|' || mode || '|' || interval_seconds || '|' || times || '|' || transition || '|'
               || transition_seconds || '|' || created_at || '|' || updated_at AS line FROM playlists ORDER BY id
        """
    static let itemLines = "SELECT playlist_id || '|' || position || '|' || item_key || '|' || added_at AS line FROM playlist_items ORDER BY playlist_id, position, item_key"

    @Test func aDatabaseMadeByTheCommittedRoundOneCodeOpensAndLosesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOfRoundOne(scratch)
        let before: [String: Int64]
        let playlistsBefore: [String]
        let itemsBefore: [String]
        let otherBefore: [String: [String]]
        let others = ["items": "key || '|' || title || '|' || files_present", "item_settings": "item_key || '|' || properties || '|' || options || '|' || COALESCE(volume, '')",
                      "presets": "id || '|' || item_key || '|' || name || '|' || properties", "favourites": "item_key || '|' || position",
                      "collection_items": "collection_id || '|' || item_key || '|' || position", "history": "id || '|' || item_key",
                      "downloads": "workshop_id || '|' || state || '|' || COALESCE(apply_display, '')", "subscriptions": "workshop_id || '|' || state || '|' || source",
                      "wanted_items": "list_id || '|' || workshop_id || '|' || position"]
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            before = try counts(old)
            playlistsBefore = try lines(old, SchemaEightTests.playlistLines)
            itemsBefore = try lines(old, SchemaEightTests.itemLines)
            otherBefore = try Dictionary(uniqueKeysWithValues: others.map { ($0.key, try lines(old, "SELECT \($0.value) AS line FROM \($0.key) ORDER BY 1")) })
        }
        #expect(before["playlists"] == 5 && before["playlist_items"] == 14 && before["meta"] == 2)

        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion && Schema.currentVersion == 9)

        // Every table of before has the rows of before; `meta` gained exactly the four new values.
        var after = try store.locked { try counts(store.database) }
        #expect(after["meta"] == (before["meta"] ?? 0) + 4 + 4)  // step 9: three seeded values and wizard.shown
        after["meta"] = before["meta"]
        #expect(after == before)
        // The playlists and their items, column for column, with their ids, places and times.
        #expect(try store.locked { try lines(store.database, SchemaEightTests.playlistLines) } == playlistsBefore)
        #expect(try store.locked { try lines(store.database, SchemaEightTests.itemLines) } == itemsBefore)
        for (table, expression) in others {
            #expect(try store.locked { try lines(store.database, "SELECT \(expression) AS line FROM \(table) ORDER BY 1") } == otherBefore[table], "\(table)")
        }
        // Nothing of the old tables is left behind, and the new columns have the contract's defaults.
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE name LIKE '%_v7'") } == 0)
        #expect(try store.locked { try store.database.scalarInt("""
            SELECT COUNT(*) FROM playlists WHERE kind = 'saved' AND display_uuid IS NULL AND begin_first = 0 AND intro = 0
                AND change_on_video_end = 0 AND change_while_paused = 0
            """) } == 5)
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM playlist_items WHERE preset_name IS NULL AND day_end IS NULL AND entry_id > 0") } == 14)
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(DISTINCT entry_id) FROM playlist_items") } == 14)
        // The four indexes of the step.
        let indexes = try store.locked { try store.database.query("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name IN ('playlists', 'playlist_items') AND name NOT LIKE 'sqlite_%' ORDER BY name").compactMap { $0.string("name") } }
        #expect(indexes == ["playlist_items_item_key", "playlist_items_order", "playlists_display", "playlists_saved_name"])

        // What the owner made is read back through the store as before: settings, order, counts.
        #expect(try store.playlists().map(\.name) == ["By hand", "Empty", "From collection", "Timer shuffle", "Вечер"])
        #expect(try store.displayPlaylists().isEmpty && store.status().playlistCount == 5)
        let evening = try store.requirePlaylist(name: "вечер")
        #expect(evening.kind == .saved && evening.displayUUID == nil && evening.id == 1)
        #expect(evening.settings == PlaylistSettings(order: .sequence, mode: .daily, intervalSeconds: 1800, times: ["08:00", "20:30"], transition: .fade, transitionSeconds: 2.5))
        #expect(evening.itemCount == 4 && evening.presentCount == 3)
        #expect(try store.keys(inPlaylist: "Вечер") == ["2900000017", "2900000013", SchemaEightTests.pageKey, "2900000011"])
        let shuffle = try store.requirePlaylist(name: "Timer shuffle")
        #expect(shuffle.settings == PlaylistSettings(order: .shuffle, mode: .timer, intervalSeconds: 900, transition: .none, transitionSeconds: 1))
        #expect(try store.keys(inPlaylist: "Timer shuffle") == ["2900000016", "2900000015", "2900000014", "2900000013", "2900000012", "2900000011"])
        // The item that was removed in round 1 keeps its place and counts as not present.
        #expect(shuffle.itemCount == 6 && shuffle.presentCount == 5)
        #expect(try store.requirePlaylist(name: "By hand").settings.mode == .manual)
        #expect(try store.keys(inPlaylist: "By hand") == ["2900000012"] && store.keys(inPlaylist: "Empty").isEmpty)
        #expect(try store.requirePlaylist(name: "From collection").settings.intervalSeconds == 86_400)
        #expect(try store.keys(inPlaylist: "From collection") == ["2900000013", "2900000012", SchemaEightTests.pageKey])
        // The entries come out in the old order, numbered from 1, with what the item rows say.
        let entries = try store.entries(of: .saved("Вечер"))
        #expect(entries.map(\.position) == [1, 2, 3, 4] && entries.map(\.filesPresent) == [false, true, true, true])
        #expect(entries.allSatisfy { $0.presetName == nil && $0.dayEnd == nil })
        #expect(entries[2].title == "Round one page" && entries[2].kind == "web" && entries[2].relativePath == "items/\(SchemaEightTests.pageKey)")
        #expect(try store.playlistNames(holding: "2900000012") == ["By hand", "From collection", "Timer shuffle"])

        // The rest of the library as before.
        let page = try store.settings(key: SchemaEightTests.pageKey)
        #expect(page.volume == 0.4 && page.muted == false && page.networkAllowed && page.properties == ["speed": .number(7)])
        #expect(page.options == PlaybackOptions(rate: 0.5, scaling: "fit", background: "0.1 0.2 0.3", flip: true, fps: 24))
        #expect(try store.settings(key: "2900000011").engine == "wm")
        #expect(try store.presets(itemKey: SchemaEightTests.pageKey).map(\.name) == ["Тихо"])
        #expect(try Set(store.favourites().map(\.key)) == ["2900000011", "2900000017"])
        #expect(try store.items(inCollection: "Ночь").map(\.key) == ["2900000013", "2900000012", SchemaEightTests.pageKey])
        #expect(try store.downloads().map(\.workshopID) == ["2900000019"] && store.subscription(workshopID: "2900000019")?.state == .pendingSubscribe)
        #expect(try store.workshopFilterInfo() == WorkshopFilterDefaults.json && store.search(ItemQuery()).count == 10)

        // The step writes the four defaults.
        #expect(try store.installedFilter() == InstalledFilter() && store.installedFilterInfo() == InstalledFilter.defaultJSON)
        #expect(try store.tileSize() == .medium && store.resultsPerPage() == 100 && store.defaultOptions().isEmpty)
        #expect(try store.locked { try store.meta("browser.viewiconsize") } == "medium")
        #expect(try store.locked { try store.meta("browser.resultsperpage") } == "100")
        #expect(try store.locked { try store.meta("defaults.options") } == "{}")
        #expect(try store.locked { try store.meta("browser.filterinfo.installed") } == InstalledFilter.defaultJSON)

        // What schema 8 is for works on the migrated rows at once: a repeat, a display's playlist
        // with the name of a saved one, a day marker.
        let repeated = try store.addToPlaylist(.saved("By hand"), keys: ["2900000012"], allowRepeats: true)
        #expect(repeated.added.count == 1 && repeated.added[0].entryID > 14)
        #expect(try store.keys(inPlaylist: "By hand") == ["2900000012", "2900000012"])
        let strip = try store.loadPlaylist(name: "Вечер", intoDisplay: "37D8832A-2D66-02CA-B9F7-8F30A301B230")
        #expect(strip.playlist?.name == "Вечер" && strip.playlist?.kind == .display && strip.entries.map(\.itemKey) == entries.map(\.itemKey))
        #expect(try store.playlists().count == 5 && store.displayPlaylists().count == 1)

        // Opening it again changes nothing.
        let again = try makeStore(scratch)
        #expect(again.schemaVersion == Schema.currentVersion)
        #expect(try again.keys(inPlaylist: "Timer shuffle").count == 6 && again.displayPlaylists().count == 1)
    }

    @Test func theStepRunsWithForeignKeysOnAndCascadesStillWork() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        _ = try libraryOfRoundOne(scratch)
        let store = try makeStore(scratch)
        // The store opens with foreign keys on; the copy of the items survived dropping the old
        // parent table, and a deleted playlist still takes its entries with it.
        #expect(try store.locked { try store.database.scalarInt("PRAGMA foreign_keys") } == 1)
        #expect(try store.locked { try store.database.query("PRAGMA foreign_key_check").isEmpty })
        #expect(try store.locked { try store.database.run("DELETE FROM playlists WHERE id = 2") } == 1)
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM playlist_items WHERE playlist_id = 2") } == 0)
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM playlist_items") } == 8)
        // The foreign key of the new table names the new parent, not the dropped one.
        let sql = try #require(try store.locked { try store.database.query("SELECT sql FROM sqlite_master WHERE name = 'playlist_items'").first?.string("sql") })
        #expect(sql.contains("REFERENCES playlists(id) ON DELETE CASCADE") && !sql.contains("_v7"))
    }

    @Test func anItemRowWithoutAPlaylistDoesNotStopTheStep() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOfRoundOne(scratch)
        do {
            // Only a hand edit with foreign keys off can leave such a row (they are off in a plain connection).
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try old.run("INSERT INTO playlist_items(playlist_id, item_key, position, added_at) VALUES(99, '2900000011', 1, 1)")
            #expect(try old.scalarInt("SELECT COUNT(*) FROM playlist_items") == 15)
        }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion)
        #expect(try store.locked { try store.database.scalarInt("SELECT COUNT(*) FROM playlist_items") } == 14)
        #expect(try store.locked { try store.database.query("PRAGMA foreign_key_check").isEmpty })
        #expect(try store.playlists().map(\.itemCount).reduce(0, +) == 14)
    }

    @Test func aNewLibraryHasTheDefaultsOfSchemaEight() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion)
        #expect(try store.playlists().isEmpty && store.displayPlaylists().isEmpty)
        #expect(try store.installedFilter() == InstalledFilter() && store.tileSize() == .medium && store.resultsPerPage() == 100)
        #expect(try store.defaultOptions() == DefaultOptions())
        // Two saved playlists cannot share a name, also below the Swift check; two displays cannot
        // share a playlist row; a display's playlist may carry a saved name.
        try store.createPlaylist(name: "One")
        #expect(libraryError { try store.locked { _ = try store.database.run("INSERT INTO playlists(name, kind, created_at, updated_at) VALUES('ONE', 'saved', 1, 1)") } }?.kind == "database")
        #expect(try store.locked { try store.database.run("INSERT INTO playlists(name, kind, display_uuid, created_at, updated_at) VALUES('One', 'display', 'D1', 1, 1)") } == 1)
        #expect(libraryError { try store.locked { _ = try store.database.run("INSERT INTO playlists(name, kind, display_uuid, created_at, updated_at) VALUES('', 'display', 'D1', 1, 1)") } }?.kind == "database")
    }

    @Test func aDatabaseOfASchemaNewerThanEightIsRefused() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOfRoundOne(scratch)
        do {
            let database = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try database.exec("PRAGMA user_version = \(Schema.currentVersion + 1)")
        }
        #expect(libraryError { _ = try makeStore(scratch) } == .schemaTooNew(found: Schema.currentVersion + 1, supported: Schema.currentVersion))
    }
}

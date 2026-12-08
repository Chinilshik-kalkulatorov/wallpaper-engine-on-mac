import Foundation
import Testing
@testable import LibraryKit

// Schema 7 (increment 11, round 1, as amended on 2026-12-02): the Workshop page columns, the
// manifest of a copy, `downloads`, `subscriptions` and the two `meta` values of the Workshop tab.

/// A library database exactly as the committed code of 0.10.0 wrote it (schema 6): made on
/// 2026-12-02 with that code's `driftglass-library`, built from `git archive HEAD` of
/// Packages/LibraryKit and Packages/WEKit (commit 0f543e5, where only documents differ from the
/// tag of 0.10.0) in a scratch folder: four invented web items imported (one local with a
/// property, three keyed by invented Workshop ids), `settings set` with a level, options, a
/// property and the network switch, a scene engine, a favourite, a collection, a playlist with
/// daily times, a history entry, a wanted list of kind subscriptions (three ids, two of them
/// without files) and one of kind favourites, one item removed (its row stays) and one removed
/// with `--forget`; one `workshop_metadata` row and one preset were added with sqlite3 in that
/// version's table layout (the command line fetches metadata only from the network and has no
/// preset command). Dumped with `sqlite3 .dump`; the scratch paths of the sources were replaced by
/// /private/tmp/dg-0100-sources, the dump's comment line was dropped, `PRAGMA user_version=6`
/// (which `.dump` leaves out) was appended, and the full-text table, which `.dump` writes through
/// `writable_schema` (refused by the defensive mode of the system's SQLite), is made with its own
/// `CREATE VIRTUAL TABLE` of schema step 3 and filled with the same rows.
let databaseOf0100 = #"""
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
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
);
INSERT INTO items VALUES('local-d4e95012-5a99-4d45-a942-b7f45e2e5673','local',NULL,'web','Old page','','[]',NULL,'index.html',NULL,NULL,'items/local-d4e95012-5a99-4d45-a942-b7f45e2e5673',1,178,2,'sha256:52aa0965cba05f26910a84c1a6b130d8924f262f7571c64a228511f74e4d52d2','/private/tmp/dg-0100-sources/page','ee2a3fb362dccd389339b0b6c5da9c618fa89de7870b12cd09eef8e8ceb8919d','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796171921,1796171921,1796171921);
INSERT INTO items VALUES('2900000001','workshop','2900000001','web','Old workshop page','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000001',1,168,2,'sha256:0a91b106d7b5942534404f96b8b71d92e09e8c6644cf0cb527ae6b8d46a04d33','/private/tmp/dg-0100-sources/2900000001','cde25f62bd1d52d5ac491eb3d520abc18f4bd1f72d9884d8088e3e6a173efd68','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":0,"supportsAudioProcessing":false}','[]',1796171921,1796171921,1796171921);
INSERT INTO items VALUES('2900000002','workshop','2900000002','web','Removed later','','["Abstract"]','Everyone','index.html',NULL,NULL,'items/2900000002',0,0,0,NULL,'/private/tmp/dg-0100-sources/2900000002','5e3f0b52cb48bc4f66392208663c89f30c3a224463984799acddeb30c320a90e','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":0,"supportsAudioProcessing":false}','[]',1796171921,1796171921,1796171921);
INSERT INTO items VALUES('2900000003','workshop','2900000003','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796171921,NULL,1796171921);
INSERT INTO items VALUES('2900000004','workshop','2900000004','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796171921,NULL,1796171921);
CREATE TABLE item_tags (
    item_key TEXT NOT NULL,
    tag TEXT NOT NULL COLLATE NOCASE,
    PRIMARY KEY (item_key, tag)
) WITHOUT ROWID;
INSERT INTO item_tags VALUES('2900000002','Abstract');
INSERT INTO item_tags VALUES('2900000001','Music');
CREATE TABLE files (
    owner TEXT NOT NULL,
    path TEXT NOT NULL,
    size INTEGER NOT NULL,
    sha256 TEXT,
    PRIMARY KEY (owner, path)
) WITHOUT ROWID;
INSERT INTO files VALUES('2900000001','index.html',36,'561d3809e7a9f738ec6c887ab3cac55211e3d62ab94b62442943e2ab7c2355a8');
INSERT INTO files VALUES('2900000001','project.json',132,'d4be0ce913fb3c44f66e786936b4a5733234c8bb0c46a6a47233f9fcd87dd919');
INSERT INTO files VALUES('local-d4e95012-5a99-4d45-a942-b7f45e2e5673','index.html',30,'a1f0eb6762d375526107401ee1ea4f6e7fb58fde657037329d4df2a532f0153b');
INSERT INTO files VALUES('local-d4e95012-5a99-4d45-a942-b7f45e2e5673','project.json',148,'d12c5c49c398ea90affe7e8a411edacbd3148736f87acc095c183d96c5294920');
CREATE TABLE favourites (
    item_key TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL
) WITHOUT ROWID;
INSERT INTO favourites VALUES('2900000001',1,1796171921);
INSERT INTO favourites VALUES('2900000003',2,1796171921);
CREATE TABLE collections (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    workshop_collection_id TEXT,
    created_at INTEGER NOT NULL
);
INSERT INTO collections VALUES(1,'Ночь',NULL,1796171921);
CREATE TABLE collection_items (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (collection_id, item_key)
) WITHOUT ROWID;
INSERT INTO collection_items VALUES(1,'2900000001',2,1796171921);
INSERT INTO collection_items VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673',1,1796171921);
CREATE TABLE history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_key TEXT NOT NULL,
    applied_at INTEGER NOT NULL,
    display TEXT
);
INSERT INTO history VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673',1796171921,'1');
CREATE TABLE item_settings (
    item_key TEXT PRIMARY KEY,
    properties TEXT NOT NULL DEFAULT '{}',
    volume REAL,
    network_allowed INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
, muted INTEGER, options TEXT NOT NULL DEFAULT '{}', engine TEXT) WITHOUT ROWID;
INSERT INTO item_settings VALUES('2900000001','{}',NULL,0,1796171921,1,'{}','wm');
INSERT INTO item_settings VALUES('local-d4e95012-5a99-4d45-a942-b7f45e2e5673','{"speed":7}',0.4000000000000000222,1,1796171921,0,'{"background":"0.1 0.2 0.3","flip":true,"fps":24,"rate":0.5,"scaling":"fit"}',NULL);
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
, creator TEXT) WITHOUT ROWID;
INSERT INTO workshop_metadata VALUES('2900000001',1,'Old workshop page',NULL,145,NULL,NULL,1700000000,1710000000,NULL,0,'["Music","Web","Everyone"]','web','Everyone',431960,431960,12,3,40,1795875000,'76561197960287930');
CREATE TABLE wanted_lists (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    kind TEXT NOT NULL,
    source TEXT,
    declared_total INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
INSERT INTO wanted_lists VALUES(1,'subs','subscriptions','1 text file',NULL,1796171921,1796171921);
INSERT INTO wanted_lists VALUES(2,'favs','favourites','1 text file',NULL,1796171921,1796171921);
CREATE TABLE wanted_items (
    list_id INTEGER NOT NULL REFERENCES wanted_lists(id) ON DELETE CASCADE,
    workshop_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    title TEXT,
    PRIMARY KEY (list_id, workshop_id)
) WITHOUT ROWID;
INSERT INTO wanted_items VALUES(1,'2900000001',1,NULL);
INSERT INTO wanted_items VALUES(1,'2900000003',2,NULL);
INSERT INTO wanted_items VALUES(1,'2900000004',3,NULL);
INSERT INTO wanted_items VALUES(2,'2900000003',1,NULL);
CREATE VIRTUAL TABLE items_fts USING fts5(
    key UNINDEXED, title, description, tags,
    tokenize = 'unicode61 remove_diacritics 2'
);
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673','Old page','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(2,'2900000001','Old workshop page','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(3,'2900000002','Removed later','','Abstract');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(5,'2900000003','','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(6,'2900000004','','','');
CREATE TABLE search_rows (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
INSERT INTO search_rows VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673');
INSERT INTO search_rows VALUES(2,'2900000001');
INSERT INTO search_rows VALUES(3,'2900000002');
INSERT INTO search_rows VALUES(5,'2900000003');
INSERT INTO search_rows VALUES(6,'2900000004');
CREATE TABLE forgotten (
    workshop_id TEXT PRIMARY KEY,
    source_digest TEXT,
    forgotten_at INTEGER NOT NULL
) WITHOUT ROWID;
INSERT INTO forgotten VALUES('2900000005','1d6838837eb1bcf939f803425147aebba4a07d71bf1ae3e6018669d28f6d077c',1796171921);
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
INSERT INTO playlists VALUES(1,'Вечер','sequence','daily',1800,'["08:00","20:30"]','fade',1.0,1796171921,1796171921);
CREATE TABLE playlist_items (
    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (playlist_id, item_key)
) WITHOUT ROWID;
INSERT INTO playlist_items VALUES(1,'2900000001',1,1796171921);
INSERT INTO playlist_items VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673',2,1796171921);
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
INSERT INTO presets VALUES(1,'local-d4e95012-5a99-4d45-a942-b7f45e2e5673','Тихо','{"speed":1}',0.2000000000000000111,'{"rate":0.1}',1795875030,1795875030);
INSERT INTO sqlite_sequence VALUES('history',1);
CREATE INDEX items_workshop_id ON items(workshop_id);
CREATE INDEX items_kind ON items(kind);
CREATE INDEX item_tags_tag ON item_tags(tag);
CREATE INDEX history_applied_at ON history(applied_at);
CREATE INDEX wanted_items_workshop_id ON wanted_items(workshop_id);
CREATE INDEX playlist_items_item_key ON playlist_items(item_key);
CREATE INDEX presets_item_key ON presets(item_key);
COMMIT;
PRAGMA user_version=6;
"""#

@Suite struct SchemaSevenTests {
    static let pageKey = "local-d4e95012-5a99-4d45-a942-b7f45e2e5673"

    func libraryOf0100(_ scratch: Scratch) throws -> URL {
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
        try old.exec(databaseOf0100)
        #expect(try Schema.version(of: old) == 6)
        return root
    }

    /// The number of rows of every table a schema-6 database has.
    func counts(_ database: SQLiteDatabase) throws -> [String: Int64] {
        var counts: [String: Int64] = [:]
        for table in ["meta", "items", "item_tags", "files", "favourites", "collections", "collection_items", "history", "item_settings",
                      "workshop_metadata", "wanted_lists", "wanted_items", "items_fts", "search_rows", "forgotten", "playlists", "playlist_items", "presets"] {
            counts[table] = try database.scalarInt("SELECT COUNT(*) FROM \(table)") ?? -1
        }
        return counts
    }

    @Test func aDatabaseMadeByTheCommitted0100CodeOpensAndLosesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOf0100(scratch)
        let before: [String: Int64]
        let rowsBefore: [String]
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            before = try counts(old)
            rowsBefore = try old.query("SELECT key || '|' || title || '|' || files_present || '|' || COALESCE(source_digest, '') AS line FROM items ORDER BY key").compactMap { $0.string("line") }
        }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion && Schema.currentVersion == 9)

        // Every table of before has the rows of before; `meta` gained exactly the two new values
        // of schema 7 and the four of schema 8.
        var after = try store.locked { try counts(store.database) }
        #expect(after["meta"] == (before["meta"] ?? 0) + 6 + 4)  // steps 8 and 9 (three seeded values and wizard.shown)
        after["meta"] = before["meta"]
        #expect(after == before)
        let rowsAfter = try store.locked { try store.database.query("SELECT key || '|' || title || '|' || files_present || '|' || COALESCE(source_digest, '') AS line FROM items ORDER BY key").compactMap { $0.string("line") } }
        #expect(rowsAfter == rowsBefore)

        // What the owner made is read back through the store as before.
        let page = try store.settings(key: SchemaSevenTests.pageKey)
        #expect(page.volume == 0.4 && page.muted == false && page.networkAllowed && page.properties == ["speed": .number(7)])
        #expect(page.options == PlaybackOptions(rate: 0.5, scaling: "fit", background: "0.1 0.2 0.3", flip: true, fps: 24))
        let workshop = try store.settings(key: "2900000001")
        #expect(workshop.engine == "wm" && workshop.muted == true)
        #expect(try Set(store.favourites().map(\.key)) == ["2900000001", "2900000003"])
        #expect(try store.items(inCollection: "Ночь").map(\.key) == [SchemaSevenTests.pageKey, "2900000001"])
        let evening = try store.requirePlaylist(name: "вечер")
        #expect(evening.settings.mode == .daily && evening.settings.times == ["08:00", "20:30"] && evening.itemCount == 2)
        #expect(try store.history().map(\.itemKey) == [SchemaSevenTests.pageKey])
        #expect(try store.presets(itemKey: SchemaSevenTests.pageKey).map(\.name) == ["Тихо"])
        #expect(try store.wantedLists().map(\.name) == ["favs", "subs"])
        #expect(try store.wantedItems(list: "subs").map(\.workshopID) == ["2900000001", "2900000003", "2900000004"])
        let metadata = try #require(try store.metadata(workshopID: "2900000001"))
        #expect(metadata.timeUpdated == 1_710_000_000 && metadata.creator == "76561197960287930" && metadata.subscriptions == 12)
        #expect(metadata.hcontentFile == nil && metadata.starRating == nil && metadata.totalVotes == nil && metadata.numComments == nil)
        #expect(metadata.numChildren == nil && metadata.authorName == nil && metadata.shortDescription == nil)
        let removed = try #require(try store.item(key: "2900000002"))
        #expect(!removed.filesPresent && removed.sourceDigest != nil && removed.installedManifest == nil)
        #expect(try store.item(key: "2900000001")?.installedManifest == nil)
        #expect(try store.search(ItemQuery()).count == 5)

        // The step seeds the subscriptions from the wanted list of kind subscriptions (not from
        // the favourites list), makes an empty `downloads` and writes the two defaults.
        let subscriptions = try store.subscriptions()
        #expect(subscriptions.map(\.workshopID) == ["2900000001", "2900000003", "2900000004"])
        #expect(subscriptions.allSatisfy { $0.state == .subscribed && $0.source == .wanted && $0.timeSubscribed == nil && $0.lastSeen != nil })
        #expect(subscriptions.map(\.filesPresent) == [true, false, false])
        #expect(try store.downloads().isEmpty)
        #expect(try store.workshopFilterInfo() == WorkshopFilterDefaults.json)
        #expect(try store.ageGateConfirmed() == false)

        // The new columns and tables are usable at once.
        var record = WorkshopFileDetails(workshopID: "2900000001", result: 1, fetchedAt: 9)
        record.hcontentFile = "7000000000000000001"
        record.starRating = 4.5
        record.totalVotes = 321
        record.numComments = 7
        record.numChildren = 2
        record.authorName = "An author"
        record.shortDescription = "Short"
        try store.saveMetadata([record])
        let saved = try #require(try store.metadata(workshopID: "2900000001"))
        #expect(saved.hcontentFile == "7000000000000000001" && saved.starRating == 4.5 && saved.totalVotes == 321 && saved.numComments == 7)
        #expect(saved.numChildren == 2 && saved.authorName == "An author" && saved.shortDescription == "Short" && saved.timeUpdated == 1_710_000_000)
        // A later record without them keeps them.
        try store.saveMetadata([WorkshopFileDetails(workshopID: "2900000001", result: 1, fetchedAt: 10)])
        #expect(try store.metadata(workshopID: "2900000001")?.authorName == "An author")
        let job = try store.requestSubscribe(workshopID: "2900000009", applyDisplay: "1")
        #expect(job.state == .pendingSubscribe && job.origin == .client && job.applyDisplay == "1")

        // Opening it again changes nothing.
        let again = try makeStore(scratch)
        #expect(again.schemaVersion == Schema.currentVersion)
        #expect(try again.subscriptions().count == 4 && again.downloads().count == 1)
    }

    @Test func theDefaultFilterStateIsWallpaperEnginesOwn() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(WorkshopFilterDefaults.json.utf8)) as? [String: Any])
        #expect(object["sort"] as? String == "trend_year" && object["filterTitle"] as? Bool == true && object["descending"] as? Bool == false)
        #expect(object["ratingtags"] as? [String: Bool] == ["Everyone": true, "Questionable": false, "Mature": false])
        #expect(object["typetags"] as? [String: Bool] == ["Scene": true, "Video": true, "Web": true, "Application": false])
        #expect(object["categorytags"] as? [String: Bool] == ["Wallpaper": true, "Preset": true])
        let genres = try #require(object["tags"] as? [String: Bool])
        #expect(genres.count == 25 && genres["Unspecified"] == false && genres.filter { !$0.value }.count == 1)
        let resolutions = try #require(object["resolutiontags"] as? [String: Bool])
        #expect(resolutions.count == 25 && resolutions.values.allSatisfy { $0 })
        #expect(!WorkshopFilterDefaults.json.contains("'"))

        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.workshopFilterInfo() == WorkshopFilterDefaults.json)
        try store.setWorkshopFilterInfo("{\"sort\":\"top_rated\"}")
        #expect(try store.workshopFilterInfo() == "{\"sort\":\"top_rated\"}")
        #expect(libraryError { try store.setWorkshopFilterInfo("[1]") }?.kind == "invalid")
        try store.setAgeGateConfirmed(true)
        #expect(try store.ageGateConfirmed())
    }

    @Test func aDatabaseOfASchemaNewerThanTheCurrentOneIsRefused() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOf0100(scratch)
        do {
            let database = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try database.exec("PRAGMA user_version = \(Schema.currentVersion + 1)")
        }
        #expect(libraryError { _ = try makeStore(scratch) } == .schemaTooNew(found: Schema.currentVersion + 1, supported: Schema.currentVersion))
    }
}

import Foundation
import Testing
@testable import LibraryKit

// Schema 6 (increment 6): presets, the author of a Workshop file, the playback options of
// Wallpaper Engine, «Применить ко всем обоям», and the order by date updated.

/// A library database exactly as the committed code of 0.5.0 (tag increment-5, commit 481ddd0)
/// wrote it: made on 2026-11-28 with that tag's `driftglass-library` (built from `git archive
/// refs/tags/increment-5` in a scratch folder): two web items imported, `settings set` with every
/// option of increment 4 and a property, a scene engine, a favourite, a collection, a playlist
/// with daily times, a history entry; one `workshop_metadata` row was added with sqlite3 in that
/// version's table layout (the CLI fetches metadata only from the network). Dumped with
/// `sqlite3 .dump`; the scratch paths of the sources were replaced by /private/tmp/dg-050-sources,
/// the dump's comment line was dropped, `PRAGMA user_version=5` (which `.dump` leaves out) was
/// appended, and the full-text table, which `.dump` writes through `writable_schema` (refused by
/// the defensive mode of the system's SQLite), is made with its own `CREATE VIRTUAL TABLE` of
/// schema step 3 and filled with the same two rows.
let databaseOf050 = #"""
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
INSERT INTO items VALUES('local-95b603e4-7acd-48b8-98ac-b7065abd320d','local',NULL,'web','Old page','','[]',NULL,'index.html',NULL,NULL,'items/local-95b603e4-7acd-48b8-98ac-b7065abd320d',1,175,2,'sha256:354daae54a9ec007fbddf7c91b7726ade397066d773eb263ebedce491a48600e','/private/tmp/dg-050-sources/page','c12c190c1b489a4f682b809a1c76f52f7371a52e67fc5fe5eb9ff55c5424479e','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1795875010,1795875010,1795875010);
INSERT INTO items VALUES('2900000001','workshop','2900000001','web','Old workshop page','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000001',1,145,2,'sha256:3773ce5d598d5020d0acafa5a6bb171a238494a5875fb3dea6ec6278f511ef6c','/private/tmp/dg-050-sources/2900000001','00f127aa4da7d147423c19828e4c75abe7e357a386d9d8cbf3364defafdc563d','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":0,"supportsAudioProcessing":false}','[]',1795875010,1795875010,1795875010);
CREATE TABLE item_tags (
    item_key TEXT NOT NULL,
    tag TEXT NOT NULL COLLATE NOCASE,
    PRIMARY KEY (item_key, tag)
) WITHOUT ROWID;
INSERT INTO item_tags VALUES('2900000001','Music');
CREATE TABLE files (
    owner TEXT NOT NULL,
    path TEXT NOT NULL,
    size INTEGER NOT NULL,
    sha256 TEXT,
    PRIMARY KEY (owner, path)
) WITHOUT ROWID;
INSERT INTO files VALUES('2900000001','index.html',13,'b633a587c652d02386c4f16f8c6f6aab7352d97f16367c3c40576214372dd628');
INSERT INTO files VALUES('2900000001','project.json',132,'f695bcb66db74827195f0e85c4fa98805a200944fb6cc62dfc08379695fe2244');
INSERT INTO files VALUES('local-95b603e4-7acd-48b8-98ac-b7065abd320d','index.html',27,'791304d84e29706f6e2155356ea674948609fe00c3a7954e21f06baf07a741f5');
INSERT INTO files VALUES('local-95b603e4-7acd-48b8-98ac-b7065abd320d','project.json',148,'36879fac87e4b19c41bd0d0abf55ddc90803f30d8792949bfbbb35ac7a34702f');
CREATE TABLE favourites (
    item_key TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL
) WITHOUT ROWID;
INSERT INTO favourites VALUES('2900000001',1,1795875021);
CREATE TABLE collections (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    workshop_collection_id TEXT,
    created_at INTEGER NOT NULL
);
INSERT INTO collections VALUES(1,'Ночь',NULL,1795875021);
CREATE TABLE collection_items (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (collection_id, item_key)
) WITHOUT ROWID;
INSERT INTO collection_items VALUES(1,'2900000001',2,1795875021);
INSERT INTO collection_items VALUES(1,'local-95b603e4-7acd-48b8-98ac-b7065abd320d',1,1795875021);
CREATE TABLE history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_key TEXT NOT NULL,
    applied_at INTEGER NOT NULL,
    display TEXT
);
INSERT INTO history VALUES(1,'local-95b603e4-7acd-48b8-98ac-b7065abd320d',1795875021,'1');
CREATE TABLE item_settings (
    item_key TEXT PRIMARY KEY,
    properties TEXT NOT NULL DEFAULT '{}',
    volume REAL,
    network_allowed INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
, muted INTEGER, options TEXT NOT NULL DEFAULT '{}', engine TEXT) WITHOUT ROWID;
INSERT INTO item_settings VALUES('2900000001','{}',NULL,0,1795875021,1,'{}','wm');
INSERT INTO item_settings VALUES('local-95b603e4-7acd-48b8-98ac-b7065abd320d','{"speed":7}',0.4000000000000000222,1,1795875021,0,'{"background":"0.1 0.2 0.3","flip":true,"fps":24,"rate":0.5,"scaling":"fit"}',NULL);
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
) WITHOUT ROWID;
INSERT INTO workshop_metadata VALUES('2900000001',1,'Old workshop page',NULL,145,NULL,NULL,1700000000,1710000000,NULL,0,'["Music","Web","Everyone"]','web','Everyone',431960,431960,NULL,NULL,NULL,1795875000);
CREATE TABLE wanted_lists (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    kind TEXT NOT NULL,
    source TEXT,
    declared_total INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE TABLE wanted_items (
    list_id INTEGER NOT NULL REFERENCES wanted_lists(id) ON DELETE CASCADE,
    workshop_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    title TEXT,
    PRIMARY KEY (list_id, workshop_id)
) WITHOUT ROWID;
CREATE VIRTUAL TABLE items_fts USING fts5(
    key UNINDEXED, title, description, tags,
    tokenize = 'unicode61 remove_diacritics 2'
);
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(1,'local-95b603e4-7acd-48b8-98ac-b7065abd320d','Old page','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(2,'2900000001','Old workshop page','','Music');
CREATE TABLE search_rows (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
INSERT INTO search_rows VALUES(1,'local-95b603e4-7acd-48b8-98ac-b7065abd320d');
INSERT INTO search_rows VALUES(2,'2900000001');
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
INSERT INTO playlists VALUES(1,'Вечер','sequence','daily',1800,'["08:00","20:30"]','fade',1.0,1795875021,1795875021);
CREATE TABLE playlist_items (
    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (playlist_id, item_key)
) WITHOUT ROWID;
INSERT INTO playlist_items VALUES(1,'2900000001',1,1795875021);
INSERT INTO playlist_items VALUES(1,'local-95b603e4-7acd-48b8-98ac-b7065abd320d',2,1795875021);
INSERT INTO sqlite_sequence VALUES('history',1);
CREATE INDEX items_workshop_id ON items(workshop_id);
CREATE INDEX items_kind ON items(kind);
CREATE INDEX item_tags_tag ON item_tags(tag);
CREATE INDEX history_applied_at ON history(applied_at);
CREATE INDEX wanted_items_workshop_id ON wanted_items(workshop_id);
CREATE INDEX playlist_items_item_key ON playlist_items(item_key);
COMMIT;
PRAGMA user_version=5;
"""#

@Suite struct SchemaSixTests {
    static let pageKey = "local-95b603e4-7acd-48b8-98ac-b7065abd320d"

    func libraryOf050(_ scratch: Scratch) throws -> URL {
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
        try old.exec(databaseOf050)
        #expect(try Schema.version(of: old) == 5)
        return root
    }

    @Test func aDatabaseMadeByTheCommitted050CodeOpensAndLosesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        _ = try libraryOf050(scratch)
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == Schema.currentVersion && Schema.currentVersion == 9)
        let page = try store.settings(key: SchemaSixTests.pageKey)
        #expect(page.volume == 0.4 && page.muted == false && page.networkAllowed && page.properties == ["speed": .number(7)])
        #expect(page.options == PlaybackOptions(rate: 0.5, scaling: "fit", background: "0.1 0.2 0.3", flip: true, fps: 24))
        let workshop = try store.settings(key: "2900000001")
        #expect(workshop.engine == "wm" && workshop.muted == true && workshop.options.isEmpty)
        #expect(try store.favourites().map(\.key) == ["2900000001"])
        #expect(try store.items(inCollection: "Ночь").map(\.key) == [SchemaSixTests.pageKey, "2900000001"])
        let evening = try store.requirePlaylist(name: "вечер")
        #expect(evening.settings.mode == .daily && evening.settings.times == ["08:00", "20:30"] && evening.itemCount == 2)
        #expect(try store.history().map(\.itemKey) == [SchemaSixTests.pageKey])
        let metadata = try #require(try store.metadata(workshopID: "2900000001"))
        #expect(metadata.timeUpdated == 1_710_000_000 && metadata.creator == nil && metadata.contentRating == "Everyone")
        #expect(try store.search(ItemQuery()).count == 2)
        #expect(try store.presets(itemKey: SchemaSixTests.pageKey).isEmpty)
        // The new tables and columns are usable at once.
        try store.savePreset(itemKey: SchemaSixTests.pageKey, name: "Тихо", properties: ["speed": .number(1)], volume: 0.2, options: PlaybackOptions(rate: 0.1))
        var record = WorkshopFileDetails(workshopID: "2900000001", result: 1, fetchedAt: 9)
        record.creator = "76561197960287930"
        try store.saveMetadata([record])
        #expect(try store.metadata(workshopID: "2900000001")?.creator == "76561197960287930")
        #expect(try store.metadata(workshopID: "2900000001")?.timeUpdated == 1_710_000_000)
        // Opening it again changes nothing.
        let again = try makeStore(scratch)
        #expect(try again.schemaVersion == Schema.currentVersion && again.presets(itemKey: SchemaSixTests.pageKey).map(\.name) == ["Тихо"])
    }

    @Test func aDatabaseOfASchemaNewerThanThisCodeIsRefused() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOf050(scratch)
        do {
            let database = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try database.exec("PRAGMA user_version = \(Schema.currentVersion + 1)")
        }
        #expect(libraryError { _ = try makeStore(scratch) } == .schemaTooNew(found: Schema.currentVersion + 1, supported: Schema.currentVersion))
    }

    @Test func presetsAreSavedReplacedByNameListedAndDeleted() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeWebItem(at: scratch.sub("src/page")))
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/clip")))
        let keys = try store.search(ItemQuery()).map(\.key)
        var pages = ItemQuery()
        pages.kinds = ["web"]
        let page = try #require(try store.search(pages).first?.key)
        let options = PlaybackOptions(rate: 1.5, scaling: "fit", flip: true, color: true, brightness: 70, contrast: 40, saturation: 0, hue: 100,
                                      filter: "lutx32_daisy", filterStrength: 35, parallax: false)
        let first = try store.savePreset(itemKey: page, name: "  Вечер ", properties: ["schemecolor": .string("1 0 0"), "on": .bool(true)], volume: 0.3, options: options)
        #expect(!first.replaced && first.preset.name == "Вечер")
        #expect(try store.presets(itemKey: page) == [first.preset])
        // The same name in another case replaces it, for this wallpaper only.
        let second = try store.savePreset(itemKey: page, name: "ВЕЧЕР", properties: [:], volume: nil, options: PlaybackOptions(rate: 2))
        #expect(second.replaced && second.preset.id == first.preset.id && second.preset.name == "ВЕЧЕР")
        let other = try #require(keys.first { $0 != page })
        try store.savePreset(itemKey: other, name: "вечер", properties: [:], volume: nil, options: PlaybackOptions())
        #expect(try store.presets(itemKey: page).count == 1 && store.presets(itemKey: other).count == 1)
        #expect(try store.preset(itemKey: page, name: "вечер")?.options == PlaybackOptions(rate: 2))
        try store.savePreset(itemKey: page, name: "Утро", properties: ["speed": .number(3)], volume: 1, options: options)
        #expect(try store.presets(itemKey: page).count == 2)
        try store.deletePreset(itemKey: page, name: "утро")
        #expect(try store.presets(itemKey: page).map(\.name) == ["ВЕЧЕР"])
        #expect(libraryError { try store.deletePreset(itemKey: page, name: "утро") }?.kind == "notFound")

        // What a preset may hold.
        func refused(_ properties: [String: PropertyValue] = [:], volume: Double? = nil, options: PlaybackOptions = PlaybackOptions(), name: String = "x",
                     key: String? = nil) -> Bool {
            libraryError { try store.savePreset(itemKey: key ?? page, name: name, properties: properties, volume: volume, options: options) }?.kind == "invalid"
        }
        #expect(refused(volume: 1.5) && refused(["": .bool(true)]) && refused(["n": .number(.infinity)]))
        #expect(refused(["t": .string(String(repeating: "a", count: Preset.maximumTextBytes + 1))]))
        #expect(refused(Dictionary(uniqueKeysWithValues: (0...Preset.maximumProperties).map { ("p\($0)", PropertyValue.bool(true)) })))
        #expect(refused(options: PlaybackOptions(brightness: 101)) && refused(options: PlaybackOptions(filter: "../x")) && refused(options: PlaybackOptions(rate: 0.05)))
        #expect(refused(name: "   ") && refused(name: String(repeating: "я", count: 101)))
        #expect(libraryError { try store.savePreset(itemKey: "nope", name: "x", properties: [:], volume: nil, options: PlaybackOptions()) }?.kind == "notFound")

        // A record that is dropped takes its presets with it.
        try store.remove(key: page, forget: true)
        #expect(try store.presets(itemKey: page).isEmpty && store.presets(itemKey: other).count == 1)
    }

    @Test func theNewOptionsRoundTripAndAreChecked() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1")))
        let options = PlaybackOptions(rate: 0.1, color: true, brightness: 0, contrast: 100, saturation: 50, hue: 25, filter: "", filterStrength: 0, parallax: true)
        try store.saveSettings(ItemSettings(itemKey: "1", options: options))
        #expect(try store.settings(key: "1").options == options)
        try store.saveSettings(ItemSettings(itemKey: "1", options: PlaybackOptions(filter: "80s_post-apocalyptic_action")))
        #expect(try store.settings(key: "1").options.filter == "80s_post-apocalyptic_action")
        #expect(try store.keysWithSettings() == ["1"])
        for bad in [PlaybackOptions(hue: -1), PlaybackOptions(saturation: .nan), PlaybackOptions(filterStrength: 100.5), PlaybackOptions(filter: "a/b"),
                    PlaybackOptions(filter: String(repeating: "a", count: 65)), PlaybackOptions(filter: ".."), PlaybackOptions(rate: 4.01)] {
            #expect(libraryError { try store.saveSettings(ItemSettings(itemKey: "1", options: bad)) }?.kind == "invalid", "\(bad)")
        }
        // A row of before (only the increment 4 names) reads with the new names at their defaults.
        try store.saveSettings(ItemSettings(itemKey: "1", options: PlaybackOptions(rate: 2, fps: 60)))
        #expect(try store.settings(key: "1").options == PlaybackOptions(rate: 2, fps: 60))
    }

    @Test func applyingToAllCopiesExactlyTheSharedOptionsToEveryWallpaper() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        for number in 1...3 { try store.importItem(from: makeVideoItem(at: scratch.sub("src/\(number)"))) }
        try store.saveSettings(ItemSettings(itemKey: "2", properties: ["speed": .number(9)], volume: 0.3, muted: false,
                                            options: PlaybackOptions(rate: 3, background: "1 0 0", fps: 24, brightness: 10, filter: "old"), engine: "wm"))
        let source = PlaybackOptions(rate: 0.5, scaling: "fit", background: "0 0 1", flip: true, fps: 60, color: true, brightness: 80, hue: 30,
                                     filter: "lutx32_daisy", filterStrength: 40, parallax: false)
        #expect(try store.applyOptionsToAll(source) == 3)
        for key in ["1", "3"] {
            #expect(try store.settings(key: key).options == PlaybackOptions(rate: 0.5, scaling: "fit", flip: true, color: true, brightness: 80, hue: 30,
                                                                            filter: "lutx32_daisy", filterStrength: 40, parallax: false), "\(key)")
        }
        // The loudness, the colour of the bars, the frame-rate limit, the sound, the engine and
        // the wallpaper's own properties stay; a shared option left at its default is cleared.
        let second = try store.settings(key: "2")
        #expect(second.options == PlaybackOptions(rate: 0.5, scaling: "fit", background: "1 0 0", flip: true, fps: 24, color: true, brightness: 80, hue: 30,
                                                  filter: "lutx32_daisy", filterStrength: 40, parallax: false))
        #expect(second.volume == 0.3 && second.muted == false && second.engine == "wm" && second.properties == ["speed": .number(9)])
        #expect(try store.applyOptionsToAll(source) == 0)
        #expect(libraryError { try store.applyOptionsToAll(PlaybackOptions(brightness: 200)) }?.kind == "invalid")
        #expect(try store.settings(key: "1").options.brightness == 80)
    }

    @Test func theAuthorIsReadFromTheWebAPIAndOnlyAsASteamID() throws {
        let reply = """
            {"response": {"publishedfiledetails": [
              {"publishedfileid": "11", "result": 1, "title": "a", "creator": "76561198000000001", "tags": []},
              {"publishedfileid": "12", "result": 1, "title": "b", "creator": "12345", "tags": []},
              {"publishedfileid": "13", "result": 1, "title": "c", "creator": 76561198000000002, "tags": []},
              {"publishedfileid": "14", "result": 1, "title": "d", "creator": "7656119800000000x", "tags": []}
            ]}}
            """
        let object = try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let records = WorkshopClient.parseFileDetails(try #require(object["response"] as? [String: Any]), fetchedAt: 1)
        #expect(records.map(\.creator) == ["76561198000000001", nil, "76561198000000002", nil])
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.saveMetadata(records)
        #expect(try store.metadata(workshopID: "11")?.creator == "76561198000000001" && store.metadata(workshopID: "12")?.creator == nil)
        // A later reply without the author keeps what was known.
        try store.saveMetadata([WorkshopFileDetails(workshopID: "11", result: 1, fetchedAt: 2)])
        #expect(try store.metadata(workshopID: "11")?.creator == "76561198000000001")
    }

    @Test func theOrderByDateUpdatedTakesTheWorkshopsDateWhereItIsKnown() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_800_000_000) }
        let clock = Clock()
        var options = LibraryStore.Options()
        options.freeSpace = { _ in 500 * ByteCount.gibibyte }
        options.now = { clock.now }
        let store = try makeStore(scratch, options: options)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/1")))
        clock.now = Date(timeIntervalSince1970: 1_800_000_100)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/2")))
        try store.saveWantedList(name: "w", kind: .custom, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "300", title: "Old")])
        var details = WorkshopFileDetails(workshopID: "300", result: 1, fetchedAt: 1)
        details.timeUpdated = 1_900_000_000
        try store.saveMetadata([details])
        var query = ItemQuery()
        query.sort = .updated
        #expect(try store.search(query).map(\.key) == ["300", "2", "1"])
    }
}

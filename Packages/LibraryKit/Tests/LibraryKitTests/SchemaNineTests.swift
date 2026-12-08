import Foundation
import Testing
@testable import LibraryKit

// Schema 9 (increment 11, round 3): `profiles`, `blocked_authors`, and the `meta` values
// `browser.explore`, `hotkeys`, `apprules` and `wizard.shown`.

/// A library database exactly as the committed code of round 2 wrote it (schema 8): made on
/// 2026-12-08 with that code's `driftglass-library` (1.0.0-r2), built from `git archive
/// increment-11-r2` of Packages/LibraryKit and Packages/WEKit (commit d02dba3) in a scratch folder
/// (the script is `content/reports/r3-library/make-r2-library.sh`): seven invented web items
/// imported (one local with a property, six keyed by invented Workshop ids), a wanted list of kind
/// subscriptions (four ids, two of them without files), two favourites, a collection, `settings
/// set` with a level, options, a property and the network switch, a scene engine, a history
/// entry, three saved playlists («Вечер» with a repeat and two switches, "Day" of the mode daytime
/// with two markers, "Week" of the mode weekday with a repeat added later), the playlist of a
/// display with a repeat, "Day" loaded into a second display (`id:2`), the filter state of
/// «Установлено» changed (size order, descending, Video off, large tiles, 200 a page), the
/// Workshop filter changed (newest, Anime off), a pending subscription job for a display, one item
/// removed (its row stays). One preset and one `workshop_metadata` row with a manifest were added
/// with sqlite3 in that version's table layout, and the manifest written into the item's
/// `installed_manifest`. Dumped with `sqlite3 .dump`; the source folders were renamed to
/// /private/tmp/dg-r2-sources; `PRAGMA user_version=8` (which `.dump` leaves out) was appended,
/// and the full-text table, which `.dump` writes through `writable_schema` (refused by the
/// defensive mode of the system's SQLite), is made with its own `CREATE VIRTUAL TABLE` of schema
/// step 3 and filled with the same rows (`content/reports/r3-library/clean-dump.py`).
let databaseOfRoundTwo = #"""
/* WARNING: Script requires that SQLITE_DBCONFIG_DEFENSIVE be disabled */
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
INSERT INTO meta VALUES('browser.agegateconfirmed','0');
INSERT INTO meta VALUES('browser.filterinfo.installed','{"categorytags":{"Preset":true,"Wallpaper":true},"descending":true,"ratingtags":{"Everyone":true,"Mature":true,"Questionable":true},"resolutiontags":{"1280 x 720":true,"1366 x 768":true,"1920 x 1080":true,"2560 x 1440":true,"3840 x 2160":true,"Dual 3840 x 1080":true,"Dual 5120 x 1440":true,"Dual 7680 x 2160":true,"Dual Standard Definition":true,"Dynamic resolution":true,"Other resolution":true,"Portrait 1080 x 1920":true,"Portrait 1440 x 2560":true,"Portrait 2160 x 3840":true,"Portrait 720 x 1280":true,"Portrait Standard Definition":true,"Standard Definition":true,"Triple 11520 x 2160":true,"Triple 4096 x 768":true,"Triple 5760 x 1080":true,"Triple 7680 x 1440":true,"Triple Standard Definition":true,"Ultrawide 2560 x 1080":true,"Ultrawide 3440 x 1440":true,"Ultrawide Standard Definition":true},"sort":"filesize","sourcetags":{"Local":true,"Official":true,"Workshop":true},"tags":{"Abstract":true,"Animal":true,"Anime":true,"CGI":true,"Cartoon":true,"Cyberpunk":true,"Fantasy":true,"Game":true,"Girls":true,"Guys":true,"Landscape":true,"MMD":true,"Medieval":true,"Memes":true,"Music":true,"Nature":true,"Pixel art":true,"Relaxing":true,"Retro":true,"Sci-Fi":true,"Sports":true,"Technology":true,"Television":true,"Unspecified":true,"Vehicle":true},"type":"","typetags":{"Application":true,"Scene":true,"Video":false,"Web":true},"utilitytags":{}}');
INSERT INTO meta VALUES('browser.filterinfo.workshop','{"categorytags":{"Preset":true,"Wallpaper":true},"descending":false,"filterTitle":true,"ratingtags":{"Everyone":true,"Mature":false,"Questionable":false},"resolutiontags":{"1280 x 720":true,"1366 x 768":true,"1920 x 1080":true,"2560 x 1440":true,"3840 x 2160":true,"Dual 3840 x 1080":true,"Dual 5120 x 1440":true,"Dual 7680 x 2160":true,"Dual Standard Definition":true,"Dynamic resolution":true,"Other resolution":true,"Portrait 720 x 1280":true,"Portrait 1080 x 1920":true,"Portrait 1440 x 2560":true,"Portrait 2160 x 3840":true,"Portrait Standard Definition":true,"Standard Definition":true,"Triple 4096 x 768":true,"Triple 5760 x 1080":true,"Triple 7680 x 1440":true,"Triple 11520 x 2160":true,"Triple Standard Definition":true,"Ultrawide 2560 x 1080":true,"Ultrawide 3440 x 1440":true,"Ultrawide Standard Definition":true},"sort":"most_recent","sourcetags":{"Local":true,"Official":true,"Workshop":true},"tags":{"Abstract":true,"Animal":true,"Anime":false,"Cartoon":true,"CGI":true,"Cyberpunk":true,"Fantasy":true,"Game":true,"Girls":true,"Guys":true,"Landscape":true,"Medieval":true,"Memes":true,"MMD":true,"Music":true,"Nature":true,"Pixel art":true,"Relaxing":true,"Retro":true,"Sci-Fi":true,"Sports":true,"Technology":true,"Television":true,"Unspecified":false,"Vehicle":true},"type":"","typetags":{"Application":false,"Scene":true,"Video":true,"Web":true},"utilitytags":{}}');
INSERT INTO meta VALUES('browser.resultsperpage','200');
INSERT INTO meta VALUES('browser.viewiconsize','large');
INSERT INTO meta VALUES('defaults.options','{}');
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
INSERT INTO items VALUES('local-f940a799-fe9e-4b4a-a550-9f2e0e249021','local',NULL,'web','Round two page','','["Abstract"]','Everyone','index.html',NULL,NULL,'items/local-f940a799-fe9e-4b4a-a550-9f2e0e249021',1,251,2,'sha256:cc9edc6ccf741bba596b904bc2cd6888cf27c59fcbd6fb7ab7d316818fc068a2','/private/private/tmp/dg-r2-sources/page','0a2c206d0d3f13cdd6511c41dfab07a0a7db4668f5351d6f145468edb41b3965','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732603,1796732603,1796732603,NULL);
INSERT INTO items VALUES('2900000021','workshop','2900000021','web','Round two item 21','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000021',1,257,2,'sha256:6b3c7f285ae919964f130d599f9c24176be1dcbc4ee5d7debcccba5a9d8a3f67','/private/private/tmp/dg-r2-sources/2900000021','6a89fd9accf5059ee07e87513c879800656a40ffe7bcda19486a16364a097657','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732603,1796732603,1796732603,'7000000000000000021');
INSERT INTO items VALUES('2900000022','workshop','2900000022','web','Round two item 22','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000022',1,257,2,'sha256:120de03c9a6af517f4e4eb8fa3e3f957694b1589c857a59425ad9ce731f46842','/private/private/tmp/dg-r2-sources/2900000022','35b11ecbb1e25144e7ef055acfc31f2871aa60609dabf0d32eebc135111504d7','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732603,1796732603,1796732603,NULL);
INSERT INTO items VALUES('2900000023','workshop','2900000023','web','Round two item 23','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000023',1,257,2,'sha256:a9e17c6fc26ff0894a58cc384ec59027b0408c42b67e02d32b642f9bf781cfc8','/private/private/tmp/dg-r2-sources/2900000023','4bec9c3bb14eff60a329385a4da2b1775fad1d6ff9274b9f40464be662cb4fc7','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732603,1796732603,1796732603,NULL);
INSERT INTO items VALUES('2900000024','workshop','2900000024','web','Round two item 24','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000024',1,257,2,'sha256:ced0bedf820c7105a65f288828e3b7f8f33ae1ada22df199ca9b44a8976b650b','/private/private/tmp/dg-r2-sources/2900000024','85c41514f734eff331b031865a8b7addf7ec7d1ab9b6f94bb5af20b822f6a4e7','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732604,1796732604,1796732604,NULL);
INSERT INTO items VALUES('2900000025','workshop','2900000025','web','Round two item 25','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000025',1,257,2,'sha256:aa108c9b277e6d4201136ea8c8ca5738dabd7a3f951e249a3d0f9517ff841ed4','/private/private/tmp/dg-r2-sources/2900000025','cb8b26b2d5c19c744de272205836a42a24e313e99743fa2de21ca0cda230a6c5','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732604,1796732604,1796732604,NULL);
INSERT INTO items VALUES('2900000026','workshop','2900000026','web','Round two item 26','','["Music"]','Everyone','index.html',NULL,NULL,'items/2900000026',0,0,0,NULL,'/private/private/tmp/dg-r2-sources/2900000026','9c00c06d792160ad645106e25963ded0d15b5213684305803b471a0837e4adc8','{"issueCount":0,"issues":[],"kind":"web","payload":"web page index.html","payloadPresent":true,"propertyCount":1,"supportsAudioProcessing":false}','[]',1796732604,1796732604,1796732604,NULL);
INSERT INTO items VALUES('2900000027','workshop','2900000027','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796732604,NULL,1796732604,NULL);
INSERT INTO items VALUES('2900000028','workshop','2900000028','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796732604,NULL,1796732604,NULL);
INSERT INTO items VALUES('2900000029','workshop','2900000029','unknown','','','[]',NULL,NULL,NULL,NULL,NULL,0,0,0,NULL,NULL,NULL,NULL,'[]',1796732604,NULL,1796732604,NULL);
CREATE TABLE item_tags (
    item_key TEXT NOT NULL,
    tag TEXT NOT NULL COLLATE NOCASE,
    PRIMARY KEY (item_key, tag)
) WITHOUT ROWID;
INSERT INTO item_tags VALUES('local-f940a799-fe9e-4b4a-a550-9f2e0e249021','Abstract');
INSERT INTO item_tags VALUES('2900000021','Music');
INSERT INTO item_tags VALUES('2900000022','Music');
INSERT INTO item_tags VALUES('2900000023','Music');
INSERT INTO item_tags VALUES('2900000024','Music');
INSERT INTO item_tags VALUES('2900000025','Music');
INSERT INTO item_tags VALUES('2900000026','Music');
CREATE TABLE files (
    owner TEXT NOT NULL,
    path TEXT NOT NULL,
    size INTEGER NOT NULL,
    sha256 TEXT,
    PRIMARY KEY (owner, path)
) WITHOUT ROWID;
INSERT INTO files VALUES('2900000021','index.html',55,'3f3c244c8baa431cdf6ff679ef905e62467e00a20a4ce6d34fc936af7932e709');
INSERT INTO files VALUES('2900000021','project.json',202,'2ae0f4fb6b0174913504ccc16fd2966086f677b2b3a6e33cb1d85ae7db74f292');
INSERT INTO files VALUES('2900000022','index.html',55,'a372bfd1298909d41822015bfeee7085188525854c7bdec3aa3d346d5ca844e5');
INSERT INTO files VALUES('2900000022','project.json',202,'6a116fd95a09f05aec47e7939b31a9cf26ba13806f90c83c7ba30c707945f78c');
INSERT INTO files VALUES('2900000023','index.html',55,'d6a2784ece25ca00cb2dcf396d3373f2b811822b5b1536e35db4fc799b5759ad');
INSERT INTO files VALUES('2900000023','project.json',202,'dadb5e421fb6aa9c901f46810d8f3c79de17e0bb29c75e62b08e3334d971837e');
INSERT INTO files VALUES('2900000024','index.html',55,'f6addc348b9ef1b423006fd81948db64afaf8345fc6223097cf4d9a75e7030e6');
INSERT INTO files VALUES('2900000024','project.json',202,'009f41c5bf287876e8cf09a1f40aa4be167bc1cf87b64ecf9387319261cb56a2');
INSERT INTO files VALUES('2900000025','index.html',55,'a4d5eed2c9cce87fe6ab3278b3689441d710a022ab285e11de4d1303eef492e1');
INSERT INTO files VALUES('2900000025','project.json',202,'7d5a42c4ed21512dea07297e45fefb64cfb5372d31036ffb5cc882cca85c9d67');
INSERT INTO files VALUES('local-f940a799-fe9e-4b4a-a550-9f2e0e249021','index.html',49,'443a20d29f2e1bb69227c6927a64efc172ee3833e06c62fbd799c15ca305c77d');
INSERT INTO files VALUES('local-f940a799-fe9e-4b4a-a550-9f2e0e249021','project.json',202,'aa5e3efe7672f62a878b8c6f74345ad21a7d15cbe62c9b8d362892a06d049887');
CREATE TABLE favourites (
    item_key TEXT PRIMARY KEY,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL
) WITHOUT ROWID;
INSERT INTO favourites VALUES('2900000021',1,1796732604);
INSERT INTO favourites VALUES('2900000026',2,1796732604);
CREATE TABLE collections (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    workshop_collection_id TEXT,
    created_at INTEGER NOT NULL
);
INSERT INTO collections VALUES(1,'Ночь',NULL,1796732604);
CREATE TABLE collection_items (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    PRIMARY KEY (collection_id, item_key)
) WITHOUT ROWID;
INSERT INTO collection_items VALUES(1,'2900000022',2,1796732604);
INSERT INTO collection_items VALUES(1,'2900000023',1,1796732604);
INSERT INTO collection_items VALUES(1,'local-f940a799-fe9e-4b4a-a550-9f2e0e249021',3,1796732604);
CREATE TABLE history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_key TEXT NOT NULL,
    applied_at INTEGER NOT NULL,
    display TEXT
);
INSERT INTO history VALUES(1,'2900000022',1796732604,'1');
CREATE TABLE item_settings (
    item_key TEXT PRIMARY KEY,
    properties TEXT NOT NULL DEFAULT '{}',
    volume REAL,
    network_allowed INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
, muted INTEGER, options TEXT NOT NULL DEFAULT '{}', engine TEXT) WITHOUT ROWID;
INSERT INTO item_settings VALUES('2900000021','{}',NULL,0,1796732604,NULL,'{}','wm');
INSERT INTO item_settings VALUES('local-f940a799-fe9e-4b4a-a550-9f2e0e249021','{"speed":7}',0.4000000000000000222,1,1796732604,0,'{"rate":0.5,"scaling":"fit"}',NULL);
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
INSERT INTO workshop_metadata VALUES('2900000021',1,'Round two item 21',NULL,246,NULL,NULL,1700000000,1710000000,NULL,0,'["Music","Web","Everyone"]','web','Everyone',NULL,431960,NULL,NULL,NULL,1796500000,NULL,'7000000000000000021',4.0,12,NULL,NULL,NULL,NULL);
CREATE TABLE wanted_lists (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    kind TEXT NOT NULL,
    source TEXT,
    declared_total INTEGER,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
INSERT INTO wanted_lists VALUES(1,'subscriptions','subscriptions','1 text file',NULL,1796732604,1796732604);
CREATE TABLE wanted_items (
    list_id INTEGER NOT NULL REFERENCES wanted_lists(id) ON DELETE CASCADE,
    workshop_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    title TEXT,
    PRIMARY KEY (list_id, workshop_id)
) WITHOUT ROWID;
INSERT INTO wanted_items VALUES(1,'2900000021',1,NULL);
INSERT INTO wanted_items VALUES(1,'2900000022',2,NULL);
INSERT INTO wanted_items VALUES(1,'2900000027',3,NULL);
INSERT INTO wanted_items VALUES(1,'2900000028',4,NULL);
CREATE VIRTUAL TABLE items_fts USING fts5(
    key UNINDEXED, title, description, tags,
    tokenize = 'unicode61 remove_diacritics 2'
);
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(1,'local-f940a799-fe9e-4b4a-a550-9f2e0e249021','Round two page','','Abstract');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(2,'2900000021','Round two item 21','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(3,'2900000022','Round two item 22','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(4,'2900000023','Round two item 23','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(5,'2900000024','Round two item 24','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(6,'2900000025','Round two item 25','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(7,'2900000026','Round two item 26','','Music');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(8,'2900000027','','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(9,'2900000028','','','');
INSERT INTO items_fts(rowid, key, title, description, tags) VALUES(10,'2900000029','','','');
CREATE TABLE search_rows (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
INSERT INTO search_rows VALUES(1,'local-f940a799-fe9e-4b4a-a550-9f2e0e249021');
INSERT INTO search_rows VALUES(2,'2900000021');
INSERT INTO search_rows VALUES(3,'2900000022');
INSERT INTO search_rows VALUES(4,'2900000023');
INSERT INTO search_rows VALUES(5,'2900000024');
INSERT INTO search_rows VALUES(6,'2900000025');
INSERT INTO search_rows VALUES(7,'2900000026');
INSERT INTO search_rows VALUES(8,'2900000027');
INSERT INTO search_rows VALUES(9,'2900000028');
INSERT INTO search_rows VALUES(10,'2900000029');
CREATE TABLE forgotten (
    workshop_id TEXT PRIMARY KEY,
    source_digest TEXT,
    forgotten_at INTEGER NOT NULL
) WITHOUT ROWID;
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
INSERT INTO presets VALUES(1,'local-f940a799-fe9e-4b4a-a550-9f2e0e249021','Тихо','{"speed":2}',0.2000000000000000111,'{}',1796500000,1796500000);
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
INSERT INTO downloads VALUES('2900000029','pending-subscribe','client',NULL,NULL,NULL,NULL,1796732604,NULL,NULL,'37D8832A-2D66-02CA-B9F7-8F30A301B230');
CREATE TABLE subscriptions (
    workshop_id TEXT PRIMARY KEY,
    state TEXT NOT NULL,
    time_subscribed INTEGER,
    last_seen INTEGER,
    source TEXT NOT NULL
) WITHOUT ROWID;
INSERT INTO subscriptions VALUES('2900000029','pending-subscribe',NULL,1796732604,'client');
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
);
INSERT INTO playlists VALUES(1,'Вечер','saved',NULL,'shuffle','timer',3600,'[]','fade',1.5,1,0,0,1,1796732604,1796732604);
INSERT INTO playlists VALUES(2,'Day','saved',NULL,'shuffle','daytime',3600,'[]','fade',1.5,0,0,0,0,1796732604,1796732604);
INSERT INTO playlists VALUES(3,'Week','saved',NULL,'shuffle','weekday',3600,'[]','fade',1.5,0,0,0,0,1796732604,1796732604);
INSERT INTO playlists VALUES(4,'','display','37D8832A-2D66-02CA-B9F7-8F30A301B230','shuffle','timer',600,'[]','fade',1.5,0,0,0,0,1796732604,1796732604);
INSERT INTO playlists VALUES(5,'Day','display','id:2','shuffle','daytime',3600,'[]','fade',1.5,0,0,0,0,1796732604,1796732604);
CREATE TABLE playlist_items (
    entry_id INTEGER PRIMARY KEY AUTOINCREMENT,
    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    item_key TEXT NOT NULL,
    position INTEGER NOT NULL,
    added_at INTEGER NOT NULL,
    preset_name TEXT,
    day_end REAL
);
INSERT INTO playlist_items VALUES(1,1,'2900000021',1,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(2,1,'2900000022',2,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(3,1,'2900000021',3,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(4,1,'local-f940a799-fe9e-4b4a-a550-9f2e0e249021',4,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(5,2,'2900000023',1,1796732604,NULL,0.25);
INSERT INTO playlist_items VALUES(6,2,'2900000024',2,1796732604,NULL,0.75);
INSERT INTO playlist_items VALUES(7,2,'2900000025',3,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(8,3,'2900000021',1,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(9,3,'2900000022',2,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(10,3,'2900000023',3,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(11,4,'2900000024',1,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(12,4,'2900000024',2,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(13,4,'2900000025',3,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(14,5,'2900000023',1,1796732604,NULL,0.25);
INSERT INTO playlist_items VALUES(15,5,'2900000024',2,1796732604,NULL,0.75);
INSERT INTO playlist_items VALUES(16,5,'2900000025',3,1796732604,NULL,NULL);
INSERT INTO playlist_items VALUES(17,3,'2900000021',4,1796732604,NULL,NULL);
INSERT INTO sqlite_sequence VALUES('playlist_items',17);
INSERT INTO sqlite_sequence VALUES('history',1);
CREATE INDEX items_workshop_id ON items(workshop_id);
CREATE INDEX items_kind ON items(kind);
CREATE INDEX item_tags_tag ON item_tags(tag);
CREATE INDEX history_applied_at ON history(applied_at);
CREATE INDEX wanted_items_workshop_id ON wanted_items(workshop_id);
CREATE INDEX presets_item_key ON presets(item_key);
CREATE INDEX downloads_state ON downloads(state);
CREATE INDEX subscriptions_state ON subscriptions(state);
CREATE UNIQUE INDEX playlists_saved_name ON playlists(name COLLATE NOCASE) WHERE kind = 'saved';
CREATE UNIQUE INDEX playlists_display ON playlists(display_uuid) WHERE kind = 'display';
CREATE INDEX playlist_items_item_key ON playlist_items(item_key);
CREATE INDEX playlist_items_order ON playlist_items(playlist_id, position);
COMMIT;
PRAGMA user_version=8;
"""#

@Suite struct SchemaNineTests {
    static let pageKey = "local-f940a799-fe9e-4b4a-a550-9f2e0e249021"
    static let tables = ["meta", "items", "item_tags", "files", "favourites", "collections", "collection_items", "history", "item_settings",
                         "workshop_metadata", "wanted_lists", "wanted_items", "items_fts", "search_rows", "forgotten", "playlists", "playlist_items",
                         "presets", "downloads", "subscriptions"]

    func libraryOfRoundTwo(_ scratch: Scratch) throws -> URL {
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
        try old.exec(databaseOfRoundTwo)
        #expect(try Schema.version(of: old) == 8)
        return root
    }

    /// Every row of a table, every column quoted, in a stable order.
    func rows(_ database: SQLiteDatabase, _ table: String) throws -> [String] {
        let columns = try database.query("SELECT name FROM pragma_table_info('\(table)')").compactMap { $0.string("name") }
        guard !columns.isEmpty else { return [] }
        let expression = columns.map { "quote(\"\($0)\")" }.joined(separator: " || '|' || ")
        return try database.query("SELECT \(expression) AS line FROM \"\(table)\" ORDER BY 1").compactMap { $0.string("line") }
    }

    @Test func aDatabaseMadeByTheCommittedRoundTwoCodeOpensAndLosesNothing() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = try libraryOfRoundTwo(scratch)
        var before: [String: [String]] = [:]
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            for table in SchemaNineTests.tables { before[table] = try rows(old, table) }
        }
        #expect(before["playlists"]?.count == 5 && before["playlist_items"]?.count == 17 && before["meta"]?.count == 6 && before["items"]?.count == 10)

        let store = try makeStore(scratch)
        #expect(store.schemaVersion == 9 && Schema.currentVersion == 9)
        // Every table of before has exactly the rows of before, column for column; `meta` gained
        // the three seeded values and `wizard.shown` (an existing installation).
        for table in SchemaNineTests.tables where table != "meta" {
            #expect(try store.locked { try rows(store.database, table) } == before[table], "\(table)")
        }
        let meta = try store.locked { try rows(store.database, "meta") }
        #expect(meta.count == 10 && Set(before["meta"] ?? []).isSubset(of: Set(meta)))
        #expect(try store.locked { try store.meta("wizard.shown") } == "1" && store.wizardShown())
        #expect(try store.locked { try store.meta("browser.explore") } == ExploreState.defaultJSON)
        #expect(try store.locked { try store.meta("hotkeys") } == "[]" && store.locked { try store.meta("apprules") } == "[]")
        // The two new tables are there and empty.
        #expect(try store.profiles().isEmpty && store.blockedAuthors().isEmpty)
        #expect(try store.locked { try store.database.query("PRAGMA foreign_key_check").isEmpty })
        #expect(try store.locked { try store.database.scalarInt("PRAGMA foreign_keys") } == 1)

        // What the owner made reads back through the store as before.
        #expect(try store.playlists().map(\.name) == ["Day", "Week", "Вечер"] && store.displayPlaylists().count == 2)
        #expect(try store.keys(inPlaylist: "Вечер") == ["2900000021", "2900000022", "2900000021", SchemaNineTests.pageKey])
        let evening = try store.requirePlaylist(name: "вечер")
        #expect(evening.settings.beginFirst && evening.settings.changeWhilePaused && evening.settings.intervalSeconds == 3600)
        #expect(try store.entries(of: .saved("Day")).map(\.dayEnd) == [0.25, 0.75, nil])
        #expect(try store.keys(inPlaylist: "Week") == ["2900000021", "2900000022", "2900000023", "2900000021"])
        #expect(try store.strip(display: "37d8832a-2d66-02ca-b9f7-8f30a301b230").entries.map(\.itemKey) == ["2900000024", "2900000024", "2900000025"])
        #expect(try store.strip(display: "id:2").playlist?.name == "Day")
        #expect(try store.installedFilter().sort == .filesize && store.tileSize() == .large && store.resultsPerPage() == 200)
        #expect(try store.workshopFilter().sort == .mostRecent && !store.workshopFilter().isOn("Anime", in: .genre))
        #expect(try store.presets(itemKey: SchemaNineTests.pageKey).map(\.name) == ["Тихо"])
        #expect(try store.item(key: "2900000021")?.installedManifest == "7000000000000000021")
        #expect(try store.metadata(workshopID: "2900000021")?.hcontentFile == "7000000000000000021")
        #expect(try store.download(workshopID: "2900000029")?.applyDisplay == "37D8832A-2D66-02CA-B9F7-8F30A301B230")
        #expect(try Set(store.favourites().map(\.key)) == ["2900000021", "2900000026"])
        #expect(try store.items(inCollection: "Ночь").map(\.key) == ["2900000023", "2900000022", SchemaNineTests.pageKey])
        #expect(try store.settings(key: SchemaNineTests.pageKey).properties == ["speed": .number(7)])
        #expect(try store.item(key: "2900000026")?.filesPresent == false)

        // What schema 9 is for works on the migrated rows at once.
        let saved = try store.saveProfile(name: "Вечер", layout: .separate, displays: [
            WallpaperProfile.Display(display: "37D8832A-2D66-02CA-B9F7-8F30A301B230", wallpaper: SchemaNineTests.pageKey, presetName: "Тихо"),
        ])
        #expect(!saved.replaced && saved.profile.displays.count == 1)
        try store.blockAuthor(steamID: "76561198000000011", name: "Somebody")
        try store.setHotkey(Hotkey(action: .playlist, keyCode: 11, modifiers: [.control, .shift], value: "Вечер"))
        #expect(try store.hotkeys().count == 1)

        // Opening it again changes nothing.
        let again = try makeStore(scratch)
        #expect(try again.schemaVersion == 9 && again.profiles().count == 1 && again.blockedAuthors().count == 1 && again.wizardShown())
    }

    @Test func aFreshLibraryGetsTheWizardAndTheDefaults() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(store.schemaVersion == 9)
        #expect(try !store.wizardShown())
        #expect(try store.locked { try store.meta("wizard.shown") } == nil)
        #expect(try store.exploreState() == ExploreState() && store.hotkeys().isEmpty && store.appRules().isEmpty)
        try store.setWizardShown(true)
        #expect(try store.wizardShown())
        let again = try makeStore(scratch)
        #expect(try again.wizardShown())
        try again.setWizardShown(false)
        #expect(try !again.wizardShown())
    }

    @Test func everyOlderLibraryIsAnExistingInstallation() throws {
        // A database of schema 1 (made by step 1 alone) counts as existing: it gets wizard.shown.
        let scratch = Scratch()
        defer { scratch.remove() }
        let root = scratch.sub("library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let old = try SQLiteDatabase(path: root.appendingPathComponent("library.sqlite").path)
            try Schema.migrate(old, upTo: 1)
        }
        let store = try makeStore(scratch)
        #expect(try store.schemaVersion == 9 && store.wizardShown())
    }

    @Test func aProfileNameIsUniqueAndTheIndexHoldsBelowSwift() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        #expect(try store.locked { try store.database.run("INSERT INTO profiles(name, created_at, updated_at) VALUES('One', 1, 1)") } == 1)
        #expect(libraryError { try store.locked { _ = try store.database.run("INSERT INTO profiles(name, created_at, updated_at) VALUES('ONE', 1, 1)") } }?.kind == "database")
        #expect(libraryError { try store.locked { _ = try store.database.run("INSERT INTO blocked_authors(steam_id, blocked_at) VALUES('1', 1), ('1', 2)") } }?.kind == "database")
    }
}

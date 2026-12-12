# LibraryKit

The library of Driftglass: where the owner's Wallpaper Engine items live on this Mac, what is known
about them, and what he wants but does not have yet.

- A store under a library root: `library.sqlite` (SQLite with FTS5), the imported items, the base
  installation.
- Import by copying (APFS clone where possible), verified, never touching the source.
- A read-only bridge to Steam's folders behind one allow-list.
- Workshop metadata through the keyless Steam Web API.
- The Workshop catalogue: Steam's public browse, item and author pages read signed out behind one
  transport with fixed rules, for the «Мастерская» tab (increment 11, round 1).
- Wanted lists (subscriptions, favourites, collections, id lists), a size plan and download lists.
- Playlists (ordered lists of entries with the settings the agent's `set-playlist` takes) and the playback
  options and scene engine of one wallpaper (increment 4). Since schema 8 (increment 11, round 2):
  saved playlists and the playlist of each display, entries that may repeat, Wallpaper Engine's
  modes and switches; the filter, order, page and tile state of «Установлено»; the defaults of
  «Применить ко всем»; Wallpaper Engine's flat preset JSON (see "Schema 8").
- The Steam client's own Workshop, read: its subscriptions, what it is downloading, arrivals and
  updates imported by themselves (increment 11, round 1, as amended on 2026-12-02).
- Since schema 9 (increment 11, round 3): «Рекомендации» from public queries, related wallpapers
  (presets, an author's files, a collection), the author block list, update marks and the
  subscription check from the client, profiles, hot keys, application rules and the first-run
  wizard (see "Schema 9 and round 3").
- The command `driftglass-library`.
- The row helper `driftglass-steamrow`: the only program of the project that writes into a Steam
  folder, and only two files there (`SteamRowGate`).
- 1.1.0: the subscribe helper `driftglass-steamugc` (one click through his Steam client), the
  launcher that closes the window on Steam's «ЗАКРЫТЬ», and the Workshop's disk cache, picture lane
  and first frames (see "1.1.0").
- 1.1.1: the row keeps itself: the lock of every patch, the keeper `driftglass-steamrow watch`, its
  launchd job `driftglass-steamrow service`, its settings and log, and the running applications of
  the content log (see "1.1.1").

**No real Wallpaper Engine content and no real Steam download has been through this code.** There
is none on the development Mac. Everything is tested on synthetic folders, pages and API replies;
the parts that rest on descriptions instead of observation are listed under "Not verified".

| Target | Kind | What it is |
|---|---|---|
| `LibraryKit` | library | Store, import, Steam bridge, Workshop client and catalogue, wanted lists. Depends on `WEKit` and the system SQLite |
| `LibraryCLI` | library | The commands of `driftglass-library`, callable in-process (the tests use this) |
| `driftglass-library` | executable | The command-line tool |
| `driftglass-steamrow` | executable | The row helper (`status`, `patch`, `unpatch`; since 1.1.1 `watch` and `service`); goes into `Contents/Helpers` of the bundle |
| `driftglass-steamugc` | executable | The subscribe helper (1.1.0); goes into `Contents/Helpers`, signed with `steamugc.entitlements` |
| `LibraryKitTests` | tests | Swift Testing, synthetic fixtures, no network |

## Building and running

```
cd Packages/LibraryKit
../../tools/with-build-lock.sh swift build -j 2
../../tools/swift-test.sh Packages/LibraryKit          # from the repository root: tools/swift-test.sh Packages/LibraryKit
.build/debug/driftglass-library --library "$(mktemp -d)/library" status
```

The library root is `~/Library/Application Support/Driftglass/library` unless `--library <folder>`
or `DRIFTGLASS_LIBRARY_ROOT` says otherwise. The Steam folder is
`~/Library/Application Support/Steam` unless `--steam-root <folder>` or `DRIFTGLASS_STEAM_ROOT`
says otherwise. Tests and trial runs should always name a temporary library root.

## Layout on disk

```
<root>/library.sqlite            the database (WAL mode: library.sqlite-wal and -shm beside it)
<root>/items/<item key>/         one folder per imported item, Wallpaper Engine layout (project.json inside)
<root>/base/assets/              the shared assets of the base installation (depot 431961)
<root>/base/projects/            its stock wallpapers, e.g. base/projects/defaultprojects/<name>/
<root>/.import.lock              taken while an import, a removal or a rescan runs
<root>/.open.lock                taken while a process creates, opens and migrates the database
<root>/items/.staging-<pid>-…    a copy in progress; removed when the import ends; one left by a dead process is removed
                                 by the next import, rescan or `recoverLeftovers` (the window app: at opening)
<root>/items/.trash-<pid>-…      an item folder being removed; deleted at once, or like a staging folder
<cache>/previews/<id>.<ext>      Workshop preview images
```

`<cache>` is `~/Library/Application Support/Driftglass/cache` for the default root (the run-time
layout of `docs/02-architecture.md`) and `<root>/cache` for any other root.

Item keys: the Workshop id for Workshop items, `stock-<folder name>` for stock wallpapers,
`local-<uuid>` for anything else. A manual import takes the id from `--workshop-id`, else from a
folder named `<digits>` or `item_<digits>`, else from `workshopid` in `project.json`; without any
of them the item is local, and a local folder that is imported again keeps its key. A bare video
file (`importVideoFile`, used by the window app) becomes a local item of its own: the file is
copied or cloned into `items/local-<uuid>/` and a `project.json` naming it (`type` video, `file`,
`title` from the file name) is written next to the copy, after the copy was compared with the
source; both files are on record for `verify`, and the same file imported again keeps its key.
`workshopid`
in `project.json` is only a hint: when the library already holds that Workshop item from another
folder (Steam's copy, say), the folder is an edited or second copy and becomes a local item of its
own, linked to the Workshop id for search and metadata, and the import says so.

The rule "a folder named `<digits>` is that Workshop item" is right for the command, where
`--workshop-id` and the notes of the result are at hand, and wrong for a window: a personal folder
`Мои ролики/2024` would become Workshop item 2024, with a download command for an unrelated file,
and two such folders would replace each other. `ImportOptions.folderNameRule` chooses: `.trusted`
(the default: the rule above) or `.confirmed` (what the window app uses): the name counts only
when `project.json` names the same `workshopid`, or the folder lies in a download layout of Steam
(`…/content/431960/<id>`, `…/app_431960/item_<id>`, in the Steam folder or in a copy of a Steam
library elsewhere). A folder that fails that is a local item, and the result carries a note that
says so and names `--workshop-id`. Imports through the Steam bridge always pass the id and are not
affected.

## Guarantees

1. **The source is only read.** Import never moves, changes or deletes anything outside the library
   root. Tests compare a snapshot of the source (names, sizes, times) before and after.
2. **Nothing is written into a Steam folder, with one exception that has its own gate.** The row
   helper writes two files there through `SteamRowGate` and nothing else does ("The row helper"
   below). The library root, the folder for generated
   command lists and the `force_install_dir` of a SteamCMD script are refused when they lie inside
   one: the Steam root, the folder inside the client bundle, every library folder that
   `steamapps/libraryfolders.vdf` names (the command reads it, as the bridge does) and the real
   Steam folder of the account. A library folder in that file that holds the home folder (`/`,
   `/Users`) is ignored with a note.
3. **Steam files are opened only through `SteamGate`** (below), and only the files on its list.
4. **An import is all or nothing.** The copy is made in a staging folder beside its final place,
   compared with the source, and moved in with one `rename`. An item that is already in the library
   is exchanged with `renamex_np(RENAME_SWAP)`, so there is never a moment without a complete copy.
   The database row is written after the folder is in place; if that write fails, or the process
   dies between the two, the folder is complete and has no row: `rescan` and `recoverLeftovers`
   register it (as a local item, or as the Workshop item its name says; where it came from is not
   known any more, so importing the same source again makes a second item).
5. **A source that changes during the copy is not imported.** The names, sizes and modification
   times of the source are taken before the copy and again after the comparison; any difference
   ends in `sourceChanged` and the staging folder is removed.
6. **Verified afterwards.** By default every file of the copy is compared with the source by
   SHA-256 and the hashes are stored, so `verify` can later name a damaged file. `--quick` compares
   names and sizes only and says so (`sizes` instead of `full`).
7. **The free-space floor.** An import is refused when it would leave less than 5 GiB free on the
   library's volume (`--min-free-gib`, `LibraryStore.Options.minimumFreeBytes`). The error names
   what is needed, what is free, the floor and how much is missing. A clone is counted as 4 KiB
   per file, a byte-for-byte copy with its full size; a file whose clone fails is checked again
   before it is copied.
8. **Links are not followed out of an item.** A symbolic link that resolves outside the item is
   not copied; a relative link that stays inside is recreated; a link with an absolute text to a
   file inside becomes a copy of that file. What was left out is reported. Sockets, pipes and
   devices are left out.
9. **Remove deletes our copy only**, on explicit request, and keeps the record (favourite mark,
   collections, settings) unless `--forget` is given. The folder is first renamed to
   `items/.trash-…` in one step, then the row is changed, then the folder is deleted, so a removal
   that fails halfway never leaves half an item behind a row that says the files are there. An
   item the owner removed is not pulled in again by `steam import` or `steam watch` unless its id
   is named or Steam's copy changes; with `--forget` the Workshop id and the digest of the copy are
   kept in the table `forgotten` for exactly this.
10. **Text output cannot be steered by a title.** Control characters, line separators and
    bidirectional controls from titles, names and error texts are replaced before printing; a line
    break inside a value cannot start a line. `--json` writes them as `\uXXXX`.
11. **Only item ids leave this Mac** towards the Steam Web API (see "Workshop metadata").
12. **A copy imported by hand is not replaced by Steam's.** When the library's copy of a Workshop
    item came from a folder outside Steam (an edited copy, a SteamCMD copy), `steam import` and
    `steam watch` report Steam's different copy as `skipped`; naming the id or `--force` replaces it.
13. **A folder that holds a Steam folder, or the library itself, is not imported.** Such a folder
    would carry Steam's own files (token files among them) past the allow-list.
14. **Our copies can always be removed.** A clone carries the file flags of the source; the
    "locked" (`uchg`) and append-only flags are cleared on our copy (never on the source), and
    removal clears them as well, also on copies made before this rule.

Not guaranteed: protection against another process that writes into the library folders while an
import runs (the lock is advisory and only this package takes it); atomicity across a power loss
(no `fsync` is issued; a torn staging folder is removed by the next import).

Several processes may use one library at the same time (the window app, the agent, this
command). Creating, opening and migrating the database happen under `.open.lock`, one process
after the other, and every migration step reads the schema version again inside its own
`BEGIN IMMEDIATE` transaction; switching to WAL is retried while SQLite answers BUSY.

## The database

Schema version 8, kept in `PRAGMA user_version`. A step is never edited after it shipped; a change
is a new step in `Schema.swift`. A database with a higher version than this code knows is refused
and left alone.

| Step | Adds |
|---|---|
| 1 | `meta`, `items`, `item_tags`, `files`, `favourites`, `collections`, `collection_items` |
| 2 | `history`, `item_settings`, `workshop_metadata`, `wanted_lists`, `wanted_items` |
| 3 | `items_fts` (FTS5 over title, description, tags), filled from the existing rows |
| 4 | `search_rows` (a stable number per item key: the rowid of its row in `items_fts`), `forgotten`; the search index is rebuilt |
| 5 | `playlists`, `playlist_items`; `item_settings` gains `muted`, `options`, `engine`, and `volume` becomes a real level (see below) |
| 6 | `presets`; `workshop_metadata.creator` |
| 7 | `downloads`, `subscriptions`; `items.installed_manifest`; `workshop_metadata` gains `hcontent_file`, `star_rating`, `total_votes`, `num_comments`, `num_children`, `author_name`, `short_description`; `meta` gains `browser.filterinfo.workshop` and `browser.agegateconfirmed` (see "Schema 7") |
| 8 | `playlists` gains `kind`, `display_uuid`, `begin_first`, `intro`, `change_on_video_end`, `change_while_paused` and the modes `logon`, `daytime`, `weekday`; `playlist_items` gains `entry_id`, `preset_name`, `day_end` and an item may repeat (both tables are made again and every row is copied); `meta` gains `browser.filterinfo.installed`, `browser.viewiconsize`, `browser.resultsperpage`, `defaults.options` (see "Schema 8") |

| Table | Rows | Columns |
|---|---|---|
| `items` | one per known item, with or without files | `key` (PK), `origin` (`workshop`/`stock`/`local`), `workshop_id`, `kind` (`scene`/`video`/`web`/`application`/`preset`/`unknown`), `title`, `description`, `tags` (JSON array), `content_rating`, `payload_file`, `preview_path` (inside the item folder), `dependency`, `relative_path` (below the library root), `files_present`, `size_bytes`, `file_count`, `fingerprint`, `source_path`, `source_digest`, `scan_summary` (JSON, from WEKit), `issues` (JSON), `added_at`, `imported_at`, `updated_at` (seconds since 1970) |
| `item_tags` | item × tag, for the tag filter | `item_key`, `tag` (compared without case) |
| `files` | the files of an imported item, or of the base (`owner` = `@base`) | `owner`, `path`, `size`, `sha256` (NULL after a quick import) |
| `favourites` | ordered | `item_key`, `position`, `added_at` |
| `collections`, `collection_items` | the owner's own groupings, ordered | `name` (unique without case), `workshop_collection_id`; `collection_id`, `item_key`, `position` |
| `history` | applied wallpapers, newest 1000 | `item_key`, `applied_at`, `display` |
| `item_settings` | per-wallpaper settings | `item_key`, `properties` (JSON object: name to bool, number or text), `volume` (the loudness, 0 to 1; NULL: the player's default), `muted` (the sound switch: 1 silent, 0 sound, NULL: not chosen yet, and the window app keeps such a wallpaper silent), `options` (JSON object of `PlaybackOptions`: `rate` 0.1 to 4, `scaling` `fill`/`fit`/`stretch`/`center`/`free`, `background` "r g b", `flip`, `fps` 10 to 120, the options of increment 6, and since round 2 of 1.0.0 `audio`, `position`, `panX`, `panY` 0 to 100 and `zoom` 1 to 1000; a name that is absent is the default), `engine` (the scene engine asked for; NULL: the agent chooses), `network_allowed` (0 by default). The window app reads and writes this table for its settings panel |
| `playlists` | the saved playlists and the playlist of each display (schema 8) | `id`, `name` (a saved name is unique among the saved ones; compared without case in any script, in Swift: SQLite's NOCASE knows only ASCII; a display's playlist carries the name of the saved one it was loaded from or saved as, or ""), `kind` (`saved`/`display`), `display_uuid` (the display of a `display` row, one row per display; NULL for a saved one), `item_order` (`sequence`/`shuffle`), `mode` (`timer`/`daily`/`manual`/`logon`/`daytime`/`weekday`), `interval_seconds` (10 to 86400), `times` (JSON array of "HH:MM", in clock order; the mode `daily`), `transition` (`none`/`fade`), `transition_seconds` (0.2 to 5), `begin_first`, `intro`, `change_on_video_end`, `change_while_paused` (0/1), `created_at`, `updated_at` |
| `playlist_items` | the entries of a playlist, ordered (schema 8) | `entry_id` (PK, never used again), `playlist_id`, `item_key`, `position`, `added_at`, `preset_name` (the local preset the entry plays with, or NULL), `day_end` (the mode `daytime`: the fraction of the day at which the entry ends, or NULL). A wallpaper may have several entries; one without files may be in a playlist (it is left out when the playlist is resolved for the agent); `remove --forget` takes the item out of every playlist |
| `workshop_metadata` | what the Web API said | `workshop_id`, `result` (1 = available, 9 = not found: removed, hidden, private or friends-only; a record with another result, written by an earlier version, counts as no answer), `title`, `description`, `file_size`, `preview_url`, `preview_file`, `time_created`, `time_updated`, `visibility`, `banned`, `tags`, `kind`, `content_rating`, `creator_app_id`, `consumer_app_id`, `subscriptions`, `favorited`, `views`, `fetched_at` |
| `wanted_lists`, `wanted_items` | what the owner wants, in the order of the source | `name`, `kind` (`subscriptions`/`favourites`/`own`/`collection`/`custom`), `source`, `declared_total`; `list_id`, `workshop_id`, `position`, `title` |
| `items_fts` | the search index | `key`, `title`, `description`, `tags` (item text plus Workshop text); rowid = `search_rows.id` |
| `search_rows` | one per item in the index | `id` (INTEGER PRIMARY KEY), `key` (unique); a row of the index is replaced by rowid, never by a scan |
| `forgotten` | items removed with `--forget` | `workshop_id`, `source_digest`, `forgotten_at` |
| `meta` | base installation record, and since schemas 7 and 8 the window's state (see there) | `base.source_path`, `base.source_digest`, `base.imported_at`, `base.size_bytes`, `base.file_count`, `base.fingerprint`, `base.tree_digest` (digest of the whole source folder, as the bridge computes it, so that `steam scan` shows an imported base as `imported`), `base.provisional` (why the copy is provisional, see "The Steam bridge") |

**Step 5 loses nothing.** Until schema 4 the window app wrote the sound switch into `volume` (1 for on,
0 for off). The step turns a `volume` above 0 into `muted = 0` and keeps the number as the level (a
level written with the command, such as 0.4, stays 0.4); a `volume` of 0 becomes `muted = 1` with the
level back at the default (0 never was a level somebody chose); NULL stays "not chosen". Properties,
the network switch and every other table are untouched (`PlaylistTests.swift`,
`aDatabaseOfTheFourthSchemaIsMigratedAndLosesNothing`).

An item row exists for every Workshop id the library has heard of: imported items, and ids from
wanted lists (rows without files, `files_present = 0`). That is what makes "missing" a search
filter and lets a favourite or a collection hold an item that is not downloaded yet. For an
imported item `project.json` is the authority for title, kind and tags; Workshop metadata fills
what it leaves empty and is always part of the search text. Since schema 6 the author's public
Steam id of a Workshop file (`creator`, 17 digits starting 7656, anything else is dropped) is
stored, for «Другие работы автора» in the window; it is the id of a wallpaper's author, never of
the owner. Before schema 6 it was not stored.

**Step 6 (increment 6)** adds `presets` and `workshop_metadata.creator`:

| Table | What | Columns |
|---|---|---|
| `presets` | named sets of one wallpaper's values («Ваши пресеты») | `id`, `item_key`, `name` (unique per item, case ignored in every script, checked in Swift), `properties` (JSON object of property values), `volume` (0 to 1 or NULL), `options` (JSON of `PlaybackOptions`), `created_at`, `updated_at` |

`LibraryStore.presets(itemKey:)`, `preset(itemKey:name:)`, `savePreset(itemKey:name:properties:volume:options:)`
(replaces one of the same name and says so; at most 200 per item, 500 values, texts of 4096 bytes,
finite numbers, options as `saveSettings` checks them), `deletePreset(itemKey:name:)`. A record
dropped with `remove --forget` (and a stock template that goes) takes its presets with it.
`applyOptionsToAll(_:)` writes the shared part of a set of options (`PlaybackOptions.sharedPart`:
rate, the colour switch and the four sliders, filter and its strength, parallax, scaling, flip)
into the saved settings of every item, exactly (a name at its default is cleared), in one
transaction; loudness, the colour of the bars, the frame-rate limit, sound, network, engine and
properties stay. `PlaybackOptions` holds the options of increment 6 in the existing JSON column
(`color`, `brightness`, `contrast`, `saturation`, `hue` 0 to 100, `filter` "" or 1 to 64 of
`[A-Za-z0-9._-]`, `filterStrength` 0 to 100, `parallax`) and the rate from 0.1 (was 0.25) to 4;
rows of before read with the new names unset. `ItemQuery.Sort.updated` orders by the Workshop's
`time_updated`, the item's `updated_at` where none is known.

**Step 6 loses nothing**, proven with a database written by the committed 0.5.0 code (tag
`increment-5`, built from `git archive` in a scratch folder: two items, every option of increment
4, a property, an engine, a favourite, a collection, a playlist with daily times, history, one
metadata row): `SchemaSixTests.aDatabaseMadeByTheCommitted050CodeOpensAndLosesNothing` carries
its SQL dump. The binary file itself was also opened by the new `driftglass-library` (a clone):
`schema: 6`, every setting and the playlist as before.

Search text is cut into words; each word is a quoted prefix for FTS5 (at most 16 words of 64
Unicode scalars), so nothing a user types is FTS syntax. Words are built from scalars that are
letters, digits or combining marks, never from whole characters: a character can join a letter
with a following quote, and that quote must not reach FTS5. A title that contains the text as a substring
also matches (for scripts without word breaks), with `%`, `_` and `\` taken literally.

## The Steam bridge

Strictly read-only. `SteamGate` owns the allow-list; `SteamGate.Location` has no public
initialiser, and every read of a Steam file is a method of the gate that takes a `Location`. A test
checks that no other source file of the package spells a path inside a Steam folder.

| Rule | Path, below the Steam root, the folder inside the client bundle and every library folder | Read how |
|---|---|---|
| `libraryFolders` | `steamapps/libraryfolders.vdf` (Steam root only) | whole file, to find the library folders |
| `workshopManifest` | `steamapps/workshop/appworkshop_431960.acf` | whole file; only the installed-items section is used, the subscribing account in it is not kept |
| `workshopContent` | `steamapps/workshop/content/431960/<id>/…` | listed, walked, copied |
| `depotContent` | `steamapps/content/app_431960/item_<id>/…` and `…/depot_431961/…` | listed, walked, copied |
| `downloadLog` | `logs/content_log.txt`, `logs/workshop_log.txt` (Steam root only) | the last 256 KiB, only to see whether a download is still running |

| `workshopDownloads` | `steamapps/workshop/downloads/431960/<id>/…` | names and sizes only (`lstat`): what the client is fetching now. No file is opened |
| `appManifest` | `steamapps/appmanifest_431960.acf` | whole file: StateFlags, buildid, installdir. The last owner it names is not read out |
| `rowInstall` | `steamapps/common/wallpaper_engine/…` | the installed row: walked and copied as a base source, only as a whole folder |

The last three rules, and the use of the whole Workshop manifest (`WorkshopItemDetails` too), came
with the amendment of 2026-12-02. `subscribedby` of the manifest is looked at inside
`WorkshopManifest.init` only to tell "someone" from "no one"; it is not a field of any type, is
never logged and never stored (a test encodes every type that comes out of a look at the client and
searches the text for the account number of the fixture). `SteamGate` has a method per place
(`workshopManifestLocation(in:)`, `appManifestLocation(in:)`, `rowInstallLocation(in:)`,
`workshopDownloadsLocation(in:)`, `workshopContentLocation(in:)`, `logLocation(_:)`), so that code
outside the gate and the bridge spells no path.

The folder inside the client bundle is `Steam.AppBundle/Steam/Contents/MacOS/`. The architecture's
allow-list also has `registry.vdf`, `config/loginusers.vdf` and the two `appcache` files; the
read gate does not open them (the application cache is read and written by the row helper's own
gate, below). Files are opened with `O_NOFOLLOW`
and must be regular files, so a link planted under an allowed name is not followed. Paths are
judged after `realpath`, without regard to case. The real Steam folder of the account stays
guarded when the gate is pointed at another root. A manual `import` of a folder inside a Steam
folder is accepted only for an item or depot folder of app 431960, and a folder that holds a Steam
folder is refused.

A download counts as **complete** when all of this holds:

- it is a folder (not a link) with `project.json` (an item) or `assets/shaders` (the base);
- nothing in it changed for 60 s (`--quiet-seconds`);
- for the base installation (depot 431961), one of:
  - `console_log.txt` holds the line `Depot download complete : "<folder>" (manifest …)` that
    names this folder, stamped no earlier than the last change of the folder, and no new
    `Downloading depot 431961` line follows it. This is what `download_depot` really writes (seen
    on this Mac on 2026-11-28; the folder is written with both `/` and `\`);
  - `content_log.txt` logged an update of app 431960 as finished (`finished update`,
    `fully installed`) no earlier than the last change of the folder;
  - no log says anything about a download of the depot and nothing changed for 60 min
    (`--depot-quiet-seconds`): a stalled download leaves preallocated files that look finished,
    so without a logged end the base waits much longer than an item. A base taken this way is
    marked **provisional** (`status` shows why); the mark goes when Steam logs the end later, and
    if Steam changes the files, the next `steam import` or `steam watch` replaces the copy.

  A `Downloading depot 431961` line without an end after it, or a `Depot download failed` line
  as the last word, means the folder is not taken at all, however long it stays unchanged: the
  reason shown names the console command to type again. An `item_<id>` folder takes its end from
  the same `Depot download complete` line;
- nothing speaks against it. What speaks against it: a file ending in `.tmp`, `.temp`, `.part`,
  `.partial`, `.download`, `.downloading`, `.crdownload`, `.incomplete`; a Workshop manifest that
  exists and does not list the item (unless `workshop_log.txt` logged `result : OK` for it); a
  `workshop_log.txt` whose last line for the item is a start without a result, or a result other
  than OK, within the last hour; for depot downloads, a `content_log.txt` that shows an update of
  app 431960 started and not ended. These doubts are dropped after 15 minutes without a change, with
  a note, so an item that ships a `.tmp` file or a manifest that Steam does not write for this app
  cannot block an import for ever.

Every reason for which a download is not taken yet also comes in parts (increment 5):
`SteamDownload.waitReasons` holds a `SteamWaitReason` for each line of `reasons`, with a code
(`no-project`, `no-shaders`, `changed-recently`, `partial-files`, `workshop-result`,
`workshop-started`, `not-in-manifest`, `app-update-running`, `depot-failed`, `depot-running`,
`depot-stalled`, `no-end-logged`, `newer-copy`, `unreadable`, and for an import pass `first-seen`
and `changed-while-copying`), the numbers the line is made of (`seconds`, `waitSeconds`, `count`),
a `detail` (a result word, the first file names), `acceptedAfterSeconds` for a doubt that is
dropped after the long quiet period, and `command` (`download_depot 431960 431961`) where typing
the console command again is what helps: a download of the base depot that failed or stalled.
`SteamImportEvent.waitReasons` carries them for a download that waits. `text` is the line as
before; the window puts the parts into Russian. `steam scan --json` prints `waitReasons` next
to `reasons`.

When the same item lies in two places, the copy that changed last counts. `steam scan` shows every
download with its state and why it waits; `steam import` imports what is complete; `steam watch`
looks every 10 s (`--interval`) and imports a download when it is complete **and** looked the same
in two looks in a row. The base installation is imported before items, so that scenes are scanned
with the shared assets.

Steam preallocates files, so sizes say nothing about completeness; the quiet period is the main
signal. If a stalled download is imported too early, the next change in Steam's folder shows as
`changed` and the next import replaces our copy (an item imported by hand from outside Steam is
the exception, see guarantee 12).

## Workshop metadata

`WorkshopClient` uses two methods of `https://api.steampowered.com/ISteamRemoteStorage/` without a
key, by POST with form fields:

- `GetPublishedFileDetails/v1/`: `itemcount`, `publishedfileids[i]`; at most 100 ids per request.
- `GetCollectionDetails/v1/`: `collectioncount=1`, `publishedfileids[0]`.

Checked against the live API on 2026-11-18 with public ids: sizes come as strings (`file_size`),
tags as `[{"tag": …}]`, a removed or unknown file as `{"publishedfileid": …, "result": 9}`, a
collection has `creator_app_id` 766, collection children carry `sortorder` and `filetype` (2 = a
collection inside). An item id sent to `GetCollectionDetails` comes back with result 9.

- **What is sent:** item ids, the count, and the client name `driftglass-library/0.1`. No key, no
  cookie (an ephemeral session without cookie storage), no account id. An id that is not 1 to 20
  digits is refused before any request.
- **Pacing:** at least 1 s between the starts of two requests. **Time limit:** 20 s per request.
  **Retries:** up to 4 attempts for a network error, HTTP 429 and 5xx, waiting 2, 4, 8 s (or the
  server's `Retry-After`, at most 60 s). Other HTTP errors fail at once.
- **Size limits while the reply arrives:** 16 MiB for an API reply, 8 MiB for a preview. A reply
  whose announced length is larger is refused before its body is read; otherwise the bytes are
  counted as they arrive and the transfer is cancelled when the limit is passed. Such a reply is
  not tried again.
- **Only clear answers are stored:** result 1 and result 9. A reply without the
  `publishedfiledetails` list, or one that answers none of the ids asked for, is a failed request
  (exit code 5). An id the reply leaves out, or answers with another result, gets no record:
  what was stored before stays, and the id is asked again next time (`metadata refresh` counts it
  as "without a clear answer" and ends with exit code 2).
- **Result 9** (removed, hidden, private or friends-only: the keyless API cannot tell them apart)
  is stored as not found and keeps the title and size of an earlier answer.
- **Sizes** outside 0 to 1 TiB are not taken (stored as unknown), and the plan treats a stored size
  outside that range the same way, so no sum can overflow.
- **Collections:** unfolded in `sortorder`, collections inside them followed three levels deep.
  A hidden or friends-only collection answers with result 9.
- **Previews** are fetched only with `--previews`, only over https from a host ending in
  `steamusercontent.com`, `steamstatic.com` or `akamaihd.net`, at most 8 MiB each, and must be PNG,
  JPEG, GIF or WebP by their first bytes. The cache is limited (256 MiB, `--preview-cache-mib`);
  the oldest files go first.
- **Offline:** answers are stored batch by batch. Every other command works without a network.

## Wanted lists

`wanted import` reads, by content (not by file name):

| Source | How it is recognised | What is taken |
|---|---|---|
| Safari "Page Source" (HTML) | starts like an HTML document | ids in page order, titles, "Showing a-b of N" |
| Safari "Web Archive" | a property list (binary or XML) with `WebMainResource` | the same, plus the list and page number from the saved address |
| text | anything else | one id or address per line; `#` and `//` comments; `workshop_download_item 431960 <id>` lines |
| `--collection <id or address>` | | the collection through the Web API |

Page layouts: a collection (`div.collectionItem` with `id="sharedfile_<id>"`), favourites and own
files (`a.ugc[data-publishedfileid]`), subscriptions (`div.workshopItemSubscription`). The list a
page belongs to comes from `var paramsGET = {…}` in the page or from the address in a web archive;
a page that does not say (the default "own files" view) needs `--kind`. Several pages of one list
are joined in page order, whatever the order of the files; the total the pages announce is
compared with what was found, missing pages are named, and an incomplete import ends with exit
code 2. The sign-in page is recognised and refused. Nothing of a saved page is stored except ids
and titles (a page saved while signed in holds a session id; it is never copied anywhere).

A list keeps the order of its source. Importing a `favourites` list also marks those items as
favourites, in the same order (`--no-favourites` turns that off). `--append` adds to a list;
without it the list is replaced.

For the window's tab «Мастерская» (increment 4): `LibraryStore.wantedLists(containing:)` names the
lists that hold one Workshop id (with the counts of each whole list; nothing for a text that is no
id). The tab keeps its own list, `browser` (kind `custom`), filled one id at a time with
`saveWantedList(…, append: true)`; it is an ordinary wanted list in the plan and in the commands.

`wanted plan` gives totals by kind and a table of everything that is wanted and not in the library,
with the running sum of sizes and what fits. A Workshop id that the API answers with result 9 is
**not public** (`priv` in the table) when it is on one of the owner's own lists (subscriptions,
favourites, own files): it may be his private or friends-only item, which his signed-in Steam can
still download, so it stays in the download lists and the plan says so. On other lists only
(a collection, a hand-made list) it counts as gone. Orders: `favourites-first` (favourites, then the rest;
inside each scenes, web, video; smallest first), `size`, `list`. The budget is free space minus the
floor (5 GiB) minus 827 MiB for the base installation while it is not imported; a row that does not
fit is passed over and later, smaller rows can still fit. Sizes come from `file_size` of the
Workshop metadata, so run `metadata refresh` first.

`wanted commands` writes what to type or run, skipping what is in the library and what counts as
gone; not-public items of the owner's lists are included (their size is unknown, so `--fits-only`
leaves them out):

- `--format console` (default): `workshop_download_item 431960 <id>` per line (`--command download_item`
  for the other client command).
- `--format steamcmd`: script files `we-items-NNN.txt` of 50 items (`--per-file`) in the shape of
  `docs/03-library-recovery.md` section 7.3. The `login` line holds the placeholder
  `YOUR_STEAM_LOGIN`; no account name, password or code is ever written.

## Commands

```
driftglass-library [--library <folder>] [--steam-root <folder>] [--min-free-gib <n>] [--json] <command>

status
list   [--kind K]… [--tag T]… [--favourite] [--collection NAME] [--rating R]… [--present | --missing] [--origin O] [--sort S] [--limit N]
search <text> [the same filters]
info <key>          tags
import <folder>… [--workshop-id ID] [--quick] [--copy] [--force]      an item folder, or a base installation (has assets/shaders)
remove <key>… [--forget]      remove --base
rescan [<key>…]
verify [<key>…] [--base] [--quick]
favourites [list | add <key>… | remove <key>…]
collections [list | create N | delete N | rename OLD NEW | show N | add N <key>… | remove N <key>…]
history [list [--limit N] | add <key> [--display ID] | clear]
settings show <key> | reset <key>
settings set <key> [--volume 0..1] [--muted on|off] [--rate 0.25..4] [--scaling fill|fit|stretch|center] [--background "r g b"]
                   [--flip on|off] [--fps 10..120] [--engine NAME|auto] [--unset-option OPTION]…
                   [--network on|off] [--property name=value]… [--unset name]…
playlists [list] [--displays] | show N | show --display UUID | delete N | delete --display UUID | rename OLD NEW
playlists save N --from-display UUID | save N [settings] [<key>…] | save --display UUID [settings] [<key>…]   [--day-ends F,…]
playlists load N --display UUID
playlists create N [--from-collection C] [--order sequence|shuffle] [--mode timer|daily|manual|logon|daytime|weekday] [--interval S]
                   [--times HH:MM,…] [--transition none|fade] [--transition-seconds S] [--begin-first on|off] [--intro on|off]
                   [--change-on-video-end on|off] [--change-while-paused on|off]
playlists set N [the same settings]      playlists add N <key>… [--repeat] | remove N <key>… | move N <key> <position from 1>
filters [get] | filters set [--state JSON] [--reset] [--sort S] [--descending on|off] [--on G:TAG]… [--off G:TAG]… [--only TAG]… [--not-only TAG]…
                            [--view small|medium|large] [--per-page 50|100|200]
filters page [--page N] [--search TEXT] [--favourites] [--collection NAME]            (all of it: "Schema 8", "Commands")
steam scan [--quiet-seconds N] [--depot-quiet-seconds N]
steam import [<id>…] [--no-base] [--include-removed] [--quiet-seconds N] [--depot-quiet-seconds N] [--quick] [--copy] [--force]
steam watch [--interval N] [--quiet-seconds N] [--depot-quiet-seconds N] [--duration N] [--passes N] [--quick] [--copy]
steam client
subscriptions [list] [--state S]…      subscriptions sync
downloads [list] [--all] [--no-sync]   downloads add <id>… [--display ID]   downloads cancel <id>…
wanted import <file>… [--list NAME] [--kind K] [--append] [--no-favourites]
wanted import --collection <id or address> [--list NAME] [--as-collection NAME]
wanted lists | show <list> | delete <list>
wanted plan [--list NAME]… [--order O] [--floor-gib N] [--free-gib N] [--base-reserve-mib N] [--all-rows]
wanted commands [--format console|steamcmd] [--list NAME]… [--order O] [--fits-only] [--limit N] [--command C] [--per-file N] [--install-dir D] [--out D]
metadata refresh [<id>…] [--all] [--stale-hours N] [--previews] [--preview-cache-mib N]
metadata show <id>
```

`--sort` takes `relevance`, `title`, `added`, `size` and `recent` (most recently applied first, by
the history; what was never applied follows by title).

`--json` prints one JSON document per command (`steam watch`: one object per line per event).
`steam watch` ends on Ctrl-C after the look it is in; a second Ctrl-C ends it at once.

| Exit code | Meaning |
|---|---|
| 0 | done |
| 1 | failed; the reason is on standard error |
| 2 | partly done, or a check found problems: a download still waiting, an item that failed among several, a list with lines that are not ids or with missing pages, a verification that found a difference, ids the Web API gave no clear answer for |
| 3 | not found: an item key, a list, a collection, a Workshop id that Steam has not downloaded, the Steam folder, a folder to import |
| 4 | an import was refused for lack of free space |
| 5 | a request to the Steam Web API failed |
| 6 | a path inside a Steam folder that is not on the allow-list (as a source, as the library root, as an output folder) |
| 7 | another process holds the import lock |
| 64 | wrong usage |

### The first real run (for the coordinator)

```
L="$(mktemp -d)/library"                                   # a trial root; drop --library for the real one
.build/debug/driftglass-library --library "$L" steam scan
.build/debug/driftglass-library --library "$L" steam import
.build/debug/driftglass-library --library "$L" list
.build/debug/driftglass-library --library "$L" verify
# the owner's lists, once he has saved them (docs/03-library-recovery.md, steps 2 and 3):
.build/debug/driftglass-library --library "$L" wanted import content/steam-export/fav-*.html
.build/debug/driftglass-library --library "$L" wanted import content/steam-export/subs-*.html
.build/debug/driftglass-library --library "$L" metadata refresh
.build/debug/driftglass-library --library "$L" wanted plan
.build/debug/driftglass-library --library "$L" wanted commands --fits-only
```

Downloads made by SteamCMD on an external disk (`docs/03-library-recovery.md` section 7.3) land in
`<force_install_dir>/steamapps/workshop/content/431960/<id>/`; name that folder as the Steam root
(`--steam-root "/Volumes/DISK/wallpaper-engine"`) and the bridge treats it like any Steam folder,
while the real Steam folder of the account stays guarded. The base installation that SteamCMD's
`app_update` writes (`assets` directly under the install folder) is imported with
`import "/Volumes/DISK/wallpaper-engine"`. The row installed by the Steam client itself under
`steamapps/common/wallpaper_engine` is found by `steam scan` since increment 11 ("The Steam
client's Workshop", "The base").

## Using the library from Swift

```swift
import LibraryKit

let store = try LibraryStore(root: LibraryPaths.defaultRoot)
var query = ItemQuery()
query.text = "forest"
query.kinds = ["scene"]
query.presence = .present
for item in try store.search(query) {
    let folder = store.folder(of: item)          // what the agent's `set` takes
    let preview = store.previewURL(of: item)
    _ = (folder, preview)
}
try store.addFavourite(key: "123456")
try store.recordApplied(key: "123456", display: "1")
var settings = try store.settings(key: "123456")
settings.networkAllowed = true
try store.saveSettings(settings)

var importer = SteamImporter(store: store, bridge: SteamBridge())
let (_, events) = importer.pass(requireStable: false)      // what `steam import` does
```

`LibraryStore` is `Sendable`; every method takes the store's lock for as long as it runs (an
import holds it until the copy is verified, so a caller with a user interface keeps library work
on one queue of its own, as `Packages/DriftglassApp` does). The assets folder for scene hosts is
`store.paths.baseAssets`.

Added for the window app (increment 3), all covered by `AppSupportTests.swift`:

| Call | What it does |
|---|---|
| `importVideoFile(from:options:)`, `LibraryStore.isVideoFile(_:)` | A bare video file as a local item with a generated `project.json` (see "Item keys"); the free-space floor and the "source changed" check apply as for a folder |
| `ItemQuery.Sort.recent` | The order "recently used" |
| `lastApplied()` | Item key to the moment it was last applied |
| `dropWanted(workshopID:)` | Takes an id off every wanted list (the row stays until `remove(key:forget:)`) |
| `refreshMetadata(…, progress:)` | The same call, reporting ids asked so far and the total after every batch |
| `fetchMissingPreviews(ids:client:previewLimitBytes:stopAfterFailures:progress:)` | Fetches the preview images the stored metadata names and the cache lacks, without asking the Web API again; stops after three failures in a row (without a network every image would wait through its retries) |

Added after the review of the window app, covered by `AppReviewFixTests.swift`:

| Call | What it does |
|---|---|
| `ImportOptions.folderNameRule` | `.trusted` or `.confirmed`: whether the name of a folder alone makes it a Workshop item (see "Item keys") |
| `recoverLeftovers(lockTimeout:)` | Clears up after an import or removal that was cut short: removes the staging and trash folders of processes that no longer exist and registers complete item folders that have no row. It does not read the items that are already registered (that is `rescan`), so it is cheap when there is nothing to do. With the default timeout of 0 it throws `busy` and touches nothing while another process holds the import lock |
| `isWritingFiles` | True while this store object copies or deletes files (it holds the import lock). Never waits for the store: a program asks it before it ends |
| `item(relativePath:)` | The item whose files lie at a place below the root (`items/<key>`, `base/projects/<group>/<name>`): how a folder is led back to its key, stock wallpapers included |
| `keysWithSettings()`, `collectionNames(holding:)` | What the owner made for an item that goes when its row is forgotten: for the question a program asks before `remove(key:forget: true)` |
| `SteamImporter.pass(…, onlyPaths:)` | A pass restricted to the downloads in the named folders (the base depot too). The bridge's decision is applied as in any pass: a folder that is still arriving gives a `waiting` event and is not imported; a named folder counts as asked for, like a named id. For a Steam folder that a person added by hand |

Added for increment 4 (playlists and playback options), covered by `PlaylistTests.swift`. These
calls act on the **saved** playlists and keep their meaning since schema 8; what is new (the
playlist of a display, entries, repeats) is under "Schema 8":

| Call | What it does |
|---|---|
| `ItemSettings.muted`, `.options` (`PlaybackOptions`), `.engine` | The sound switch, the playback options and the scene engine of one wallpaper; `saveSettings` refuses a value the agent would refuse (`PlaybackOptions.validate`), an engine name that is not a short word, and `auto` as a name (auto is the absence of one) |
| `playlists()`, `playlist(name:)`, `requirePlaylist(name:)` | The playlists with their settings, the number of items and how many of them have files |
| `createPlaylist(name:settings:)`, `renamePlaylist(from:to:)`, `deletePlaylist(name:)`, `updatePlaylist(name:settings:)` | Names are unique without regard to case in any script. `PlaylistSettings.validated()` checks the ranges of the contract, writes times as "HH:MM" in clock order, each once, and refuses `daily` without a time |
| `items(inPlaylist:)`, `keys(inPlaylist:)`, `addToPlaylist(name:keys:)`, `removeFromPlaylist(name:keys:)` | The wallpapers in order, one per entry; new ones go to the end; one that is already there is not added again; removing takes every entry of the wallpaper and returns the number of entries |
| `movePlaylistItem(name:key:to:)`, `reorderPlaylist(name:keys:)` | The first entry of a wallpaper to a place counted from 0 (past the end is the end), or a whole new order that must name every entry once (a wallpaper that is there twice is named twice) |
| `playlistNames(holding:)` | For the question a program asks before a record goes for good |
| `LibraryStatus.playlistCount` | In `status` |

## «Перенести с Windows…» (increment 9)

The owner copies files of his Windows PC to this Mac in any way he likes and chooses one or
several folders or files. The shapes of the Windows files and their sources: `NOTES.md`, "Windows
files". Code: `WindowsTransfer.swift` (types, walk, scan, transfer), `WindowsConfig.swift`
(`config.json`, conversion of values), `WindowsLayout.swift` (names only; opens nothing).

```swift
let scan = try store.windowsScan([folderA, fileB])                 // read only; a value to show
let result = try store.windowsImport([folderA, fileB], options: WindowsTransferOptions(),
                                     progress: { step in … },      // WindowsTransferProgress, on the caller's thread
                                     shouldCancel: { flag.isSet }) // asked between items
// result.selection[result.recommendedSelection] is what «Поставить, как было на Windows» applies; nothing applies it here
```

Both run synchronously on the caller's thread (the window keeps library work on its own queue).
`windowsImport` scans again first; it throws only for a database or argument failure, everything
else is in the result. `WindowsTransferOptions`: `floorBytes` (6 GiB), `maximumDepth` (12),
`maximumFolders` (50 000), `configUser` (the Windows user to take when `config.json` holds
several; default the one with the most settings), `verification` (`.full`), `allowClone`,
`maximumConfigBytes` (16 MiB), `maximumManifestBytes` (8 MiB).

**What is recognised**, anywhere below a chosen folder down to `maximumDepth`: a folder named
`steamapps`; its `workshop` folder; a folder named `431960` of item folders (`content/431960`, or a
bare one; `workshop/downloads/431960` and `temp` are unfinished downloads and are named, not used);
Wallpaper Engine's folder (named `wallpaper_engine`, or holding `config.json` with `assets` or
`projects`, or `assets` and `projects`) with `config.json`, `assets` (a base installation when it
has `shaders`), `projects/myprojects/*` (own projects), `projects/defaultprojects/*` (stock),
`projects/backup/<id>` (Workshop items); parts of that folder copied without the rest: a folder named
`projects` (holding `myprojects`, `defaultprojects` or `backup`), `myprojects` or `defaultprojects`
anywhere, `projects/backup` (each a place of kind `wallpaper-engine`); any `config.json` and
`appworkshop_431960.acf`; a folder with `project.json` chosen as it is or directly inside a chosen
folder (an own project when it lies in `myprojects`). A folder whose `project.json` describes a
wallpaper is an item folder even when it also holds a `config.json` and `assets` (a web wallpaper);
one that lies deeper where no items are looked for is named (`unsupported`: choose it as it is).
Below `steamapps` the walk enters only `workshop` (in it `content/431960`, `downloads`, `temp`) and
`common/wallpaper_engine`: the folders of other games never use up `maximumFolders`. The walk keeps at
most 200 notes of one code and counts the rest in one more note. Chosen files: `config.json`, the
acf.

**What is never done.** Nothing outside the chosen trees is opened: symbolic links below a chosen
folder are never followed (`symbolic-link`), a chosen path is resolved once. Nothing is written
into the chosen trees or removed from them (the tests compare a snapshot before and after). A
chosen folder inside a Steam folder of this Mac or inside the library is refused (`inside-steam`,
`inside-library`); a folder that holds one is walked and that one is left out. Both are decided on
canonical paths, where `PathTools.canonical` writes `/System/Volumes/Data/<path>` as `/<path>` when
both name the same folder (`realpath` keeps the Data volume's spelling, which passed every text
comparison before), and by device and inode as well (the library, the Steam folders, and for a
chosen folder every folder above it). In a copied Steam
installation `userdata` (always), `config`, `appcache`, `htmlcache`, `logs` and `dumps` (beside a
`steamapps`) are not entered (`private-folder`). `config.json` is read up to 16 MiB, the acf up to
8 MiB, `project.json` up to 4 MiB, each with `O_NOFOLLOW` and only as a regular file; the JSON
parser (WEKit) and the KeyValues parser have nesting limits (64), so a deeply nested file is
`not-parsed`, never a crash. Paths inside `config.json` are names only (`WindowsItemReference`).

**`WindowsScan`** (Codable; field names are the JSON of `windows scan`):

| Field | What |
|---|---|
| `roots` | the chosen paths, canonical |
| `places` | `{kind, path}`: `steam-library`, `workshop-folder`, `item-folders`, `wallpaper-engine`, `config`, `workshop-manifest`, `item-folder` |
| `config` | `{path, user, users, version, hasInstalledFilter, tileSize, resultsPerPage}` of the `config.json` used (identical copies count once; of different ones the newest); the last three since schema 8: whether it holds the state of «Установлено», and its tile and page size when they are values the window offers |
| `items` | `Item {reference, origin (workshop/own/stock/loose), workshopID, folderName, path, title, kind, sizeBytes, fileCount, estimatedBytes, libraryKey, usedByConfig, plan, order}`; `plan`: `copy`, `in-library`, `with-base`, `duplicate`, `does-not-fit`, `unusable`; `order` from 1 for `copy` |
| `base`, `libraryHasBase` | `{path, sizeBytes, fileCount, estimatedBytes, stockCount, plan (copy/in-library/does-not-fit)}` |
| `subscriptions` | `{manifests, count, inLibrary, inChosenFolders, toDownload, installedNotSubscribed}` |
| `playlists` | `{name, itemCount, availableAfter, wantedAfter, leftOut, mode, existsInLibrary, fromMonitor}` |
| `settings` | `{wallpapers, availableAfter, waitForDownload, presets}` |
| `selection` | `{layout, entries: [{monitor, location, reference, title, playlist, availableAfter}], recommended}` |
| `space` | `{freeBytes, floorBytes, copyBytes, copyCount, notFittingCount, notFittingBytes}` |
| `notes` | `WindowsNote {code, path, subject, text}`: everything not understood or not used, each with its reason |
| computed | `workshopItemCount`, `ownProjectCount`, `stockCount`, `inLibraryCount`, `foundAnything` (not in the JSON) |

`reference` is `workshop:<id>`, `own:<folder>`, `stock:<folder>` or `loose:<path>`; it names the
item in the scan, in `WindowsImportResult.copied` and in note subjects. `estimatedBytes` is what the
copy takes from the free space: 4 KiB per entry when the files can be cloned on the library's
volume, else their size as well.

**The transfer.** Order, each group smallest first: the base installation (when the library has
none; only `assets`, `projects/defaultprojects` and `projects/templates` are copied, not the own
projects or the backup), then what the playlists and monitors use, then own projects, then the
rest. Before every copy the free space is read; a copy that would leave less than `floorBytes` is
passed over (`does-not-fit`) and smaller ones after it can still go (the same rule as the plan).
Workshop items are imported keyed by their id (`ImportOptions.workshopID`); own projects as local
items (`ImportOptions.asLocalItem`, new: the folder becomes a local item whatever its name or
`project.json` says, a `workshopid` it names is kept as the link); loose folders (not named by a
Workshop id that a `431960` or `backup` folder or their `project.json` confirms) as local items too,
so that the owner's copy never takes a Workshop item's key. A Workshop item the library holds already is not copied again. Then:

- **the wanted list `windows`** (kind `subscriptions`, appended to): the acf's subscriptions in
  file order (`subscribedby` present and not 0), Workshop items that did not fit, failed or were
  cancelled, and Workshop items the playlists and monitors name that the library lacks. The download
  plan covers what is not here.
- **playlists**: one saved playlist per playlist of `general.playlists`, and per copy loaded
  on a monitor that is not one of them (`LibraryStore.windowsPlaylists`, which the scan and the
  transfer share). A monitor's copy that is the saved playlist of its name (the same items, day
  markers and presets, and settings that come out the same here) is that playlist. One that
  differs (a loaded playlist changed without «Сохранить») is carried as a playlist of its own,
  «<name> (Monitor0)», and the monitor's entry of `selection` names it, so that «Поставить, как
  было на Windows» plays what Windows showed; a second monitor with the same changed list shows
  the one already carried. Two playlists of the file whose names differ only by case (one name
  here) are both carried, the later one as «<name> (2)». Each such name is announced by a note
  `approximated` whose subject is the new name, in `scan.notes` and in `skipped`. Since schema 8
  a playlist that is made is Wallpaper Engine's, entry for entry: the items in their order **with repeats**, the `preset` name of an
  item, the day markers (`daytimeend`) of the mode `daytime`, and every mode as its own
  (`timer`, `never` → `manual`, `logon`, `daytime`, `dayofweek` → `weekday`) with `beginfirst`,
  `playintro`, `videosequence` and `updateonpause`. A Workshop item without files stays in it as a
  wanted row; an own project or stock wallpaper the library lacks and a path that names no item
  are left out and named, and in the mode `daytime` the time of a left-out item goes to the entry
  before it (`[A until 06:00, X until 12:00, B until 18:00, C]` without X: A until 12:00), named
  `approximated`; a left-out first item has no entry before it, so its time goes to the one after
  it, named too. A day-of-week playlist that loses an item shares the week anew among the
  entries that remain (`weekdaySpans`), so every entry behind the gap plays on other days: one
  note `approximated` names each of them («entry 2 (<key>): day 3 on Windows, day 2 here»; days
  counted 1 to 7 from the first day of the week; for a playlist that held more than seven on
  Windows the days there are not known and the note says only that the week is shared anew).
  Nothing else of a time-of-day or day-of-week playlist is approximated. A day-of-week playlist
  keeps its first seven entries and any playlist its first 1000 (the rest named `unsupported`);
  the scan applies the same limits to a playlist that will be made (`leftOut`, and the same
  note in `scan.notes`), so that it promises what the transfer does. A playlist none of whose items is known is not made. A playlist of that
  name that exists keeps its settings and its entries and gets the wallpapers it lacks, each
  once, at the end (`kept-existing`; a repeat is then named `duplicate`). What the transfer put
  into a playlist is recorded in `meta` (`windows.playlist.<name>`): a later run does not make
  again a playlist it made and the owner deleted, and does not add again an item it added and he
  removed (both `kept-existing`); an item it never added (an own project that did not fit before)
  is still added. An entry that names a preset the wallpaper does not have here keeps the name
  and is named (`approximated`). Still approximated and named: a delay outside 10 s to 24 h, a
  transition time outside 0.2 to 5 s (whatever the number: `1e30` is named, not a crash), a
  transition effect other than fade (becomes a fade), an unknown mode (a timer). More than 5000 items in one playlist of the file: the rest are not read.
- **saved settings**: for each wallpaper with values that the library holds and that has no saved
  settings yet, the values of the recommended monitor (others named): declared properties
  converted to their types, the panel's options to `PlaybackOptions`, `volume` to the loudness (the
  sound switch stays unchosen). Since schema 8 `wcc_v` and `wcc_amt` become `filter` and
  `filterStrength`, `audioprocessing` becomes `audio`, and the numbers `alignmentposition`,
  `alignmentx`, `alignmenty`, `alignmentz` become `position`, `panX`, `panY`, `zoom`; `alignment`
  0, 2, 3 are `fill`, `stretch`, `center`, and **1 and 4 stay named, not carried** (`unsupported`). A wallpaper not downloaded yet is named `waits-for-download`:
  running the transfer again after the download carries its settings over. Settings the owner made
  in Driftglass are never replaced (`kept-existing`).
- **presets** (`wpresets`, `wallpaperpresets`) become Driftglass presets of the same name (an
  existing one is kept; an empty name becomes «Пресет с Windows»). Values that do not fit are named
  one by one (`value-refused`); `alignment` 1 and 4 (`unsupported`) and properties the
  wallpaper does not declare (`not-declared`, panel keys left out) in one note per preset.
- **the state of «Установлено»** (schema 8): `general.browser.filterinfo.installed` (the filter
  column with the order and its direction; «Показать только» is not carried, Wallpaper Engine
  forgets it at every start), `viewiconsize` and `resultsperpage`. Each is written once, by the
  first transfer that finds it, and only while the library still has its default; what he set here
  is kept and named once (`kept-existing`). `browserCarried` names what was written. The Workshop
  tab's state is not carried (its age question is asked here).
- **the selection per monitor** is returned (`selection`, `recommendedSelection`, `layout`), never
  applied.

Running it again with the same files adds nothing: items are `in-library`, the wanted list adds no
id twice, playlists exist, settings and presets are kept. `cancelled` stops the copies between two
items; what was copied stays, and the wanted list, playlists and settings are still recorded (they
copy nothing). `isComplete` is false when anything did not fit, failed or was cancelled.

**`WindowsImportResult`**: `scan`, `base` (`ImportResult`), `copied` (`{reference, key, action,
title, sizeBytes, notes}`), `wantedList` (`WantedImportSummary`), `playlists` (`{name, created,
added, wantedRows, leftOut}`), `settingsSaved` (item keys), `presetsSaved`, `selection`
(`{monitor, location, itemKey, playlist, available}`), `recommendedSelection`, `layout`,
`browserCarried` (`filter`, `tile-size`, `page-size`: what of the state of «Установлено» was
written now), `skipped` (`WindowsNote`), `cancelled`, `isComplete`.

**`WindowsTransferProgress`**: `phase` (`scanning`, `base`, `items`, `wanted-list`, `playlists`,
`settings`, `finished`), `done` of `total` (the base counts as one), `current` (title), `bytesDone`
of `bytesTotal` (estimates).

**`WindowsNote.Code`** (raw values as in JSON): chosen paths `not-found`, `inside-steam`,
`inside-library`, `overlapping`, `nothing-recognised`; the walk `symbolic-link`, `private-folder`,
`no-project`, `not-an-id`, `too-large`, `unexpected-type`, `unreadable`, `not-wallpaper-engine`,
`not-parsed`, `other-user`, `another-config`, `not-read`, `duplicate`, `walk-limit`; `config.json`
`unknown-reference`, `unsupported`, `not-declared`, `value-refused`, `approximated`; the transfer
`already-in-library`, `does-not-fit`, `failed`, `cancelled`, `missing-after-transfer`,
`waits-for-download`, `kept-existing`. `subject` is an item reference, a playlist name, a monitor
key, `<key>.<property>` or `<key>:<preset>`; `text` is English.

Also added: `WindowsItemReference.from(windowsPath:)`; `WorkshopManifest.subscribed`,
`installedOrder`, `detailsCount`.

## The download plan in batches (increment 9)

- `CommandOptions.commandsPerLine` (1 to 50): console lines of up to N commands joined by `"; "`
  (`LibraryStore.batchSeparator`). `DownloadCommands.batches` holds each line with its ids
  (`Batch {number, workshopIDs, line}`); `commandsPerLine` 1 gives the text of before.
- `ConsoleCalibration {mode (unknown/batches/single), decidedAt, evidence, lineLimit}`, kept in
  `meta`; `commandsPerLine` is 3 (`trialBatch`) while unknown, `lineLimit` or else 50
  (`maximumBatch`) for batches, 1 for single. `store.consoleCalibration()`,
  `setConsoleCalibration(_:evidence:lineLimit:)`, `resetConsoleCalibration()`.
- `store.checkConsoleBatch(workshopIDs:copiedAt:bridge:)` reads `workshop_log.txt` through the
  bridge (`SteamBridge.workshopLogSignals()`, the last 256 KiB) for `Download item <id> requested by
  app` stamped at or after the second of the copy and returns `ConsoleBatchCheck {workshopIDs,
  copiedAt, seen, missing, outcome, calibration, changed}` (the ids each once, in order);
  `outcome`: `batches` (every id seen; or only the first k, 2 <= k < all, in order: the console cut
  the line, and `lineLimit` k is stored, never raised by a later line), `single` (only the first;
  or, while unknown, `failedTrialsForSingle` (2) trial lines of different copies of which none was
  requested `trialPatienceSeconds` (600) after the copy: the joined line may be refused as a whole,
  and one command per copy always works; `seen` is then empty), `nothing-yet`, `inconclusive` (some
  but neither only the first nor the first few in order, or fewer than two different ids), `no-log`;
  only the first two change what is stored (`changed` also when the limit changed).
  `LibraryStore.judgeConsoleBatch` is the decision from one line without reading or storing
  anything (it does not count failed trials).
- `store.downloadProgress(plan:bridge:since:)` and `downloadProgress(workshopIDs:signals:since:)`:
  `DownloadProgress {workshopID, state, requestedAt, eventAt, result}` with `state`
  `not-requested`, `requested`, `downloading`, `downloaded` (OK in the log, not imported yet),
  `imported` (the library holds it), `failed` (`result` is the log's text). A request after the
  last start or result is a new attempt (`requested`).
- `SteamAddresses`: `console`, `subscriptionsPage`, `favouritesPage` (through `steam://openurl/`),
  `communityFilePage(_:)`, `isAllowed(_:)`: the only steam:// addresses the window may open.

## Commands of increment 9

```
windows scan   <folder or file>... [--user <Windows user>] [--floor-gib N]      always prints the WindowsScan as JSON; 3 when nothing was recognised
windows import <folder or file>... [--user <Windows user>] [--floor-gib N] [--quick] [--copy]
               text summary, or the WindowsImportResult with --json; 4 when something did not fit, 2 when something failed or was cancelled
wanted commands ... [--per-line N|auto]
wanted console [show] | check --since <time> <id>... | set batches|single|unknown | reset
wanted progress [--list NAME]... [--since <time>]        <time>: seconds since 1970 or ISO 8601
```

## Schema 7 (increment 11, round 1, as amended on 2026-12-02)

| Table or column | What | Columns and values |
|---|---|---|
| `downloads` | one row per Workshop id the library is waiting for; the Steam client downloads, the row follows it | `workshop_id` (PK), `state` (`pending-subscribe`, `waiting`, `downloading`, `importing`, `done`, `failed`, `cancelled`), `origin` (`client`, `sync`), `reason_code` (for `waiting`: `steam` or `row`; for `failed`: `access-denied` or the client's result as a word, e.g. `no-connection`; for a `cancelled` row that ended because the copy was removed here: `removed-here`), `reason_text`, `bytes_total` (the Workshop's size when known), `bytes_done` (always NULL today: the client states no number and preallocates), `requested_at`, `started_at`, `finished_at`, `apply_display` |
| `subscriptions` | the owner's subscriptions as far as the library knows them | `workshop_id` (PK), `state` (`subscribed`, `pending-subscribe`, `pending-unsubscribe`, `unsubscribed`, `gone`), `time_subscribed`, `last_seen`, `source` (`client`, `wanted`) |
| `items.installed_manifest` | the manifest of the files our copy was made from, as the client's Workshop manifest named it at the import | NULL: not known |
| `workshop_metadata` | what the Workshop's public pages say beyond the keyless API | `hcontent_file`, `star_rating` (REAL; -1: not rated), `total_votes`, `num_comments`, `num_children`, `author_name`, `short_description` |
| `meta` | the Workshop tab | `browser.filterinfo.workshop` (JSON in Wallpaper Engine's own shape; `WorkshopFilterDefaults.json`: both categories, every type but Application, only Everyone, every resolution, every genre but Unspecified, sort `trend_year`), `browser.agegateconfirmed` (`0`/`1`); any other `browser.` key of the window through `browserValue` / `setBrowserValue` |
| `meta` | following the client | `client.absent` (JSON, Workshop id to the seconds of the first look that missed it in the client's list; see "Rules"), `base.row_digest`, `base.buildid` |

The contract's `attempts` and `next_attempt_at` are not there: the amendment dropped them with the
queue. The step seeds `subscriptions` from the wanted lists of kind `subscriptions` (`subscribed`,
`source` `wanted`, no date).

**Step 7 loses nothing**, proven twice. (1) `SchemaSevenTests.aDatabaseMadeByTheCommitted0100CodeOpensAndLosesNothing`
carries the SQL dump of a library written by the committed 0.10.0 code (`git archive HEAD` of
`Packages/LibraryKit` and `Packages/WEKit` at `0f543e5`, built in a scratch folder; what was put
into it is in the comment above the dump): every table of before has the rows of before, the item
rows are identical, and settings, favourites, collection, playlist, history, preset, wanted lists
and metadata read back through the store. (2) A throw-away clone of the owner's database
(`content/real/owner-library-clone/library.sqlite`, `cp -c`): row counts of all 18 tables before
and after in `NOTES.md`, "Schema 7 on the owner's database".

`WorkshopFileDetails` carries the seven new values (`hcontentFile`, `starRating`, `totalVotes`,
`numComments`, `numChildren`, `authorName`, `shortDescription`); `saveMetadata` writes them and
keeps a stored value when a later record leaves it nil. `LibraryItem.installedManifest`.
`store.workshopFilterInfo()` / `setWorkshopFilterInfo(_:)` (the JSON text as it is; an object is
required), `store.ageGateConfirmed()` / `setAgeGateConfirmed(_:)`.

## The Steam client's Workshop (increment 11, round 1)

The program never downloads Workshop content. With the row of app 431960 installed in the client's
library the client keeps the owner's subscriptions itself: it lists them in
`appworkshop_431960.acf`, downloads new ones, updates changed ones and writes what it does into
`workshop_log.txt`. LibraryKit reads that and follows. Code: `ClientWorkshop.swift` (reading),
`ClientStore.swift` (the two tables, the sync, the session), `SteamWatch.swift` and
`Importer.swift` (arrivals, updates, the row as a base).

### What the window calls

```swift
let client = ClientWorkshop(steamRoot: SteamGate.defaultSteamRoot)       // read-only; default: asks the process table for steam_osx
var session = ClientWorkshopSession(store: store, client: client)       // keep it: it remembers the last look for "stable"

// every few seconds while the window is open (on the library queue; an import may take long)
let pass = try session.pass()                // requireStable: true, as `steam watch`
pass.snapshot                                // ClientWorkshopSnapshot: the look itself
pass.sync                                    // ClientSyncSummary: what changed in subscriptions and downloads
pass.sync.arrived                            // [DownloadJob] that reached `done` now; one with `applyDisplay` is to be applied there
pass.events                                  // [SteamImportEvent] of this pass (imported, replaced, waiting …)
pass.jobs                                    // [DownloadJob] not done and not cancelled: the rings on the tiles

// the status bar and «Настройки»
let state = ClientWorkshopState(snapshot: pass.snapshot)     // or init(snapshot:row:) with a SteamRowReport
state.steamRunning; state.row.installed; state.jobs.filter { $0.state == .downloading }.count

// «Подписаться» (then the window opens steam://url/CommunityFilePage/<id> on his click)
let job = try store.requestSubscribe(workshopID: id, applyDisplay: displayID)    // DownloadJob, state pending-subscribe
// «Отменить загрузку»
try store.cancelDownload(workshopID: id)
// «Отписаться», after his confirmation (then the window opens the item's page)
try store.requestUnsubscribe(workshopID: id)                                     // SubscriptionRecord, state pending-unsubscribe
// «Удалить копию» of an item marked «отписано в Steam»
try store.remove(key: id)

try store.subscriptions()                    // [SubscriptionRecord], newest first; states: filter
try store.subscription(workshopID: id)       // one, or nil
try store.subscriptionCounts()               // SubscriptionCounts
try store.downloads(activeOnly: true)        // [DownloadJob]
try store.download(workshopID: id)
try store.clearFinishedDownloads()
try store.setSubscriptionState(workshopID: id, .gone)        // for the catalogue (result 9), or to take a pending state back
```

Also for the window: `store.browserValue(_:)` / `setBrowserValue(_:_:)` keep a value under one of
Wallpaper Engine's `browser.` keys (`browser.lastselectedmonitor`) in the library's `meta` table
(only names of that family pass). `SteamAddresses` holds the whole list of steam:// addresses of
the contract: beside the four of `isAllowed`, `SteamAddresses.exit` (`steam://exit`),
`isOpenURL(_:)` / `openURL(path:query:)` for the `openurl` family of rule 5, and
`isAllowedForClient(_:)` for all of them together (`isAllowed` keeps its meaning).

Everything is synchronous and takes the store's lock; `session.pass()` copies files when something
arrived. Without a Steam folder, without the client's manifest or without the row every call still
works and says so (`snapshot.steamRootExists`, `manifestRead`, `row.installed`).

### Types (Codable; the field names are the JSON of the commands)

**`ClientWorkshopSnapshot`**: `steamRoot`, `steamRootExists`, `steamRunning` (a `steam_osx` process
exists), `takenAt`, `manifestRead`, `items` (`Item {workshopID, listed, installed, sizeBytes,
manifest, timeUpdated, latestManifest, updateDue}`; `listed`: the id is in `WorkshopItemDetails`,
the client keeps it for the account; `installed`: it is in `WorkshopItemsInstalled`),
`needsDownload`, `needsUpdate`, `row` (`Row {manifestPresent, installed, settled, stateFlags,
buildID, installDir, folderPresent, hasBase}`), `logRead`, `log` (`ClientWorkshopLog.Summary`),
`downloadFolders` (`SteamGate.DownloadFolder {workshopID, fileCount, bytes, newestChange}`),
`notes`; computed `listedIDs`, `item(_:)`, `isDownloading(_:)`.

**`ClientWorkshopLog.Summary`**: `jobRunning`, `jobStartedAt`, `jobFlags` (`downloading`,
`updating`, `requested`), `jobItem`, `lastJobResult` (`No Error`, or `canceled: <reason>`),
`lastJobEndedAt`, `itemResults` (id to `{result, at}`), `accessDenied` (ids, sorted),
`newManifests` (id to manifest), `subscribedAt` (id to seconds), `removedUnknown`. Lines read
(`ClientWorkshopLog.Event`): `Starting Workshop download job (…)`, `Download item <id> result :
<r>`, `Finished Workshop download job : <r>`, `Update canceled: <reason>`, `changed cached item
<id>, new manifest <m>`, `added subscribed item <id>`, `skipping item <id> because item entry
result = Access Denied (15)`, `removing unknown item <id>`. A job that started more than an hour
before the look and never ended does not count as running.

**`ClientWorkshopState`** (`steam client --json`): `steamRoot`, `steamRootExists`, `steamRunning`,
`row` (`{installed, patched, launcher, changeNumber, stateFlags, buildID, installDir,
folderPresent, result, detail}`; `patched`, `launcher`, `changeNumber`, `result`, `detail` are null
unless a `SteamRowReport` was given), `manifestRead`, `listedCount`, `installedCount`,
`needsDownload`, `needsUpdate`, `jobRunning`, `jobStartedAt`, `lastJobResult`, `jobs` (`Job
{workshopID, kind (download/update), state (downloading/queued/failed/no-access), bytesOnDisk,
result}`: what the client is doing or has to do, whether or not the library waits for it),
`accessDenied`, `notes`.

**`SubscriptionRecord`**: `workshopID`, `state`, `source`, `timeSubscribed`, `lastSeen`, `title`,
`filesPresent`, `downloadState`, `noAccess`, `removedHere` (the copy was removed here, or the item
forgotten, while the subscription stays: nothing is waited for); computed `statusText` («отписано
в Steam» for `unsubscribed`, «нет доступа в Steam» for `noAccess`, else nil) and `isMissing`
(subscribed, no files, not refused by Steam, not removed here). **`SubscriptionCounts`**:
`subscribed`, `present`, `missing`, `noAccess`, `removedHere`, `pendingSubscribe`,
`pendingUnsubscribe`, `unsubscribed`, `gone`; `SubscriptionCounts()` is all zeros.

**`DownloadJob`**: `workshopID`, `state`, `origin`, `reasonCode`, `reasonText`, `bytesTotal`,
`bytesDone` (always nil: progress is indeterminate), `requestedAt`, `startedAt`, `finishedAt`,
`applyDisplay`, `title`; computed `isActive` (not `done`, not `cancelled`). Texts:
`DownloadJob.accessDeniedText` («нет доступа в Steam»), `SubscriptionRecord.unsubscribedInSteamText`.

| `state` | Means | The tile says |
|---|---|---|
| `pending-subscribe` | asked for here; the client does not list the id yet | «ждёт подписки в Steam» |
| `waiting` + `steam` | the client lists it (or, for `origin` sync, should) and has not begun; also while Steam is not running | «ждёт Steam» |
| `waiting` + `row` | the row is not installed, so the client downloads nothing | «запись Wallpaper Engine в Steam не установлена» |
| `downloading` | the item has a folder in the client's downloads that changed within the hour, or the client's running job names it | «Steam скачивает» |
| `importing` | the client calls it installed; the library takes it when complete and stable | «Импорт» |
| `done` | the library holds the files (for an update: of the client's manifest) | |
| `failed` + `access-denied` | Access Denied (15); `reasonText` «нет доступа в Steam»; stays until the item arrives | «нет доступа в Steam» |
| `failed` + another word | the client's last result after the request (`reasonText` is its text); the client tries again by itself and the row follows | the text |
| `cancelled` | «Отменить загрузку», or his «Отписаться» | |
| `cancelled` + `removed-here` | the copy was removed here and the client's files did not change: the importer passes them over, so the job ended instead of waiting for ever | |

`origin`: `client` for a job asked for here («Подписаться») and for a download the client was seen
doing that nobody asked for; `sync` for a subscription whose files the library lacks, found by the
sync.

**`ClientSyncSummary`**: `manifestRead`, `listed`, `added`, `confirmed`, `resubscribed`,
`unsubscribedInSteam`, `removedCopies`, `wantedAdded`, `wantedDropped`, `awaitingConfirmation`
(ids the client's list no longer holds, not believed gone yet), `gone`, `jobsCreated`,
`jobsChanged` (ids), `arrived` (`[DownloadJob]`).

**`SteamImportEvent`** gains `installedManifest` and `previousManifest`; **`SteamDownload`** gains
`installedManifest`, `buildID` and `isRowInstall` (JSON `rowInstall: true`); `SteamScan.RootReport`
gains `hasRowInstall`.

### Rules

- **Subscriptions** (`store.syncClient(_:)`, also run by every `session.pass()`):
  - an id of the client's list without a row becomes `subscribed`, `source` `client`
    (`time_subscribed` from the log's `added subscribed item` when the tail still has it);
  - a `pending-subscribe` row the client lists becomes `subscribed`; an `unsubscribed` or `gone`
    one too (`resubscribed`), and a copy that went with the unsubscribing, or that he removed
    here, is taken again;
  - wanted lists of kind `subscriptions` add rows with `source` `wanted`; such a row stays
    `subscribed` whatever the client lists, until the client lists it (then `source` `client`),
    and goes (`wantedDropped`, with its `sync` job) when no wanted list of that kind names it any more;
  - **the client's manifest counts only when it is whole** (`WorkshopManifest.isWhole`): the
    `AppWorkshop` block of app 431960 with a `WorkshopItemDetails` block, which the client writes
    also when it is empty. A file of no bytes, of NUL bytes or blank space, or with only its head
    (what a crash or a rewrite in progress leaves) is a note in `snapshot.notes` and
    `manifestRead` false, exactly like a file that is not there;
  - an id that left the client's list: a `subscribed` row of `source` `client` becomes
    `unsubscribed` («отписано в Steam») and **our copy stays**; only a `pending-unsubscribe` row
    (his own confirmed «Отписаться») loses its copy (`remove(key:)`: the record with settings and
    favourite mark stays). Both happen only when the client's manifest was read **and** the row is
    installed: a missing file, or a client that does not keep the list, ends nothing;
  - **and only at a later look.** The first look that misses an id only notes it
    (`awaitingConfirmation`; the moments are kept in `meta` under `client.absent`). It is acted
    on when a look at least `LibraryStore.Options.clientAbsenceSeconds` (10) later still misses
    it, and every look in between could speak and missed it too. A list that is **empty** while
    more than one subscription would end is believed only after
    `Options.clientEmptyListSeconds` (600). The window's look every 20 s therefore marks an id,
    or removes a copy, at the look after the one that first missed it. Both numbers can be set
    to 0 (the first look is then believed);
  - with the row installed, a `wanted` row the client does not list, without files, whose stored
    metadata says result 9 becomes `gone`.
- **Jobs**: a subscription without files gets a job by itself (`origin` `sync`); a folder in the
  client's downloads that nobody asked for gets one (`origin` `client`); every job that is not
  `done` or `cancelled` is moved to the state the look shows.
- **A copy removed here** (`remove(key:)` of an item that stays subscribed, or `remove --forget`):
  the importer passes the client's unchanged files over (guarantee: what he removed is not pulled
  in again), so such a subscription gets no job, an older job ends as `cancelled` with
  `removed-here`, `SubscriptionRecord.removedHere` is true and it is not counted as missing. It is
  taken again by «Подписаться» here (`requestSubscribe`), by a new subscription in Steam after an
  unsubscribe, or when Steam changes its files. `remove(key:forget: true)` also deletes the id's
  rows of `subscriptions` and `downloads`; if the client still lists the id, the next look names
  it a subscription again, without a job.
- **Arrivals** are imported by the existing `SteamImporter` under the `SteamWatch` rule (complete,
  and with `requireStable` unchanged between two looks). `items.installed_manifest` gets the
  manifest the client names.
- **Updates.** An item whose client manifest differs from `installed_manifest` is imported again:
  the copy is made in a staging folder beside the old one, compared with the source, and exchanged
  with `renamex_np(RENAME_SWAP)`; the old copy is whole at its place until that moment. Settings,
  favourite mark, playlists, collections, history and the item's folder (so the agent's display
  choices) are untouched (`ClientUpdateTests`). The event is `replaced` with `previousManifest`
  and `installedManifest`.
- **A copy without a known manifest** (everything imported before schema 7, anything that came
  from another tool): when the client's folder holds the same files by name and size, the client's
  manifest becomes the baseline and the client's folder the source, and nothing is copied
  (`adoptClientCopy`; event `unchanged`, "… is now the baseline"). When the files differ, the
  client's are imported only if they are newer than the import of our copy; otherwise guarantee 12
  holds as before (`skipped`).
- **`pending-unsubscribe`**: what the client still holds of such an item is not imported again.
- **The base.** `steamapps/common/wallpaper_engine` is a second base source (`SteamDownload` of
  kind `baseDepot` with `isRowInstall`). It is complete when the client's app manifest says
  installed with nothing pending (StateFlags exactly 4) and the folder was quiet for the usual
  time. A row that holds exactly the files of the library's base (names and sizes of `assets` and
  `projects`) is only noted (`base.row_digest`, `base.buildid`; nothing copied); a different one
  (a newer build) is imported like a depot base. The row and a depot download each have their own
  memory of what was taken, so they never replace each other's copy in turns.
  `store.baseBuildID()`.
- Removing an item touches no folder outside the library.

### Commands (JSON with `--json`)

```
steam client            ClientWorkshopState; text: the row, the list, the client's jobs. Exit 3 without a Steam folder
subscriptions [list] [--state S]...     {"counts": SubscriptionCounts, "subscriptions": [SubscriptionRecord]}
subscriptions sync      {"steamRoot", "steamRootExists", "rowInstalled", "summary": ClientSyncSummary, "counts", "notes"}
downloads [list] [--all] [--no-sync]    [DownloadJob]: not done and not cancelled (--all: every row); looks at the client first
downloads add <id or address>... [--display ID]      [DownloadJob], each pending-subscribe (done when the files are here already)
downloads cancel <id>...                [DownloadJob]; exit 3 for an id without a row
```

`steam client` asks the row helper's gate for a status of the same Steam root (read-only).

## The row helper (`driftglass-steamrow`, `SteamRowGate`)

`SteamRowGate.swift` is the only source file that writes below a Steam root, and it writes exactly
two files (`SteamRowTests.noOtherSourceFileSpellsTheTwoPaths` checks that no other source file of
the package spells them):

| File | Written | When |
|---|---|---|
| `appcache/appinfo.vdf` | entry 431960 and the string-table offset of the header, nothing else | only while no `steam_osx` process runs |
| `steamapps/common/wallpaper_engine/launch-driftglass.sh` | the launcher (0755) | while the client's app manifest says installed; when it is missing or its text is not the helper's current text; removed by `unpatch` |

```
driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] [--json]
                    [--support-dir <path>] [--bundle <path>]          (the last two are additions)
driftglass-steamrow watch …  |  driftglass-steamrow service …       (1.1.1, see "1.1.1")
```

Since 1.1.1 `patch` and `unpatch` hold the lock `<support>/steam-backup/patch.lock`, and `status`
takes none (see "1.1.1", "The lock").

One JSON object on one line on standard output, always with these eight names:

```
{"backup":null,"changeNumber":40000001,"detail":null,"installed":true,"launcher":"present","patched":true,"result":"ok","steamRunning":false}
```

| Name | Value |
|---|---|
| `installed` | `appmanifest_431960.acf` has StateFlags with bit 4, names the install folder `wallpaper_engine`, and that folder is there |
| `patched` | entry 431960 has a launch entry whose `config/oslist` holds `macos` and whose executable is `launch-driftglass.sh` |
| `steamRunning` | a process named `steam_osx` exists (`proc_listallpids`, `proc_name`) |
| `changeNumber` | of entry 431960; null when the file could not be read |
| `launcher` | `present`, `missing`, or `written` (this run wrote it) |
| `result` | `ok` (status), `already`, `patched`, `unpatched`, `steam-running`, `not-installed`, `format-changed`, `failed` |
| `detail` | why, for every result that is not a success; null otherwise, except for an `unpatched` that had neither record nor backup to go by (see the undo) |
| `backup` | the path of the backup this run made; null when it did not write the application cache |

Exit codes: 0 for `ok`, `already`, `patched`, `unpatched`; 3 `steam-running`; 4 `not-installed`;
5 `format-changed`; 1 otherwise (a usage error too: it prints the object with `failed` and a
`detail` that starts with `usage`).

- **`status`** reads only. A row that is not installed is still `ok` with `installed` false.
- **`patch`**: not installed → `not-installed`. Whether the entry can be patched is settled first:
  an application cache that cannot be read, a key missing from the string table
  (`format-changed`) or an `appcache` folder that is not the real folder inside the root
  (`failed`) end the run with **nothing written, the launcher included**. Then the launcher is
  written when missing or stale (also while a client runs: the client does not write that file).
  Entry patched already → `already`, nothing else is written. Otherwise, with a client running →
  `steam-running`; without → backup, write, read back → `patched`. `--if-needed` is accepted and
  changes nothing: `patch` is always "only what is needed".
- **`unpatch`**: nothing of ours there → `already`; a client running → `steam-running`; otherwise
  the entry gets its bytes of before the patch and the launcher is removed → `unpatched`. A
  launcher that is seen only through a linked folder, or is no regular file, is refused
  (`failed`) before anything is written.
- **Both** remove, at their start, what a run that was cut short left under a temporary name
  (`appinfo.vdf.driftglass-tmp`, `launch-driftglass.sh.driftglass-tmp`; regular files only; the
  one next to the application cache only while no client runs), also when the answer is `already`.
- **The edit** (`AppInfoRowPatch`): `,macos` appended to `common/oslist` when `macos` is not in it;
  `common/osextended` = `macos64,macosapplesilicon` inserted behind `oslist` when absent; a launch
  entry under the highest number plus one: `executable` `launch-driftglass.sh`, `type` `default`,
  `config {oslist macos}`, `description` «Wallpaper Engine». Every key, the number included, must
  already be in the string table, else `format-changed`; the table is never touched. The entry's
  size field and binary SHA-1 are recomputed; its text SHA-1, change number, state, token and
  every other entry are copied byte for byte; the header's string-table offset moves by the growth.
- **The undo** removes exactly what the patch added: `<support>/steam-backup/patch-record.json`
  says what that was (`changeNumber`, `addedOSList`, `addedOSExtended`, `launchKey`) and is
  believed only for the same change number. When the record is lost, it is made again from the
  newest backup that holds the entry with the same change number and without the patch (the file
  a patch was written over; `AppInfoRowPatch.record(forPatchOver:executable:)`). With neither
  (the patch made by hand on 2026-12-02) the launch entry goes, `osextended` goes only when it
  holds exactly our value directly behind `oslist`, and **`common/oslist` is left as it is**:
  nothing says whether its `macos` is Valve's, and what Valve wrote is never taken away. The
  result is still `unpatched`, and `detail` says that `oslist` was left.
- **The file format** (`AppInfoFile`): magic 0x07564429 (version 29), anything else is
  `format-changed`; so are a truncated file, an entry that does not fit, an unknown value type in
  entry 431960, a stored binary SHA-1 that is not the SHA-1 of the entry's key-values, and an
  entry that does not come out of reading and writing unchanged.
- **Writing**: the file as it was goes to `<support>/steam-backup/appinfo-<UTC>-<change>.vdf`
  (`yyyyMMdd'T'HHmmss'Z'`; a further write of the same second gets `-2`, `-3`, … behind the
  change number, counted on from the highest of that second). The backup is written and read
  back under a working name, then all but the newest two older ones go, then it gets its name:
  never more than three, and their order is the order of the writes
  (`SteamRowGate.backupOrder`). Then the file is read again and must still be what was patched,
  and no client may have started; a temporary file in the same folder
  (`appinfo.vdf.driftglass-tmp`), fsync, rename, fsync of the folder; then the file is read back
  and must be the bytes that were meant, with every entry's binary SHA-1 holding, else the bytes
  of before are written back and the result is `failed`.
- **Entries of other applications with a stale binary SHA-1.** The gate never touches another
  entry. One whose stored SHA-1 was already not the SHA-1 of its key-values in the file as read
  is allowed to be exactly as stale after the write (the set of such entries must be the same
  before and after, and is compared before anything is written); it does not make the patch fail.
- **Where a write or a delete lands.** Each of the two folders is opened without following a
  link at its name, its real path must be exactly `<root>/appcache` or
  `<root>/steamapps/common/wallpaper_engine`, and the file is then created, renamed or removed
  through that folder (`openat`, `renameat`, `unlinkat`). A linked folder anywhere on the way
  (`steamapps`, `common`, the install folder, `appcache`) is refused for a write and for the
  delete of the launcher alike; a link under either file name is not followed.
- **The launcher text** (`SteamRowGate.launcherText(bundle:contentLog:openTool:)`, 1.1.0) belongs
  to the helper. It starts `/usr/bin/open -W -a <bundle> --args --show installed` in the background
  and follows `<Steam root>/logs/content_log.txt` from its end; on «AppID 431960 state changed :
  …Terminating» (Steam's «ЗАКРЫТЬ», which sends no signal) or on TERM or INT it starts
  `<bundle>/Contents/MacOS/Driftglass --quit-window`, waits for `open` to end until a deadline 10 s
  ahead by the clock (`/bin/date +%s`), ends `open` with KILL when it is still there, and exits 0
  (see "1.1.0"). `<bundle>` is `--bundle`, else the bundle that
  holds the helper (`<bundle>/Contents/Helpers/driftglass-steamrow`), else
  `/Applications/Driftglass.app`.
- **The interlock.** `patch` and `unpatch` on the real Steam folder of the account are refused
  (`failed`, detail starting `interlock`) unless the helper runs from
  `/Applications/<name>.app/Contents/Helpers/` or `DRIFTGLASS_STEAMROW_ALLOW_REAL=1` is set.
  `status` reads and is not refused.
- **Environment.** `DRIFTGLASS_STEAM_ROOT` names the Steam root when `--steam-root` does not.
  `<support>` is `--support-dir`, else `DRIFTGLASS_RUNTIME_DIR` (so the helper of a test agent
  keeps its backups in the agent's throw-away folder), else
  `~/Library/Application Support/Driftglass`; `patch` and `unpatch` of a root that is not the real
  one are refused when that resolves to the application's own folder.
  `DRIFTGLASS_STEAMROW_TEST_RUNNING=0|1` (since 1.1.1 also the path of a file of clients) stands in
  for the look at the process table, and only for a root that is not the real one.

From Swift: `SteamRowGate(SteamRowGate.Configuration(steamRoot:supportDirectory:bundle:)).status()`,
`.patch()`, `.unpatch()` return a `SteamRowReport` (`exitCode`, `json`);
`SteamRowCommand.run(_:environment:)` is the command line in-process; `ProcessList.readNames()`
(nil when the process table could not be read), `names()`, `isRunning(named:)`,
`steamClientIsRunning()`. The last one answers **true when the table could not be read**: the
application cache is not written next to a client nobody can see.

## The Workshop catalogue (increment 11, round 1)

What the «Мастерская» tab shows comes from Steam's **public** pages, read signed out. Nothing is
downloaded here (the Steam client downloads, see "The Steam client's Workshop") and nothing is
crawled: one request per page of tiles he looks at, one per item he selects, one per author page,
one per picture.

| File | What it holds |
|---|---|
| `WorkshopTransport.swift` | `WorkshopTransport` (the protocol), `WorkshopRequest`, `WorkshopRequestRules`, the real `WorkshopNetworkTransport`, the in-memory `WorkshopMemoryTransport`, `WorkshopCatalogError` |
| `WorkshopQuery.swift` | `WorkshopSort` (the sort map), `WorkshopQuery` (the browse address), `WorkshopFilter` (the filter map and Wallpaper Engine's state), the store's `workshopFilter()` |
| `WorkshopPages.swift` | the three parsers and what they return: `WorkshopBrowseParser`, `WorkshopItemPageParser`, `WorkshopAuthorPageParser` |
| `WorkshopCatalog.swift` | `WorkshopCatalog` (browse, details, author, picture, the ten-minute memory), `WorkshopItemDetails`, the store's `saveWorkshop` |
| `WorkshopHTML.swift` | the small pieces of HTML reading (internal) |
| `WorkshopSamplePages.swift` | pages in Steam's shapes filled with the caller's values, for tests and the app's self-test |
| `WorkshopShapeCheck.swift` | the live shape check behind `tools/workshop-live.sh` |

### The web requests (rule 6 of the contract)

Everything goes through a `WorkshopTransport`. `WorkshopNetworkTransport` is the only code of the
catalogue that touches the network:

| Rule | How it is kept |
|---|---|
| GET `steamcommunity.com`, POST `api.steampowered.com`, pictures from hosts ending in `steamusercontent.com`, `steamstatic.com`, `akamaihd.net` | `WorkshopRequestRules.check`: three kinds of request (`page`, `api`, `picture`), each with its host; https only, no port but 443, no user in the address. Anything else is `.refused` before a request is made. `WorkshopMemoryTransport` applies the same check, so the tests prove what the catalogue asks for |
| signed out, no cookie store | an ephemeral session with `httpCookieStorage = nil`, `httpShouldSetCookies = false`, accept policy `.never`, no credential storage, no cache; every request with `httpShouldHandleCookies = false`. No key, no account, no header but a generic browser `User-Agent`, `Accept-Language: en` and, for the POST, the form's content type |
| at most one request a second (pages and API; pictures since 1.1.0: 6 at a time per host, see "1.1.0") | the page lane: the starts of two attempts are at least `pacingSeconds` (1) apart, a retry included, the most urgent first. The session follows no redirect by itself: a redirect inside the allowed host is asked for as a request of its own, which waits its turn and counts against `requestBudget` (at most 3 per request, then `unavailable`) |
| 20 s limit | per attempt, from its start to its last byte |
| 4 attempts on 429 and 5xx | waits of 2, 4, 8 s or the server's `Retry-After` (at most 60 s). Every other status and every network error fails at once |
| 16 MiB a page, 8 MiB a picture | counted while the reply arrives; the transfer is cancelled at the limit and not tried again |
| a redirect to a sign-in host is an error, never followed | the session's delegate is asked for every redirect: a target whose host starts with `login.` or whose path starts with `/login`, `/openid`, `/mobilelogin` or `/oauth` gives `.signInRequired`; a target on another host gives `.refused`; a target on the same kind of host is followed (Steam sends `profiles/<id>` to `id/<name>`) |

`Configuration.requestBudget` refuses every request after N attempts (the live check runs with 12).

### What the window calls

```swift
let catalog = WorkshopCatalog.live()                       // or WorkshopCatalog(transport: WorkshopMemoryTransport { … })
let query = try store.workshopQuery(page: 1, searchText: WorkshopQuery.searchText(typed, exactPhrase: exact))
let page = try await catalog.browse(query)                 // WorkshopBrowsePage: 30 tiles, totals, ignored parameters
let details = try await catalog.details(id: tile.workshopID, tile: tile)   // one GET of the item page; the API as fallback
let author = try await catalog.author(steamID: creator, page: 1)           // 30 files a page, newest first
let picture = try await catalog.picture(address: tile.thumbnailURL!)       // .data, .fileExtension
let base = try await catalog.presetBase(id: presetID)      // WorkshopRequiredItem? from div#RequiredItems
try store.saveWorkshop(items: [tile])                      // when he subscribes or marks a favourite
try store.saveWorkshop(details: details)
try store.noteWorkshopGone(workshopID: id)                 // after `.gone`
```

`WorkshopCatalog` is an actor. A call that is cancelled stops waiting for its turn and cancels its
request. Two calls for the same page at the same moment are two requests (the window sends one
query at a time).

- **Memory.** A page that was read is served from memory for `cacheSeconds` (600): `fromCache` is
  true then. `refresh: true` asks Steam again («Перезагрузка»). A failure is never kept. At most 120
  pages and 24 MiB of pictures are held; the oldest go first. Since 1.1.0 a `diskCache` in the
  configuration keeps pages and pictures on disk as well (see "1.1.0"); without one nothing is
  written to disk.
- **`browse`** → `WorkshopBrowsePage {query, address, currentPage, totalPages (≤ 1000), totalCount,
  items, ignoredParameters, fetchedAt, fromCache}`; `reachesSteamLimit` (more results than the 1000
  pages Steam serves; `WorkshopBrowsePage.steamLimitText`), `isEmpty` (`emptyText`).
- **`WorkshopBrowseItem`** `{workshopID, title, shortDescription, creator, authorName, fileType (0 item, 2
  collection), previewURL, timeCreated, timeUpdated, fileSize, tags, subscriptions, favorited, views,
  numComments, hcontentFile, starRating (-1: not rated), totalVotes, numChildren, children}` plus
  `stars`, `kind`, `contentRating`, `isApproved` (the trophy), `isPreset`, `isCollection`,
  `thumbnailURL` (`…?imw=200&imh=200&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true`),
  `record(fetchedAt:)`. A preview address that is not https on a picture host is dropped.
- **`ignoredParameters`**: Steam echoes the query it used (`serverQuery`); every difference from
  what was asked is one `WorkshopIgnoredParameter {name, asked, served}` (`russianText`). Seen
  live on 2026-12-02: an unknown `browsesort` becomes `trend`, a page past the last one is the
  last one. `days` is compared only for the trend sorts (Steam echoes 7 for the others).
- **`details`** → `WorkshopItemDetails {workshopID, source (page|api), title, descriptionText (plain
  text), previews (without size parameters, the main one first), requiredItems, tags, tagGroups,
  authorName, creator, authorProfilePath, fileSize, timeCreated, timeUpdated, valuesAreExact,
  subscriptions, favorited, views, ratingStars, ratingCount, commentCount, presetCount,
  collectionCount, hcontentFile, pageProblem, fetchedAt, fromCache}`; `presetBaseID`, `isPreset`,
  `record`. The item page rounds: the size to three decimals («6.412 MB»), the dates to the minute
  (it writes Pacific time; checked against the API for a June and a December date). With `tile:`
  the exact values of the tile replace them and `valuesAreExact` is true.
- **The fallback.** When the item page cannot be used (`format-changed`, a sign-in redirect, the
  servers), `details` asks `GetPublishedFileDetails` for the one id: `source` is `api`,
  `pageProblem` says why, the description is the API's BBCode as plain text, and there are no
  further previews, no required items, no stars. When the API fails too, the page's error is thrown.
  Steam answers the page of a file that does not exist with HTTP 500 (seen live on 2026-12-02), so
  `details` tries its page twice at most (`WorkshopRequest.maximumAttempts`) before the API says
  result 9 and the error is `gone`; `itemPage` alone keeps the four attempts.
- **`author`** → `WorkshopAuthorPage {authorName, profilePath (id/<name> or profiles/<id>), steamID,
  page, totalCount, totalPages, items [{workshopID, title, previewURL, stars, shortDescription}],
  fetchedAt, fromCache}`. An author without files is an empty page.

### Errors (`WorkshopCatalogError`)

| Case | `code` | The window |
|---|---|---|
| `formatChanged` | `format-changed` | «Steam изменил формат страницы Мастерской» (`formatChangedText`), with «Показать страницы Steam здесь» |
| `unavailable` | `unavailable` | «Серверы Мастерской Steam недоступны» (`unavailableText`), with «Перезагрузка» |
| `signInRequired` | `sign-in` | `signInText`; the redirect was not followed |
| `gone(id)` | `gone` | «удалено из Мастерской или скрыто» (`goneText`): result 9, or Steam's error page |
| `refused` | `refused` | a request outside rule 6, or over the budget |
| `invalid` | `invalid` | not an id, a collection, a file of another application |

`description` is `"<code>: <detail in English>"`, `russianText` the words above.

### The three parsers

Each parser reads `Data`, checks the pieces it stands on and throws `formatChanged` with the name
of the missing piece. An empty reply is `unavailable`.

A page is hostile input, so the reading is bounded:

- **JSON** (the browse page's script, its `queryData`, a hover object, the API's reply, the reply
  of the older metadata client) goes through `BoundedJSON`: the bytes are scanned once for the
  depth of `{` and `[` outside strings, and anything nested deeper than 64 is not handed to
  `JSONSerialization` (which recurses and, on the 512 KB stack of a concurrency thread, ended the
  process at about 480 levels). Such a page is `format-changed`.
- **Start tags** are looked for within 64 KiB around a marker (`WorkshopHTML.Page.
  maximumStartTagBytes`), and the search for them has one allowance of byte steps per page
  (4 MiB plus four times the page): a page of markers that open no tag ends as `format-changed`
  after one look instead of one look per marker.
- **Hover objects** of an author's page: the closer is looked for within 64 KiB of the opener,
  and the search ends after 64 markers without a readable object or 1000 texts.
- **Plain text**: a run of `<` that open nothing costs one search for the next `>`, not one each.

- **Browse** (`WorkshopBrowseParser.parse(_:query:)`): `<script id="valve-ssr-data">` → JSON →
  `renderContext.queryData` (JSON text) → `queries[]` → the entry whose `queryKey[0]` is
  `workshop_browse` → `state.data {eresult, current_page, total_pages, total_count, results[],
  creator_player_link_details[]}`. `eresult` other than 1 is `unavailable`. A result must carry
  `publishedfileid, title, preview_url, tags, file_size, time_updated`
  (`requiredResultKeys`); the other keys of `expectedResultKeys` are optional for the parser and
  listed by the live check. Steam's echo is `loaderData[].serverQuery`, or `queryKey[1]` when the
  loader data has none; a page without either, or one that answers for another `appid`, is
  `format-changed`.
- **Item** (`WorkshopItemPageParser.parse(_:workshopID:now:)`): the file id from
  `SubscribeItem( '<id>', '<app>' )` or `var publishedfileid = '<id>'` (it must be the id asked
  for), the application from `data-miniprofile-appid`, the title from `div.workshopItemTitle`, the
  description from `div#highlightContent` (markup to plain text), the columns
  `div.detailsStatLeft` / `div.detailsStatRight` (File Size, Posted, Updated; Posted is required),
  `table.stats_table` (visitors, subscribers, favourites), `div.fileRatingDetails` and
  `div.numRatings`, the tag groups `div.workshopTags`, `div#RequiredItems`, the first
  `div.creatorsBlock` (name, `data-miniprofile` + 76561197960265728, profile path), the pictures
  (`img#previewImageMain` or `img#previewImage`, then `rgFullScreenshotURLs`), the comment count,
  the two «See all … » lines (presets that depend on the item, collections). A collection's page
  and a file of another application are `invalid`; Steam's error page (`div#message`, no title
  block) is `gone`.
- **Author** (`WorkshopAuthorPageParser.parse(_:page:)`): `#HeaderUserInfoName` (name and profile),
  every `div.workshopItem` (`data-publishedfileid`, `data-appid`, the title, the preview, the star
  picture), the hover text of `SharedFileBindMouseHover(…)`, and «Showing a-b of n entries». A page
  that lists files in another form, or lacks the paging line, is `format-changed`.

### The maps

- **Address** (`WorkshopQuery.address()`):
  `https://steamcommunity.com/workshop/browse/?appid=431960&section=readytouseitems&browsesort=<s>&days=<n>&p=<1..1000>&searchtext=<t>&requiredtags[]=…&excludedtags[]=…&l=english`,
  with the brackets and every value percent-encoded. `days` is named only for a trend sort and
  `searchtext` only when there is text. Further, optional: `childpublishedfileid=<id>` (the presets
  of a wallpaper, `childOf`), `created_date_range_filter_start/end`, `section=collections`. The page
  is brought into 1…1000, a tag is named once. **`Application` and `Asset` are excluded in every
  query for wallpapers** (`WorkshopQuery.normalized`, from which every address is made): first,
  once, and never required, whether the query comes from the filter state, is built by hand
  (`WorkshopQuery(childOf:)`) or from `--require`. A query for collections gets no such tags.
  `WorkshopQuery.searchText(_:exactPhrase:)` trims, cuts at 40 characters and wraps a text with a
  space in quotes for «Точная фраза».
- **Sort** (`WorkshopSort`, raw values are Wallpaper Engine's): `top_rated` → `toprated`;
  `trend_year|month|week|today` → `trend` with days 365|30|7|1; `most_recent` → `mostrecent`;
  `subscriptions` → `totaluniquesubscribers`; `last_updated` («Недавно обновлено», ours) →
  `lastupdated`. `WorkshopSort.menu` is the pop-up in Wallpaper Engine's order with the six orders
  only Steam serves (`sort == nil`, shown disabled with `steamOnlyText`).
- **Filter** (`WorkshopFilter`, the JSON of `browser.filterinfo.workshop` in Wallpaper Engine's
  shape; keys it does not know are kept): groups `typetags` (Тип), `categorytags` (Обои / Пресет),
  `ratingtags` (Возрастной рейтинг), `tags` (Метки), `resolutiontags` (Разрешение), `utilitytags`
  («Показать только»). `excludedTags(ageGateConfirmed:)`: `Application` and `Asset` always, then
  every unchecked box of the first five groups; a group with every box off adds nothing.
  `requiredTags()`: the checked boxes of Approved, Audio responsive, Customizable.
  While `browser.agegateconfirmed` is not set, Questionable and Mature are excluded whatever the
  boxes say. `set`, `setAll` (Все / Ничего), `resetBoxes()` (Сбросить фильтры; the sort stays),
  `isFiltered` («(Отфильтровано)»), `sortName` (may be an order only Steam serves; the query then
  uses `trend_year`).
- **The store**: `workshopFilter()`, `setWorkshopFilter(_:)`, `ageGateConfirmed()`,
  `setAgeGateConfirmed(_:)`, `workshopQuery(page:searchText:)`. Defaults: only Everyone,
  Unspecified off, sort `trend_year`.

### What the library keeps

`saveWorkshop(items:)` and `saveWorkshop(details:)` write `workshop_metadata` through
`saveMetadata`, the seven columns of schema 7 included (`hcontent_file`, `star_rating`,
`total_votes`, `num_comments`, `num_children`, `author_name`, `short_description`). The page's
rounded size and minutes do not replace exact values already stored. The window calls them for the
files it acts on, not for every tile. `noteWorkshopGone` stores result 9 (the title stays) and
marks a subscription `gone` when only a wanted list names it and it has no files; one the client
lists is left to `syncClient`.

### Pages for tests (`WorkshopSamplePages`)

`browsePage(query:items:totalCount:served:)`, `itemPage(_:now:)`, `authorPage(_:)`,
`fileDetailsReply(_:)`, `errorPage()` write pages in Steam's shapes from the values given, so an
in-memory catalogue needs no network:

```swift
let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
let transport = WorkshopMemoryTransport(pages: [query.address(): WorkshopSamplePages.browsePage(query: query, items: tiles, totalCount: 91)])
let catalog = WorkshopCatalog(transport: transport)
```

`transport.requests` lists what was asked. The item page writes the size and the dates the way
Steam does, so a parser reads them back rounded.

### Commands

```
workshop browse [--sort <name>] [--page N] [--search <text>] [--exact] [--require <tag>]... [--exclude <tag>]...
                [--presets-of <id>] [--collections] [--created-from <s>] [--created-until <s>] [--stored] [--json]
workshop item <id or address> [--page-only] [--save] [--json]
workshop author <public Steam id> [--page N] [--json]
workshop filter [--sort <name>] [--on <group>:<tag>]... [--off <group>:<tag>]... [--reset] [--age-confirmed on|off] [--json]
workshop check  [--requests 1..12] [--pace S] [--search <text>] [--save-pages <folder>] [--report-json <file>] [--json]
workshop parse  browse|item|author <saved page> [--id <id>] [the options of browse] [--json]
```

`--json` prints `WorkshopBrowsePage`, `WorkshopItemDetails`, `WorkshopAuthorPage`,
`{sort, ageGateConfirmed, filtered, requiredTags, excludedTags, address, filterinfo}` and
`WorkshopShapeReport`. Without `--stored`, `browse` uses a fresh installation's filter and opens no
library. Exit codes: 8 `format-changed`, 5 `unavailable` and `sign-in`, 3 `gone`, 2 a parameter
Steam ignored (`browse`) or a failed step (`check`), 1 `refused` and `invalid`.

### The live shape check (`tools/workshop-live.sh`)

`workshop check` asks, signed out, at most 12 requests 1.5 s apart (a healthy run: 8): four browse
queries that all require Approved and Everyone and exclude Questionable and Mature (the year's
trend; a search; the newest, page 2, with 22 excluded tags; presets), the item page and the author
page of the first result, the item page of an approved preset, and `GetPublishedFileDetails` for
the first result and for an id that does not exist. No picture is fetched. For
each step it prints which expected keys or pieces are present, whether Steam echoed the query as
asked, and whether the item page's size and dates agree with the tile's. The report names no title
and no description. `--save-pages` keeps the replies for `workshop parse`.

## Schema 8 (increment 11, round 2): the window as Wallpaper Engine

What the window of round 2 keeps in the library: playlists as Wallpaper Engine has them, the
state of «Установлено», the defaults of «Применить ко всем», and presets in Wallpaper Engine's
flat JSON. Sources of the shapes: the interface code of Wallpaper Engine 2.8.42 as the research of
2026-12-01 read it (`content/reports/research11/behaviour/report.txt`) and the key names of real
`config.json` files (`NOTES.md`, "Windows files"). Everything here is covered by
`SchemaEightTests`, `PlaylistDayTests`, `PlaylistEntryTests`, `InstalledFilterTests`,
`InstalledListingTests`, `DefaultOptionsTests`, `WEPresetJSONTests`, `WindowsRoundTwoTests` and
`RoundTwoCommandTests`; what the review of round 2 changed is in `RoundTwoReviewTests.swift`
(`NOTES.md`, "The review of round 2 and what it changed").

| Table or key | What | Columns and values |
|---|---|---|
| `playlists` | made again by the step (the name is no longer unique for the whole table) | new: `kind` (`saved`, `display`), `display_uuid`, `begin_first`, `intro`, `change_on_video_end`, `change_while_paused`; `mode` also `logon`, `daytime`, `weekday`. Indexes: `playlists_saved_name` (unique `name` among `kind = 'saved'`), `playlists_display` (unique `display_uuid` among `kind = 'display'`) |
| `playlist_items` | made again by the step | `entry_id INTEGER PRIMARY KEY AUTOINCREMENT`, `playlist_id` (cascade), `item_key`, `position`, `added_at`, `preset_name`, `day_end`. Indexes: `playlist_items_item_key`, `playlist_items_order` (`playlist_id`, `position`) |
| `meta` `browser.filterinfo.installed` | the filter and sort state of «Установлено» | JSON in the shape of Wallpaper Engine's `general.browser.filterinfo.installed`; seeded with its fresh-installation object (`InstalledFilter.defaultJSON`) |
| `meta` `browser.viewiconsize` | the tile size | `small`, `medium` (seeded), `large` |
| `meta` `browser.resultsperpage` | the page size | `50`, `100` (seeded), `200` |
| `meta` `defaults.options` | the defaults of «Применить ко всем» for wallpapers without a choice of their own | JSON `{"options": {…PlaybackOptions…}, "volume": 0…1}`; seeded `{}` (none) |
| `meta` `windows.browser.carried` | what «Перенести с Windows…» has carried of the state above | JSON array of `filter`, `tile-size`, `page-size` |

**Step 8 loses nothing**, proven three ways (`NOTES.md`, "Schema 8", has the numbers).
(1) `SchemaEightTests.aDatabaseMadeByTheCommittedRoundOneCodeOpensAndLosesNothing` carries the SQL
dump of a library written by the committed round 1 code (`git archive increment-11-r1` of
`Packages/LibraryKit` and `Packages/WEKit`, built in a scratch folder; five playlists of every
mode and order of schema 7, 14 items of which one has no files and one was removed, moves, a
Cyrillic name): every table has the rows of before, every playlist and item row is identical
column for column with its id, place and times, the old order is the order of the entries, the
new columns hold the defaults (`saved`, no display, the four switches off, no preset, no marker),
nothing of the old tables is left, foreign keys are on and consistent. (2) The binary file of
that library, opened by the new `driftglass-library`. (3) Throw-away `cp -c` copies of the clone
of the owner's database: opened as it is (schema 6, no playlists), and after the round 1 command
line had made three playlists of 65 items from its rows (schema 7). The step renames the two old
tables, makes the new ones, copies, and drops child before parent: with foreign keys on, dropping
a parent first deletes its rows, and that would cascade into a child that still named it. The one
thing that is not copied is an item row whose playlist does not exist (only a hand edit with
foreign keys off could leave one; it belongs to no playlist, and with foreign keys on it would
stop the step): `anItemRowWithoutAPlaylistDoesNotStopTheStep`.

A database of schema 8 is refused by the programs of round 1 and of 0.10.0 («schema version 8;
this program supports up to 7»): after the window of round 2 has opened a library, an older
build cannot open it.

### Playlists

Two kinds, as in Wallpaper Engine. A **saved** playlist («Сохраненные списки воспроизведения») has
a name that is unique among the saved ones. The playlist of a **display** is the strip in the
bottom bar: one per display, tied to the display's UUID as the agent reports it (or `id:<number>`;
`LibraryStore.isDisplayKey`: 1 to 96 of `[A-Za-z0-9._:-]`). A UUID is one display whatever the
case of its letters: the library keeps it in capitals, as the agent reports it, and
`Playlist.displayUUID` and `PlaylistStrip.display` give it so; every other key is kept as it is
written. It is made by the first change to it,
with Wallpaper Engine's defaults for a new playlist (`PlaylistSettings.windowsDefaults`: timer,
3600 s, `shuffle`, fade 1.5 s, the four switches off), and it stays when its display is not
connected (nothing in the library knows which displays are; `displayPlaylists()` lists all).

A playlist is a list of **entries**; the same wallpaper may have several. A playlist is named by

```swift
public enum PlaylistRef: Hashable, Sendable { case saved(String); case display(String) }   // name (case ignored) | display UUID
```

| Type | Fields |
|---|---|
| `Playlist` (Codable) | `id`, `name` (for a display's: the saved playlist it was loaded from or saved as, or ""), `settings`, `createdAt`, `updatedAt`, `itemCount` (entries), `presentCount` (entries with files), `kind` (`saved`/`display`), `displayUUID` (absent in JSON for a saved one); `ref`; `Playlist.maximumEntries` = 1000 |
| `PlaylistSettings` (Codable) | `order` (`sequence`/`shuffle`), `mode` (`timer`/`daily`/`manual`/`logon`/`daytime`/`weekday`), `intervalSeconds` (10…86400), `times` (the mode `daily`), `transition` (`none`/`fade`), `transitionSeconds` (0.2…5), `beginFirst`, `intro`, `changeOnVideoEnd`, `changeWhilePaused` (Wallpaper Engine's `beginfirst`, `playintro`, `videosequence`, `updateonpause`; false in a document written before round 2). `Mode.windowsName` / `Mode(windowsName:)`: `timer`, `never` (manual), `logon`, `daytime`, `dayofweek` (weekday); `daily` is Driftglass's own mode of before and has none. `PlaylistSettings.windowsDefaults`; `weekdayLimit` = 7; `weekdaySpans(count:)` |
| `PlaylistEntry` (Codable, Identifiable) | `entryID` (stable, never used again), `itemKey`, `position` (from 1), `presetName`, `dayEnd`, `addedAt`, and from the wallpaper's row `title`, `kind`, `filesPresent`, `relativePath` (below the library root), `previewPath` (inside the item folder); nil and false when the library has no row for the key |
| `PlaylistStrip` (Codable) | `display` (the key as the library keeps it), `playlist` (nil: the display has none yet), `entries`, `overLimit` (only after `loadPlaylist`: entries of the saved playlist that did not fit; 0 everywhere else) |
| `PlaylistSaveResult` (Codable) | `playlist`, `entries`, `replaced` (it was there before), `overLimit` (keys that did not fit) |
| `PlaylistAddResult` (Codable) | `added` (the new entries), `alreadyThere` (keys not added because the playlist holds them), `overLimit` (keys not added because it is full) |

| Call | What it does |
|---|---|
| `playlists()` | The saved playlists, by name (the displays' ones are not among them; `LibraryStatus.playlistCount` counts the saved ones) |
| `displayPlaylists()` | The playlist of every display that has one |
| `playlist(_ ref:)`, `playlist(name:)`, `displayPlaylist(display:)`, `requirePlaylist(name:)` | One playlist, or nil |
| `strip(display:)` | **The strip of a display**: its playlist and entries in order (an empty strip for a display without one) |
| `entries(of:)`, `items(in:)`, `keys(in:)` | The entries, the wallpapers (one per entry) or the keys of a playlist, in order |
| `addToPlaylist(_ ref:keys:at:allowRepeats:)` → `PlaylistAddResult` | Adds at the end, or before the entry at `at` (from 0: a tile dropped between two thumbnails). Without `allowRepeats` a wallpaper that is there is not added again («Добавить обои», the tile's check box); with it every key gets an entry («Добавить в плейлист»). At most 1000 entries, 7 in the mode `weekday`; what does not fit is named. Every key must be in the library (`notFound`, nothing added). No keys: nothing happens, and a display without a playlist is not given an empty one |
| `removeEntries(from:entryIDs:)` | The × of a thumbnail: these entries only |
| `removeFromPlaylist(_ ref:keys:)` | «Удалить обои»: every entry of these wallpapers |
| `clearPlaylist(_:)` | «Очистить»: every entry; the playlist, its name and settings stay |
| `moveEntry(in:entryID:to:)`, `reorderEntries(in:entryIDs:)` | **Reorder**: one entry to a place from 0, or a whole order that names every entry once. A moved entry loses its day marker, as in Wallpaper Engine |
| `replaceEntryItem(in:entryID:key:)` | «Заменить подборкой»: the place, the marker and the preset name stay |
| `setEntryPreset(in:entryID:presetName:)` | «Выбрать пресет» / «Удалить пресет»: a local preset of the entry's wallpaper (must exist), or nil. A preset deleted later leaves the name on the entry |
| `setEntryDayEnd(in:entryID:dayEnd:)` | The day marker of an entry in the mode `daytime`: a fraction of the day above 0 and below 1, between the markers around it; nil removes it. Refused (`invalid`) in another mode and on the last entry |
| `updatePlaylist(_ ref:settings:truncatingForWeekday:)` | **Save** the settings («Настроить»). To `weekday` with more than seven entries: refused, or the first seven kept when asked. Leaving `daytime` drops the markers |
| `saveDisplayPlaylist(display:as:)` → `(playlist, replaced)` | «Сохранить»: the display's playlist under a name; a saved one of that name is overwritten; the display's takes the name |
| `loadPlaylist(name:intoDisplay:)` → `PlaylistStrip` | «Загрузить»: a copy of a saved playlist replaces the display's (settings, entries, presets, markers); an entry whose wallpaper the library has no row for is skipped. The copy is held to 1000 entries (7 in the mode `weekday`): of a saved playlist of before schema 8 that holds more, the first ones are loaded and the strip's `overLimit` says how many were not, so a display's playlist never holds more than the agent takes |
| `savePlaylist(_ ref:settings:keys:dayEnds:)` → `PlaylistSaveResult` | **A whole playlist in one step, all or nothing**: the settings and, when `keys` is given, the entries (these keys in order, repeats as they are, with `dayEnds` as their day markers; nil leaves the entries alone). A saved or a display's playlist that is not there is made. Everything is checked before the first write and written in one transaction: a key that is not there (`notFound`), a marker in another mode than `daytime`, on the last entry, outside 0…1 or not growing (`invalid`) leaves the playlist exactly as it was. Keys past the limit are named in `overLimit`. `playlists save` of the command line is this call |
| `deletePlaylist(_ ref:)`, `deletePlaylist(name:)`, `deleteDisplayPlaylist(display:)` | **Delete**; the last one does nothing when the display has none («Удалить обои» of «Мониторы») |
| `createPlaylist(name:settings:)`, `renamePlaylist(from:to:)` | A new saved playlist (the default settings are the library's of before: `sequence`, timer, 1800 s, fade 1 s; pass `windowsDefaults` for Wallpaper Engine's) |
| `playlistNames(holding:)`, `playlistRefs(holding:)` | The saved playlists, or every playlist, that holds a wallpaper (to send the displays' ones to the agent again when a wallpaper goes) |

The day of a `daytime` playlist (`PlaylistDay`): `normalized(_:)` gives the markers as they count
(more than 0, less than 1, growing, never on the last entry; the store keeps them so after every
change and `PlaylistEntry.dayEnd` is always normalized); `ends(_:)` the fraction at which each
entry ends; `minutes(_:)` its `(start, end)` in minutes of the day; `index(atMinute:dayEnds:)` the
entry that holds a minute. Entries without a marker share the time up to the next marker (or
midnight) in equal parts with the entry that carries it. `PlaylistSettings.weekdaySpans(count:)`
shares the week as Wallpaper Engine does (in order, each entry the whole part of days left by
entries left, the last the rest; days from 0, the first day of the week as the agent counts it):
1 → 0…6; 2 → 0…2, 3…6; 3 → 0…1, 2…3, 4…6; 7 → a day each.

### «Установлено»: the filter column, the orders, pages and tile sizes

```swift
var filter = try store.installedFilter()            // browser.filterinfo.installed
filter.tags["Anime"] = false                        // a box of «Метки» off
filter.sort = .subscriptiondate; filter.descending = true
try store.setInstalledFilter(filter)
let page = try store.installedListing(InstalledQuery(filter: filter, text: "rain", page: 1, perPage: try store.resultsPerPage()))
// «Фильтры (\(page.filteredCount) из \(page.totalCount))», page.items, page.pageCount
```

| Type | What |
|---|---|
| `InstalledFilter` (Equatable, Encodable as Wallpaper Engine's object) | `sort` (`name`, `rating`, `favorite`, `filesize`, `subscriptiondate`, `updatedate`), `descending`, `type` (kept as it is), the groups `categorytags` (Wallpaper, Preset), `typetags` (Scene, Video, Web, Application), `ratingtags` (Everyone, Questionable, Mature), `resolutiontags` (25), `sourcetags` (Official, Workshop, Local), `tags` (25 genres), each `[String: Bool]`; `utilitytags` `[String: Int]` («Показать только»: Approved, Audio responsive, Customizable; 1 must be there, 2 must not); `presencetags` (Downloaded, Missing: Driftglass's own «Загруженные / Не загруженные»). `InstalledFilter.Group` (`names`: the boxes in Wallpaper Engine's order), `subscript(group)`, `isOn(_:_:)`, `isFiltering`, `resettingFilters()` («Сбросить фильтры»; the order stays), `clearingUtilityTags()` (what Wallpaper Engine does at every start), `init(json:)`, `json`, `defaultJSON`, `accepts(_:)`, `ordered(_:)` |
| `InstalledFacts` | What the filter and the orders need about one wallpaper: `key`, `title`, `kind`, `baseKind`, `origin`, `rating`, `tags`, `filesPresent`, `isFavourite`, `sizeBytes`, `starRating`, `subscribedAt`, `updatedAt`, `audioResponsive`, `customizable`; `category`, `typeTag`, `ratingTag`, `sourceTag`; `strictestRating(_:)` (Mature over Questionable over Everyone) |
| `InstalledQuery` | `filter`, `text` (the search field), `favouritesOnly` («Избранные»), `collection`, `page` (from 1), `perPage` (50, 100, 200) |
| `InstalledListing` | `items` (the page), `starRatings` (key → score, for the wallpapers of the page that have one), `filteredCount` (N), `totalCount` (M), `page`, `pageCount`, `perPage`, `ratedCount`, `isFiltering` |
| `TileSize` | `small`, `medium`, `large` |
| `InstalledPageSize` | `choices` = [50, 100, 200], `standard` = 100 |

| Call | What it does |
|---|---|
| `installedFilter()`, `setInstalledFilter(_:)` | The stored state; a stored text that cannot be read gives the default |
| `installedFilterInfo()`, `setInstalledFilterInfo(_:)` | The same as JSON text in Wallpaper Engine's shape (`invalid` for a text that is not a JSON object or is over 64 KiB) |
| `tileSize()`, `setTileSize(_:)`, `resultsPerPage()`, `setResultsPerPage(_:)` | `browser.viewiconsize`, `browser.resultsperpage` (`invalid` for another number than 50, 100, 200) |
| `installedListing(_:)` | One page: what the state, the search field and «Избранные» leave, in the state's order |
| `installedFacts(collection:)` | The facts of every wallpaper, for a window that filters by itself |

The stored JSON has exactly the members Wallpaper Engine 2.8.42 writes (`categorytags`,
`descending`, `ratingtags`, `resolutiontags`, `sort`, `sourcetags`, `tags`, `type`, `typetags`,
`utilitytags`), the boxes by name; `presencetags` is added only when one of its boxes is off; a
member this version does not know is kept. Reading is forgiving inside the object (a member of
the wrong type is its default, a missing box is on, an unknown order is `name`) and strict about
the object.

**How it filters**, as Wallpaper Engine does on its «Установлено»: a box that is off hides the
wallpapers that carry its tag; a wallpaper without a tag of a group is never hidden by that
group. The tags of a wallpaper are its own (`project.json`) and the Workshop's (a stored record
with result 1), which is where the resolution, Approved, Audio responsive and Customizable come
from. Type: the kind; a preset falls under the type of the wallpaper it builds on when the
library holds it; `unknown` is never hidden by «Тип». Category: `preset` is Preset, everything
else Wallpaper. Rating: **the strictest one named** by the wallpaper's `project.json` and by the
Workshop's record (its `content_rating` and the rating among its tags, also of a record whose
file has gone from the Workshop since), Mature over Questionable over Everyone
(`InstalledFacts.strictestRating`; `InstalledFacts.rating` holds it and `ratingTag` also looks at
the ratings among `tags`): a wallpaper the Workshop tags Mature is hidden by the box Mature
although its own file says Everyone. Stock wallpapers and own files without one count as
Everyone, a Workshop row without one has none. Source: `stock` Official, `workshop` Workshop, `local` Local. «Показать
только» also counts a wallpaper as Audio responsive when its `project.json` says it reads the
sound and as Customizable when it declares more than one property. The search field finds words
in title, description and tags (the full-text index), the text anywhere in the title, or a key.

**The orders.** Not descending: `name` from the beginning of the alphabet as a Russian interface
orders names (Cyrillic before Latin, case ignored, numbers by value: the order the window has
used since 0.2); `favorite` favourites first; `rating` the best first (the Workshop's score, 0 to
5; -1 is no score); `filesize` the largest first; `subscriptiondate` the newest first (Steam's
time of the subscription where the client gave one, else when the library first knew the
wallpaper); `updatedate` the newest first (the Workshop's `time_updated` where known, else the
library's own). Descending turns the order round; ties go by name; a wallpaper without a score
comes after those with one in both directions. `InstalledListing.ratedCount` says how many have a
score at all (the contract: «rating only where a score is known»).

N of «Фильтры (N из M)» is `filteredCount`; M is `totalCount`, every wallpaper of the library (of
the collection, when one is asked for). The search field and «Избранные» count into N.

### «Применить ко всем» and the defaults

`SharedOption` (17 cases): `scaling`, `position`, `panX`, `panY`, `zoom`, `flip`, `rate`,
`volume`, `parallax`, `audio`, `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`,
`filterStrength`; `windowsKey` is the row's name in Wallpaper Engine's files; `checkedByDefault`
is false for `rate` only, as in Wallpaper Engine's sheet.

| Call | What it does |
|---|---|
| `applyToAll(_ names:options:volume:scope:)` → Int | The ticked options of `options` (and `volume`) become the saved value of every wallpaper in the scope, exactly, nil included; everything else of each wallpaper stays. `scope`: `.allAndDefaults` («Обновить все обои и значения по умолчанию»: every wallpaper, and the defaults take the ticked options) or `.selection([keys])` (only these; the defaults stay). One transaction; returns how many wallpapers changed |
| `defaultOptions()`, `setDefaultOptions(_:)` | `DefaultOptions {options, volume}`; `names`, `filling(_:)`, `taking(_:from:volume:)`. Only shared options may be set (never the colour of the bars or the frame limit) |
| `effectiveSettings(key:)` | The saved settings of a wallpaper with the defaults filled in for every shared option he did not choose for it: **what a new wallpaper plays with**. `settings(key:)` still gives the saved row alone |
| `applyOptionsToAll(_:)` | The block copy of increment 6, unchanged; it leaves the options of round 2 of each wallpaper alone |

`PlaybackOptions` gains `audio` («Запись звука», Wallpaper Engine's `audioprocessing`; default
true), `position` (0…100, 50 the middle: `alignmentposition`), `panX`, `panY` (0…100:
`alignmentx`, `alignmenty`), `zoom` (percent, 1…1000, 100 the natural size: `alignmentz`) and the
scaling `free`. They live in the JSON column `options`; rows of before read with them unset.

### «Ваши пресеты»: Wallpaper Engine's flat JSON

```swift
let shared = WEPresetJSON.encode(properties: values, order: declaredOrder, volume: settings.volume, options: settings.options)
textView.string = shared.json                         // «Поделиться пресетом»; shared.notWritten names what has no row there
pasteboard.setString(WEPresetJSON.base64(shared.json), forType: .string)     // «Копировать»
let pasted = try WEPresetJSON.decode(text, declared: Set(declaredNames))     // JSON, Base64 of it, or our own document
```

One flat object `{key: value}`: the wallpaper's own properties by name, then the built-in rows
under Wallpaper Engine's key names (`WEPresetJSON.builtInKeys`):

| Key | Value | Ours |
|---|---|---|
| `volume` | 0…100 | the loudness × 100 |
| `rate` | 10…400 | `rate` × 100 |
| `cameraparallax`, `audioprocessing`, `alignmentfliph`, `wec_e` | true/false | `parallax`, `audio`, `flip`, `color` |
| `alignment` | 0, 2, 3 | `scaling` `fill`, `stretch`, `center`. **1 and 4 are named, not carried**: `fit` and `free` are not written (`notWritten`), 1 and 4 in a text are skipped and named |
| `alignmentposition`, `alignmentx`, `alignmenty` | 0…100 | `position`, `panX`, `panY` |
| `alignmentz` | 1…1000 | `zoom` |
| `wcc_v`, `wcc_amt` | a table name or "", 0…100 | `filter`, `filterStrength` |
| `wec_brs`, `wec_con`, `wec_sa`, `wec_hue` | 0…100 | `brightness`, `contrast`, `saturation`, `hue` |

`background` and `fps` have no row in Wallpaper Engine and are not written (`notWritten`). A
property of the wallpaper that has the name of a built-in row wins: it is written as the
property, and `decode(_:declared:)` reads it as one when `declared` names it.

`WEPresetJSON.decode` → `WEPresetValues {format (.wallpaperEngine/.driftglass), wasBase64,
properties, propertyOrder, options, volume, skipped [{key, reason}], name, wallpaperTitle,
wallpaperKind, workshopID, isEmpty}`. It takes the flat object, Base64 of it (standard or URL
alphabet, with or without padding or line breaks; bytes that are not UTF-8 are read as Latin-1,
which is what Wallpaper Engine's `btoa` writes), and Driftglass's own document of before
(`"format": "driftglass-preset"`, version 1, also behind Base64). The whole text is refused
(`WEPresetJSON.ReadError`: `tooLarge` over 256 KiB, `tooDeep` over 8 levels, `notJSON`,
`notAnObject`, `tooManyValues` over 500 properties, and for the own document `unknownVersion`,
`wrongType`, `optionRefused`); inside a flat object a single member that cannot be used (a list,
a number out of its row's range, `true` or `false` in a number row, a filter name that is not a
table name, `alignment` 1 or 4) is skipped and named, and the rest is taken. A number row takes a
JSON number or a text that reads as one (`WindowsSettings.panelNumber`, shared with the Windows
transfer): a switch value there is not 1 or 0. What the wallpaper does not declare stays the window's
business, as before.

`WEImageFilters.numbered`: the 25 entries of Wallpaper Engine's «Фильтр изображений» in its order
(`number`, `stem` = the value of `wcc_v` and the table's name, `russianName`);
`WEImageFilters.entry(stem:)`.

### Commands (JSON with `--json`)

```
playlists [list] [--displays]                              [Playlist]
playlists show <name> | show --display <uuid>              {playlist, entries: [PlaylistEntry], items: [LibraryItem]}
playlists save <name> --from-display <uuid>                «Сохранить»                       {playlist, entries, replaced, overLimit}
playlists save <name> [settings] [<key>...] [--day-ends F,...]      makes or changes a saved playlist (a new one starts with
playlists save --display <uuid> [settings] [<key>...]               Wallpaper Engine's defaults); keys replace the entries and may repeat;
                                                                    all or nothing (`savePlaylist`): a refusal changes and makes nothing
playlists load <name> --display <uuid>                     «Загрузить»                       PlaylistStrip {display, playlist, entries, overLimit}
playlists delete <name> | delete --display <uuid>          {"deleted": name} | {"deletedDisplay": uuid}
playlists create | set | rename | add [--repeat] | remove | move        as before; set also takes --display
           settings: --order, --mode timer|daily|manual|logon|daytime|weekday, --interval, --times, --transition, --transition-seconds,
                     --begin-first, --intro, --change-on-video-end, --change-while-paused on|off
           --day-ends: per entry a fraction of the day, HH:MM, or - for no marker
filters [get]                                              {installed: <Wallpaper Engine's object>, viewiconsize, resultsperpage, filtering}
filters set [--state <JSON object>] [--reset] [--sort S] [--descending on|off] [--on G:TAG]... [--off G:TAG]...
            [--only TAG]... [--not-only TAG]... [--view small|medium|large] [--per-page 50|100|200]        the same document
filters page [--page N] [--search TEXT] [--favourites] [--collection NAME]
                                                           {keys, filteredCount, totalCount, page, pageCount, perPage, ratedCount, filtering}
```

Exit codes as everywhere: 3 for a playlist, a display's playlist or a key that is not there, 2
when keys did not fit (`save`) or entries did not fit (`load` of a playlist of more than 1000), 1
for day markers the playlist does not take (another mode than `daytime`, not growing, on the last
entry), 64 for wrong usage (an unknown mode, order, group, box, a state that is not a JSON
object). A refused `filters set` or `playlists save` changes nothing.

## Schema 9 and round 3 (increment 11, round 3): «Рекомендации», related, updates, profiles

What the window of round 3 reads and keeps. Code: `Explore.swift` («Рекомендации»), `Related.swift`
(presets, an author's files, a collection, the block list), `Updates.swift` (updates and «Сверить
подписки со Steam»), `Profiles.swift` (profiles, hot keys, application rules, the wizard), schema
step 9 in `Schema.swift`, the commands in `LibraryCLI/RoundThreeCommands.swift`. Tests:
`SchemaNineTests.swift`, `RoundThreeTests.swift`. The live shapes behind it are in `NOTES.md`,
"Round 3 as built".

| Table or key | What | Columns and values |
|---|---|---|
| `profiles` | «Сохранить профиль» / «Загрузить профиль» | `id`, `name` (unique, case ignored; Swift compares every script, the index `profiles_name` catches ASCII), `layout` (`separate`, `clone`, `span`), `displays` (JSON `[WallpaperProfile.Display]`), `created_at`, `updated_at` |
| `blocked_authors` | the local author block list (Wallpaper Engine's `general.browser.authorblocklistnames`) | `steam_id` (PK, 17 digits), `name` (as shown when blocked), `blocked_at` |
| `meta` `browser.explore` | «Рекомендации» | JSON in Wallpaper Engine's shape `{"favorites": [row id], "liked": [row id], "disliked": [row id], "custom": [ExploreCustomRow], "hasLikedAny": bool}`; seeded `ExploreState.defaultJSON` |
| `meta` `hotkeys` | global hot keys | JSON `[Hotkey]`; seeded `[]` |
| `meta` `apprules` | application rules, in order | JSON `[AppRule]` in the agent's `set-app-rules` field names, but with library references as targets (the window translates them); seeded `[]` |
| `meta` `wizard.shown` | the first-run wizard was shown | `1`; written by step 9 for **every library that existed before** (found at version 1 or more); a library made new by this code has no such key until `setWizardShown(true)` |
| `meta` `browser.explore.counter` | the last number given to a row of his own (`custom:<n>`; never given twice) | written on the first `addExploreCustomRow` |
| `meta` `updates.checked_at`, `updates.automatic` | the last update check that reached the Workshop (seconds); «Обновлять автоматически» (`0` off; absent or anything else: on) | not seeded |

**Step 9 loses nothing**, proven three ways (`NOTES.md`, "Schema 9", has the numbers). (1)
`SchemaNineTests.aDatabaseMadeByTheCommittedRoundTwoCodeOpensAndLosesNothing` carries the SQL dump
of a library written by the committed round 2 code (`git archive increment-11-r2`, commit d02dba3,
built in a scratch folder; `content/reports/r3-library/make-r2-library.sh` made it): every row of
all 20 tables of before is identical column for column (`quote()` of every column), `meta` gains
exactly four rows, the two new tables are empty, foreign keys are on and consistent, and the
playlists of both kinds with repeats, presets and day markers, the filter states, favourites,
collection, settings, preset, metadata and the pending job read back through the store. (2) The
binary file of that library, opened by the new `driftglass-library`. (3) Throw-away `cp -c` copies
of the clone of the owner's database (all three files: the database, its WAL and its shared
memory): from schema 6 straight to 9, and through the round 2 program to 8 and then to 9.

A database of schema 9 is refused by the programs of round 2 and before («schema version 9; this
program supports up to 8»).

### «Рекомендации» (what the window calls)

```swift
let rows = try store.exploreRows()                         // [ExploreRow] in the order shown; no network
let followed = try store.exploreRows(followedOnly: true)   // «Подписки»: followed rows and his own rows
let content = try await catalog.exploreRow(row, blocked: try store.blockedAuthorIDs())   // ExploreRowContent: ≤ 20 tiles
if row.isCustom, let name = content.learnedTitle { try store.setExploreCustomTitle(row.id, name) }
row.moreQuery                                              // «Больше»: the row as a Workshop query (page 1); nil for an author's or a collection's row
try store.followExploreRow(row.id, true)                   // ★
try store.rateExploreRow(row.id, .like)                    // 👍 / 👎 / .none (exclusive)
let mine = try store.addExploreCustomRow(category: .keyword, value: "ocean", sort: .mostRecent)   // «+»: keyword | author (17 digits) | collection (id or address)
try store.removeExploreCustomRow(mine.id)                  // 🗑 (his own rows only)
let state = try store.exploreState()                       // ExploreState; setExploreState / updateExploreState for anything else
```

- **The rows** (`ExploreRows.rows(state:genres:now:followedOnly:)`), built-in ones in this order:
  `recent-approved` «Последние одобренные обои» (Approved, `mostrecent`); `popular-now` «Сейчас
  популярно» (`trend`, 7 days); `best-of:<year>` «Лучшее за {год}» (`toprated` with
  `created_date_range_filter_start/end` = the current UTC year, `ExploreRows.yearRange`);
  `most-subscribed` «Больше всего подписчиков»; `recently-updated` «Недавно обновлено»;
  `collections` «Коллекции» (`section=collections`, `trend`, 90 days); then `genre:<tag>`
  «Популярные обои в жанре X» (`trend`, 90 days, the genre required) for every genre box that is on
  in the Workshop tab's filter, in the panel's order, without «Неопределенный жанр»
  (`ExploreRows.enabledGenres`); then his own rows. Liked rows move to the front (in the order he
  liked them), disliked rows to the end (`dimmed`).
- **Every query requires `Wallpaper` and `Everyone`** and excludes `Application`, `Asset` and
  `Unspecified` (for the item rows `WorkshopQuery.normalized` adds the first two, as for every
  query; for the collections row, which `normalized` leaves alone, `ExploreRows` adds them). `WorkshopQuery.trendDays` (new, 1, 7,
  30, 90 or 365) overrides the days of a trend sort; `WorkshopQuery.days` is what goes into the
  address and what Steam's echo is compared with.
- **A row of a browse query is one request** (page 1, 30 results, held ten minutes): the files of
  blocked authors are left out (`hiddenByBlock`), then 20 are chosen at random, the same 20 for
  the same row all day (`ExploreRows.choose`, seeded by the row id and the day), in Steam's order.
- **His own rows** (`ExploreCustomRow {id "custom:<n>", category keyword|author|collection, value,
  sort, title, createdAt}`): a keyword row is a browse query (`searchtext`, the sort of its own:
  `trend_year`, `trend_week`, `most_recent`, `subscriptions`); an **author's row** is the author's
  newest page plus the keyless details of its files (two requests; the author page carries no
  tags), only wallpapers rated Everyone, `top_rated` ordering them by stars; a **collection's
  row** is `GetCollectionDetails` plus the details of its first 30 files (two requests), only
  wallpapers rated Everyone (`hiddenByRating`). "A wallpaper rated Everyone" is
  `WorkshopBrowseItem.isEveryoneWallpaper`: tagged `Everyone` and `Wallpaper`, and not `Preset`,
  `Application` or `Asset` (the same as the browse rows ask of Steam). `learnedTitle` gives the author's name or the
  collection's title for `setExploreCustomTitle`.
- `ExploreRowContent {rowID, items, totalCount, hiddenByBlock, hiddenByRating, learnedTitle,
  requests, fetchedAt, fromCache}`; `isEmpty`: Wallpaper Engine removes empty rows. Errors are
  `WorkshopCatalogError` as for the Workshop tab.
- Refusals (`LibraryError.invalid`): a keyword without a letter or digit, an author that is not a
  public Steam id, a collection that is not an id or address, a sort that the category does not
  offer, the same category and value twice, more than 50 rows of his own; removing an unknown row
  is `notFound`.

### Related wallpapers

```swift
let query = try store.presetsQuery(of: wallpaperID)          // «Просмотр (N) пресетов»: the Workshop tab with childpublishedfileid
let n = try await catalog.presetCount(query)                 // total_count of page 1 (one request, held ten minutes)
let page = try await catalog.browse(query)                   // the presets grid; banner RelatedTexts.presetsBanner(title:)
let files = try await catalog.authorFiles(steamID: creator, sort: .newest, page: 1, ageGateConfirmed: try store.ageGateConfirmed())
files.totalCount                                             // N of «Просмотреть всё от {author} (N)»; banner RelatedTexts.authorBanner(author:)
let collection = try await catalog.collection(id: collectionID, ageGateConfirmed: try store.ageGateConfirmed())
let jobs = try store.requestSubscribeAll(workshopIDs: collection.itemIDs)    // «Загрузить все» (then open the collection's page in Steam)
try store.blockAuthor(steamID: creator, name: name)          // «Заблок. {author}»; unblockAuthor(steamID:) -> Bool
let blocked = try store.blockedAuthorIDs()                   // Set<String>; blockedAuthors() -> [BlockedAuthor] newest first
let (shown, hidden) = AuthorBlock.partition(tiles, blocked: blocked)   // the stub tile: RelatedTexts.blockedStub(count: hidden.count)
```

- **Presets** (`WorkshopQuery.presets(of:filter:ageGateConfirmed:page:)`): the filter state's query
  with `childpublishedfileid`, «Пресет» and «Обои» never excluded and «Одобренные» never required
  (presets are not approved). For a preset the window asks with its base (`presetBaseID`).
- **An author's files** (`WorkshopAuthorFiles {steamID, authorName, profilePath, sort, page,
  totalPages, totalCount, sortedCount, items: [WorkshopBrowseItem], hiddenByAge, sortLimited,
  requests, fetchedAt}`), Wallpaper Engine's three orders (`AuthorFilesSort`): `published_desc`
  «Недавно добавленные» is the author page's own order (page `page`, one request) plus the keyless
  details of its 30 files (one request) so that tags and ratings are known; `published_votes`
  «Лидеры рейтинга» (stars, then subscribers) and `last_updated` «Недавно обновлено» read the
  author's pages up to 300 files (one request each, held ten minutes) and their details (one per
  100), sort here, hold the list ten minutes and page it by 30 (`sortedCount`; `sortLimited` when
  the author has more than 300). They read at most 10 author pages, and a page that is not the
  one asked for (Steam's «Showing a-b» names another page) is `format-changed`, never a loop.
  Without the answered age question Questionable and Mature files are left out (`hiddenByAge`),
  and so is every file whose tags name no rating: a file the API did not answer (friends-only,
  for example) keeps the author page's title, preview and stars and has no tags, so it is shown
  only after the age question. The details of a newest page are held by the files the page
  lists, so a page that lists a new file gets its details asked.
- **A collection** (`WorkshopCollection {collectionID, title, creator, previewURL, childCount,
  items, nestedCollections, unavailable, hiddenByAge, notRead, requests, fetchedAt, fromCache,
  itemIDs}`): `GetCollectionDetails` (POST, `collectioncount=1&publishedfileids[0]=<id>`) for the
  children in the collection's `sortorder`, then the keyless details of the collection itself and
  of its first `limit` files (default and most 1000; one request per 100). At most
  `WorkshopCollection.childReadLimit` (10,000) distinct children of the reply are read; the rest
  count in `childCount` and `notRead`. Nested collections are named, not opened; result 9 files are `unavailable`. A collection Steam answers with result 9 is
  `.gone`; a reply without `collectiondetails` is `format-changed`.
- **Texts** (`RelatedTexts`): `presetsMenuTitle(count:)` «Просмотр (N) пресетов» («?» until known),
  `authorMenuTitle(author:count:)`, `relatedMenuTitle` «Связанные обои», `presetsBanner`,
  `authorBanner`, `blockMenuTitle` «Заблок. {author}», `unblockMenuTitle`, `blockedStub(count:)`
  «Заблокированных обоев: N. Нажмите чтобы увидеть их.», `blockListTitle`, `blockListEmpty` «У вас
  нет заблокированных пользователей.», `downloadAll` «Загрузить все».

### Updates and «Сверить подписки со Steam»

The Steam client keeps his items up to date itself; nothing is downloaded by the program.

```swift
// after every ClientWorkshopSession pass (no network):
let marks = try store.updateMarks(snapshot: pass.snapshot)          // [UpdateMark]: the badge «Обновление» / «удалено из Мастерской, копия сохранена»
// once a day (store.updateCheckDue()) and on «Проверить обновления»:
let report = try await store.checkUpdates(client: client, catalog: catalog)    // UpdateCheckReport
// «Обновлять автоматически» (default on)
try store.setAutomaticUpdates(false); try store.automaticUpdates()
// «Обновить» on a held update
let pass = try session.applyUpdate(workshopID: id)                  // the client's newer copy of this item, now
// «Сверить подписки со Steam» (his click)
let check = try session.checkSubscriptions()                        // SubscriptionCheckReport
```

- **`UpdateMark {key, workshopID, title, state (update|updating|gone), source (client|api),
  installedManifest, latestManifest, clientHolds, held, text}`**, for present Workshop items only:
  - an item the client holds (its files are in the client's Workshop folder): `update` when the
    client's files or the version it knows (`latest_manifest` of `WorkshopItemDetails`, or the
    log's «changed cached item … new manifest …») differ from `items.installed_manifest`;
    `updating` while the client fetches it (its `downloads` folder or the running job); `held`
    when the client has the newer files and «Обновлять автоматически» is off. A copy without a
    known manifest gets no mark: the next pass takes the client's as its baseline.
  - any other item: `update` when the Workshop's `hcontent_file`, stored by a check after the
    import, differs from the copy's manifest, or, for a copy without a known manifest, when the
    Workshop's `time_updated` is later than the import.
  - `gone`: the stored result 9 (`UpdateMark.goneText` «удалено из Мастерской, копия сохранена»);
    the files stay.
  - `text`: «Steam скачивает обновление», «Обновление: Steam скачает его сам», «Обновление скачано
    Steam: нажмите «Обновить»», or, for an item the client does not hold, that he subscribes in
    Steam for the client to fetch it. `UpdateMark.updateBadge` «Обновление».
- **`checkUpdates`**: one look at the client, then `GetPublishedFileDetails` for every present
  Workshop item the client does not hold (100 ids a request). The details are stored; an item
  without a known manifest whose `time_updated` is not later than its import takes the Workshop's
  `hcontent_file` as its baseline (`baselinesSet`); result 9 is stored (`gone` lists the new ones).
  `UpdateCheckReport {checkedAt, present, clientRead, clientHeld, askedAPI, requests, baselinesSet,
  gone, failure, automatic, marks}`, `updateCount`. A failure of the Workshop is `failure` (Russian)
  and the check stays due (`updates.checked_at` is written only by a check without a failure);
  without a catalogue the failure says the Workshop was not asked.
- **«Обновлять автоматически» off**: every `SteamImporter.pass` reads the setting itself, so
  every importer (`ClientWorkshopSession.pass`, the CLI's `steam import` and `steam watch`, the
  window's own look) passes the client's newer copy over (the event is `skipped` with the reason)
  unless the id or the folder is named; the item's job is `done`, not `importing`.
  `SteamImporter.holdClientUpdates = true` holds updates even while the setting is on; false does
  not override the setting; `applyUpdate(workshopID:)` imports it now (beside the old copy, swapped
  in, settings kept, as every client update).
- **`SubscriptionCheckReport {checkedAt, steamRootExists, manifestRead, rowInstalled, listed,
  added, queued, left, awaitingConfirmation, unsubscribedWithCopy, noAccess, missing,
  removedCopies, counts, problem, notes}`** from one `pass()` (the sync and the importer): new ids
  of the client's list become subscriptions and wait for the client's download (`queued`, jobs in
  `waiting(steam)`); ids that left the list are marked «отписано в Steam» with the copy kept
  (`left`, after the two-look rule of `syncClient`; `awaitingConfirmation` until then);
  `unsubscribedWithCopy` lists every such copy for «Удалить копию» (`remove(key:)`, his click);
  Access Denied (15) is `noAccess` («нет доступа в Steam») and not `missing`; `problem` says in
  Russian why the list could not be read (no Steam folder, no whole `appworkshop_431960.acf`, the
  row not installed). Nothing is deleted by the check but the copy of his own confirmed
  «Отписаться» (`removedCopies`), as `syncClient` always did.

### Profiles, hot keys, application rules, the wizard

```swift
let display = try store.profileDisplay(fromDisplayPlaylist: uuid)          // a display's playlist as a profile entry (nil when empty)
let (profile, replaced) = try store.saveProfile(name: "Работа", layout: .separate, displays: [
    WallpaperProfile.Display(display: uuid1, wallpaper: key, presetName: "Тихо"), display!])
let load = try store.loadProfile(name: "работа")       // ProfileLoad {profile, strips, missingKeys}: display playlists rewritten
try store.profiles(); try store.profile(name:); try store.deleteProfile(name:); try store.renameProfile(from:to:)
try store.setHotkey(Hotkey(action: .pause, keyCode: 35, modifiers: [.control, .shift]))   // HotkeyChange {hotkeys, displaced, replaced}
try store.hotkeys(); try store.setHotkeys(list); try store.removeHotkey(action:value:location:); try store.hotkey(action:value:location:)
try store.addAppRule(AppRule(app: "com.example.game", name: "Game", condition: .fullscreen, action: .pause))   // goes first
try store.appRules(); try store.setAppRules(list); try store.replaceAppRule(at:with:); try store.removeAppRule(at:); try store.moveAppRule(from:to:)
try store.wizardShown(); try store.setWizardShown(true)
```

- **`WallpaperProfile {id, name, layout, displays, createdAt, updatedAt}`**; `Layout` is the agent's
  `separate|clone|span`; `Display {display, wallpaper, presetName, playlist}` where `display` is a
  display key (a UUID, kept in capitals, or `id:<n>`) or `all` (`Display.allDisplays`, for clone
  and span, which then take exactly one entry); `playlist` is a copy `{name, settings:
  PlaylistSettings, entries: [{itemKey, presetName, dayEnd}]}`. A display shows a wallpaper or a
  playlist, never both; at most 16 displays; every key must be in the library (`notFound`).
  Saving under a name that exists (case ignored) overwrites it, as in Wallpaper Engine
  (`replaced`). `loadProfile` writes each display's playlist from the profile (entries whose
  wallpaper is no longer in the library are left out and named in `missingKeys`, as is a missing
  wallpaper of a display) and returns the profile: the window then sends `set-layout` and per
  display `set` or `set-playlist`. Deleting or renaming a profile takes its hot keys and its
  application rules along (`loadprofile` targets).
- **`Hotkey {action, keyCode, modifiers, value, location, title}`** (Wallpaper Engine's
  `shared.hotkeys[]` with macOS virtual key codes): `Action` `pause`, `stop`, `mute`,
  `nextwallpaper`, `togglerecord`, `screensaver`, `windowbrowser`, `windowsettings` and the three
  assigned in the window, `wallpaper` (value: item key), `playlist` (value: saved playlist name),
  `profile` (value: profile name); `location` is the display a wallpaper or playlist key acts on
  (nil: the selected one). Not there, by the contract: «Скрыть ярлыки рабочего стола», «Сделать
  снимок экрана», «Редактор». `Modifier` `control|option|shift|command` with `carbonMask`
  (`RegisterEventHotKey`), `carbonModifiers`, `symbol`, `combination`. Valid (`problem`): a key
  code 0…127 with a modifier, or a function key F1…F20 alone (`Hotkey.functionKeyCodes`); a value
  exactly for the three that need one. `setHotkey` replaces the key of the same target and removes
  any key of another action with the same combination (`displaced`), as Wallpaper Engine does.
  `HotkeyList.groups` is the dialog in Wallpaper Engine's order with its Russian labels
  (`Action.title`). A saved playlist's keys follow its rename and go with its deletion.
- **`AppRule {app (bundle id), name, condition, action, target}`** has the field names of the
  agent's `set-app-rules` entry, but not its targets: the agent takes a `loadwallpaper` target as
  a path or what `set` takes, so **the window translates** an item key into that (playlist and
  profile names pass as they are when the agent lists them). `name` follows the agent's rule (1 to
  200 characters, no control character; `AppRule.isValidName`), because the agent refuses the
  whole list for one bad name. `Condition` `running` «Запущено», `focused` «Выбрано», `covered` «Развёрнуто», `fullscreen`
  «В полный экран», `playingaudio` «Воспроизводит аудио»; `Action` `run`, `mute`, `pause`,
  `pauseall`, `stop`, `loadwallpaper` (target: item key), `loadplaylist` (saved playlist name),
  `loadprofile` (profile name). `Condition.actions` is what Wallpaper Engine offers per condition
  (no `run` while merely running, no `stop` for sound; «Приостановить все» needs several displays,
  which the window decides). `setAppRules` checks every rule, and that the target of a new or
  changed rule exists (a rule already stored unchanged is not checked again, so a stale one does
  not block the editor); `staleAppRules() -> [Int]` lists the indexes of rules whose target is
  gone, which the window should not send. The first rule matches first; a new rule goes first.
  `AppRule.activeBanner(name:)`. A saved playlist's or profile's rules and hot keys follow its
  rename and go with its deletion; an item's (`loadwallpaper` rules, `wallpaper` hot keys) go
  when its row is deleted (`remove(key:forget:true)`).
- **The wizard**: `wizardShown()` is false only for a library this code made new; the window shows
  the wizard then and calls `setWizardShown(true)` at its end.

### Commands (JSON with `--json`)

```
explore [rows] [--followed]                 [ExploreRow]
explore fetch <row id> [--refresh]          ExploreRowContent (the network; blocked authors left out); exit 3 for an unknown row
explore state                               ExploreState
explore follow <row id> on|off              ExploreState
explore rate <row id> like|dislike|none     ExploreState
explore add keyword|author|collection <value> [--sort <WorkshopSort>]     ExploreCustomRow
explore remove <custom:n>                   ExploreState
related presets <id> [--page N] [--count]   WorkshopBrowsePage, or {workshopID, count, title, address}
related author <steam id> [--sort published_desc|published_votes|last_updated] [--page N] [--refresh]    WorkshopAuthorFiles
related collection <id or address> [--limit N] [--refresh]                  WorkshopCollection
related blocked | block <steam id> [--name N] | unblock <steam id>          [BlockedAuthor] | BlockedAuthor | {"unblocked": bool} (exit 3 when not blocked)
updates [marks]                             [UpdateMark] (looks at the client; no network)
updates check [--no-api]                    UpdateCheckReport; exit 5 with a failure (--no-api: the Workshop is not asked)
updates auto [on|off]                       {"automatic": bool}
updates apply <id>                          {workshopID, events, marks}; exit 2 when nothing was imported
subscriptions check                         SubscriptionCheckReport; exit 3 without a Steam folder, 2 when the list was not read
profiles [list] | show <name>               [WallpaperProfile] | WallpaperProfile
profiles save <name> [--layout L] [--wallpaper <display>=<key>[@<preset>]]... [--playlist-of <display>]...   WallpaperProfile
profiles load <name>                        ProfileLoad; exit 2 when keys are missing
profiles delete <name> | rename <old> <new>
profiles hotkeys [list] | set --action A --key N [--mod M]... [--value V] [--location D] [--title T] | remove --action A [--value V] [--location D]    [Hotkey]
profiles apprules [list] | add --app B [--name N] [--condition C] [--action A] [--target T] | remove <i> | move <from> <to>                        [AppRule]
profiles wizard [show] | profiles wizard set on|off                         {"shown": bool}
```

## 1.1.0: one-click subscribe, «ЗАКРЫТЬ» that closes, the Workshop at once

Basis: docs/02-architecture.md, "Increment 12 contract: 1.1.0", and the research of 2026-12-09
(steam, workshop). What changed in this package, and the interfaces the window codes against.

### `driftglass-steamugc` (rule 1: Steamworks under app 431960, subscribe and unsubscribe only)

A new executable product, for `Contents/Helpers` of the bundle. Files: `SteamUGC.swift` (the
result, the library protocol, the loader, the session, the command line), `SteamUGCClient.swift`
(what the window calls), `Sources/driftglass-steamugc/main.swift` and
`Sources/driftglass-steamugc/steamugc.entitlements`.

```
driftglass-steamugc subscribe|unsubscribe|state <id>... [--follow <id>] [--json]
driftglass-steamugc count|subscribed [--json]          how many items the account subscribes to
driftglass-steamugc subscribed <id>... [--json]         the same as state
driftglass-steamugc --version                           "driftglass-steamugc 1.0.0" (LibraryBuild.text)
```

An id is 1 to 20 digits, not 0, within 64 bits; a repeated id is asked once. One JSON object per
line on standard output, every name always written (null when missing), keys sorted:

```
{"bytesDownloaded":0,"bytesTotal":52000000,"count":null,"detail":null,"eresult":1,"id":"3900000101","initMs":34,
 "result":"ok","state":{"downloading":false,"installed":false,"legacy":false,"needsUpdate":false,"pending":true,"raw":33,"subscribed":true}}
```

| `result` | exit | When |
|---|---|---|
| `ok` | 0 | done; for `subscribe`/`unsubscribe` Steam's EResult was 1 |
| `failed` | 1 | a usage error (`detail` starts with `usage`), a call handle of 0, a failed call, a result of the wrong size, an EResult other than 1 (`eresult`, 15 is Access Denied), an answer for another id |
| `steam-not-running` | 3 | no `steam_osx` process, or the process table cannot be read; the helper never starts Steam |
| `library-missing` | 4 | no `libsteam_api.dylib` at `<Steam root>/Steam.AppBundle/Steam/Contents/MacOS/Frameworks/Steam Helper.app/Contents/MacOS/`, or `dlopen` failed |
| `library-untrusted` | 4 | it is a link or not a regular file, its signature does not satisfy `anchor apple generic and certificate leaf[subject.OU] = "MXGJJ98X76"`, or it changed between the check and the load |
| `interface-missing` | 4 | one of the 13 names below is not exported, or `SteamUGC_v021`/`SteamUtils_v011` gave no interface |
| `init-failed` | 5 | `SteamAPI_InitFlat` answered 1, 2 or 3; `detail` has its meaning and Steam's message |
| `timeout` | 6 | a subscribe or unsubscribe not completed within 20 s |
| `not-allowed` | 1 | the real library, from a helper that is not `/Applications/<name>.app/Contents/Helpers/…` and without `DRIFTGLASS_STEAMUGC_ALLOW_REAL=1` |

With several ids the exit code is that of the first line that was not `ok`. A refusal before the
session (the last six rows, a usage error) is one line without an id.

- **Order of one run.** Command line; a running client; the interlock; the file (`lstat`, regular,
  no link); the signature (`SecStaticCodeCreateWithPath` + `SecStaticCodeCheckValidity` with the
  requirement above; library validation is off for this helper, so it checks Valve's signature
  itself); the same device and inode again; `setenv SteamAppId=431960`, `SteamGameId=431960`;
  `dlopen(RTLD_NOW | RTLD_LOCAL)`; the inode once more; `dlsym` of
  `SteamAPI_InitFlat, SteamAPI_Shutdown, SteamAPI_RunCallbacks, SteamAPI_SteamUGC_v021,
  SteamAPI_SteamUtils_v011, SteamAPI_ISteamUGC_{SubscribeItem, UnsubscribeItem, GetNumSubscribedItems,
  GetItemState, GetItemDownloadInfo}, SteamAPI_ISteamUtils_{IsAPICallCompleted, GetAPICallResult,
  GetAPICallFailureReason}` (`SteamUGC.symbolNames`); `SteamAPI_InitFlat`; the command;
  `SteamAPI_Shutdown` exactly once on every path after a successful init, never after a failed one.
  `SteamAPI_RestartAppIfNecessary` is never called; no Steam config, token or cookie file is named in
  these sources (a test reads them for the names).
- **Subscribe / unsubscribe.** `SubscribeItem(ugc, id)` (0 → `failed`); every 50 ms
  `SteamAPI_RunCallbacks` and `IsAPICallCompleted`; when done, `GetAPICallResult(utils, call, buf, 12,
  1313 or 1315, &failed)`: Int32 eResult at 0 and UInt64 id at 4 (macOS packs callbacks by 4),
  read with `loadUnaligned`. Then `GetItemState` and `GetItemDownloadInfo` go into the line.
- **`--follow <id>`** after the command, only when every line of the command was `ok` (a refused or
  timed-out subscribe is not followed: one line, its exit code): a line every 500 ms with the state
  and bytes, until the item is installed with neither a download nor a pending one (exit 0), when
  standard input closes (the window keeps a pipe open and closes it to stop; exit 0), or after 30
  minutes: then a last `timeout` line with the state as it is, exit 6. Steam shows Wallpaper Engine
  as running while the helper runs.
- **`state`, `count` and `subscribed` call no Subscribe or Unsubscribe** (tested).
- **The C functions** are declared as `@convention(c)` types written from the public flat-API
  names (`DylibSteamUGC`); nothing of Valve's SDK is in the repository.
- **Signing (for the bundle).** `build-app.sh` should sign it with `--options runtime --identifier
  local.driftglass.steamugc --entitlements Packages/LibraryKit/Sources/driftglass-steamugc/steamugc.entitlements`
  (only `com.apple.security.cs.disable-library-validation`, the key the research proved); its
  entitlement check becomes "the audio helper: audio-input; driftglass-steamugc:
  disable-library-validation; everything else none". Not done here (not this package).

**What the window calls** (`SteamUGCClient`, a `Sendable` final class):

```swift
let ugc = SteamUGCClient.inBundle(Bundle.main.bundleURL)          // <bundle>/Contents/Helpers/driftglass-steamugc
let results = await ugc.subscribe([presetID, baseID])           // [SteamUGCResult], one per id, in order; one Steam session
let gone = await ugc.unsubscribe([id])
let states = await ugc.state([id])                               // subscribed, installed, downloading, bytes
let count = await ugc.count()
let last = await ugc.follow(id, subscribeFirst: false) { line in … }   // progress every 0.5 s; cancel the task to stop; .ok only when settled
if results[0].fallsBackToSteamPage { /* open the item's page in Steam as in 1.0.0; show results[0].russianText */ }
```

- The limit of a run is 30 s for one id plus 20 s for each further one (`limitSeconds`,
  `perExtraIDSeconds`); `follow` 30 minutes plus 30 s. At the limit, and when the caller's task is
  cancelled, the helper's standard input is closed, TERM follows after 2 s and KILL after 5 s.
- `follow` returns `ok` only for a line whose state `isSettled`. With `subscribeFirst`, a subscribe
  that is not `ok` is returned as it is. A run that ends before the file is settled returns its last
  line (state and bytes kept) as `timeout` (the helper's 30 minutes or the window's limit) or
  `failed` (it ended otherwise, a cancelled caller included).
- `fallsBackToSteamPage` is true for `steam-not-running`, `library-missing`, `library-untrusted`,
  `interface-missing`, `init-failed` and `not-allowed`; `russianText` is the tile's reason («Steam не
  запущен», «Steam отказал в доступе к этому файлу», …). A helper that cannot be started is
  `library-missing` with the reason in `detail`.
- An invalid id is answered `failed` without starting anything. A preset's base is not subscribed by
  Steam on its own through this call: the window passes both ids (and asks «Подписаться на оба?»).
- Tests and the window's self-test replace the process with `SteamUGCHelperRunning`
  (`run(arguments:limit:line:) async -> SteamUGCHelperExit`).

### The launcher that follows «ЗАКРЫТЬ» (`SteamRowGate`)

```swift
public static let contentLogRelativePath = "logs/content_log.txt"
public static func launcherText(bundle: String, contentLog: String, openTool: String = "/usr/bin/open") -> String
```

The Mac client's «ЗАКРЫТЬ» asks the process it started to terminate as an application
(`NSRunningApplication`), which a shell script is not, and gives up without a signal; it does write
«AppID 431960 state changed : …,Terminating,» into `content_log.txt`. The launcher (exact text in
`SteamRowGate.launcherText`, as the research wrote it) starts `open -W -a <bundle> --args --show
installed`, follows `<Steam root>/logs/content_log.txt` from its end with `tail -n 0 -F` (a renamed,
truncated or later-created log is followed too), and on such a line for 431960 runs
`<bundle>/Contents/MacOS/Driftglass --quit-window`, waits at most 10 s by the clock for `open` to
end, ends it with KILL when it is still there, ends its own children with KILL and exits 0. ⌘Q ends
`open` and with it the launcher. TERM and INT still close the window when they arrive; nothing
depends on them (Steam may start the script with signals blocked).

The gate passes `contentLog: <canonical Steam root>/logs/content_log.txt`; the launcher only reads
that file, so the "two files only" write rule and its test stand. The 1.0.0 launcher now compares as
different and the next `driftglass-steamrow patch` (the agent runs it at its start) replaces it by
temporary file and rename, also while Steam runs; a launcher that is running keeps its old text.

### The Workshop's speed

| File | What it holds |
|---|---|
| `WorkshopDiskCache.swift` | `WorkshopDiskCache`: pages and pictures on disk |
| `GIFFirstFrame.swift` | `GIFFirstFrame`: where a GIF's first frame ends, and the cut |
| `WorkshopTransport.swift` | `WorkshopRequest.priority` and `firstFrame`; the two lanes; `Range` reading |
| `WorkshopCatalog.swift` | the disk cache, cache policies, staleness, shared requests in flight, prefetch, picture purposes |

**Rule 6 as built** (the research's proposed wording; the contract's 1.1.0 asks for "parallel picture
loads within the host limits"):

| Rule | How it is kept |
|---|---|
| pages and API: at most one start a second, retries and redirects included | `StartGate` of the page lane, `pacingSeconds` 1 |
| … in the order interactive, visible, prefetch, revalidate, then of asking | the lane hands the next start to the most urgent waiting request |
| pictures: at most 6 at a time per picture host, no pacing by the second | one `StartGate` per host, `picturesPerHost` 6, `picturePacingSeconds` 0; a second `URLSession` with `httpMaximumConnectionsPerHost` 6 |
| after a 429 or 5xx from a picture host: one at a time and one a second for 60 s, not before `Retry-After` | `StartGate.throttle(for:retryAfter:)`, `pictureThrottleSeconds` 60, `throttledPictureInterval` 1 |
| a request nobody waits for any more sends nothing | a waiting request whose task is cancelled leaves its lane without a start and is not counted; the catalogue cancels a shared request when its last caller is cancelled |
| a tile or preview is read only to the end of its first frame | `firstFrame`: `Range: bytes=0-65535`, then twice as much each time, at most 2 MiB (`firstFrameChunkBytes`, `firstFrameMaximumBytes`); a GIF comes back cut behind frame 0 plus `0x3B`; another format comes whole, the rest in one more request; a host answering 200 is read until frame 0 is complete and the transfer is stopped; a `Content-Range` that does not fit is an error |
| 20 s, 4 attempts on 429/5xx, 16 MiB a page, 8 MiB a picture, sign-in redirects never followed, signed out, no cookies | unchanged |

`startedRequests` counts every attempt of both lanes (every `Range` part too). The live shape check
(`workshop check`) still paces pictures at 1.5 s per host through `picturePacingSeconds`.

**The disk cache** (`WorkshopDiskCache(directory:limits:lifetimes:now:freeSpace:)`). The window
passes `WorkshopDiskCache.directory(inCacheDirectory: <support>/cache)` = `<support>/cache/workshop`;
the files live in its `v1` folder: `pages/<sha256(key)>.json` (`{key, kind, storedAt, value}`, the
parsed value, never HTML), `pictures/<sha256(address)>.<ext>`, `previews/<sha256(address)>.<ext>`.
Folders 0700, files 0600, written under a temporary name and renamed; reading moves the access time;
trimmed least recently used first to 80 % of 16 MiB pages, 160 MiB pictures, 64 MiB previews
(240 MiB): a folder as soon as a write takes it over its limit (a running byte count per folder,
set again by each trim), everything with the lifetimes when opened and every 64 writes; a file
stamped more than 60 s in the future (a clock that was ahead) is deleted when read or trimmed, and a
page stored less than that in the future counts as stale; nothing is written below 2 GiB free (or when the free space
cannot be read); a file that does not read back as what it claims is deleted; a cache error never
fails a request. Lifetimes (fresh: used without asking; usable: shown at once and asked again):
browse pages, rows, preset queries and collections 10 min / 24 h; item pages and details 1 h /
7 days; author pages and an author's files 1 h / 24 h; tile pictures 30 days and previews 7 days
after their last use, never asked again while kept. `removeAll()`, `usage()`, `trim()`,
`removePicture(address:kind:)`.

**What the window calls** (everything of 1.0.0 stays, with the same meaning):

```swift
var configuration = WorkshopCatalog.Configuration()
configuration.diskCache = WorkshopDiskCache(directory: WorkshopDiskCache.directory(inCacheDirectory: paths.cacheDirectory))
let catalog = WorkshopCatalog.live(configuration: configuration)

if let shown = await catalog.cachedBrowse(query) { /* tiles at once; shown.staleness: .fresh(age:) or .stale(age:) */ }
let page = try await catalog.browse(query, policy: .normal, priority: shown?.staleness?.isStale == true ? .revalidate : .interactive)
let page = try await catalog.browse(query, policy: .refresh)                 // «Перезагрузка»
let next = try await catalog.prefetch(nextQuery)                             // page+1 and its 30 thumbnails at .prefetch; .unavailable, no request, when the held page before it is the last
let tile = try await catalog.picture(address: item.thumbnailURL!, purpose: .tile, priority: .visible)   // or .prefetch
let large = try await catalog.picture(address: details.previewURL!, purpose: .preview, priority: .interactive)
let held = await catalog.cachedPicture(address: address, purpose: .tile)     // memory or disk, no network
await catalog.forgetPicture(address: address)                               // it did not decode: asked again next time
let many = await catalog.pictures(addresses, purpose: .tile, priority: .visible)   // (fetched, held, failed)
let shownDetails = await catalog.cachedDetails(id: id, tile: tile)          // fresh or stale, 7 days
let details = try await catalog.details(id: id, tile: tile, policy: .normal, priority: .prefetch)   // hover: .prefetch
let author = try await catalog.author(steamID: creator, page: 1, policy: .normal, priority: .prefetch)
let heldAuthor = await catalog.cachedAuthor(steamID: creator, page: 1)
```

- `WorkshopCachePolicy`: `normal` (memory or disk while fresh, else Steam), `refresh` (Steam),
  `cacheOnly` (held, fresh or stale; else `.unavailable`). The old `refresh: Bool` forms are
  `normal`/`refresh` at `.interactive`.
- `WorkshopStaleness` (`network`, `fresh(age:)`, `stale(age:)`, `isStale`, `age`) is set on
  `WorkshopBrowsePage`, `WorkshopItemDetails` and `WorkshopAuthorPage` (`staleness: WorkshopStaleness?`)
  when they come from memory or disk; nil when Steam was asked just now. `fromCache` is true for
  memory and disk alike.
- **Shared requests.** A second caller of the same page, details, author page or picture while the
  first is in flight joins it (one request). When every waiting caller is cancelled the request is
  cancelled; a cancelled caller whose request others still wait for gets its `CancellationError`
  when the request ends. A joining caller does not raise the request's priority.
  `requestsInFlight` counts them.
- **Pictures.** `firstFrameOnly` (true) asks every picture with `firstFrame` and keeps a GIF cut
  behind its first frame (the catalogue cuts what a transport sends whole). The memory cache keeps
  24 MiB as before; the disk keeps the rest. `purpose` chooses the disk folder (`.tile` →
  `pictures`, `.preview` → `previews`). `picture(address:)` is `.tile` at `.visible`.
- Without a disk cache (`diskCache` nil, the default) the catalogue behaves as in 1.0.0.
- Related, collections and «Рекомендации» rows use the same memory and disk through `fresh` and
  `remember`.

**`driftglass-library workshop speed`** `[the options of browse] [--pictures 0..29] [--requests 1..30]
[--cache <folder>] [--json]`: one browse page (Approved always required) and the first frames of its
first thumbnails rated Everyone through the real transport, timed (`WorkshopSpeedReport`: page ms,
each picture's bytes, type, ms and whether it came from the cache, all pictures' ms, requests
started). Nothing is kept unless `--cache` names a folder for a disk cache; no picture is written
anywhere else. At most 30 requests (`requestBudget`).

## 1.1.1: the Steam row keeps itself

The LibraryKit part of the increment 13 contract (rules 1 to 5): the lock of every patch, the
keeper `driftglass-steamrow watch`, its launchd job `driftglass-steamrow service`, its settings and
log, and the reader of running applications in the content log for «Перезапускать Steam сразу».

| File | What it holds |
|---|---|
| `SteamRowGate.swift` | the lock in `patch()` and `unpatch()`, `applicationCacheStamp()`, `SteamRowReport.isRetryable`, `SteamRowCommand.testClients`, `service` and `watch` in the command line |
| `SteamRowKeeper.swift` | `SteamRowSettings`, `SteamRowLog`, `SteamRowWindowOpener`, `SteamRowKeeper`, `SteamRowWatch` |
| `SteamRowService.swift` | `SteamRowService`, `SteamRowLaunchctlRunning`, `SystemLaunchctl` |
| `SteamContentLog.swift` | `SteamContentLog` |
| `ProcessList.swift` | `ProcessList.Entry`, `ProcessList.processes(named:)` |
| `Sources/driftglass-steamrow/WatchLoop.swift` | the run loop of `watch`: ticks, sleeps, TERM and INT |

### The lock (rule 2)

`SteamRowGate.patch()` and `unpatch()` hold an exclusive `flock` on
`<support>/steam-backup/patch.lock` (created when missing, never deleted) for their whole run:
leftovers, the read, the backup, the write and the read back. Any process that patches through the
gate (the keeper, the agent's helper, the window's helper) takes the same lock, so two patchers at
once end with one `patched` and one `already` (one backup). A root that may not be written (the
interlock; a support folder inside the Steam folder given or inside the account's; a test root
inside the account's Steam folder) is refused before the lock file is made. The
lock is waited for at most `Configuration.lockTimeout` (30 s); then the answer is `failed`, `detail`
"another patch or unpatch held the lock … for more than 30 s; nothing was written", and nothing is
written. A process that dies releases its lock (the kernel does; tested with a holder killed by
KILL).

**`status()` takes no lock.** The gate writes by temporary file and rename, so a reader sees a whole
file; the client may write in place. A file that does not parse is `format-changed` (exit 5), one
that is missing or cannot be read `failed` (exit 1), both with `changeNumber` null.
`SteamRowReport.isRetryable` (Swift only, not in the JSON) is true for exactly these:
`changeNumber == nil && (result == .formatChanged || result == .failed)`. **A caller that gets a
retryable status asks again 2 s later; only the same answer for an unchanged file
(`applicationCacheStamp()`, or size and modification time) is final.** From the command line: exit
5, or exit 1 with `"changeNumber":null`, is retryable in the same way.

### `driftglass-steamrow watch`: the keeper (rules 1, 2, 3, 5)

```
driftglass-steamrow watch [--steam-root <path>] [--support-dir <path> | --support <path>] [--bundle <path>]
```

It runs until TERM or INT (it logs `keeper ended: TERM` and exits **0**) or until the setting `keep`
is off at an event (it logs why and exits **0**). A refused command line prints the helper's usual
failure object (`"result":"failed"`, `detail`) and exits **1**. It prints nothing else.

- **Where.** Steam root: `--steam-root`, else `DRIFTGLASS_STEAM_ROOT`, else the real one; the real
  one only from the installed helper (`/Applications/<name>.app/Contents/Helpers/`) or with
  `DRIFTGLASS_STEAMROW_ALLOW_REAL=1`, exactly as `patch` (else exit 1, `detail` starting
  `interlock`). `<support>`: `--support-dir`, else `DRIFTGLASS_RUNTIME_DIR`, else
  `~/Library/Application Support/Driftglass`; a root that is not the real one needs a support folder
  that is not the application's own (else exit 1). `<bundle>`: `--bundle`, else the bundle that holds
  the helper, else `/Applications/Driftglass.app`.
- **Refused at the start, before anything is written** (exit 1): a support folder inside the Steam
  root given, inside the account's Steam folder or inside `~/Library/LaunchAgents`; a test root inside
  the account's Steam folder. (Before the review of 1.1.1 such a keeper wrote its lock and log into
  the Steam root and retried a refused patch every 60 s.)
- **What it does** (`SteamRowKeeper`, the contract's numbers):
  - every 2 s one look at the process table (`ProcessList.processes(named: "steam_osx")`, pid and
    start time); a client run is the oldest `steam_osx` (pid and start time);
  - **repair**: with no client, a patch (`--if-needed` semantics, under the lock) at its start and at
    the first look after the last client ended, so within 2 s; at most one attempt in 10 s; after
    `failed` or `format-changed` again 60 s later while the client stays closed; after
    `steam-running` again after the 10 s; `patched`, `already` and `not-installed` end the repair
    until the next client run ends;
  - **while a client runs**: a `stat` of the application cache every 2 s (`applicationCacheStamp()`);
    a parse (`status()`) when the stamp changed, once 5 s after a client run was first seen, and once
    at the keeper's start; a retryable answer is looked at again 2 s later, once per stamp, then only
    at the next change;
  - **a reset** (installed, not patched, a change number): the window is told once per client run
    and change number by `/usr/bin/open -n -a <bundle> --args --steam-row-reset`
    (`SteamRowWindowOpener`, waited for at most 10 s), unless the settings say `onReset` `nothing`;
  - **an unreadable process table** counts as a running client of unknown identity: nothing is
    written, no run starts or ends (logged once).
- **Settings** (`SteamRowSettings`, `<support>/steamrow-settings.json`, `{"keep": bool, "onReset":
  "ask|restart|nothing"}`) are read at each event: the start, a client started or ended, before a
  patch, before telling the window. Absent, unreadable, larger than 64 KiB, a link or not a JSON
  object: the defaults `true`, `ask`; a member that is absent or of another type takes its default
  alone. `keep` false: the keeper logs `keep is off in steamrow-settings.json (at <event>): the keeper
  ends` and exits 0. The window writes the file (`SteamRowSettings.write(supportDirectory:)`, one line
  `{"keep":true,"onReset":"ask"}` and a line break).
- **Log** (`SteamRowLog`, `<support>/steamrow.log`): one line per event,
  `<UTC ISO 8601> <event>`; at most 1,000,000 bytes, then the file becomes `steamrow.log.1` (the older
  one is replaced) and a new one starts; control characters become spaces, a line is cut at 1000
  characters. The events: `watch: the account's Steam folder` or `watch: a test Steam folder <path>`;
  `keeper started, version <v>`; `client started: pid <n>`; `client ended: pid <n>`; `patch:
  <result>, change <n>, launcher <state> (<detail>)`; `row: installed <b>, patched <b>, change <n>`
  (when it differs from the last); `status: <result> …; looked at again in 2 s` or `… when the file
  changes`; `reset found: change <n>, client pid <n>`; `window told: change <n>, onReset <word>`;
  `window not told: onReset is nothing`; `window could not be told: <why>`; `process table
  unreadable: …` and `… readable again`; `keep is off …`; `watch: another keeper holds
  steamrow-watch.lock; waiting for it to end`; `keeper ended: TERM` (or `INT`). No account and
  nothing of Steam's token files: the keeper reads only what the helper reads.
- **One keeper per support folder**: `<support>/steamrow-watch.lock` (exclusive `flock`, held for the
  keeper's life). A second keeper logs that it waits, looks again every 2 s, and ends with 0 on TERM
  (`keeper ended: TERM (it never ran)`).
- **Test variables, honoured only for a root that is not the real one**:
  - `DRIFTGLASS_STEAMROW_TEST_RUNNING`: `0` no client, `1` one client (pid 1, started 0), or (new)
    the absolute path of a file read at each look: missing, empty or `0` is no client, otherwise
    each line `<pid> [<started>]` is one (`SteamRowCommand.testClients`). `status`, `patch` and
    `unpatch` take the file form too.
  - `DRIFTGLASS_STEAMROW_TEST_OPEN`: an absolute path run instead of `/usr/bin/open` with the same
    arguments (`-n -a <bundle> --args --steam-row-reset`). **For a root that is not the real one
    without it, the window is never started** (`window could not be told: a Steam root that is not
    the real one starts no window (name DRIFTGLASS_STEAMROW_TEST_OPEN)`).
  - `DRIFTGLASS_STEAMROW_TEST_TIME_SCALE`: a factor above 0 and at most 1 for every interval
    (0.05: looks every 0.1 s, 0.5 s between attempts, 3 s after a failure).

### `driftglass-steamrow service` (rule 4)

```
driftglass-steamrow service install|remove|status [--json] [--label <label>] [--support <dir>]
                    [--launch-agents <dir>] [--steam-root <dir>] [--reload]
```

- **The real label** `local.driftglass.steamrow` (the default) only with the real folders: no
  `--support` other than `~/Library/Application Support/Driftglass`, no `--launch-agents` other than
  `~/Library/LaunchAgents`, no `--steam-root`. **`install` and `remove`** of it only from the
  installed helper (`SteamRowCommand.isInstalledHelper`); **`status`**, which only reads
  (`launchctl print`, two `stat`s, the settings), from any helper, so that `tools/app-install.sh
  --dry-run` can ask the new bundle's helper in `build/` before it is installed. (In Swift the real
  folders are `Environment.defaultSupportDirectory` and `Environment.launchAgentsDirectory`, whose
  defaults are those two; tests give folders of their own.)
- **Test labels** start with `local.driftglass.steamrow.test-` (and have more after it); they need
  `--support` and `--launch-agents`. Neither may be or lie inside `~/Library/LaunchAgents`, the
  application's support folder, the account's Steam folder or the `--steam-root` given; `install`
  needs `--steam-root`, a root that is neither the real one nor inside it, which the job's `watch`
  is given. Labels hold letters, digits, `.`, `-`, `_`. Anything else is `refused`.
- **`install`** writes `<support>/launchd/<label>.plist` and the same bytes to
  `<launch-agents>/<label>.plist`, each only when it is missing or its bytes differ (the window
  installs at every start; an unchanged login copy is not replaced):

  | Key | Value |
  |---|---|
  | `Label` | the label |
  | `ProgramArguments` | the helper itself (its resolved path) and `watch`; for a test label also `--steam-root <root> --support-dir <support>` |
  | `RunAtLoad` | true |
  | `KeepAlive` | `{SuccessfulExit: false}` |
  | `ProcessType` | `Background` |
  | `LowPriorityIO` | true |
  | `LimitLoadToSessionType` | `Aqua` |
  | `StandardOutPath`, `StandardErrorPath` | `<support>/steamrow-launchd.log` |

  Then `launchctl print gui/<uid>/<label>`: a job loaded with another program path, or with this
  program but no process (its keeper ended with 0), or any with `--reload`, is booted out first
  (waited for until launchd no longer knows it, at most 10 s); one loaded with this program and
  running is left (`already`). Then `launchctl bootstrap gui/<uid> <launch-agents>/<label>.plist`
  (tried up to five times), and up to 3 s for its process.
- **`remove`** boots the job out (waits as above) and deletes both files (regular files only).
- **`status`** reads: `launchctl print`, the two files, the settings.

One JSON object on one line, always with these twelve names (`--json` is accepted and changes
nothing):

```
{"action":"install","description":"<support>/launchd/<label>.plist","descriptionPresent":true,"detail":null,"label":"local.driftglass.steamrow","loaded":true,"loginCopy":true,"loginCopyPath":"<launch-agents>/<label>.plist","pid":4711,"program":"/Applications/Driftglass.app/Contents/Helpers/driftglass-steamrow","result":"installed","settings":{"keep":true,"onReset":"ask"}}
```

| Name | Value |
|---|---|
| `action` | `install`, `remove`, `status` (`none` for a usage error) |
| `result` | `installed`, `reloaded`, `already` (install); `removed`, `absent` (remove); `ok` (status); `refused`; `failed` |
| `loaded` | launchd knows the job (`launchctl print` succeeds) |
| `pid` | its process; null when loaded without a process, or not loaded |
| `program` | the program the loaded job runs (its first argument); null when not loaded |
| `descriptionPresent`, `loginCopy` | the two files are there |
| `settings` | `steamrow-settings.json` of `<support>` as the keeper reads it |
| `detail` | why, for `refused` and `failed`; null otherwise |

Exit codes: **0** installed, reloaded, already, removed, absent, ok; **2** refused (nothing was
looked at or done: `loaded`, `pid`, the presences and `settings` of a refused answer are not facts);
**1** failed (`detail` has launchctl's words or the file error).

### The content log (rule 3, «Перезапускать Steam сразу»)

`SteamContentLog.appsRunningOrUpdating(steamRoot:maximumBytes:)` reads `logs/content_log.txt`
through the read gate (rule `downloadLog`, already on the list) and returns the app ids, ascending,
whose **last** «AppID N state changed : …» line contains «App Running» or «Update Running».

- **How much.** The whole log while it is at most `maximumBytes` (default `tailBytes`, 16 MiB). State
  lines are rare and Workshop downloads write thousands of other lines a day, so a short tail loses
  the last state line of a game that still runs (the review of 1.1.1: with 256 KiB, a game started
  before a burst of Workshop syncing was no longer seen). A larger log is read from its last
  `maximumBytes` (the first, cut line dropped) only when those hold a start of the client
  (`clientStartMark`, «Client version: »), so that the whole current client run is inside;
  otherwise it **throws** ("… what runs cannot be told"), and the window asks.
- The lines are read as bytes (LF, CR LF or CR); a log of 3 MB takes well under a second.
- An absent log is `[]`; a link or a file that cannot be read throws. 431960 itself is not left
  out: the window decides what to ignore.

### From Swift

```swift
// SteamRowGate.swift
extension SteamRowGate {
    public static let lockName: String                          // "patch.lock"
    public var lockFile: URL                                    // <support>/steam-backup/patch.lock
    public func applicationCacheStamp() -> SteamRowGate.FileStamp?
    public struct FileStamp: Sendable, Equatable, Hashable {
        public var size: Int64; public var modified: Int64 /* ns since 1970 */; public var inode: UInt64; public var device: Int64
        public init(size: Int64, modified: Int64, inode: UInt64, device: Int64)
    }
}
// SteamRowGate.Configuration: public var lockTimeout: TimeInterval = 30
extension SteamRowReport { public var isRetryable: Bool }
extension SteamRowCommand {
    public static func testClients(_ value: String) -> (@Sendable () -> [ProcessList.Entry]?)?
}
// SteamRowCommand.Environment: public var launchAgentsDirectory: URL; public var userID: uid_t;
//                              public var launchctl: (any SteamRowLaunchctlRunning)?

// ProcessList.swift
extension ProcessList {
    public struct Entry: Sendable, Hashable, Codable { public var pid: Int32; public var started: Double; public init(pid: Int32, started: Double) }
    public static func processes(named name: String) -> [ProcessList.Entry]?   // nil: table unreadable
}

// SteamRowKeeper.swift
public struct SteamRowSettings: Sendable, Equatable, Codable {
    public enum OnReset: String, Sendable, Codable, CaseIterable { case ask, restart, nothing }
    public static let fileName: String                          // "steamrow-settings.json"
    public static let maximumBytes: Int                         // 65536
    public var keep: Bool
    public var onReset: OnReset
    public init(keep: Bool = true, onReset: OnReset = .ask)
    public static func file(in supportDirectory: URL) -> URL
    public static func decode(_ data: Data) -> SteamRowSettings
    public static func read(supportDirectory: URL) -> SteamRowSettings
    public var json: String
    public func write(supportDirectory: URL) throws
}
public final class SteamRowLog: @unchecked Sendable {
    public static let fileName: String, olderFileName: String  // "steamrow.log", "steamrow.log.1"
    public static let maximumBytes: Int, maximumLineCharacters: Int   // 1_000_000, 1000
    public let file: URL; public let olderFile: URL
    public init(supportDirectory: URL, maximumBytes: Int = SteamRowLog.maximumBytes, now: @escaping @Sendable () -> Date = { Date() })
    public func write(_ event: String)
}
public struct SteamRowWindowOpener: Sendable {
    public static let resetArgument: String                     // "--steam-row-reset"
    public static let defaultTool: String                       // "/usr/bin/open"
    public var tool: String; public var bundle: URL; public var timeout: TimeInterval   // 10
    public init(tool: String = SteamRowWindowOpener.defaultTool, bundle: URL)
    public var arguments: [String]                              // ["-n", "-a", bundle.path, "--args", "--steam-row-reset"]
    public func open() -> String?                               // nil: told
}
public struct SteamRowKeeper {
    public struct Timings: Sendable, Equatable {
        public var poll: TimeInterval, attemptSpacing: TimeInterval, retryAfterFailure: TimeInterval
        public var lookAfterClientStart: TimeInterval, lookAgain: TimeInterval   // 2, 10, 60, 5, 2
        public init(); public static let contract: Timings; public func scaled(by factor: Double) -> Timings
    }
    public struct Dependencies {
        public var now: () -> TimeInterval; public var clients: () -> [ProcessList.Entry]?
        public var stamp: () -> SteamRowGate.FileStamp?; public var status: () -> SteamRowReport; public var patch: () -> SteamRowReport
        public var settings: () -> SteamRowSettings; public var tellWindow: () -> String?; public var log: (String) -> Void
        public init(now:clients:stamp:status:patch:settings:tellWindow:log:)
    }
    public enum Step: Sendable, Equatable { case wait(TimeInterval); case stop(String) }
    public let timings: Timings
    public private(set) var run: ProcessList.Entry?
    public private(set) var needsPatch: Bool
    public init(timings: Timings = .contract, dependencies: Dependencies)
    public mutating func tick() -> Step
}
public enum SteamRowWatch {
    public static let testOpenVariable: String                  // "DRIFTGLASS_STEAMROW_TEST_OPEN"
    public static let testTimeScaleVariable: String             // "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE"
    public static let instanceLockName: String                  // "steamrow-watch.lock"
    public struct Prepared: Sendable {
        public var gate: SteamRowGate; public var supportDirectory: URL; public var timings: SteamRowKeeper.Timings
        public var opener: SteamRowWindowOpener?; public var clients: @Sendable () -> [ProcessList.Entry]?
        public var log: SteamRowLog; public var realRoot: Bool
        public var instanceLockFile: URL; public var startLine: String
        public func makeKeeper(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> SteamRowKeeper
    }
    public struct WatchRefusal: Error, Sendable { public var exitCode: Int32; public var output: String }
    public static func verb(of arguments: [String]) -> String?
    public static func isWatch(_ arguments: [String]) -> Bool
    public static func usage(_ detail: String) -> (exitCode: Int32, output: String)
    public static func prepare(_ arguments: [String], environment: SteamRowCommand.Environment) -> Result<Prepared, WatchRefusal>
    public static func tryInstanceLock(_ file: URL) -> Int32?
}

// SteamRowService.swift
public protocol SteamRowLaunchctlRunning: Sendable { func run(_ arguments: [String]) -> (status: Int32, output: String) }
public struct SystemLaunchctl: SteamRowLaunchctlRunning { public static let path: String; public var timeout: TimeInterval; public init(timeout: TimeInterval = 20) }
public enum SteamRowService {
    public static let realLabel: String                         // "local.driftglass.steamrow"
    public static let testLabelPrefix: String                   // "local.driftglass.steamrow.test-"
    public static let launchdFolderName: String                 // "launchd"
    public static let launchdLogName: String                    // "steamrow-launchd.log"
    public static var defaultLaunchAgents: URL                  // ~/Library/LaunchAgents
    public struct Configuration: Sendable {
        public var label: String; public var helperPath: String; public var supportDirectory: URL; public var launchAgentsDirectory: URL
        public var watchArguments: [String]; public var userID: uid_t; public var launchctl: any SteamRowLaunchctlRunning
        public var pollInterval: TimeInterval; public var bootoutTimeout: TimeInterval
        public init(label: String, helperPath: String, supportDirectory: URL, launchAgentsDirectory: URL)
        public var descriptionFile: URL; public var loginCopy: URL; public var outputLog: URL
        public var domain: String; public var target: String; public var programArguments: [String]
    }
    public struct Loaded: Sendable, Equatable { public var program: String?; public var arguments: [String]; public var pid: Int32?; public var state: String?
        public var programPath: String?; public static func parse(_ output: String) -> Loaded }
    public struct Report: Sendable, Equatable, Codable { /* the twelve names above */ public var exitCode: Int32; public var json: String }
    public static func descriptionData(_ configuration: Configuration) throws -> Data
    public static func loaded(_ configuration: Configuration) -> Loaded?
    public static func install(_ configuration: Configuration, reload: Bool = false) -> Report
    public static func remove(_ configuration: Configuration) -> Report
    public static func status(_ configuration: Configuration) -> Report
    public static func run(_ arguments: [String], environment: SteamRowCommand.Environment) -> (exitCode: Int32, output: String)
}

// SteamContentLog.swift
public enum SteamContentLog {
    public static let tailBytes: Int                            // 16_777_216 (16 MiB; 262144 before the review of 1.1.1)
    public static let runningMarks: [String]                    // ["App Running", "Update Running"]
    public static let clientStartMark: String                   // "Client version: "
    public static func appsRunningOrUpdating(inLog text: String) -> [Int]
    public static func appsRunningOrUpdating(steamRoot: URL, maximumBytes: Int = tailBytes) throws -> [Int]
}
```

`SteamRowCommand.run` handles `service …` in-process (the window can call it with its own
environment); `watch …` in-process answers exit 1 ("watch is the keeper's long-running loop"):
the loop is the program's.

### Measured (2026-12-09, debug build, a fake root, this Mac's real process table)

`driftglass-steamrow watch` on a synthetic fake root (patched), with the owner's Steam client
running (so a client run was seen: one look at the start, one 5 s later, a `stat` every 2 s), 60 s
sampled every 5 s with `ps`: resident 8.96 to 9.50 MB (9504 KB 8 s after the start, 8960 to 8992
KB afterwards); CPU time 0.02 s at 8 s and 0.08 s at 68 s, so 0.06 s over 60 s (0.1 % of one
core, `%cpu` 0.0 to 0.7 per sample). The release build of the bundle was not measured.

## 1.1.1 touch-ups (11–12 December)

### No wallpapers for a portrait display

- `WorkshopFilterDefaults.isPortrait(_:)` (a resolution tag that starts with «Portrait») and
  `WorkshopFilterDefaults.portraitResolutions`.
- `WorkshopQuery.sentExcludedTags`: for the section of files, the query's own excluded tags and
  then the five Portrait resolutions; for other sections, the query's own. The address
  (`parameters()`), the check of Steam's echo (`WorkshopPages.ignoredParameters`) and the sample
  pages (`WorkshopSamplePages`) all use it, so a page that answered the query is never taken for
  one that ignored it. Portrait boxes neither decide nor filter (`excludedTags(ageGateConfirmed:)`,
  `isFiltered`).
- `Explore`'s `isEveryoneWallpaper` is false for a file with a Portrait tag.
- `InstalledFacts.isPortrait`: the item's own tags or the Workshop's (merged even for a file whose
  stored result is not 1, such as one its author deleted). `installedListing` leaves such items out;
  their records and files stay. `isFiltering` ignores Portrait keys.

### Playlists as places

- `InstalledQuery(…, playlist:, outsidePlaylists:)`: `playlist` lists only the items of that saved
  playlist (found with `findPlaylistID(named:)`, the name's case ignored; an unknown name lists
  nothing); `outsidePlaylists` lists only the items that are in no saved playlist (a `NOT EXISTS`
  over `playlist_items` joined to `playlists` of `kind = 'saved'`). A display's own playlist hides
  nothing.

### The Steam row stands for the wallpapers (`SteamRowAttach`, `SteamRowKeeper`)

- **The attach.** While a client runs (8 s after its start), its row is patched, the agent runs,
  Steam is not updating 431960 and its content log does not list it as running, the keeper writes
  `<support>/steam-attach.request` and opens `steam://rungameid/431960`. The launcher takes a
  request of at most 30 s, opens no window and stands for the wallpapers while the agent's job runs
  (`launchctl list local.driftglass.agent` shows a `"PID" = `). Tries: three, 30 s apart, then after
  2, 5 and 10 minutes, then every 15 minutes (`SteamRowKeeper.attachWait(afterTry:retry:)`), started
  again by a new agent or a new client run. Only a `driftglass-agent` of this account whose
  executable is the installed bundle's counts (`ProcessList.isOwn`).
- **«ЗАКРЫТЬ» and Steam's own exit.** The window's `--steam-close` leaves
  `<support>/steam-close.stopped` when it stopped playing wallpapers. A client that ends, or is
  replaced by a new client run, within `SteamRowAttach.quitWindowSeconds` (20 s) of that mark means
  Steam quit (⌘Q, its update restart), not the button: the keeper loads the agent's job again
  (`SteamRowAttach.restoreAgentJob`: `launchctl bootstrap gui/<uid>` of the login copy, else
  `<support>/launchd/local.driftglass.agent.plist`). A client that lives on past the window means
  the button, and the mark goes.
- **«ЗАПУСТИТЬ» while the window runs.** The window launcher touches
  `<support>/steam-launch.request` before `open -W`; the window takes a request of at most 15 s as
  Steam's launch and starts stopped wallpapers.
- **Steam's own update first.** A row reset found while the client runs is told to the window only
  when the content log's last state of 431960 names no `Update Queued`, `Update Running` or `Update
  Started` (looked at every 5 s meanwhile); a bare `Update Required` is waited for at most 60 s; an
  unreadable log tells at once; a client that ends meanwhile drops the question and the repair
  patches as always (`SteamRowUpdateState`, `SteamRowKeeper.checkPending`).

## Not verified

- **1.1.1 against the real client and the installed bundle.** The keeper ran only on fake roots
  (tests, with stand-in client lists, and the 60 s measurement, which saw the real process table).
  Not run: the keeper on the real Steam folder, its repair after the real client ends, a real Valve
  record arriving while the client runs, the real `/usr/bin/open -n -a … --args --steam-row-reset`
  and the window's hand-off (the window is another stage's), the real label
  `local.driftglass.steamrow` (only the installed helper may install it), and the job at login.
  Whether the client writes the application cache in place (so that a reader can see half a file)
  is not known; the keeper's look again after 2 s covers it either way. One real job of a test label
  was loaded into `gui/<uid>` and taken out again (`SteamRowServiceTests`, only with
  `DRIFTGLASS_TEST_LAUNCHD=1`); the measurement was of a debug build.

- **Round 3 against Steam and the window.** The shapes of the seven row queries and of
  `GetCollectionDetails` were seen live on 2026-12-08 (eight signed-out requests, `NOTES.md`);
  `exploreRow`, `authorFiles`, `collection` and `presetCount` ran only against pages written in the
  tests. Not seen live: an author page asked for its second page (`p=2`) in this stage, a
  collection with nested collections, the author page of a private profile. The window of round 3
  is written after this stage; nothing here ran it. `checkUpdates`, `updateMarks` and
  `checkSubscriptions` ran on fake Steam trees only (never on his client's files or his live
  library). Every importer obeys «Обновлять автоматически» (tests: `ClientWorkshopSession`, a plain
  `SteamImporter`, `steam import` and `steam watch`); the window's importer was not run here. Hot keys and application rules are only kept
  here; whether the agent registers and applies them is the agent's part.

- **Schema 8 in the window.** The window of round 2 was written against the calls of "Schema 8"
  after this stage (its own tests and self-test parts use them); from this package they were run
  by the tests and by the command line only, and nothing here ran the bundle. After the fixes of
  the review of round 2 (they add `savePlaylist`, `PlaylistSaveResult`, `PlaylistStrip.overLimit`
  and `InstalledFacts.strictestRating` and remove nothing; `NOTES.md` lists what behaves
  differently) the window's package was compiled against them in a scratch copy and its unit
  tests passed (500 of 500); its self-test and the bundle were not run against them. The agent's `playlist-modes` was written at
  the same time by another stage: that `PlaylistDay` and `weekdaySpans` share the day and the
  week exactly as the agent does was not compared by a run.
- **Wallpaper Engine's own behaviour behind schema 8** is taken from its interface code as the
  research read it, not from a run on Windows: the flat preset JSON and its Base64, the rules of
  the day markers, the sharing of the week, the meaning of the orders' direction, and that a box
  that is off hides by tag. That Wallpaper Engine hides a wallpaper by the rating the Workshop
  tags it with when its own `project.json` names a milder one is read from the same code (the
  filter works on the item's tag string); here the strictest of the two counts, which was not
  compared with a Windows installation. Whether a monitor of a real `config.json` ever holds a
  playlist that differs from the saved one of its name was not seen in a real file (his has no
  playlist); the shape is the interface code's. The key names of `filterinfo.installed`, `viewiconsize` and
  `resultsperpage` were compared with the owner's real `config.json` of 2.8.42 (read only): the
  default state this code writes is that file's object member for member. His file holds no
  playlist, no values of a wallpaper and no preset, so `daytimeend`, `preset`, `wcc_v` and
  `wcc_amt` in a real file of 2.8.42 are still unseen (the image filter's names come from the
  interface code). `alignment` 1 and 4 stay not carried until the numbers are checked on his PC.

- **The Workshop catalogue against Steam itself.** The three parsers were written from, and run by
  hand over, the pages fetched signed out on 2026-12-02 (`content/reports/research11/workshop/fetched`:
  20 browse pages, three item pages, three author pages; nothing of them is in a fixture), and the
  live shape check ran once on 2026-12-02 (`NOTES.md`, "The Workshop catalogue as built", says what
  it found). Not seen on a real page: the item page of a file with Steam's own adult descriptors
  when signed out, an author page of a private profile, an `Updated` line in another form than
  `Posted`, a date of another language than English, a size below 1 MB. Each of them ends as
  `format-changed` or `sign-in` and the details fall back to the API; none is read wrongly as far
  as the tests go. Whether Steam limits the rate of signed-out requests is unknown (about 50 at
  1.5 s were all answered).
- **Sign-in redirects.** The rule is tested with a stub that redirects the way the HTTP loader
  hands redirects to the session; no real sign-in redirect of Steam was provoked. The same holds
  for a redirect inside the site (now a paced request of its own): Steam's `/profiles/<id>/…` to
  `/id/<name>/…` was not asked for live after that change.
- **The fixes of the review of round 1** (`RoundOneReviewTests.swift`) were run on fake Steam
  roots, synthetic application cache files and pages written in the tests only. Not run: the
  helper on the real Steam folder (whether another entry of the real `appinfo.vdf` carries a
  stale binary SHA-1 is unknown; it no longer matters for the patch), a real client that shows an
  empty or changing list (the two-look rule and the ten minutes for an empty list are a
  precaution, not something seen), the launcher against the real `open` and window app.
- **The real Steam folder with the row helper.** No test and no run of this stage patched, or
  read through the helper, the real `appinfo.vdf`; the edit was ported from the prototype that
  made the real row on 2026-12-02 and is tested on synthetic files only. Whether the client accepts
  a launch number that is not the next one, and what it does with the launcher on an update of the
  app, are unknown. The launcher's `open -W` and the real `--quit-window` were not run (stand-ins
  in the tests).
- **The client's Workshop on the real Steam folder.** The log parser and the manifest reader were
  written from the shapes of the real files of this Mac; nothing of this stage ran `syncClient` or
  a session against the real folder or the live library. Not seen in a real log: a subscription
  removed in the client, and a download the client states a number for.
- **No Windows file of the owner has been through «Перенести с Windows…».** The shapes come from
  public files and code (`NOTES.md`, "Windows files"); the tests use invented trees in those shapes.
  A real `config.json` of 2.8.42 with `devicepath` keys, a real Windows acf with pending
  subscriptions and a copy made by the owner's own means (an exFAT disk, a network share) are
  untried.
- **Whether the Steam console takes batches** is found only on the owner's Mac by
  `checkConsoleBatch`; no console was used by this code.
- **Any real Wallpaper Engine item, the real depot 431961, a real Steam download in progress.**
  The layouts of the Steam folders, the names of the log lines and the shape of the Workshop
  manifest come from `docs/03-library-recovery.md` and from general knowledge of Steam's files.
- **The subscriptions page.** It needs a sign-in. Its parser follows the description in the
  recovery document (blocks of class `workshopItemSubscription`); when that layout is not found
  the item links of the page are used and a note says so. The favourites, own-files and collection
  layouts were read from public pages on 2026-11-18.
- **A web archive made by Safari.** The tests build the property list themselves in the layout
  Safari uses (`WebMainResource` with `WebResourceData` and `WebResourceURL`).
- **The lines of Steam's logs.** Seen in the real logs of this Mac on 2026-11-28 and used in
  `RealLogTests`: the start and the end of `download_depot` in `console_log.txt`, `update started`
  and `scheduler finished` in `content_log.txt`, and the start and the `result : OK` of a Workshop
  download in `workshop_log.txt`. Steam writes all three logs with CR LF line endings. Not seen in
  a real log: `Depot download failed` (taken from the client's own strings), `finished update`,
  `fully installed`, `update canceled`, and what `download_item` writes.
- **Whether SteamCMD accepts the generated scripts**, and whether the Steam console takes several
  pasted lines. Neither program was run.
- **An unlisted collection through the Web API** (a public one was read).
- **Clone fallback across volumes.** The copy path is tested by switching cloning off; an import
  from another volume was not run.
- **A case-sensitive volume.** Path comparison for the Steam guard ignores case on purpose.

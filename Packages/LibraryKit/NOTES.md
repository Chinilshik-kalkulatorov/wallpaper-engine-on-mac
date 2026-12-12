# LibraryKit notes

## Windows files

The research of increment 9 (2026-11-29), recorded here because it binds the code of
«Перенести с Windows…» (`WindowsTransfer.swift`, `WindowsConfig.swift`, `WindowsLayout.swift`) and
of the console batches (`ConsoleBatches.swift`). Public sources and generic queries only; every
fact carries its source in "Claims" below. The researcher parsed six public real `config.json`
files (five parsed, one `.bkp` copy is not valid JSON), dumped their key trees and value types,
read the shape of this Mac's acf with every number masked, and listed the `defaultprojects`
folders of the development copy (read only). Every name, id, path and value in the examples is
invented. Where the research found no evidence, the code accepts the documented shapes and names
what it did not understand (`WindowsNote`).

### 1. Wallpaper Engine's `config.json`

**Location.** `<Steam library>/steamapps/common/wallpaper_engine/config.json`; the file also
names it as the top-level `"?installdirectory"`. Pretty-printed by jsoncpp: CR LF line endings,
tab indentation, `"key" : value`, keys sorted, no byte order mark. Real sizes 8 to 145 KB. One
public file wrote `__PROGRAMFILES__ (x86)/…`, so no drive letter can be assumed.

**Top level.** `{"?installdirectory": "<path>", "<Windows account name>": {…}}`. Keys starting with
`?` are not users. A user is keyed by the **Windows** account name (developers in the Steam
forums; WE-Tool, wallpaper-engine-baker and Wallflow match `USERNAME`); under Proton the key is
`steamuser`. Other objects may sit at the root (WE-Tool warns of `WsiAccount`). Readers take the
key equal to the account name, else the only object with `general` or `wproperties`, else report
the ambiguity. Qapsule's "one key per Steam user" conflicts with the developers and the code; the
key is treated as an opaque user name. User objects hold `general`, `version`, `wproperties`;
version-4 files also `wallpaperproperties`. `version` is an integer schema number: 1 in WE
1.0.1455, 4 in 2.x files, 5 in WE 2.8.42 (Qapsule's string "2.8.42" conflicts; the code accepts
both and depends on neither).

`general` keys seen: `browser`, `defaultproperties`, `editor`, `playlists`, `profiles`, `shared`,
`user`, `videoframework`, `wallpaperconfig`, `wallpaperconfigrecent`, `wallpaperconfigscreensaver`,
`wpresets` (2.x), `wallpaperpresets` (1.x).

**Playlists**: `general.playlists = [{"name", "items", "settings"}]`.
- An item is the absolute path of the wallpaper's main file (`…/431960/<id>/scene.pkg`,
  `…/<id>/<name>.mp4`, `…/<id>/index.html`, `…/<id>/<name>.exe`, `…/<id>/project.json`,
  `…/projects/myprojects/<folder>/scene.json`, `…/projects/defaultprojects/<name>/scene.json` or
  `<name>.json`). In time-of-day mode an item is `{"daytimeend": <fraction of the day it ends>,
  "file": …}` (0.29166666 = 07:00) and the last item stays a plain string. Reverse engineering
  (Waple) adds `"preset"` to item objects (unconfirmed).
- `settings`: `delay` (minutes; seen 30, 60, 120), `mode` (`timer`, `never`, `daytime` seen;
  `logon` from the UI; `dayofweek` from reverse engineering only), `order` (`random` seen,
  `sorted`; anything but `sorted` is random), `transition` (a bool in version 4, a string in
  version 5: `"-2"`, `"0"`; reverse engineering: true→0 fade, false→-2, `none`/missing→-1 none,
  -2 none with flicker reduction, `random`→-3 from `transitionpool`, 0 to 26 effect ids, 18 fade to
  black), `transitiontime` (ms; seen 1500 and 100; absent in version 4), `updateonpause`,
  `videosequence`; `beginfirst` and `playintro` from reverse engineering and the UI only.
- The running playlist's state is in `bin/playliststate.bin`, not in `config.json`.

**Selection per monitor**: `general.wallpaperconfig = {"layout", "profile", "selectedwallpapers":
{"<monitor key>": {"file": "<main file>"|null, "playlist"?: {full copy}}}}`. The `playlist` copy
may differ from the saved one; Wallflow merges both by name. `layout`: 0 per display; 1 stretch and
2 clone per Wallflow only. `profile` with `groups` per Qapsule only. Stale entries stay. Siblings:
`wallpaperconfigscreensaver` (`sameaswallpaper`), `wallpaperconfigrecent` (ignored).

**Monitor keys** depend on `general.user.monitordetection`: `managed` gives `Monitor0`,
`Monitor1`, … where N is the `location` in `general.user.monitormap` (`{"<device path or
//./DISPLAYn>": {"absx", "absy", "location", "relx", "rely", "timestamp"}}`); `devicepath` gives
device-interface paths `//?/DISPLAY#<EDID>#<instance>#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}`.
Also seen: `//./DISPLAY1` and `group_<n>`.

**Per-wallpaper values**: `<user>.wproperties["<absolute main file path>"]["<monitor key>"] =
{property: value}`, a sibling of `general`; only changed keys are stored; the path key is
whatever WE plays (forward slashes). Match it by the Workshop id in `…/431960/<id>/…` or the
parent folder name, without regard to case. An older flat table without the monitor level exists
per one code comment (unconfirmed). WE 1.0 (version 1) has `<user>.wallpaperproperties = [{"file",
"monitors": {<key>: {…}}}]` instead; version-4 files carry both. Property keys are the names of the
wallpaper's own `general.properties` mixed with the panel's keys. Value formats seen: a colour is a
string of three floats 0 to 1 separated by single spaces; a slider a JSON number; a bool JSON
true/false; a combo a JSON string even for numeric option values (`"1"`); a text a JSON string; a
file property was seen as `""`.

**Panel options** (same per-monitor object): `rate` 10 to 200 percent; `alignment` 0 Cover
(default), 2 Stretch, 3 Center (native size, panned), 4 Free (zoom and pan), 1 Fill per reverse
engineering only (WE-Tool guesses Center); `alignmentposition` 0 to 100; `alignmentx`, `alignmenty`
0 to 100; `alignmentz` zoom (0 to 200 per reverse engineering); `alignmentfliph` flip; `cameraparallax`
(default true); `schemecolor` (colour string); `wec_e` gates `wec_brs`, `wec_con`, `wec_sa`, `wec_hue`
(0 to 100, 50 neutral); `wcc_v` image filter (a name per WE-Tool; never seen in a real file);
`wcc_amt` 0 to 100; `volume` 0 to 100. UI defaults (reverse engineering): alignment 0,
alignmentposition 50, rate 100, volume 50, cameraparallax true. A version-5 file also has
`general.defaultproperties` (meaning inferred from one file).

**Presets**: 2.x `general.wpresets = {"<main file>": {"presets": [{"name", "properties": {all 15
panel keys plus the wallpaper's own}}]}}`; 1.x `general.wallpaperpresets = [{"file", "presets"}]`.

**Local favourites**: none in `config.json` (`browser.explore.favorites` are Explore category
ids). `browser.folders` exists but was `[]` in all 7 files seen; its shape is not known.

**Between versions**: 1.0.x (version 1) has `wallpaperproperties` and `wallpaperpresets` lists;
2.x (version 4) has the `wproperties` dictionary plus the leftover list, `wpresets`, `transition`
true, no `transitiontime`; 2.8.x (version 5) has `wproperties` only, `transition` as a string,
`transitiontime`, `shared`, `defaultproperties`, `videoframework`. Common: `wallpaperconfig`,
`selectedwallpapers`, the monitor keys.

### 2. Steam's `appworkshop_431960.acf` on Windows

KeyValues text, quoted keys and values, two tabs between key and value, braces on their own lines;
LF on this Mac, probably CR LF on Windows (both are read). Root `"AppWorkshop"`: `appid`,
`SizeOnDisk`, `NeedsUpdate`, `NeedsDownload` (app-wide flags), `TimeLastUpdated`,
`TimeLastFullCheck`, `TimeLastAppRan`, `LastBuildID` (older files lack the last two).

- `WorkshopItemsInstalled {"<id>" {"size", "timeupdated", "manifest"}}`: content on disk.
- `WorkshopItemDetails {"<id>" {"manifest", "timeupdated", "timetouched", "subscribedby"?,
  "latest_timeupdated"?, "latest_manifest"?}}`. `timetouched` "0" for an item never fetched;
  `subscribedby` is the subscriber's 32-bit account id. An installed `manifest` other than
  `latest_manifest` means an update is pending.
- **A subscription** is a details entry whose `subscribedby` is present and not "0". An item
  fetched by `workshop_download_item` has none (seen on this Mac). After an unsubscribe the entry
  keeps `"0"` (SnowDesktop) or loses the field (WEaveR); either way no subscription. Installed
  without a subscribed details entry: a left-over folder.
- **Not downloaded yet**: two public Windows pastes of other games (Cities: Skylines, rFactor 2)
  show subscribed items only in `WorkshopItemDetails`, `timetouched` "0", `NeedsDownload` "1",
  empty installed block. That `WorkshopItemDetails` holds **every** subscription is not proven.
- A fuller list exists: `Steam/userdata/<accountid>/ugc/431960_subscriptions.vdf`
  (`"subscribedfiles" {appid, time_last_updated, "<n>" {publishedfileid, time_subscribed,
  disabled_locally}}`, five independent readers), written for applications the client runs. It
  lies beside token files. **Not read by this version** (the contract names only the acf; see open
  questions): the walk never enters a `userdata` folder.
- Wallpaper Engine's `bin/workshopcache.json` (`{user, version, wallpapers: [{workshopid, title,
  tags, favorite, subscriptiondate, …}]}`) is a cache of Workshop details; recognised and named,
  not read.

Example (invented): see `WindowsTransferTests.swift`, `WindowsCopy.writeACF`: items 1 and 2
installed and subscribed, 3 and 4 only in the details with `timetouched` "0", 9 installed with
`subscribedby` "0".

### 3. Backup advice and the project folders

- Official help, "Backup Steam Workshop": copy `steamapps\workshop\content\431960` to
  `wallpaper_engine\projects\backup` (one folder per Workshop id); do not delete the Workshop folder
  by hand. A developer (2023): back up `config.json`, which works while the Windows user name stays
  the same; playlists are stored in it and tied to a monitor. Wallpaper Engine keeps dated copies in
  `<install>/config_backups/config_YYYY-MM-DD.json`. It overwrites `config.json` while it runs.
- Worth copying: `wallpaper_engine/config.json` (and `config_backups/`), `projects/myprojects`,
  `projects/backup`, `steamapps/workshop/content/431960`, `steamapps/workshop/appworkshop_431960.acf`.
- `projects/myprojects/<freely named folder>/project.json`, one folder per wallpaper; names are
  arbitrary strings; `project.json` may carry `"workshopid"`. Editor projects are unpacked
  (`scene.json` plus folders), not `scene.pkg`.
- `projects/defaultprojects/<name>/project.json`, one folder per stock wallpaper in lower case
  (19 in the development copy); main files vary (`scene.json`, `<name>.json`, `index.html`, an
  `.exe`). `defaultprojects/visibility.json` records hidden stock wallpapers (contents unknown).
  The base also has `projects/templates`.

### 4. The Steam client console

- **Several commands at once: not found.** No public source says whether the client console runs
  several commands from one line joined by `;` or from pasted lines. Only SteamCMD chaining
  (`+cmd` arguments, `+runscript`) is documented, which says nothing about the client. The
  community command list names `workshop_download_item <appid> <id>` and `workshop_status <appId>`,
  no `exec`, `alias` or `runscript`. So the library finds out at run time (`ConsoleCalibration`).
- `workshop_status <appId>` output is documented only for SteamCMD (`Local workshop items for App
  <id>:`, a `Workshop Content folder` line, `- Item <id> : installed (<bytes> bytes, <date>),`).
  Not used.

### How the code applies it

| Finding | Code |
|---|---|
| user key opaque; several users | `WEConfig.read`: the one with the most settings unless `WindowsTransferOptions.configUser`; the others named (`other-user`) |
| `version` integer or string | kept as text in `WindowsScan.Config.version`, never relied on |
| items are paths | `WindowsLayout.reference(windowsPath:)`: the id after the last `431960`, the id under `projects/backup`, the folder under `projects/myprojects`/`defaultprojects`; never opened |
| delay minutes, transitiontime ms | `LibraryStore.playlistSettings`: interval = delay × 60 s held to 10…86400; fade length held to 0.2…5 s |
| order | `sorted` → sequence, anything else → shuffle |
| modes | since schema 8 each its own: `timer` → timer; `never` → manual; `logon` → logon; `daytime` → daytime, the `daytimeend` of each item kept on its entry (a left-out item's time goes to the entry before it, named); `dayofweek` → weekday (the first 7 entries); unknown → timer, named. `beginfirst`, `playintro`, `videosequence`, `updateonpause` → the four switches. (Until schema 7: `daytime` and `dayofweek` became `daily` at fixed times, `logon` manual, the switches were named as lost) |
| repeated items | since schema 8 kept, entry for entry, in a playlist that is made; a playlist that exists gets each wallpaper it lacks once and the repeat is named `duplicate`. (Until schema 7 a playlist held a wallpaper once) |
| `preset` of a playlist item | kept on the entry by name (`preset_name`); named when the wallpaper has no such preset here |
| `general.browser` | `filterinfo.installed`, `viewiconsize`, `resultsperpage` are carried once while the library still has its defaults (`transferBrowserState`); nothing else of `browser` is read |
| running the transfer again | what it put into each playlist is kept in `meta` (`windows.playlist.<name key>`, JSON list of keys): a playlist it made and the owner deleted is not made again, an item it added and he removed is not added again |
| transitions | true, "0", "18" → fade; false, "none", "-1", "-2" → none; random and other effect ids → fade, named |
| per-monitor values | the values of the monitor «Поставить, как было на Windows» recommends (`Monitor0`, else location 0, else the first) are taken; other monitors named |
| property values | only declared properties, converted to their type (colour "r g b" 0…1, slider a number inside min…max, switch, combo matched textually to an option and stored in the option's type, text ≤ 4096 bytes); file-like types named |
| panel options | rate/100; alignment 0 fill, 2 stretch, 3 center (1 and 4 named, not carried); fliph → flip; cameraparallax → parallax; wec_e, wec_brs/con/sa/hue → colour switch and sliders; volume/100; since schema 8 wcc_v → filter (a table name or ""), wcc_amt → filterStrength, audioprocessing → audio, alignmentposition/x/y → position/panX/panY (0…100), alignmentz → zoom (1…1000) |
| defaultproperties | named, not carried over |
| subscription | `WorkshopManifest.subscribed`: `subscribedby` present and not 0; the account number is never kept |
| `userdata`, Steam's `config`, `appcache`, `htmlcache`, `logs`, `dumps` | never entered (`private-folder`) |
| `config_backups`, `workshopcache.json`, `visibility.json` | named `not-read` |
| unfinished downloads (`workshop/downloads/431960`, `temp`) | named `not-read`, not imported |
| own projects copied without the rest | `projects`, `myprojects`, `defaultprojects` anywhere and `projects/backup` are recognised as parts of Wallpaper Engine's folder; a project folder chosen as it is inside `myprojects` is an own project |
| a copied Steam library with other games | below `steamapps` only `workshop/content/431960` (and `downloads`, `temp`) and `common/wallpaper_engine` are entered (review 2026-11-29: a game of 50 500 folders used up the walk before) |

### Claims, with their status

- config.json lives in the Wallpaper Engine install folder — CONFIRMED (developer Tim, steamcommunity 3770108892407418137 and 3430074255267924669; WE-Tool FindWeDir; Qapsule; real files' ?installdirectory)
- Top-level user objects are keyed by the Windows account name; '?installdirectory' sits beside them — CONFIRMED (developers; WE-Tool FindProfile; wallpaper-engine-baker CurrentUserNames; Wallflow USERNAME; kirie 'steamuser' under Proton). Qapsule's 'Steam user name' conflicts and is treated as wrong
- "version" is an integer schema number: 1 in WE 1.0.1455, 4 in 2.x files, 5 in WE 2.8.42 — CONFIRMED; Qapsule's string "2.8.42" UNCONFIRMED and conflicting
- Named playlists are general.playlists = [{name, items, settings}] — CONFIRMED (three real files; Wallflow; kirie; Waple RE)
- Playlist items are absolute main-file paths; in time-of-day mode {file, daytimeend}, the last item a plain string — CONFIRMED (Gabriel-Velez real file; Waple RE)
- An item object may also carry "preset" — UNCONFIRMED (Waple RE only)
- daytimeend is the fraction of the day at which the item ends — CONFIRMED
- settings.delay is in minutes — CONFIRMED
- delay accepts floats, below 0.01 min means no timer, delay zeroed for daytime/dayofweek/never — UNCONFIRMED (Waple RE only)
- settings.mode timer, never, daytime — CONFIRMED; logon — CONFIRMED (UI string; Waple RE); dayofweek and dayofweekoffset — UNCONFIRMED
- settings.order random | sorted — CONFIRMED
- settings.transition a bool in version 4, a string id in version 5 — CONFIRMED; the meanings of the values — UNCONFIRMED (Waple RE only)
- settings.transitiontime in milliseconds — CONFIRMED
- updateonpause and videosequence meanings — CONFIRMED (WE locale; Waple RE; forum answers); beginfirst and playintro — UNCONFIRMED
- Per-monitor selection general.wallpaperconfig.selectedwallpapers.<key>.file with an optional playlist copy — CONFIRMED
- Monitor keys MonitorN (managed) and device-interface paths (devicepath) — CONFIRMED; monitormap location is the N of MonitorN — CONFIRMED; group_<n> keys exist — CONFIRMED; profile.groups shape — UNCONFIRMED; layout 0/1/2 meanings — UNCONFIRMED
- Per-wallpaper values <user>.wproperties[<main file>][<monitor key>] — CONFIRMED (5 real files; WE-Tool; Wallflow; baker; Diorama)
- WE 1.0.x wallpaperproperties list; version-4 files carry both — CONFIRMED; a flat table without the monitor level — UNCONFIRMED (baker comment only)
- Colours are three floats 0..1 separated by spaces — CONFIRMED; sliders numbers, bools booleans, text strings — CONFIRMED; combos stored as strings even for numeric options — CONFIRMED
- The panel keys share the per-monitor object — CONFIRMED (real files contain all but wcc_v and wcc_amt)
- rate 10..200; wec_* 0..100 with 50 neutral — CONFIRMED
- alignment 0 Cover, 2 Stretch, 3 Center, 4 Free — CONFIRMED by public files; alignment 1 = Fill — UNCONFIRMED; alignmentz 0..200 — UNCONFIRMED. The contract of 1.0.0 keeps 1 and 4 «named, not carried» until the numbers are checked on his PC (the interface code does not say which number is which label)
- wcc_v is the name of a colour table, "" for none — from Wallpaper Engine 2.8.42's interface code (the 25 names of its list, `WEImageFilters`; research of 2026-12-01); still never seen in a real file
- general.defaultproperties holds the user's defaults — UNCONFIRMED (one file; inferred)
- Local presets wpresets (2.x) and wallpaperpresets (1.x) — CONFIRMED
- No local favourites in config.json — CONFIRMED by absence in 7 files; the shape of browser.folders — NOT FOUND; general.profiles shape — UNCONFIRMED
- WE keeps config_backups/config_YYYY-MM-DD.json — CONFIRMED
- Official backup advice (projects/backup, one folder per id; do not delete the Workshop folder) — CONFIRMED as official text; WE recognising projects/backup has no second source
- projects/myprojects holds one freely named folder per wallpaper with project.json — CONFIRMED; project.json may carry "workshopid" — CONFIRMED as official text, no second source
- projects/defaultprojects holds one folder per stock wallpaper, plus visibility.json — CONFIRMED
- acf WorkshopItemsInstalled and WorkshopItemDetails shapes — CONFIRMED; latest_timeupdated and latest_manifest in current clients — CONFIRMED (this Mac's acf, key names only; SnowDesktop)
- subscribedby is a 32-bit account id, missing or "0" is no subscription — CONFIRMED; after an unsubscribe "0" rather than no field — UNCONFIRMED (sources conflict)
- Subscribed items not downloaded yet appear only in WorkshopItemDetails with timetouched "0" and NeedsDownload "1" — CONFIRMED for other apps on Windows (Cities: Skylines thread 5624408883138262977; rFactor 2 thread 3247565033766352542); not seen for 431960
- WorkshopItemDetails lists EVERY subscription of the account — UNCONFIRMED (no source)
- Steam keeps the full list in userdata/<accountid>/ugc/431960_subscriptions.vdf — CONFIRMED (five readers)
- WE's bin/workshopcache.json shape — CONFIRMED; its favorite field and whether it lists items not downloaded — UNCONFIRMED
- The Steam client console runs several commands from one line joined by ';' or from pasted lines — NOT FOUND (no public evidence either way)
- workshop_status output — UNCONFIRMED (one SteamCMD source; the client console not seen)

### Sources

- https://help.wallpaperengine.io/en/steam/backup.html
- https://help.wallpaperengine.io/en/functionality/cli.html
- https://help.wallpaperengine.io/en/functionality/restoredefaults.html
- https://help.wallpaperengine.io/en/functionality/editingwallpapers.html
- https://steamcommunity.com/app/431960/discussions/1/3770108892407418137 (developer: back up config.json, Windows user name)
- https://steamcommunity.com/app/431960/discussions/2/3430074255267924669 (developers: playlists in config.json, monitor id replace)
- https://steamcommunity.com/app/431960/discussions/2/1744518386135438024 (developer: playlists tied to a monitor)
- https://steamcommunity.com/app/431960/discussions/1/3071999401492644688 (developer: keyed by Windows account)
- https://steamcommunity.com/app/431960/discussions/2/4520010784049776070 (user: config_backups folder)
- https://github.com/ReZe20/WE-Tool/blob/HEAD/WE%20Tool/Service/WeWallpaperSettings.cs
- https://github.com/isshiki-works/wallpaper-engine-baker/blob/HEAD/src/Baker.Core/WallpaperEngineProperties.cs
- https://github.com/karmanya007/Diorama/blob/HEAD/crates/diorama-we/src/config.rs
- https://github.com/karmanya007/Diorama/blob/HEAD/docs/re-notes/settings-model.md
- https://github.com/lodgingzeus/sepiida/blob/HEAD/crates/sepiida-core/src/wallpaper_engine/config.rs
- https://github.com/Arsitur/Wallflow/blob/HEAD/src-tauri/src/engine_config.rs
- https://github.com/UnhingedSoftware/kirie/blob/HEAD/crates/kirie/src/compat/playlist.rs
- https://github.com/UncleShak/Qapsule/blob/HEAD/docs/integrations/wallpaper-engine.md
- https://github.com/yakisoba0728/Waple/blob/HEAD/docs/re/playlist-transition.md (reverse engineering of the WE binary)
- https://github.com/yakisoba0728/Waple/blob/HEAD/docs/re/media-playback.md (reverse engineering of the WE binary)
- https://github.com/cabraviva/wallpaper-engine-api/blob/HEAD/src/configJsonRoughType.ts
- https://github.com/waywallen/open-wallpaper-engine/blob/HEAD/docs/ui_en-us.json (WE locale strings)
- Real config.json files: L1nexi/Tunalo docs/archived/reference/config.json (version 5); suriyen-creator/6e5tz_window_rice configs/wallpaper-engine/config.json (version 5); yakisoba0728/Waple-wallpaper-source wallpaper_engine/config.json with version.json 2.8.42 and config_backups/ (version 5); Gabriel-Velez/GBE-Dotfiles wallpaper-engine/config.json (version 4, daytime playlist, devicepath); qw6542/wallpaper config.json with version.json 1.0.1455 (version 1); TheHappiguy/piratedEngine config.json (version 4; an unlicensed copy, used only to corroborate the shape)
- https://github.com/erri120/GameFinder/blob/HEAD/src/GameFinder.StoreHandlers.Steam/Services/Parsers/WorkshopManifestParser.cs
- Real acf: https://github.com/ThibautSF/ParadoxosModManagerRework/blob/HEAD/SettingsFile/Paradox%20Interactive/Stellaris/workshop/appworkshop_281990.acf
- https://github.com/FreeFallingSnow/SnowDesktop/blob/HEAD/src/steam/steam_workshop_cache.cpp
- https://github.com/Hermuc/WEaveR/blob/HEAD/src-tauri/src/services/steam_acf.rs
- https://github.com/Ants-A/linux-wallpaper-engine-vicinae-extension/blob/HEAD/assets/wpengine-wait-subscription.sh
- https://github.com/b1ackT/WallpaperEngineFix (README and workshop_service.py)
- https://steamcommunity.com/app/255710/discussions/0/5624408883138262977/ (pasted acf: details with subscribedby, empty installed, NeedsDownload 1)
- https://steamcommunity.com/app/365960/discussions/0/3247565033766352542/ (pasted acf: the same pattern)
- https://github.com/luancaldeira/caelestia-central/blob/HEAD/wallpaperengine/subscriptions.py
- https://github.com/ecokayiza/Wallpaper_Manager/blob/HEAD/utils/steam_parser.py
- https://github.com/Shazbot/WH3-Mod-Manager/blob/HEAD/src/workshopSubscriptions.ts
- https://github.com/Solvent-Duck/macOS-wallpaperengine/blob/HEAD/Sources/SteamLibrary/SteamWorkshopLibrary.swift
- https://github.com/kabegame/kabegame/blob/HEAD/src-tauri/kabegame-core/src/wpe/tags.rs (workshopcache.json)
- https://github.com/q1909568816/wallpaper-browser/blob/HEAD/src/utils/workshopMetadata.ts (workshopcache.json fields)
- https://github.com/Bluscream/Steam-Client-Docs/blob/master/Console/Commands.MD
- https://github.com/Black-Orchestra/BOBuildSystem/blob/HEAD/bobuild/steamcmd.py (SteamCMD workshop_status output)
- https://steamworkshopdownloader.net/blog/complete-guide-downloading-files-from-steam-workshop (SteamCMD chaining)
- Local, read only: this Mac's appworkshop_431960.acf (key names and order only, every number masked); the listing of the development copy's base/projects

### Open questions

- Whether `WorkshopItemDetails` of a Windows acf lists every subscription or only those queued.
  A copied `userdata/<accountid>/ugc/431960_subscriptions.vdf` would settle it; reading exactly
  that one file (and nothing else under `userdata`) is a decision for the coordinator. Until then
  the walk does not enter `userdata`.
- Whether `bin/workshopcache.json` lists subscribed items not downloaded yet, and whether its
  `favorite` is the owner's Steam favourite.
- The shape of `general.browser.folders` (always `[]` in public files).
- alignment 1: Fill or Center; and the check of 1 and 4 on his PC that the contract of 1.0.0 waits for.
- Which monitor key the owner's 2.8.42 config uses (`managed` or `devicepath`), and which entry
  stands for this Mac's one display; the code recommends `Monitor0`, else location 0, else the first.
- Whether the Steam client console splits one line on `;`. `ConsoleCalibration` finds out.
- What `workshop_status` prints in the client console.
- The meaning of `general.defaultproperties`; the contents of `defaultprojects/visibility.json`;
  how a Workshop item of type `preset` names its parent.

## Console batches as built (increment 9)

- `workshop_log.txt` writes `[stamp] [AppID 431960] Download item <id> requested by app` when a
  console command reaches the client (seen on this Mac on 2026-11-28). `SteamLogSignals.requestedAt`
  keeps the stamp of the last such line per id; `itemEvents` is unchanged, so the bridge's
  decisions about folders are the same as before.
- A check counts a request whose stamp (whole seconds, local time) is not earlier than the second
  of the copy. The ids are taken once each: a line of fewer than two different ids is never
  decisive; none seen leaves the value as it was (`nothing-yet`); some ids but neither only the
  first nor the first few in order is `inconclusive`.
- Fixes of the review (2026-11-29): only the first k of n (2 <= k < n) in order is `batches` with a
  line limit of k, never raised by a later line (a 50-command line that the console cuts no longer
  loses the rest of every later line). While nothing is known, a trial line none of whose commands
  was requested 10 minutes after its copy is counted; after two such copies the console is taken
  as `single` (if the joined line is refused as a whole, the mode would otherwise stay unknown and
  every copy stay a trial that downloads nothing). Two unpasted trials give the same; one command
  per copy always works, and «Сбросить» tries again.
- The finding lives in `meta` (`console.batch_mode`, `console.batch_decided_at`,
  `console.batch_evidence`, `console.batch_line_limit`, `console.batch_failed_trials`): no schema
  change.

## The client's Workshop and the row helper as built (increment 11, round 1, 2026-12-02)

Contract: `docs/02-architecture.md`, "Increment 11 contract", round 1, with the amendment of
2026-12-02, which wins. What the window codes against is in `README.md` ("The Steam client's
Workshop", "The row helper", "Schema 7").

### Shapes, and where they come from

- **`workshop_log.txt`**: the eight line shapes of `ClientWorkshopLog.Event` were all seen in the
  real log of this Mac on 2026-12-02 (read with ids and stamps masked; nothing of it is in a
  fixture). Also seen and deliberately not used: `Download item <id> requested by app` (the console
  calibration of increment 9 reads it), `Get details for item <id> failed : Access Denied` (the
  `skipping item … (15)` line that follows says the same), `Item info for N item(s) …`, `Loaded
  workshop items in "<folder>" (N installed, N needed)`, `Subscribed items did not change`,
  `missing content info for item <id>`. The words between the brackets of a job start were seen as
  `(downloading  )`, `(downloading updating )`, `( updating )` and `(requested item <id> )`.
  Most job starts in that log have no `Finished Workshop download job` line: a job started for one
  item ends with that item's `Download item … result` line, and a suspended one with `Update
  canceled: …`. The summary ends a job on any of the three, and after an hour without an end.
- **`appworkshop_431960.acf`**: `WorkshopItemsInstalled/<id> {size, timeupdated, manifest}` and
  `WorkshopItemDetails/<id> {manifest, timeupdated, timetouched, subscribedby, latest_timeupdated,
  latest_manifest}`. Not every entry of the details has `subscribedby`, so "the client's list" is
  every id of `WorkshopItemDetails`, with or without it (an item fetched by a console command
  stays listed too; it is then a subscription for the library, which only costs a row).
- **`appmanifest_431960.acf`**: `AppState {StateFlags, installdir, buildid, …}`; StateFlags 4 is
  "fully installed", and only exactly 4 counts as settled for the base (other bits: an update is
  due or running).
- **`appinfo.vdf`**: the layout in the head of `AppInfo.swift`, learned from the coordinator's
  prototype (`content/reports/steam-launch/purchased-row/`) and its dump of the real entry.

### Decisions the contract leaves open

- **`--if-needed` changes nothing.** `patch` writes only what is missing, with or without it: a
  patched row with the current launcher is `already`, also while a client runs (the agent calls it
  at its start, when Steam is usually running).
- **The launcher is replaced when its text differs**, not only when it is missing. The contract
  says "written when missing"; the launcher on this Mac was made by hand on 2026-12-02 without
  `--show installed` and without the TERM handling, and would otherwise never get them.
- **`unpatch` also removes the launcher** (the uninstall sheet "removes the launcher", and nothing
  but the gate may delete in a Steam folder).
- **The undo needs to know what the patch added.** A record beside the backups says it; without the
  record a rule that recognises exactly what a patch writes is used. Both give back the original
  bytes of a file patched by this code or by the prototype.
- **The interlock covers writing.** `status` on the real folder reads only and is not refused,
  so that `driftglass-library steam client` of a development build can show the row's state.
- **`origin`**: the amendment says "client or sync" without saying which is which; here `client`
  is what was asked for in the window or seen in the client's downloads, `sync` what the sync
  found missing.
- **Jobs are not terminal when they fail.** The client retries by itself, so a `failed` row is
  looked at again in every sync; only `done` and `cancelled` rest. Access Denied (15) is the
  exception that sticks, because its lines leave the log's tail.
- **A downloads folder older than an hour is a leftover**, not a download in progress.
- **«отписано в Steam» needs the row.** An id that is missing from the client's list ends a
  subscription only when the client's manifest was read and the row is installed. Before the row
  the client kept no list; a sync then would have marked the whole library.
- **A copy without a manifest** takes the client's as its baseline when names and sizes agree
  (no hashing: the owner's 331 items were cloned from the library into the client's folder, a
  full comparison would read every file twice for nothing). When they differ, the client's files
  win only if they are newer than the import of the copy; guarantee 12 of the README otherwise.
- **The row is a base source of kind `baseDepot`** with `isRowInstall`, so that every check of
  `kind == .baseDepot` (the window's too) keeps working. Row and depot have separate digests in
  `meta` (`base.row_digest`, `base.tree_digest`), which is what keeps them from importing over
  each other in turns.
- **`gone`** is set by the sync only for a `wanted` row the client does not list, without files,
  with a stored result 9, and only with the row installed (a private item of his own answers 9 to
  the keyless API and is listed by the client).

### Schema 7 on the owner's database

`content/reports/r1-librarykit-client/migrate-owner-clone.sh` (git-ignored): a `cp -c` copy of
`content/real/owner-library-clone/library.sqlite` (schema 6, the state of 2026-11-29) opened by the
new `driftglass-library`. Rows per table, before and after:

| Table | Before | After |
|---|---|---|
| `meta` | 7 | 9 (the two new values) |
| `items` | 739 | 739 (391 with files, 2 954 244 147 bytes: both unchanged) |
| `item_tags` | 2620 | 2620 |
| `files` | 5397 | 5397 |
| `favourites`, `collections`, `collection_items` | 0, 0, 0 | 0, 0, 0 |
| `history` | 1 | 1 |
| `item_settings`, `presets`, `playlists`, `playlist_items`, `forgotten` | 0 | 0 |
| `workshop_metadata` | 720 | 720 |
| `wanted_lists`, `wanted_items` | 2, 719 | 2, 719 |
| `items_fts`, `search_rows` | 739, 739 | 739, 739 |

A SHA-256 over every item row (key, title, files, source digest, fingerprint, dates) is the same
before and after; `PRAGMA integrity_check` says ok. New: `subscriptions` 716 rows, all
`subscribed` with `source` `wanted` (the 716 different ids of his wanted lists of kind
subscriptions; 368 of them with files), `downloads` empty, `installed_manifest` NULL everywhere.

### Not done here, for the next stages

- The catalogue (browse, item and author pages) and its use of the seven new metadata columns: the
  second LibraryKit stage. `setSubscriptionState(_, .gone)` is there for it.
- Nothing here opens an address: `steam://url/CommunityFilePage/<id>` after `requestSubscribe` and
  `requestUnsubscribe` is the window's, on his click.
- `SteamAddresses` had no `steam://exit` in that stage; the review fix added it (below).

## The Workshop catalogue as built (increment 11, round 1, 2026-12-02)

Contract: `docs/02-architecture.md`, "Increment 11 contract", rule 6 and round 1 "LibraryKit" (the
SteamCMD parts are dropped by the amendment of 2026-12-02). What the window codes against is in
`README.md`, "The Workshop catalogue".

### Shapes, and where they come from

Everything below was read from the pages the research fetched signed out on 2026-12-02
(`content/reports/research11/workshop/fetched`) and then checked by running the finished parsers
over those files by hand (`driftglass-library workshop parse …`; not a test, the files are not in
the repository): all 20 browse pages, the three item pages and the three author pages read, the
home page and a non-browse page are `format-changed`, the collection page is `invalid`.

- **Browse.** One `<script type="application/json" id="valve-ssr-data">` holds the page's data;
  inside it `<`, `>` and `&` are written as `<`, `>`, `&`, so the element ends at
  its first `</script>`. `renderContext.queryData` and every entry of `loaderData` are JSON text
  inside JSON. A result's `publishedfileid`, `creator`, `file_size` and `hcontent_file` are
  strings, the counts numbers, `star_rating` -1 to 5, `tags` `[{tag, display_name}]`, `children`
  `[{publishedfileid, sortorder, file_type}]` (filled for collections), `preview_url` empty for a
  collection without a picture. All 19 keys the catalogue reads were in every result of every page.
  A page can hold fewer than 30 results (29 seen).
- **Steam's echo** (`serverQuery`): `required_tags` and `excluded_tags` are absent when empty;
  `trend_days` is 7 for every sort but trend (so `days` is compared for the trend sorts only);
  `childpublishedfileid` is `""` without one; a date range is `date_range_created {timestamp_start,
  timestamp_end}`; a search text without `browsesort` makes the sort `textsearch`; an unknown
  `browsesort` falls back to `trend`; `p=1001` is answered as page 1000.
- **Item page.** The pictures come in two layouts: several pictures or a video give a strip with
  `img#previewImageMain` and the list `rgFullScreenshotURLs = [ { 'previewid' : '0', 'url': '…' }, ]`;
  a single picture gives `img#previewImage` and an empty list. YouTube thumbnails are on another
  host and are not taken. The size is counted in thousands and written with three decimals («n.nnn
  MB»; the API's byte count divided by 1,000,000 gave the page's text for both pages compared). The
  dates are Pacific time without a zone, in the form `<day> <Mon>, <year> @ <h>:<mm>am|pm`: by the
  API's `time_created` a June date stood 7 hours behind UTC and a December date 8 hours; the year
  is left out for the running year. The author's block carries `data-miniprofile="<account number>"`; plus
  76561197960265728 it is the public id (it equals the owner id in the page's comment thread).
  An item without enough ratings has the picture `not-yet_large.png` and no `div.numRatings`. A
  preset's page has `div#RequiredItems` with one link `…/workshop/filedetails/?id=<base>`. A
  collection's page has `SubscribeCollection(` and `div.collectionChildren`. The Mature item's
  page, signed out, has the same shape as any other.
- **Author page.** `span#HeaderUserInfoName` (an id, not a class) holds the profile link, which is
  `id/<name>` for a profile with a name of its own and `profiles/<17 digits>` otherwise. An author
  without files has neither `div.workshopBrowseItems` nor a paging line. The star picture is
  `<n>-star.png` or `not-yet.png`. The hover call carries `{id, title, description (cut by Steam),
  …}` as JSON.
- **`GetPublishedFileDetails`** carries `hcontent_file`; the browse page's value is the same.

### The live check of 2026-12-02 (07:37, one run of `tools/workshop-live.sh --save-pages`)

Nine steps, twelve attempts in all, signed out, 1.5 s apart, Approved and Everyone only, no picture.
Eight steps passed against Steam itself:

- the four browse queries (year's trend: 16,703 results; search «forest» with top rated: 289;
  newest, page 2, 22 excluded tags: 10,755; presets: 8): every expected key present, Steam's echo
  equal to what was asked in all four, every tile with the required tags and none of the excluded;
- the item page of the first result (6 previews, a description of 1,518 characters, an `Updated`
  line): every piece present; size, Posted and Updated agree with the tile (the size within the
  rounding, the times to the minute); the author's id equals the tile's `creator`;
- the page of an approved preset: `div#RequiredItems` present, the base found;
- the author's page, asked as `profiles/<id>`: it names the profile as `id/<name>` and lists the
  first result (whether Steam answered through a redirect is not recorded by the check);
- the API: all 15 keys, the manifest, the size and `time_created` equal to the tile's, result 9
  for the id that does not exist.

The ninth step asked for the item page of that absent id and got **HTTP 500 four times** (2, 4,
8 s apart). What was changed because of it, and not run live again (one live run per stage):

- the check no longer asks for that page (8 requests; the API step still proves result 9);
- `details` tries its item page twice at most, then asks the API, so a file that does not exist
  costs about 2 s more than one that does instead of 14 s;
- Steam's error page with status 200 (`div#message`, read as `gone`) stays in the parser, written
  from general knowledge of the site; it was not seen on this day.

### Decisions the contract leaves open

- **The address** names `days` only for a trend sort and `searchtext` only when there is text; the
  template of the contract lists every parameter. The brackets are sent percent-encoded, as Steam
  writes them in its own links.
- **The age question.** With every rating box off the map adds nothing for the group, which would
  list Mature. So `excludedTags(ageGateConfirmed: false)` always excludes Questionable and Mature;
  `browser.agegateconfirmed` lifts that, and then the boxes alone decide.
- **`Application` and `Asset`** are excluded always and first; the box Application of «Тип»
  decides nothing. A tag the stored state holds and this version does not know keeps its box and
  takes part in the map.
- **Required and optional keys of a result.** The parser insists on `publishedfileid, title,
  preview_url, tags, file_size, time_updated`; a result without one of the other 13 is read with
  that value unknown, and `tools/workshop-live.sh` lists what is missing. A result named twice is
  taken once.
- **`serverQuery` or `queryKey[1]`.** Both hold the query Steam used; the second stands in when
  the loader data has none. A page with neither is `format-changed`, as is one for another `appid`.
- **Which failures fall back to the API:** every failure of the item page but `invalid` (not an
  id, a collection, another application) and `refused` (outside rule 6, over the budget). When the
  API fails too, the page's error is the one reported, so «Steam изменил формат…» is not hidden
  behind «недоступны». Result 9 from the API is `gone` whatever the page said.
- **The memory** is keyed by the address (browse, author) and the id (item); `details` re-uses a
  kept item page, and keeps an API answer of its own. Failures are never kept. Two simultaneous
  calls for one page are two requests: sharing one request between callers would have meant that a
  cancelled caller no longer cancels it, and the window types and pages faster than a second.
- **Pictures** obey the same pacer as pages (rule 6 says one request a second for everything), so
  a page of 30 thumbnails fills in about 30 s. `picturePacingSeconds` exists so that this is one
  number to change if the coordinator decides that the rule means pages. Pictures are held in
  memory only (24 MiB); nothing is written to the preview cache by the catalogue.
- **A network error is not tried again** by the catalogue's transport (the rule names 429 and 5xx);
  the older `WorkshopClient` still retries network errors, as it did.
- **The older `WorkshopClient`** (`metadata refresh`, preview images) now follows a redirect only
  to an https address of the same kind of host and never to a sign-in address, and does not try a
  refused redirect again. Its client name, pacing and retries are unchanged.
- **What is stored.** Only what the window acts on (`saveWorkshop`), never every tile he scrolls
  past: 1000 pages would be 30,000 rows. The page's rounded size and minutes do not replace exact
  values; a later `Updated` does.
- **`gone`.** `noteWorkshopGone` marks only a subscription that a wanted list alone names and that
  has no files; `setSubscriptionState` would also make a row where there was none, so it is not
  called for a file nobody subscribed to.
- **Exit code 8** of `driftglass-library` is `format-changed`.
- **`WorkshopSamplePages` is product code**, not test code: the window app's self-test must show
  the Workshop tab without a network and has no other way to get a page in Steam's shape.
- **`workshop author`, `workshop filter`, `workshop check` and `workshop parse`** are additions to
  the two commands the contract names.

### Not done here

- The window: the grid, the pager, the filter panel, thumbnails on disk, «Показать страницы Steam
  здесь». The catalogue gives it the data and the three texts.
- Collections as a grid (`section=collections` is parsed; a collection's own page is not), key
  mode (`IPublishedFileService/QueryFiles`), author pages by their `id/<name>` address, other
  orders of an author's files: round 3.
- `SteamAddresses` (`steam://exit`, the `openurl` families): added by the review fix (below);
  the window still uses its own `SteamClientAddresses` and can switch to `isAllowedForClient`.

## The review of round 1 and what it changed (2026-12-02)

The reviewer's findings were reproduced by tests first (`RoundOneReviewTests.swift`), then fixed.
What a reader of the code would otherwise have to guess:

### The row helper

- **Where a write or delete lands** is decided by the folder that was opened, not by a path:
  `openFolder(of:)` opens `<root>/appcache` or `<root>/steamapps/common/wallpaper_engine` with
  `O_NOFOLLOW | O_DIRECTORY`, asks the kernel for the real path of the descriptor (`F_GETPATH`)
  and requires it to be exactly that folder below the canonical root. Create, rename and unlink
  then go through the descriptor. Before, `unpatch` deleted the launcher with a bare `unlink` of
  the path, which followed a linked `steamapps` or `common` out of the root.
- **A stale binary SHA-1 in another application's entry** no longer fails the read-back. The
  contract's "every entry's binary SHA-1 is checked" is kept as: the set of entries whose stored
  SHA-1 is wrong must be the same before and after the write (and entry 431960 must be right:
  `AppInfoRowPatch` refuses to edit it otherwise). Refusing every file with such an entry was the
  alternative; it would make the row unpatchable for a reason the patch cannot change, and the
  prototype that made the real row checked entry 431960 only. Whether the real file has such an
  entry was not looked at (only entry 431960 of it may be read).
- **Order in `patch`**: read, decide that the entry can be patched (the edit is computed, the
  `appcache` folder checked), only then the launcher, then the client check and the write. A
  refusal for the format or the folder now leaves no launcher behind. With a client running the
  launcher is still written (it is not the client's file) and the answer is `steam-running`.
- **The undo without a record.** Tried in this order: the record of the same change number; a
  record made from the newest backup with the same change number and without the patch; nothing.
  With nothing, `common/oslist` is left alone. This is deliberately less than the rule of the
  first stage (which took a final `,macos` away whenever `osextended` was ours): that rule removed
  Valve's own `macos` from an entry that had it without `osextended`. The price: the patch made
  by hand on 2026-12-02 has no record and no backup in `<support>/steam-backup`, so an `unpatch`
  of it leaves `windows,macos` in `oslist` (and says so in `detail`) until Valve's next record
  replaces the entry. A re-patch by the helper after a new record from Valve writes both a record
  and a backup, and from then on the undo is exact.
- **Backups of one second** are numbered on from the highest number of that second (never a freed
  one), ordered by `(stamp, number)` and not by name (`-2.vdf` sorts before `.vdf` as text), and
  the new one is named only after it was written, read back and the older ones pruned to two.
- **The launcher** measures time with `/bin/date +%s` (`SECONDS` is not in every `sh`); with whole
  seconds the wait is between 9 and 10 s. It ends `open -W` with `kill` before it leaves; that
  does not end the window app (`open` only waits for it).
- **`ProcessList.steamClientIsRunning()`** answers true when `proc_listallpids` fails. The same
  call feeds the status texts of the window, where "running" is then the harmless wrong answer.

### The client's Workshop

- **A whole manifest.** The real file of this Mac has `appid`, six more values and the two blocks
  `WorkshopItemsInstalled` and `WorkshopItemDetails` inside `AppWorkshop` (key names read on
  2026-12-02, no value copied). A file is believed only with the `AppWorkshop` block, `appid`
  431960 and a `WorkshopItemDetails` block. The importer's own look (`SteamBridge.scan`) keeps
  reading whatever parses: there an empty manifest only makes an item wait (`notInManifest`).
- **Two looks.** `syncClient` keeps, in `meta` under `client.absent`, the moment each id was first
  missed (JSON, id to seconds). An id is acted on when `snapshot.takenAt` is at least
  `clientAbsenceSeconds` past that moment; the entry of an id that is listed again, and the whole
  value after a look that could not speak (no whole manifest, no installed row), are dropped, so
  the run of looks has no gap. The session's second `syncClient` of one pass uses the same
  snapshot and therefore never counts as a second look. Why at all, when a damaged file is now
  refused: nothing is known about what the client writes while it starts, changes account or
  loses its session, and the act that follows is the deletion of his files.
- **An empty list** where more than one subscription would end waits ten minutes
  (`clientEmptyListSeconds`). One subscription that ends is the ordinary case and waits the
  ordinary ten seconds.
- **Removed here.** "Removed here" is what the importer already means by it: an item row without
  files that still has its `source_digest`, or a row in `forgotten`. `requestSubscribe` and a
  `resubscribed` id clear that memory; a `removed-here` job is `cancelled`, which rests.
- **Wanted rows.** A `subscriptions` row of `source` `wanted` stands for an entry of a wanted
  list; the sync now drops it when the entry is gone (the window asked for a decision). Rows the
  client lists are `source` `client` and are never dropped this way.
- **No word of the two manifests in an error** (`VDF.parse(_:quotingKeys: false)`): a damaged file
  can put the number of the account where a key is expected.
- **Progress.** `bytes_done` stays NULL. `content_log.txt` was looked at for its shapes on
  2026-12-02: the client writes `update started : download 0/<total>, …` once per job and no
  number while it runs, and the line names the app, not the item. So there is no number to state.

### The catalogue

- **`BoundedJSON`**: the scan and the parser agree about where strings are up to the parser's
  first error, at which the parser stops; so the scan cannot be made to count fewer brackets than
  the parser enters.
- **The allowance of the start-tag search** is a count of byte steps, not a clock, so that a
  loaded machine gets the same answer as an idle one. A real page spends a tag's length per
  marker it looks at, far below the allowance of 4 MiB plus four times the page.
- **Redirects** are refused inside the transfer and asked again by `send`, which is where the
  pacer and the budget are. A redirect is not one of the four attempts. For the API the form is
  posted again to the address Steam named (only `itemcount` and ids are in it).
- **`Application` and `Asset`** moved from the filter into `WorkshopQuery.normalized`; the filter
  still names them first, so its addresses are unchanged. The sample pages and the parser both
  normalize, so a served echo without the two tags is reported as an ignored `excludedtags[]`.
- **Not changed, with the reason.** `days` and `searchtext` are still sent only when they apply:
  Steam echoes its own default for both, the live check passed with this address, and the window
  and its stand-in are built on it. An application cache without entry 431960 stays `failed`
  (exit 1): the file's format is fine, the client just has no record of the app. The parsers still
  run on the catalogue's actor: with the bounds above a page of 16 MiB is a matter of a second.

## Schema 8 as built (increment 11, round 2, 2026-12-02)

Round 2's LibraryKit part: `Schema.swift` step 8, `Playlists.swift` (written again),
`InstalledBrowser.swift`, `DefaultOptions.swift`, `WEPresetJSON.swift`, the playlist and browser
parts of `WindowsConfig.swift` and `WindowsTransfer.swift`, `LibraryCLI/PlaylistCommands.swift`.

### Shapes, and where they come from

- **Playlists.** `content/reports/research11/behaviour/report.txt`, rows «Плейлист: …» (the
  interface code of 2.8.42): a playlist is `{name, settings, items}`, an item a path or `{file,
  daytimeend?, preset?}`; the playlist of a monitor lives at
  `wallpaperconfig.selectedwallpapers.<Monitor>.playlist` and the saved ones in a list; settings
  `{delay (minutes), order random|sorted, mode logon|timer|daytime|dayofweek|never, transition,
  transitiontime (ms), videosequence, updateonpause, beginfirst, playintro}`; a new playlist is
  `{delay 60, order random, mode timer, transition '0', transitiontime 1500}`. The rules the store
  follows are that report's: «Добавить обои» adds without repeats and «Добавить в плейлист»
  always adds; × takes one entry and «Удалить обои» every entry of the wallpaper; a moved entry
  loses its day marker; markers must grow and the last entry never has one; entries without a
  marker share the time; leaving «Время суток» drops the markers; «День недели» takes seven and
  offers to cut; the week is shared floor(days left / entries left); «Загрузить» copies and skips
  what it does not find; «Сохранить» overwrites by name and names the monitor's playlist;
  «Очистить» empties the monitor's playlist only.
- **The state of «Установлено».** The same report, rows «Главное окно: поиск и сортировка»,
  «панель фильтров», «Вид», «N на страницу», and the owner's real `config.json` of 2.8.42
  (`content/windows-pc/config.json`, read only, key names and types): `general.browser.filterinfo.installed`
  has exactly `categorytags`, `descending`, `ratingtags`, `resolutiontags` (25), `sort`,
  `sourcetags`, `tags` (25), `type`, `typetags`, `utilitytags`; `viewiconsize` is a string and
  `resultsperpage` a number. The object `InstalledFilter.defaultJSON` writes equals that file's
  object (a comparison by a script on 2026-12-02; no value of the file is in a fixture: the test
  `theDefaultStateIsWallpaperEnginesOwnObject` carries the object written out by hand from the
  member names and the defaults the report states).
- **The flat preset JSON.** The report's rows «Поделиться JSON'ом» and «Панель свойств: встроенные
  строки»: `{key: value}` of all current values with indentation, Base64 (`btoa`) on copy, a
  pasted Base64 decoded by itself; the built-in keys `volume`, `rate`, `cameraparallax`,
  `audioprocessing`, `alignment`, `alignmentposition`, `alignmentx/y/z`, `alignmentfliph`, `wcc_v`,
  `wcc_amt`, `wec_e`, `wec_brs`, `wec_sa`, `wec_con`, `wec_hue`. Their ranges are those of
  "Windows files" above. The reader of Driftglass's own document follows the window's
  `PresetDocument` of increment 6 (read, not copied: the same limits and refusals, written anew
  on WEKit's JSON reader).

### Decisions the contract leaves open

- **The name is no longer unique in `playlists`.** A display's playlist carries the name of the
  saved playlist it came from, so `UNIQUE(name)` had to go: both tables are made again
  (rename, create, copy, drop child then parent) and two partial unique indexes take its place.
  `ALTER TABLE … ADD COLUMN` alone could not do it, and `playlist_items` needed a new key anyway.
- **`entry_id` is `AUTOINCREMENT`**: an id is never used again, so a window that still holds the
  id of a removed entry cannot hit another one.
- **`day_end` is Wallpaper Engine's fraction of the day** (REAL, above 0 and below 1), not minutes:
  the transfer is then exact, and `PlaylistDay` turns it into minutes. The store keeps the markers
  normalized after every change and refuses a marker outside its neighbours instead of dropping
  others silently (the window holds a drag between the neighbours).
- **`daily` stays** as Driftglass's own mode of before 1.0.0 (a change at each of `times`). No
  playlist is converted by the step: a `daily` playlist cannot be told from one he made so on
  purpose. His library has no playlist (see below), so nothing of his is approximated today.
- **1000 entries** (`Playlist.maximumEntries`) is the agent's limit of `playlist-modes`; Wallpaper
  Engine itself only stops drawing the strip above 1000. A saved playlist that had more before the
  step keeps them (the step copies every row); adding is held, and so are the copies of
  «Загрузить» and «Сохранить» since the review of round 2, so that a display's playlist, which is
  what the agent is handed, never holds more.
- **`PlaylistSettings()` keeps the library's old defaults** (sequence, 1800 s, fade 1 s) so that
  code of before behaves as before; a display's playlist and `playlists save` start with
  `windowsDefaults`, which is what the contract asks for a new playlist.
- **«Очистить» keeps the row** of a display's playlist (its name and settings); «Удалить обои» of
  «Мониторы» is `deleteDisplayPlaylist`. What Wallpaper Engine keeps of the settings after a
  clear is not known.
- **«Загрузить» keeps wallpapers that are known but not downloaded** and skips only those the
  library has no row for: a wanted row plays as soon as the client has fetched it. Wallpaper
  Engine skips everything that is not installed.
- **`presencetags`** («Загруженные / Не загруженные») is a member of the same JSON object, written
  only when one of its boxes is off, so that a state that hides nothing by it is Wallpaper
  Engine's object exactly.
- **The orders are computed in Swift**, over one query of all rows (739 rows of his library: a
  page comes back at once). `name` uses the comparison the window has used since 0.2 (`ru`
  collation: Cyrillic before Latin).
- **Utility tags** are stored when they are set; Wallpaper Engine forgets them at every start.
  `clearingUtilityTags()` is for the window to call when it starts; the transfer does not carry them.
- **`defaults.options` fills in, it does not overwrite**: `effectiveSettings(key:)` gives a
  wallpaper the default only for a shared option he did not choose for it. `applyToAll` with
  `.allAndDefaults` writes the value into every wallpaper as well (Wallpaper Engine's «Обновить
  все обои и значения по умолчанию»), so a reader of the saved row alone sees it too.
- **The scheme colour is not a shared option.** Wallpaper Engine lists `schemecolor` in its
  sheet; here it is a declared property of each wallpaper and stays one.
- **Zoom 1…1000 and pan 0…100** are the library's limits for the options of round 2 (Wallpaper
  Engine's `alignmentz` and `alignmentx/y`); the agent of round 2 was written at the same time and
  may hold a value to less.
- **In the flat JSON a wallpaper's own property wins over a built-in row of the same name**
  (Wallpaper Engine has one namespace, so such a wallpaper collides there too).
- **Carried beyond the contract's list:** `alignmentposition`, `alignmentx`, `alignmenty`,
  `alignmentz` and `audioprocessing` (numbers and a switch whose meaning does not depend on the
  alignment numbers), and `viewiconsize` and `resultsperpage` next to the filter state. The
  `preset` of a playlist item is carried because "exactly" needs it.

### Schema 8 on the round 1 library and on the owner's database

`content/reports/r2-lib12/scripts/prove-migration.sh` (git-ignored), 2026-12-02, with the round 1
command line built from `git archive increment-11-r1` and the new one. It prints numbers only.

A. **The library the round 1 code made** (schema 7; the same one whose dump is in
`SchemaEightTests`), its binary file opened by the new code:

| Table | Before | After |
|---|---|---|
| `meta` | 2 | 6 (the four new values) |
| `items`, `item_tags`, `files` | 10, 7, 12 | 10, 7, 12 |
| `favourites`, `collections`, `collection_items`, `history`, `item_settings`, `presets` | 2, 1, 3, 1, 2, 1 | the same |
| `wanted_lists`, `wanted_items`, `downloads`, `subscriptions` | 1, 3, 1, 1 | the same |
| `items_fts`, `search_rows` | 10, 10 | 10, 10 |
| `playlists`, `playlist_items` | 5, 14 | 5, 14 |

B. **A `cp -c` copy of the clone of the owner's database** (schema 6, the state of 2026-11-29),
opened by the new code (steps 7 and 8):

| Table | Before | After |
|---|---|---|
| `meta` | 7 | 13 (two of step 7, four of step 8) |
| `items`, `item_tags`, `files` | 739, 2620, 5397 | 739, 2620, 5397 |
| `favourites`, `collections`, `collection_items`, `item_settings`, `presets`, `forgotten` | 0 | 0 |
| `history`, `workshop_metadata` | 1, 720 | 1, 720 |
| `wanted_lists`, `wanted_items` | 2, 719 | 2, 719 |
| `items_fts`, `search_rows` | 739, 739 | 739, 739 |
| `playlists`, `playlist_items` | 0, 0 | 0, 0 |
| `subscriptions`, `downloads` | (none) | 716, 0 (step 7) |

**His library has no playlist**, so "his playlists keep their items and order" could not be
shown on rows of his own. C. therefore gives the same copy playlists first, with the round 1
command line, from 60 of its rows: three playlists (daily at three times with two moves, a
shuffled timer with two removals, a manual one) of 65 items, two favourites, one saved setting;
then the new code opens it:

| Table | Before (schema 7) | After (schema 8) |
|---|---|---|
| `meta` | 9 | 13 |
| `items`, `item_tags`, `files` | 739, 2620, 5397 | the same |
| `favourites`, `item_settings` | 2, 1 | 2, 1 |
| `playlists`, `playlist_items` | 3, 65 | 3, 65 |
| everything else | as in B | as in B |

In A, B and C a SHA-256 over every row of `playlists` (id, name, order, mode, interval, times,
transition, dates), `playlist_items` (playlist, place, key, date), `items`, `item_settings`,
`favourites`, `collection_items`, `history`, `wanted_items`, `presets` and the old `meta` values is
the same before and after; the order of every playlist read through the new entry order is the
order of before; `PRAGMA integrity_check` says ok, `foreign_key_check` finds nothing, no `_v7`
table is left. In C the playlist of 25 items reads the same key by key through the round 1
`playlists show` and the new one (mode `daily`, its three times, 3 s), with places 1 to 25. On the
migrated copy of C the new calls ran on his rows: a repeat (3 entries, 2 wallpapers), «Загрузить»
into a display (38 entries), a page of «Установлено» (100 of 739, 8 pages; with «Не
загруженные» off 391 of 739, 4 pages; no row of his has a Workshop score stored, so `ratedCount`
is 0 until the catalogue has saved some).

The round 1 program refuses the migrated database («schema version 8; this program supports up to 7»).

### «Перенести с Windows…» on the owner's real `config.json`

`content/windows-pc/config.json` (2.8.42, version 5), read only (its SHA-256 the same after):
`windows scan` finds the state of «Установлено», a tile size and a page size; the file has no
playlist, no values of a wallpaper and no preset, and one monitor. `windows import` of the file
alone into an empty scratch library writes nothing, because his state on Windows is Wallpaper
Engine's default, which the library already has (`browserCarried` empty; stored state, tile size
and page size equal the file's). On a changed copy of that file in the scratch folder (another
order, two boxes off, small tiles, 50 a page, and a time-of-day and a day-of-week playlist of
invented ids added in Wallpaper Engine's shape) the transfer carried all three and made both
playlists entry for entry (06:00 and 12:00 markers; a repeat in the week) with no approximation.

### Not done here, for the next stages

- The window was written after this stage, against these functions. Before it, the app of round 1
  (the tree of `3680b1b`), built into a scratch folder against this package unchanged, compiled
  and its 468 tests passed: the name-based playlist calls keep working.
- The agent's message for the modes `daytime` and `weekday` is the agent stage's; the window turns
  `PlaylistDay.minutes` and `weekdaySpans` into it.
- A playlist an earlier transfer made in the approximate form (`daily`) is not upgraded by a new
  transfer (an existing playlist keeps its settings). His library has none.
- `settings set` of the command line does not take the options of round 2 (`audio`, `position`,
  `panX`, `panY`, `zoom`, the filter); the store does.
- Schema 9 (`profiles`, `blocked_authors`, more `meta`) is round 3's.

## The review of round 2 and what it changed (2026-12-02)

The reviewer's findings were reproduced by tests first (`RoundTwoReviewTests.swift`; each fails on
the code of before), then fixed. What a reader of the code would otherwise have to guess:

- **The age rating of a wallpaper is the strictest one named.** `installedFacts` took
  `items.content_rating ?? workshop_metadata.content_rating`, so a wallpaper whose `project.json`
  says Everyone while the Workshop tags it Mature stayed visible with the box Mature off (7 of
  147 tagged rows on a copy of the clone of his database, the reviewer's count: 595 of 739 rows
  shown with Mature and Questionable off; after the fix 588, and none of the 147). Now
  `InstalledFacts.strictestRating` takes Mature over Questionable over Everyone from the item's
  own rating, the record's rating and the rating among the record's tags; `ratingTag` also looks
  at the ratings among `tags`, for a window that builds the facts itself. The record counts also
  when its file has gone from the Workshop since (`result` 9 keeps the tags of the earlier
  reply): hiding too much of that kind is the smaller mistake. The alternative, testing the
  boxes against the merged tag set as the genre group does, would hide a wallpaper tagged both
  ways by either box; one rating per wallpaper keeps «Everyone off» meaning "only the adult
  ones". Wallpaper Engine's own rule here is read from its interface code, not seen on Windows.
- **Which playlists of a `config.json` are carried** is decided in one place,
  `LibraryStore.windowsPlaylists(_:)`, used by the scan and by the transfer. Before, a monitor's
  copy was skipped whenever a saved playlist had its name, without a look at the content, and
  neither said so. "The same playlist" means: the same items (file, `daytimeend`, `preset`) and
  settings that come out the same through `playlistSettings` (so a member this code does not
  carry, or another order of the members, makes no second playlist). A copy that differs gets
  «<name> (<monitor>)»: the monitor's key when it is `MonitorN`, else `Monitor<location>` from
  `monitormap`, else «monitor <place in the file>»; a name that is still taken gets a number
  behind it. The name in front of the bracket is cut so that the whole stays within 200 bytes. The names depend on the
  file alone, so a second run finds the playlists it made. Two saved playlists whose names are
  one name here (case) were merged with a note that read as if the first had been in the library
  before; they are two playlists now, the later one «<name> (2)».
- **What a left-out item moves is named.** In a day-of-week playlist the week is shared among the
  entries in order, so one missing item shifts every entry behind it; `weekMovedNote` lists them
  with the days there and here. Days are written 1 to 7 "from the first day of the week" and not
  as names: which day the agent counts as the first is the agent's. In a time-of-day playlist a
  left-out first item gives its time to the entry after it (that one then begins at midnight);
  the case was silent because `giveTime` had no entry to give to.
- **The scan cuts as the transfer does.** `windowsPlaylistLimit` and `windowsPlaylistLimitNote`
  are shared: a playlist that will be made shows at most 1000 (7 for a week) under
  `availableAfter` + `wantedAfter`, the rest under `leftOut`, with the transfer's own sentence in
  `scan.notes`. A playlist that exists in the library is not cut in the summary: there the store
  decides by the mode it has here.
- **`playlists save` is one store call**, `savePlaylist`. It was four (clear, settings, add,
  markers) with the markers checked last, so a refused `--day-ends` left the playlist rewritten.
  The checks now come before the first write (the keys, the mode for markers, each marker, the
  last entry, `PlaylistDay.normalized(markers) == markers`), and the writes are one transaction.
  Markers are checked against the entries that are added, not against keys that do not fit.
- **A boolean is not a number row.** `applyPanel` read numbers with `looseDouble`, which takes
  `true` as 1: `{"volume": true}` became a loudness of 1 percent. `WindowsSettings.panelNumber`
  takes a JSON number or a text that reads as one. The declared properties of a wallpaper
  (`value(for:property:)`, a slider) still read loosely, as since increment 9: no finding, and a
  real file's slider written as a switch was never seen either way.
- **`Int(_:)` of a Double is a trap outside Int's range.** The note for a `transitiontime` that is
  held printed `Int(milliseconds)`; a file with `1e30` there would have killed `windows scan`. It
  is printed through `JSONValue.looseString` now, as the delay's note already was. The other
  conversions of the transfer are made after a clamp.
- **A display's key.** `validDisplayKey` folds a UUID (8-4-4-4-12 hexadecimal digits) to capitals,
  the form `CFUUIDCreateString` gives the agent; before, the same display asked for in small
  letters had an empty strip and would have got a second row. Keys that are no UUID
  (`id:<number>`, the agent's test names) stay as written. `addToPlaylist` with no keys returns
  before it makes a display's playlist.
- **«Загрузить» holds to 1000** (`copyEntries`; 7 when the playlist's mode is `weekday`), and the
  strip it returns says how many entries were not loaded (`overLimit`). The saved playlist itself
  is not cut.
- **The round** is `r2` (`LibraryBuild.round`). `tools/build-app.sh` refuses a bundle whose
  programs disagree: the agent's and the app's values must say `r2` too when the bundle of round 2
  is built.

Not changed, on purpose: the forgiving reading inside the filter state, `daily` as a mode of its
own, and the rule that an existing playlist keeps its settings on a new transfer.

How it was checked: nine findings were reproduced by tests on a scratch copy of the sources of
before the fixes (each asserts the reported behaviour; all nine passed there). The `transitiontime`
trap was reproduced by reading only, since a run would leave a crash report. After the fixes the
package's tests passed (414 in 96 suites). On a new `cp -c` copy of the clone of his database
(numbers only), with Mature and Questionable off, 588 of 739 rows show, and none of the 147
that the Workshop tags Mature or Questionable. The window's package was compiled against the fixed
sources in a scratch copy, and its 500 unit tests passed.

## Round 3 as built (increment 11, round 3, 2026-12-08)

What this stage built is in `README.md`, "Schema 9 and round 3". Here: the shapes and where they
come from, the decisions the contract leaves open, and the migration numbers.

### The live shapes of 2026-12-08

Eight signed-out requests, 1.5 s apart, by `content/reports/r3-library/liveprobe.py` (urllib, no
cookie store, a generic Safari user agent, `Accept-Language: en`); every browse query required
Approved, Everyone and Wallpaper and excluded Application, Asset and Unspecified; texts only, no
picture fetched, no title or name printed (the output is `content/reports/r3-library/liveprobe-output.txt`,
the pages are under `content/reports/r3-library/live/`, git-ignored with the rest of `content/`).

| Query | HTTP | Echo (`serverQuery`) | `total_count` | Seen |
|---|---|---|---|---|
| `browsesort=mostrecent` | 200 | `browse_sort` mostrecent, `required_tags` and `excluded_tags` as asked | 16,628 | every result carried all three required tags: required tags are all required at once |
| `trend`, `days=7` | 200 | `trend_days` 7 | 16,628 | |
| `trend`, `days=90`, Anime required too | 200 | `trend_days` 90, four required tags | 5,646 | 90 is taken |
| `toprated`, `created_date_range_filter_start=1767225600`, `_end=1798761599` | 200 | `date_range_created {timestamp_start, timestamp_end}` as asked | 479 | `time_created` of every result inside the year |
| `totaluniquesubscribers` | 200 | as asked | 16,628 | |
| `lastupdated` | 200 | as asked | 16,628 | `time_updated` falling |
| `section=collections`, `trend`, `days=90` | 200 | `section` collections, `trend_days` 90 | 21 | `file_type` 2; results carry `children [{publishedfileid, sortorder, file_type}]` and `num_children`; collections carry tags (Wallpaper, a genre, a rating; some Approved) |
| `POST ISteamRemoteStorage/GetCollectionDetails/v1` for the first collection | 200 | | | `{response: {result, resultcount, collectiondetails: [{publishedfileid, result, children: [{publishedfileid, sortorder, filetype}]}]}}`; the children equal the browse result's `children` |

A result of every browse query had the keys the round 1 parser knows plus `banned` (new since
2026-12-02, not read). The author page was not asked again: its shape is round 1's and is unchanged
in `authorFiles`; that `p=2` gives the next 30 was seen in the research of 2026-12-02.

### Decisions the contract leaves open

- **«Лучшее за {год}»** is the current UTC year. Wallpaper Engine's own row comes from its server;
  in December the year is nearly whole.
- **The collections row** asks for Wallpaper and Everyone like every row (the contract: "always
  Wallpaper plus Everyone"); collections are tagged, so it is not empty (signed out with Approved
  as well it had 21).
- **20 of 30 at random, the same all day.** Wallpaper Engine shows "up to 20 random wallpapers"
  of a row. A seeded choice (row id and day) keeps the tiles still while he scrolls and comes back
  within the ten minutes of the page cache and after it.
- **The rows' order.** Wallpaper Engine orders by server weights; here the built-in order of the
  contract's list, liked rows first, disliked last. Followed rows are marked and make «Подписки».
- **His own author and collection rows take two requests** (the author page has no tags and
  `GetCollectionDetails` no titles), so that only wallpapers rated Everyone show. The contract's
  "each one request" is kept for every row made of a public browse query.
- **An author's files in their newest order also take two requests** (the page and the details of
  its 30 files): without the details the tags, and so the age rating, are unknown, and a Mature
  file would show without the answered age question.
- **Updates are marked, not fetched.** For an item the client holds, the client updates it and the
  session imports it (unless «Обновлять автоматически» is off, an addition here so that the
  setting the contract names means something now that the client downloads). For an item the
  client does not hold, the mark tells him to subscribe in Steam; the program downloads nothing.
- **A copy without a manifest** takes the Workshop's as its baseline when `time_updated` is not
  later than its import (the contract); when it is later, the item is marked «Обновление».
- **`wizard.shown`** is written by `Schema.migrate` (step 9 found the database at version 1 or more),
  not by a statement of the step, because a step cannot tell a fresh library from an old one.
- **Hot keys and application rules live in `meta`** (`hotkeys`, `apprules`), JSON arrays in the
  agent's shapes, like Wallpaper Engine's `shared.hotkeys` and `general.user.apprules`. Key codes
  are macOS virtual key codes; Wallpaper Engine's Windows codes are not carried.
- **Deleting a saved playlist or a profile** removes its hot keys and its rules, renaming changes
  them (Wallpaper Engine deletes a playlist's hot key with it).
- **«Сверить подписки со Steam»** is one session pass: "queued as wanted" is the job that waits for
  the client (`waiting(steam)`), not a new wanted list.

### Schema 9

On the round 2 library (`SchemaNineTests`, and its binary file opened by the new
`driftglass-library`): every table's rows identical; `meta` 6 → 10. Counts before → after:
collection_items 3, collections 1, downloads 1, favourites 2, files 12, forgotten 0, history 1,
item_settings 2, item_tags 7, items 10, items_fts 10, meta 6 → 10, playlist_items 17, playlists 5,
presets 1, search_rows 10, subscriptions 1, wanted_items 4, wanted_lists 1, workshop_metadata 1;
new: profiles 0, blocked_authors 0. `PRAGMA user_version` 8 → 9.

On throw-away `cp -c` copies of the clone of his database (the database with its WAL and shared
memory; numbers only):

| | schema 6 (as cloned) | after the round 2 program (8) | after this one (9) |
|---|---|---|---|
| items, items_fts, search_rows | 739 | 739 | 739 |
| files | 5,397 | 5,397 | 5,397 |
| item_tags | 2,620 | 2,620 | 2,620 |
| workshop_metadata | 720 | 720 | 720 |
| wanted_lists, wanted_items | 2, 719 | 2, 719 | 2, 719 |
| history | 1 | 1 | 1 |
| subscriptions | (no table) | 716 | 716 |
| downloads | (no table) | 0 | 0 |
| meta | 7 | 13 | 17 |
| profiles, blocked_authors | (no table) | (no table) | 0, 0 |

The same from schema 6 straight to 9 in one opening. `PRAGMA integrity_check` ok, no foreign key
problem; `wizard.shown` is 1, `explore` lists 30 rows (six built in, 24 genres). Copying only the
database file without its WAL first gave an unreadable copy for `sqlite3`: a copy of a library
must take the three files.

### Not done here, for the next stages

- «Перенести с Windows…» does not carry `general.browser.explore`, `authorblocklistnames`,
  `shared.hotkeys` (Windows key codes), `general.user.apprules` (executables, not bundle ids) or
  the profiles of a Windows `config.json`; none of them is in his file.
- Key mode (`IPublishedFileService/QueryFiles` with his Web API key) is not built: he has no key.
- `LibraryBuild.round` is still `r2`; the bundle stage sets the release value in all three
  packages at once (build-app.sh refuses a bundle whose programs disagree).

## The review of round 3 and what it changed (2026-12-02)

Each finding was confirmed by reading the code, fixed at its cause, and given a regression test
(`Tests/LibraryKitTests/RoundThreeReviewTests.swift`, invented values only).

- **«Обновлять автоматически» off was honoured only by `ClientWorkshopSession`.** `steam import`,
  `steam watch` and any importer built without setting `holdClientUpdates` still swapped in the
  client's newer copy. Now `SteamImporter.pass` reads `automaticUpdates()` at the start of every
  pass (a setting that cannot be read counts as on). Naming the id or the folder still takes the
  update («Обновить», `steam import <id>`). `holdClientUpdates` stays as a public field: true holds
  updates even while the setting is on; false no longer overrides the setting. The window's own
  assignment to it keeps compiling and means the same.
- **The sorted author orders could loop.** A page whose «Showing a-b» names another page than
  the one asked for is now `format-changed` at once, and the loop reads at most
  `sortLimit / pageSize` (10) pages. Before, a page that ignored `p` made up to 1000 requests.
- **Asset tiles in author and collection rows.** `isEveryoneWallpaper` now requires `Wallpaper`
  and leaves out `Preset`, `Application` and `Asset`, which is what every browse row asks of Steam.
- **The age gate failed open for files without details.** `hiddenByAge` now also hides, until the
  age question is answered, every tile whose tags name no rating. That covers a file
  `GetPublishedFileDetails` left out (friends-only, for example) and a record without a rating.
  This applies to an author's files and to a collection. The newest page's details are now held
  under the sorted ids of the page's files, not under the page number, so a page that lists a
  new file has its details asked.
- **A rule or hot key of a removed item blocked «Создать новое правило».** Deleting an item row
  (`remove(key:forget:true)`, or a stock template that went) now drops its `loadwallpaper` rules
  and `wallpaper` hot keys, as a playlist's or a profile's deletion does. `setAppRules` checks the
  targets only of rules that are new or changed. `staleAppRules()` lists the indexes of stored
  rules whose target is gone. Removing without forgetting keeps the row, so its rules and keys
  stay.
- **Quadratic dedup of collection children.** It now uses a `Set`. At most
  `WorkshopCollection.childReadLimit` (10,000) distinct children are read, and the rest count in
  `childCount` and `notRead`. A test reads a reply of 24,000 entries (12,000 ids, each twice).
- **README: `AppRule` is not the agent's entry.** The field names match, but the agent takes a
  `loadwallpaper` target as a path or a `set` payload, so the window translates. `AppRule.problem`
  now applies the agent's name rule (1 to 200 characters, no control characters;
  `AppRule.isValidName`).
- **The collections row did not exclude Application and Asset.** `ExploreRows.query` adds them for
  the collections section. `WorkshopQuery.normalized` still leaves a collections query alone,
  because the Workshop tab's own collections section is unchanged.

## 1.1.0 as built (2026-12-09)

The LibraryKit part of the increment 12 contract: the subscribe helper, the launcher that follows
Steam's «ЗАКРЫТЬ», and the Workshop's speed. The research it stands on is in the coordinator's
workflow record (steam and workshop stages, 2026-12-09) and in
`content/reports/v110-steam` and `content/reports/v110-workshop`.

### Shapes, and where they come from

- **The flat API.** The 13 names and their C types are the research's list (the dylib's export table,
  `nm -gU`), written as `@convention(c)` types from Valve's public `steam_api_flat.h` names. The
  callback ids 1313 and 1315 and the 12-byte layout with 4-byte packing are from the public API
  description; **no SubscribeItem or UnsubscribeItem has ever been called** (forbidden to the
  research, and this stage did not run the helper against Steam). `SteamAPI_InitFlat` returning 0
  in 0.16 s and 0.03 s, 716 subscriptions and state 0x5 come from the research's earlier probe runs.
- **The signature requirement** is the one the research checked with `codesign -v -R`; here the
  same check runs through Security's static code API. Tested on `/bin/ls` (satisfies `anchor apple`,
  fails Valve's) and on unsigned files; not on Valve's library (not opened by this stage).
- **The launcher text** is the research's candidate, byte for byte apart from the interpolated
  values; its behaviour tests are the research's `run-tests.sh` cases moved into Swift Testing,
  with the blocked-signal case spawned through `posix_spawn` with `POSIX_SPAWN_SETSIGMASK`.
- **Range on the picture host**: one 206 with `Content-Range: bytes 0-65535/269428` from Akamai
  Image Manager in the research's files; the frame-0 numbers (median end 30 KB, 88 of 93 within
  64 KiB) are from his library's uploaded previews, measured offline by the research.

### Decisions the contract leaves open

- **`subscribed`** (the task's word) is `count` without ids and `state` with ids. `subscribe` and
  `unsubscribe` take several ids in one Steam session (one «App Running» blip for a preset and its
  base); one line per id, in order. The window's limit grows by 20 s per extra id.
- **An unreadable process table is `steam-not-running`**: nothing is loaded next to a client
  nobody can see. The interlock is decided by the library path: the real path needs the installed
  helper or `DRIFTGLASS_STEAMUGC_ALLOW_REAL=1`; a stand-in path (tests, in-process only) does not.
  No variable or option can name another library for the helper itself.
- **The file is checked twice more**: its device and inode must be the same after the signature
  check and after `dlopen`, so a file swapped in between is refused (`library-untrusted`).
- **`interfacesPresent`** is a property of `SteamUGCLibrary` beside the design's list, and
  `callFailureReason` a method: the accessors are asked after `InitFlat`, and a failed call says
  its `ESteamAPICallFailure` in `detail`.
- **A helper that cannot be started** is `library-missing` (so the window falls back to the Steam
  page) with the reason in `detail`.
- **`--follow`** stops at «installed, neither downloading nor pending» (the research's words); an
  item that also needs an update is not waited for.
- **Pictures: growing ranges.** The research said "the next 64 KiB"; the transport asks 64 KiB, then
  twice the last each time (128, 256, … KiB) up to 2 MiB, so a 1 MB first frame is 5 requests, not
  16. A picture that is not a GIF (JPEG, PNG, WebP) comes whole: after the first part the rest in
  one request; a total over 8 MiB is refused.
- **`picturePacingSeconds`** stays as a knob, now per host and 0 by default; `workshop check` keeps
  its 1.5 s through it.
- **Memory keeps its ten minutes**; the disk adds its own lifetimes. A page read from disk goes into
  memory with the moment it was stored, so memory never makes it younger.
- **`staleness`** is an optional field (old JSON decodes; a page asked now has nil).
- **A shared request keeps the priority of its first caller.** A hover's `.prefetch` details
  request joined by a click waits its prefetch turn in the page lane (at most a few seconds).
- **`prefetch(_:)` and `pictures(_:purpose:priority:)`** are conveniences for the window; when to
  call them (after the shown page's pictures, only while the window is visible, cancelled on any
  change) is the window's rule.
- **Disk cache**: the access time is moved with `utimensat` on every read (APFS does not move it by
  itself); pages are also dropped by the trim when older than the longest usable lifetime (7 days);
  a free space that cannot be read counts as too little; temporary files older than a minute are
  removed by the trim.
- **`workshop speed`** is new: the coordinator's and this stage's live measurement, at most 30
  requests, Approved required, thumbnails of Everyone tiles only, nothing written unless `--cache`.
- **Versions** stay 1.0.0 (`LibraryBuild`): the bundle compares every program's version, and the
  version of 1.1.0 is the coordinator's step across all packages.

### The live check of 2026-12-09 (this stage, 9 signed-out requests)

`driftglass-library workshop speed --pictures 8 --requests 24 --cache <scratch>` (debug build, the
fresh installation's filter plus Approved, trend; thumbnails of Everyone tiles only, kept in a
scratch folder that was removed afterwards; none opened): the browse page 1053 ms; 8 thumbnails
through the picture lane in 981 ms in all (347 to 980 ms each), **each in one `Range` request of
64 KiB** (7 GIFs cut behind frame 0: 730 to 28,910 bytes; 1 JPEG of 18,443 bytes, whole); 9
requests started. The same command again: page 1 ms from the disk cache, every picture 0 to 1 ms,
0 requests. So Akamai answers `Range` on the thumbnail addresses with the `imw` parameters, and 6
pictures in flight to one host were answered without a 429.

### Not done here, for the next stages

- `build-app.sh`: put `driftglass-steamugc` into `Contents/Helpers`, sign it with
  `--options runtime --identifier local.driftglass.steamugc --entitlements
  Packages/LibraryKit/Sources/driftglass-steamugc/steamugc.entitlements`, and let the entitlement
  check allow exactly that key for exactly that helper (bundle colleague).
- `AppPaths.workshopCacheDirectory` (`<support>/cache/workshop`) and passing a `WorkshopDiskCache`
  into the catalogue's configuration; placeholders, the 300 ms filter delay, hover, prefetch and
  the tile following the client (window colleague).
- A real run of the helper against his client (state or count first, then one subscribe of a small
  Everyone item at the sitting), and whether the helper's exit ends the row's «App Running» while a
  row session runs (the research's open question; `gameprocess_log` was not read).

## The review of 1.1.0 and what it changed (2026-12-09)

- **A refused subscribe was followed for 30 minutes and then reported «ok».** `SteamUGCSession.run`
  followed whatever the command's result was, and `SteamUGCClient.follow` returned the last line, an
  `ok` line of an item that never arrived. Now the helper follows only after every line of the
  command was `ok`; a follow that reaches its 30 minutes ends with a `timeout` line and exit 6; and
  `follow` returns `ok` only for a settled state (a refused subscribe as it is; an unsettled end as
  `timeout` or `failed`, with the state last seen). Tests: `OneOneZeroFollowReviewTests`.
- **`prefetch` promised not to ask beyond the last page and did not check.** It now looks at the
  page before the asked one, when held (memory or disk, fresh or stale), and throws `.unavailable`
  without a request when that page is the last. When it is not held the catalogue cannot know; the
  window's own guard (`currentPage < totalPages`) stays the first check.
- **A page stored under a clock that was ahead** was called fresh by `cachedBrowse` (age clamped to
  0) and stale by `browse(.normal)`, and trim never removed it. Now a disk file stamped more than 60 s
  in the future is deleted when read or trimmed, and a page stored up to 60 s ahead is `.stale(age:
  0)` for the cached forms too, so both paths ask again.
- **Disk limits only every 64 writes.** Each folder now keeps a running byte count (set again by
  every trim, a replaced file subtracted), and a write that takes the folder over its limit trims
  that folder at once. The lifetimes sweep of every folder still runs when opened and every 64
  writes. A deletion by a read does not lower the count; the next trim sets it right (at worst one
  trim earlier than needed).

## 1.1.1 as built (2026-12-09)

The LibraryKit part of the increment 13 contract (rules 1 to 5): the lock, the keeper
`driftglass-steamrow watch`, the service `driftglass-steamrow service`, the settings and log, and
the content log's running applications. README, "1.1.1", has the commands, JSON, exit codes, test
variables and the Swift names.

### Shapes, and where they come from

- **The content log's state lines.** The real `logs/content_log.txt` of this Mac was looked at for
  the shape of its «AppID N state changed : …» lines only (digits masked, counted, nothing copied):
  the states are comma lists such as «Fully Installed,App Running,», «…,Update Queued,Update
  Running,», «…,App Running,Terminating,», sometimes followed by «(Update delayed for N secs)»; CR LF
  line ends. The test logs are written by hand with invented ids and dates.
- **The content log's size and line mix** (review of 1.1.1, looked at again the same way): about
  a few MB, most of it Workshop and download lines («Workshop update changed», «scheduler update»,
  chunk and server lines), a few dozen state lines in all, and one «Client version: N» line at
  each start of the client (in the one case seen, an app that still ran got a new state line
  after it).
- **`launchctl print`** is read as the window's `AgentJob` reads it (one tab, `key = value`, the
  arguments between `arguments = {` and `}`); the one real test job confirmed `program`, `pid` and
  the arguments on macOS 26.5.2.

### Decisions the contract leaves open

- **The lock covers the whole run** of `patch` and `unpatch`, the removal of leftovers included (a
  second patcher could otherwise delete the first one's temporary file). It is waited for at most
  30 s (`lockTimeout`), then `failed` with nothing written; the lock file is never deleted. A refused
  root (interlock; a support folder inside the Steam folder given or inside the account's; a test
  root inside the account's Steam folder) is answered before the lock file exists.
- **`status` and a file being written**: `format-changed` or `failed` with `changeNumber` null is
  "retryable" (`SteamRowReport.isRetryable`, not in the JSON, so the eight names stay); the keeper
  looks again 2 s later once per stamp, and then waits for the next change instead of reading a
  broken file every 2 s.
- **A client run** is the oldest `steam_osx` (smallest start time, then pid). A run that changes
  identity without a gap is a new run (no repair in between, since a client runs). "5 s after a
  client run starts" counts from when the keeper first saw it, so at the keeper's start during a run
  there are two looks: at once and 5 s later.
- **After the client ends** the next attempt is due at once unless the last attempt was less than
  10 s ago; the 60 s of a failure do not hold back the attempt after a new client run ended.
  `not-installed` ends the repair (no retry); `steam-running` (a client started between the look and
  the write) is tried again after the 10 s.
- **An unreadable process table** counts as a running client of unknown identity: no write, no run
  starts or ends, logged once.
- **Telling the window** happens once per run and change number even when `open` fails (the failure
  is logged); `onReset` `nothing` is decided by the keeper, `ask` and `restart` by the window.
- **A test root never starts the window** unless `DRIFTGLASS_STEAMROW_TEST_OPEN` names a program: a
  keeper on a fake root next to the owner's real client (as in the measurement) would otherwise run
  the real `/usr/bin/open`.
- **One keeper per support folder** (`<support>/steamrow-watch.lock`); the second waits instead of
  ending, so that the service is not lost when a manual keeper ends.
- **The run loop** sits in the executable (`WatchLoop.swift`, not `main.swift`: closures there are
  main-actor isolated and the signal handlers run on their own queue). TERM and INT are taken by a
  dispatch source, so a patch under way finishes before the loop ends with 0.
- **`service install`** with the job loaded with the same program but without a process (the keeper
  ended with 0 when `keep` was off, which launchd does not restart) boots it out and loads it again
  (`reloaded`); with a process it is `already` unless `--reload`. `--reload` is an addition, for
  `tools/app-install.sh` after an update in place. The real label accepts a folder option only when it names
  the real folder itself, and no `--steam-root`. A test label's job gets
  `--steam-root <root> --support-dir <support>` after `watch`, so that it never watches the real
  Steam folder; the real label's ProgramArguments are exactly the helper and `watch`.
- **Exit 2 for `refused`** (service), so that a caller can tell "not allowed" from "launchctl failed"
  (1). A refused answer looks at nothing: no launchctl, no file, no settings.
- **`SteamContentLog`** includes 431960 itself; the window decides whether its own row counts. A
  missing log is "nothing runs".
### Review of 1.1.1, fixed (2026-12-09)

- **The content log's tail was too short** (medium). 256 KiB of the log hold about 2,000 lines,
  and a day of Workshop syncing writes ten times that, while a game's state line is written once:
  a game started before such a burst was no longer seen, and «Перезапускать Steam сразу» would
  have closed Steam under it. Now the whole log is read up to 16 MiB (`tailBytes`; a few MB today);
  a larger log is read from its end only when the end holds a start of the client («Client
  version: »), else the reader throws and the window asks. The lines are parsed as bytes so that a
  large log stays cheap. Test: `aRunningAppIsFoundBehindABurstOfDownloadLines` (3 MB of invented
  download lines after the game's line; the bound and the throw with a 64 KiB bound).
- **A support folder inside the Steam root was accepted by `watch`** (medium): the keeper wrote
  its lock and log there and retried a refused patch every 60 s. `SteamRowWatch.prepare` now
  refuses (exit 1, nothing written) a support folder inside the root given, inside the account's
  Steam folder or inside `~/Library/LaunchAgents`, and a test root inside the account's Steam
  folder. `service` with a test label refuses `--support` and `--launch-agents` inside
  `~/Library/LaunchAgents`, the application's support folder, the account's Steam folder or the
  `--steam-root` given (containment, not only equality), and a `--steam-root` inside the account's
  Steam folder. The gate itself (`requireWritableRoot`) now also refuses a support folder inside
  the account's Steam folder and a test root inside it, so `patch` and `unpatch` of any caller are
  covered. Tests: `aSupportFolderInsideASteamFolderOrTheLoginItemsIsRefusedBeforeAnythingIsWritten`
  (in-process and the built program), the extended refusal list of the service, and
  `aSupportFolderOrATestRootInsideTheAccountsSteamFolderIsNotWritten`.
- **`service status` of the real label was refused outside /Applications** (low): status only
  reads, so any helper may answer it now; `install` and `remove` stay with the installed helper.
  The real folders come from `SteamRowCommand.Environment` (defaults: the account's), so that the
  test reads folders of its own. Test: `statusOfTheRealLabelIsAnsweredFromAnyHelperAndWritesNothing`.
  A refused answer still carries `false` and the default settings (not facts, as the README says);
  the JSON types stay as the window decodes them.
- **`install` replaced both files at every call** (low): now each is written only when missing or
  different. Test: `installWritesAFileOnlyWhenItIsMissingOrDifferent` (inodes unchanged after
  `already` and `--reload`; rewritten for another helper). Whether replacing an identical login
  copy showed the background-item notice was not checked (nothing is written into
  `~/Library/LaunchAgents` by a test).

### Versions

- **Versions** stay 1.1.0 (`LibraryBuild`): the version of 1.1.1 is the coordinator's step across
  all packages, as in 1.1.0.

### Measured

`watch` on a synthetic fake root (patched) with the real process table, while the owner's client
ran: resident 8.96 to 9.50 MB, CPU 0.06 s over 60 s (debug build; README, "Measured").

### The one real launchd job

`SteamRowServiceTests.aRealTestJobIsLoadedIntoTheSessionAndTakenOutAgain` ran once on 2026-12-09
with `DRIFTGLASS_TEST_LAUNCHD=1`: label `local.driftglass.steamrow.test-launchd`, folders under
`$TMPDIR`, a fake root; installed (loaded, a pid, the program the built helper), the keeper's log
said `keeper started`, `status` saw the same pid, `remove` booted it out (the keeper logged `keeper
ended: TERM`) and deleted both files; `launchctl print` of the label afterwards: not found. Without
the variable the test is skipped, because macOS announces every new background job.

### Not done here, for the next stages

- The window: the hand-off of `--steam-row-reset`, the panel and its progress, the settings in
  «Настройки → Общее» (`SteamRowSettings.write`), ensuring the service at its start (`service
  install --json` from the installed bundle's helper), removing it when the setting goes off and in
  «Удалить…», «Перезапускать Steam сразу» asking when `SteamContentLog.appsRunningOrUpdating` is not
  empty.
- `tools/app-install.sh`: reading the settings and `service status|install --reload`;
  `tools/app-steamrow-check.sh` and `build-app.sh --selftest`: lines for `watch` (a fake root,
  `DRIFTGLASS_STEAMROW_TEST_RUNNING` as a file, `DRIFTGLASS_STEAMROW_TEST_OPEN`,
  `DRIFTGLASS_STEAMROW_TEST_TIME_SCALE`) and for the lock.
- The version 1.1.1 in `LibraryBuild`.

# DriftglassApp

The window application of Driftglass, seen on this Mac as «Wallpaper Engine» (increment 11): the
thing the owner starts from the row of Wallpaper Engine in his Steam library («ЗАПУСТИТЬ») or from
Finder. It has one main window. **The newest state is the section "1.1.1 touch-ups", then "1.1.1", then "1.1.0", then "Increment 11, round 3", then
"round 2", then "round 1"; the sections of the increments before describe the parts that did not change, in the words of
their time (where they say «Обои», «Получение обоев» as a tab, the tab «Плейлисты», the agent row
or «Применить», read the newer section).** The wallpaper itself is
drawn by `driftglass-agent`, a launchd job that keeps running after the window is closed. The app
talks to the agent only through the control socket and never changes Steam files.

The grid is the library of `Packages/LibraryKit` (SQLite with full-text search, imported copies,
the read-only Steam bridge, Workshop metadata, wanted lists). The library is the only source of
wallpapers: what the owner adds is copied into it, what Steam downloads is imported into it. The
old "remember a folder and scan it" list of 0.2 is gone (and with it `app-settings.json`).

Interface language: Russian. Every string is in one table, `Sources/DriftglassCore/Strings.swift`.
Details that come from LibraryKit itself (the text of an unusual error) and from the agent (its
refusals) are shown in their own words, after a Russian sentence that says what happened.

## Build

Always through the build lock (one build at a time on this Mac).

```sh
cd Packages/DriftglassApp && ../../tools/with-build-lock.sh swift build -j 2     # debug
tools/swift-test.sh Packages/DriftglassApp                                        # 590 unit tests
tools/with-build-lock.sh tools/build-app.sh                                       # build/Driftglass.app
tools/with-build-lock.sh tools/build-app.sh --selftest --artwork                  # plus proof, self-test and Steam artwork
tools/app-install.sh --dry-run                                                    # what an installation would do
tools/package.sh                                                                  # build/Driftglass-<version>.dmg (increment 8)
```

`tools/build-app.sh` makes release builds of the app, of the agent and of both scene hosts, assembles
`build/Driftglass.app` without Xcode, signs it ad hoc with the hardened runtime (libraries, helpers,
then the bundle) and verifies it with `codesign --verify --deep --strict`. Intermediates go to
`build/_work` and are removed at the end. It installs nothing.

```
build/Driftglass.app/Contents/
  Info.plist                           local.driftglass.app, minimum system 26.0 with both scene hosts (see below), high resolution, region ru
  MacOS/Driftglass                     the window app (LibraryKit and WEKit are linked into it)
  Helpers/driftglass-agent             the agent the launchd job runs
  Helpers/driftglassctl                the command-line client (the installer uses it; otherwise for the owner and for us)
  Helpers/driftglass-scenehost-mirage  the first scene host; the agent looks for driftglass-scenehost-<engine> next to itself
  Helpers/driftglass-scenehost-wm      the second scene host (WallpaperMachine engine core, GPL-3.0, a program of its own)
  Helpers/Driftglass Audio.app         increment 6: the application that captures the system sound (local.driftglass.audio,
                                       named «Driftglass», LSUIElement, the app's icon, NSAudioCaptureUsageDescription;
                                       executable driftglass-audio of Packages/WallpaperAgent; tools/app-audio-helper.sh)
  Frameworks/*.dylib                   every library a scene host loads that is not part of macOS (nine files, see below)
  Resources/AppIcon.icns               drawn by tools/app-artwork.swift
  Resources/library-recovery.md        a copy of docs/03-library-recovery.md (the button "Открыть инструкцию")
  Resources/Licenses/                  the licences of what is carried along: both engines, every copied library, and
                                       what the second engine links statically (see "The second scene host")
  Resources/build-info.txt             version, commit, which sources were bundled, which libraries were copied from where
```

The agent, `driftglassctl` and the two scene hosts are built from a **copy** of `Packages/` and
`vendor/mirage` (nothing is written into those packages), all from the same sources because
they speak to each other. With `DRIFTGLASS_AGENT_SOURCE=auto` (default) the working tree is tried
first and the committed state (`git archive HEAD`) is the fallback; `tree` and `head` force one.
The script prints which one it bundled and writes it into `build-info.txt`.

**The minimum system.** `LSMinimumSystemVersion` is the highest `minos` of **every program the
bundle carries**: every file in `Contents/MacOS` and `Contents/Helpers`, the second scene host
included, read with `vtool -show-build` from the files of the bundle themselves. The script prints
the minimum of each program and names the one that set the bundle's, and writes both into
`build-info.txt`:

```
minimum system of each program of the bundle (vtool, minos):
  Driftglass 14.0
  driftglass-agent 15.0
  driftglass-scenehost-mirage 15.0
  driftglass-scenehost-wm 26.0
  driftglassctl 15.0
minimum system of the bundle: 26.0, set by driftglass-scenehost-wm
```

So the bundle never claims a system on which one of its programs cannot run. The second scene
host needs macOS 26.0 because its engine libraries are built for the system of this Mac; a bundle
without it (`DRIFTGLASS_WM_HOST=off`) declares 15.0. After `Info.plist` is written the value is
read back and the build fails if a program needs a newer system than the bundle declares. The
libraries in `Contents/Frameworks` are not programs and do not set the value; the highest `minos`
among them is printed next to it (26.0 today: Homebrew builds them for the system it runs on).
(Until the finishing round of increment 4 the second host was left out of this and the bundle
declared 15.0, which was true on this Mac and wrong on an older system.)

### The bundle is self-contained for scenes

**Since 0.8.0 (increment 8) this section is history:** both scene hosts link static archives built by
`tools/static-libs.sh`, the bundle has no `Contents/Frameworks`, the hosts carry no entitlement, and
`tools/app-embed-libs.sh` was removed (docs/02-architecture.md, "Increment 8 as built"). Until 0.7.0:

The mirage host loads the Homebrew `glslang` libraries. `tools/app-embed-libs.sh` finds every
library a program loads that is not under `/usr/lib` or `/System`, recursively (`otool -L`;
`@rpath` and `@loader_path` are resolved against the place the referencing file came from), copies
it into `Contents/Frameworks` and rewrites the references. Today that is four files, 7.7 MB:

| Library | Loaded by | From |
|---|---|---|
| `libglslang.16.dylib` | the host | Homebrew glslang 16.6.0 |
| `libglslang-default-resource-limits.16.dylib` | the host | Homebrew glslang 16.6.0 |
| `libSPIRV-Tools-opt.dylib` | `libglslang` | Homebrew spirv-tools 1.4.363.0 |
| `libSPIRV-Tools.dylib` | `libglslang`, `libSPIRV-Tools-opt` (through `@rpath`) | Homebrew spirv-tools 1.4.363.0 |

The host names them `@executable_path/../Frameworks/<name>`, the libraries name each other
`@loader_path/<name>`, their identification names are rewritten and their run paths removed.
SPIRV-Cross is linked statically and the Swift libraries are those of the system. The engine's own
three asset files are compiled into the host (`EmbeddedEngineAssets` of SceneHostMirage), so there
is no resource bundle to carry; the script fails if a host build ever produces one. The run path
that SwiftPM adds for the Command Line Tools folder is removed from all four programs (every
Swift library is referenced by its full path under `/usr/lib/swift`). After signing the script
checks every program and library with `otool`: a reference, a run path or an identification name
that points outside `/usr/lib`, `/System` and the bundle fails the build, and so does a reference
into the bundle whose file is not there.

**Signature: what an ad-hoc signature with the hardened runtime allows** (experiment on macOS
26.5.2, in a scratch bundle, with the picture of `dg-corners` through `scenehost-view` as the test):

| Configuration | Result |
|---|---|
| Libraries rewritten, nothing signed again | The host is killed at start (signal 9): the signatures are invalid after `install_name_tool`. |
| Libraries ad hoc, host ad hoc + hardened runtime, **no entitlement** | Refused by library validation: `code signature ... not valid for use in process: mapping process and mapped file (non-platform) have different Team IDs`. An ad-hoc signature has no team, so it can never match. |
| The same + `com.apple.security.cs.disable-library-validation` on the host | **Works.** The picture is byte for byte the one of the host as built. A library named in `DYLD_INSERT_LIBRARIES` is still ignored (it runs in a copy of the host signed without the hardened runtime), so the rest of the hardened runtime is in force. |

So the bundle uses the third: it is the most restrictive configuration that works. The
entitlement is on **the scene host only**, and only for this reason: it has to load its own
libraries from `Contents/Frameworks`, and an ad-hoc signature gives library validation nothing to
match them by. The app, the agent and `driftglassctl` load no library of ours and carry no
entitlement; the script checks both facts after signing. What the entitlement gives up: the host
would also load a library signed by anyone else if something made it load one; it loads none by
name at run time. A stable signing identity (a self-signed certificate, later) would let all
five files share a team and the entitlement go.

**The proof** (`--selftest`, before the application's self-test): `scenehost-view` is built from
the same sources and renders two synthetic scenes twice at 1280x800, frame 5: with the host as
built (it loads Homebrew's libraries) and with the host inside the bundle under
`sandbox-exec -p '(version 1)(allow default)(deny file-read* (subpath "/opt/homebrew") ...)'` with
`DYLD_FALLBACK_LIBRARY_PATH` and `DYLD_LIBRARY_PATH` empty, so the process cannot read Homebrew at
all. `tools/app-compare-png.swift` compares the pictures pixel by pixel: `dg-corners` (a still
picture) must be identical, `dg-synthetic` (blue follows the scene clock, and the two runs do not
capture the same instant) may differ by 24 of 255 per channel. The pictures stay in
`build/selftest/scene-host-proof/`. Tried once by hand as the control: the host **as built**
under the same sandbox does not start (`Library not loaded: /opt/homebrew/opt/glslang/lib/... (blocked by sandbox)`).

### The second scene host in the bundle (increment 4)

`driftglass-scenehost-wm` (`Packages/SceneHostWM`, GPL-3.0-only, its own process behind the
scene-host protocol) lies next to the first host. `tools/build-app.sh` builds it from the same
copy of the sources as the agent. Its `Package.swift` links the static libraries of the
WallpaperMachine engine core from `vendor/_build/WallpaperMachine/dist`, so the copy gets links
to the real `vendor/_build` and `vendor/_checkouts`. The engine libraries are **prebuilt**:
`engine/build-engine.sh --check` says whether they match the pinned commit and the patches of the
sources that are bundled (the result is printed and written into `build-info.txt`; a mismatch is
a warning, they are not rebuilt under colleagues' feet). Only when they are missing does the
script run `engine/build-engine.sh` (about two minutes; that script takes the build lock per
step, so inside the copy `tools/with-build-lock.sh` is a stand-in that only runs the command,
because `build-app.sh` already holds the lock). `DRIFTGLASS_WM_HOST=off` leaves the host out;
sources without `Packages/SceneHostWM` leave it out by themselves, and the script says which.

| Library (`Contents/Frameworks`) | Loaded by | From |
|---|---|---|
| `libqjs.0.dylib` | the second host (the script engine of scenes) | Homebrew quickjs-ng 0.18.0 |
| `liblz4.1.dylib` | the second host | Homebrew lz4 1.10.0 |
| `libpng16.16.dylib` | the second host | Homebrew libpng 1.6.59 |
| `libbrotlidec.1.dylib`, `libbrotlicommon.1.dylib` | the second host, `libbrotlidec` | Homebrew brotli 1.1.0 |

Five files, 1.5 MB, copied and rewritten by the same `tools/app-embed-libs.sh`. The bundle grew
from 27.6 MB (27628 KiB, one host) to 43.7 MB (44780 KiB): the host itself is 12.9 MB.

**Signature.** The same as the first host and for the same reason: ad hoc, hardened runtime, and
the one entitlement `com.apple.security.cs.disable-library-validation`. Measured on the built
bundle (2026-11-18, in a scratch copy of `Helpers` and `Frameworks`): signed with the hardened
runtime and **no** entitlement the host does not start (`Library not loaded:
@executable_path/../Frameworks/libqjs.0.dylib … mapping process and mapped file (non-platform)
have different Team IDs`); with the entitlement it starts. Nothing more is needed: the script
engine is an interpreter (no executable memory is asked for) and shaders are compiled by Metal.
The script checks that the host carries exactly this one entitlement, and runs the package's own
`engine/check-imports.sh` on the very file that is carried: no socket and no process-spawning
function among its imports (1021 imported symbols; `dlopen` and `dlsym` come from the vendored
miniaudio).

**Licences** (`Contents/Resources/Licenses`): the GPL-3.0 text as the engine build installed it
and as the host package carries it, the host's `PROVENANCE.md` (engine commit, our six patches,
every linked library), the engine's own `LICENSING.md` and `ThirdParty/provenance.json`; of what
the engine links statically the texts from the engine checkout (FreeType with FTL and GPLv2,
HarfBuzz, msdfgen, stb_vorbis, miniaudio, naga MIT and Apache) and of nlohmann-json (headers,
Homebrew's copy); `rust-crates/` with the licence files of the 28 crates the shader translator
was built from (taken from the project-local cargo registry under `vendor/_build/toolchains`);
and one file per Homebrew formula whose library is copied (quickjs-ng, lz4, libpng, brotli, next
to glslang and spirv-tools). A text that is not found where it is looked for is named in a
`note:` line of the build and left out; a missing licence of a **copied** library fails the build.

**The proof** is the one of the first host, per host (`prove_host` in the script): both
fixtures with the host as built and with the host of the bundle under the sandbox that cannot
read Homebrew, compared pixel by pixel; pictures in `build/selftest/scene-host-proof/<engine>-…`.
The second host is started with `--every-frame` (a scene in which nothing changes otherwise gets
one frame, and the viewer waits for frame 5). It draws by its engine's own clock, and both
fixtures move with the clock (the backdrop's blue is `fract(time / 4)`), so its two runs never
show quite the same instant: measured 2 levels of 255 in blue over the whole backdrop and 0 in
red and green; 24 per channel is allowed for it (the first host must be identical for
`dg-corners`, as before). The control is run every time: the host **as built** under the same
sandbox must fail with `Library not loaded`. Then the application's self-test applies the
synthetic scene through the bundled agent once with every engine the agent lists, chosen by name
in the engine pop-up of the settings panel (see "Self-test").

`tools/app-artwork.swift` draws the icon and the Steam artwork with CoreGraphics (a piece of sea
glass on a blue-to-teal field: an own design). `--artwork` writes `build/steam-artwork/`:
`cover-600x900.png`, `wide-920x430.png`, `hero-3840x1240.png`, `logo-1280x720.png` (transparent),
`icon-512.png`.

### Installing

`tools/app-install.sh` copies `build/Driftglass.app` into `/Applications` (`--destination` names
another folder, `--source` another bundle, `--dry-run` only says what would happen). It builds
nothing and never uses `sudo`.

- It replaces **only a bundle with our identifier** (`local.driftglass.app`). Another application,
  a file, a symbolic link or a folder without an `Info.plist` at `<destination>/Driftglass.app` is
  refused and left as it is. So is a source whose signature does not verify, and a destination
  folder this user cannot write to (the message says so; an administrator account can write to
  `/Applications`).
- It refuses while the window application of the bundle that is to be replaced is running (found
  by the program file itself, not by its name).
- The copy is made under a temporary name in the destination folder (`ditto`), its signature is
  verified, and only then are the two swapped; the old bundle is removed after the new one is in
  place. If anything fails the old bundle stays, and a job that was unloaded is loaded again.
  A failure after the swap is said in a line that starts with `FAILED`, and a job that was loaded
  when the script started is loaded again before it ends, whatever went wrong.
- **The agent's job.** If launchd has `local.driftglass.agent` loaded, the job is unloaded before
  the swap (no running program is replaced under its feet; the wallpaper is gone for a moment),
  the agent path in the job description it was loaded from is set to the new bundle (also in the
  "start at login" copy), and the job is loaded again; the agent restores its wallpaper itself
  (measured: back 2 s after the reload). A job that pointed at another bundle is pointed at the
  installed one this way. The path is written with `plutil` into a draft of the description that
  replaces the description only when it is whole; no path is pasted into a command that parses
  it, so a destination with a quote in its name works (it did not before: PlistBuddy stopped at
  the quote and the job stayed unloaded without a word). `plutil -replace` on an array index
  inserts instead of replacing on macOS 26.5.2, so the first argument is removed and inserted. The description is written **without** the restart rule first; the new
  agent is then asked what it can do (`driftglassctl capabilities` of the new bundle), and only if
  it lists `restart-safe` is the rule written and the job loaded once more.
- A job that runs something that is not `driftglass-agent` is left alone, and the installation is
  refused; `--label` accepts only `local.driftglass.agent` and labels that start with it and a dot
  (for trying the script out with a throw-away job).

## 1.1.1 touch-ups (10–12 December): playlists as places, ticks, phone and deleted wallpapers

The owner's lists of 11 December, made against Wallpaper Engine's window on Windows. Still 1.1.1.

### Playlists are places (`LibraryFilter.Place`, `MainWindowController`, `AppModel+Playlists.swift`)

- The pop-up of «Установлено» (where the collections were) lists the places: «Главная» (the
  default: the wallpapers that are in no saved playlist), «Все обои», and every saved playlist with
  its number of wallpapers; below them «Новый плейлист…» and, for the playlist shown, «Включить «X»
  на мониторе», rename and delete. `LibraryFilter.place` is `.main`, `.all` or `.playlist(name)`;
  the library answers it with LibraryKit's `InstalledQuery.outsidePlaylists` and
  `InstalledQuery.playlist`. A rename moves the place with it once it is made; a playlist that is
  gone falls back to «Главная».
- The box at the top right of a tile ticks it (shown under the pointer or while ticked). The tile
  itself has no tool tip; its box and its marks keep theirs. A row over the playlist strip says «Отмечено: N» and offers «В плейлист ▾» (a new
  playlist, every other saved playlist, «Плейлист монитора»: the display's own playlist, which
  hides nothing), «Убрать из «X»» inside a playlist, and «Снять отметки». The ticks go once the
  action is made, and ticks of removed wallpapers go with them.
- A wallpaper can be in several playlists; one sent from a playlist to another stays in the first.
  The tile menu's «В плейлист ▸» toggles a wallpaper in a saved playlist (it replaced the
  collections there; their data stays in the library).
- Paths that need a wallpaper outside the grid's current list (apply, the unsubscribe question,
  «Плейлист монитора») read the library's whole list.

### Phone wallpapers, deleted wallpapers, marks

- Wallpapers made for a portrait (phone) display are shown nowhere: the Workshop is never asked for
  them (LibraryKit's `WorkshopQuery.sentExcludedTags`), «Установлено» does not list them (their
  files and records stay), and the author and collection views, «Рекомендации», «Мониторы»,
  «Заставка» and the application rules leave them out unless one is already in use. The filter
  columns have no Portrait boxes.
- A Workshop file whose author deleted it (stored result 9, `LibraryEntry.isGoneFromWorkshop`)
  carries a red mark on its tile (`icloud.slash.fill`) and a red line in the details; the copy here
  is kept. The favourite heart is violet, the trophy green.

### The window

- Tiles are square and fill the row; corners are nearly sharp (`Look.cornerRadius`, 4 pt). Every
  animated preview plays while the tab is shown and the window is seen.
- The row of filters: «Поиск», «Фильтры» (no numbers; tinted, with a filled picture, while a filter
  is in force; the counts are in its tip), the order and its direction, the places pop-up and the
  page line («Показано … страница …»). A new page starts at its top.
- The filter column shows the marks of «Показать только» left of their boxes.
- Every property row is the name on the left (up to two lines, the full name as its tip) and the
  control on the right, with Wallpaper Engine's small icons.
- The author's name in the details opens the author's files in the grid of «Мастерская».
- The vertical wheel scrolls «Рекомендации» over its horizontal rows.

### Steam's «ЗАКРЫТЬ» and «ЗАПУСТИТЬ» (`main.swift`, `AppDelegate.swift`)

- `--steam-close` (the launcher, when Steam ends the row) stops the wallpapers: a running window
  stops the agent and closes; with no window the new process stops the agent and ends. It leaves
  `<support>/steam-close.stopped` only when the agent was playing (LibraryKit's keeper tells Steam
  quitting from the button by it), ignores TERM, INT and HUP, and during the window's start waits
  for the window's own agent start first. A stop that fails is written to `launch.log`.
- Steam's «ЗАПУСТИТЬ» while the window runs arrives as a reopen; a fresh
  `<support>/steam-launch.request` (15 s, written by the launcher) makes it start stopped
  wallpapers. A Dock click does not.

## 1.1.1: the Steam row keeps itself (the window's part)

Contract: docs/02-architecture.md, "Increment 13 contract: 1.1.1, the Steam row keeps itself",
rules 3 and 4. LibraryKit's `driftglass-steamrow watch` (the keeper, launchd job
`local.driftglass.steamrow`) repairs the row; the window answers its word and manages its service.
`NOTES.md`, "1.1.1", says where this reads the contract and what is proven.

### `--steam-row-reset` (`main.swift`, `AppDelegate.swift`, `LaunchRequest`)

- The keeper starts `open -n -a <bundle> --args --steam-row-reset` when the row is installed but no
  longer patched while the client runs. A process that finds a running instance hands it over
  through the distributed notification (`steam-row-reset: "1"`, like `--show`), brings it forward and
  ends.
- A process started for it with no running instance (`AppDelegate.startPanelOnly`) shows **only the
  panel**: no main window, no agent start, no Steam watch (`model.lookAfterRestart` false). It ends when
  the panel closes, or 4 s after a restart that went well. His «ЗАПУСТИТЬ» (the reopen event) or a
  `--show` meanwhile makes it the application as usual.
- What happens is `<support>/steamrow-settings.json` → `onReset` (LibraryKit's `SteamRowSettings`):
  - `ask` (default): the panel;
  - `restart`: the restart at once with the panel's steps, unless `logs/content_log.txt` says an
    application runs or updates (`SteamContentLog.appsRunningOrUpdating(steamRoot:)`: the whole log up
    to 16 MiB, or the current client run of a larger one; any app, also Wallpaper Engine): then the
    panel asks and says what runs. A log that cannot be read also makes it ask, with the reason;
  - `nothing`: nothing (the keeper does not start the window then anyway).

### The panel (`RowResetPanel.swift`, `AppModel+RowKeeper.swift`)

- Text «Steam обновил данные Wallpaper Engine и убрал кнопку «ЗАПУСТИТЬ». Чтобы вернуть её, нужно
  перезапустить Steam.», buttons [Перезапустить Steam] [Не сейчас], check box «Больше не спрашивать:
  перезапускать Steam сразу» (ticked + «Перезапустить Steam» writes `onReset: restart`).
- A sheet on the main window when it is on the screen and carries no other sheet («Настройки», a
  question: AppKit would queue the panel unseen behind it), a panel of its own otherwise
  (`RowResetPresenter.place(panelOpen:windowOnScreen:otherSheet:)`); the model holds it
  (`AppModel.rowPanel`, `RowResetPanel`).
- Another `--steam-row-reset` while the panel is open is never dropped unseen
  (`AppModel.rowResetArrival`, a launch-log line each): a question is brought forward, the result of
  an earlier restart is replaced by a new question, and during a restart the event is not needed (the
  restart patches the newest change).
- The restart is the 1.0.0 flow (`runSteamRestart(withPanel: true)`, AppModel+Skeleton.swift) with
  its steps «Steam закрывается…», «Кнопка возвращена», «Steam запускается…» (waiting, active, done,
  failed): `steam://exit`; the wait for the client (`library.environment.steamIsRunning`); after 60 s
  «Закрыть Steam» (his click: `NSRunningApplication.terminate` of `com.valvesoftware.steam`,
  `AppModel.terminateSteam`) and «Отмена»; `patch` («already» counts: the keeper was first); `status`
  read back; Steam started through `NSWorkspace`; the result in the panel and the window's message.
  Every failure is said in Russian (helper missing, exit not opened, cancelled, the helper's result,
  status disagreeing or unreadable, Steam not started).
- **Once `steam://exit` was sent, Steam is started again when the client ends** (review of 1.1.1):
  - before the 60 s offer there is no «Отмена», and the panel's close button does nothing;
  - «Отмена» (offered only with «Закрыть Steam») stops offering and watches the client once more as
    long: a client that ends then gets the patch and Steam started again; one that outlasts that too
    ends the flow untouched, with «Steam получил просьбу закрыться, но так и не закрылся…»;
  - a request to end the application during any restart (Steam's own «ЗАКРЫТЬ» of Wallpaper Engine,
    which `steam://exit` causes through the launcher's `--quit-window`; ⌘Q; the window's close
    button; a signal) is held once (`AppModel.QuitAnswer.afterSteamRestart`): the window is hidden at
    once, the panel becomes a panel of its own, and the application ends when the restart has finished
    (with the panel: when the panel closes, by itself 4 s after a restart that went well). A second
    request goes through; his «ЗАПУСТИТЬ» (the reopen event) meanwhile withdraws the held quit.

### «Настройки → Общее»

- Section «Steam»: the row's lines as before, then the service's line from
  `driftglass-steamrow service status --json` («работает (процесс N)», «загружена, но сейчас не
  работает», «не запущена (её файлы есть)», «не установлена», or that only the installed application
  manages it).
- Section «Кнопка «ЗАПУСТИТЬ» в Steam»: «Возвращать кнопку «ЗАПУСТИТЬ» в Steam» (on: the file, then
  `service install --json`; off: the file, then `service remove --json`) and «Когда Steam убирает
  кнопку «ЗАПУСТИТЬ»» (Спросить / Перезапускать Steam сразу / Ничего не делать), written to the file at
  once. «Отмена» of «Настройки» puts both back.
- The file is written only through `SteamRowSettings.write(supportDirectory:)`
  (`{"keep":true,"onReset":"ask"}` with a trailing newline, atomically).

### The service (`SteamRowKeeperClient.swift`)

- `SteamRowServiceRunning` (`run(.install|.remove|.status) -> SteamRowServiceOutcome`), the real one
  `ProcessSteamRowService(path:extraArguments:runner:)`: `<helper> service <verb> --json` through a
  `CommandRunning` (40 s). `main.swift` makes it **only** for the installed bundle
  (`SteamRowCommand.isInstalledHelper`), the real support folder and the real Steam root; never in a
  self-test run. Tests and the self-test give scripted ones.
- At the start (not in a process of the panel alone): after the first Steam look,
  `.ensureSteamRowService` installs when the setting is on and the row is installed, else asks status.
- «Удалить…»: `UninstallTarget.rowService`; `service remove` goes first, a failure stops everything;
  the sheet's first line says so. The keeper's files of the support folder are the application's.

### Self-test and tests

```sh
# Only 1.1.1: the contract stand-in, a scripted row helper and service, Steam a stand-in, the fake
# Steam tree; no agent process, no launchd job, nothing on screen, no address opened.
DRIFTGLASS_SELFTEST_ONLY=v111 Packages/DriftglassApp/.build/debug/Driftglass --selftest "$PWD/content/reports/<a folder>"
```

`SelfTestOneOneOne.swift` (also inside the whole self-test after 1.1.0): the hand-off, the panel's
words, sheet or panel, «Не сейчас», the restart with «already» and the status read back, the check
box writing `restart`, «Перезапускать Steam сразу» with and without something running, «Закрыть
Steam» only on the click, «Ничего не делать», the review's steps (a panel of its own while another
sheet is on the window; no «Отмена» and no close before the offer; a quit held during the restart;
«Отмена» after the offer followed by the client's end, the patch, Steam started once, then the held
quit), «Общее» (lines, switch, choice, the file), the service at the start, «Удалить…» taking the
service first (a throw-away world with the launchd stand-in); five pictures. Unit tests: `Tests/DriftglassCoreTests/OneOneOneTests.swift`.

## 1.1.0: the window as Wallpaper Engine on Windows, one click, the fast Workshop

Contract: docs/02-architecture.md, "Increment 12 contract: 1.1.0, from the first sitting"; the UI,
Steam and Workshop research of v110 (its JSON in the task of this stage). `NOTES.md`, "1.1.0", says
where this reads the contract and what is proven.

### The look (Look.swift, TabBarView.swift, Winter.swift, MainWindowController+Look.swift)

- **Colours** (`Palette`): the accent is `NSColor.controlAccentColor` (never a hard-coded value);
  the winter colours are our own (#142636 → #0B151E, panel #102030 at 0.82, stroke #BFE0F5 at 0.16).
- **A symbol on every button.** `Look.decorate(view)` walks the window (and «Настройки») at every
  redraw: a push button gets the SF Symbol of its title (`Look.symbolForTitle`, then title prefixes,
  then words of the title, then `circle.dashed` as the last resort), a pull-down its face and items,
  a segmented control each segment. Check boxes, radio buttons, page numbers and value pop-ups are
  exempt; a symbol the code set itself stays. ☆ 👍 👎 🗑 × ✕ ▲ ▼ show the symbol alone with a tooltip.
  The heart is `heart` / `heart.fill` (pink); `Text.buttonHeart` lost its ♡/♥.
- **«Подписаться»** is an `AccentButton` (drawn by itself, so the blue shows in pictures made off
  screen); «Отписаться…» is blue too, «Отменить загрузку» is the same control drawn plain.
- **The tab bar** (`TabBarView`): «Установлено ▾», «Рекомендации», «Мастерская» with their symbols,
  the accent's 3 pt underline under the selected tab. The chevron of «Установлено», a right click or
  a press held 0.4 s opens «Настроить обои / Настроить заставку» (the current mode ticked); a click
  on the active «Установлено» in the screensaver mode goes back to the wallpapers. No hover menu.
  The segmented control `tabs` and the old «▾» pull-down stay as objects in no view (older self-test
  steps set them); the bar follows `tabs.selectedSegment`.
- **Side panels** («Фильтры» and the details, in «Установлено» and «Мастерская»): `PanelKey`
  `installed.left|right`, `workshop.left|right`, remembered in `window-state.json` → `window.panels`
  (missing key = default: only the filter column of «Установлено» starts hidden). The left ones by
  «Фильтры», the right ones by the `sidebar.right` button at the right end of the row above the grid;
  the main menu's new «Вид» (between «Правка» and «Обои») has «Скрыть/Показать фильтры» ⌃⌘S,
  «Скрыть/Показать подробности» ⌃⌘I (disabled on «Рекомендации») and «Тема ▸». Animated 0.2 s
  (none off screen and under «Уменьшение движения»); the grid's layout is computed again once.
- **Thin overlay scroll bars**: every scroll view of the window app is a `ThinScrollView`
  (`ThinScroller`: no slot, a 4 pt knob, 7 pt under the pointer; `scrollerStyle` always overlay,
  also after a mouse is attached; a rounded frame instead of the bezel).
- **Skins** (`window.skin`: `plain` «Обычная», `winter` «Зимняя», `seasonal` «Авто по сезону», the
  default; `WindowSkin.effective` is winter from 1 December to the end of February) and
  `window.winter.snowfall`. Settings → «Общее» begins with «Внешний вид» (Тема, Оформление окна —
  disabled under winter, «Зимняя тема всегда тёмная» — and «Падающий снег»); «Отмена» of «Настройки»
  puts them back. Re-evaluated at launch, when the window is shown, at `NSCalendarDayChanged`.
  Winter: dark appearance for the main and settings windows, a transparent title bar of the top
  colour, `WinterBackdropView` as the first subview of the content (gradient, a 140 pt frost band of
  9 to 14 six-fold crystals, fern frost in both top corners, rime at the bottom, all drawn once per
  size as 8-bit masks from seed 0x5EED), snow caps with icicles on the tabs and a thin cap on the
  side panels, panels filled #102030. The falling snow: at most 60 layers from 3 prerendered
  pictures (≤ 24 px), Core Animation at no more than 30 frames a second, no timer or drawing per
  frame here; held still (speed 0) while the window is not seen (occlusion, miniaturized, hidden,
  displays asleep), drawn still under reduced motion, in the energy-saving mode, with «Падающий
  снег» off and in the self-test.
- **A narrow window** (< 1240 pt, so also at the default 1200 pt): «Мониторы», «Настройки»,
  «Добавить…», «Обновить» keep only their symbols (checked at every drawing and resize).

### One click (AppModel+OneClick.swift)

`AppModel.steamUGC` is LibraryKit's `SteamUGCClient` for `Contents/Helpers/driftglass-steamugc`,
set by `main.swift` only in a bundle that carries the helper. «Подписаться»: the library starts
waiting as before (`pending-subscribe`), then the helper subscribes (with a preset's base when he
answered «Подписаться на оба?», which the window asks when the library has neither the base's
files nor its subscription); the message says it, no Steam page opens, and one `--follow` run of
the helper puts the client's state and share on the tile («Steam скачивает: 42 %»). A refusal
(Access Denied …) drops the wait and says why; a missing Steam, library or interface, an init
failure or a build that is not installed fall back to the Steam page of 1.0.0, with the reason.
«Отписаться…» (the grid, the details, and with the helper also «Отписаться…» of the installed
details) asks first, then the helper unsubscribes and the library waits for the client to drop the
id as after his click in Steam; a refusal changes nothing. The follow ends when the window closes;
one that ends before the client has the file leaves the state without a share.

Ids subscribed in one click are remembered (`window-state.json` → `workshop.oneclick.subscribed`)
until the library stops waiting for them: they are never «Ждут подписки в Steam» (list, Steam bar,
tile), and their «Отменить загрузку» unsubscribes in Steam through the helper first. «Подписаться»
after «Отписаться» (before the client dropped the file) asks Steam again through the helper.
«Подписаться на оба» is its own action, `.workshopSubscribePreset(preset:base:)`.

### The fast Workshop (AppModel+FastWorkshop.swift, the grid)

- The catalogue keeps pages and pictures on disk: `AppPaths.workshopCacheDirectory`
  (`<support>/cache/workshop`, LibraryKit's `WorkshopDiskCache` in its `v1` folder).
- A page the catalogue holds shows at once (`cachedBrowse`) and is asked again only when stale; a page
  held nowhere shows 30 placeholder tiles. A newer question cancels the older request.
- Filter boxes, «Все», «Ничего», the order: the query goes 300 ms after the last click.
- Thumbnails: the cells on screen at `.visible`, the rest of the page at `.prefetch`, the large preview
  of the details at `.interactive` (purpose `.preview`); a picture that cannot be decoded is forgotten.
- While the tab is on screen: after the page's thumbnails, the next page and its thumbnails are asked
  ahead (one page); a pointer resting 400 ms on a tile asks its item page ahead (one at a time, 20 a
  page view). Details held from before show at once; the author's count is asked at `.prefetch`.
- «Рекомендации» asks its first rows together.

### «Производительность»

With an agent that lists `pause-picture`, «Другое приложение развёрнуто» and «…в полный экран» offer
«Пауза изображения (звук продолжается)»; «Сбросить настройки» puts back covered «Продолжать работу»
and full screen «Пауза изображения». Without the capability the lists are those of 1.0.0.

### Self-test and tests

```sh
# Only 1.1.0: the contract stand-in, the Workshop in memory, a scripted helper, a recording opener;
# no agent process, no launchd job, no network, nothing on screen.
DRIFTGLASS_SELFTEST_ONLY=v110 Packages/DriftglassApp/.build/debug/Driftglass --selftest "$PWD/content/reports/<a folder>"
```

`SelfTestOneOneZero.swift` (also inside the whole self-test after round 3): the tab bar and its menu,
symbols on every visible button of the three tabs and of «Настройки», thin overlay scroll views,
«Внешний вид» and `pause-picture`, the panels (collapsed and back, remembered, «Вид»), five quick
clicks as one request, the next page held after the thumbnails, a resting pointer, the placeholder
tile, the real transport against a stand-in with the measured delays (cold page ≤ 1.5 s, every
thumbnail ≤ 4 s, warm ≤ 0.3 s), one-click subscribe with progress, «Подписаться на оба?», the
fallback without Steam, one-click unsubscribe, the accent's pixel in plain and winter, the snow cap
and the frost band by pixels, the snow's budget, the narrow header; eight pictures (both skins).
Every self-test run starts in the plain skin. Unit tests: `Tests/DriftglassCoreTests/OneOneZeroTests.swift`.

## Increment 11, round 3: the rest of one to one (1.0.0)

Contract: `docs/02-architecture.md`, "Round 3: the rest of one to one, then 1.0.0", the bullets of
the window, with the amendment of 2026-12-02 (the Steam client downloads; the window only shows and
imports). Written against LibraryKit's schema 9 (its README, "Schema 9 and round 3") and against the
agent's message shapes of round 3 as the agent colleague's working tree of 2026-12-02 has them
(`AgentCore/AppRules.swift`, `Hotkeys.swift`, `Profiles.swift`, `ControlProtocol.swift`,
`Screensaver.swift`, `ErrorCodes.swift`); a control exists only when the agent lists its capability
(`app-rules`, `hotkeys`, `profiles`, `screensaver-displays`, `image`, `web-user-files`,
`reset-web-storage`, `set-transition`; `RoundThreeCapability`). `--version` still prints
`Driftglass 1.0.0-r2`: the round value changes in all three packages at once (the bundle stage).
**A library this build opens is schema 9 and is refused by the builds of round 2 and before.**

```
[Обои не запущены: <причина>                                                       [Запустить]]
[Правило для приложения … сейчас активно и перекрывает ваши настройки обоев.]   (only while one holds)
[Установлено | Рекомендации | Мастерская] [▾] [Монитор N …] <count> [Мониторы] [Настройки] [Добавить…] [Обновить]
 «Установлено»:  [Настроить заставку: (Совпадает с обоями | Настраивается отдельно) <hint>   [Готово]]  (only in that mode)
 «Рекомендации»: [Все | Подписки] [+] [Обновить]
                 <row title> ☆ 👍 👎 🗑 <state, or «Заблокированных обоев: N (видны через «Больше»)»>  [Больше]
                 [tile][tile][tile] …  (scrolls sideways)                        | details of the selected tile
 «Мастерская»:   [✕ <banner of a related view>        Сортировка: <order ▾> [Загрузить все]]
                 … the grid … [Заблокированных обоев: N. Нажмите, чтобы увидеть их.]
[<the Steam client> [Перезапустить Steam]]   [Открыть обои ▾ (… Открыть фоновое изображение (без анимации))] [ОК] [Отмена]
```

### «Рекомендации» (`ExplorePanel`, `AppModel+Explore.swift`)

- A tab of its own between «Установлено» and «Мастерская», as in Wallpaper Engine. `--show workshop`
  (the agent's «Открыть Мастерскую») opens it; `--show explore` too; `--show browse` opens the grid
  of «Мастерская».
- The rows are LibraryKit's (`store.exploreRows`): «Последние одобренные обои», «Сейчас популярно»,
  «Лучшее за {год}», «Больше всего подписчиков», «Недавно обновлено», «Коллекции», one «Популярные
  обои в жанре X» per genre box that is on in his Workshop filter, then his own rows; liked rows
  first, disliked ones last and dimmed. Every row is one public browse query (Wallpaper and
  Everyone required) and 20 of its 30 files (`catalog.exploreRow`); the files of blocked authors are
  left out and counted on the row («Заблокированных обоев: N (видны через «Больше»)»: a label; «Больше»
  opens the row in «Мастерская», where the stub button shows them dimmed). A block takes the author's
  files out of every row at once; an unblock asks the rows that hid files again from the catalogue's
  ten-minute memory (a row read longer ago is asked again, one request), so his files and the count
  come back.
- **Only what he looks at is asked**: the first three rows when the tab opens
  (`AppModel.exploreInitialRows`), every other row when it comes into view (the scroll view's
  bounds; `.exploreLoadRow`), each once (the catalogue holds a page ten minutes); «Обновить» asks
  the rows that were asked again past that memory.
- ★ follows a row, 👍 / 👎 rate it (a second click takes the rating back), 🗑 removes a row of his
  own; «Все» / «Подписки» (followed rows and his own); «+» opens «Создать новый запрос»: «Ключевое
  слово» (with its orders), «Автор» (a public Steam id), «Коллекция» (an id or address). A refusal is
  said in Russian (`Text.exploreRefusal`). An author's or a collection's row learns its name from
  Steam (`setExploreCustomTitle`).
- «Больше» opens the row as a query of «Мастерская» under the banner «Смотрим: <row>»; an author's
  row opens his files, a collection's row the collection.
- A click on a tile selects it and shows the details of «Мастерская» on the right (one request for
  the item page, as in that tab); a collection of the row «Коллекции» opens as a grid. The details
  subscribe, unsubscribe, open in Steam, copy the link and carry the heart exactly as in «Мастерская»
  (the files of the rows are known to `workshopSubscribe` and the heart through `knownBrowseItems`).

### Related wallpapers and the block list (`AppModel+Related.swift`)

- The details of a Workshop file (both tabs) and the context menu of a tile have «Просмотр (N)
  пресетов» (a preset: of its base), «Просмотреть всё от {author} (N)» and «Заблок. {author}» /
  «Разблок. {author}»; a collection tile has «Открыть коллекцию». N of the presets is the item page's
  count, and after a look at the presets Steam's `total_count`; N of the author is the count of his
  public page (`catalog.author`, one request, read when the details of one of his files are shown,
  once an author per run; the page is then in the catalogue's memory for «Просмотреть всё»). «?»
  stands only until it answers, or when it fails (asked again at the next selection).
- A related view (`WorkshopTabState.related`: a row's «Больше», presets, an author's files, a
  collection) takes the place of the filter panel's query under a banner with a close cross
  («Смотрим все пресеты для …», «Смотрим все обои от …», «Смотрим коллекцию «…»»); paging works in it;
  an author's files have Wallpaper Engine's three orders («Недавно добавленные», «Лидеры рейтинга»,
  «Недавно обновлено»: the last two sorted by LibraryKit over at most 300 files, said under the grid);
  a collection has «Загрузить все»: every file the grid shows waits for his subscription (`subscribe`,
  as `requestSubscribeAll`; the files of blocked authors only while the stub shows them, the others
  are counted in the message) and the collection's page opens in his Steam client, where Steam's own
  «Подписаться на все» is his click (Steam's button subscribes every file, the message says so). The
  cross brings the filter panel's query back.
- The block list (`blocked_authors`): the files of a blocked author go behind the stub «Заблокированных
  обоев: N. Нажмите, чтобы увидеть их.» (`Text.blockedStub`; LibraryKit's `RelatedTexts.blockedStub`
  lacks the comma) under the grid; a click shows them after the others, dimmed,
  and «Скрыть заблокированные» hides them again. «Настройки → Ещё → Заблокированные авторы…» lists
  them with «Разблокировать».

### Updates and «Сверить подписки со Steam» (`AppModel+Updates.swift`)

- Every look at the client (the regular 20 s look and the buttons) brings LibraryKit's
  `updateMarks` (no network): the tile of «Установлено» carries «Обновление» (or «удалено из
  Мастерской, копия сохранена») first in its second line and what to do in its tooltip; the context
  menu has «Обновить» while the client holds the newer copy (`applyUpdate`).
- «Настройки → Общее → Обновления Мастерской»: «Обновлять автоматически» (default on; off holds the
  client's newer copy until «Обновить»: the window's own importer follows the switch too, not only
  LibraryKit's session), the moment of the last check, «Проверить обновления» (`checkUpdates`:
  the client, then the keyless details of the items it does not hold) and «Сверить подписки со
  Steam» (`checkSubscriptions`); what they found is said in one Russian line. Once a day the check
  runs by itself at a regular look (`dailyUpdateCheck`; at most once a run; it speaks only when it
  found something). Nothing is downloaded by the program.

### Application rules, hot keys, profiles (`AppModel+Automation.swift`, `RoundThreeDialogs.swift`)

- **«Правила для приложений…»** (Настройки → Ещё; only with `app-rules`): the list in its order with
  «Изменить», «Удалить», «Выше», «Ниже»; the form offers the applications that run now
  (`MainWindowController.workspaceApplications`: `NSWorkspace.shared.runningApplications`, the
  ordinary ones with a bundle identifier, each once, by name, this application left out; reading the
  list needs no permission; wired in `wireRoundThree`) and «Другое приложение (bundle
  identifier)…», the conditions, the actions Wallpaper Engine offers for each («Приостановить все»
  only with several displays), and for «Загрузить обои / плейлист / профиль» the wallpaper, saved
  playlist or profile. A new rule goes first. The library keeps the rules (`meta apprules`); the
  agent gets them as `set-app-rules` whenever they change and after each start of the agent: a
  wallpaper as `set` takes it (its saved values), a playlist and a profile by name when the agent
  reads the catalogue (else the playlist or profile itself). A rule whose target cannot be shown now
  (a wallpaper without files, a profile that is not complete, see below) is left out and named, also
  when it is the rule just added. The banner «Правило для приложения …
  сейчас активно и перекрывает ваши настройки обоев.» stands above the tabs while
  `state.activeAppRule` holds.
- **«Горячие клавиши…»** (only with `hotkeys`): «Воспроизведение», «Общее», «Окна» with «Задать» and
  «Убрать», and the keys given to wallpapers, playlists and profiles: a wallpaper from its tile's menu
  («Назначить горячую клавишу…»), a saved playlist or a profile from the dialog's «Назначить клавишу:
  Плейлисту… / Профилю…». «Задать» takes the next key pressed **in this dialog** (`HotkeyRecorderField`: the
  dialog's own first responder; no global monitor, no event tap, no permission); Esc cancels. The
  library keeps them (`meta hotkeys`; a combination given again is taken from its old action, as in
  Wallpaper Engine); the agent gets `set-hotkeys` with display ids for a display key; each row says
  whether the agent registered it («зарегистрирована»: the agent's probe proved registration, not a
  delivered press), and a test agent says it registers nothing.
- **Profiles**: «Сохранить профиль…», «Загрузить профиль ▾», «Удалить профиль ▾» under «Мониторы».
  Saving keeps the layout and per display what shows (a wallpaper, or the display's playlist) in the
  library (`saveProfile`); loading rewrites the displays' playlists (`loadProfile`) and, with the
  agent's `profiles`, sends one `profile load` carrying the resolved profile (displays by UUID),
  without it `set-layout` and per display `set` (with the saved preset) or `set-playlist`.
  **A profile is complete** when every wallpaper and playlist it names can be shown now. The agent
  replaces its whole saved state with a profile and leaves a display without an entry empty, so an
  incomplete profile is never handed to it: «Загрузить профиль» then goes display by display, a
  display whose part cannot be shown keeps what it shows, and the message names what is missing and
  how many displays were left as they were; it is not listed in `agent-catalog.json` (the tray), and a
  rule or a hot key that loads it is left out (and named) until it is saved again. `{"none": true}` is
  sent only for an entry that names nothing. A display of the profile that is not connected is sent
  under its UUID (the agent keeps it) and counted in the message («Мониторов профиля сейчас не
  подключено: N»). `agent-catalog.json` gains `profiles` for an agent that lists `profiles`: the
  tray's «Сохраненные профили ▸», the rules and the hot keys load them by name.

### The command line of the bundle's executable (`ControlCommand.swift`, `main.swift`)

```sh
Driftglass -control pause|play|stop|mute|unmute|nextWallpaper|closeWallpaper|getWallpaper [-monitor N | -location ID]
Driftglass -control openWallpaper -file <project.json | folder | file> [-preset <name>] [-monitor N | -location ID]
Driftglass -control openPlaylist -playlist <name> [-monitor N | -location ID]
Driftglass -control openProfile -profile <name>
Driftglass -control applyProperties -properties 'RAW~({"rate":0.5,"schemecolor":"1 0 0"})~END' [-monitor N | -location ID]
```

- `-monitor N`: 0 is the main display, then the others from left to right; `-location`: a display's
  UUID, its id, or Wallpaper Engine's `MonitorN`. The words are taken in any case.
- `play` is `play` (with `stop-play`, else `resume`); `stop` is Windows' stop (`stop-playback`);
  `closeWallpaper` is `stop` (the wallpaper leaves); `openWallpaper` of a wallpaper of the library
  carries what is saved for it (and `-preset`'s values), anything else is shown as it is;
  `openPlaylist` takes a saved playlist; `openProfile` loads a profile as the window does;
  `applyProperties` reads Wallpaper Engine's flat JSON (`LibraryService.readPreset`) and sends the
  wallpaper's properties as `set-properties` and the playback values as `set-options`, on the fly
  (nothing is saved); `getWallpaper` prints what the display shows.
- Exit codes: **0** done; **1** refused (the agent's or the window's reason on standard error);
  **2** the wallpapers do not run (nothing is started); **64** a usage error, found before the
  wallpapers are asked (also `-properties` that is not a JSON object with a value). `hideIcons` and
  `showIcons` answered 64 until 1.1.1; since then they send the agent's rule `hideIcons` (true or
  false) through `set-rules` and answer 0, 1 or 2 like the others; `-playInWindow`, `-width`, `-height`, `-x`, `-y`, `-activate`,
  `-borderless` answer 64 (play in a window is not in 1.0.0).
- The command opens no window, takes no instance lock, writes no launch log and starts no agent
  (`CommandLineJobs` refuses every launchd change).

### The first-run wizard, the screensaver grid, the small items

- **The wizard** (`WizardPanel`, four pages: welcome; «Качество» with Low/Medium/High/Ultra; «Запуск,
  звук и оформление» with «Запускать при входе в систему», «Реакция на звук», «Оформление окна»
  (Как в системе / Светлое / Тёмное); «Готово»), with «Назад», «Далее», «Готово», «Пропустить». It
  is shown only when `wizard.shown` is missing, which LibraryKit's step 9 writes for every library
  that existed before: a library this build made new. «Готово» carries the choices out (the quality
  buttons' rules, the login switch, the rule `audio`, the window's appearance) and writes
  `wizard.shown`; so does «Пропустить», changing nothing.
- **«Установлено ▾ → Настроить заставку»**: the grid chooses the screensaver. The switch reads
  «Настраивается отдельно» while the agent's screensaver shows a wallpaper of its own (the common
  source or a display's) or he chose that mode in the window (`window-state.json`
  `screensaver.separate`); without an agent only the latter is known. «Совпадает с обоями»:
  every display shows its own wallpaper (`source` `current`, the displays' own sources taken away);
  «Настраивается отдельно»: a click on a tile makes it the screensaver of the target display
  (`set-screensaver` `displays` `{uuid: item}` with `screensaver-displays` and several displays),
  else of every display (`source`). The tile the screensaver shows carries «заставка». «Готово» goes
  back to the wallpapers.
- **«Открыть фоновое изображение (без анимации)»** (only with `image`): a PNG, JPEG, HEIC or GIF is
  cloned into `<support>/pictures/` (it stays when the original moves) and shown on the target
  display as the agent's still-picture kind. The same picture opened again reuses its copy (same
  size and bytes); after a picture is shown, the copies no display and not the screensaver shows go
  (only in the layout `separate`, with no application rule holding and no snapshot held, where the
  agent's status names everything it keeps; a display that is not connected cannot be seen, so a
  copy only it named can go). The last copy stays until the next picture is opened. LibraryKit cannot import a picture, so it has no tile
  in «Установлено» (NOTES, deviations).
- **File and folder properties** of a web wallpaper (only with `web-user-files`): the row of a
  `file` or `directory` property offers «Выбрать…» (an open panel) and «Очистить»; the path is saved
  with the wallpaper's values and sent with `set-properties`; the agent serves it read-only.
- **«Сбросить»** of «Ваши пресеты» also empties a web wallpaper's own storage (`reset-web-storage`)
  and says so.
- **«Сбросить настройки»** (Настройки → Ещё, after a question): every rule the window shows back to
  Wallpaper Engine's default, «Реакция на звук» on, «Обновлять автоматически», «Открывать страницу
  в Steam при подписке» and «Выцветание» on; the message counts every value that changed, the
  window's own included. The library, playlists, profiles, rules for
  applications and hot keys stay.
- **«Выцветание»**: a wallpaper chosen in the window (a click, «Открыть фоновое изображение»)
  goes with `transition: fade, transitionSeconds: 1` to an agent that lists `set-transition`;
  «Настройки → Ещё → Выцветание при смене обоев» switches it (`window-state.json`
  `window.transition.fade`, default on).

### What the image's «Как установить.txt» should say now (for the bundle stage)

The amendment's Steam row replaces the non-Steam shortcut. Proposed text (the bundle colleague owns
`tools/package.sh`; `$NAMED` as there):

```
Wallpaper Engine (Driftglass $NAMED) — как установить и как удалить

Это личная программа для этого Mac. Не продукт авторов Wallpaper Engine.

УСТАНОВКА
Закройте окно Wallpaper Engine, если оно открыто (обои при этом продолжают работать).
Перетащите Driftglass.app на значок «Applications» в этом окне и согласитесь заменить. Из папки
проекта то же самое делает команда tools/app-install.sh: она сама выгрузит программу обоев,
заменит приложение и запустит её снова.

ПЕРВЫЙ ЗАПУСК
Откройте Wallpaper Engine из Steam (кнопка «ЗАПУСТИТЬ» у Wallpaper Engine в библиотеке) или из
«Программ». Окно само запускает программу обоев; macOS может показать уведомление, что
driftglass-agent работает в фоне. Обои остаются на рабочем столе и после закрытия окна.
На новой библиотеке откроется мастер первого запуска: качество, запуск при входе в систему,
реакция на звук, оформление окна. Всё это потом меняется в «Настройках».

STEAM
Wallpaper Engine запускается из своей купленной строки в библиотеке Steam: «▶ ЗАПУСТИТЬ»
открывает окно на вкладке «Установлено», «✕ ЗАКРЫТЬ» закрывает окно, обои продолжают работать.
Отдельный ярлык «Driftglass» в Steam больше не нужен: если он остался, удалите его в Steam.
Если Steam обновил запись Wallpaper Engine и кнопка «ЗАПУСТИТЬ» пропала, внизу окна появится
строка об этом с кнопкой «Перезапустить Steam»: программа закроет Steam, вернёт кнопку и
запустит Steam снова. Больше ничего в файлах Steam программа не меняет.
Обои из Мастерской скачивает сам Steam, как на Windows: «Подписаться» открывает страницу обоев в
Steam, нажмите там «Подписаться»; Steam скачает их, Wallpaper Engine сам добавит их в библиотеку и
покажет. Обновления Steam тоже скачивает сам; «Настройки → Общее → Обновлять автоматически»
решает, ставить ли их сразу. «Сверить подписки со Steam» сравнивает библиотеку со списком
подписок Steam.

ВКЛАДКИ
«Установлено» — ваши обои; «Рекомендации» — подборки из Мастерской (★ подписаться на ряд,
👍 / 👎, «+» — свой ряд по слову, автору или коллекции, «Больше» — весь ряд); «Мастерская» —
поиск, фильтры, страницы. «Установлено ▾ → Настроить заставку» выбирает обои для заставки.

РЕАКЦИЯ НА ЗВУК
Обои, которые двигаются под музыку, слушают звук, который играет на этом Mac. Для этого macOS
один раз спрашивает разрешение: «Конфиденциальность и безопасность» → «Запись экрана и
системного звука» → «Только запись системного звука» → Wallpaper Engine. В программе это
«Настройки → Общее → Реакция на звук»: там видно, слышит ли она звук, и есть кнопки «Запросить
разрешение» и «Открыть Системные настройки». Звук нужен только обоям: он не сохраняется и
никуда не отправляется.

ПРАВИЛА, ГОРЯЧИЕ КЛАВИШИ, ПРОФИЛИ
«Настройки → Ещё → Правила для приложений…»: что делать с обоями, когда запущена или выбрана
другая программа. «Горячие клавиши…»: пауза, звук, следующие обои и другие; работают без
особых разрешений. Профили (раскладка мониторов и обои на каждом) сохраняются и загружаются в
«Мониторах» и в меню обоев в строке меню.

КОМАНДНАЯ СТРОКА
/Applications/Driftglass.app/Contents/MacOS/Driftglass -control pause|play|stop|mute|unmute|
nextWallpaper|closeWallpaper|getWallpaper, а также openWallpaper -file <путь>, openPlaylist
-playlist <имя>, openProfile -profile <имя>, applyProperties -properties RAW~({…})~END; с
-monitor N (0 — главный монитор) или -location. Коды выхода: 0 — сделано, 1 — отказ (причина
выводится), 2 — обои не запущены, 64 — ошибка в команде.

КАК УДАЛИТЬ
«Настройки» → «О приложении» → «Удалить…» (или меню программы → «Удалить…»). Откроется список
того, что будет удалено, с размерами, и того, что останется. Библиотека обоев остаётся, если не
включить её отдельный переключатель. Пока идёт удаление, Steam должен быть закрыт: программа
уберёт свою кнопку «ЗАПУСТИТЬ» из записи Wallpaper Engine. Саму запись Wallpaper Engine в Steam
и её папку удаляет кнопка «Удалить» в Steam. Приложение переносится в Корзину (Корзина не
очищается). Не удаляйте программу простым перетаскиванием в Корзину: программа обоев и её
задание останутся.
```

### Self-test and tests of this round

```sh
# Only round 3: the contract stand-in with the capabilities of the round, the Workshop in memory,
# a recording opener; no agent process, no launchd job, no network, nothing on screen.
DRIFTGLASS_SELFTEST_ONLY=round-3 Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
```

`SelfTestRoundThree.swift` (the same steps run inside the whole self-test after those of round 2):
«Рекомендации» (the rows in view only, ★, 👍, «+», «Больше» and its banner), related wallpapers
(the details' buttons with the author's count from his page, presets, the block list with its stub
and its window), «Обновления» and «Сверить подписки» in «Настройки» against the fake Steam tree (the
installed row, a Workshop file the client holds and then holds a newer copy of with other files, a
new subscription: the check finds the update and the tile shows «Обновление», the subscription check
queues the new id, «Обновить» takes the copy; everything is removed again), «Правила для приложений»
with the window's own list of running applications (only their count is written) and the banner,
«Горячие клавиши» (a key recorded through the dialog's own method, no event; a profile's key through
«Назначить клавишу: Профилю…»), «Выцветание», profiles under «Мониторы», «Настроить заставку»,
«Открыть фоновое изображение», `-control`, «Сбросить настройки» (after a change, with the question
counted) and the wizard; eight pictures. The stand-in knows `set-app-rules`, `set-hotkeys`, `profile`,
`reset-web-storage`, the screensaver's `displays` and a picture file as `set` (`SelfTestAgent`,
`roundThreeCapabilities`, listed only for these steps). `Tests/DriftglassCoreTests/RoundThreeTests.swift`
holds the unit tests, `RoundThreeReviewTests.swift` those of the review's findings. `WorkshopStandIn`
also answers an author's public page (`/profiles/<id>/myworkshopfiles`) and can change a file
(`setFile`, a new `hcontent_file`). Older steps and tests that spelled what round 3 changed (two tabs, `--show
workshop` opening «Мастерская», the sections of «Общее», the places of `ShowPlace`) were changed to
the new state; `NOTES.md` lists them.

## Increment 11, round 2: the window and the settings as Wallpaper Engine (1.0.0-r2)

Contract: `docs/02-architecture.md`, "Round 2: the window and the settings as Wallpaper Engine",
the bullets of DriftglassApp, with the amendment of 2026-12-02 (no SteamCMD: «Общее» shows the state
of the Steam row). Words and order follow the PC report (`content/windows-pc/we-ux-2026-12-01/`).
Written against LibraryKit's schema 8 and against the contract's message shapes for the agent
(`playlist-modes`, `playback-rules`, `quality`, `stop-play`, `restore`, the new options,
`catalogue`); a control exists only when the agent lists its capability. `--version` prints
`Driftglass 1.0.0-r2`. **A library this build has opened is schema 8 and is refused by 0.10.0 and
by round 1 builds.**

```
[Обои не запущены: <причина>                                    [Запустить]]
[Установлено | Мастерская] [Монитор N · Выбрать монитор: <display ▾>] <count> [Мониторы] [Настройки] [Добавить…] [Обновить]
 [search] [Фильтры (N из M)] [order ▾] [▲] [collection ▾]                    Показано: n из N · страница p из P
 [filter column] [ grid of tiles                    ] [ details of the chosen wallpaper ]
                 [ « 1 2 … N »                      ]
 Плейлист — (N) [Загрузить ▾] [Сохранить] [Настроить] [Добавить обои] <mode> <note>            [Очистить]
 [thumbnail ×] [thumbnail ×] …
 progress, message
[<the Steam client> [Перезапустить Steam]]                 [Открыть обои ▾] [ОК] [Отмена]
```

### «Установлено»

- **The filter column** (`InstalledFilterColumn`, drawn from `AppModel.installedFilterPanel`): closed
  until «Фильтры» is pressed (as in Wallpaper Engine the open state is not kept). Groups in
  Wallpaper Engine's order: «Сбросить фильтры», «Показать только» (Одобренные, Избранные,
  Реагирует на звук, Настраиваемые), «Тип», «Обои / Пресет», «Возрастной рейтинг», «Разрешение»
  in its six parts with «Все» / «Ничего», «Источник» (Официальный, Мастерская, Мои обои), «Метки»
  with «Все» / «Ничего», and our own «Загруженные / Не загруженные» last. The button reads
  «Фильтры (N из M)» while anything is hidden (the search field and «Избранные» count into N).
- **The state** is Wallpaper Engine's own object, `browser.filterinfo.installed` of the library
  (`AppModel.installed`, `InstalledTabState`): stored one second after the last change
  (`saveInstalledFilterNow`), before the window closes and before a quit. «Показать только» is
  forgotten at every start, as in Wallpaper Engine; «Избранные» is a filter of the moment and is
  never stored. Filtering, orders and pages are LibraryKit's `installedListing`.
- **Six orders** («Имя», «Рейтинг», «Избранное», «Размер файла», «Дата подписки», «Последнее
  обновление») with the arrow ▲ / ▼. «Рейтинг» is disabled, with the reason as its tooltip, while
  no wallpaper has a score.
- **Pages** of 50, 100 or 200 (`browser.resultsperpage`) with the pager of «Мастерская» under the
  grid (`PagerRow`); **three tile sizes** (`browser.viewiconsize`). Both are chosen in «Вид ▸» of a
  tile's context menu.
- **The tile**: preview, title, the strip of marks at the top left (trophy for Approved, phone
  for a portrait wallpaper, heart for the favourite), and at the top right the check box of the
  playlist of the target display. «только для Windows» stays.
- **Older callers.** `AppModel.setFilter` still takes a `LibraryFilter`: its search text,
  «только избранные» and collection feed the new reading; a kind, a presence, a rating or
  another order (which no control of the window sets any more) is read the way it was read before
  round 2 (`usesLegacyFilter`). The pop-ups that set them are in no view; the older self-test
  steps still press them.

### The playlist strip

The strip (`PlaylistStripView`, `AppModel.stripView(selection:)`) belongs to the target display:
the library keeps one playlist per display (`PlaylistRef.display`, the display's UUID or
`id:<n>`). With one display, or «Все мониторы», it is the main display's; with several displays
and «Все мониторы» the request names the main display, so the playlist plays only where the
library keeps it.

- **Every change is sent at once** (`pushStrip` → `set-playlist` for that display). A new
  playlist starts with Windows' defaults: timer, 60 minutes, random, a fade of 1500 ms.
- **Buttons**: «Загрузить ▾» (the saved playlists; «Удалить ▸» deletes one after a question),
  «Сохранить» (two or more wallpapers; a saved playlist of the same name is overwritten),
  «Настроить», «Добавить обои» / «Удалить обои» for what is chosen in the grid, «Очистить» (at
  once, as in Wallpaper Engine). The context menu of a tile has «Добавить в плейлист» (an entry
  each, also for a wallpaper that is in it already) and «Удалить из плейлиста».
- **The check box of a tile** turns over by its own state (`stripCheckAction`, `.stripCheck`):
  ticked, the wallpaper goes in; unticked, it goes out. When the tile is part of the selection
  that new state is applied to every selected wallpaper (missing ones go in, or present ones go
  out); otherwise to the tile alone.
- **Thumbnails**: × removes the entry; a drag moves it (`NSCollectionView` drag and drop; the
  drop calls `move(entryID:to:)`, which the self-test calls too); a click plays the playlist from
  that entry. The menu: «Заменить подборкой», «Выбрать пресет ▸», «Удалить пресет», in «Время
  суток» «Задать конец отрезка…» / «Удалить границу», and «Сдвинуть влево / вправо».
- **«Настройка плейлиста»** (`StripSettingsPanel`, only «ОК»): «Сменить обои» (При входе в
  систему / По таймеру / Время суток / День недели / Никогда), «Часы», «Минуты», «Порядок»
  (Случайно / По порядку), «Отображать переход обоев», «Время перехода, мс», and the four
  switches. The modes and switches of `playlist-modes` are offered only to an agent that lists
  it. «День недели» with more than seven wallpapers asks before it keeps the first seven.
- **What the agent gets.** Every entry that has files and can be shown, under a key of its own,
  `<item key>#e<entry id>` (`PlaylistKey`), so that a wallpaper may be in the list twice and the
  status names the entry that shows. In «День недели» the entries are laid out over seven items,
  one per day, the way Wallpaper Engine shares the week (`PlaylistSettings.weekdaySpans`; keys
  `…@d<day>`). In «Время суток» an entry's marker travels as `dayEnd`. The captions under the
  thumbnails («Пн–Ср», «08:00–12:00») are laid out over the same entries that are sent
  (`playedStripIndices`); an entry that is left out (not downloaded, a program for Windows, over
  the limit) reads «пропускается», and its days or hours belong to the entries that play.
- **A click on a tile** whose wallpaper is in the display's playlist plays the playlist from that
  entry (`set-playlist` with `start`); any other wallpaper is shown on its own, and the strip says
  that the playlist goes on after a click on a thumbnail or any change.
- **Kept in step.** A wallpaper of the playlist whose saved settings change, and a wallpaper that
  arrives or goes, hand the playlist over again without a word (`stripsToResend`,
  `flushStripResends`). A sound changed in the agent's menu is taken into the library
  (`SoundFollow` reads the item key out of the entry's key). A playlist changed while no wallpapers
  run begins when they do.
- **The tab «Плейлисты» is gone.** The saved playlists are reached through «Загрузить» and
  «Сохранить». `PlaylistsPanel` stays in the code, in no view, for the older self-test steps
  that drive saved playlists through it.

### «Настройки» (⌘,)

Its own window (`AppSettingsWindowController`, `AppSettingsPanel`), drawn from
`AppModel.settingsWindowView`. Every change is carried out at once; «ОК» and the red button keep
it; «Отмена» (Escape) puts back the values the window opened with (`SettingsBaseline`: the rules,
the login switch, the Steam switch). The changes of the window run one after another
(`Action.queuesWithSettings`, `AppModel.settingsQueue`), so «Отмена» compares and restores only
after every change made before it has been answered, also a quality button whose `set-rules`
waits for a scene to load again.

- **«Производительность»**: «Воспроизведение» with Windows' labels («Другое приложение
  выбрано:», «…развёрнуто:», «…в полный экран:», «…проигрывает аудио:» only with `other-audio`,
  «Монитор в спящем режиме:», «Ноутбук от батареи:», our «Режим энергосбережения:»), each a list of
  «Продолжать работу / Заглушить / Пауза / Остановить (освободить память)» as the rule takes
  them; «Качество» with «Низкое / Среднее / Высокое / Ультра» (Wallpaper Engine's values, one
  `set-rules`) and its seven controls («Кадров/сек.:», «Полноэкранное сглаживание:»,
  «Пост-обработка:», «Разрешение текстуры:», «Тени:», «Объемные лучи:», «Отражения:») plus our
  «Масштаб сцен:».
- **«Общее»**: «Запускать при входе в систему», «Защита от сбоев:», «Вывод звука:», «Реакция на
  звук» with its state and the two buttons about the permission, «Громкость записи:», «Порог
  записи:», «Заставка» with «Настроить заставку…», the state of the Steam row with «Перезапустить
  Steam» and «Открывать страницу в Steam при подписке», and «Клики по рабочему столу:».
- **«О приложении»**: the version, what this program is, the licences, the state of the
  wallpapers with «Остановить обои», «Диагностика запуска», «Удалить…».
- A rule is one member of `set-rules` (`EngineSetting`, `AgentRules.more`); a control exists only
  for a rule whose capability the agent lists (`playback-rules`, `other-audio`, `quality`,
  `clicks`), and nothing is ever sent for one it does not list.

### «Мониторы», details, presets, dialogs

- **«Мониторы» is an overlay** of the window (`MonitorsOverlayView` with the panel of before in a
  scroll view): a click on a display makes it the target; the layout list; «Сменить обои» closes
  it; «Удалить обои» takes the wallpaper off at once (`stop`) and keeps the display's playlist in
  the library, to be played again at the next change of the strip or a click on a thumbnail; the display rows
  have pause, sound, the playlist steps and, with `stop-play`, «Стоп» / «Играть» (Windows' stop
  and play: the wallpaper stays chosen). A click beside the panel closes the overlay.
- **Details and properties** (`SettingsPanel`): the preview on top; «Звук» and «Громкость»
  inside «Свойства» (default 50; «Звук отключен в общих настройках» while «Вывод звука» is off);
  «Запись звука» for a wallpaper that declares `supportsaudioprocessing` (or reads the sound);
  «Выравнивание» with Windows' five labels (Заполнить / Заполнение / Центр / Растянуть /
  Свободный), «Позиция» for the first two, «Горизонтально», «Вертикально», «Увеличить» for
  «Свободный»; «Фильтр изображений» with Wallpaper Engine's 25 numbered entries first; a property
  of the type `group` folds the rows after it under a header that is closed until clicked; our own
  rows (network, frame limit, engine) in one closed group «Дополнительно (Mac)» at the end.
- **«Ваши пресеты»**: «Поделиться JSON'ом» opens «Поделиться пресетом» with Wallpaper Engine's
  flat JSON (`WEPresetJSON`), «Копировать» (Base64 of the text the field holds, checked first; a
  text that is Base64 already is copied as it is), «Вставить», «ОК» (a changed text is applied),
  «Отмена»; our own document of before is still read, also from «Загрузить». Why a text is not
  read, and why a value of it was skipped, is said in Russian (`Text.presetReadError`,
  `Text.presetSkipReason`). «Применить ко всем
  обоям» has a box per shared option with its value and the choice «Обновить все обои и значения
  по умолчанию» / «Обновить выбранные обои: (N)»; the ticked options are stored as the defaults for
  wallpapers without a choice of their own (`SettingsSubject.effectiveOptions`).
- **«Безопасный запуск»**: asked once per start of the agent when it reports `restoreSkipped`
  and takes `restore` (`AppModel.safeStart`); «ОК» sends `restore`, «Отмена» stays without
  wallpapers, the box «Защита от сбоев» switches the rule `safeMode`. «ОК» sends `restore` also
  when the agent refuses the change of the box, which is then said on its own; when `restore`
  never reached the agent, the question is asked again.
- **«Открыть обои ▾»** in the bottom bar with «Открыть оффлайн обои (анимированные)»: the chosen
  files or folders are imported into «Мои обои» and the first is shown on the target display.
- **`agent-catalog.json`** (capability `catalogue`): `<support>/agent-catalog.json`, 0600, written
  through a temporary file and a rename (`CatalogueFile`), `{playlists:[{name, playlist}],
  recent:[{title, kind:"wallpaper", payload}]}`: the saved playlists as `set-playlist` takes them
  and the twenty wallpapers shown last as `set` takes them. Written when it changed, at most 3 MiB.
  It is resolved again only when what it is made from changed (`LibraryService.catalogueStamp`,
  database reads only, plus the agent's capabilities and known options), not at every reload of
  the grid.

### Self-test and tests of this round

```sh
DRIFTGLASS_SELFTEST_ONLY=round-2 Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
```

58 steps and 14 pictures (`SelfTestRoundTwo.swift`) against the contract stand-in with the
capabilities of the round (`SelfTestAgent.roundTwoCapabilities`, listed only for these steps);
the same steps run inside the whole self-test after those of round 1. The stand-in knows the
rules of `playback-rules` and `quality`, `stop-playback`, `play`, `restore`, the modes and keys
of `playlist-modes`, and the five new options. `Tests/DriftglassCoreTests/RoundTwoTests.swift`
holds the unit tests (32 tests in 6 suites). Older steps and tests that spelled what round 2
changed (the tab count, the settings sheet, the sheet «Мониторы», the sections of «Сбросить», the
share and apply-to-all buttons, the names of the image filters) were changed to the new state;
`NOTES.md` lists them.

## Increment 11, round 1: Wallpaper Engine on this Mac (1.0.0-r1)

(The words of round 1 below describe that round. Round 2 changed: the tab «Плейлисты» is gone, «Настройки» is a
window with three tabs, «Мониторы» is an overlay, and the grid of «Установлено» is read through its filter column.)

Contract: `docs/02-architecture.md`, "Increment 11 contract", "DriftglassApp, stage A (skeleton)" and
"stage B (the Workshop)", with the "Amendment of 2026-12-02" (the real Steam row; the Steam client
downloads; no SteamCMD in the program). A round build is never installed; `--version` prints
`Driftglass 1.0.0-r1` (`appVersion` "1.0.0" for `tools/build-app.sh`, `appRound` "r1").

### The name

`Text.appName` is «Wallpaper Engine» and every literal of the string table goes through it (the
window title, the menus «О программе Wallpaper Engine», «Скрыть…», «Завершить…», the sheets, the
messages). Everyday texts no longer say «агент»: they say «обои» («Обои не запущены», «когда обои
запущены») or «программа обоев»; a refusal reads «… Подробности: <the agent's words>». Still
technical on purpose: the launch log, the sheet «Удалить…» (it names `agent.lock`,
`driftglassctl quit`, the launchd job) and the launchd diagnostics. «О программе» is the standard
panel with the name, the version and the credits «Личная программа для этого Mac. Не продукт авторов
Wallpaper Engine.» Unchanged: the executable `Driftglass`, the identifiers, the support folder.

### The window (stage A)

```
[Обои не запущены: <причина>                                   [Запустить]]   only while they do not run
[Установлено | Мастерская | Плейлисты] [Монитор N · Выбрать монитор: <display ▾>] <count>  [Мониторы] [Настройки] [Добавить…] [Обновить]
 the tab
 progress, message
[<the Steam client> [Перезапустить Steam]]                              [ОК] [Отмена]
```

- **No agent block.** The application starts the wallpapers itself (`model.start(startAgent: true)`).
  A failure is one banner, `AppModel.engineBanner`: «Обои не запущены: <причина>» with «Запустить»
  (`startAgentButton`). The reason is the launchd error, the last line of the job's log, or
  «программа обоев не отвечает». What the block used to hold is in «Настройки» (the state line,
  «Остановить обои», «Запускать при входе в систему», «Правила…», «Заставка») and in «Мониторы»
  (the display rows: what each display shows, pause, sound, the playlist steps; `hostDisplays`).
- **Tabs** «Установлено», «Мастерская» and, until round 2, «Плейлисты» (`MainWindowController.Pane`).
  «Получение обоев» is a sheet under «Файл» (`showContent`, `ContentSheetController`) with the
  console path of before, the line about the Steam folders and «Импортировать из Steam».
- **The target display.** `AppModel.targetDisplay`: with one display nil (every display, as
  before); with several the display he chose last (`windowState.lastSelectedMonitor`, the UUID, or
  `id:<n>`, or `all`), else the main one. The header «Монитор N · Выбрать монитор:»
  (`AppModel.targetHeaderWords`) and the pop-up of displays show only with several displays; a
  click on a display in «Мониторы» chooses it too (`.setTargetDisplay`). The choice is kept where
  Wallpaper Engine keeps it: `browser.lastselectedmonitor` in the library's `meta` table
  (LibraryKit's `browserValue` / `setBrowserValue`; `AppModel.loadTargetDisplay` reads it at the
  start). `<support>/window-state.json` (`WindowState`) holds only
  `workshop.opensteampageonsubscribe`; a display that a build of round 1 wrote there is moved into
  the library once.
- **A click on an installed tile** selects it and shows it on the target at once
  (`AppModel.tileClicked`). While a `set` is under way only the tile clicked last is sent next; a
  wallpaper that shows there already is not set again. A tile without files, and a program for
  Windows, are only selected. **A double click**: installed → shown, then the window closes;
  a Workshop file without files → «Подписаться». A double click is a click and then the second
  one: `AppModel.activateTile` waits for the `set` the first click sent (`settleClicks`) and sends
  nothing a second time (also not after a `set` that just failed for that wallpaper). **Keys**:
  the arrows move the selection and show what it lands on; Delete asks and unsubscribes (one
  subscribed wallpaper) or removes; ⌘A, ⌘-click and ⇧-click are the collection view's own. No
  synthetic event is used anywhere: the self-test calls `LibraryGridController.click(itemID:)`
  and `moveSelection(by:)`, which is what the event handlers call.
- **«ОК» / «Отмена».** `AppModel.takeSnapshot()` says "the window is open" and sends
  `{"request":"snapshot","action":"take"}`, only to an agent that lists `snapshot` (again after
  «Запустить»). When the wallpapers do not answer yet at that moment, the first status that
  answers takes it (`takeSnapshotIfDue` in `refresh`), unless this window has already changed what
  a display shows (`changedSinceOpen`: a snapshot taken then would hold the changed state).
  «Отмена» drops a click that still waits, waits for the `set` under way, then sends `restore`
  and closes: the agent carries requests out in the order they arrive, so a `set` sent after the
  restore would win. «ОК», the red button and `--quit-window` let the tile clicked last be sent
  and answered first, then send `drop` and close (`finishAndClose`, `acceptChanges`); a plain Quit
  is held once for the same reason (`applicationShouldTerminate`). «Отмена» has no key (Escape
  is what a hand presses to leave a search box; the button puts back every wallpaper of the
  session without a question). `AppModel.cancelBlocked` says why «Отмена» can only close: no
  wallpapers running, no capability, the agent started anew (`no-snapshot`), the wallpapers
  answered only after something was chosen here, or they have not answered yet. Closing ends the
  application as before; the agent and the wallpapers stay.
- **Sound (rule 8 of the contract).** A wallpaper without a saved choice plays at volume 50, as
  on Windows: `AppModel.soundDefault` is `SoundDefault.wallpaperEngine` (on, 0.5). The agent's own
  default stays silent at full volume, so the window names both in every `set`, playlist item and
  screensaver wallpaper (`ApplyPlan`: `muted` false, `options.volume` 0.5 for an agent with
  `options`), shows them in the panel («Звук» on, «Громкость» 50 %), and puts the loudness back
  to 0.5 where «Сбросить» would otherwise leave the agent's 1.0 (a default the window names is
  not a choice to reset: `setExplicitly`). Saved choices are kept. `SoundDefault.silent` is the
  default of increments 3 to 10; the self-test (`main.swift`) and the fixtures of the older unit
  tests use it, because a self-test run shows wallpapers through the real agent and must never be
  heard on this Mac. Rule 8 itself is tested against the in-memory agents (`SoundDefaultTests`,
  one step of the round-1 self-test).
- **The context menu** of a tile: «Подписаться» / «Отписаться…», «Добавить в избранное» /
  «Удалить из избранного», «Открыть в Мастерской» (his Steam client), «Открыть в Finder», the
  collections and (until round 2) the playlists, «Импортировать из папки Steam», «Удалить…»
  («Удалить копию…» for a wallpaper marked «отписано в Steam»). «Применить на…» and «Скопировать
  команду» are gone. «Применить» is no longer in the window: `applyButton` stays as a control in no
  view, which the older self-test steps press (it runs the same `.apply`).
- **`--show installed|workshop|screensaver|monitors|settings`** (`LaunchRequest`): a first start
  opens there; a second start hands the place to the running instance through the existing
  distributed notification (`userInfo` `show`), which comes forward and shows it. **`--quit-window`**
  (Steam's «ЗАКРЫТЬ», sent by the row's launcher): the running instance stores the filter state,
  lets the snapshot go and ends (`AppDelegate.quitWindow`), the wallpapers keep playing; the caller
  does not bring the window forward; without a running instance nothing is started (exit 0). The
  reopen event (Steam's «ЗАПУСТИТЬ» for a running application) brings the window to «Установлено».
- **«Настройки»** (⌘, , the button, `--show settings`; `SettingsSheetPanel`): «Общее» with the
  start at login, the state of the wallpapers' program, the row («Настройки → Общее» of the
  amendment: `AppModel.steamRowLines` from `state.steamRow` and the last look at the client),
  «Перезапустить Steam» and «Открывать страницу в Steam при подписке»; «О приложении» with the
  version, what this program is, the licences, «Диагностика запуска» and «Удалить…». The full
  settings window of Wallpaper Engine is round 2.

### The Steam client (the amendment)

The program downloads nothing. Every look at the Steam folders (`LibraryService.steamLook`, the
20 s timer and the buttons) first reads the client's own files through LibraryKit's
`ClientWorkshop` and brings `subscriptions` and `downloads` in line (`syncClient`), then imports
with the service's one importer, then syncs again when something was taken: the order of
`ClientWorkshopSession.pass`, composed here so that the regular look and the buttons share one
importer and the old status line keeps its numbers. The result is `SteamLook.client`
(`ClientLook`: `ClientWorkshopState`, the active jobs, the arrivals, what Steam dropped).

- **The status bar** (`SteamBar.make`, bottom left): a restart under way; «Steam на этом Mac не
  найден»; «Запись Wallpaper Engine в Steam не установлена»; «Кнопка «ЗАПУСТИТЬ» в Steam
  выключена: Steam обновил запись Wallpaper Engine» with «Перезапустить Steam» (the agent's
  `state.steamRow` says installed and not patched, and the helper is there); «Steam не запущен»;
  «Steam скачивает N»; «Импорт: N»; «Ждут подписки в Steam: N»; «Steam: подписок N».
- **«Перезапустить Steam»** (`.restartSteam`), on his click: `steam://exit` through the window's
  opener, wait until `environment.steamIsRunning` says no (at most 60 s, else nothing is touched),
  `driftglass-steamrow patch --json --support-dir <support>` (`ProcessSteamRowHelper`, the helper
  in `Contents/Helpers`), then Steam is started through `NSWorkspace` (bundle identifier
  `com.valvesoftware.steam`, not activated) whatever the helper said. Without the helper (a
  development build) nothing is asked of Steam. The application writes nothing into a Steam folder.
- **The addresses** the window may hand to the system: `SteamClientAddresses.isAllowed`, which
  is LibraryKit's one list (`SteamAddresses.isAllowedForClient`: its four addresses,
  `steam://exit`, and `steam://openurl/https://steamcommunity.com/<path>?…appid=431960…` for the
  four paths of rule 5).
- **No copy goes under a wallpaper that plays.** The look tells the service which wallpapers a
  display shows (`AppModel.keysOnDisplays`, also a `set` under way and a click that waits).
  `LibraryService.clientSync` shows a `pending-unsubscribe` row of such a wallpaper to
  LibraryKit's `syncClient` as `subscribed` for the length of the call, so that Steam dropping the
  id only marks it and leaves the files; the id comes back in `ClientLook.heldOnDisplay`, and the
  model clears the display and removes the copy (`removeHeldCopies`). A display the agent does not
  clear keeps the copy, marked «отписано в Steam», and that is said. LibraryKit believes a
  dropped id only at a second look at least ten seconds later (ten minutes for an emptied list).
- **Tiles of «Установлено»** carry `LibraryEntry.subscriptionState` and `clientNote` («ждёт
  подписки в Steam», «ждёт Steam», «Steam скачивает», «Импорт», «нет доступа в Steam», «отписано
  в Steam»), shown in the second line of the tile and in its tooltip.
- **«Удалить…»** (`Uninstaller.perform`): the helper's `status` is asked before anything goes, and
  while a launch entry or launcher of ours is there and Steam runs the removal stops with «Steam
  запущен … закройте Steam и нажмите «Удалить…» ещё раз. Ничего не удалено.» After the agent has
  gone the helper's `unpatch` runs (`unpatched`, `already`, `not-installed` are fine;
  `steam-running` stops; anything else is said and the removal goes on; `unpatched` with a detail
  means the helper had neither its record nor a backup and left `common/oslist` as it was, which
  the report says instead of «как у Valve»). The folder's `steam-backup`
  (also `steam-backup-<day>`), `steamcmd` (the sheet says that his cached SteamCMD login goes with
  it) and `window-state.json` are the application's and go with the folder. The installed row, its
  folder and its manifest stay; the sheet says that Steam's own «Удалить» removes them.

### The tab «Мастерская» (stage B)

A native grid (`WorkshopGridPanel`) over `AppModel.workshop` (`WorkshopTabState`). What it shows
comes from LibraryKit's `WorkshopCatalog` (`LibraryService.catalog`, one for the application):
Steam's public pages, signed out, one request per page of tiles he looks at, one per file he
selects, one per picture.

- **Top row**: the search box (40 characters, the field's own ×; the query goes 650 ms after the
  last key, from page 1; typing switches the order to «Лидеры рейтинга» and an emptied box brings
  the order of before back, which is also the one that is stored); «Точная фраза» while the text
  has a space; «Фильтры» (it shows and hides the panel and reads «Фильтры (Отфильтровано)»); the
  order pop-up (`WorkshopSort.menu`; the six orders only Steam serves are disabled, «… — только в
  Steam»); «Найдено: N · страница P из M».
- **Left**: «Сбросить фильтры», «Показать только», «Тип» (without the box of Windows programs,
  which are never asked for), «Обои / Пресет», «Возрастной рейтинг», «Разрешение» in its six parts
  with «Все» / «Ничего» each, «Метки» with «Все» / «Ничего» (`WorkshopFilterPanel`). A change is a
  query at once and is stored one second after the last change (`browser.filterinfo.workshop`),
  and before the window closes. The first box of 12+ or 18+ asks for a birth date
  (`AgeQuestion`); only `browser.agegateconfirmed` is stored, and until it is, those two boxes
  show off whatever the stored state says (the query leaves the ratings out then). «Все» and
  «Ничего» of «Метки» both leave «Неопределенный жанр» off, as Wallpaper Engine does in this tab;
  its own box switches it. A page button pressed while a typed search still waits asks nothing.
- **Centre**: tiles with the small picture and the title; a trophy for Approved, a heart for our
  favourite, a disk for installed (`MarksView`); a turning ring and the state while the library
  waits; the reason across the tile in red when Steam refuses the file. Only what he looks at is
  fetched: a thumbnail belongs to the cell that asked for it and its request is cancelled when
  that cell shows another tile, the requests of a page he left are cancelled when another page
  shows, and a picture that failed is asked again on the next page and by «Обновить» / ⌘R, which
  in this tab ask the page of Steam again (`PictureRequests` in DriftglassCore,
  `WorkshopPictureStore`).
- **Bottom**: the pager (`WorkshopPager`: current ±4, first, last, «…» asks for a number); under
  the grid the parameters Steam ignored and, on the last page of a query with more than 1000
  pages, «Steam показывает не больше 1000 страниц одного запроса».
- **Right** (`WorkshopDetailsPanel`): the picture (the tile's at once, the full one when it
  arrives), title, author by name, type and size, the tags as pills (`TagPillsView`), stars and the number of ratings,
  subscribers, dates, the state, the description, the wallpaper a preset needs. «Подписаться» /
  «Отменить загрузку» / «Отписаться…», «Комментировать» and «Оценить в Steam…» (the file's page in
  his Steam client), «Скопировать ссылку», the heart (ours). Above them «Ждут подписки в Steam»
  with «Открыть в Steam» and «Отменить» per file.
- **«Подписаться»** (`.workshopSubscribe`): what the tile says is kept (`saveWorkshop`), the
  library starts waiting (`requestSubscribe`, with the target display for one file), and for one
  file the page opens in his Steam client (`steam://url/CommunityFilePage/<id>`) unless «Открывать
  страницу в Steam при подписке» is off. After «Отписаться» and a change of mind (Steam has not
  dropped the file yet) the subscription simply stays and no page opens. Several files are all queued and listed under «Ждут
  подписки в Steam»; no page opens by itself. The tile then follows the client, and a file that is
  still the selected tile when it arrives is shown (`followClient`).
- **«Отписаться…»**: one question (`unsubscribeQuestion`: the presets of the library that build on
  it, that our copy goes, that a removed file cannot be downloaded again); then the displays that
  show it are cleared (`takeOffDisplays`, shared with «Удалить копию…»), it leaves the playlists
  (a display that plays one gets it again), the subscription becomes `pending-unsubscribe` and
  the page opens. The copy goes when the client drops the file, or at once when no row is
  installed; never while a display still shows the wallpaper (the agent refused or did not
  answer): the copy stays then and the message says so.
- **The heart** is ours. A file without a record gets one through the wanted list `browser`; the
  library remembers which records only a heart made (`browser.heartrecords`), and a heart that is
  taken back takes such a record and its list entry away again when nothing else holds it.
- **Empty and failure states**: «По вашему запросу обоев не найдено»; «Серверы Мастерской Steam
  недоступны» with «Перезагрузка»; «Steam изменил формат страницы Мастерской» with «Показать
  страницы Steam здесь», which shows the web view of increment 4 (`WorkshopPanel`) in the tab,
  with its bar button turned into «Подписаться» (`subscribeMode`) and «Вернуться к сетке».

### Self-test and tests of this round

```sh
# Only round 1: the contract stand-in with `snapshot` and `steam-row`, a Workshop in memory
# (WorkshopStandIn), a Steam client that exists only as files of the fake Steam tree, a scripted
# row helper, a recording opener. No agent process, no launchd job, no network, nothing on screen.
DRIFTGLASS_SELFTEST_ONLY=round-1 Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
```

56 steps and 15 pictures (`SelfTestRoundOne.swift`); the same steps run inside the whole
self-test, after the stand-in steps of increment 7. The library of a self-test run has a clock the
script can move on (`SelfTestWorld.clock`), for the second look that believes a dropped
subscription. `Tests/DriftglassCoreTests/ReviewElevenTests.swift` holds one regression test per
fixed finding of the round's review (22 tests in 6 suites: clicks and closing, unsubscribing under
a display, the sound default, picture requests, wording, the small ones).
`Tests/DriftglassCoreTests/RoundOneTests.swift` holds the unit tests (the command line, the addresses, the row and the snapshot in the agent's
state, the status bar, the pager, the age, the filter panel, the window's state file, the name, the
skeleton against the fake agent, the client against a fake Steam tree, the grid against
`WorkshopStandIn`, the removal with the row helper).

## Increment 9: «Перенести с Windows…», the plan in batches (0.9.0)

The window side of the increment 9 contract (`docs/02-architecture.md`). LibraryKit does the work
(`windowsScan`, `windowsImport`, `ConsoleCalibration`, `checkConsoleBatch`, `downloadProgress`,
`SteamAddresses`); the app shows it, asks for it only on the owner's clicks, and puts it into Russian.

### «Перенести с Windows…»

Where: the button at the top of «Получение обоев» and Файл → «Перенести с Windows…». An open panel
takes several folders and files; what is chosen opens the sheet «Перенести с Windows»
(`WindowsSheet.swift`, model in `AppModel+Windows.swift`, values in `WindowsTransfer.swift`).

| Part of the sheet | What it is |
|---|---|
| Выбрано | the chosen paths (home folder masked) |
| Что переносить | one switch per recognised part (`WindowsPart.parts`): Wallpaper Engine's folder, a folder of Workshop items, a single item folder, the Workshop manifest, a `config.json` outside Wallpaper Engine's folder. Every switch change scans again what is left on, so what is shown is what «Перенести» does |
| Sections of the scan | item folders (Workshop, own, stock) with sizes, plans and how many the library holds; the base installation; the subscriptions of the acf; `config.json` (user, version); playlists (items, after the transfer, waiting for download, left out, mode); settings and presets; what was selected per monitor (with "nothing is applied on its own"); space (free, floor 6 GiB, copies, what does not fit); every note of LibraryKit with a Russian reason per code (`Text.windowsNoteReason`; a wallpaper lying where the walk does not look for items and a playlist cut at 5000 items have words of their own) and LibraryKit's English text as a grey detail. Warnings (does not fit, failed, cancelled, unreadable, not parsed, too large) come first; the first 40 notes get a line each, the rest one line per reason with the count and every name in its detail. A note about a library key, `<key>:<preset>` or `<key>.<property>` names the wallpaper's title |
| Перенести / Остановить | the transfer on the library queue with progress in the sheet and in the window's progress row (`WindowsTransferProgress`, drawn in the order it was reported); «Остановить» raises a `CancelFlag` the transfer asks between items. A quit is held while it copies (`beginFileWork`) |
| The result | copied (titles, sizes), the base, the list «подписки с Windows», playlists, settings and presets, «Пропущено и почему»; then the metadata of the new wanted ids is fetched (as after any wanted list) |
| Поставить, как было на Windows | only after a transfer that brought a selection, only on the click: `WindowsSelectionPlan` decides for the displays this Mac has (main display first, then left to right): one display gets the recommended monitor; several get Monitor N on display N with layout `separate`, or one wallpaper with `clone`/`span` when Windows used layout 2/1 (layout only with the capability `layout`); a monitor's playlist when the agent has `playlist` and the library playlist has wallpapers here, else its wallpaper when it is here. What has no display or is not here is named. Success is judged by what the agent then reports on the displays |

### The download plan in batches

«Скопировать пачку» copies one line: the next wanted wallpapers of the plan that fit, without those the
Steam log shows as requested, downloading or downloaded in the last 24 hours, as many as the calibration
allows (`ConsoleCalibration.commandsPerLine`: 3 while unknown; for «Консоль Steam принимает пачки» 50,
or the line limit LibraryKit found when a longer line ran only its first commands; 1 for «Консоль Steam
берёт по одной команде»), joined by `; `. A line of two or more commands is remembered (`pendingBatch`);
the regular look (every 20 s, `steamWatch`) and `.checkConsoleBatch` read `workshop_log.txt` through
`checkConsoleBatch` until it decides or 30 minutes pass. The regular look does this only after a look
at the Steam folders that ran: a tick that finds another look waiting (behind a transfer or an import
on the library queue) ends at once and queues nothing. The message after a decision is made from the
check (`Text.batchFound`): how many of the line's commands arrived (all, only the first k, only the
first, or none of two trial lines within 10 minutes, with «Сбросить» named for lines never pasted) and
how long the next lines are. The state is one line under the button, in plain words, with the line
length and the time it was found; «Сбросить» forgets it. Numbers agree in Russian (`Text.plural`). The
old «Скопировать команды» (one command per line) stays.

### The plan per item

«Ход загрузки по обоям»: counts and one line per wallpaper the log speaks of in the last 24 hours
(failures first, with the log's result text; then downloading, requested, downloaded and waiting for
the import watcher, in the library). Read with every reload of the wanted lists and every regular look.

### «Подписки в Steam», «Избранное в Steam»

Two buttons in the wanted-lists section. Each asks the system to open exactly
`SteamAddresses.subscriptionsPage` / `.favouritesPage` (checked with `SteamAddresses.isAllowed`) through
the same `openAddress` the console button uses. The text says to save the list as a collection that is
visible to all or by link and to paste its address into the collection field.

### Self-test

```sh
# Only increment 9: a synthetic Windows copy written into the run-time directory, the contract
# stand-in as the agent; no agent process, no launchd job, nothing on the screen.
DRIFTGLASS_SELFTEST_ONLY=increment-9 Packages/DriftglassApp/.build/debug/Driftglass --selftest "$PWD/content/reports/<a folder>"
```

The same steps run in the whole self-test after the restart flow (`SelfTestWindows.swift`): the scan
copies nothing, the switches, the transfer, «Поставить, как было на Windows» (the stand-in gets the
monitor's playlist), a second transfer adds nothing, «Остановить» (the transfer held at its free-space
reading), the trial batch answered by the fake Steam log, the per-item lines, «Сбросить», and the two
Steam pages (recorded, never opened).

## Increment 8: «Удалить Driftglass…» and the disk image (0.8.0)

Contract: "Increment 8 contract: packaging", sections "A disk image", "Removing it" and "Versions",
in `docs/02-architecture.md`. Where the window reads the contract in a way of its own: `NOTES.md`.

### «Удалить Driftglass…»

An entry of the application menu (between «Диагностика запуска» and «Скрыть Driftglass») opens a
sheet that is measured anew every time it opens (`UninstallSurvey.make`, off the main thread):

- **Будет удалено:** the agent and its launchd job (unloaded), the job's files (`launchd/` of the
  support folder, with its size), the "start at login" copy under `~/Library/LaunchAgents` when it
  exists, the run-time files of the support folder with the total size and one grey line per kind
  (sockets and locks, logs, the agent's state, caches, what scene scripts keep, the audio ring and
  the helper's files, the scene hosts put into `hosts/` for the agent), the web storage when the agent's index lists stores
  (a count: the stores lie where WebKit keeps them, outside the support folder, and the agent's own
  `driftglass-agent --remove-web-data` removes them), and the application with its size, moved to
  the Trash, which is never emptied.
- **«Удалить и библиотеку …» (size)**: a switch of its own, off every time the sheet opens. Off,
  the library is the first line of what stays; on, it is the last line of what goes, and the support
  folder goes with it.
- **Останется:** the library while its switch is off; every entry of the support folder whose name
  neither the application nor the agent gives (named, and the folder stays with it); every file of
  Steam, the permission «Только запись системного звука» in System Settings (removed there by the
  owner), the non-Steam shortcut in Steam; and, when they exist, the files macOS and WebKit keep for
  Driftglass outside the support folder, each with its size (`~/Library/Preferences/local.driftglass.app.plist`,
  `Saved Application State`, `Caches/local.driftglass.app`, `Caches/Driftglass`, `HTTPStorages`,
  `WebKit/local.driftglass.app`, `WebKit/Driftglass`, `WebKit/driftglass-agent`, from which the agent
  removes only the stores of this folder's index). The lists scroll when they are taller than the
  screen allows; «Отмена» and «Удалить…» stay in view.
- **Two steps:** «Удалить…», then a question that names what will be deleted
  (`UninstallSurvey.confirmationParts`). Only its «Удалить» starts the removal; the application quits
  at the end. A step that fails stops everything after it, the application stays open and the sheet
  says what was done and what stopped it, so it can be tried again.

The order (`Uninstaller.perform` in `Sources/DriftglassCore/Uninstall.swift`): refusals first, each
before anything is changed and each shown in the sheet with «Удалить…» disabled: a support folder
fewer than four levels below the root (`/a/b/c/d` is four; `~/Library/Application Support/Driftglass`
five), the home folder or a folder above it, a folder directly inside the home folder or directly
inside `~/Library` (Documents, Desktop, Downloads, Application Support, Caches…); a support folder that
is a symbolic link (moved to another disk, for example: the removal never follows links, so it says
so and changes nothing) or not a folder; a folder moved with `DRIFTGLASS_RUNTIME_DIR` that shows no
trace of an agent (none of `launchd/`, `agent.lock`, `agent.sock`, `agent-state.json`, `agent-runs.json`);
a path of `AppPaths` that does not lie directly inside the support folder; a bundle that is not a
real folder `*.app` whose Info.plist names `local.driftglass.app`; a bundle that cannot go to the
Trash from where it runs (on a read-only volume, such as the mounted image «Driftglass 0.8.0», or
translocated by macOS: the sheet says that the copy in /Applications is a separate application).
Then: the agent's status (the audio helper's process id); `AgentJobManager.removeJob` (the same job
manager the window uses: `bootout` and the wait until launchd no longer knows the job, then the
login copy, the description and the facts file; nothing is loaded again); an agent that still
answers on the socket (started by hand) is asked to `quit`, and if it does not within 10 s nothing
more is done; the audio helper is waited for (10 s); no process may hold `agent.lock` any more
(the agent's single-instance `flock`, tried with `LOCK_NB`, waited for 10 s: an agent that holds it
but does not answer stops the removal too); the agent's remover of web storage (`<agent>
--remove-web-data --runtime-dir <support folder>`, with the agent program of the job, run with a
time limit of 180 s): its status must be 0, it must not have been ended at the time limit, and its
last line `<removed> of <recorded> web data store(s) removed` must have equal numbers (the agent also
ends with 0 when another agent holds the lock, and when SIGTERM arrives early); anything else stops
before any file goes, so the index of the stores is not lost; the lock is looked at once more; the
support folder is read again and the entries whose names Driftglass gives are removed
(`SupportFolder.remove`); entries it does not know stay; the folder itself goes when nothing is
left in it; then the bundle goes to the Trash (`NSWorkspace.recycle`). While the application
removes its own folder no action and no regular look writes into it (`AppModel.frozenForRemoval`),
the launch log is not written from the moment the removal starts (it lives there), and every
request to quit (the menu, closing the window, a signal, a logout) is held until the removal has
ended (`AppModel.answerQuit` → `.afterRemoval`); then the application quits.

**Paths.** Every path comes from the application's own objects: `AppPaths` (which since this
increment also names the agent's files: `agentLock`, `agentLog`, `agentState`, `agentRuns`,
`cacheDirectory`, `webStoreIndex`, `storageDirectory`, `audioDirectory`, `sceneHostsDirectory`; with
a moved folder also `loginAgentsDirectory`, which then lies inside it), the job manager
(`loginFile`, `descriptionFile`, `factsFile`, `agentProgram`) and the bundle the program runs from
(`Bundle.main`; a program that does not run from a `.app` moves nothing to the Trash and the sheet
says so). The support folder is opened with `O_NOFOLLOW`, its entries are read and removed through
`openat`/`fstatat`/`unlinkat` relative to it: a symbolic link is unlinked itself and never followed,
a folder is opened with `O_NOFOLLOW | O_DIRECTORY` and checked to be the one that was looked at, a
mount point inside it (another volume) is refused, and a name is always one plain component.

**Tested only against throw-away worlds.** `main.swift` gives a self-test run no target of its own;
the self-test and the unit tests build their own: a support folder, a "start at login" folder, a
launchd label `local.driftglass.agent.dev-<hash>-ua` / `-ub` (never the real one), a copy of a test
bundle and a Trash folder, all inside the run's throw-away directory, next to a neighbour folder
and links that point out of the support folder, which must be the same afterwards; world A also
holds a file Driftglass never makes, which must stay with its content.

- Unit tests (`IncrementEightTests.swift`, 28 tests, and `IncrementEightReviewTests.swift`, 14 tests for
  the review's findings: the folders of the home folder and of `~/Library`, entries that are not
  Driftglass's, a moved folder without a trace of the agent, an agent holding the lock, removers
  that answer 0 without removing everything or are ended at the time limit, a support folder that
  is a link, a bundle on a read-only volume or translocated, the files outside the folder, a quit
  during the removal): the removal by descriptors (nested folders,
  links not followed, names that are not one component, a support folder that is a link), the
  refusals (root, home, above home, a foreign bundle, a link named `.app`), the categories of the
  entries, `removeJob` (unloaded, the three files, nothing loaded again, a link in place of the copy
  removed itself), the whole removal with the fake launchd (the order: the job is gone before the
  remover runs, the folder is empty but the library before the Trash; nothing outside touched), with
  the library, a failing remover, stores without an agent program, an agent started by hand that
  quits or does not, the audio helper waited for, a Trash that refuses, no bundle; the survey and
  the lines of the sheet; the model (frozen after its own folder went, unfrozen after a failure, no
  target).
- Self-test (`SelfTestUninstall.swift`, `DRIFTGLASS_SELFTEST_ONLY=uninstall` for these steps alone):
  two worlds, one with the library switch off and one with it on, through the real sheet, the real
  question (declined first: nothing happens; then accepted) and the real removal code; the launchd
  of these worlds is a stand-in in memory, the agent's remover of web storage is recorded (the real
  one would also take away the empty folders WebKit keeps for every `driftglass-agent` process, which
  lie outside the world and are shared with the owner's agent) and the Trash is a folder of the
  world. In the whole self-test of the bundle the first world gets **a real launchd job** of its own
  label that runs the bundled agent (hidden windows, its run-time directory in the world): its
  unloading, the end of the agent and the removal of the files the agent really wrote are checked
  there. Pictures `uninstall-NN-….png`.

### The disk image (`tools/package.sh`)

```sh
tools/package.sh                                   # build/Driftglass.app -> build/Driftglass-<version>.dmg
tools/package.sh --source <bundle> --output <folder>
```

It checks the arguments before it waits for the build lock (a missing value or an unknown argument:
usage and status 64), then the bundle (a real folder, `local.driftglass.app`, a plain version,
`codesign --verify --deep --strict`, and only files of the kinds `tools/build-app.sh` puts in:
programs and other files without an extension, `*.plist`, `*.icns`, `*.txt`, `*.md`, `*.json` other
than `project.json` and `scene.json`, and licence texts under `Contents/Resources/Licenses`; a picture,
a page, a video, a sound or a package refuses it), puts a copy of it (`ditto`), a link to
`/Applications` and «Как установить.txt» into a folder of its own under `$TMPDIR`, makes a UDZO image
with the volume name «Driftglass <version>», signs it with the local identity when
`tools/signing-identity.sh print` finds it (identifier `Driftglass-<version>`, no timestamp; unsigned
with a WARNING line otherwise), and checks it: `hdiutil verify`, the image's signature, attached
read-only with `-nobrowse` at a mount point of its own under `$TMPDIR` (exactly the three entries,
the link pointing at `/Applications`, the application's signature verified in it and its cdhash the
source's), detached. Only then is the image moved into place. The image counts as attached from
the moment `hdiutil attach` is called (a signal that arrives while it runs is handled after it
returns), and the clean-up also asks `hdiutil info`; the unfinished file is removed only once
nothing is attached at the mount point. `DRIFTGLASS_PACKAGE_TEST_FAULT=term-during-attach` sends the
script SIGTERM while `hdiutil attach` runs, for checking exactly that. It signs, so it runs under the build
lock (it starts itself again through `tools/with-build-lock.sh`). «Как установить.txt» is written
by the script itself (the text is in it): installing, the first start, adding it to Steam, «Реакция
на звук» and the switch in System Settings, «Заставка» and «Мониторы», how to remove it.

Versions: the app (`Support.swift`), the agent and `driftglassctl` (their `main.swift`) are 0.8.0; the
bundle and the audio helper take the app's, the image is named after the bundle's.

## Increment 7: «Мониторы» and «Заставка» (0.7.0)

Contract: "Increment 7 contract: the screensaver and the displays", section "Window app", in
`docs/02-architecture.md`. The agent side (capabilities `layout` and `screensaver`) was written by a
colleague against the same text at the same time; the window is proven against the contract
stand-in of the self-test (`SelfTestAgent`, extended for both) and the fake agent of the unit
tests (`IncrementSevenTests.swift`; the review's findings in `ReviewSevenTests.swift`). After the
agent was finished the window was brought in line with what it built (its status fields beyond the
contract, its order of `blockedBy`, its note about web pages; `frame` is AppKit's, y upward, as the
agent confirmed). The bundle's self-test also looks at what the bundled agent
reports (`SelfTest.incrementSevenBundled`, read only: it changes nothing in that agent).

**Where.** Two buttons of the top row of the window (the window has no `NSToolbar`; the top row
next to «Правила…» is where the Windows version's toolbar buttons are): «Мониторы» and «Заставка».
The menu «Обои» has «Мониторы…» and «Заставка…». Both open a sheet on the main window
(`MonitorsSheet.swift`, `ScreensaverSheet.swift`); the self-test builds them without showing them.
A sheet is drawn again with every change of the model while it is open (`isOpen`), so its state
follows the 2 s look at the agent.

**«Мониторы»** (`MonitorsPanel`, `MonitorsView`):
- The arrangement drawn to scale (`ArrangementView`, `DisplayArrangement.place`): one rectangle per
  display from `state.displays[].frame`, with its number, name and resolution (`pixels`, else the
  points), a bar along the top edge and «основной» for the main display. The frames are read in
  AppKit's global points (origin at the lower-left corner of the main display, y upward: what
  `NSScreen.frame` gives and the agent places its windows with), so a display above has `y` = the
  main display's height and one to the left a negative `x`. The whole arrangement is scaled into
  the drawing with 18 points free on every side and centred. An agent that reports no frames gets
  its displays drawn in a row in its order, each in its size, with the note «Агент этой версии не
  сообщает, как расположены мониторы…». The drawing is as tall as the arrangement's proportions
  need at the sheet's width, from 170 to 300 points (`DisplayArrangement.drawingHeight`), so
  displays stacked above each other get more room than a row. A rectangle shows its name and
  resolution when it is at least 55×53 points; with two or more displays a legend under the drawing
  names every number («1 — Встроенный дисплей · 2 — …», `MonitorsView.legend`). Both sheets are
  sized to their content each time it changes (`fit()`), not to a fixed size.
- A click on a rectangle chooses that display (`ArrangementView.click(at:)`, which `mouseDown`
  calls); until then the main display is chosen. Below: «Выбран: …», its pixels, points, main and
  built-in, and what it shows now.
- «Обои или плейлист:» a pop-up with the library's playlists (only for an agent that lists
  `playlist`) and every wallpaper that is here and can play (`AppModel.wallpaperChoices`: read with
  a filter of its own, so the grid's search does not narrow it; never a program for Windows). It
  starts on what the chosen display shows (`AppModel.currentChoice(display:)`). «Применить» sends
  `set` (`.apply(itemID:display:)`) or `set-playlist` (`.assignPlaylist(_:display:)`) for that
  display. In `clone` and `span` a line under it says that the choice is for every display.
- «Расположение»: three radio buttons «Отдельно для каждого монитора», «Одинаково на всех»,
  «Растянуть на все мониторы», each with its note (the one of `span` says that web pages are not
  stretched); a click sends `set-layout`, and the buttons show the `state.layout` the agent reports.
  With exactly one display: «Подключён один монитор. Расположение имеет значение, когда мониторов
  два или больше…» (with none reported, only «Агент не сообщил ни об одном дисплее.»). Without the capability `layout` the three are absent and «Агент этой версии не умеет
  показывать одни обои на всех мониторах…» stands in their place; `.setLayout` then sends nothing.
  Without an agent: «Мониторы и их обои видны, когда агент запущен.»

**«Заставка»** (`ScreensaverPanel`, `ScreensaverView`), every control from `state.screensaver`:
- «Включать заставку» → `{"enabled":…}`; «Через» N «мин без действий» (a field and a stepper) →
  `{"idleMinutes":N}`; a value outside 1 to 120 (or not a whole number) is refused in words and not
  sent. What is typed into the field is sent when its editing ends in any way: Return (which
  «Готово» takes as its key equivalent before the field sees it), a click on «Готово» or another
  control, closing the sheet (`ScreensaverPanel.commitEditing`, called by `closeScreensaver`); the
  same text is sent once (`ScreensaverView.minutesToSend`), and a sheet opened again drops an
  editing left behind so that the field shows the agent's value; «Что показывать:» «Текущие обои» → `"source":"current"`, or a wallpaper of the library →
  `"source":{path, muted, properties, allowNetwork, options, engine}` built as `set` builds it
  (`ApplyPlan`: the owner's sound, property values, network permission, options and engine, as far
  as the agent takes them); a program for Windows is neither offered nor sent (refused in words), a
  wallpaper whose files are not here neither. A source the agent reports that the library does not
  hold is shown as ««<folder>» (нет в библиотеке)». «Не включать, пока воспроизводится видео» →
  `{"respectMedia":…}`. Every change sends only its own name.
- The state in words (`Text.screensaverState`): «Заставка выключена.», «Заставка включится через
  7 мин 30 с.», «Заставка показывается.», «Не включится: идёт видео / экран заблокирован / дисплей
  спит / показывается заставка macOS / … / на мониторах нет обоев…» (orange), and «Без действий:
  2 мин 30 с.» from `idleSeconds`. Where one word of the agent stands for two things the window
  looks further: `battery` (the agent says it for both power rules) names the rule the displays'
  pause reasons show (`battery`: «Mac работает от аккумулятора…», `low-power`: «включён режим
  энергосбережения…», neither known: «правило питания ставит обои на паузу (работа от аккумулятора
  или режим энергосбережения)»); `no-wallpaper` with a chosen wallpaper says that its files are gone,
  not «Текущие обои». Beyond the contract the agent reports `waitsForInput` (after an end that was
  not input: «Заставка включена и ждёт: она появится после следующего движения мыши…») and
  `mediaHeldBy` («идёт видео (дисплею не даёт уснуть: caffeinate)»); an agent that lists the
  capability without saying whether it is on gets «Агент не сообщил, включена ли заставка.».
- «Показать сейчас» → `{"request":"screensaver","action":"start"}`; disabled with its reason while
  it shows, and while `blockedBy` is one the agent refuses a start for (`locked`, `display-asleep`,
  `system-screen-saver`, `no-wallpaper`: «Сейчас заставку не показать: …»). A refusal that comes
  anyway (`screensaver-blocked`, the agent's new code) is said in Russian.
- Without the capability `screensaver` every control is absent and «Агент этой версии не
  показывает заставку.» stands there; nothing is sent.

Also: the pause reason `screensaver` reads «показывается заставка»; the code `screensaver-blocked`
has its Russian meaning; the agent's note about web pages in `span` (`renderer.notes`, "web pages are
not stretched …") is shown in Russian in the panel (`Text.agentNoteInRussian`); `set-layout` and `screensaver` wait as long as `set` (720 s),
`set-screensaver` 60 s. Version 0.7.0 (`Support.swift`, read by `tools/build-app.sh`).

**The stand-in of increment 7** (`SelfTestAgent`): `setArrangement` gives it any number of
displays (the first is the display of before, id 77; every other one keeps its own wallpaper and
playlist; `uuid`, `frame`, `pixels`, `main`, `builtin` are reported), `set-layout` (in `clone` and
`span` every display reports the first one's wallpaper; back in `separate` each its own again; a
page in `span` gets the note of the contract), and a screensaver that is a state only: its
settings checked as the agent checks them, `startsIn` and `blockedBy` in the agent's order from
`setIdle`, `setMediaPlaying` (with `mediaHeldBy`), `setPowerHolds` (`battery`/`low-power` in the
displays' pause reasons, `blockedBy` `battery`), `setScreensaverBlock`, `start` refused with
`screensaver-blocked` while locked, asleep, under macOS's screen saver or with nothing to show
(also an item whose folder is gone), `waitsForInput` after a `stop`, `endScreensaverByInput`. Both
capabilities can be withheld (`setCapability`).

**Self-test steps** (`SelfTest.incrementSevenFlows`, also part of the whole self-test after the
steps of increment 6; `DRIFTGLASS_SELFTEST_ONLY=increment-7` runs them alone without an agent or a
launchd job): the buttons and the menu entries; «Мониторы» with one display (drawn, chosen, the
current wallpaper preselected, the note), then four fake arrangements, each checked to scale where
the frames put them and pictured: two side by side, one above, one to the left with negative
coordinates, three of different sizes with one upright; a click on a rectangle, a wallpaper and a
playlist for one display, the pop-up following the chosen display, the main window with three
display rows, the three layouts, an agent without `layout`; «Заставка» with every control, the
state as the stand-in's idle time, a video (with the program named), each power rule and a lock
change it, «Показать сейчас» disabled while locked (and the agent's refusal in Russian), then
shown, the end by input, an agent without `screensaver`, and «Через» typed through the field
editor and ended by Return (handed to the sheet window's own `performKeyEquivalent`, nothing
posted to the system) and by a click on «Готово», each sending the typed minutes once. 43 steps,
14 pictures (`seven-…`). The look at the real library adds both sheets with the real wallpapers (19 offered,
the program for Windows not; pictures `real-NN-monitors`, `real-NN-screensaver`).

## Increment 6: the panel of the Windows version, sound, presets (0.6.0)

The owner's three pictures of Wallpaper Engine 2.8.42 on Windows (2026-11-28) are the reference.
Contract: "Increment 6 contract" in `docs/02-architecture.md`, sections "Window app" and "Bundle".
The agent side of this increment was written by a colleague against the same text; the window
follows what that agent actually does (its option names, its rate range 0.1 to 4, the shape of
`state.audio`, the code `audio-unavailable`, the `optionSupport` of a web page). What the window
sends and reads is proven with the fake agent of the unit tests and the stand-in of the self-test
(`SelfTestAgent`, whose table for web pages is the real `WebRenderer`'s since the review), and the
bundle's self-test runs the real agent of this round.

**The panel** (`SettingsPanel`), top to bottom: title, state, «♪ Реагирует на звук» for a wallpaper
that reads the sound (the agent's `wallpaper.readsAudio` while it shows; for a scene that does not
show, the library's scan of its files), the Workshop details (below), then
- «Свойства» (its «Сбросить» puts back the wallpaper's own properties and the options of this
  heading, `OptionName.propertySection`): «Цветовая схема» (the property `schemecolor`, taken out
  of the list and put at the head; only its swatch is shown, as on Windows), «Скорость
  воспроизведения» (10 to 200 %, shown as a percentage; a scene's engine may narrow it, and an agent
  of before increment 6 takes 25 % and more), «Выравнивание», «Цвет полей» (only with bars, as
  before), «Отразить», «Фильтр изображений» («Нет» and the colour tables of the library's base
  files), «Сила фильтра» while a table is chosen, «Параллакс мыши» for a scene that offers it,
  «Показать настройки цвета» with «Яркость», «Контраст», «Насыщенность», «Оттенок» (0 to 100, 50
  changes nothing) while it is on; the notes about these options (what is not offered, what starts
  the wallpaper over, why a control is disabled); then the wallpaper's own properties;
- «Звук и воспроизведение» (its «Сбросить» puts back «Громкость» and «Ограничение кадров» alone,
  `OptionName.playbackSection`): the sound, «Громкость», the network switch of a page, «Ограничение
  кадров», the engine of a scene with its status (and why it cannot be chosen, when it cannot);
- «Пресеты Мастерской», «Ваши пресеты» (below).

**Every control follows `optionSupport` and is absent where it would do nothing**
(`PlaybackView.Row.present`): an option the renderer reports as `none` (one line names them: «Для
таких обоев (веб-страница) не предлагаются: …»), an option of increment 6 the agent does not know,
parallax for a scene that does not offer it, the filter without colour tables, «Сила фильтра»
without a table, the four sliders while the colours are off. Such a row keeps `enabled` false and
its reason in the model. **Which agent knows the eight new names** (`AgentSnapshot.knows`): the
contract extends `options` without a capability of its own, so a name counts as known when a
wallpaper the agent shows reports it in `options` or `optionSupport`, and, while nothing shows that
could tell, when the agent lists `audio`, the capability of the same contract. A name the agent
does not know is never sent: `ApplyPlan.optionValues(for:)` (every `set`, every playlist item)
leaves it out, `setOption` refuses it with «Агент этой версии не знает параметра …», and the reset
with `null` names only the known ones. **The fallback on `audio` can be wrong** for an agent that
lists `audio` without the eight (none was released; the first stage of this round's agent was
one): a `set` or `set-playlist` it refuses with `bad-request` "unknown option" is sent once more
with the six names of increment 4 alone (`AppModel.refusedUnknownOption`), the wallpaper shows,
and the message says «Агент этой версии не знает параметров Wallpaper Engine …: обои показаны без
них.». **The rate**: an agent that does not take the eight (`AgentSnapshot.takesEngineOptions`)
takes 0.25 to 4 (`OptionValues.legacyRateRange`, 0.5.0 and earlier); a saved rate below that is
sent as 0.25 to it, the slider starts at 25 %, and `setOption` refuses a lower rate with words. An
agent of increment 4 or 5 therefore gets nothing it would refuse.

**The colour tables** (`ColourTables`): the `.tex` files directly in
`<library>/base/assets/materials/lut` whose stem the agent takes (1 to 64 of `[A-Za-z0-9._-]`),
read when a wallpaper is chosen, sorted by name, at most 256; no list in the code. The readable
name is Wallpaper Engine's rule as the authors of the WallpaperMachine engine measured it: a
leading `lutx<digits>_` dropped, underscores as spaces, the first letter capitalised
(`lutx32_daisy` → «Daisy»). The 28 tables of the real base files are listed by the real-library
look. A saved table that is no longer there is shown as «… (нет в базовых файлах)».

**Parallax** (`SceneTraits`): offered only for a scene whose own description has
`general.cameraparallax` on and `general.cameraparallaxmouseinfluence` not 0 (a plain value, a
string, or an object carrying `value`), read with WEKit from the loose scene file or from
`scene.pkg`. None of the seventeen real scenes does (eight declare it off, nine not at all).

**Sound** («Правила»): a section «Реакция на звук» under the other rules: the switch of the rule
`audio` (`set-rules`, capability `audio`), the state in words (`Text.audioState`: «слушаю»,
«слушаю (тестовый сигнал)», «ждёт разрешения», «нет разрешения», «выключено», «никакие обои сейчас
не слушают», and for the rarer states «нет источника звука», «запускается», «не удалось: …»), one
line of detail (source, permission, format, displays, rebuilds, last error), «Запросить
разрешение» (sends `{"request":"audio-permission"}` on that click only; the reply's `permission`,
or the status in it, is said in words; the button is disabled while a request is out, up to the
agent's 300 s, and while the permission is denied, when macOS would ask nothing: its tooltip then
points to the other button), and, while the permission is denied, «Открыть Системные
настройки», which opens `x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture`
on that click only. That anchor is the one the Privacy & Security extension of System Settings of
macOS 26.5.2 lists for «Allow applications to record your system audio» (its
`PrivacySecurity.searchTerms`; the extension's legacy identifier is
`com.apple.preference.security` and it allows the `x-apple.systempreferences` scheme): read from
the files, never opened by a test or by us. No AppleScript.

**The live level** of a display row: an `NSLevelIndicator` shown only while `state.audio.capturing`
is true and the display asks for sound (`demand`, or its wallpaper reads sound). A timer of 0.25 s
(`MainWindowController.levelInterval`) asks for a status and redraws only the levels
(`AppModel.refreshAudioLevel`, `onAudioLevel`); it exists only while a level is shown and is
stopped at once when capture ends (`renderLevels`).

**Presets** («Ваши пресеты»; LibraryKit schema 6, `presets`): «Загрузить» is a menu: the saved
presets of this wallpaper, «Из файла…» (an open panel; at most 256 KiB are read), «Из буфера
обмена», and «Удалить пресет» (asks first). «Сохранить…» asks for a name (one of the same name,
case ignored, is replaced) and keeps every settable property with the value in force and the
options saved for the wallpaper. Loading replaces the wallpaper's saved properties and options
(sound, network and engine stay) and shows it again where it shows on its own; a display that
plays a playlist gets the playlist again. **Values the wallpaper does not declare or does not take
are skipped and named** («Пропущены значения, которых эти обои не объявляют или не принимают: …»);
for a wallpaper whose `project.json` cannot be read, the list the agent reports while it shows
decides, and without that no property value is loaded (named, as a warning; the options are);
a document made for another wallpaper says so. The clipboard text is cut at the first whole
character past 256 KiB (`PresetDocument.bounded`), so a long text reads as too large, never as
«это не текст JSON». «Поделиться JSON’ом» puts the versioned document of
`PresetDocument` on the clipboard (format `driftglass-preset`, version 1, `name`, `wallpaper`
{title, kind, workshopId}, `properties`, `options` with the agent's names); reading it refuses with
words a text over 256 KiB, nesting deeper than 8 (counted before parsing), another format, an
unknown version, a field of the wrong type, more than 500 properties, a text over 4096 bytes and an
option value the option does not take; an option name this version does not know is skipped and
named. «Применить ко всем обоям» asks first with exactly what is copied (rate, the colour switch
and its four sliders, the filter and its strength, parallax, scaling and flip, each with its
value; what is not copied is named) and then writes those options to every wallpaper of the
library in one transaction (`LibraryStore.applyOptionsToAll`); a display that shows a wallpaper on
its own gets them at once with `set-options` (only names its agent takes), playlists are handed
over again; a display whose agent refuses that change is named with the agent's words (saved all
the same). A wallpaper's own properties are never copied to another. «Сбросить» (red) puts
properties and options back to their defaults together, after a question that names what will be
lost (`AppModel.resetAllQuestion`; «Отмена» changes nothing). The two «Сбросить» of the sections
reset what stands under their heading (above).

**The Workshop details** (a Workshop file only): type and size («Веб-страница · 143 КБ»), the
author as his public Steam id (the keyless Web API names only that; LibraryKit keeps it since
schema 6), the tags with the content rating in Russian («0+ (для всех возрастов)», «Сомнительное
содержание», «18+ (для взрослых)»), the date of the last update, «В избранном», and the buttons
«Открыть в Мастерской» (the item page in the tab «Мастерская»), «Скопировать ссылку» (the https
address of the item page), «Отписаться в Steam…» (asks the system to open
`steam://url/CommunityFilePage/<id>` on that click only; its tooltip says that Steam shows the page
and Driftglass unsubscribes nothing), «Другие работы автора» (the author's Workshop files of
431960 in the tab; disabled while the author is not known). «Пресеты Мастерской» → «Найти
пресеты в Мастерской» opens the tab on the listing of 431960 with the tag Preset and the
wallpaper's title as the search text; publishing is not offered. The tab shows only addresses its
rules allow (`WorkshopPanel.open`); an address asked for before the tab was ever opened is loaded
instead of the front page. `AppModel.openAddress` is now used for three addresses, each on its own
click: the Steam console, the Steam page of an item, the System Settings pane.

**The grid**: the order «По размеру» (largest first; the Workshop's size for a wallpaper that is
not here; unknown sizes last) and «По дате обновления» (the Workshop's `time_updated`, the
library's own time otherwise), and a filter by content rating.

**The bundle** (`tools/build-app.sh`, `tools/app-audio-helper.sh`): `Contents/Helpers/Driftglass
Audio.app` around the product `driftglass-audio` of `Packages/WallpaperAgent` (built from the same
copy of the sources as the agent; while the package has no such product the build says MISSING in
a line of its own, in a WARNING and in `build-info.txt`, and goes on without it, unless
`DRIFTGLASS_AUDIO_HELPER=required`). Its `Info.plist`: `CFBundleIdentifier`
`local.driftglass.audio`, `CFBundleName` and `CFBundleDisplayName` «Driftglass», `LSUIElement`,
the app's icon, the version of the app, the minimum system of its executable, and
`NSAudioCaptureUsageDescription` «Driftglass слушает звук, который играет на этом Mac, только
чтобы обои реагировали на музыку. Обоям передаются лишь последние доли секунды звука; ничего не
сохраняется и никуда не отправляется. Микрофон не используется.» Every program is signed with the
local identity when `tools/signing-identity.sh print` finds it (only through
`tools/signing-identity.sh codesign`), ad hoc with a WARNING otherwise; hardened runtime as before;
the helper is signed as a bundle before the outer bundle and carries
`com.apple.security.device.audio-input` and nothing else; the scene hosts keep their one
entitlement; the others carry none. The end of the build checks the helper (`app-audio-helper.sh
check`: the plist values, the one entitlement, the runtime flag, the identifier) and prints the
designated requirements of the app and the helper, failing when the identity exists and they do
not name its certificate. **The bundle's self-test checks the helper too** (contract, "Bundle"):
`AudioHelperCheck` reads its Info.plist (identifier, executable, names, `LSUIElement`, a Russian
usage text) and, with the Security framework, its signature (valid, signed as
`local.driftglass.audio`, exactly the one entitlement, the hardened runtime) and the designated
requirements of the helper and the app; `build-app.sh` hands it the certificate hash of the
identity (`DRIFTGLASS_SELFTEST_CERTIFICATE`), and both must name it. A run outside a bundle skips
the step; a bundle whose `build-info.txt` says the helper was left out skips it with that line.

## Increment 5: the window with the real library (0.5.0)

On 2026-11-28 the real base installation and a Workshop scene arrived: 20 wallpapers (17 scenes,
2 web pages, 1 program for Windows). The window was looked at with them, tab by tab, through
off-screen pictures (section "Self-test", "The look at the real library"), and what was wrong was
fixed. Every rule below is the general rule; nothing names a wallpaper.

- **A program for Windows** (`application`: an .exe that Wallpaper Engine starts as a process)
  is shown as what it is. Its tile has the band «только для Windows» and the tooltip says why;
  «Применить» is disabled with the reason as its tooltip and in an orange line under the row of
  buttons; a double-click answers with the same sentence and asks no agent
  (`Text.kindNotPlayable`); its settings panel says what it is and shows no control. While the
  message line says the reason (after a double-click) the orange line is hidden, and the
  message goes away when another wallpaper is chosen (`AppModel.withdrawRefusal`). In a
  playlist it is listed as «программа Windows — пропускается», is not handed to the agent
  (`LibraryService.resolvePlaylist`, `PlaylistInfo.Item.isPlayable`) and the message of the
  handover counts it (as plain text: leaving it out is no warning). A playlist of nothing but
  such programs is refused with «только программы для Windows», not with "no downloaded
  wallpapers". A kind nobody knows is not judged by the window: it goes to the agent.
- **Labels of user properties** are never raw keys (`Text.propertyLabel`, used for what the item
  declares and for what the agent lists). A key of Wallpaper Engine's interface
  (`ui_browse_properties_scheme_color`, `ui_editor_properties_brightness`) is looked up by what
  follows its prefix in the table `Text.propertyKeyLabels` (Russian); the hosts' English wording
  of such a key ("Scheme Color") is the same entry. A key the table does not know is shown
  without its prefix, as words ("Tail lights"). An author's own text stays as he wrote it. The
  choices of a combo go through the same function. The property's name stays what it is (it is
  what the agent is told) and is the tooltip.
- **Display conditions** (`"condition": "effect.value === 'visor'"`): a property is shown only
  while its condition holds, as in Wallpaper Engine. `PropertyCondition` reads the part of
  JavaScript such conditions are written in (comparisons, `&&`, `||`, `!`, parentheses,
  `startsWith`, `endsWith`, `includes`) without running any script of a wallpaper; a condition
  it does not understand shows the property. `!` binds to the operand behind it, as in
  JavaScript (`!a.value === false` is `(!a.value) === false`). The agent's list carries no conditions: for a
  wallpaper that shows they are taken from what the item declares. Of the seventeen properties
  of the real web page nine apply to its default effect, and the two rows that were both called
  "Spiral position" are never shown together.
- **A default written as a string.** Real items write the default of a slider as `"150"` and of
  a switch as `"true"` now and then (the stock web page with the audio bars does both). A
  slider then gets the number and a switch the flag (`PropertyDescription.typed`, applied to
  what the item declares, to a preset's values and to what the agent lists; the agent 0.5.0
  reports them typed as well). Kept as text, the slider had no number and stood at its left
  end and the switch was off, while the page played with 150 and with the switch on.
- **A project without a `type`** is a scene, a page or a video by the extension of its `file`:
  the rule of the format, so WEKit's remark about it is no «есть замечание» on the tile and no
  note in the panel (`Text.isOrdinaryItemRemark`). Other remarks stay. A tile with the band
  «только для Windows» carries no second mark.
- **The panel's order**: sound and loudness, then «Свойства», then «Воспроизведение» and the
  engine. With eleven properties below the playback section nothing of them was in sight in a
  window of the default size.
- **Colours** next to a colour well are written with two decimals (`Text.colourValue`:
  "0.98 1 0"); the whole value is the tooltip. A value of sixteen digits pushed the label out.
- **Previews that are GIF files** show (five of the twenty are GIFs of 256 to 400 pixels; they
  were decoded correctly by the code of increment 4, which the look confirmed), and a real
  animated preview plays under the pointer.
- **A scene whose picture is blank** (the agent's capability `picture-check`,
  `renderer.scene.picture`): the state line of the display says «… · сцена загрузилась, но
  рисует пустой кадр» in orange, the scene line says «рисует пустой кадр» instead of «замечаний
  нет», and the settings panel shows, right under its state line, «Сцена загрузилась, но рисует
  пустой кадр (весь кадр одного цвета: …)» with what to do (`Text.sceneBlankHint`): with an
  engine the owner named, choose the other engine or «Автоматически»; under «Автоматически»,
  what the agent found with the other engine (it drew nothing either, or did not load the
  scene), and that choosing another engine is pointless when none draws it. The agent's own
  English sentence about the blank picture is left out of «Агент сообщает» while the panel says
  it in Russian (`Text.isBlankPictureNote`). The agent looks at a blank picture again every 5 s
  and takes the verdict back when the scene draws; the window follows at its next look at the
  agent.
- **Why base files in the Steam folder are not taken yet** is said in Russian
  (`Text.steamWaitReason` for every `SteamWaitReason` of LibraryKit, the new ones about
  `console_log.txt` included): in the step about the base files of «Получение обоев», in the
  line «Что видно в папках Steam», and in the refusal of a folder added by hand. Where typing
  the command again is what helps (a download that failed or stalled) the sentence ends with
  «Введите в консоли Steam ещё раз: download_depot 431960 431961» and its button copies exactly
  that line. Only the line that asks for something is orange (`Text.baseWaitNeedsCommand`): the
  state of the library is plain text, and when the library already has base files the second
  line begins «Сценам хватает файлов, которые уже в библиотеке, так что делать ничего не
  обязательно» and is grey. «Что видно в папках Steam» does not print the same reason a second
  time; it points to step 2. The status line counts such a download as «остановились» and no
  longer as «загружаются».
- **The playback rate** is called «Скорость воспроизведения»: scenes have a property «Скорость»
  of their own, and both rows stand in one panel.
- **«Получение обоев»** no longer says that the commands were never run here: both worked on
  2026-11-28. The size of the base files is given as about 800 MB (788 MiB arrived).

Not done, seen in the pictures: the Russian table covers the keys that occur in the real content
and a few obvious ones; another stock key gets the readable English fallback until it is added.

## The window

The upper part is the agent and the displays; below it four tabs share the rest of the window:
«Обои» (the grid), «Получение обоев» (how the owner's wallpapers get onto this Mac), «Плейлисты»
and «Мастерская» (the public Workshop pages; both increment 4). With an empty library the window
opens on the second tab. The menu «Окно» has the four tabs with ⌘1 to ⌘4.

### Agent and displays

| Control | What it does |
|---|---|
| Agent line | Whether the agent answers on its socket: process id and memory; "not started"; or "started by hand, not through launchd". Refreshed every 2 s. |
| Запустить агент | Writes the launchd job description and loads it (see below). If the loaded job points at another program it is replaced, and the message says which one it was. |
| Остановить агент | `launchctl bootout` of the job: the agent ends and the wallpaper goes. An agent that was started by hand is not touched; the message says so. |
| Запускать при входе в систему | The login switch (see below). Off until the owner turns it on. |
| Правила… | The sheet with the rules of the agent (see "The sheet «Правила»"). Also Обои → Правила…. |
| One row per display | Name and size, the wallpaper (title and kind), and the state: playing, or paused and why (the agent's reasons, translated), sound on or off, the display's last error. When the wallpaper is a scene and the agent reports the `renderer.scene` block, a fourth line: `сцена: движок mirage a0c3335+driftglass.2 · 30 кадр/с · память 165 МБ · замечаний: 2 · не найдено файлов: 1` (orange when the engine has issues or unresolved files; the tooltip lists every one in the engine's own words, the host process and the frames shown). A host that was ended while nobody sees the wallpaper reads "процесс движка остановлен, пока обои не видны". An agent without the block gets no line. |
| Playlist line of a row, Предыдущие / Следующие | While the display plays a playlist: `плейлист «Вечер» · 3 из 12 · до смены 4 мин` (`смена вручную` in the manual mode; `· не показано: 2`, in orange, when the last round could not show something; `(в библиотеке такого нет)` for a playlist the library does not hold). The tooltip has the settings in words and one line per wallpaper that failed: its title, the Russian meaning of the agent's code, the agent's words. The two buttons send `previous` and `next` for that display; they exist only while a playlist plays there and are disabled, with the reason in their tooltip, for a playlist of one wallpaper and while an action is under way (`DisplayPresentation.playlistStepsBlocked`). |
| Пауза / Продолжить / Убрать обои | `pause`, `resume`, `stop` for that display. The Обои menu has the same three for all displays. |
| Звук | Sound of that display's wallpaper. An agent whose state lists the capability `mute` (increment 3 contract) gets the request `mute` and playback goes on. An agent that does not list it (0.2) has no such request: the same item is set again on that display with the other choice, carrying the overridden property values and `allowNetwork` so that only the sound changes, and playback starts over. The choice is saved for the wallpaper that display shows when it is one of the library, a stock wallpaper of the base files included: the item is found by the place of its folder below the library root (see "Settings of one wallpaper"). |

**The sound of a playlist item follows the agent** (finishing round of increment 4;
`AppModel+SoundFollow.swift`). The agent's own menu-bar item changes the sound too, while the
window may not even be open, and writes the choice into the playlist item it plays. So on every
regular look at the agent (`AppModel.poll`, every 2 s; the action `.refresh` does the same): when a
display plays a playlist of the library and its wallpaper names an item of that playlist as
`wallpaper.playlistKey` with a `wallpaper.muted` other than what the library holds for that
wallpaper, **the library takes the agent's value**. Nothing is sent to the display the value was
taken from, no playlist is marked for a handover to every display, and no message is shown; the
settings panel shows the value, and the next handover of the playlist carries it (before, the
library's old value went back to the agent there). A wallpaper that was set on its own (no
`playlistKey`), a playlist the library does not hold, an agent that does not say `muted`, and two
displays that show the same wallpaper with different sound are left alone. The library is asked
only when the agent reports another value than the one it was last compared with (not every 2 s).

**The library follows before every handover too** (`AppModel.followBeforeHandover`; review of the
finishing round). A handover replaces the agent's copy of every item with what the library holds
and leaves the wallpaper that shows as it is. A handover that fell between a change in the
agent's menu and the next regular look (an edit of the playlist, a setting of another of its
wallpapers, the 20 s Steam look) therefore carried the library's old sound into the copy, and
one round later the wallpaper came up with it and the library took that back. So
`flushPlaylistResends` and `assignPlaylist` first ask for a status and follow it, and resolve the
playlist from the library afterwards. What is left is the moment between that status and the
arrival of `set-playlist` (milliseconds; it would need the agent to say so in its reply).
Statuses are also ordered among themselves: the looks are counted as they are asked for
(`lookCount`), and a status that was asked for before one the library already followed is not
followed after it (`followedLook`); two statuses are followed one after the other, never at once.

**Several displays** (multi-display is P1; unit-tested with an agent of two displays in memory,
`TwoDisplayAgent`, not against a real second display). The agent keeps a copy of the playlist per
display and writes a sound change only into the copy of the display that shows the wallpaper.
Every other display that plays a library playlist holding that wallpaper still has the sound of
before in its copy, would show the wallpaper with it when it comes round, and the library would
take that back. So when the library takes a value for a wallpaper, **every display that plays a
library playlist with that wallpaper and does not show it gets the playlist again**, for that
display alone (`AppModel.noteStaleCopies`, `soundHandovers`), without a message; a refusal is said
(«Плейлист «…» не обновлён у агента (…): …»), and that display then keeps its stale copy until
the next handover that it takes. What holds for several displays:

- A sound changed in the menu while each display shows another wallpaper of the playlist is kept
  when the displays move on to each other's wallpapers.
- Two displays that show the same wallpaper with different sound at the same moment are not
  followed, and nothing is handed over for it. The library holds one sound per wallpaper: when
  one of the two moves on, the other one alone is followed, and its value goes to the other
  displays' copies.
- A change made while the window was closed is seen only where the wallpaper shows when the
  window is open again: the first display that shows it with a sound other than the library's is
  the one that is followed.
- A playlist change that falls due on the other display between the status and its handover can
  bring the wallpaper up there with the old sound; the two displays then disagree and the rule
  above applies.

The other direction must not be undone by that. **A change made in the window (the switch of the
panel or of a display row) wins over every status that was asked for before the change was in
force at the agent**: replies can arrive out of order, and such a status may still show the sound
of before. Statuses carry no clock the application could compare, so they are ordered by when
they were asked for: a status counts for a wallpaper only when it was requested after the last
window choice for that wallpaper settled (`SoundFollow.mayFollow`), and while a sound action of
the window is carrying its change out nothing is followed at all (`soundChoicesInTheMaking`; once
its choice is noted, the open choice guards that wallpaper, and the look before the action's own
handover may follow the others). The library work of following is queued
before the model is suspended (`LibraryService.enqueue`), so a window action that starts
afterwards saves behind it, never in front of it. Two cases in which the window's choice is not
in force at once are settled by delivering it, not by taking it back
(`AppModel.settleWindowSound`, at the end of every action and of every regular look):

- *The playlist moved on to this very wallpaper* between the application's last status and the
  handover of the playlist. The agent leaves a showing wallpaper untouched when it gets its
  playlist again (contract, "Clarifications"), so the display shows the wallpaper with the sound
  of before: it gets `mute` with the window's choice.
- *No agent answered* when the choice was made. The choice is saved and stays open, and the
  playlists that are due stay due (see "Sent again" under «Плейлисты»). The agent that answers
  next plays the copy it saved, with the old sound: it gets the playlist as the library holds it
  now, and `mute` when it shows that wallpaper. The open choice lives in memory: if the
  application is ended before an agent answers, the agent's saved value is what the library
  takes at the next start.

**Refusals of the agent.** A failed reply with a code this version knows is answered in Russian,
with the agent's own text as the detail: `Обои этого типа агент не показывает. Ответ агента:
wallpaper type "application" is not supported by the agent (video, web and scene are)`. Known are
the fourteen codes of the contract and `invalid-item`, which the agent added (`Text.agentCodeMeaning`).
For a code this version does not know, and for an agent that sends none, the agent's text stands
alone after "Агент ответил отказом:".

**An agent that says less.** The app reads `state.capabilities` and uses nothing whose name is
absent: without `mute` the sound goes through `set`; without `set-properties` (and for an agent
that lists capabilities at all) a property change sets the item again; without `restart-safe` the
launchd job has no restart rule; without `error-codes` there are no codes to translate. An agent
that lists nothing (0.2) is treated by its message-shape version: `set-properties` exists from
version 2. The same holds for increment 4: without `options` no `options` field goes into `set` or
into a playlist item and no `set-options` is sent; without `scene-engines` no `engine`; without
`playlist` no `set-playlist`, `next` or `previous`; without `rules` no `set-rules`; without `clicks`
(finishing round) no `set-rules` with the rule `clicks`. The control is
then disabled and the reason is written next to it (not only in a tooltip). A unit test per
capability checks that nothing of the feature is sent (`IncrementFourTests.swift`,
`FinishingRoundTests.swift`).

### The status line about Steam (both tabs)

`Steam найден · базовые файлы Wallpaper Engine: нет · ждут импорта: 2 (обоев 1 и базовые файлы) · загружаются: 1`

- whether the Steam folder was found;
- whether the Wallpaper Engine base files (depot 431961) are in the library: `в библиотеке`, `нет`
  or `взяты предварительно` (taken from a download for which Steam logged no end; see LibraryKit);
- how many finished downloads wait for an import, how many are still arriving, how many copies the
  owner deleted earlier (those are not pulled in again by themselves), how many could not be imported.

**Импортировать из Steam** imports every finished download at once and always answers: what it
took, what is still arriving, what was skipped, or that there is nothing new.

**The regular look.** While the window is open the bridge looks at the Steam folders every 20 s
(`AppDelegate.steamLookInterval`), on the library's own queue, never on the main thread. A finished
download is imported when two looks in a row found it unchanged (the rule of `steam watch`). The
look is silent unless it took something or met a new refusal; then the message line says what, and
the same text stays on the panel as "Последний импорт". Looks never overlap. "New" is decided by
the kind of refusal per download, not by its words: a refusal for lack of space carries the free
space of that moment, which moves with every look on this Mac, and is still said once. The numbers
of the last look are in the tooltip of the status line, and the count «не удалось импортировать»
stays in the line; the import is tried again by every look and goes through when there is room.
While a quit is held back (see below) the regular look starts nothing.

Everything here reads through `SteamGate` of LibraryKit. Nothing is written to a Steam folder, no
Steam program is started, no token or cookie file is opened.

### Tab «Обои»: the grid

| Control | What it does |
|---|---|
| Search field | Full-text search of the library (FTS5 over title, description and tags; every word is a prefix; a title that contains the text also matches). |
| Тип | All kinds, or scenes, video, web pages, Windows programs, presets. |
| Только избранное | Favourites only. |
| Collection pop-up | All, or the wallpapers of one collection. |
| Presence pop-up | All, only downloaded, only not downloaded. |
| Order pop-up | By title (Russian order: Cyrillic first), newest first (date added), recently used (the history of applied wallpapers). |
| Tile | Preview (the item's own, or the cached Workshop preview of a wallpaper that is not here; a frame of its own video for a video that ships none; an animated `preview.gif` plays while the pointer is over the tile; kept in memory within a strict bound, see "The preview cache" and "Animated previews and frames of videos"), title, kind and size. A star marks a favourite. A wallpaper that is not downloaded is pale with the band «не загружено» («не загружено · недоступно» when the Workshop answers "not found" for it). The tooltip has the folder, the tags, the download command, WEKit's remarks, and for a scene the missing or provisional base files. Several tiles can be selected. |
| Применить на: / Применить | Shows the selected wallpaper on all displays or on the display chosen in the pop-up; the agent is given the item's folder inside the library. A double-click does the same; the context menu offers every display. Applied wallpapers are written into the history. A wallpaper that is not downloaded is not sent to the agent: the message gives its download command. When the agent refuses a scene, what the app knows about the base files is added (`Text.sceneBaseReason`). With the agent's code `assets-missing` nothing is added: the Russian meaning of that code already says that the base files are missing and where to get them. With another code or none, missing base files follow as a fact of their own («Кроме того, …»), because the refusal may then have another cause. A provisional base is named only as a possible reason («Возможная причина: …»), and only for `assets-missing`, `scene-load-failed`, `renderer-failed` or no code. |
| Избранное | The favourite switch for the selection (mixed when only some are favourites). |
| Коллекции | New collection, new collection with the selected wallpapers, rename and delete the collection that is the filter (delete asks first), and "add the selection to / take the selection out of" for every collection. The same entries are in the context menu of a tile. |
| Скопировать команду | The console line `workshop_download_item 431960 <id>` of every selected wallpaper that is not downloaded, one per line, in the order of the grid. |
| Показать в Finder | Reveals the folder of the selected wallpaper inside the library. |
| Удалить… | Deletes **our copy** of the selected wallpapers after a question that names the folder, the count and the size. The source and the Steam folder are never touched. A wallpaper that is on a display is taken off it first; when the agent does not take it off (it refuses, or does not answer within 15 s) that copy is not deleted and the message says so, because files are not removed under a wallpaper that is playing. What happens to the record depends on the kind, and the question says it: a Workshop item stays in the grid as «не загружено» with its favourite mark, collections and saved settings; a local item (the owner's own folder or video file) goes entirely, **together with its favourite mark, its places in collections, its saved settings and its history**. Stock wallpapers belong to the base files and are refused. |
| Убрать из списка / Убрать из списка… | The same button for a selection of records without files (wallpapers that are not downloaded). Dropping a record takes it out of the grid and off the wanted lists, and **deletes what the owner made for it: the favourite mark, the places in collections, the saved settings (`item_settings`) and the history**; there is no undo. So a record that carries a favourite mark, a collection or saved settings is dropped only after a question that names what goes (the title then ends in «…»); only a bare record goes at once. History alone does not raise the question. The message afterwards says how many records took marks with them. |
| Context menu: Импортировать из папки Steam | Imports that wallpaper from the Steam folder by its id, also when the owner deleted its copy earlier, and says so when Steam has not downloaded it (yet). |
| Добавить… / drop on the window | Imports into the library: an item folder (with `project.json`), a video file (it becomes a local item of its own: the copy plus a generated `project.json`), a folder whose direct children are item folders and video files, or a base installation (a folder with `assets/shaders`). Copies are clones when the source is on the same volume. The source is never changed. A progress bar names what is being copied. The message lists what was added, replaced or already there, and every refusal with its reason; a refusal for the free-space floor gives the numbers: needed, free, what must stay free, what is missing. See "What is added by hand" below for folder names made of digits and for folders of Steam. |
| Обновить | Reads the library, the wanted lists and the Steam folders again (imports nothing from Steam). It also clears up what an import that was cut short left in the library folder (see "Ending during an import"), and says so when it found something. |
| Message line | The result of the last action, up to four lines. Errors are red. A refusal of the agent reads as the Russian meaning of its code followed by «Ответ агента: …» (its own words); only for a code this version does not know, or none, do the agent's words stand alone after "Агент ответил отказом:". |

**The preview cache.** A tile shows 188 x 106 points, 376 x 212 pixels on this Mac's display, so a
preview is decoded at no more than 380 pixels on its long side (`ThumbnailStore.maxPixelSize`). What
is kept in memory is bounded by its decoded bytes, not only by its number: at most 48 MB and 256
pictures (`BoundedCache` in DriftglassCore: when the bound is passed, the pictures used longest ago
go; a picture that has gone is read again when its tile comes back). Before, 600 pictures of 480
pixels were kept, which the review measured at 546 MB; a square 512 x 512 preview now takes about
0.58 MB, so about 87 of them are kept. Measured on this Mac with a small program that makes the
same calls for 600 such pictures and draws each once: the footprint grew from 7 MB to 545 MB with
the limits of before and to 58 MB with these. The footprint of the running window with a large
library has not been measured.

**Animated previews and frames of videos (increment 4).**

- *An animated preview* (a preview file that ends in `.gif`, the item's own `preview.gif` or the
  cached Workshop preview of a wallpaper that is not downloaded) stands still as its first frame
  and plays while the pointer is over its tile (`mouseEntered` / `mouseExited` of the tile; a
  scroll, another tab and the tile being given to another wallpaper stop it). **At most one
  animation exists at a time** (`PreviewAnimator`): starting another stops the first. The frames
  are decoded off the main thread (`AnimatedPreview.decode`, a detached task that gives up when
  the pointer has left) and only within `AnimationLimits`: frames no larger than the tile (380
  pixels), at most 120 of them, at most 16 MB decoded for one animation, a file of at most 48 MB.
  `AnimationPlan` thins a long animation out (every n-th frame, the delays of the frames left out
  added to the one before, so the speed stays) and scales it down before anything is decoded. The
  decoded animation is one entry of the same `BoundedCache` as the still pictures, at its full
  cost, under the same 48 MB. A delay under 11 ms or none is 100 ms, as browsers show it.
- *What a decode holds while it runs* is bounded too, not only what is kept
  (`PreviewDecoding`, review of increment 4): ImageIO decodes a GIF frame whole before it scales
  it, whatever thumbnail size is asked for. Measured on this Mac with a 380-pixel thumbnail: an
  8000 x 8000 JPEG peaked at 8 MB, PNG at 15 MB, HEIC at 13 MB, 4000 x 4000 TIFF and BMP at 6 MB
  (all read in strips), but a 4000 x 4000 GIF at 133 MB (about 8 bytes per pixel) and an 8000 x
  8000 GIF at 517 MB as a still and 774 MB as an animation (the reviewer's figures). So a GIF, and
  any type that was not measured, is read only when its frames are at most 3840 x 2160 pixels
  (`PreviewDecoding.maxWholePixels`, about 66 MB at once; checked from the file's header for every
  frame before it is decoded, also for the still picture of the tile), and such decodes run one at
  a time (`PreviewDecodeGate`: the still GIFs of the grid and the animation under the pointer do
  not decode together). A larger GIF keeps the plain tile.
- *A video without a preview* (a bare video file that was added, an item whose `project.json`
  names no preview) shows a frame of its own video: `AVAssetImageGenerator`, a tenth of the way
  in and at most 3 s (past a fade-in), at most 640 pixels, one video at a time
  (`VideoFrameGate`), off the main thread. The frame is a JPEG in
  `<library>/cache/video-frames/` named by the path, size and modification time of the video (a
  replaced video gets a new frame), and **nothing is ever written into the item**. The folder is
  kept under 64 MB (the frames used longest ago go); only names of that pattern are counted or
  removed, and drafts a crash left between writing and moving a frame (`.draft-<uuid>.jpg`) are
  removed once they are older than a minute. A video AVFoundation cannot read (WebM)
  keeps the plain tile.

**What is added by hand.**

- *A folder named with digits.* The window takes the name of a folder for a Workshop id only when
  something else agrees: `project.json` names the same `workshopid` (published items do), or the
  folder lies where Steam keeps downloads (`…/workshop/content/431960/<id>`,
  `…/content/app_431960/item_<id>`, also in a copy of a Steam library on another disk). A
  personal folder `Мои ролики/2024` is therefore a local wallpaper with a key of its own: no
  download command for an unrelated Workshop file, no question to the Web API about it, and two
  such folders from different places do not replace each other. (`driftglass-library import`
  keeps its documented rule and `--workshop-id`; this is `ImportOptions.folderNameRule`.)
- *A folder of Steam.* Where the path stands towards the Steam folders is asked of the gate
  **before** anything in it is listed (`LibraryService.expand`). A folder of Steam that is not on
  the allow-list (the Steam root, `steamapps`, `config`, …) is refused without being looked into;
  a Steam folder among the children of a dropped folder is skipped; Steam's own content folders
  are listed through the gate. An item or depot folder of Steam goes through the read-only bridge
  exactly as in the regular look (`SteamImporter.pass(onlyPaths:)`): a download that is still
  arriving is refused with the bridge's reasons («Steam ещё не закончил загрузку этой папки…»),
  and base files whose end Steam has not logged are taken only after the bridge's long quiet
  period and stay marked as provisional. A base installation from a place outside Steam is taken
  as a whole installation, as before.

### Tab «Получение обоев»

Nothing has been downloaded yet when the owner first starts the app, so this is where he begins.
The text says that the commands have **not been tried on this Mac** and names
`docs/03-library-recovery.md` (steps 5 and 6, section 7.3); «Открыть инструкцию» opens the copy of
that file with the system's program for it.

| Control | What it does |
|---|---|
| Открыть консоль Steam | Asks the system to open `steam://open/console`. This is the only place where the app touches Steam, it happens only on this click, and the code path is one function (`AppModel.openSteamConsole`); a unit test checks that no other action opens anything. |
| Скопировать команду (step 2) | Puts `download_depot 431960 431961` on the clipboard. Below it: whether the base files are in the library, missing or provisional. |
| Live lines | What the bridge sees arriving (per download: size, number of files, how long without a change; for the base files, after how many quiet minutes they are taken without an end mark), how many are ready, and what the last import took. |
| Collection field + Загрузить коллекцию | A Workshop collection address or id; its items are read through the keyless Web API (only the id is sent) and stored as the wanted list `collection-<id>`. |
| Импортировать сохранённые страницы или текстовый файл… | Saved pages of subscriptions, favourites or own files (Safari "Page Source" or "Web Archive") or a text file of ids and addresses; they are added to the list they belong to (favourites are also marked as favourites). The message says how many were found, whether the pages are complete and which pages are missing. Pages that do not say which list they are go to the list of the owner's own («свой список»), and that is said. |
| Удалить список | Deletes a wanted list after a question; its wallpapers that are not downloaded, on no other list, no favourite, in no collection and without saved settings leave the grid with it. |
| Обновить сведения и картинки | Titles, sizes, kinds and preview pictures from the Workshop for every id without a fresh answer (24 h), with a progress bar ("12 из 300"); the tiles fill in while the pictures arrive. It also runs by itself after a list was imported. Without a network the message says so and what was fetched before stays; everything else works offline. |
| Plan | Count and total size of what is not downloaded, free space, the floor (5 GiB), what is set aside for the base files while they are missing (827 MiB), and how many wallpapers fit. |
| Скопировать команды + count | The lines of the next 1, 5, 10 or 25 wallpapers of the plan **that fit** above the floor: favourites first, then scenes, web and video, small before large. When nothing fits the message gives the numbers. |
| Сохранить список команд… | Every line of the plan in that order as a text file (refused inside a Steam folder). |

When Steam has downloaded a wanted wallpaper and an import took it, its tile becomes a real
wallpaper (title, kind and preview then come from its own `project.json`).

Menu: Файл → Добавить… (⌘O), Обновить библиотеку (⌘R), Импортировать из Steam (⌘I); Обои → pause,
resume and stop for all displays, Правила…; Окно → the three tabs (⌘1, ⌘2, ⌘3); Driftglass →
Диагностика запуска (⌘D).

Closing the main window quits the app; the agent and the wallpaper stay.

**Ending during an import.** While files of the library are being copied or deleted (an import,
a removal, an import from Steam) the first request to end, whether Quit, closing the window, a
quit Apple event or a signal, is held back: the message line says «Driftglass закроется сам, как
только закончит копировать или удалять файлы библиотеки…», the launch log gets a line, and the
application ends by itself when the work is done (`AppModel.answerQuit`; the request is cancelled
and taken up again, with no nested run loop, so it behaves the same for every source). A second
request while the first is held goes through at once. A logout or restart of the Mac that is asked
for during a copy is cancelled by this, as by any application that says "not yet"; it has to be
asked for again after the application has ended. Whatever a process that died in the middle
left behind is cleared up when the library is opened the next time and on «Обновить»
(`LibraryStore.recoverLeftovers`): half-made copies (`.staging-<pid>-…`, `.trash-<pid>-…` of a
process that no longer exists) are removed, and a complete copy that was moved into place but
never recorded is registered and shown again; the message names it. A copy that comes back this
way has lost the record of where it came from, so importing the same source again makes a second
wallpaper.

Starting the app again
while it runs brings its window forward: through the system's reopen event when it is started
through LaunchServices, and otherwise through a lock file (`app.lock`): the second process finds
the lock held, tells the first to show its window and exits.

### Settings of one wallpaper (the panel to the right of the grid)

One chosen wallpaper has its settings shown. They are built from the properties the wallpaper
declares: for a wallpaper that is on a display, the agent's own list in the status
(`wallpaper.properties`, with the values in force); for one that is not, the same list read from
its folder with WEKit (`WallpaperDeclaration`: the agent's type names, labels resolved through the
item's localization and freed of HTML, the agent's rule for sliders of whole numbers; a preset
shows the item it is built on with the preset's values).

| Declared type | Control | What is sent |
|---|---|---|
| `slider` with `min` and `max` | A slider with the value beside it. A slider of whole numbers moves in whole numbers (tick marks up to a range of 40); one of fractions follows `step` when one is declared, thousandths otherwise. The value is sent when the mouse lets go. | a number |
| `slider` without a usable range | A number field | a number, brought into what the item declares |
| `bool` | A switch | true or false |
| `color` | A colour well (the system colour panel); the last colour is sent once the panel has stood still for 0.2 s | `"r g b"`, components 0 to 1 in sRGB, three decimals |
| `combo` | A list of the declared options | the option's own value, number or text as authored |
| `textinput` | A text field (Return or leaving the field) | text |
| `text`, `group` (no type) | A line of text or a heading | nothing: they carry no value |
| `file`, `directory`, `scenetexture`, `usershortcut`, an unknown type, a `combo` without options | **Shown, not hidden**, with its value and a line such as «файл: выбрать пока нельзя» | nothing: the agent cannot set them yet |

- **A change applies at once** to every display that shows the wallpaper: one `set-properties`
  request per such display. The value is checked first against what the item declares
  (`PropertyDescription.accepted`, the agent's own rules), so nothing is sent or saved that the
  agent would refuse; if the agent refuses all the same, its refusal is shown, nothing is saved and
  the control goes back to the value in force. While the wallpaper is not showing, the change is
  only saved.
- **Saved per wallpaper** in the library (`item_settings`, key of the item) and sent with the next
  `set` (`AppModel.ApplyPlan`), so the values come back when the wallpaper is applied again. A
  saved value the item no longer takes is left out and named in the message; if the agent refuses
  the saved values (`invalid-property`), the wallpaper is set once more without them and the
  message says so.
- **Сбросить** forgets the saved values; where the wallpaper is showing it is set again without
  values, which is what puts the declared defaults (for a preset, the preset's values) back in
  force. The page or scene starts over for this.
- **Доступ во внешнюю сеть** (web wallpapers only): off by default, saved per wallpaper, sent as
  `allowNetwork` with `set`. Switching it while the wallpaper shows loads the page again, because
  the agent takes the permission only with `set`. Below it, the hosts the wallpaper tried to reach
  as the agent counts them (`renderer.web.network`: blocked requests, refused navigations and
  stray connections, added up per host): «Обои пытались обратиться (остановлено попыток: 14):
  127.0.0.1 (14).» The list exists only while the wallpaper is showing; the agent's README says
  what it does not count (requests from workers).
- **A preset that cannot be shown** says why in Russian (`Text.declarationFailed`): it names no
  item it is built on, that item is not in the library (with its download command), or that item
  is itself a preset. Preset values that do not fit the item are named as skipped
  (`Text.presetValuesSkipped`). Only what WEKit says about a `project.json` it cannot read stays
  in WEKit's words.
- **The ends of a slider** can always be chosen, also when the range is not a whole number of
  steps (0 to 1 in steps of 0.3 stops at 0, 0.3, 0.6, 0.9 and 1). A slider of whole numbers whose
  range holds no whole number takes no value. A label keeps its `<` and `>` unless they form a tag
  (`<b>`, `</b>`, `<br/>`, `<!-- -->`): «Size (<5 or >10)» is shown as written.
- **Звук**: the sound belongs to the wallpaper. It is switched on every display that shows it
  (`mute`, or `set` again for an agent without it), saved, and comes back with it; a wallpaper
  without a saved choice is silent. The switch is the library's `muted`; `volume` is the loudness.

### Playback options and the scene engine (the same panel, increment 4)

Below the sound switch stands **Громкость** (0 to 100 %), and a section **Воспроизведение** has
**Скорость** (0,25× to 4×), **Масштаб** (Заполнить, Вписать с полями, Растянуть, По центру),
**Цвет полей**, **Отразить слева направо** and **Ограничение кадров** (10 to 120). They are the six
options of the contract (`volume`, `rate`, `scaling`, `background`, `flip`, `fps`).

- **Controls follow `wallpaper.optionSupport`** of the display that shows the wallpaper: `none`
  disables the control with the reason («Скорость»: такие обои (веб-страница) этот параметр не
  принимают); `reload` leaves it enabled and the note below says that a change starts the
  wallpaper over, and so does the message after the change; a name the agent does not report
  leaves the control enabled. «Цвет полей» is disabled while the scaling shows no bars. While the
  wallpaper is not showing, no display reports `optionSupport` for it, so the controls follow
  what the agent never takes for its kind (`OptionSupport.knownNone`, from "Increment 4 as built":
  a web page takes no «Скорость», «Масштаб» or «Цвет полей», a video no «Ограничение кадров»):
  those are disabled with the same reason, and a change is refused; every other control is
  enabled and a change is only saved («…применится, когда обои будут показаны»). What depends on
  the engine (the scaling or the loudness of a scene) is not known in advance and stays enabled.
  Every reason is written out in the note below the controls, one per line.
- **A change applies at once** (`set-options` with that one name, per display that shows the
  wallpaper), is checked first (`OptionValues.accepted`: ranges, hundredths for loudness and
  rate, a whole frame rate), **is saved** in the library and **travels with the next `set`** and
  with every playlist item (`ApplyPlan.options`). A refusal of the agent saves nothing.
- **Сбросить** forgets the saved options (since the review of increment 6 each «Сбросить» takes
  only the options of its own heading: see "Increment 6"). An agent that reports
  `wallpaper.optionsSet` (the contract's "Clarifications") gets `set-options` with `null` for the names on every display
  that shows the wallpaper, a playlist display included: the defaults (and the rule's frame-rate
  limit) are back in force while it runs, and nothing starts over («…; на ходу, без перезапуска
  (дисплеев: 1).»). With an agent of before, which would refuse `null`, a wallpaper that shows on
  its own is set again without options. «Сбросить» is also enabled when nothing is saved here but
  the agent says that options were set (by `driftglassctl`, for example).
- **The rate of a scene follows its engine**: `renderer.scene.minimumRate` and `maximumRate`
  narrow the slider (the wm engine plays 0,1× to 2×, so the slider ends at 2×), the note says so
  (««Скорость»: движок wm играет сцены от 0,25× до 2×.»), and a rate outside is refused by the
  window before anything is sent («… Ничего не изменено.»). A video or a page keeps 0,25× to 4×.
- **The agent's own notes** about the wallpaper (`renderer.notes`: a reload it made on its own
  account, an option that needed one, a fallback to another engine) stand in the note below the
  controls as «Агент сообщает: …», in the agent's words, at most three.
- **Движок сцены** (scenes only): «Автоматически» and the engines of `state.sceneEngines` in the
  agent's order; one whose host is not installed is listed and cannot be chosen. A choice is
  saved and the scene is set again with `engine` (it starts over); `auto` is sent by leaving the
  field out. Below it: which engine draws the scene and, from `renderer.scene.tried`, what the
  engines before it reported («Сейчас сцену рисует движок mirage. До него пробовался wm: Сцена не
  загрузилась. Ответ движка: …»). The two codes that appear only in `tried` are worded for
  themselves, under «Другие движки:»: `scene-host-missing` is «lwe: не установлен», and
  `scene-incomplete` (an engine whose load was compared with the one that shows the scene) is
  «wm: тоже загрузил сцену, но с бо́льшими недочётами. Ответ движка: …». The agent's English
  sentence `renderer.scene.choice` is not shown; the window words the same facts in Russian. A
  refusal leaves the saved choice as it was.
- A display that plays a playlist is never given a single `set` for these changes (it would end
  the playlist): the playlist is handed over again instead, and the message says that the change
  is in force when the wallpaper comes round again. This is what the contract's "Clarifications"
  settle: a `set-playlist` leaves the showing wallpaper untouched, and a change that is wanted at
  once goes as `set-options`, `set-properties` or `mute`, which the window sends for an option,
  a property and the sound (and for the option reset, above) on a playlist display as on any
  other.
- Without an agent, or with one that lacks `options` or `scene-engines`, the controls are
  disabled and say so.

### Tab «Плейлисты» (increment 4)

Playlists live in the library (LibraryKit schema 5); the agent plays them by itself.

| Control | What it does |
|---|---|
| List on the left | The playlists with the number of wallpapers (and how many are not downloaded). |
| Новый плейлист… / Из коллекции | An empty playlist, or one with the wallpapers of a collection in its order; both ask for a name. On the tab «Обои» the pull-down «Плейлисты» and the menu of a tile have «Новый плейлист с выбранными обоями…» and "add the selection to / take it out of" for every playlist. |
| Переименовать… / Удалить… | Delete asks first and says where the playlist plays now (the agent keeps playing its copy until something else is set). |
| List on the right | The wallpapers in order: number, title, and the kind, or «не загружено — пропускается», or what the agent said when it could not show the wallpaper in the last round. |
| Drag a row, Вверх / Вниз, Убрать из плейлиста | The order (`movePlaylistItem`), and taking a wallpaper out. |
| Порядок / Смена / Переход | `sequence` or `shuffle`; `timer` with an interval (seconds, minutes or hours; 10 s to 24 h), `daily` with times («08:00, 20:30»), or `manual`; `none` or `fade` with its length (0,2 to 5 s). Only the fields of the chosen mode are shown. A value the agent would refuse is not saved and the reason is said in Russian. Choosing «В заданное время» shows the times field and saves nothing until a time is entered. |
| Назначить на: / Назначить | Hands the playlist to one display or to all (`set-playlist`). Disabled with the reason when the agent does not run, does not list `playlist`, or nothing of the playlist is downloaded. Below it: where the playlist plays now and its position, and one line per wallpaper the agent could not show. |

**What the agent is given** (`AppModel.playlistRequest`): the downloaded wallpapers in order, each
with its folder inside the library as `path`, its item key as `key`, and what is saved for it
(`muted`, `properties` fitted to what the item declares, `allowNetwork` for a page, `options`,
`engine` for a scene); `name`, `order`, `mode` with `interval` or `times`, `transition` with
`transitionSeconds`. `start` is left to the agent. Wallpapers that are not downloaded are left out
and the message says how many; so are those past the agent's limit of 500.

**Sent again** to every display that plays the playlist (matched by the name the agent reports,
case ignored) when its wallpapers, order or settings change, when it is renamed, when one of its
wallpapers is downloaded or loses its copy, and when the saved settings of one of its wallpapers
change (a property, the sound, the network switch, an option, the engine). The message of the
action then ends with «Плейлист обновлён и у агента (дисплеев: 1).», or with the agent's refusal.
The mechanism is one place: `AppModel.execute` ends with `flushPlaylistResends`, and so does the
regular look at the agent (`AppModel.poll`). A rename is recorded as due only after the library
was read again (`changePlaylists`): recorded before, a regular look that fell into that reading
found no playlist of the new name and dropped the handover, and the display went on under a
name the library no longer had. A rename whose reading was overtaken by a newer one stays due
until that one has arrived (`playlistsReading` against `reloadGeneration`). **While no agent answers, what is due stays due**
(finishing round): the agent that answers next may play the copy it saved, and gets the playlist
as the library holds it now at the first look that reaches it; the note then stands alone. An
agent that answers and plays no playlists has nothing to be handed, and what is due is dropped.
The sound is the one setting the agent changes by itself: see "The sound of a playlist item
follows the agent".

### Tab «Мастерская» (increment 4)

The public Workshop pages of Wallpaper Engine (application 431960) on steamcommunity.com, in a
`WKWebView`. **Nothing of the tab exists until it is first opened**: no web view, no request.

| Control | What it does |
|---|---|
| Назад / Вперёд / Обновить страницу / В начало | The history of the web view, a reload, and the front page of the Workshop of the application (`https://steamcommunity.com/app/431960/workshop/`). |
| Address line | The address of the page. It can be selected and copied, never edited. |
| Bar of an item page | Only on an address with `sharedfiles/filedetails` (or `workshop/filedetails`) and an id. One line says what the file is (asked of the keyless Web API with nothing but the id: a wallpaper with kind and size, a collection, a file of another application, or "the Web API says nothing") and where it stands: «уже в библиотеке», «в списке загрузки (…)» with the names of the lists, «есть в сетке без файлов», or neither. |
| В список загрузки | Adds the id to the wanted list `browser` (shown as «из Мастерской»), then fetches title, size and picture through LibraryKit's keyless Web API exactly as every other list does; the tile appears in the grid as «не загружено». Disabled with the reason in its tooltip when the wallpaper is downloaded or already on that list. |
| Скопировать команду | `workshop_download_item 431960 <id>` for the page. |
| Загрузить коллекцию | For a collection page (and while it is not known what the page is): the existing collection import, which stores the collection as a wanted list of its own. |
| Note under the bar | «Driftglass сам ничего не скачивает…»: the application downloads nothing itself; the Steam client does, by the console command. |
| Orange note | Why the last click did nothing here (sign-in, `steam://`, a page outside the Workshop, a new window, a download). |
| Diagnostic line | What was stopped, counted by kind with the hosts, and what pages are allowed to load from. |

**The rules** are plain values in `WorkshopSite` (DriftglassCore, `WorkshopBrowser.swift`), one
allow-list in one place, unit-tested without a web view:

- Only `https`. A page is shown only when `WorkshopSite.classify` says it is the front page of
  the Workshop of 431960, a browse or search listing of it (`/workshop/browse/?appid=431960…`),
  the Workshop files of one author (`/id|profiles/<x>/myworkshopfiles/?appid=431960`), or the
  page of an item or a collection. Everything else on steamcommunity.com (discussions, profiles,
  the market, the link filter, the Workshop of another application) and every other host is
  refused with a note. An address with a user name, a password or a port is refused.
- A page may load pictures, styles, scripts and frames only from `WorkshopSite.resourceHosts`:
  `steamcommunity.com`, every host below `steamstatic.com`, and `images.steamusercontent.com`.
  The same list becomes a `WKContentRuleList` (block everything that goes to a network, let the
  three through, block the sign-in paths again), the way the agent does it for web wallpapers.
  WebKit matches a filter against the address as written, with its percent escapes, so the list
  also blocks every request to `steamcommunity.com` whose first path segment carries an escape
  (`/%6Cogin/…`; no Workshop page needs one). Pages, frames and new windows are judged by
  `classify` and `allowsResource`, which read the path decoded.
  **Without the compiled rule list no page is loaded at all.** How the list was found, and how to
  check it again: see "A look at the real pages" below.
- **No sign-in.** `login.steampowered.com` and `checkout.steampowered.com`, and the paths
  `/login`, `/openid`, `/oauth`, `/mobilelogin`, `/join` and `/my` on Valve's hosts are never
  loaded, neither as a page nor as a resource. A click that leads there shows «Вход в Steam здесь
  не предлагается, так задумано…» with the way that works instead (the download list). No name
  or password is ever asked for or sent (authentication challenges are cancelled).
- `steam://` links are never opened from this view; downloads and new windows are refused (a
  Workshop page that asks for a new window, by a link or by a script of the page, is shown in the
  tab itself, as the page could load it there by setting its address; the note «Новые окна здесь
  не открываются: эта ссылка ведёт за пределы Мастерской…» is given only to an address outside
  the Workshop); an item address with more than one `id` is no item page (Steam shows no item for
  it, so no bar names one); a page gets no
  panel of the application (alerts are dismissed, questions answered "no"), no camera or
  microphone, no file panel.
- The data store of the web view is `WKWebsiteDataStore.nonPersistent()`, made for this tab
  alone: nothing a page stores outlives the window, and no other web view shares it. Only the
  compiled rule list is a file (`cache/workshop-rules/` in the application's folder).
- **No script of the application runs in a page.** The address and the title are read from the
  web view itself (`url`, `title`, by key-value observing); nothing else of a page is ever read.
  A page can change its own address by script without a navigation (the history interface), and
  no policy is asked then: the tab sees the new address through the same observation and leaves
  one that is not shown here at once (back to the last page that is), with the same note.
- The client name is the generic one of Safari (`applicationNameForUserAgent`); nothing about
  this Mac or its owner is in any request. The pages come in the language of the system
  (WebKit sends the usual `Accept-Language`).

**The diagnostic line counts what the application itself stopped**: navigations to a sign-in
page, `steam://` links, pages outside the Workshop, frames, new windows, downloads, with the
hosts (at most 32 kept). The hosts it names as allowed are written from
`WorkshopSite.resourceHosts` itself. Requests of a page for a picture or a script on another host are
stopped by the rule list inside WebKit, which reports nothing to an application through public
interfaces, and no script of ours runs in the page to count them; the line says so instead of
showing a number it does not have.

**A look at the real pages** (by hand, never in the regular self-test):

```sh
# 1. The real tab against the real site: the real rule list, the real keyless Web API, a
#    throw-away library, no agent, nothing on the screen. Pictures and a result in the folder.
RT=$(mktemp -d "$TMPDIR/dgl.XXXXXX"); chmod 700 "$RT"
DRIFTGLASS_SELFTEST_WORKSHOP=live DRIFTGLASS_RUNTIME_DIR="$RT" \
  build/Driftglass.app/Contents/MacOS/Driftglass --selftest "$TMPDIR/dg-live-look"; rm -rf "$RT"

# 2. Which hosts a page loads from, with and without the rule list (a developer tool that DOES
#    run a script in the page to read its resource timing; it is not part of the application).
tools/with-build-lock.sh swiftc -O -o "$TMPDIR/workshop-look" tools/app-workshop-look.swift
build/Driftglass.app/Contents/MacOS/Driftglass --workshop-rules > "$TMPDIR/rules.json"
"$TMPDIR/workshop-look" [--url <address>] [--rules "$TMPDIR/rules.json"] [--png <file>] [--click <text>]
```

Done on 2026-11-18, signed out, with the generic client: the front page and a listing (pages of
the newer kind) loaded from `cdn.fastly.steamstatic.com`, `shared.fastly.steamstatic.com`,
`store.steamstatic.com` and `images.steamusercontent.com`; an item page (the older kind) from
`community.fastly`, `avatars.fastly`, `shared.fastly` and `store.fastly.steamstatic.com`,
`images.steamusercontent.com`, and two scripts of `www.youtube.com`, which the rule list stops.
Under the rule list the pages were the same (same counts, all 52 pictures of the item page
arrived). Links of the real site are real navigations (the listing button, an item, «вход» to
`/login/…`), so each passes the navigation policy. Through the real tab: front page, an item
page with the bar («Обои «…» (веб-страница, 24,9 МБ): нет ни в библиотеке, ни в списке
загрузки»), the command copied, the wallpaper on the list with title, size and picture (a GIF,
so its tile animates), the sign-in link refused with the note, «Обсуждения» refused, the
listing of collections, a collection page offering «Загрузить коллекцию», back, home: 15 of 15
steps. The front page said «За последний месяц» that day; what it lists is Valve's choice.
Repeated on 2026-11-26 with the debug build (step 1 above): 15 of 15 again (an item page of a web
wallpaper, 23,3 МБ, onto the list with title, size and picture; the sign-in link of the item
page and «Обсуждения» refused with their notes; a collection page; back; home). The «В начало»
button loads the Workshop front page of the application; which period its list of popular
wallpapers covers is set by the page, not by the application.

### The sheet «Правила» (increment 4)

The rules of the agent, read from `state.rules` and changed one name at a time with `set-rules`:
wallpapers on battery and in Low Power Mode (как обычно / пауза), the default frame-rate limit,
«Качество сцен» (the scale, 50 to 100 %), and «Пауза, когда рабочий стол не виден». Without an
agent or with one that does not list `rules` every control is disabled and the reason stands at
the top of the sheet; a rule the agent does not report is disabled on its own.

**«Передавать обоям щелчки по рабочему столу»** (finishing round of increment 4): the switch for
the rule `clicks`, the last row of the sheet. Below it: «Щелчок левой кнопкой по рабочему столу
получают и обои: веб-страница или сцена, которая принимает щелчки. Щелчок по значку на рабочем
столе тоже доходит до обоев; Finder получает его как обычно.» The rule has a capability of its
own (`AgentRules.Name.capability`): with an agent that lists `rules` and not `clicks` this one
switch is disabled and off, the reason «Агент этой версии не передаёт обоям щелчки по рабочему
столу.» is written below it in orange (and is its tooltip), the other rules stay as they are,
and `set-rules` is never sent with `clicks` (`RulesView.blocked`, `RulesView.reason(for:)`). Off
also when such an agent still reports the rule (saved rules that outlived the feature): a
blocked rule has no value in `RulesView.rules`, and the sheet takes none for it. The
application itself watches no mouse and asks for no permission: the agent does the forwarding.

### What is not there yet

Editing of `file`, `directory`, `scenetexture` and
`usershortcut` properties (the agent cannot set them), conditions of properties (`condition`: a
property that Wallpaper Engine would hide is shown), a way to remove the base files from the
window (`driftglass-library remove --base`), a history entry for what a playlist shows, a
playlist per display kept by the app (the agent keeps it; the app only reads
`state.displays[].playlist`). In the tab «Мастерская»: comments, change notes and discussions of
an item (other pages of the community site are not shown), a count of the requests the rule list
stops inside WebKit, a search field of the application's own (the page's own search is used),
and anything that needs an account (subscribing, rating, favourites on Valve's side). A frame
for a WebM video, and an animated preview that is not a GIF (WebP, APNG), are not made.

## The launchd job

The agent is never a child of the app. On every start the app:

1. writes `~/Library/Application Support/Driftglass/launchd/local.driftglass.agent.plist`
   (`ProgramArguments`: the agent inside the current bundle; `RunAtLoad`; Aqua session only;
   output to `agent-launchd.log` in the same folder);
2. asks launchd for the job (`launchctl print gui/<uid>/local.driftglass.agent`);
3. not loaded: `launchctl bootstrap gui/<uid> <that file>`; loaded and pointing at this bundle's
   agent: nothing, or `kickstart` when its process has ended; loaded and pointing elsewhere (the
   bundle was moved or replaced): `bootout`, wait until it is gone, `bootstrap` again.

Nothing is written under `~/Library/LaunchAgents` for this. If an agent answers on the socket
although launchd has no such job (started by hand during development), the app leaves it alone and
says so, instead of starting a second one that would only exit.

**The restart rule.** The job description carries `KeepAlive` with `SuccessfulExit` false
(launchd starts the agent again unless it exited with status 0) **only for an agent that lists the
capability `restart-safe`**, because only such an agent exits with 0 when it is asked to stop and
guards itself against a wallpaper that crashes it in a loop:

- The first load of an agent the app knows nothing about is without the rule. When the agent
  answers, `AgentJobManager.reconcileRestartRule` compares what it lists with what launchd has
  (`launchctl print` shows a job with the rule as the semaphore `successful exit => 0`) and, when
  they differ, writes the description again and loads the job again (the agent starts anew once;
  the message says why). An agent that does not list the capability gets the rule taken away.
- What the agent said is remembered next to the job description (`<label>.facts.plist`) **for
  that very executable** (path, size, modification time), so the next load has the rule from the
  start, and a replaced agent has to say it again.
- A job with the rule whose process is gone and whose agent has not said so (as that file) is
  loaded again without the rule instead of being kicked, so an agent that fails at start is not
  started every ten seconds.
- The "start at login" copy is the same description. The agent line shows «launchd перезапустит
  его при сбое» while the loaded job has the rule.
- When the agent reports `restoreSkipped` (it ended abnormally twice in a row right after starting
  and did not restore the wallpaper), the app says so once per start of the agent.

## The login switch

Decided by experiment on this Mac (macOS 26.5.2, ad-hoc signature, hardened runtime;
`tools/app-login-experiment.sh`, which uses its own bundle identifier and labels and removes
everything it made):

| Mechanism | Result |
|---|---|
| `SMAppService.agent(plistName:)` with the job description in `Contents/Library/LaunchAgents` | `register()` succeeded, status `enabled`, the job ran (parent pid 1, managed by ServiceManagement); `unregister()` removed it. Works for an ad-hoc signed bundle. |
| A job description under `~/Library/LaunchAgents` | Loaded and ran when bootstrapped. That launchd loads such a file at login for an ad-hoc signed program is shown on this Mac by an existing job of that kind (a Homebrew service: ad-hoc signed, loaded from that folder at the last login, running since). |

Implemented: the file under `~/Library/LaunchAgents`. Both work at registration time; only for
the file is there evidence of the load at login on this machine (a login cannot be simulated), and
it does not disturb the running job: the copy has the same label and the same content as the job
the app loads itself, so switching it on writes one file and nothing else changes. With
SMAppService the job would have to be unloaded and loaded again on every switch, and what happens to
a registration when the ad-hoc signature changes with each rebuild is unknown.

- On: `~/Library/LaunchAgents/local.driftglass.agent.plist` is written. Expected, but **not yet
  seen on this Mac**: macOS shows its "background item added" notice and lists the item under System
  Settings → General → Login Items.
- Switched off there instead of in the app (untested): the file stays, so the app's switch still
  shows on; the system is expected not to load the job at login. Switching the app's switch off and
  on again rewrites the file but does not undo the system's choice.
- Off: the file is removed. If the running job was loaded from that file (after a login), it is
  loaded again from the app's own folder, so nothing refers to the removed file.
- While the copy exists, the app keeps it pointing at the current bundle and loads the job from it.
- The copy names the agent by its full path, and the app is the only thing that removes it: with
  the switch, or with «Удалить Driftglass…» (increment 8), which removes it together with the job.

## The launch log

`~/Library/Application Support/Driftglass/launch.log` (rotates once at 1 MiB to `launch.log.1`).
Every start appends a block:

- version, macOS version;
- "started from Steam: yes/no" (by environment, parent process or injected libraries);
- executable, arguments, working folder;
- the parent process and its ancestors up to launchd (pid and path), and the parent's arguments;
- the environment variables that Steam, the dynamic loader and LaunchServices set (`Steam*`,
  `STEAM*`, `DYLD_*`, `LD_*`, `SDL_*`, `__CF*`, `XPC_SERVICE_NAME`, ...);
- loaded libraries that come from Steam or look like an overlay (the hardened runtime is expected
  to keep them out; the log shows whether it did). Measured with the signed bundle: a
  `DYLD_INSERT_LIBRARIES` set by the parent is neither honoured nor visible to the app (the
  loader removes it before the app starts), so the log cannot say whether Steam set it. The
  parent's command line and the other variables are recorded.

Then, as they happen: reopen events (Play pressed while the app runs), opened files, a second start
handing over, the quit Apple event with the process that sent it, `SIGTERM` / `SIGINT` / `SIGHUP` /
`SIGQUIT` with the process that sent it (this is what STOP in Steam will show), the window being
closed, and the exit. Signals and the quit event end the app cleanly.

Masked before anything is written, case ignored (the file system and Steam account names ignore
it): the home folder (`~`), the user's folder under `/Users` and the
user name as a word of its own (`<user>`), 17-digit Steam ids, the account number in
`userdata/<number>` paths, and the whole value of variables that name the account or look like a
secret (`SteamAppUser`, `SteamUser`, `STEAMID`, anything with `token`, `auth`, `login`, `account`,
...): only their length is recorded, and the same value is blanked wherever else it occurs (a
parent's command line, for example). At most 24 arguments of the parent, 300 characters each, are
kept. The log stays on this Mac; nothing sends it anywhere.

## Self-test

```sh
build/Driftglass.app/Contents/MacOS/Driftglass --selftest <output folder>     # exit 0 or 1
```

**The look at the real library** (increment 5, `SelfTestRealLibrary.swift`). One part of the
self-test builds a second window, never on screen, over a throw-away copy of the development
copy of the owner's content (`content/real/library`, found in a folder above the executable, or
the library root `DRIFTGLASS_SELFTEST_REAL_LIBRARY` names; copied with `/bin/cp -c -R` into the
run-time directory, APFS clones, removed when the look ends). It starts no agent: the display is
answered by the in-memory stand-in of the agent contract, which since increment 5 also reports
`picture` and the properties an item declares. The Steam folder it sees is a fake tree it writes
(base files whose download the console log says began and never ended). It checks and pictures:
the grid with all twenty tiles and their previews (the GIF ones, and one playing under the
pointer), that a project without a type carries no «есть замечание», the Windows program
(marked, «Применить» disabled with the reason, no controls, a double-click that asks no agent,
the reason not twice under the buttons, gone when another wallpaper is chosen), the labels of
every property every wallpaper declares, also those a display condition hides (never a raw key),
that every slider has its number and every switch its state (the real page whose defaults are
strings shows 150 and a tick), the panels of scenes with many properties, of the web pages and of a property that appears
when its condition holds, a scene that draws and one whose picture is blank (under «Автоматически»
and with a named engine), a playlist of real wallpapers handed to the display without the Windows
program, and «Получение обоев» with the Russian reason and the console command. **When
`content/real/library` does not exist every step of it is skipped with one line.**

```sh
# Only that look: no agent process, no launchd job, nothing on the screen, a few seconds.
DRIFTGLASS_SELFTEST_ONLY=real-library Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
# Only «Удалить Driftglass…» (increment 8) against two throw-away worlds with a launchd stand-in: no
# agent process, no launchd job, nothing on the screen, nothing in the Trash.
DRIFTGLASS_SELFTEST_ONLY=uninstall Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
# Only the steps of increment 7 («Мониторы», «Заставка») against the contract stand-in: no agent
# process, no launchd job, nothing on the screen.
DRIFTGLASS_SELFTEST_ONLY=increment-7 Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
# Only the steps of increment 6 against the contract stand-in (the test items, one page and one
# Workshop file made by the run): no agent process, no launchd job, nothing on the screen.
DRIFTGLASS_SELFTEST_ONLY=increment-6 Packages/DriftglassApp/.build/debug/Driftglass \
    --selftest "$PWD/content/reports/<a folder>"
```

Increment 6 in the look at the real library: the 28 colour tables of the real base files listed
by readable names, no «Параллакс мыши» for any of the 17 scenes, a real scene with the colour
settings and a table on (the options in the Windows order, «Цветовая схема» at the head), the real
page that registers an audio listener with «Реагирует на звук» and a live level (said so by the
stand-in, whose sound is invented), and the rules sheet with «Реакция на звук». The steps of
increment 6 against the stand-in (`SelfTest.incrementSixFlows`, also part of the whole self-test,
after the other stand-in steps): the options of a scene and of a page, a table chosen by its name
and sent as its stem, the colour sliders, «Реагирует на звук», a preset saved, shared, read back
from the clipboard with an undeclared value named, a hostile file refused, «Применить ко всем
обоям» after its question, «Сбросить», the Workshop details with the link copied and «Отписаться в
Steam…» recorded (never opened), the sound section with the permission asked for and System
Settings asked for (recorded), the live level with its timer and without it, the new order of the
grid. Run on 2026-11-28 with the debug build: real-library look 45 passed, 0 failed, 24 pictures;
increment-6 steps 31 passed, 0 failed, 6 pictures.

The pictures of the look (`real-NN-<name>.png`) show the owner's content: the output folder must
be one that git ignores (`build/selftest`, `content/reports/…`), and no picture of it may enter a
tracked file. Run on 2026-11-28 with the debug build after the review fixes: 40 passed, 0 failed,
19 pictures; the label step prints "80 declared properties of 19 wallpapers (70 of them shown
with the default values, the others hidden by a display condition), 43 with a label from the
Russian table". (The first report of this stage gave 80 and 43 while the run printed 70 and 42:
the step then looked only at the rows that were shown.)

Changed with increment 5 in the rest of the self-test: step 17 no longer clicks «Применить» for
the Windows program, which is disabled now; it checks the disabled button, the reason and the
double-click, and asks the agent directly for its refusal to put that into words. The stand-in's
playlist step uses an item of a kind nobody knows as the wallpaper the agent cannot show (a
Windows program is not handed to the agent any more); that item names a file `data.bin`, because
with an unknown type the formats library goes by the extension of the file and an `.exe` would
make it a Windows program again. The step about what is arriving in the Steam folders expects
the line with the reason («Ещё не взято из папок Steam: … Причина: …»). The whole self-test of
the bundle 0.5.0 ran on 2026-11-28 after the review fixes (`tools/build-app.sh --selftest`):
334 passed, 0 failed, 0 skipped, the look at the real library included. Its first run of that
day failed in exactly the two steps above that had been rewritten without a run (the item with
`app.exe`, the old wording of the live line); the application itself was right in both.

Builds the real window without putting it on screen and without activating the app, starts a
throw-away agent under launchd (label `local.driftglass.agent.dev-<hash>`, run-time directory made
with `mkdtemp` unless `DRIFTGLASS_RUNTIME_DIR` names one) and drives the controls the way a click
does.

**The test wallpapers are not seen on the desktop** (finishing round of increment 4). The launchd
job of a `--selftest` run, and of no other run, carries `EnvironmentVariables` with the agent's
test hook `DRIFTGLASS_TEST_HIDDEN_WINDOW=1` (`AgentJobDescription.make(…, hiddenWindows:)`, asked
for in `main.swift` only when `--selftest` was given, and refused for the real run-time directory
and the real label whatever is asked). The agent then keeps its wallpaper windows at desktop-2,
below the Dock's desktop picture. The hook reaches the agent that launchd starts with nothing
changed on the agent side: the agent reads the variable from its environment. The self-test
checks it three ways: the job description that was written holds the variable (and one made for
a normal run holds none); after **every** start of the agent (the first, the one launchd makes
after the kill, the one from the start-at-login copy, the one loaded again from the
application's folder, the one that replaces a foreign job) the agent itself reports
`state.level` «desktop-2 (test hook)»; and, as a proof that does not rest on the agent's word,
the window list (`CGWindowListCopyWindowInfo`: level, bounds and owner, which need no permission)
shows every display-sized window of the agent at desktop-2 and none from the desktop picture up
to the icons, once after the first wallpaper is applied and once after the restart. A window
there is covered, so the agent holds playback as `occluded` for the whole run, exactly as it does
while the owner works in a full-screen Space (the usual state of this Mac during a run). No step
ever depended on the wallpaper being seen: none checks that a display is `playing` (only that a
pause by the owner stops it), the scene steps count frames the host hands over while it loads,
and pictures are of the window of the application, never of the desktop. So nothing had to be
weakened for the hook. The library is a temporary one inside that directory, the Steam folder is a fake tree the
self-test writes itself (`SelfTestWorld`), the free space is scripted, and the Steam Web API is
answered from canned replies by a `URLProtocol` (`SelfTestWeb`). A run reads nothing of the real
Steam folder, sends nothing to the network, and neither copies to the clipboard nor opens
anything: what a click would copy or open is recorded and compared.

298 steps, all passing and none skipped, with the agent of the finishing round on 2026-11-28 (it lists `clicks`, so the switch for clicks is a live step). With an agent that does not list `clicks`, such as the committed agent of increment 4, the live step gives way to a check that the switch is disabled and one skip line: 299 lines, 298 passing (run in that form before the review fixes as 298 and 297; the 299 is that count plus the one step the fixes added). Of the finishing round: eight steps about the hidden test wallpapers, twelve about the sound of a playlist item, four or five about the rule `clicks`. Some other steps are live steps or skips depending on what the bundled agent lists. The steps come in this order: empty library on the getting-content tab, Steam not found; the Steam
console button (records `steam://open/console`), the base command, the instructions; import of a
folder with five wallpapers (the source compared before and after; a bare video file gets its own
item with a generated `project.json`), the same folder again, a file that is no wallpaper, an item
folder; the free-space floor (refused with the numbers, nothing left behind, then imported with
room); search, kind filter, order; favourites; collections (create with the selection, show,
rename, take out, add, delete after a question); apply without an agent; start the agent (the
restart rule in the job description and in launchd exactly when the agent lists `restart-safe`);
apply to all displays and to one; the history through "recently used"; pause, resume, sound; a
kind the agent refuses (its code answered in Russian with its words as the detail); a scene the
agent refuses while the base files are missing (the message must be what `Text.agentRefusal`
gives for the agent's code and words plus what `Text.sceneBaseReason` adds);
**the settings panel** with the two web test wallpapers of `content/test-items`: nothing chosen;
a video (sound switch, no properties, no network switch); `canvas-properties` not on a display
(eleven rows built with WEKit, a control for every kind, the `file` property shown as not
editable), a slider changed and saved, applied (the saved value comes back and the list is now
the agent's), then live through `set-properties`: a list, a list of numbers, a slider of whole
numbers, a slider of fractions, a switch, a text, a colour, all saved, reset; the sound of a
wallpaper saved, silent for another wallpaper, back with its own; `network-routes`: the switch
off by default, the hosts it tried as the agent reports them (127.0.0.1: its default target is
`http://127.0.0.1:9`, so nothing leaves this Mac either way), the switch on (saved, the page
loaded again, back when it is applied again) and off;
a fake Steam tree with a finished item, the base depot
and an item that is still being written: status line, live line, the regular look importing on
its second pass (base provisional), a scene with a provisional base, the logged end, the button, a
wallpaper from Steam applied, the Steam tree compared before and after;
**a synthetic scene through the bundled agent and scene host** (the fixture `dg-synthetic` of
SceneHostMirage, imported and applied once the base files are in the library: kind `scene`,
engine `mirage`, at least one frame, the host process a child of the agent and the very file in
`Contents/Helpers`; the scene line of the display row; the colour property `tilecolor` changed
while it plays without a new host; the line and the host gone when a video takes its place);
a collection through the
stubbed Web API with titles, sizes and pictures; tiles that are not downloaded; a text list while
offline, then online; the plan with what fits, copied commands in plan order, a favourite first,
commands of chosen tiles, the saved list, the refusal inside the Steam folder; a wanted wallpaper
that Steam downloads becoming real; dropping a record, deleting a list; removal (asks, deletes our
copy only, takes a shown wallpaper off the display, keeps a Workshop tile, Steam's copy not pulled
in again until it is asked for; the tile that stayed, marked as favourite and given a saved sound
choice, is dropped only after a question that names both, and a declined question leaves both; a
stock wallpaper refused); **what the review of increment 3 found** (a personal folder named
`2024` becomes a local wallpaper; the Sound switch of a display row is saved for a stock
wallpaper; a half-made copy and an unrecorded complete copy of a "killed import" are cleared up by
«Обновить», which names the wallpaper that came back; a 512 x 512 picture becomes a 380-pixel
preview and 110 of them leave the cache within its 48 MB; closing the window while an import is
held in the middle is refused and said, and the application asks to end by itself once the copy
is in the library); **increment 4** (see below); **the restart rule at work** (the
agent is killed with `SIGKILL`; launchd starts another one, parent pid 1, and the wallpaper is
back); stop; the login switch; a job that points elsewhere; the diagnostics window; a second
start; a quit Apple event; `SIGTERM`.

**Increment 4 in the self-test** has three parts. (1) *Playlists in the library*, which need no
agent: the empty tab, a playlist from the selection through the menu «Плейлисты», a wallpaper
added, a playlist from a collection, «Вверх», «Вниз» and what a drag of a row ends in, taking a
wallpaper out, order, daily times (asked for before anything is saved; a time that is none is
refused), timer with an interval (one the agent would refuse is not saved), transition, rename,
delete after a question. (2) *The bundled agent*, as far as it lists the capabilities: per
capability (`options`, `scene-engines`, `playlist`, `rules`) either the live steps, or a check
that the controls are disabled with the reason plus one `skip` line. (3) *The contract stand-in*:
the transport of a self-test run (`SelfTestAgent`) can answer in memory as an agent that follows
the text of the increment 4 contract; the same live steps then run through the real window
controls and the real library against it, and every such step is named `contract stand-in: …`.
It proves the window against the contract (the requests it sends, how it draws the replies,
which are JSON lines read by the same parser), **never the agent**; pictures made with it are
named `stand-in-…`. The stand-in exists only in a self-test run.

**The second app stage in the self-test.** (1) *Both scene engines through the bundled agent*
(`bundledEnginesFlow`): when the agent lists `scene-engines`, the synthetic scene is set once
with every engine it lists, chosen by name in the engine pop-up; each must report its own name
in `renderer.scene.engine`, at least one frame, and a host process that is a child of the agent
and the very `driftglass-scenehost-<engine>` in `Contents/Helpers`. An engine without a host
file that the agent calls unavailable is a skip; a host file the agent does not offer is a
failure. Without the capability: one skip line. (2) *Previews*: the bare video of the first
steps shows a frame of itself, the frame lies in `cache/video-frames` and the item folder holds
what it held; two wallpapers with a generated `preview.gif` stand still, the first plays when
the pointer comes over it (what `mouseEntered` calls; no real pointer is moved), the second
takes over and the first stops, a redraw leaves it playing, leaving stops it, a still preview
starts nothing. (3) *The tab «Мастерская»* against **a stub of the Workshop pages served through
a scheme of its own** (`SelfTestWorkshopSite`, scheme `dgws`, the same hosts and paths, a
`WKURLSchemeHandler` in the process; `WorkshopSite(scheme:)` applies every rule to it unchanged,
and the real scheme is "another scheme" for the stub, so a self-test cannot reach the network):
nothing loaded before the tab is opened; the front page; the store is not persistent and no
user script exists; the stub saw the requests to the three allowed hosts and none to a tracker
host, a video host, the store or a sign-in path; the bar of an item page, the Web API asked once
with the id; copy; add (list `browser`, tile with title, size and picture, the bar following);
a sign-in click; back, forward, home; a `steam://` link; a page outside; **an address a page
gives itself by script** (sign-in and outside); a download; a new window (refused, and a
Workshop page shown in place, also when a script of the page opens it); two pictures on the
front page whose sign-in path is written with escapes (`/%6Cogin/`, `/l%6Fgin/`) never reach
the stub; a collection page and its import; a listing, reload, a sign-in
address and the real scheme asked for directly; the diagnostic line; the lists deleted again.
The pictures of this part are the window with a snapshot of the page put where the web view
lies (the page is drawn by another process). `clickLink` runs a one-line script in the stub
page: that is the self-test acting as the owner's hand, not the application.

**The finishing round in the self-test.** (1) *The switch for clicks* in the sheet «Правила»:
against the bundled agent it is clicked and put back when the agent lists `clicks`; otherwise it
must be disabled and off with the reason written below it, plus one skip line. Against the
stand-in, which lists `clicks`, it is clicked (`{"clicks":false}` travels alone); then the
stand-in withholds the capability and the same sheet must show the switch disabled with the
reason below it, the other rules enabled, and send nothing for `.setRule(.clicks)` (picture
`stand-in-rules-without-clicks`); then the stand-in withholds the capability and still reports
`clicks: true`, and the switch must stay off and disabled. (2) *The sound of a playlist item*, while a playlist plays
(`soundFollowSteps`, `soundKeptSteps`): the sound of the wallpaper that shows is changed behind
the application's back (the stand-in's menu; for the bundled agent a `mute` request sent
straight to its socket, which is what its menu does too: a real menu cannot be clicked without
synthetic events); one regular look later the library holds the agent's value, the panel's
switch shows it, the application sent the agent nothing meanwhile (every request it sends
through its transport is recorded, also to the real agent), and no message appeared; a second
look changes nothing; the handover of the edited playlist that follows keeps the sound (against
the stand-in the request itself is read: the item carries the followed `muted`); then the panel's
switch turns the sound around and two more looks leave the window's choice in the library. The
order "window, then a status that was asked for before" needs a reply that arrives late and is
proven in the unit tests (`SoundFollowModelTests`), where the fake agent can hold a reply back.
(3) *The hidden test wallpapers*: see the top of this section.

**Steps that cannot run are skipped with a line that says why**, not failed and not passed: the
scene step when the agent does not list `scene`, when there is no `driftglass-scenehost-mirage`
next to the agent (a debug run with `DRIFTGLASS_AGENT_PATH`) or when the fixture is not beside
the build; the restart step and the Russian-code step for an agent without `restart-safe` or
`error-codes`. The last line counts them: `self-test: N passed, 0 failed, K skipped`, and
`selftest-result.json` marks each such step with `"skipped": true`.

It writes numbered PNG pictures of the window content (drawn off screen; two of them are a whole
panel at its full height: the getting-content panel and the settings panel), `selftest-result.json`,
and copies of `launch.log` and `agent-launchd.log`. At the end it checks that no job is loaded and
removes its directory. The test wallpapers come from the repository (`content/test-clips`, clips
made with ffmpeg that this repository keeps out of git and the public repository carries;
`content/test-items`; the scene fixture of `Packages/SceneHostMirage`), found upwards from the
executable: the bundle in `build/` finds them, a copy elsewhere needs `DRIFTGLASS_TEST_CONTENT`
for the clips and fails or skips the steps whose wallpapers it cannot find.

Not covered, because they need a person or would show a window: the open and save panels and a real
drag (they end in `addURLs`, `importWantedFiles` and `saveCommands(to:)`, which the self-test
calls), the sheets that ask a question (answered through the callbacks they call), the context
menus (their entries call the same methods), bringing the window forward, revealing in Finder, the
real `~/Library/LaunchAgents` (`DRIFTGLASS_SELFTEST_REAL_LOGIN_DIR=1` makes it use the real folder,
with the test label), and anything of the real Steam client: whether `steam://open/console` opens
the console and whether the console accepts the commands has not been tried.

Environment for development: `DRIFTGLASS_RUNTIME_DIR` (moves the whole Application Support folder,
as for the agent, and with it the library; the job label is then never the real one, and the
"start at login" copy goes to `<run-time dir>/LaunchAgents` instead of `~/Library/LaunchAgents`),
`DRIFTGLASS_STEAM_ROOT` (another Steam folder for the read-only bridge, as for
`driftglass-library`; the real one stays guarded), `DRIFTGLASS_JOB_LABEL`, `DRIFTGLASS_AGENT_PATH`
(an agent outside a bundle; honoured only together with a moved run-time directory),
`DRIFTGLASS_LOGIN_AGENTS_DIR`, `DRIFTGLASS_TEST_CONTENT`, `DRIFTGLASS_SELFTEST_WORKSHOP=live` (with
`--selftest`: instead of the self-test, the look at the real Workshop pages described under
"Tab «Мастерская»"; the only run that reaches the network).

A quick run of a debug build without the bundle:

```sh
RT=$(mktemp -d "$TMPDIR/dg.XXXXXX"); chmod 700 "$RT"      # the agent refuses a directory others can read
DRIFTGLASS_RUNTIME_DIR="$RT" DRIFTGLASS_AGENT_PATH="$PWD/build/Driftglass.app/Contents/Helpers/driftglass-agent" \
  Packages/DriftglassApp/.build/debug/Driftglass --selftest "$TMPDIR/dg-selftest"; rm -rf "$RT"
```

## Layout, and where to continue

```
Sources/DriftglassCore/     no window needed
  Strings.swift             the one string table (Russian), sizes, durations, every message
  AgentClient.swift         own client for the control socket; lenient reply reading; capabilities, failure codes, mute,
                            set-properties; PropertyDescription (a declared property, its control, the value rules),
                            WebNetworkInfo, SceneInfo
  WallpaperDeclaration.swift  the declared properties of an item read with WEKit, in the shape of the agent's list
  Library.swift             what the window shows of the library: LibraryEntry, LibraryFilter, BaseState, SteamCommands
  BoundedCache.swift        a cache with a strict bound on cost and count (the preview pictures of the grid)
  LibraryService.swift      the ONE place that talks to LibraryKit: store, import, removal, Steam looks, wanted lists,
                            commands, metadata, per-wallpaper settings; LibraryEnvironment (real, test, self-test)
  AppModel.swift            everything the window shows and every action of its controls (agent side); ApplyPlan
  AppModel+Library.swift    the library actions of the model, and LibraryPresentation (results put into words)
  AppModel+Settings.swift   SettingsView and the settings actions: a property, reset, network, sound of a wallpaper
  AppModel+Playback.swift   PlaybackView, EngineView, RulesView; setOption, resetOptions, setEngine, setRule
  AppModel+Playlists.swift  playlist actions, the set-playlist request, and handing a changed playlist over again
  AppModel+SoundFollow.swift  the sound of a playlist item: the library follows the agent's menu (SoundFollow, the
                            plain rules), a window choice wins over an older status and is delivered when it is not
                            in force yet (poll, look, followAgentSound, settleWindowSound)
  WorkshopBrowser.swift     the tab «Мастерская» as plain values: WorkshopSite (what an address is, the allow-list, the
                            content rules), WorkshopBlockLog, WorkshopFacts, WorkshopPresence, WorkshopBar, WorkshopPage
  AppModel+Workshop.swift   the page the tab shows (address and title), the bar, add / copy / load collection
  Previews.swift            AnimationLimits, AnimationPlan, AnimatedPreview (bounded GIF decoding), PreviewDecoding
                            and PreviewDecodeGate (what a decode holds while it runs), VideoFrameCache
  AgentJob.swift            launchd job description, launchctl, login copy, the restart rule and what the agent said;
                            removeJob for «Удалить Driftglass…»
  Uninstall.swift           increment 8: UninstallGuard (the refusals), SupportFolder (reading and emptying by
                            descriptors), UninstallSurvey (what goes and stays, measured), UninstallTarget,
                            UninstallReport, Uninstaller.perform
  AppModel+Uninstall.swift  UninstallState, UninstallView (the lines of the sheet), the three actions
  LaunchFacts.swift         launch facts, masking, the launch log
  AppPaths.swift            the Application Support folder and what lies in it (libraryRoot)
  Displays.swift            increment 7: DisplayFrame, PixelSize, DisplayLayout, ScreensaverStatus, the requests
                            set-layout / set-screensaver / screensaver, DisplayArrangement (the drawing to scale),
                            MonitorsView, ScreensaverView (and minutesToSend), ScreensaverContext, and the model's
                            actions for both sheets
  SteamClient.swift         increment 11: SteamClientAddresses (what may be opened), SteamRowStatus and HeldSnapshot
                            (the agent's state), SteamRowHelping / ProcessSteamRowHelper (the row helper as a child),
                            SteamBar (the status bar), ClientLook, WindowState (window-state.json), LaunchRequest
  AppModel+Skeleton.swift   increment 11, stage A: the target display, the banner, tileClicked, the snapshot,
                            followClient, «Перезапустить Steam», the question of «Отписаться»
  WorkshopGrid.swift        increment 11, stage B as plain values: WorkshopTabState, WorkshopTile, WorkshopPager,
                            WorkshopFilterPanel, WorkshopDetailsView, AgeQuestion, WorkshopFailure
  AppModel+WorkshopGrid.swift  the actions of the grid: pages, search, order, boxes, the age answer, selection and
                            details, subscribe / cancel / unsubscribe, the heart
  LibraryService+Client.swift  the door to the client's Workshop and to what the tab keeps in the library
  WorkshopStandIn.swift     a Workshop in memory for the self-test and the tests
  EngineSettings.swift      increment 11, round 2: EngineSetting (the rules of playback-rules, other-audio, quality),
                            QualityPreset, CatalogueStatus, PlaylistKey (the key of a strip entry)
  AppModel+Installed.swift  «Установлено»: InstalledTabState, InstalledFilterPanel, the orders, pages, tile sizes
  AppModel+Strip.swift      the playlist strip: StripView, StripSettingsView, the set-playlist of a display's playlist,
                            the weekday layout, keeping the agent's copy up to date
  AppModel+AppSettings.swift  «Настройки»: SettingsWindowView, SettingsBaseline, set-rules, the quality buttons, «Отмена»
  AppModel+RoundTwo.swift   stop and play, «Удалить обои», «Безопасный запуск», «Открыть оффлайн обои», «Применить ко
                            всем» per option, «Поделиться пресетом», CatalogueFile (agent-catalog.json)
  LibraryService+RoundTwo.swift  the door to LibraryKit's schema 8: StripData, ResolvedStrip, the installed state,
                            the defaults, Wallpaper Engine's flat preset JSON, the source of the catalogue
Sources/Driftglass/         AppKit
  main.swift, AppDelegate.swift (menus, the 2 s and 20 s timers), Support.swift (RecoveryGuide, lock, signals)
  WorkshopGridPanel.swift     increment 11: the native tab «Мастерская» (tiles, filter panel, pager, details, pictures)
  WindowParts.swift           increment 11: the sheets «Получение обоев» and «Настройки»
  SelfTestRoundOne.swift      increment 11: the self-test steps of round 1
  InstalledViews.swift        round 2: InstalledFilterColumn, PagerRow, the three tile sizes
  PlaylistStripView.swift     round 2: the strip (thumbnails, drag to reorder, menus), «Настройка плейлиста»
  AppSettingsWindow.swift     round 2: the window «Настройки» with its three tabs
  RoundTwoDialogs.swift       round 2: «Применить ко всем обоям», «Поделиться пресетом», the overlay of «Мониторы»
  SelfTestRoundTwo.swift      round 2: the self-test steps
  MainWindowController.swift  the window: both tabs, filters, selection, questions (Confirmation, TextQuestion)
  LibraryGrid.swift           tiles, thumbnails (bounded: see below), multi-selection; PreviewAnimator (one animation
                              at a time), the frame of a video without a preview
  WorkshopPanel.swift         the tab «Мастерская»: the web view, the navigation policy, the bar, the diagnostic line
  ContentPanel.swift          the tab «Получение обоев»
  SettingsPanel.swift         the settings of the chosen wallpaper: PropertyRow (one control per kind), the switches,
                              the playback options (built from PropertyRow as well) and the engine choice
  PlaylistsPanel.swift        the tab «Плейлисты»: two tables, drag to reorder, the settings, assigning
  RulesSheet.swift            the sheet «Правила» (PropertyRow again)
  MonitorsSheet.swift         increment 7: the sheet «Мониторы» (ArrangementView: the displays to scale, a click chooses)
  ScreensaverSheet.swift      increment 7: the sheet «Заставка»
  UninstallSheet.swift        increment 8: the sheet «Удалить Driftglass»
  SelfTest.swift, SelfTestWorld.swift (fake Steam tree, scripted space, canned Web API, the stub Workshop site)
  SelfTestAgent.swift         the transport of a self-test run and the contract stand-in
  SelfTestUninstall.swift     increment 8: the removal against throw-away worlds (launchd stand-in, recorded remover,
                              a Trash folder of the world)
Tests/DriftglassCoreTests/  Swift Testing: socket client against a fake server, launch facts, job description and
                            launchctl flows, the model with a fake agent and a real library in a sandbox
                            (LibraryWorld.swift: fake Steam tree, WebStub, a free-space reading that can be
                            held to stop an import in the middle), the service, the wording;
                            ReviewThreeTests.swift: one test per finding of the increment 3 review;
                            ReviewFourTests.swift: the same for the increment 4 review (options of a
                            wallpaper that does not show, GIF decode bound, frame-cache names, the
                            playlist position and step reasons, duplicated id, escaped sign-in paths);
                            IncrementFourTests.swift: options, engine, rules and playlists against the
                            fake agent (AppModelTests.swift), with and without each capability;
                            FinishingRoundTests.swift: the rule clicks with and without its capability, the
                            sound of a playlist item in both orders (the fake agent holds a status back so
                            that it arrives after a window change), a choice made while no agent answered,
                            a playlist that moved on before the handover, the job of a self-test run;
                            ReviewFinishTests.swift: one test per finding of the finishing-round review, with
                            an agent of two displays in memory (TwoDisplayAgent: a playlist copy per display):
                            the stale copy of the other display, a handover before the next look, a rename
                            during a look, a status older than one already followed, a rule reported without
                            its capability;
                            WorkshopTests.swift: address classification, the allow-list and the rule list,
                            the bar, what is counted as stopped, the model with a stubbed Web API, the
                            bounds of animation decoding, the frame cache
```

How the pieces work together, for whoever continues:

- A control calls `model.perform(.action)`. Library work runs in `LibraryService.run { … }` on one
  serial queue (LibraryKit holds the store lock for a whole import, so nothing of it may run on
  the main thread or on the cooperative pool in numbers). The model then reloads the grid
  (`reloadLibrary`: a reading that was overtaken by a newer one is dropped) and says what happened
  through `LibraryPresentation`.
- The model never copies or opens anything itself: the window gives it `copyText` and
  `openAddress`; the self-test and the tests give it recorders.
- Per-wallpaper settings: the window asks for `.showSettings(itemID:)` when one wallpaper is
  chosen; `AppModel.settingsView` joins what the library says (`SettingsSubject`: the declaration
  read with WEKit and what is saved) with what the agent reports for the displays that show the
  item (matched by `wallpaper.source` == `LibraryEntry.folderPath`). The panel is rebuilt only
  when `PropertyDescription.shape` changes, never for values, so the 2 s status poll does not
  replace a control under the owner's hand. A new kind of property needs a case in
  `PropertyDescription.Control`, its rule in `accepted`, and a branch in `PropertyRow`.
- Work that copies or deletes files of the library is bracketed by `beginFileWork` / `endFileWork`
  in the model (an import, a removal, an import from Steam by the button); the regular look is
  covered by `LibraryService.fileWorkInProgress`, which asks the store without waiting for it.
  `AppModel.answerQuit` holds a quit back while either says yes. A new action that writes files
  needs the bracket.
- Test fixtures: a folder named with digits stands for a published Workshop item, so
  `LibraryWorld.videoItem`, `sceneItem` and `webItem` write its `workshopid` into `project.json`
  (the window no longer takes the name alone for an id); `personalItem` makes one that names none.
- Increment 4, how the app reads the contract where the text leaves room (the agent colleagues
  code against the same text; see also the stand-in, which behaves this way): `state.displays[].playlist.index`
  counts from 0 (the row shows index + 1); `auto` is sent by leaving `engine` out; the engine
  that was asked for is read from `wallpaper.engine` when the agent reports it (the contract
  names no field; the app does not depend on it, the library's saved choice is what it shows);
  an option is cleared by a `set` without it (the contract has no "unset"); `interval` is sent
  only with `timer`, `times` only with `daily`, `transitionSeconds` only with `fade`; a display
  is known to play a library playlist by the `name` the agent reports.
- A new tab is a case of `MainWindowController.Pane`, a segment of `tabs`, a view in `panes` and
  a line in `render()`. The tab «Мастерская»: a new kind of page that may be shown is a case in
  `WorkshopSite.classify` with a line in `WorkshopAddressTests`; a new host a page needs is one
  entry of `WorkshopSite.resourceHosts` (the rule list, its stored name and the diagnostic text
  follow; check with `tools/app-workshop-look.swift` first). `WorkshopPanel` holds no rule of
  its own. `BackgroundView` fills only inside its bounds: with the layer-backed web view in the
  window a drawing into a picture otherwise painted over the rows above the tab.
- Previews: `ThumbnailStore` in `LibraryGrid.swift` keeps stills, video frames (`frame:<path>`)
  and animations (`animation:<path>`) in one bounded cache; what may be decoded is decided in
  `Previews.swift` before anything is kept.
- The bundle: `tools/build-app.sh`. A third scene host would be a second `prepare_…`/build
  block, an `app-embed-libs.sh` call, a `codesign` line and a `prove_host` line.
- A new rule of the agent: a case of `AgentRules.Name` (with its `capability` when it has one), a
  field of `AgentRules` read in `AgentReply.rules`, its control in `RulesPanel.description`, its
  words in `Text.ruleLabel` and `Text.ruleValue`. The sheet, the reasons and `setRule` follow.
- The regular look at the agent is `AppModel.poll` (the 2 s timer of `AppDelegate`), not
  `refresh`: `refresh` only reads the state, `poll` also follows the agent's sound, hands over
  what is due and settles open sound choices. A fake agent of the tests follows the contract's
  "Clarifications" for `set-playlist` (a showing wallpaper whose key is in the new list is left
  untouched) and reports `wallpaper.playlistKey`, as the real one does.
- Increment 11: a new place for `--show` is a case of `ShowPlace` and a line of
  `MainWindowController.show(_:)`; a new line of the status bar is a branch of `SteamBar.make` in
  its order of importance; a new control of the grid of «Мастерская» is an `AppModel.Action`
  (`workshop…`) carried out in `AppModel+WorkshopGrid.swift`, and the panel only reports the click.
- Increment 11, round 2: a new rule of the agent that the window «Настройки» shows is a case of
  `EngineSetting` (its capability, its kind, its default) with its words in `Text.settingLabel`
  and `Text.settingChoice`, and its name in a section of `AppModel.settingsWindowView`; the row,
  the request and «Отмена» follow. A new box of the filter column is LibraryKit's
  (`InstalledFilter.Group.names`) with its word in `Text.installedTag`. A new per-wallpaper
  option is a case of `OptionName` (the compiler names every switch), its place in
  `OptionName.propertySection`, and its row in `SettingsPanel.optionDescription`. A new action of
  the strip is an `AppModel.Action` (`strip…`) carried out in `AppModel+Strip.swift`: it changes
  the library, reads the strip again and calls `pushStrip`.
- A new string goes into `Strings.swift`; a new result message into `LibraryPresentation` with a
  wording test in `LibraryTests.swift`.
- A new flow gets a step in `SelfTest.swift`; pictures are numbered automatically.

## С чего начать: пустая библиотека

При первом запуске библиотека пуста, и окно открывается на вкладке «Получение обоев». Там по шагам:
кнопка открывает консоль Steam, кнопки копируют команды (сначала базовые файлы, потом обои), а
строка «Что видно в папках Steam» показывает, что уже загружается. Загруженное Driftglass забирает
сам, пока окно открыто, или по кнопке «Импортировать из Steam». Чтобы в сетке появились ваши
подписки и избранное, импортируйте списки там же: адрес коллекции или сохранённые страницы
(как их получить, написано в `docs/03-library-recovery.md`, шаги 2 и 3). Эти команды на этом Mac ещё
не выполнялись; если Steam откажет, в той же инструкции описан запасной путь.

## Как добавить приложение в Steam

1. В Steam откройте меню «Игры» → «Добавить стороннюю игру в мою библиотеку…» (то же самое:
   кнопка «Добавить игру» внизу слева), нажмите «Обзор…» и выберите `Driftglass.app` там, куда
   его положили (обычно папка «Программы»).
2. Нажмите «Добавить выбранные»: в библиотеке появится строка Driftglass с кнопкой «Играть».
3. Нажмите «Играть»: откроется окно Driftglass. Выберите обои и закройте окно: обои останутся
   на рабочем столе.

По желанию: правой кнопкой по строке Driftglass → «Управление» → «Задать свои изображения» и
выберите картинки из папки `build/steam-artwork`.

После первого запуска из Steam откройте в Driftglass меню «Driftglass» → «Диагностика запуска»:
там записано, как именно Steam запустил приложение. Чтобы мы узнали, как Steam следит за ним,
один раз проделайте три вещи, пока окно открыто: нажмите в Steam «Играть» ещё раз, нажмите
«Стоп», затем запустите снова и закройте окно красной кнопкой. Всё это попадёт в журнал.

Названия пунктов меню Steam приведены по русскому интерфейсу клиента и на этом Mac не
проверялись: приложение ещё не добавлялось в Steam.

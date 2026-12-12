# WallpaperAgent

The background half of Driftglass: `driftglass-agent` owns one desktop-level window per display and
shows a wallpaper in it; `driftglassctl` talks to it over the control socket. See
`docs/02-architecture.md` for where this sits. The experiment record and the measurements are in
`NOTES.md`.

What it does today:

- **Video wallpapers**: a media file, or a Wallpaper Engine item folder of kind `video`.
- **Web wallpapers**: an item folder of kind `web`, in a `WKWebView` with the Wallpaper Engine web API
  (section "Web wallpapers").
- **User properties**: the declared properties of an item, with values given at `set`, changed
  while the wallpaper runs (`set-properties`), shown in `status`, saved and restored.
- **Scene wallpapers**: an item folder of kind `scene`, rendered by a scene-host process that the
  agent starts and ends as needed (section "Scene wallpapers"). Since 2026-11-28 the real base
  installation and one Workshop scene are on this Mac; what each real scene does is in
  `docs/02-architecture.md`, "Increment 5 contract".
- **The picture check** (increment 5, capability `picture-check`): the agent looks at the frames
  a scene host delivers (every pixel, at 1, 2, 3 and 4 s of the scene's own time) and says
  `unchecked`, `ok` or `blank` (`renderer.scene.picture`); under `auto` a scene that loads and
  draws one flat colour is tried with the next engine; a blank picture is looked at again every
  5 s and taken back when the scene draws (section "A scene that draws nothing").
- **Two scene engines** (increment 4): `wm` and `mirage`, in an order of preference, with a
  choice per wallpaper (`--engine`), fallback at load time and a comparison when a load has
  defects (section "Which engine shows a scene").
- **Playback options** (increment 4): volume, rate, scaling with a background colour, mirror and
  a frame-rate limit, per wallpaper, changed while it shows (`set-options`), saved and restored
  (section "Playback options").
- **Playlists** (increment 4): a list of wallpapers per display, in order or shuffled, changed by
  a timer that counts only while the wallpaper is seen, at daily times, or by hand
  (`next`, `previous`), with a fade; saved and resumed (section "Playlists").
- **Rules** (increment 4): pause on battery and in Low Power Mode, the default frame-rate limit,
  the share of the pixels scenes are drawn with, and whether a covered wallpaper pauses
  (section "Rules").
- **The menu-bar item** (increment 11): «Wallpaper Engine», with the menu of Wallpaper Engine's
  tray icon in its words and its order; the entries that open the window start the application
  with `--show <place>` (section "Menu-bar item"). The program is seen as «Wallpaper Engine» on
  this Mac; «Driftglass» stays the codename of the files and the folders (section "The name").
- **Snapshot** (increment 11, capability `snapshot`): one slot holds what every display shows,
  `restore` puts it back the way a start does (section "Snapshot").
- **A preset's files** (increment 11, capability `preset-files`): `set` takes `presetRoot`, and
  the `files/` of that preset folder are served to a web wallpaper behind its own files
  (section "Web wallpapers", "A preset's files").
- **The Steam row** (increment 11, capability `steam-row`): the agent runs the row helper
  `driftglass-steamrow patch --if-needed --json` at its start and after the Steam client has
  ended, and reports what it said in `state.steamRow` (section "The Steam row").
- **Round 2 of 1.0.0** (increment 11; section "Round 2 of 1.0.0" near the end): the playlist
  modes `logon`, `daytime` and `weekday` with `changeOnVideoEnd`, `changeWhilePaused`,
  `beginFirst` and `intro` (capability `playlist-modes`); Wallpaper Engine's playback rules
  (`playback-rules`, and `other-audio` for «Другое приложение проигрывает аудио»); the quality
  settings for scenes (`quality`); `stop-playback`, `play` and `restore` (`stop-play`); the
  options `audio`, `position`, `panX`, `panY`, `zoom` and the scaling `free`; the menu's
  «Недавние обои» and «Сохраненные списки воспроизведения» (`catalogue`); and a preset's files
  and folders reaching a page that builds `file:///` addresses.
- **Clicks on the desktop** (finishing round of increment 4): a click of the left mouse button on
  the desktop goes to a web page (as `mousedown`, `mouseup` and `click`) and to a scene whose host
  lists `buttons`, without any permission and without taking the click from Finder; the rule
  `clicks` switches it off (section "Clicks on the desktop"). The path is proven with a test
  hook; no real click has gone through it yet.
- **Audio response** (increment 6, first stage, capability `audio`): web pages that registered
  `wallpaperRegisterAudioListener` get Wallpaper Engine's 128 numbers 30 times a second; scenes
  that read the spectrum ask for sound through a seam the second stage fills from their host;
  system sound is captured by a helper application, `Driftglass Audio.app`
  (`driftglass-audio`), which only the owner's own agent ever starts; tests take a synthetic
  tone, sweep or WAV (section "Audio response").
- **The screensaver** (increment 7, capability `screensaver`): after `idleMinutes` without input
  (IOKit's `HIDIdleTime`, read only) the agent covers every display with each display's own
  wallpaper or with one wallpaper of its own, and gives everything back at the first input; not
  while the screen is locked, a display sleeps, the system's screen saver runs, a power rule
  pauses wallpapers or (with `respectMedia`) another program keeps the display awake (section
  "Screensaver").
- **Displays and layouts** (increment 7, capability `layout`, agent 0.7.0): every display reports
  its UUID, name, frame, pixels and whether it is the main and the built-in one; three layouts
  (`set-layout`): `separate` (each display its own wallpaper or playlist), `clone` (one wallpaper
  on every display, each drawing its own copy) and `span` (one wallpaper across the bounding box
  of all displays, each showing its part: one player for a video, one scene host for a scene;
  web pages are not stretched); screen changes are acted on after 0.5 s of quiet. On this Mac
  with one display it is tested through the test hook `DRIFTGLASS_TEST_SPLIT_DISPLAY`, which
  splits the display into two to four (section "Displays and layouts").
- **Presets**: a Workshop preset shows the item it depends on, with the preset's values.
- **Sound switch**: `mute` changes the sound of the wallpaper that is showing (section "Sound").
- **Restart safety**: error codes, capabilities, exit status 0 for requested stops and a guard
  against a crash loop (sections "Control socket" and "Restart safety").

Application items are refused with `wallpaper type "application" is not supported by the agent
(video, web and scene are)`.

Items are read with `WEKit` (`../WEKit`): kind, payload, title, preview, typed properties with their
defaults, presets and their dependency. A bare media file is still accepted as a video wallpaper,
whatever its extension.

## Build and test

Always through the build lock (one build at a time on this Mac):

```sh
cd Packages/WallpaperAgent
../../tools/with-build-lock.sh swift build -j 2              # debug, .build/debug/
../../tools/with-build-lock.sh swift build -c release -j 2   # release, .build/release/
cd ../.. && tools/swift-test.sh Packages/WallpaperAgent      # 799 tests, Swift Testing, about 15 minutes
```

The scene tests start real processes. The engine-less test host `scenehost-test` of
`Packages/SceneHostKit` is built with this package's tests (a dependency of the test target). The
mirage host is a package of its own that cannot be one (its engine has a module called `WEKit`
too): the tests that need it look for
`Packages/SceneHostMirage/.build/debug/driftglass-scenehost-mirage` (or the path in
`DRIFTGLASS_TEST_MIRAGE_HOST`) and are skipped, visibly, when it is not there. So run
`tools/swift-test.sh Packages/SceneHostMirage` first. The same goes for the second host:
`Packages/SceneHostWM/.build/debug/driftglass-scenehost-wm` (or `DRIFTGLASS_TEST_WM_HOST`), built by
`tools/swift-test.sh Packages/SceneHostWM`; the tests that put the two real engines side by side
need both. The end-to-end tests start the agent itself
(throw-away run-time directory, test hooks so that the result does not depend on what is on
screen) and look at its window with a single-window capture, which needs Screen Recording
permission for the program that runs the tests; without it the picture checks are left out and
everything else still runs. Every agent a test starts has the test hook
`DRIFTGLASS_TEST_HIDDEN_WINDOW` (section "Test hooks"): its window sits below the system's
desktop picture, so a test run never shows on the owner's desktop, and the single-window
captures still see it (measured: `theTestWindowIsBelowTheDesktopPictureAndCapturesStillSeeIt`,
and every picture check of the suite runs that way).

**One window test at a time** (increment 9, `Tests/AgentRenderersTests/WindowTurns.swift`). Every
suite whose tests start an agent, a scene renderer with its host and layer, a web page, the
screensaver or the displays, or take a capture, carries the trait `.showsWindows`: a recursive
suite trait (`TestScoping`) that takes one turn of a single gate around each test case, and after
the test waits (at most 10 s, with pauses that a cancelled test cannot cut short) until no
agent (`driftglass-agent-test`, `driftglass-agent`) or scene host the test started is still a
child of the runner. One still there after that is ended with SIGKILL and named, so that a test that
stopped before its own end cannot fail the window tests after it. Tests without it (AgentCoreTests, AudioTests, the video renderer, the
colour pass, the audio hub, the web data folders, the playback script) still run in parallel with
everything. Before, each such suite was only `.serialized` in itself and the suites ran side by
side; a web page in a hidden window was sometimes not painted (another suite's window covered
it), timed counts came out one higher, and a busy page's process was not seen ended in time
(NOTES.md, "Increment 9"). The price is the run's length: the window tests take about 15 minutes
one after the other, where the whole run took about 3.5 minutes. A new suite that shows anything
must carry `.showsWindows`. `DRIFTGLASS_TEST_WINDOW_TURNS=1` prints a line when each turn begins
and ends (milliseconds and the test's id; at the end also the load average and the owner's idle
time), for checking a run for overlaps. The turns alone did not make full runs reliable (a
review run with them failed three tests, each passing alone): tests depending on time were
also fixed (below, and NOTES.md, "Increment 9, review fixes").

**Pictures wait for what they should show** (`Tests/AgentRenderersTests/PatientPictures.swift`).
A picture after a change (a click, a volume, a property, a scaling) is taken again every 0.2 s
until it shows what the test waits for or 6 s pass (`pictureUntil`), instead of once after a
fixed 300 to 600 ms; the last picture is checked as before, and the message of a failing check
carries the load average and the owner's idle time (`MachineLoad.summary`, `HIDIdleTime` read from
the registry; no input device is opened).

**The agents the tests start are named `driftglass-agent-test`** (`TestBinaries.agent`, a hard link
to the built `driftglass-agent`, made anew when a build replaced the file). An agent takes a
WebKit helper for its own by the prefix of the helper's Launch Services name ("driftglass-agent
Web Content"), so a test agent under the owner's agent's name could take the web content process
of his installed agent for its own and end it. The test agents' helpers are "driftglass-agent-test
Web Content", which neither prefix confuses, and their WebKit folders are
`~/Library/WebKit/driftglass-agent-test`, which the `--remove-web-data` runs of the tests empty
instead of the owner's.

The media tests generate tiny clips with the Homebrew ffmpeg and are skipped (visibly) without it.
Two of them need its `hevc_videotoolbox` encoder (the Mac's hardware HEVC encoder).
The web tests load real pages in `WKWebView`s that are never put on screen, and run a small HTTP
server on 127.0.0.1 to see what gets out. They read the test wallpapers in `content/test-items/`
of the repository (see "Test wallpapers" below).
The `.build` folder is removed after each working session (disk space), so build before running.

`swift test` on its own does not work with Command Line Tools: the wrapper adds the framework path
of Swift Testing and switches the `_Testing_Foundation` overlay off (it ships without its module).

One suite is a measurement, not a check, and is off by default because it puts a desktop-level
window on screen: `DRIFTGLASS_LIVE_WINDOW=1 tools/swift-test.sh Packages/WallpaperAgent --filter LiveWindow`
(`DRIFTGLASS_LIVE_SECONDS` sets the length of each phase).

## Run

```sh
.build/debug/driftglass-agent &            # no Dock icon; a small item appears in the menu bar
.build/debug/driftglassctl set ../../content/test-clips/drift-2560x1664-30fps-h264.mp4
.build/debug/driftglassctl set ../../content/test-items/canvas-properties --property speed=4 --property shape=square
.build/debug/driftglassctl set-properties dotcolor="1 0.4 0.1" caption=hello
.build/debug/driftglassctl set <scene item folder>             # needs a scene host and the base files, see "Scene wallpapers"
.build/debug/driftglassctl set <scene item folder> --engine mirage --option scaling=fit --option "background=0 0 0.2"
.build/debug/driftglassctl set-options volume=0.4 flip=true fps=60
.build/debug/driftglassctl engines                             # the scene engines in the agent's order, with their hosts
.build/debug/driftglassctl set-playlist a.mp4 b-folder c-folder --name Вечер --mode timer --interval 600 --transition fade
.build/debug/driftglassctl next                                # and `previous`
.build/debug/driftglassctl set-rules onBattery=pause fps=24    # `rules` prints them
.build/debug/driftglassctl unmute                              # and `mute`
.build/debug/driftglassctl capabilities
.build/debug/driftglassctl set-rules audio=off                 # audio response off (on: back)
.build/debug/driftglassctl audio-permission                    # only the owner's agent: the helper asks for the permission
.build/debug/driftglassctl set-screensaver enabled=true idleMinutes=5    # the screensaver; `screensaver` prints its state
.build/debug/driftglassctl set-screensaver source=<item folder> --engine wm   # one wallpaper on every display (source=current: each its own)
.build/debug/driftglassctl screensaver start                   # show it now (and `screensaver stop`)
.build/debug/driftglassctl snapshot take                       # keep what shows now; `snapshot restore` puts it back, `snapshot drop` forgets it
.build/debug/driftglassctl set <web item> --preset-root <preset folder>   # the preset's files/ behind the item's own
DRIFTGLASS_TEST_AUDIO=tone:95+760+3000@-12 .build/debug/driftglass-agent --runtime-dir /tmp/x   # a synthetic source
.build/debug/driftglassctl status
.build/debug/driftglassctl pause
.build/debug/driftglassctl resume
.build/debug/driftglassctl stop            # window hidden, the system wallpaper shows again
.build/debug/driftglassctl quit            # or the menu-bar item, or SIGTERM
```

`set` accepts a media file, an item folder, or the `project.json` inside one; relative paths and `~`
are resolved by the client. `--display <id>` limits `set`, `set-properties`, `pause`, `resume` and
`stop` to one display (the ids are in `status`); without it they apply to every display. `--sound`
plays sound (default: muted). `--json` prints the agent's reply line unchanged. `--timeout <seconds>`
sets how long the client waits for the reply (default 15 s, for `set` 720 s; at most one day).

Property values for `driftglassctl`: `set ... --property <name>=<value>` (repeatable) and
`set-properties <name>=<value>...`. A value is read as JSON when it is `true`, `false`, a number or a
quoted string, and as plain text otherwise: `speed=2.5`, `trails=false`, `dotcolor="0.2 0.4 1"`,
`caption=hello`, `caption='"42"'` (the text 42). `set ... --allow-network` lets a web wallpaper use
the network (section "Network"). `set ... --engine <name>|auto` and `set ... --option <name>=<value>`
(repeatable), and `set-options <name>=<value>...`: sections "Which engine shows a scene" and
"Playback options". `driftglassctl` checks option values itself, with the agent's own words, and
answers a value the agent would refuse with a usage error (status 64).

Exit status of `driftglassctl`: 0 ok, 1 the agent reported an error (printed as
`error [code]: text`), 2 the agent is not running or did not answer, 64 usage error.

Agent options:

| Option | Meaning |
|---|---|
| `--level desktop` (default), `desktop+1`, `below-icons` | Window level, see `NOTES.md`. Also `DRIFTGLASS_LEVEL`. |
| `--runtime-dir <path>` | Run-time directory. Also `DRIFTGLASS_RUNTIME_DIR` (the client reads it too). Created with mode 0700 if missing. An existing directory must already be owner-only: the agent does not change the permissions of a directory named this way and exits with status 1 and the reason instead. |
| `--no-restore` | Do not show the last wallpaper at start. |
| `--no-status-item` | No menu-bar item. |
| `--verbose` | Log lines also go to standard error. |
| `--remove-web-data` | Do not start: remove the web storage of every web wallpaper this run-time directory has shown, then exit. Takes the single-instance lock, so it refuses to run while an agent uses the directory. A store that a just-ended agent still holds is retried for up to 15 s. Status (agent 0.9.0): **0 only when every store the index `cache/web/stores.json` lists was removed** (also when it lists none or there is no index); 1 when a store was not removed (a line per store on standard error) or the index exists but cannot be read (nothing is tried); **75** when another agent holds the lock of the run-time directory (`driftglass-agent: another agent is using this run-time directory (pid N): no web data store was removed; end that agent first`; until 0.8.0 this was status 0 with the line of a second agent); **143** or **130** when SIGTERM or SIGINT arrives before the end, from the first statement of `main` on (`driftglass-agent: --remove-web-data was stopped by SIGTERM before the end: not every web data store was removed`). Standard output: `removing M recorded web data store(s)` when the index has been read, `removed the web storage of <key>` per store, `removed the empty folder <path>`, and last `N of M web data store(s)…` (the line the window app reads), printed only when the run reached its end; N counts each recorded store once, so it is never more than M. A SIGTERM or SIGINT after the end is reached (from just before the summary line) ends the process with the run's real status, 0 or 1, and no line (review of increment 9). |
| `--scene-idle <seconds>` | How long a scene wallpaper is held unseen before its host process is ended (default 20; from 0.5 to 86400, one day). Also `DRIFTGLASS_SCENE_IDLE_SECONDS`. A value outside that range is a usage error (status 64); there is no value for "never". |

Audio response: `DRIFTGLASS_TEST_AUDIO` (`off`, `tone:<Hz>[+<Hz>…][@<dBFS>]`, `sweep[@<dBFS>]`,
`file:<path of a WAV>`, −12 dBFS unless a level is given: a synthetic source the agent writes
itself), `DRIFTGLASS_AUDIO_ALLOW_REAL=1`
(an agent with a run-time directory of its own may start the audio helper: given only
deliberately), `DRIFTGLASS_AUDIO_HELPER` (the path of `Driftglass Audio.app` when it is not in
`Contents/Helpers` of the agent's bundle); section "Audio response".

Environment: `DRIFTGLASS_SCENEHOST_<ENGINE>` (the host executable of a scene engine),
`DRIFTGLASS_ASSETS` (the Wallpaper Engine assets folder), `DRIFTGLASS_SCENE_ENGINE_ORDER` (the
order of preference of the scene engines, names separated by commas; a name that is not
registered is a usage error), `DRIFTGLASS_SCENE_ENGINE` (exactly one engine, without fallback),
`DRIFTGLASS_SCENE_MEMORY_MB` (the most memory a scene host may use, a whole number of megabytes
from 64 to 65536, default 1536; anything else is a usage error), `DRIFTGLASS_SCENE_SCALE` (the
share of the display's pixels scenes are drawn with, 0.5 to 1; when it is set it overrides the
saved rule `sceneScale` at start, for the measurement scripts; `set-rules` changes it later);
section "Scene wallpapers".

The agent is single-instance: a second start prints `another agent is already running (pid N)` on
standard error and exits with status **0** (section "Restart safety"). It is not registered as a
login item or LaunchAgent; the window app starts it under launchd (not part of this package).

## Run-time files

`~/Library/Application Support/Driftglass/` (mode 0700; this folder of the application itself is
tightened to 0700 at start if it was created with wider permissions):

| File | Purpose |
|---|---|
| `agent.sock` | Control socket, mode 0600. Only processes of the same user are answered. |
| `agent.lock` | Held with `flock` while the agent runs (single instance). Contains its pid. |
| `agent.log` | Log. Rotates once at 1 MiB to `agent.log.1`. Control characters in a message are written as escapes (`\n`, `\u{1b}`) and a message is cut at 1024 bytes, so text from a request cannot start a line of its own. |
| `agent-state.json` | Last wallpaper for all displays and per display (by display UUID), with its sound switch, property overrides, network switch, scene engine request (`engine`, absent for `auto`) and playback options (`options`, only the names that were set); or a playlist (`playlist`: the list, its order, position, failures and schedule; section "Playlists"). Restored at start. Also `sceneOutcomes`: what comparing the scene engines came to, per item key (section "Which engine shows a scene"); at most 2000, the oldest dropped first. And `rules` (section "Rules"), once `set-rules` changed one, and `screensaver` (section "Screensaver"), once `set-screensaver` changed one. |
| `agent-runs.json` | The last 8 runs of the agent: when each started, whether it ended on request, whether it lasted a minute. Read by the restore guard (section "Restart safety"). |
| `cache/scenehost/<engine>/` | The cache of a scene engine (compiled shaders and the like). Written by the host process. |
| `storage/scene/<item key>/` | What the scripts of one scene keep between runs. Written by the host process. |
| `hosts/` | Read only: a place for scene-host executables that are not next to the agent executable. |
| `library/base/assets/` | Read only: the Wallpaper Engine assets folder (written by LibraryKit). A scene is not started without it. |
| `cache/remux/` | MP4 copies of files AVFoundation cannot open. At most 2 GiB, least recently used removed first. Half-written copies (`.partial-<pid>-...`) of an agent that no longer runs are deleted at start. |
| `cache/web/rules/` | The compiled content rule list that blocks network loads. |
| `cache/web/stores.json` | Which web data stores this run-time directory has created: item key to store identifier. |
| `library/items/<item key>/` | Read only: imported items (written by LibraryKit). The key of an item there is its folder name; the base item of a preset is looked for here too. |
| `audio/` | Audio response, only for the agent that may start the audio helper (mode 0700): `helper-control.json` (the wanted flag, written by the agent), `helper-status.json` (the helper's report), `permission-request.json` (the answer of a permission request), `helper.lock`, `helper.log` (the helper's own log, cut at 256 KiB); `pcm.ring` comes with the second stage. Section "Audio response". |

**Web storage lives outside this folder.** WebKit's public API does not let an application place a
persistent data store; the stores of the agent are at `~/Library/WebKit/driftglass-agent/WebsiteDataStore/<identifier>/`
(measured). `stores.json` is how the agent still knows which are its own; `--remove-web-data`
removes them, and then the folders WebKit made for them when they are empty
(`~/Library/WebKit/driftglass-agent/WebsiteDataStore`, `~/Library/WebKit/driftglass-agent`,
`$TMPDIR/driftglass-agent/WebKit/ModelElement` and its two parents; a folder that still holds
anything, such as the store of another run-time directory, stays).

## Control socket

JSON lines over the Unix domain socket: one request object per line, one reply object per line.
Several requests may be sent on one connection. A last request without a trailing newline is answered
when the client closes its writing side. A request line may be up to 8 MiB long (room for a
`set-playlist` of 1000 items with options and property values, about 8 KB per item; 4 MiB and
500 items before round 2 of 1.0.0); a longer one is answered once with `bad-request` and the
connection is closed. A reply is at most 4 MiB.

```json
{"request":"set","path":"/abs/path","display":1,"muted":true,"properties":{"speed":4,"shape":"square"},"allowNetwork":false}
{"request":"set-properties","properties":{"dotcolor":"1 0.4 0.1"},"display":1}
{"request":"mute","muted":false,"display":1}
{"request":"set","path":"/abs/scene","engine":"auto","options":{"scaling":"fit","background":"0 0 0.2","volume":0.5}}
{"request":"set-options","options":{"flip":true,"fps":60},"display":1}
{"request":"pause"}  {"request":"resume"}  {"request":"stop"}  {"request":"status"}  {"request":"quit"}
{"request":"set-layout","layout":"span"}  {"request":"test-displays","count":3}
{"request":"set","path":"/abs/web-item","presetRoot":"/abs/preset-folder"}
{"request":"snapshot","action":"take"}  {"request":"snapshot","action":"restore"}  {"request":"snapshot","action":"drop"}
{"request":"stop-playback","display":1}  {"request":"play"}  {"request":"restore"}
{"request":"set-rules","rules":{"whenCovered":"stop","whenFocused":"mute","msaa":"x4","audioGain":80}}
```

`display` (a `CGDirectDisplayID`), `muted` (default `true`), `properties` (default none) and
`allowNetwork` (default `false`) are optional. `path` must be absolute. Unknown fields are ignored. A
property value is a JSON boolean, number or string; null, arrays and objects are refused. At most
512 values per request.

Every reply has `ok`, an `error` string and its `code` when it failed, and `state`. **Version 2**
of the shapes (`state.version` is 2): everything a version 1 client reads is unchanged; added are
the `set-properties` request, `properties` and `allowNetwork` in `set`, and the optional wallpaper
fields `preview`, `preset`, `allowNetwork`, `properties`, `issues`, `renderer` and `unloaded`.

**Additions of increment 3** (docs/02-architecture.md, "Increment 3 contract"; the version number
stays 2, a client asks `capabilities` instead):

- `state.capabilities`: what this agent really does: `video`, `web`, `scene`, `set-properties`,
  `mute`, `error-codes`, `restart-safe`. A client must not use a feature whose name is absent;
  an agent older than 0.3 sends no `capabilities` at all. **`scene` is in the list only while a
  scene host can be started**: the engine a `set` would choose is registered and its executable
  is where the agent looks for it (section "Engines and where things are found"). It is looked
  up for every reply, so a host installed or removed while the agent runs shows in the next
  status. The base files are not part of this: without them `scene` is listed and a scene `set`
  answers `assets-missing`.
- `{"request":"mute","muted":true|false,"display":<id, optional>}`: section "Sound".
- `{"request":"quit"}`: the reply is written, then the agent ends as it does for SIGTERM, with exit
  status 0. (`driftglassctl quit` sends SIGTERM and waits for the process to be gone.)
- A failed reply carries `"code"` next to `"error"` (table below).
- `state.restoreSkipped`: a string, present when this start did not restore the saved wallpaper;
  the reason (section "Restart safety").
- A scene wallpaper has `wallpaper.kind` `scene` and a `renderer.scene` block (section "Scene
  wallpapers").

**Additions of increment 4** (docs/02-architecture.md, "Increment 4 contract", sections "Scene
engines" and "Playback options"; announced in `capabilities`):

- `scene-engines`: `state.sceneEngines`, an array in the order of preference of
  `{"name","available"}` plus `"path"` when the host executable was found; `"engine"` in `set`
  (a registered name, or `"auto"`, the default); `wallpaper.engine` (what was asked for) next to
  `renderer.scene.engine` (what shows the scene), `renderer.scene.tried` and
  `renderer.scene.choice`. Section "Which engine shows a scene". `scene` stays in the list while
  at least one engine has a host. `engine` given with a wallpaper that is not a scene is
  accepted and says nothing.
- `options`: `"options"` in `set`, the request `{"request":"set-options","options":{...},
  "display":<id, optional>}`, `wallpaper.options` (every name present) and
  `wallpaper.optionSupport` (`live`, `reload` or `none` for each name). Section "Playback
  options". JSON null in `set-options` puts an option back to its default;
  `wallpaper.optionsSet` names the options that were set.
- `playlist`: the requests `set-playlist`, `next` and `previous`, `state.displays[].playlist`,
  `wallpaper.playlistKey`, the code `no-playlist`. Section "Playlists".
- `rules`: the request `{"request":"set-rules","rules":{...}}`, `state.rules`, `state.power`, the
  pause reasons `battery` and `low-power`, `display.covered`. Section "Rules".
- Whenever the agent loads a wallpaper again on its own account (an option that needs it, a
  rebuild after a failure, a fallback to another engine, a new frame-rate rule), a sentence in
  `renderer.notes` says so.

**Additions of increment 6** (docs/02-architecture.md, "Increment 6 contract"; the first stage):

- `audio`: the rule `audio` (`on`, `off`) in `set-rules` and `state.rules`; `state.audio`;
  `wallpaper.readsAudio`; the request `{"request":"audio-permission"}` (a reply after the
  owner answered the system prompt, at most about 300 s; the code `audio-unavailable` for an
  agent that may not touch system sound); `renderer.web.api.audioListeners` and
  `audioDeliveries`. Section "Audio response".

**Additions of increment 7** (docs/02-architecture.md, "Increment 7 contract"; first stage):

- `screensaver`: the requests `set-screensaver` and `screensaver` (`start`, `stop`),
  `state.screensaver`, the pause reason `screensaver`, the code `screensaver-blocked` (and, until
  increment 11, the menu's «Заставка» and «Показать заставку»). Section "Screensaver".

**Additions of increment 11** (docs/02-architecture.md, "Increment 11 contract", round 1, with
its amendment of 2026-12-02). Message shapes stay version 2; three capabilities are new. The
programs are 1.0.0: `driftglass-agent --version` and `driftglassctl --version` print `1.0.0-r1`
in this round's build (`AgentBuild` in AgentCore: `version`, and `round`, which is empty in the
build that is installed); the first line of the agent's log says the same.

- `snapshot`: the request `snapshot` (`take`, `restore`, `drop`), `state.snapshot` (`takenAt`,
  `layout`, `entries`; present while one is held), the code `no-snapshot`. Section "Snapshot".
- `preset-files`: `presetRoot` in `set`, in a playlist item and in the screensaver's item (an
  absolute path; a relative or empty one is `bad-request`, one that is not a folder `not-found`);
  `wallpaper.presetRoot` (the folder that is served; absent without one) and
  `renderer.web.files` (`answered`, `unanswered`, `underFiles`, `underFilesUnanswered`,
  `presetRoot`, `fromPreset`). Section "Web wallpapers", "A preset's files".
- `steam-row`: `state.steamRow` (`installed`, `patched`, `steamRunning`, `lastRunAt`,
  `lastResult`, `lastDetail`, and beyond the contract `runs`, `running`, `launcher`,
  `changeNumber`, `lastExit`). No request belongs to it. Section "The Steam row".
- The capability `downloads` of the contract's first text does not exist: the amendment dropped
  it (the Steam client downloads).
- The reply to the test hook `menu-click` carries `opens` (`application` with `arguments`, or
  `url`): what the click would have opened.

**Additions of 1.1.0** (docs/02-architecture.md, "Increment 12 contract", rule 3; capability
`pause-picture`): sound wins over a covered desktop. The action `pause-picture` of `whenCovered`
and `whenFullscreen` holds only the picture of a wallpaper that plays sound; the defaults are
`whenFocused` run, `whenCovered` run, `whenFullscreen` pause-picture; saved rules are moved to
them once. Section "1.1.0: sound wins over a covered desktop".

**Additions of round 2 of increment 11** (docs/02-architecture.md, "Round 2: the window and the
settings as Wallpaper Engine"). Message shapes stay version 2; the capabilities are
`playlist-modes`, `playback-rules`, `other-audio`, `quality`, `stop-play` and `catalogue`.
Everything is in the section "Round 2 of 1.0.0"; in short:

- `playlist-modes`: `mode` takes `logon`, `daytime`, `weekday`; the playlist fields
  `changeOnVideoEnd`, `changeWhilePaused`, `beginFirst`, `intro`, `weekStart`; `dayEnd` of an
  item; 1 to 1000 items; `playlist.canStep`, `playlist.dayEnds` and the four flags in the
  state; the code `no-playlist-step`.
- `playback-rules`: the rules `whenFocused`, `whenCovered`, `whenFullscreen`,
  `whenDisplayAsleep`, `audioOutput`, `audioGain`, `audioThreshold`, `safeMode`, and `stop`
  for `onBattery` and `lowPowerMode`; `state.displays[].playback`, `state.windowAppOpen`,
  `wallpaper.mutedByRule`, `wallpaper.stopped`; the pause reasons `app-focused` and
  `fullscreen`. `pauseWhenCovered` is still taken and still reported, for one more version.
  Since the review of the round: `renderer.web.silenced` (true while a rule or the layout
  silences a page; absent otherwise) and `state.screensaver.silencedBy` (the rules that
  silence the screensaver's own wallpaper; absent while none does).
- `other-audio`: the rule `whenOtherAudio` and the pause reason `other-audio`.
- `quality`: the rules `msaa`, `postprocessing`, `shadows`, `volumetrics`, `reflection`,
  `textureResolution`; `renderer.scene.quality`.
- `stop-play`: the requests `stop-playback` and `play` (the pause reason `stopped`), and
  `restore` after a start that skipped the restore.
- `catalogue`: `state.catalogue`, and `children` in an entry of the test hook `menu`.
- Without a capability of their own: the options `audio`, `position`, `panX`, `panY`, `zoom`
  and the scaling `free` (capability `options`); a preset's `file` and `directory` values
  (capability `preset-files`; `renderer.web.files.rewrittenAddresses`, `directoryFiles`,
  `randomFileAnswers`); `state.audio.gain`, `threshold` and `shapes`.

| Code | When |
|---|---|
| `no-playlist-step` | **Round 2 of increment 11.** `next` or `previous` for a playlist whose wallpaper the clock names (the mode `daytime`) |
| `no-snapshot` | **Increment 11.** `snapshot restore` while no snapshot is held |
| `bad-request` | The request line: not JSON, an unknown request, a missing or mistyped field, a path that is not absolute; `allowNetwork` for a wallpaper that is not a web page; an option name that does not exist; `options` that is not an object or names nothing (`set-options`) |
| `not-found` | The path of a `set` does not exist; the file an item names is not there; a scene item without a scene file or package; the base item of a preset is missing |
| `invalid-item` | **Added to the list of the contract.** A folder without `project.json`, a `project.json` that cannot be read or names nothing usable |
| `unsupported-kind` | `application` items; a preset of a preset |
| `unsupported-media` | A media file that cannot be played (no decoder, a still image, a remux that failed, not a regular file) |
| `assets-missing` | A scene was set and the Wallpaper Engine base files are not in the library |
| `scene-host-missing` | The engine a `set` names is not registered, or its host executable was not found; under `auto`, no engine of the order has a host (the text names every place that was looked at); a host that could not be started |
| `scene-load-failed` | The host ran and the scene did not load; the text carries the host's reasons |
| `renderer-failed` | A renderer could not start or stopped working (a player that does not become ready, a host that crashes or hangs while loading, a page that does not load) |
| `invalid-property` | A property the wallpaper does not have, or a value it does not accept; an option value of the wrong type or out of its range (`option "fps" takes a whole number from 10 to 120, not 500`); a `rate` the engine that shows the scene cannot play at |
| `no-wallpaper` | `set-properties`, `mute` or `set-options` while nothing is shown |
| `no-display` | The display named by the request is not attached |
| `cancelled` | A `stop` arrived while the `set` was being prepared; a newer `set` replaced this one |
| `busy` | The agent is shutting down |
| `internal` | The agent could not encode its reply |
| `screensaver-blocked` | **Increment 7.** `screensaver start` while the screensaver could not be seen: the screen is locked, the display sleeps, the system's screen saver runs (the text names it, as `blockedBy` does) |
| `audio-unavailable` | **Increment 6.** `audio-permission` to an agent that may not start the audio helper (its run-time directory is not the application's own), whose helper application is missing or could not be started, or whose helper ended without an answer |
| `scene-incomplete` | **Only in `renderer.scene.tried`**, never the code of a failed reply: an engine loaded the scene with parts missing, and it was compared with another one |

When every scene engine fails under `auto`, the code is that of the first failure and the text
carries all of them: `no scene engine could show the scene (wm: ...; mirage: ...)`. With one
engine the text is that engine's own, as before.
When a request fails on several displays, the texts are joined and the code is that of the first.
`pause`, `resume` and `stop` without a wallpaper are not errors, as before.

```json
{"ok":true,"state":{"version":2,"pid":123,"level":"desktop","levelValue":-2147483623,
 "process":{"footprintBytes":44663864,"cpuSeconds":0.77,"uptimeSeconds":31},
 "displays":[{"id":1,"uuid":"...","name":"Built-in Retina Display","pointWidth":1470,"pointHeight":956,
   "layerScale":1.7406,"layerPixelWidth":2559,"layerPixelHeight":1664,"windowNumber":13284,
   "windowVisible":true,"playing":false,"pauseReasons":["occluded"],
   "wallpaper":{"source":"...","kind":"web","title":"Driftglass canvas properties","media":".../index.html",
     "playbackFile":".../index.html","remuxed":false,"muted":true,"codec":"","videoWidth":0,"videoHeight":0,
     "frameRate":0,"duration":0,"position":3.1,"loopCount":0,
     "preview":".../preview.svg","allowNetwork":false,
     "properties":[{"name":"speed","type":"slider","label":"Speed","settable":true,"value":4,"defaultValue":2,
                    "source":"override","min":0,"max":10},
                   {"name":"shape","type":"combo","label":"Shape","settable":true,"value":"square","defaultValue":"circle",
                    "source":"override","options":[{"label":"Circle","value":"circle"},{"label":"Square","value":"square"}]}],
     "renderer":{"kind":"web","health":"ok","notes":[],
       "processes":[{"role":"web-content","pid":94406,"footprintBytes":58245792,"cpuSeconds":0.05,"ageSeconds":2.7,
                     "attribution":"launch-services-name"}],
       "held":{"seconds":2.9,"cpuSeconds":0.01,"keepsPicture":false},
       "web":{"origin":"dgitem://item-f6cab69a97ccfaa4eebf","entry":"index.html","itemKey":"path-bc9de8b4b96e5e2b",
              "dataStore":"0A3AD0AA-...","contentProcess":94406,"loaded":true,"visibility":"hidden","announcedFrameRate":30,"paused":true,
              "pointerEvents":0,
              "network":{"allowed":false,"blockedRequests":18,"blockedHosts":[{"host":"127.0.0.1","count":18}],
                         "refusedNavigations":4,"refusedHosts":[{"host":"127.0.0.1","count":4}],
                         "navigationGuard":true,"strayConnections":0,"strayHosts":[]},
              "api":{"applyUserProperties":true,"applyGeneralProperties":true,"setPaused":true,
                     "propertiesDelivered":true,"userPropertyCalls":1,"requestedUnsupported":[]}}}}}]}}
```

(Shortened. For a video wallpaper the fields of version 1 keep their meaning and `renderer` is
`{"kind":"video","health":"ok",...}` without `web`. For a web wallpaper the video fields are present
with neutral values so that a version 1 client still decodes the reply, and `position` is the time
since the page was loaded.)

- `playing` is true only while the wallpaper is really advancing. `pauseReasons` lists why it is
  not: `user`, `occluded`, `locked`, `display-asleep`, `system-asleep`, `session-inactive`, and
  since increment 4 `battery` and `low-power` (the power rules).
- `properties`: every declared property in the item's order, with `type` as Wallpaper Engine names
  it (`color`, `slider`, `bool`, `combo`, `textinput`, `text`, `file`, `directory`, `scenetexture`,
  `usershortcut`, `group`, or the unknown type as written), `label` (a `ui_` token resolved through the
  item's own `general.localization`, English), `settable`, the value in force (`value`), the default,
  `source` (`default`, `preset` or `override`), and `min`, `max`, `step`, `options` where declared.
  `value` and `defaultValue` are in the type of the property: a slider whose item writes its
  default as a string (`"value": "150"`) is reported with the number, a switch written as
  `"true"`, `"0"` or `1` with the flag (read as WEKit's `looseDouble` and `looseBool` read them;
  a real stock web page writes both). The page or scene still gets the value as the item wrote it;
  for a slider `fraction` says whether it takes fractions (section "User properties").
- `issues`: what WEKit had to skip while reading the item, preset values the base item does not
  accept, saved overrides that no longer fit (all skipped, not fatal).
- `renderer.health`: `ok`, `unresponsive` (the last health check went unanswered) or `failed`.
  `renderer.processes`: helper processes with footprint and CPU (section "Resource figures").
  `renderer.held`, while the wallpaper is held: seconds since the hold began, the CPU seconds the
  renderer's own process used since then (nil when that process is not known), and whether a
  picture is kept (section "Pause").
- `unloaded`: present while the renderer was unloaded during a hold because it kept working although
  nobody could see it; the reason (section "Pause"). `renderer` is absent then. (A scene renderer
  is never unloaded this way: it ends its host itself and stays, see "Scene wallpapers".)
- `renderer.scene`: section "Scene wallpapers".
- `state.clicks`, `renderer.web.clickEvents`, `renderer.scene.clickEvents` (capability `clicks`):
  section "Clicks on the desktop".
- `renderer.web.network`: section "Network". `renderer.web.api`: which listener callbacks the page
  defines, whether the full set of properties was handed over, how often `applyUserProperties` was
  called, and the registration functions the page called that the agent does not serve.

`set` replies after the wallpaper is ready (or has failed): for a video after the player is ready,
for a web wallpaper after the page has loaded, for a scene after the host has loaded it and its
first frame is in the window. `ok` means it really shows.

### Requests that wait, and requests that do not

`set` requests run one after another and can take long (a remux). `pause`, `resume`, `stop`,
`set-properties`, `set-options`, `mute`, `quit` and `status` are carried out at once, and `pause`, `resume` and `stop` win over a
`set` that is still being prepared:

- `stop` withdraws it. A running ffmpeg is ended, the `set` answers `ok:false` with `cancelled: a
  stop request arrived while the wallpaper was being prepared`, nothing is shown and nothing is saved.
  A `set` for all displays is only withdrawn by a `stop` for all of them; a display stopped on its own
  is left out and its stop stays saved.
- `pause` stays in force: the wallpaper appears paused (`user`). Without a later `pause`, a `set`
  ends an earlier pause request, because setting a wallpaper is a wish to see it. A restore at start
  and a rebuild of a failed renderer never end a pause request.
- `set-properties` applies to what is shown now, not to a `set` that is being prepared.

Time limits: AVFoundation opening the file 20 s (also for the remuxed copy), all ffmpeg work of the
request 600 s (an ffmpeg that does not end when told to is killed 5 s later), building the player
20 s, the player becoming ready 15 s. A web page has 30 s to finish loading: a page that has started
to show by then is kept with the note "the page had not finished loading after 30 s" (a page that
waits for the network may never finish), one that has not even started fails. A scene host has
10 s to say hello, 60 s to load, and 5 s after the load for its first frame; with two engines
(fallback, or the comparison of a load with defects) that is twice 75 s at the worst. A `set` on
one display therefore ends with a reply after 701 s at the latest, and the next request gets its
turn.

By hand: `printf '{"request":"status"}\n' | nc -U ~/Library/Application\ Support/Driftglass/agent.sock`

## User properties

- **What can be set**: `color` (a string `"r g b"`, three numbers from 0 to 1), `slider` (a number
  within `min` and `max` when declared; a whole number unless the slider takes fractions; `step` is
  not enforced), `bool` (true or false), `combo` (one
  of the option values; the comparison falls back to the text of the value, so `quality=3` and
  `quality="3"` both pick a numeric option `3`, and the page gets the number), `textinput` (any string).
- **What cannot**: `file`, `directory`, `scenetexture`, `usershortcut` (`setting it is not supported
  yet`), and `text` and `group`, which carry no value.
- **Sliders of whole numbers.** Wallpaper Engine's editor makes a slider of whole numbers unless the
  property says `"fraction": true`, and pages may rely on that (an array length, a loop bound). A
  slider takes fractions when it says `"fraction": true`, or, without the flag, when its default,
  `step`, `min` or `max` is itself a fraction; `"fraction": false` always means whole numbers. Any
  other slider refuses a fraction ("is a slider of whole numbers and does not take 2.5"); the same
  applies to preset and saved values, which are then skipped and listed in `issues`. `status` shows
  the rule as `fraction` (true or false) on every slider.
- An unknown name, a wrong type, a number outside the range or a choice that is not an option is an
  error that names the property and what it takes. A request is all or nothing: one refused value
  refuses the request and changes nothing, on any display.
- The value in force is the override when there is one, otherwise the preset's value, otherwise the
  default of the item. A value is stored in the JSON type the item itself uses (a combo option keeps
  its authored type, a whole number stays an integer, a colour is written out again as plain
  decimals), so the page gets what its author could have written.
- `set` replaces the overrides (a `set` without `properties` shows the defaults); `set-properties`
  adds to them.
- Saved with the wallpaper in `agent-state.json` and restored at start. A saved value that the item
  no longer accepts is skipped and listed in `issues` instead of refusing the wallpaper.
- A video wallpaper has nothing that reacts to properties: `set` with `properties` or with
  `allowNetwork` is refused, and `set-properties` on a video fails with the reason and changes nothing.

## Playback options

Six options belong to a wallpaper (docs/02-architecture.md, "Playback options"). `set` takes them
as `options` and **replaces** all of them (a `set` without `options` shows the defaults);
`set-options` changes the names that are given for the wallpaper that is showing. They are saved
with the wallpaper and restored at start. `wallpaper.options` reports all six, also the ones a
wallpaper has no use for.

| Name | Values | Default | Meaning |
|---|---|---|---|
| `volume` | 0 to 1 | 1 | Loudness while not muted. `muted` stays the switch |
| `rate` | 0.1 to 4 (was 0.25 to 4 before 0.6.0) | 1 | Playback rate |
| `scaling` | `fill`, `fit`, `stretch`, `center` | `fill` | Cover and crop; show all with bars; distort to fill; original pixels centred |
| `background` | `"r g b"`, components 0 to 1 | `"0 0 0"` | Colour of the bars for `fit` and `center`. Stored written out as plain decimals (`"1.0 0.50 0"` becomes `"1 0.5 0"`) |
| `flip` | true, false | false | Mirror left to right |
| `fps` | 10 to 120, whole | 30 (the rule `fps`) | Frame-rate limit for scenes and web pages. Only saved when it was set, so a wallpaper that never set it follows the rule |

`set-options` takes JSON `null` as a value: that option goes back to its default (`fps` back to
following the rule), and `driftglassctl set-options fps=null` sends it. In `set` and in a
playlist item a null means the default as well. `wallpaper.optionsSet` lists the names that were
set explicitly, so a client can tell a chosen value from a default.

A value of the wrong type or out of its range answers `invalid-property` with a text that names
the option, what it takes and what it got; a name that does not exist answers `bad-request`.
Nothing changes then. `set-options` without a wallpaper answers `no-wallpaper`.

**What each renderer really does with them** is in `wallpaper.optionSupport`: `live` (it changes
while the wallpaper goes on), `reload` (the wallpaper's content is loaded again to show it, and
`renderer.notes` says so) or `none` (this wallpaper has nothing the option could change; the
value is taken and saved all the same, so that the same options can be given to any wallpaper).

| Option | Video | Web page | Scene |
|---|---|---|---|
| `volume` | `live`: the player's volume | `live`: the page's own sound sources are turned down (below) | `live` when the host takes `setVolume` (both real hosts do), else `none` |
| `rate` | `live`: the player's rate (the sound keeps its pitch); a pause and a resume keep it | `none`: a page has no clock the agent could run faster | `live` when the host takes `setRate`: the scene clock runs at the rate. `mirage` plays at any rate; `wm` at 0.1 to 2 (below). Else `none` |
| `scaling` | `live`: the rectangle the player layer gets in the window | `none`: a page has no size of its own, it is laid out for the display | `reload` for both real hosts: done by the agent's layers, and a mode that needs frames of another shape loads the scene again inside its host (below). `live` for a host that takes `scaling`. `none` when the engine names no scene size |
| `background` | `live`: the colour of the layer behind the picture | `none` | `live` (the colour of the layer behind the frames, or the host's when it takes `scaling`); `none` when `scaling` is |
| `flip` | `live`: a mirror transform of the layers | `live`: a mirror transform of the web view's layer; the pointer is mirrored with it | `live`: a mirror transform of the layers (or the host's own mirror when it takes `flip`); the pointer is mirrored with it |
| `fps` | `none`: a video has no frame-rate limit | `live`: told to the page, and its animation frames are held to it (below) | `live` when the host takes `fps` (both real hosts do): the engine's own timer. Else `reload`: a resize with the new rate |

### Wallpaper Engine's per-wallpaper options (increment 6)

docs/02-architecture.md, "Agent and hosts: Wallpaper Engine's per-wallpaper options". New names in
`PlaybackOptions` and `OptionChanges` (`set --option`, `set-options`, playlists; saved with the
wallpaper like the others; JSON null resets one): `color` (true/false, default false),
`brightness`, `contrast`, `saturation`, `hue` (0 to 100, default 50: unchanged), `filter` (`""` or
the stem of a colour table of `assets/materials/lut`: 1 to 64 of `[A-Za-z0-9._-]`, not `.` or `..`,
never a path; default `""`), `filterStrength` (0 to 100, default 100), `parallax` (true/false,
default true). `rate` now takes 0.1 to 4. A value of the wrong type or outside its range is
`invalid-property`. `wallpaper.optionSupport` has the eight names too; a client that reads an
older agent's support gets `none` for them.

- **Scenes on a host that takes them** (`wm`: every name in `hello.takes`): they go to the host in
  `load` and in `setOptions`, only the names it takes and, in `setOptions`, only those that
  changed. The engine's own pass does them (the host reloads the scene itself when the colour pass
  or the filter is switched on or off; for the agent that is `live`). A filter whose table is not
  in the assets folder is refused with the reason before anything is sent (and sent as `""` in a
  load, so a saved name that has gone cannot stop the scene from loading).
- **Video, web pages, scenes on a host that does not take them** (`mirage`): the colour settings
  are a Core Image filter on the view that holds the renderer's presentation
  (`WallpaperRenderer.contentFilters`, put on by `WallpaperSurface.setFilters` as
  `NSView.contentFilters` with `layerUsesCoreImageFilters` set only while there is a filter). The
  arithmetic is that of Wallpaper Engine's `ccsimple` pass (`ColourPass.apply`): contrast
  `mix(0.5, rgb, (c/50)^0.5)`, then in HSV the value times `(b/50)^2`, the saturation times
  `(s/50)^0.5`, the hue plus `h/100 − 0.5` of a turn, then the table mixed by `filterStrength/100`.
  It is baked into one colour cube (`CIColorCubeWithColorSpace`, sRGB, 33³ colours, or the table's
  own 32³ when only the table is in force): the window server draws a layer's filters and runs only
  Core Image's own ones (a filter class or kernel of the agent is ignored there, and two tone
  curves left the view black: measured, NOTES.md). `optionSupport`: video `color` and the sliders
  `live`, `filter` and `filterStrength` `live` when the assets folder holds colour tables, else
  `none`; web pages the colour settings `live`, `filter` `none` (Wallpaper Engine offers none);
  `parallax` `none` outside scenes; a scene on a host without them: colour settings `live` (the
  layer), filter and parallax `none`.
- **The colour tables** (`ColourTable`): the real base files hold 28 in `materials/lut`, each a
  TEXV0005 texture of format RGBA8888 with an embedded PNG and the flags `clampUVs, volume`,
  32×32×32 colours. WEKit decodes one to an image 32 wide and 1024 high in which x is red, y mod 32
  green and y div 32 blue: the order of a Core Image colour cube. A table that cannot be read is
  refused when it is chosen (`invalid-property`) and left out at a start.
- **Nothing at the defaults.** With `color` false, or every slider at 50, and no filter (or
  strength 0), no filter is made and the view is exactly as before: no in-process rendering, no
  cost (`ColourPass.filters` is empty; tested).

### Video

`volume` and `rate` are the `AVQueuePlayer`'s (`renderer.video` reports `rate`, 0 while held,
`playbackRate` and `volume`). The picture sits in a container layer: the player layer gets the
rectangle the scaling mode gives the video's frame (`renderer.video.pictureX`, `pictureY`,
`pictureWidth`, `pictureHeight`, in points; larger than the display for `fill`), the container's
background colour shows around it, and a transform of the container mirrors it. `center` puts one
pixel of the video on one pixel of the display (the capped layer scale). A muted video has no
audio track in its player item, whatever the volume says.

### Web pages

- **Volume.** WebKit has no public call for the loudness of a page, so a script that is put into
  every frame before the page runs turns the page's own sound sources down: the `volume` of
  every media element becomes the value the page set times the option (the page still reads back
  its own value), and every connection of a Web Audio graph to a context's destination goes
  through one gain node per context that carries the option. An element that feeds a Web Audio
  graph is turned down once, by the gain. `renderer.web.volume`, `mediaElements` and
  `audioContexts` say what the script holds. **Not covered:** sound a page makes in a worker
  (`AudioWorklet` is part of the graph and is covered), and frames inside the page take the value
  in force when they load, not later changes. Whether it is quieter was not listened to; the
  values the elements and the gain carry are tested.
- **Frame rate.** The limit is announced through `applyGeneralProperties({"fps": n})`, again
  when it changes, and the same script holds the page's `requestAnimationFrame` callbacks to
  it: they run on the display ticks that keep the page at the limit on average (24 on a 60 Hz
  display alternates between two and three ticks). `renderer.web.frameLimit` is the limit,
  `animationFramesPerSecond` how often the callbacks really ran in the last second. **Not
  covered:** what a page draws from timers or with CSS animations; there is no public WebKit
  switch for the pace of a page's rendering as a whole. A limit above the display's rate changes
  nothing.
- **Flip.** A transform of the layer that holds the web view; the picture that stands in for a
  paused page is mirrored in its pixels; the cursor position handed to the page is mirrored.
- `rate`, `scaling`, `background`: nothing to change (`none`).

### Scenes

Every optional part of the scene-host protocol that the host says it takes (`hello.takes`,
`renderer.scene.hostTakes`) is done by the host; the agent does the rest itself where it can.

- **Volume, rate, frame rate** go to the host while the scene runs (`setVolume`, `setRate`,
  `setOptions` with `fps`). Both real hosts take all three. A host without `fps` gets a resize
  with the new rate instead, which loads the scene again inside the host.
- **A rate the engine cannot play at.** `wm` plays at 0.1 to 2 times the normal rate
  (`renderer.scene.minimumRate`, `maximumRate`). `set-options` with a rate outside that answers
  `invalid-property` (`the scene engine wm plays at 0.1 to 2 times the normal rate, not at 3`) and
  changes nothing. A `set` (or a restore) with such a rate still shows the scene, at the nearest
  rate the engine has, and `renderer.notes` says so; `renderer.scene.rate` is the rate in force.
- **Scaling and the bars are done by the agent's layers, for both real hosts.** Neither engine
  can do what the option asks: `mirage` draws a scene one way only (covering its output), and the
  bars of `wm`'s own scaling modes have the scene's scheme colour, which cannot be set. So the
  host is asked for frames of the shape the mode needs, and the layer places them
  (`renderer.scene.scalingBy` is `layer`):

  | Mode | The host draws | The layer |
  |---|---|---|
  | `fill` | at the display's size, covering it and cropping the scene | shows the frame as it is |
  | `fit` | the whole scene, at the scene's own shape, as large as fits into the display | centres it; the bars are the layer's background colour |
  | `stretch` | the same frames as for `fit` | stretches them over the display |
  | `center` | the scene at its own size in pixels (smaller, in its shape, when that is more than the host accepts) | shows one pixel of the scene on one pixel of the display, centred, cropped by the display when the scene is larger |

  The scene's size comes from the engine (`loaded.scene`, `renderer.scene.sceneWidth`,
  `sceneHeight`). A change of the mode that needs frames of another shape is a resize: the scene
  is loaded again inside the same host process with its clock kept (what an engine keeps inside
  a scene, particles and script variables, starts afresh), and `renderer.notes` says `the scene
  was loaded again inside its host, with its clock kept: scaling "fit" needs frames of 2559x1439
  ...`. The layers switch to the new mode when the first frame of the new size is in, not before.
  Between `fit` and `stretch` nothing is loaded. A `set` with a mode other than `fill` loads
  twice (the scene's size is only known after the first load), before anything is shown.
- **Flip** is a mirror transform of the same layers, with the cursor position mirrored.
- **The pointer** is a place in the picture, not in the display: over a bar it is not sent.
- **Scene scale** (the rule `sceneScale`; `DRIFTGLASS_SCENE_SCALE` overrides it at start): the
  host is asked for frames with that share of the pixels on each side and the layer scales
  them up. The surfaces are smaller by the square of it. `renderer.scene.sceneScale`.
- While the host is ended (held unseen), changed options are kept and are in the next start.

A host that takes `scaling`, `flip` or `scale` itself is told instead (`scalingBy` is `host`, the
layers do nothing). No real host does; the test host `scenehost-test` does by default, and with
`--takes none` it is the opposite case.

## Web wallpapers

A web wallpaper is an item folder of kind `web`; its `file` is the entry page. It is shown in a
`WKWebView` that fills the desktop-level window. No `file://` URL, no private WebKit preference or
selector, and no script message handler for the page: it cannot call native code. The agent
evaluates no script in a running page either, because WebKit would run it as a user gesture
(section "Isolation", "No user gesture").

### Origin and files

- The item folder is served through a `WKURLSchemeHandler` under the scheme `dgitem`, one origin per
  item: `dgitem://item-<first 20 hex digits of SHA-256 of the item key>/`. The entry page is
  `dgitem://item-.../<its path in the folder>`.
- **Item key**: the folder name for an item directly inside `<run-time directory>/library/items/`
  (the Workshop id, `stock-...`, `local-...`, as LibraryKit names them); otherwise `path-` and 16 hex
  digits of SHA-256 of the folder's real path. It is never taken from `project.json`, so an item cannot
  claim another item's origin or storage.
- **Paths**: the request path is percent-decoded exactly once and then checked with WEKit's rules for
  untrusted paths: refused (403) are `..` components (also as `%2e%2e`, `..%2f`, `..%5c`), absolute
  paths (also `%2F...`), drive letters, control characters, and a symbolic link whose target lies
  outside the folder. A directory or a missing file is 404; anything but a regular file is 403. The
  file is opened by its real path with `O_NOFOLLOW`. Only `GET` and `HEAD` (others: 405). A request for
  another item's origin is refused. The engine itself folds a plain `../` before the handler sees it.
- **Content types** by extension (HTML, JavaScript, CSS, JSON, images including SVG, WebP and AVIF,
  MP4, WebM, QuickTime, audio, WOFF, WOFF2, TTF, OTF, WebAssembly, shader text, ...); anything else is
  `application/octet-stream`.
- **Byte ranges**: `Range: bytes=a-b`, `a-` and `-n` are answered with 206 and `Content-Range`, a
  range behind the end with 416. Several ranges in one header get the whole file (200). Files are
  sent in pieces of 512 KiB.

### A preset's files (increment 11, capability `preset-files`)

A Workshop preset is a folder with a `project.json` (`dependency`, `preset`) and often a folder
`files/` with what its property values name (`"files/picture.png"`). The page that shows is the
item the preset depends on, so the preset's files are not in the folder that is served.

- **`presetRoot`** in `set` (and in a playlist item and the screensaver's item) names the preset's
  folder, the one that holds `files/`, as an absolute path. A path whose last component is `files`
  and that holds no `files` of its own is taken as that folder itself. Without `presetRoot`, a
  `set` whose path is a preset uses the preset's own folder. It is saved with the wallpaper and
  restored; `wallpaper.presetRoot` reports the folder.
- **What is served**: a request whose path lies under `files/` (the first component, compared
  without regard to case) and that the item folder answers with "not found" is resolved in the
  preset's `files` folder: what follows `files/` is looked up there, under the same rules as in
  the item folder (`WebPathResolver`). A request the item folder answers is never passed on, and
  neither is one it refuses. Nothing else of the preset's folder can be named: not its
  `project.json`, not a file beside `files/`.
- **Nothing escapes either root**: `..` in any spelling, absolute paths and encoded separators are
  refused before either folder is looked at; a symbolic link inside the preset's `files` that
  leads out of that folder is refused, wherever it points (also into the preset's own folder);
  a `files` that is itself a symbolic link is no root at all. Read only, `GET` and `HEAD`.
- **For a wallpaper that is not a web page** `presetRoot` is accepted, saved and serves nothing
  (a client sends what is saved for the wallpaper whatever its kind). A folder that is not there
  refuses a `set` with `not-found`; at a restore and in a playlist item it is noted in
  `wallpaper.issues` and the wallpaper shows without it.
- **`renderer.web.files`** counts the page's requests: `answered`, `unanswered`, those under
  `files/` (`underFiles`, `underFilesUnanswered`), whether a preset stands behind the item
  (`presetRoot`) and how many files came from it (`fromPreset`). Every request is one or the
  other: not found, refused, a method other than GET and HEAD, and a range behind the end of
  the file (416) are `unanswered`.
- **Since round 2 of 1.0.0** a preset's `file` and `directory` values reach the page, the
  page's `file:///` addresses for them are turned into the item scheme, and `directories/` is
  served like `files/`: section "Round 2 of 1.0.0", "A preset's files and folders reach the
  page", with the measurement on his library before and after.

### The Wallpaper Engine web API, as implemented

Checked against the official documentation (docs.wallpaperengine.io: "User Properties", "FPS
Limiter", "Audio Visualization", "Media Integration") on 2026-11-18.

- `window.wallpaperPropertyListener.applyUserProperties(properties)`
  - When the page has loaded (`load` of the main document), it is called once with **every**
    declared property. `properties` is an object keyed by property name; each entry is that
    property's own object from `project.json` (`type`, `text`, `order`, `min`, `max`, `options`, ...)
    with `value` set to the value in force. So a page reads `properties.speed.value`, as the
    documentation shows. Colours arrive as `"r g b"` strings with components from 0 to 1, sliders as
    numbers, checkboxes as booleans, combos in the type of the option, text as strings.
  - After each successful `set-properties`, it is called with **only the properties whose value
    changed**, in the same shape.
  - The listener must exist when the page has loaded (the documentation tells authors to create it
    at the top level of a script). A page that creates it later is looked for every 250 ms for 10 s;
    after that its properties are not handed over and the log says so. `set-properties` on a page
    without `applyUserProperties` fails with that reason and changes nothing.
  - An exception thrown by the listener is caught and logged; the other callback is still called.
- `window.wallpaperPropertyListener.applyGeneralProperties(properties)`: called once, together with
  the first `applyUserProperties`, with `{"fps": 30}`: the option `fps` of the wallpaper (the
  frame rate of the resource policy unless it was set), and again when the option changes. The
  documentation describes `fps` as the user's frame-rate limit, which the page applies itself;
  the agent also holds the page's animation frames to it (section "Playback options").
- `window.wallpaperPropertyListener.setPaused(isPaused)`: called with `true` whenever the pause
  policy holds the wallpaper and with `false` when it continues. **Unconfirmed**: it is not on the
  documentation pages named above, and a web search on 2026-11-18 found no public source that shows
  Wallpaper Engine calling it. It is offered because the pause has to reach the page somehow; a page
  without it is held all the same (see "Pause").
- `window.wallpaperRegisterAudioListener(callback)` (increment 6): every function registered
  is called with a plain array of 128 numbers, left bands 0–63 and right 64–127, 0 to 1, at most
  30 times a second while the page plays, through the courier (no user gesture); section "Audio
  response".
- **Accepted, remembered and never called**: `window.wallpaperRegisterMediaStatusListener`, `...MediaPropertiesListener`,
  `...MediaThumbnailListener`, `...MediaPlaybackListener`, `...MediaTimelineListener`, and
  `window.wallpaperRequestRandomFileForProperty`. The page can call them without an error; the
  callbacks are kept and never invoked, because feeding silence or an empty media session would be
  pretending. The status lists every one the page called under `api.requestedUnsupported`.
  `window.wallpaperMediaIntegration` exists with `PLAYBACK_STOPPED`, `PLAYBACK_PLAYING` and
  `PLAYBACK_PAUSED` (0, 1, 2: our numbering; the documentation names the constants but not their
  values; no event that would carry them is ever delivered).
- **Not implemented**: `userDirectoryFilesAddedOrChanged` and `userDirectoryFilesRemoved` are never
  called (directory properties cannot be set), and `file` properties are not handed out as files.
  The media integration's data is never produced.

### Network

Outside network access is **off by default** and is switched on per wallpaper with `allowNetwork`
in `set` (`driftglassctl set ... --allow-network`). It is saved and restored with the wallpaper.

While it is off, five things are in force together:

1. A compiled `WKContentRuleList` that blocks every load whose URL starts with `http://`,
   `https://`, `ws://` or `wss://`.
2. A `Content-Security-Policy` header on every file of the item:
   `default-src 'self' dgitem: data: blob: 'unsafe-inline' 'unsafe-eval'; form-action 'self' dgitem:; base-uri 'self' dgitem:`.
   What the item brings itself keeps working. Each request it stops raises a
   `securitypolicyviolation` event, which a script in a separate content world (the page cannot read
   or change it) counts by host name: `network.blockedRequests` and `network.blockedHosts`.
3. The navigation delegate refuses `http` and `https` loads of frames.
4. `RTCPeerConnection` and its relatives are removed from the page and every frame: a peer
   connection reaches TURN and STUN servers outside of anything the first two parts see (measured,
   `NOTES.md`).
5. The wallpaper's data store gets a proxy configuration (the public
   `WKWebsiteDataStore.proxyConfigurations`) that sends every connection to a listener of the agent
   on 127.0.0.1, which writes down the host it was meant for, answers 403 and closes. Whatever gets
   past the other parts ends there instead of at its host, and no name is looked up for it. It is
   counted as `network.strayConnections` and `network.strayHosts`. **Not every host goes through
   it:** WebKit never sends loopback addresses to a proxy, and whether it sends the Mac's own LAN
   address depends on the network (measured: on 2026-11-18 a fetch with the proxy alone reached a
   server on that address; on 2026-11-26, on a phone's hotspot and on a home network, the proxy
   caught it). Whether other hosts of the local subnet are exempt was not tested. Against those
   addresses the first four parts stand alone.

What `network.blockedRequests` counts is the page's own `securitypolicyviolation` events in the
document and its frames. Requests stopped in a worker, and requests in a frame that does not inherit
the policy (a `data:` frame) and is stopped by the rule list alone, are stopped but **not counted**
(the review measured both: nothing arrived, the count did not move). A wallpaper that only reaches
the network from a worker therefore shows 0 blocked requests.

If the rule list or the proxy listener cannot be set up, the page is not loaded at all (the `set`
fails with the reason): the block never fails open.

With `allowNetwork` the wallpaper loads from the network like a browser page, but still cannot
navigate away from its item, open windows or download (section "Isolation").

Which routes were tried and what each part stops: `NOTES.md`, "Network routes".

### Isolation

- **Storage**: each wallpaper has its own persistent `WKWebsiteDataStore`, made with
  `WKWebsiteDataStore(forIdentifier:)`. The identifier is derived from the run-time directory and the
  item key, so localStorage, IndexedDB and caches of one wallpaper are invisible to another, the same
  wallpaper finds its data again after a restart, and an agent with another run-time directory (a
  test) never opens the stores of the real one.
- **Navigation**: the page may move inside its own item. Navigating the main frame anywhere else
  (another origin, `http`, `mailto:`, `steam:`, any other scheme) is refused, with or without the
  network, by the navigation delegate and, before it even starts, by a `navigate` listener of the
  Navigation API in the separate script world (`network.navigationGuard`). Refusals are counted by
  host: `network.refusedNavigations`, `network.refusedHosts`.
- **Clicked links**: WebKit opens a TCP connection to a clicked link's host before it asks the
  navigation delegate (measured; nothing is sent on it). So the separate script world also listens
  for `click` in the capture phase on `window` in every frame and cancels the click of an `<a>` or
  `<area>` whose address leaves the item, before the link's own activation runs: such a click opens
  nothing (measured, also against the Mac's own LAN address) and is counted as a refused navigation.
  A link that is not in the document (`a.click()` on a detached element) delivers its click to
  itself alone, so the listener cannot see it: that click still opens a bare connection, which for
  a host other than loopback and the Mac's own address ends at the dead-end proxy.
- **New windows**: `window.open` returns `null`; links with `target="_blank"` are refused.
- **Downloads**: refused (download attribute, and responses WebKit cannot show).
- **Camera, microphone and screen**: `getUserMedia`, `getDisplayMedia` and the old
  `navigator.getUserMedia` reject at once with `NotAllowedError` (the same script, in every frame,
  before the page runs; since 0.10.0); the UI delegate's deny stays behind it. WebKit's own answer
  depends on the privacy state of the process and could stay unanswered (2026-12-02, a test process).
- **Location**: `navigator.geolocation` answers every request with `PERMISSION_DENIED` (a script put
  into every frame before the page runs); CoreLocation is never asked.
- **File picker**: an `<input type=file>` gets no files.
- **Sound**: muted by default; media with sound then needs a user gesture to start, which a
  wallpaper never gets (next point). `--sound` lets media play with sound.
- **No user gesture**: WebKit runs a script that the application evaluates
  (`evaluateJavaScript`) as if the user had just clicked, and with it every function of the page
  that runs inside: a listener of an event the script dispatches, the page's property listener,
  a getter or an array method the page put in the way. Such a function is "activated" and may do
  what WebKit keeps for a real click: start sound in a muted wallpaper, write the clipboard, ask
  for a share sheet. Measured on this Mac (NOTES.md, "W3"): a `mousemove` dispatched that way
  reports `navigator.userActivation.isActive` true and its `audio.play()` is not refused; that is
  how the pointer was forwarded from increment 2 until the review of the finishing round, and how
  the clicks of this round were first sent. WebKit has no public switch for it, so since that
  review **nothing is evaluated in a wallpaper's page at all** (`WebCourier.swift`): a script in
  the separate script world asks the agent for work through a message handler that exists in
  that world only, and gets the answer when there is some (the reply to a script message
  resolves a promise, which is no gesture). The work is one of ten fixed operations with JSON
  values, never script text. Pointer events are dispatched from that world; what needs the
  page's own objects (its listener, the playback script) goes on to a function in the page's
  world over a `MessagePort` the two scripts exchange before any script of the page runs. In
  everything the agent makes a page run (`mousemove`, `mousedown`, `mouseup`, `click`,
  `applyUserProperties`, `applyGeneralProperties`, `setPaused`, and code a page plants where a
  status read passes) `isActive` and `hasBeenActive` are false and `audio.play()` of a clip with
  a sound track is refused (`WebClickTests.nothingTheAgentSendsToThePageIsAUserGesture`; the
  same test shows that an evaluated script would be seen as a gesture). Not run: the clipboard,
  the share sheet and any other gated interface itself (they would have touched the owner's
  clipboard or screen); they hang on the same gesture state. The page's own world still has no
  message handler (`window.webkit.messageHandlers` has nothing for it; tested), and an answer
  from the page's world is accepted only for a question that was sent there, once.

### Pause

The same pause policy as video (`occluded`, `locked`, `display-asleep`, `system-asleep`,
`session-inactive`, `user`). When it holds a web wallpaper the agent:

1. calls `setPaused(true)` on the page's listener,
2. suspends all media of the page (`setAllMediaPlaybackSuspended`),
3. hides the web view; **only when the owner can see the window** (the only reason is his own
   `pause`) it first takes a picture of the page and puts it into the layer behind the web view.

A hidden web view gets WebKit's own treatment of a page that is not visible: the document reports
`hidden`, `requestAnimationFrame` stops and timers are slowed to about one per second (measured,
`NOTES.md`). That is what WebKit already does by itself when the window is not composited (a
full-screen Space in front); hiding the view makes the same happen for a pause the window server
knows nothing about (a `pause` request while the desktop shows), even for a page that ignores
`setPaused`. Resuming reverses the steps; the picture is removed 0.25 s later.

**The picture.** It costs one display-sized bitmap (about 21 MB measured in the web content
process), so it is kept only while it can be seen. While the desktop is covered, the screen is
locked, the display or the system sleeps or another session is active there is none
(`keepPicture: false`). When the need changes during a hold (the owner paused, and the desktop
shows again; or it is covered again) the session tells the renderer, which takes the picture then
(the web view is shown for the moment the snapshot takes; the page stays told it is paused) or
drops it.

**Work that does not stop.** WebKit slows the page's own timers when it is hidden, but not those of
a dedicated worker (the review of increment 2 measured 83 ticks/s and 48 % of a core from a
worker while held). Since the review of the finishing round that figure belongs to the past for a
page that is merely held: WebKit suspends the web content process of a page nobody sees, worker
included, about half a second into the hold, unless something keeps it awake, and what kept it
awake then was the agent itself, whose every evaluated script WebKit took for activity of the
user. The agent evaluates nothing any more ("Isolation", "No user gesture"), and a question it
asks wakes the process only for the answer. Measured with the same worker (6 ms of work every
10 ms): 0.36 s of CPU in the first 3 s of a hold and 0.01 s in the next 3 s in the renderer's
test; through a test agent, 0.19 s in 12 s held and 0.69 s in 87 s held (two watchdog rounds and
three status requests in that time), health `ok` throughout. The budget below stays for a
process that WebKit does not suspend.
`renderer.held` reports what the page's own web content process used since the hold began. When a
wallpaper is held without a picture for at least 8 s and its process used more than 5 % of a core
on average (`HeldBudget`), the session **unloads** it: the renderer is torn down (its process
ended), the window stays black and ordered in, `wallpaper.unloaded` gives the reason, and the
wallpaper is loaded again as soon as it has to be seen (it plays, or the owner's pause becomes
visible). Its storage persists; its page starts from the beginning and gets its properties again
(changed ones included: `set-properties` on an unloaded wallpaper is accepted and applied at the
reload). The check runs 10 s after such a hold begins and then with the watchdog. A held page
measured 0.0 to 0.2 % of a core, so ordinary pages are never unloaded.

### Pointer

While a web wallpaper is playing (so only while its window is visible), the agent reads the cursor
position 30 times a second with `NSEvent.mouseLocation`: no Accessibility or Input Monitoring
permission, no event tap, nothing taken from other applications. When it has moved and is over the
display, a `mousemove` event is dispatched in the page at the element under it, with `clientX`,
`clientY`, `screenX`, `screenY` (page coordinates in points) and `movementX`, `movementY`. It bubbles
like a real event but is synthetic: `event.isTrusted` is false and it does not drive `:hover`. It
is dispatched from the separate script world and is no user gesture for the page ("Isolation").
`web.pointerEvents` counts the positions sent; a page that is busy gets the newest position, not
every one in between. A page whose process has ended is sent none. Not verified on a visible
desktop (`NOTES.md`).

A click on the desktop reaches the page as `mousedown`, `mouseup` and `click` at the element under
the pointer, and `web.clickEvents` counts them: section "Clicks on the desktop".

### Health

Every 30 s (and after wake, unlock, a Space change) the page is asked for a sign of life with a 5 s
limit (the operation `alive` of the script in the separate world, which a page whose process
hangs never gets to). One unanswered check reports `unresponsive`; the second in a row marks the renderer `failed`,
and the session rebuilds it. A web content process that ends is a failure too. `status` asks the page
and the helper processes for fresh figures within 0.5 s before every reply.

- **Rebuilds are limited**: at most 2 within 10 minutes per display. A third failure in that time
  stops the wallpaper: the window is hidden so the system wallpaper shows, and the display's `error`
  says "the wallpaper failed again after 2 rebuilds within 10 minutes (...)". The saved choice
  stays, so the next `set` or agent start tries again; a `set` also starts a fresh allowance.
- **The page's process is ended with its renderer.** WebKit does not end a web content process
  whose page hangs when the web view goes away: it keeps running, a busy loop at full speed, until
  the page lets go (measured by the review). When the page loads, the renderer finds its own web
  content process (`web.contentProcess`): one with the agent's Launch Services name that did not
  exist before the web view was made and that no other live renderer claimed; renderers do this one
  at a time. At teardown that process is ended with `SIGKILL` at once if the page missed a health
  check, and otherwise when it is still there after 2 s and then uses more than half a core in one
  of up to five spans of 2 s (so 4 to 12 s after teardown; until the review fixes of increment 9
  one span only, which a loaded Mac once missed). A span while another renderer is finding its own
  process does not count. The signal goes only to that pid with that start time and WebKit's web content executable of
  the same user. When the process could not be told apart, it is not ended and the log says so.
- Nothing that waits for the page keeps the web view alive: questions to the page hold the
  renderer weakly, teardown ends every question that still waits and answers the page's own
  request for work, and the pause snapshot uses a completion handler without a reference to the
  view.
- The agent's questions reach the page as answers to the page's own request for work, and WebKit
  does not wake a suspended web content process for an answer (measured: a question asked after
  7 idle seconds got no answer within 2 s, three times in a row). Every hand-over is therefore
  followed by a request of the agent's own to the page's process that changes nothing
  (`requestMediaPlaybackState`), which does wake it: the same question is then answered within
  10 ms (`aPageThatWasLeftAloneForSecondsStillAnswers`).
- A page that loads itself again (`location.reload()`, a link to another page of the item) is
  reached as before: every document's script asks for work under a name of its own, the agent
  serves the newest and tells any other to stop (the document before can still ask once after
  it was replaced; measured), and what the old document was asked and never answered is given
  up at once.

### Resource figures

`renderer.processes` lists the WebKit helper processes with role (`web-content`, `gpu`,
`networking`), pid, physical footprint and CPU time. WebKit starts its helpers through launchd, so
they are not children of the agent, and its public API does not name them. They are found by the
name WebKit registers for each with Launch Services ("driftglass-agent Web Content", "...
Networking", "... Graphics and Media"), restricted to WebKit's XPC services of the same user
(`attribution: "launch-services-name"`). Two programs with the same process name could not be told
apart this way. The GPU and networking helpers are shared by every web view of the agent. Measured
figures: `NOTES.md`.

### Scale

The web view draws at the window's backing scale (2x on this Mac): the layer-scale cap of the video
layer does not reach it, and there is no public way to render a `WKWebView` at a lower resolution.

## Scene wallpapers

A scene wallpaper is an item folder of kind `scene` (a `scene.pkg`, or a loose `scene.json`). The
agent does not render it: it starts a **scene host**, a separate process that renders the scene
into `IOSurface`s, and shows those frames in a layer of the wallpaper window
(`Sources/AgentRenderers/SceneRenderer.swift`, on `SceneHostClient` and `SceneSurfaceLayer` of
`Packages/SceneHostKit`, whose README is the protocol). No engine code is linked into the agent.

### Engines and where things are found

- **The registry** (`SceneEngines.all` in `Sources/AgentCore/SceneEngines.swift`) lists every
  engine the agent knows, in the default order of preference: `wm`, then `mirage`. Nothing else
  in the agent names an engine. Which of them shows a scene: the next section.
- **The host executable** of an engine is looked for, in this order: the path in
  `DRIFTGLASS_SCENEHOST_<ENGINE>` (`DRIFTGLASS_SCENEHOST_WM`, `DRIFTGLASS_SCENEHOST_MIRAGE`); `driftglass-scenehost-<engine>`
  next to the agent executable (inside the app bundle that is `Contents/Helpers/`); the same name
  in `<run-time directory>/hosts/`. Not found: code `scene-host-missing`, and the text says where
  it looked. A variable that names nothing usable is an error, not a reason to look further.
- **The Wallpaper Engine base files**: `<run-time directory>/library/base/assets` (where LibraryKit
  puts them), or the folder in `DRIFTGLASS_ASSETS`. Absent: code `assets-missing`, "the Wallpaper
  Engine base files are not in the library yet: ...". The check is made for every scene, also one
  that would need nothing from the assets.
- **Frame size and rate** come from the display's `RenderTarget` (on this Mac 2559x1664 pixels:
  1470x956 points at the capped scale 1.7406) and the wallpaper's options: the frame rate is the
  option `fps` (30 unless set), the size depends on the option `scaling` and on the scene scale
  (section "Playback options", "Scenes"). A size larger than the host accepts (`hello` says
  2560x1664 for both hosts) is scaled down to fit, keeping its shape.
- **Files**: the engine's cache is `<run-time directory>/cache/scenehost/<engine>/`, the scripts'
  storage of an item `<run-time directory>/storage/scene/<item key>/` (the item key as for web
  wallpapers: the folder name inside `library/items/`, otherwise `path-` and a digest of the path).
  The host's standard error is not kept; what it says as `log` events goes into `agent.log` (the
  first 40 lines of each host).

### Which engine shows a scene

- **The order of preference** is `SceneEngines.all`, one line: `wm` first, `mirage` second. `wm`
  needs a quarter of the memory on the synthetic scenes and its engine covers more of the
  format; both are facts about scenes written for the tests, and the order is to be decided
  again when real scenes can be compared. `DRIFTGLASS_SCENE_ENGINE_ORDER=mirage,wm` gives another
  order (an engine that is not named is not used under `auto`; a name that is not registered is
  a usage error at start). `DRIFTGLASS_SCENE_ENGINE=mirage` names exactly one engine, without
  fallback. `state.sceneEngines` (`driftglassctl engines`) lists the order in force with each
  engine's host executable, looked up for every reply.
- **`set` takes `engine`**: a registered name, or `auto` (the default). The request is saved
  with the wallpaper and reported as `wallpaper.engine`; a restore and a rebuild go through it
  again. A name that is not registered, or whose host executable is not there, answers
  `scene-host-missing`.
- **With a name, only that engine is used.** Its failure is the failure of the request.
- **With `auto`, the engines that have a host are tried in order.** When one cannot show the
  scene, the next one is started: the host cannot be started or ends at once (a binary that
  cannot run on this Mac), the load fails, the host dies, hangs or passes its memory limit, or
  no first frame arrives. `renderer.scene.engine` is the engine that shows the scene, and
  `renderer.scene.tried` lists `{"engine","code","error"}` for the others, in the order they
  were tried. An engine of the order that has no host executable is listed there too, with
  `scene-host-missing`: it was not tried, and someone who expected it can see why. When every
  engine fails, the reply has the code of the first failure and the texts of all.
- **A load with defects is compared once.** The engines differ in what they do with a part they
  cannot build (one leaves the object out, the other draws a plain rectangle in its place), so
  under `auto` a load that reports issues or unresolved files is a weak success: the next engine
  is loaded too, the load with fewer defects is kept (issues first, then unresolved files; the
  earlier engine on a tie), and the host of the other one is ended before a frame is shown. The
  first host waits paused and unseen while the second loads, so for the length of one load two
  hosts exist, each under the memory limit; two never stay. The engine that is not kept is in
  `tried` with the code `scene-incomplete` and what it reported. A second engine that fails its
  load is in `tried` with its own code, and the first is kept. (When the first one's host died
  while it waited and the second fails too, nothing is left: both are failures, and the next
  engine of the order is tried or the request fails with both texts.)
- **The outcome is remembered per item**: `sceneOutcomes` in `agent-state.json`, by item key,
  with the modification time of the item's scene file (`scene.pkg`, or the loose scene file).
  The next `auto` load of that item starts the remembered engine first and compares nothing;
  `tried` still says what the other engine reported, with the day of the comparison. A rebuild
  of the renderer (a host that died) does the same: the wallpaper a display keeps was planned
  before the comparison, so the renderer factory looks the outcome up again
  (`AgentController.makeRenderer`, `recall`). A scene
  file that changed is compared again. Only a comparison is remembered: an engine that failed
  outright is tried again at the next load.
- **An outcome belongs to the hosts it was found with** (since 0.5.0, review of increment 5).
  It records `hosts`: for every engine of the order that has a host, the size and modification
  time of that executable (`SceneEngines.hostIdentity`). At the next `auto` load the outcome is
  used only when every engine still has the same host file; otherwise (a host was replaced by an
  update or a build, an engine came or went, or the outcome was written by an agent before
  0.5.0 and has no `hosts`) it is dropped and the engines are compared afresh. A `set` that
  names an engine drops the item's outcome too, so that going back to `auto` compares afresh.
  The log says so each time (`what was remembered about its engines is dropped (...)`).
- **Fallback happens at load time only.** An engine that fails after it showed the scene is
  rebuilt within the rebuild limit (2 in 10 minutes) starting with the same engine. When the
  limit is reached under `auto`, the next engine gets one try before the display gives up;
  `renderer.notes` then says `the scene engine wm failed again after 2 rebuilds (...); the scene
  is shown by the engine mirage instead`. With a named engine the display gives up as before.
- **What a person reads.** `renderer.scene.choice` is one sentence: `the scene is shown by the
  engine mirage: wm could not show it (the scene did not load: ...)`, or `...: wm is not
  installed`, or `...: wm loaded the scene with 2 issues and 1 unresolved file (...); mirage
  loaded it with 0 issues and 0 unresolved files and shows it`. It is also a line of
  `renderer.notes` when an engine failed or was compared (not for an engine that merely has no
  host), and `driftglassctl status` prints it with one line per entry of `tried`. The log has
  `the scene engine wm cannot show this scene: ...; trying mirage` and `compared: mirage is
  kept; wm: ...`.

What is known today about where the two engines differ at load (`Packages/SceneHostWM/README.md`,
"What differs"), each with a test in this package: one layer whose texture is missing fails the
whole load on `wm`, and `mirage` plays the scene without that picture (a fallback); a
`project.json` without `type` is a scene for the agent's resolver and is refused by **both**
engines (the failure of the request, with both texts); a broken shader is a plain rectangle on
`wm` and a missing object on `mirage`, an issue on both (a comparison).

**With an assets folder that lacks the stock files, every scene is compared.** `wm` reports the
stock bloom materials it does not find as issues, `mirage` the stock script modules as
unresolved files, also for a scene that uses neither. That is the state of the tests (an empty
folder stands for the assets) and it would be the state of a damaged base installation; with
the real folder a healthy scene loads clean. Seen in the tests of this package: `dg-synthetic`
under `auto` is then kept by `mirage` (0 issues and 4 unresolved files against 4 issues and 4
unresolved files).

### The second host's own limits

The `wm` host ends itself with a fatal error and exit status 1 in two cases, and says which.

- **Its memory budget.** A host that stays above its own budget for 3 s gives the scene up
  (`the scene host used N MB of memory for 3 s, more than its budget of 1024 MB; the scene is
  given up`). The agent sets that budget (`--footprint-budget`, the registry entry's
  `budgetOption`) to **two thirds of its own limit**: 1024 MB for the default 1536 MB, and it
  follows `DRIFTGLASS_SCENE_MEMORY_MB`. The two do different things and stay in that order. The
  host's budget is the polite one: it waits three seconds, and the reason arrives in the host's
  own words. The agent's limit is the hard one: read twenty times a second and enforced at once
  with a kill, for a script that takes gigabytes in a second, where a host is in no state to say
  anything. A scene between the two (a steady 1.2 GB) is given up by the host; one that runs
  away is killed by the agent before the host's three seconds are over.
- **An engine that does not stop.** When the engine does not stop a scene within 5 s
  (`--stop-timeout`: at an unload, a new load, a failed load), the host ends. That is inside
  the 10 s the agent's client gives a request, so the host's reason arrives before the client
  would kill it as unanswered; the agent passes nothing for it.

For the agent both are a host that is gone, with the reason in its text (`the scene host fatal
error: the scene host used ...`): before the first frame a failure of that engine's load (under
`auto` the next engine is tried), afterwards a failure of the renderer (rebuilt, and then the
rule above).

### The load result

`set` answers after the host has loaded the scene **and its first frame is in the window**.

- A load that would draw nothing is a failure: code `scene-load-failed`, and the text carries the
  host's reasons (`the scene did not load: the scene produced nothing: none of its 1 drawable
  object(s) could be built (...)`). The host process is ended; nothing is shown.
- A partial load succeeds. `renderer.scene.issues` lists what is missing or failed (`kind [object
  id]: message`), `renderer.scene.unresolved` the resource paths found nowhere, and
  `renderer.notes` says how many. Lists are cut at 60 lines.

### The host does not live as long as the wallpaper

A scene host costs 120 to 480 MB and more (measured on synthetic scenes; `NOTES.md`), this Mac
has 8 GB, and its owner works in full-screen Spaces where the wallpaper window is not composited.
Ending it gives all of that back for about 8 MB in the agent (the kept picture); starting it
again took 0.06 to 0.32 s to the first new frame for the synthetic scenes at 2559x1664 (release
builds, window not composited; a real scene will take longer, how much is not known).

| State of the wallpaper | The host | The window shows |
|---|---|---|
| Playing | runs | its frames |
| Held with a picture: the owner paused it and can see it (`pauseReasons` is `user` alone) | paused, with its surfaces | the last frame, at full size, for as long as the pause lasts |
| Held without a picture (covered desktop, lock, sleep, another session), up to the threshold | paused | the last frame (nobody sees it) |
| The same for longer than the threshold (20 s; `--scene-idle`) | **ended**; its surfaces are let go | a small picture of the last frame (longer side 1280 pixels, about 4 MB) |
| It has to be seen again | a new one is started and loads the scene with the scene clock where the last frame left it | the small picture until the first new frame arrives, never black |

- `renderer.scene.host` is `starting`, `running`, `paused` or `ended`; `hostPid` and
  `footprintBytes` are 0 while there is no host; `hostStarts`, `hostEndsWhileHeld` and
  `lastStartSeconds` (from "has to be seen" to the first new frame) say what happened. An ended
  host is not a failure: `health` stays `ok` and the wallpaper stays chosen.
- When the owner's pause becomes visible after the host was ended (he paused, the desktop was
  covered for a while and shows again), a host is started to draw a full frame and is then paused.
- The scene clock continues across hosts (`time` of the `load` request). What an engine keeps
  inside a scene (particles, script variables) starts afresh with each host.
- **The held budget** of web wallpapers applies too: a host that uses more than 5 % of a core
  while it is held without a picture for 8 s is ended by its renderer at once (`shedHeldLoad`),
  with the picture kept, instead of the session unloading the renderer to a black window.
- **Not in the middle of a load.** While a scene is being loaded again in its host (a property
  or the sound that only a load can change) and until the first frame of that load is shown, the
  host is not ended for idleness, and the threshold starts again afterwards. (Over the held
  budget in that moment the session unloads the renderer as a whole, and the request that was
  waiting answers with an error.)

### Properties, pointer, size

- **User properties** go to the host with the load, and `set-properties` hands changes to the
  running scene. When the host answers that the engine took a value but cannot show it in a
  running scene (it reads that binding only while it loads), the agent loads the scene again in
  the same host process, with the clock kept, and `renderer.notes` says so: `the scene was loaded
  again to apply "tilesize": the engine reads this property only while it loads a scene`. While
  the host is ended, changed values are kept and are in the next start. Values changed while the
  wallpaper is paused with a picture show when it plays again.
  **While that load runs, nothing else is sent to the host.** A pause, a resume, a lock or a new
  display size that arrives meanwhile is carried out when the first frame of the new load is in
  the window (so a wallpaper paused during the load is paused on a picture of the new load). A
  load that fails refuses the request as a whole: the reply says `nothing was changed`, the
  values the next host loads are the ones from before, and the renderer is rebuilt. A scene that
  was loaded again and shows no frame of the new load within 5 s is a failure too.
- **Pointer**: the same 30 Hz reading of `NSEvent.mouseLocation` as for web wallpapers, only while
  the scene plays, sent to the host as a position between 0 and 1 from the top left.
  `renderer.scene.pointerEvents` counts. A host that lists `buttons` is also sent the left mouse
  button of a click on the desktop (section "Clicks on the desktop"); any other host is always
  told that none is down.
- **Size**: when the display's `RenderTarget` changes, the host is asked to `resize` (clock,
  properties and pause state are kept; no new process).

### Failures

A host that exits, crashes, stops writing lines (hung), does not answer a request, or breaks the
protocol is ended by `SceneHostClient` and becomes the renderer's `failure` with the reason, for
example `the scene host crashed with signal 9` or `the scene host hung: no line for 5.3 s, killed`.
The renderer tells the session at once (it does not wait for the 30 s watchdog), and the session
rebuilds it within the same limit as for web: at most 2 rebuilds in 10 minutes, then the wallpaper
is stopped with the reason in the display's `error`. The last frame stays in the window until the
rebuild.

**The memory of a host is limited.** A scene script can allocate without end, also while the
scene loads (the engine runs the scripts for its first frame before it reports the load, and the
client allows a load a minute of silence): measured in the review of this increment, such a
script grew the mirage host to 25 GB in 28 s on this 8 GB Mac before the kernel chose a process
to kill. `SceneHostClient` now reads the host's physical footprint twenty times a second while
the host may be working (four times while it is paused) and kills a host above the limit:
1536 MB, or `DRIFTGLASS_SCENE_MEMORY_MB`. The reason is in the reply of
the `set` (`error [renderer-failed]: the scene host is gone: used 1612 MB of memory, more than
the 1536 MB a scene host may use, killed`) or, for a scene that was playing, in the renderer's
`failure`; a scene that does it every time is stopped after the two rebuilds like any other
failure. Between two readings a host can pass the limit by what it allocates in 50 ms (such a
script takes gigabytes per second; SceneHostKit README, "Memory limit"). A script that loops
without allocating is not stopped by this: it is ended as hung after 5 s of silence while the
scene plays and after 60 s while it loads.

**Requests reach the host in the order they are made.** `pause` and `resume` are queued for the
host at once (`SceneHostClient.post`), not each in a task of its own: two policy events in one
turn of the run loop used to be able to arrive reversed and leave the host paused behind a
renderer that believed it was playing.

**A host that is alive and shows nothing.** A host that should be playing, still answers and
writes its lines, and has shown no frame for 10 s (for example because every frame fails in the
engine) becomes the failure `the scene host has shown no frame for 10 s although the scene
should be playing`, looked at with every `stats` line of the host and by the session's watchdog.
A host that is held is never judged this way.

**A scene in which nothing changes is not that.** The `wm` engine draws on demand: a scene that
stands still publishes one frame and then none, and costs next to nothing that way (figures in
`NOTES.md`). Its host counts the ticks on which the engine ran and found the picture unchanged
(`unchanged` in its `stats` lines), and the rule above takes a count that grows for a sign of
life, like a frame. `renderer.scene.still` is true then, `unchangedTicks` is the count, `fps` is
0 and `health` stays `ok`. A host whose frames fail counts nothing as unchanged and is still
failed. The host is not told to draw every frame instead (it could be, with `--every-frame`):
that would cost a full frame thirty times a second for a picture that does not change.

**A surface held from outside.** A host draws only into a surface nobody has marked in use. Its
pool has three, the layer marks two, and a screen capture of the wallpaper window keeps the one it
captured marked: measured, one capture stopped a scene for good (`NOTES.md`). The renderer
notices that the pool has been exhausted for half a second while the scene should play and gives
up the layer's mark on the frame before the current one; if that is not enough within 3 s it asks
the host for a new pool. `renderer.scene.poolReliefs` counts both. A capture then costs about a
second and a half of standing picture (measured on a window that was not composited) instead of
the wallpaper. The layer takes its second mark again when things have been fine for 30 s **and**
that leaves the host a surface (`SceneHostStatistics.surfacesInUse`): a capture keeps the surface
it took until it sees another, and taking the mark back while it still has one stalled the scene
a second time half a minute after a single capture (seen once in the review).

**No host outlives the agent.** A host exits when its standard input closes and when its parent
process ends (SceneHostKit README, "Rules for the host"), so it leaves when the agent quits, is
killed with `SIGKILL` or crashes. Both mechanisms need the host's cooperation. When the agent
ends on request (quit, SIGTERM, SIGINT, the menu) it does not rely on that: after its renderers
are torn down it asks every host that is still there to end, waits up to half a second, and
kills what is left with `SIGKILL` before it exits (`SceneRenderer.endAllHosts`; the log then
says `1 scene host(s) did not end when asked and were killed`). For an agent that is itself
killed, see "Known limits".

### The status block

```json
"renderer":{"kind":"scene","health":"ok","notes":[],
  "processes":[{"role":"scene-host","pid":4711,"footprintBytes":165281464,"cpuSeconds":0.71,"ageSeconds":12.4,"attribution":"child"}],
  "scene":{"engine":"mirage","engineVersion":"a0c3335+driftglass.2","hostPid":4711,"frames":371,"fps":30.01,"gpuMs":0.57,
           "footprintBytes":165281464,"issues":[],"unresolved":[],
           "host":"running","width":2559,"height":1664,"frameRate":30,"sceneTime":12.37,"hostStarts":1,"hostEndsWhileHeld":0,
           "idleSeconds":20,"lastStartSeconds":0.41,"showsKeptPicture":false,"diagnostics":["..."],"drawableObjects":2,
           "layersBuilt":2,"pointerEvents":0,"skippedFrames":1,"droppedFrames":0,"itemKey":"path-9e2298df36796ebb",
           "poolReliefs":0}}
```

Added in the finishing round of increment 4 (capability `clicks`): `clickEvents` (clicks on the
desktop that went to the host whole: a press and its release, both sent to the same host with
the scene loaded as it was at the press) and `takesClicks` (true while the
host lists `buttons`; false for mirage, whose engine has no button input).

Added in increment 4 (all optional for a client): `requested` (what the `set` asked for),
`tried` and `choice` (section "Which engine shows a scene"), `still` and `unchangedTicks` (a
scene that stands still on an engine that draws on demand), `hostTakes` (the optional parts of
the protocol the host takes), `sceneWidth` and `sceneHeight` (the scene's own size, from the
engine), `scalingBy` (`layer`, `host` or `none`), `sceneScale`, `rate` (the rate the scene clock
runs at) and `minimumRate`, `maximumRate` (the engine's limits, when it has any). `width` and
`height` are the size of the frames, which is not always the display's (section "Playback
options", "Scenes"); `frameRate` is the option `fps`.

The first nine fields of `scene` are the ones of the contract and are always present: `engine`
(the registry name), `engineVersion` (from the host's `hello`), `hostPid`, `frames` (shown since
the wallpaper was set, over all its hosts), `fps` (over the last second; 0 while held), `gpuMs`
(mean GPU milliseconds per frame over the same time; 0 for an engine that does not measure it),
`footprintBytes` (physical footprint of the host), `issues` and `unresolved` (arrays of strings).
`wallpaper.position` is the scene clock. `renderer.held` is as for web wallpapers; its
`cpuSeconds` is absent while there is no host.

## Sound

`set ... --sound` (or `"muted": false`) shows a wallpaper with its sound; the default is muted.
`mute` (`driftglassctl mute` / `unmute`) changes it for the wallpaper that is showing, and the
value is saved with the wallpaper like the one given with `set`. What "without starting playback
over" means depends on what the platform allows:

| Kind | What `mute` does | Playback |
|---|---|---|
| Video | A muted video is a video-only composition (so that no audio device is opened), so the switch needs another player item: the looper is built again for the same file and the new item starts at the place in the loop the old one had reached. Whether it plays afterwards is what the pause policy asked for last, also when a pause or a resume arrived during the switch | Continues at its position; `loopCount` starts again at 0 |
| Scene, host with `setMuted` (mirage) | The host builds its sound player (unmute) or stops and releases it (mute) while the scene runs | Uninterrupted: same host, frames and clock go on |
| Scene, host without it | The scene is loaded again in the same host process with the new value and the clock kept; `renderer.notes` says `the sound was switched on by loading the scene again: the scene host cannot change it while the scene runs (...)` | Scene-internal state starts afresh |
| Scene whose host is ended | The value is kept and is in the next start | Nothing is started for it |
| Web | Whether media with sound may start is a setting of the web view's configuration, fixed when the view is made, and WebKit has no public call that mutes a running page: the renderer is made again and the page loads from its beginning; `renderer.notes` says `the sound was switched on by loading the page again: WebKit has no public call that changes the sound of a running page` | The page starts over; its storage and property values are kept; a pause request stays in force |

This table is about the owner's own switch (`mute`, `unmute`). A rule, the rule `audioOutput`
and the layout silence a wallpaper without it and never load anything again: see "Playback
rules" in the section on round 2 of 1.0.0.

A `mute` with the value already in force changes nothing. Without a wallpaper it fails with
`no-wallpaper`.

**A video switch that fails.** When the new player item cannot be made (the file is gone, the
player does not become ready within its limit), the looper is built once more with the sound as
it was and the video goes on from its place; the reply is the error, ending in `the sound is as
it was`. When that cannot be done either, nothing is left to show: the renderer reports the
failure `the sound could not be switched (...), and the video could not be opened again as it
was (...)` at once, and the session rebuilds it or, when the rebuild fails too, hides the window
with the reason in the display's `error`. A second `mute` while one is being carried out for the
same video answers `busy`.

## Audio response

docs/02-architecture.md, "Increment 6 contract", "Agent: audio response". Capability `audio`,
rule `audio`. Agent and driftglassctl 0.6.0.

**Demand.** A display asks for sound while its wallpaper plays (not paused, not held: covered,
locked, asleep; the renderer has not failed) and reads sound: a web page that registered an
audio listener (`WebRenderer.readsAudio`, true from the moment the courier hears of the
registration), or a scene whose host reported that it reads the spectrum
(`WallpaperRenderer.readsAudio`; the scene renderer answers from `stats.readsAudio` of the host
that shows the scene, and tells the session at once when it changes). Capture is wanted while the rule is on and a display asks, and for
3 s after the last one stopped asking (`AudioDemand`), so a playlist fade or a pause toggle does
not stop and start the tap. The rule off stops it at once. `wallpaper.readsAudio` per display,
`state.audio.demand` lists the displays that ask.

**Who captures: a helper application, never the agent.** macOS attributes a privacy request to
the responsible code of the process. A tool started by launchd (the agent) is its own
responsible code with no bundle to show in the prompt, and command-line tools are reported to
get silence instead of the system-audio prompt (Apple DTS in the developer forums, threads 756510
and 771601). An application started through LaunchServices is its own responsible code. So the
tap lives in `Driftglass.app/Contents/Helpers/Driftglass Audio.app`, whose executable is
`driftglass-audio` (a product of this package; the bundle, its Info.plist with
`NSAudioCaptureUsageDescription`, `LSUIElement`, the entitlement
`com.apple.security.device.audio-input` and the signature are made by `tools/build-app.sh`).
The agent binary itself has no audio entitlement and opens no audio device.

- **How it is started.** `NSWorkspace.openApplication` (`WorkspaceHelperLauncher`): a new
  instance every time, not activated, no recent-items entry, never as the agent's child (a
  child would make the agent its responsible code). Arguments:
  `--ring <run-time dir>/audio/pcm.ring --agent-pid <pid> --capture` for capture,
  `... --request-permission` for the permission request. The helper application is looked for
  in `Contents/Helpers/Driftglass Audio.app` of the application the agent belongs to
  (`AppBundleLocator`), or at `DRIFTGLASS_AUDIO_HELPER`.
- **The interlock.** Only an agent whose run-time directory is the application's own folder
  (`RuntimePaths.isDefaultLocation`: no `--runtime-dir`, no `DRIFTGLASS_RUNTIME_DIR`), that is
  the owner's agent under launchd, or one started with `DRIFTGLASS_AUDIO_ALLOW_REAL=1`, ever
  starts the helper or writes its files (`AudioInterlock`, `HelperController.mayStart`). Every
  other agent (every test, `tools/real-pass.sh`, the live scripts, the self-test) has the source
  `none`, or the synthetic one of `DRIFTGLASS_TEST_AUDIO`, never touches system sound and never
  makes macOS show a prompt. A run-time directory named explicitly counts as not the
  application's own even when it is the same path, and so does the application's folder whenever
  `DRIFTGLASS_RUNTIME_DIR` is set at all: a value that is set but not absolute (empty, relative)
  makes the agent refuse to start (status 64) instead of quietly becoming the owner's agent.
  `DRIFTGLASS_TEST_AUDIO` wins over system sound in every agent.
- **Its life.** The helper watches the agent's process (a dispatch source for its exit: it ends
  with the agent, also after a crash), reads the agent's wanted flag four times a second, runs
  the tap while it is set, writes its report once a second and at every change, ends when the
  agent writes `quit` (the agent's shutdown) and after 10 minutes without demand; between
  demands it keeps running with its device stopped. One capture helper per directory
  (`helper.lock`; a second one waits 2 s for the lock, then leaves). It is an accessory
  application without windows and never takes focus. The agent starts it again when it is wanted
  and gone; a start that fails, or a helper that reports nothing within 15 s, is `failed`, and is
  not tried again for 30 s. A helper that lives is never started a second time, also when it
  reports `failed` (permission denied, stall limit, a rebuild that failed): it keeps its pid,
  `state.audio.helper` is `failed` with the helper's own error in `lastError`, and the helper
  itself looks at the permission again every 5 s and starts its tap again. A permission-request
  helper ends with its answer, when the agent ends or writes `quit`, and after 300 s without an
  answer (outcome `failed` with the reason).
- **The link** (`RingHelperLink`). The ring header carries the agent's `wanted` flag (the helper
  reads it from there) and the helper's `helper_state` (`idle`, `capturing`, `failed`,
  `not-running` when it ended), `permission`, `error_code` (the OSStatus Core Audio answered, −1
  for a failure without one, 0 for none) and `helper_pid`; the agent takes the state and the
  permission from the header when it names the same process as the file. The words go through
  JSON files next to the ring, written in one piece (mode 0600): `helper-control.json`
  (`HelperControl`: `wanted`, `quit`, `agentPid`, `excludePids`, `serial`) from the agent, and
  `helper-status.json` (`HelperReport`: `pid`, `mode`, `phase` `starting`/`idle`/`capturing`/
  `failed`/`requesting`/`ended`, `permission`, `errorCode`, `error`, `osStatus`, `sampleRate`,
  `channels`, `frames`, `peak`, `rebuilds`, `requestOutcome`, `updated`) from the helper. A
  permission request writes `permission-request.json` instead and leaves the header alone. A
  helper that cannot open the ring reports through the files alone (`FileHelperLink`).

**Capture** (in the helper; `CaptureEngine` around `CoreAudioTap`, behind `TapBackend`): a
`CATapDescription` stereo global tap that leaves out the helper, the agent and the agent's scene
hosts that have an audio object (`excludePids`), private, unmuted; a private aggregate device
that carries the tap and nothing else (the tap in its tap list, drift compensation on,
auto-start; no sub-device and no main sub-device, so no stream of a real device, never a
microphone, is part of it; it runs on the tap's own clock; `open` reads the aggregate's active
sub-devices back and refuses to start one that holds any); an I/O procedure that copies the
tap's input buffers into the sink and does nothing else (no allocation, no lock, no Objective-C,
no logging; only the tap's buffers, the last ones of the list, are read, never buffers 0 and 1
by position; interleaved, mono and one-buffer-per-channel float32 layouts are copied into
interleaved stereo). The first stage followed Apple's sample and AudioCap with the default
output device as main sub-device; the review of 2026-11-28 found that this would take in the
microphone of a headset used as output (NOTES.md). A mono tap when the stereo one cannot be made or delivers one
channel. Teardown in reverse: device stop, I/O procedure, aggregate device, tap; a context whose
I/O procedure could not be destroyed is never freed. Around it:

- a denied permission captures nothing (`permission-denied`), and is looked at again every 5 s,
  so a grant in System Settings takes effect without a restart;
- `AudioDeviceStart` answering 268451843 (`MACH_RCV_TIMED_OUT`): everything is released (the
  device stopped first) and one fresh tap, aggregate device and I/O procedure are tried; a second
  timeout is `start-timeout`; other errors are not retried;
- a change of the default output device: one full rebuild 300 ms after the last change, for a
  running tap or one whose recovery is pending, never for a stopped one or one that waits for
  the permission; a rebuild that fails is tried again after 0.5, 1 and 1.5 s (a newer change
  replaces those tries), then `rebuild-failed`;
- a tap whose I/O procedure is not called for 3 s while the default output device runs
  (`kAudioDevicePropertyDeviceIsRunningSomewhere`; a healthy tap is called with silence too, an
  idle device calls nobody; the aggregate device no longer holds the output device, so this
  reads whether the system plays at all): a full rebuild, at most 3 within a minute; a fourth stall leaves the
  tap alone until the wanted flag changes (`stall-limit`);
- every failure ends in the helper's phase `failed` with a code and a text, never in a crash.

The helper's sink is a `PCMMeter` (it counts the frames and keeps the loudest sample for its
report) whose `next` is a `RingSink`: the ring of SceneHostKit's `AudioRingWriter`, which copies
into the mapping and publishes the count with one atomic store and a release fence (real-time safe). `begin` starts a
new generation at the tap's rate whenever the tap starts or is rebuilt.

**The ring** (`<run-time directory>/audio/pcm.ring`, mode 0600, in a folder of mode 0700; the
layout is SceneHostKit's, `Packages/SceneHostKit/README.md`, "The audio ring": a 4096-byte header,
then 65536 interleaved float32 stereo frames, 1.37 s at 48 kHz). `AudioHub` makes it once at the
agent's start for any source but `none` (`AudioRingFile.create`, which replaces an older file in
one step) at the path the agent gives it: `AudioFiles.inRuntime(runtime).ring`. An agent without a
source of sound makes no ring and no `audio` folder. The writer is the helper (system sound) or
the agent's own synthetic writer; the readers are the agent's analysis (`RingBlockReader` over
`AudioRingReader`: whole blocks, the newest one when it fell behind, a fresh start at every new
generation) and every scene host. `state.audio.ring` names the path.

**Permission.** "System Audio Recording Only" (`kTCCServiceAudioCapture`) has no public
interface. The helper reaches the private `TCCAccessPreflight` (no prompt) and
`TCCAccessRequest` (the system prompt) with `dlopen` of the TCC framework, as the open AudioCap
sample does (`TCCFunctions`); a missing symbol means `unknown` (and a request fails with a
reason). The preflight's answers are read as 0 `granted`, 1 `denied`, 2 `not-determined`
(observed by others, not documented), anything else `unknown`. `PermissionAccess.request` asks
only in the helper's request mode; a capture helper never calls it (macOS may still show the
prompt itself the first time the aggregate device starts, which is the contract's other way to
the prompt). `{"request":"audio-permission"}` (`driftglassctl audio-permission`) makes the
owner's agent start the helper with `--request-permission`; the helper reads the permission,
asks only when it is not granted, reports the answer and ends; the agent waits up to 300 s for
it and replies with `state.audio.permission`. Any other agent answers `audio-unavailable` at
once. A denied permission is reported as `denied`, with nothing captured.

**Synthetic sources** (`DRIFTGLASS_TEST_AUDIO`, read by SceneHostKit's `AudioTestSignal.parse`,
the one parser the viewer's `--audio` and the `wm` host's `--audio-probe` use too, so that the
same text is the same sound everywhere): `off`; `tone:<Hz>[+<Hz>…][@<dBFS>]` (1 to 16 sines on
both sides, each at that level, default −12 dBFS, summed and clipped; a tone at or above half
the sample rate is refused); `sweep[@<dBFS>]` (20 Hz to 20 kHz in 10 s on a logarithmic scale,
default −12 dBFS, again and again); `file:<absolute path of a WAV>` (PCM 8, 16,
24 or 32 bits or float 32 or 64, also in `WAVE_FORMAT_EXTENSIBLE`, at most ten minutes, brought to
48 kHz by linear interpolation and looped). The agent writes it itself, at real time (a timer of
its own every 10 ms, at most 0.2 s at once after a stall), into the same ring the helper writes
into (`RingSink`), and only while capture is wanted. `state.audio.source` is `test-tone`,
`test-sweep` or `test-file`.

**Analysis** (`SpectrumAnalyzer`, Accelerate; Wallpaper Engine's numbers as the `wm` engine's
documents describe them, written anew in Swift, with the exact constants (top bin 640, bins 1 to
16 one band each, geometric edges from bin 17, the `1 / Σ window` scale, the energy sum over a
band's bins) read from the engine's GPL source `AudioResponseAnalyzerVdsp.cpp`, as the contract
permits; NOTES.md, "Provenance"): 30 spectra a second, each from its own block of one
thirtieth of a second (1600 frames at 48 kHz), back to back; Hann window, zero padding to 2048
points (a power of two that holds the block at other rates); 64 bands per channel: bins 1 to 16
one band each (23.4 Hz wide, up to 375 Hz), then 48 bands whose edges grow by a constant factor up
to bin 640 (15 kHz), each at least one bin; a band's amplitude is the square root of its bins'
power, scaled so a sine of amplitude A at a bin's centre gives A; its level
`max(0, 1 + 20·log10(amplitude)/48)`: 0 at −48 dBFS or below, about 1 for a full-scale sine (a
band of several bins also holds the sides of the window's lobe and reads up to about 1.04),
left and right from separate transforms, no smoothing. At another sample rate the band edges keep
their frequencies. The 32- and 16-band forms merge the energy of neighbouring bands
(`AudioSpectrum.levels(_:)`). The agent looks into its ring 60 times a second while capture is
wanted or a page listens (`AudioHub`), and analyses the newest whole block that is new. The
analysis gives the same numbers as the `wm` engine's own: the nine tones of the contract, a sweep
over all 300 blocks of its 10 s and a tone on the left only, compared value by value with
`driftglass-scenehost-wm --audio-probe` (`EngineCrossCheckTests`; the largest difference of all
128 values of all blocks was below 0.00005, NOTES.md has the table).

**Web pages.** `wallpaperRegisterAudioListener(f)` keeps every function (each once). The page's
side tells the courier once that a listener exists (an event over the port of `WebCourier`; the
page could say so itself and gains nothing but the spectrum), and the renderer then reads sound.
Each registered listener gets a plain `Array` of 128 numbers of its own (left 0–63, right 64–127,
clamped to 0…1), through the courier only (`Operation.audio`, a quiet operation of the page's
world: nothing comes back), so a call is no user gesture and a muted page stays muted (tested).
`ListenerCadence`: a new spectrum at most 30 times a second, phase-locked; while capture runs but
no new block is ready, nothing; when nothing is captured (the rule is off, the permission is
missing, no source or no ring at all, the source stopped) 128 zeros once a second (the hub's
timer runs for listeners whether or not there is a ring), except for the 1.5 s after the
last spectrum, during which zeros go at every tick so a page that smooths in its listener ends
its decay. A paused or held page gets nothing (it does not ask either). `renderer.web.api`:
`audioListeners`, `audioDeliveries`; `wallpaperRegisterAudioListener` is no longer in
`requestedUnsupported`. `allowNetwork` and every other isolation rule are unchanged.

**Status** `state.audio` (`AudioStatus`): `rule` (`on`, `off`), `permission` (`granted`,
`denied`, `not-determined`, `unknown`; as the helper last read it, kept after it ended; a
synthetic source and an agent that never ran the helper say `unknown`), `source` (`system`,
`test-tone`, `test-sweep`, `test-file`, `none`), `capturing`, `helper` (`not-running`,
`starting`, `running`, `failed`) and `helperPid`, `sampleRate`, `channels`, `level` (largest band
of the newest spectrum, 0 when nothing is analysed), `demand` (display ids), `rebuilds`,
`lastError` (`[code] text`); beyond the contract `wanted`, `listeners`, `deliveries`, `frames`.
`driftglassctl status` and `driftglassctl rules` print it in words ("audio: listening; source
test-tone, …"); `driftglassctl audio-permission` sends the request and prints the permission.

**Scenes.** What the hosts are told is `AudioHub.feed` (`AudioFeed`: the ring's path, nil without
a source, and `enabled`: the rule is on and capture is wanted). Every display session hands it to
its renderers (`WallpaperRenderer.setAudioFeed`), and the scene renderer sends
`{"type":"audio","ring":…,"enabled":…}` to every host whose `hello.takes` lists `audio`: when the
host has started, before its load (so the load note says whether the scene is handed sound), and
again whenever the feed changes (the rule, capture starting or stopping). A host that does not
take `audio` is told nothing and its scene never reads sound for the agent. A refusal is kept
and shown (`audioFeed` `refused: …`); the scene plays in silence. From the host's `stats` the
renderer reads `readsAudio` (the engine's own mark: it makes the demand), `audioFrames` and
`audioPeak`; `renderer.scene` reports `readsAudio`, `audioFrames`, `audioPeak`, `hearsSound` (it
reads sound, sound is handed on, and a `stats` line of the last 4.5 s had `audioPeak` above 0.01),
`audioFeed` (`sound`, `silence`, `not-taken`, `refused: …`). `driftglassctl status` prints a
"sound:" line per scene ("the scene reads the spectrum and HEARS SOUND; host told: sound, N frames
handed to the engine, peak 0.809").

**The picture check of a scene that reads sound** (contract, "Picture check"): a look that finds
one colour while the scene reads sound and hears none does not count (`PictureCheck
.skipSilentLook`): the picture stays `unchecked`, the next look comes 2 s of playing later, the
status says `pictureWaitsForSound` and a note begins "the scene reads sound and its picture is
not judged until it hears some". So a silent look never makes a picture `blank` and never leads
to the next engine. A look with sound counts as any look. A host that takes `audio` and has not
yet said whether its scene reads sound (its first `stats` line comes about 2 s after its start)
holds back only the look that would make the picture `blank`, by 0.5 s at a time, until it has.
When the mark arrives after a picture was already found blank from silent looks, the check
starts over.

**Not verified** (never run on this machine, by design): the real tap writing into the ring, the aggregate device,
the I/O procedure on Core Audio's thread, the output-device listener, the TCC functions
themselves, the helper application started through LaunchServices, the prompt. All of it runs
for the first time on the owner's agent after the bundle carries the helper; then
`driftglassctl status | grep audio:` and `~/Library/Application Support/Driftglass/audio/helper.log`.

## Restart safety

For a launchd restart rule (`KeepAlive` with `SuccessfulExit` false: "start it again unless it
exited with status 0"):

- **Exit status 0** for a requested stop (the `quit` request, `driftglassctl quit`, SIGTERM,
  SIGINT, the menu-bar item) and for "another agent is already running". Not for the
  maintenance run `--remove-web-data`, which is no agent a restart rule watches: there another
  agent's lock is 75 and a signal 128 plus the signal (section "Run", the option's row). 1 for a failure (the
  run-time directory cannot be used, the socket cannot be bound), 64 for a usage error. A crash or
  a kill ends the process by a signal, which launchd treats as unsuccessful.
  SIGTERM and SIGINT are a requested stop from the first statement of `main` on: until the
  application loop takes them over (and ends cleanly), they end the process at once with status
  0. Only a signal that arrives before `main` runs at all, while the dynamic loader is still at
  work, ends the process "by signal"; no code of the agent can change that.
- **The restore guard.** `agent-runs.json` records each start, whether the run ended on request,
  and (written 60 s after the start) whether it lasted a minute. When the last **two runs in a
  row** ended without being asked to and before their minute was over, this start does not
  restore the saved wallpaper: `state.restoreSkipped` carries the reason (`the agent ended
  abnormally 2 times in a row within 60 s of starting, so the saved wallpaper was not restored
  this time; set a wallpaper to show one again`), the log says the same, and no wallpaper is
  shown. The saved choice is not deleted. A `set` that succeeds removes the note. So a wallpaper
  that crashes the agent is tried twice and then left alone until the owner chooses again or the
  agent has lasted a minute once.
- `--no-restore` is not the guard: nothing is skipped then, because nothing was to be restored.
- A history file that is missing or damaged counts as an empty history: the guard never keeps the
  agent from starting.

## Renderers

`Sources/AgentCore/Renderer.swift` defines `WallpaperRenderer`, the interface a display session uses
for every kind of wallpaper. The session owns exactly one renderer per display and tears the old one
down before it creates the next.

| Member | Meaning |
|---|---|
| `kind` | `video`, `web`, `scene` |
| `presentation` | `.layer(CALayer)` (a player layer; for a scene, a layer whose contents are `IOSurface` frames) or `.view(NSView)` (the web view). Exists from `init`, so the window can show black while the renderer loads. |
| `prepare() async throws -> RendererLoadResult` | Loads; ends with notes, or throws `RendererError` with the reason. Every renderer limits its own waiting. |
| `pause(keepPicture:)`, `resume()` | The only commands of the pause policy. `keepPicture` is true only while the owner's own pause is the only reason (`PausePolicy.keepsPicture`); the session calls `pause` again during a hold when that changes. |
| `isAdvancing`, `position`, `loopCount` | What the watchdog compares with the policy, and what `status` shows. |
| `applyProperties(changed:all:) async throws` | Live user properties, as JSON produced by `PropertySet` (`PropertyPayload`). Throws when the kind has none or the wallpaper did not take them. |
| `setMuted(_:) async throws -> MuteOutcome` | The sound switch: `.live` (changed while it plays), `.reloaded(note)` (the renderer loaded its content again itself) or `.needsRebuild(note)` (the session makes the renderer again). Section "Sound". |
| `optionSupport` | What a change of each playback option does for this wallpaper: `live`, `reload` or `none`. Asked for every status; it can change while the wallpaper shows (another engine's host). |
| `setOptions(_:changed:) async throws -> OptionOutcome` | The playback options changed: the complete set in force and the names that differ. The outcome carries notes for the status and `needsRebuild` (the session makes the renderer again; no renderer asks for that today). Throws, with nothing changed, when a value cannot be applied (a rate the engine cannot play at: `invalid-property`). Section "Playback options". |
| `wantsPointer`, `pointerMoved(to:)` | Cursor in points from the top left of the presentation, only while playing. |
| `status`, `refreshStatus(limit:)` | Health, notes, helper processes with resource figures, the kind's own block (`web`, `scene`). |
| `failure`, `checkHealth()` | A renderer that failed or stopped answering; the session rebuilds it (at most 2 times in 10 minutes). |
| `setFailureHandler(_:)` | Optional: a renderer that notices its own failure (a scene host that exits) calls the handler, and the session looks at it at once instead of at the next watchdog round. |
| `status.held` | While held: seconds, CPU seconds of the renderer's own process, whether a picture is kept. Over `HeldBudget` without a picture, the session asks `shedHeldLoad(reason:)`: a renderer that can stop its helper and keep what it shows does (scene) and answers true; any other is unloaded. |
| `targetChanged(_:)` | The display's `RenderTarget` changed. |
| `teardown()` | Ends everything the renderer started; safe to call twice. |
| `readsAudio`, `deliverAudio(_:)`, `setAudioChangeHandler(_:)` | Increment 6: the wallpaper reads sound (a page with an audio listener; a scene, from its host's `stats` in the second stage); the 128 values for a page's listeners; the session's wish to hear at once when `readsAudio` changes. Defaults: false, nothing, nothing. |

Every renderer is created with the display's `RenderTarget`: the point size, the pixel size capped
at the panel (`LayerSizing.cappedScale`; 2559x1664 at scale 1.7406 on this Mac, never the 2940x1912
backing size), that scale, the frame-rate cap of the resource policy (30; the default of the
option `fps`) and the scene scale (1; the share of the pixels scenes are drawn with), and with
the wallpaper's playback options. When a display mode
change or another backing scale changes it, `DisplaySession.update(screen:)` and `reassert` call
`targetChanged` with the new value. A scene renderer renders its `IOSurface`s at
`pixelWidth` x `pixelHeight` and at most `frameRate`; video and web resize with the window and do
nothing.

`Sources/AgentRenderers/` holds `VideoRenderer` (AVFoundation, the code of increment 1),
`WebRenderer` and `SceneRenderer`. `AgentController.makeRenderer` is the one place that chooses.

## Behaviour (video and window)

- **Window.** Borderless, click-through, never key or main, on every Space, outside Mission Control
  and window cycling, covering the full screen frame (menu-bar strip included). Level, behaviour,
  frame and visibility are put back 0.35 s after a Space change, 0.5 s after wake, unlock and display
  reconfiguration, and every 30 s by a watchdog. With no wallpaper the window is hidden.
- **Video playback.** `AVQueuePlayer` + `AVPlayerLooper` (gapless), aspect fill, display-sleep
  prevention off. Muted playback uses a video-only composition, so no audio device is opened. The
  supplemental VP9 decoder is registered at start.
- **Files AVFoundation cannot open** (WebM, MKV): stream-copied into MP4 in `cache/remux/` with
  `/opt/homebrew/bin/ffmpeg` (or `/usr/local/bin/ffmpeg`, or `DRIFTGLASS_FFMPEG`), never re-encoded.
  When that is not possible (no ffmpeg, VP8, a broken file) `set` fails with the reason and the
  previous wallpaper keeps playing.
  - HEVC: ffmpeg writes the stream under the tag `hev1`, which AVFoundation refuses; the agent then
    makes the copy again with `-tag:v hvc1`. An MP4 that already carries `hev1` is retagged the same
    way. For HEVC in Matroska this means two copies of the file are written, one after the other.
  - Only a real video stream is copied (`-map 0:V:0`): the cover art of an audio file is not one.
- **What is accepted as a video.** A regular file, or a symbolic link to one (a named pipe or a
  device is refused, also as the media file of an item folder). Its video must last at least 0.5 s:
  a still image, which ffmpeg would wrap into a one-frame MP4, is refused as "a still image or a
  single frame, not a video".
- **Pause policy.** Playback is held while the window is not visible (fully covered, or the owner is
  in a full-screen app), the screen is locked, the display or the system sleeps, or another user
  session is active; it continues when the last reason is gone. Events that arrive while a wallpaper
  is still starting only change the policy; when the start ends, the new renderer is played or
  paused from the state the policy is in then. The watchdog re-reads lock and display state so a
  missed notification cannot hold playback forever, and it corrects a renderer that does not do what
  the policy says in both directions.
- **Layer size.** The scale of the video layer is set to at most the panel's pixels per point
  (1.7406 instead of the backing scale 2 on this Mac), and `status` reports the resulting size
  (`layerPixelWidth` x `layerPixelHeight`, 2559x1664 instead of 2940x1912). That size is arithmetic:
  screen points times the scale. `AVPlayerLayer` presents the decoder's surfaces at the video's own
  size whatever the scale is, so for video the cap has no measured effect. It is in place for the
  layers the agent will render itself (scene frames).
- **System wallpaper.** Never read or written.

## Presets

An item without a usable `type` and with a `dependency` is a preset. Its base item (the Workshop id
in `dependency`, digits only) is looked for next to the preset (`<parent>/<id>/`, the layout of
Steam's Workshop folder) and in `<run-time directory>/library/items/<id>/`. The base item is shown,
titled with the preset's title, with the preset's values as the middle layer between the defaults
and the overrides. A preset of a preset, a missing base item and a dependency that is not a
Workshop id are refused with the reason.

## Known limits

- A 60 fps video plays at 60 fps; there is no frame-rate cap for video (`optionSupport.fps` is
  `none`). A web page's animation frames are held to the option `fps`; what it draws from timers
  or with CSS animations is not.
- Options: `rate` above 2 or below 0.1 is not played by the `wm` engine (the nearest rate at a
  `set`, a refusal at `set-options`). `scaling` and `background` do nothing for a web page. The
  volume of a web page is a factor on the page's own sound sources, tested by its values and
  not listened to. A scene's `scaling` other than `fill` costs a second load at `set` and at a
  change between modes that need other frames; with `center` a scene larger than the host's
  largest output is drawn smaller and enlarged by the layer.
- Scene engines: the default order (`wm` first) rests on synthetic scenes. The comparison of a
  load with defects counts issues and unresolved files as the hosts report them, and the two
  hosts do not report the same things (see "Which engine shows a scene"): the counts say which
  load an engine itself thinks is more complete, not which picture is closer to Wallpaper
  Engine's. While two engines are compared, two hosts exist for the length of one load.
- VP8 is not played (no system decoder; transcoding is not implemented).
- "Fully occluded" is the window server's own answer (`NSWindow.occlusionState`). It was observed for
  the full-screen case only.
- The pause state requested with `pause` is not saved; after a restart the wallpaper plays.
- If the agent is killed with SIGKILL (or crashes) while ffmpeg runs, that ffmpeg finishes its copy
  on its own. The next agent start deletes its partial file and error file but does not look for
  the process.
- A file on a volume that stops answering makes `set` fail after 20 s with "did not answer"; the path
  checks before AVFoundation and the reading of `project.json` are ordinary file-system calls
  without a limit.
- With more than one display the time limit of a `set` grows by 36 s per further display, and the
  default wait of `driftglassctl` (720 s) does not grow with it. A second real display was never
  connected to this Mac: several displays are tested with the split hook only (section "Displays
  and layouts").
- A frame of the wallpaper is not written to the system wallpaper setting, so Mission Control, the
  lock screen and the moment before the agent starts show the system picture.
- Scenes are proven on synthetic scenes only (the fixtures of `Packages/SceneHostMirage` and the
  engine-less test host). No Wallpaper Engine scene has been rendered: none is on this Mac.
- Scene: every scene needs the base files folder to exist, also one that uses nothing from it.
- Scene: for an agent that is **killed** (SIGKILL, a crash), "no host outlives the agent" rests
  on the host leaving when its input closes or its parent ends. A host that does neither (stopped
  with SIGSTOP, or one that breaks both rules of the protocol) would stay after it. Under launchd
  the job's process group is killed with the agent unless `AbandonProcessGroup` is set. An agent
  that ends on request kills such a host itself.
- Scene: a screen capture of the wallpaper window can hold the scene's picture still for about a
  second and a half (section "Failures", "A surface held from outside"), and a burst of captures
  for longer. What a continuous screen recording does, and whether any of it happens on a visible
  desktop, was not measured.
- Scene: the memory of a working host is read every 50 ms, so a host can be over its limit by
  what it allocates in that time when it is killed (measured: 364 to 485 MB under a limit of
  350 MB, six runs); and a script that loops without allocating keeps one core busy for up to 60 s when it
  does so during a load (5 s while the scene plays) before the host is ended as hung. The
  vendored engine has no time limit for a script call.
- Scene: what an engine keeps inside a scene (particles, script variables) starts afresh when the
  host was ended while held, and when a property or the sound needs a new load.
- Scene: a property changed while the wallpaper is paused with a picture shows only when it plays
  again.
- Clicks: the monitor for the mouse button was installed for real in every test agent, and no real
  click was ever looked at: the path from a click to the wallpaper was driven by the test hook
  `click` only. A click on a Finder icon reaches the wallpaper too (it cannot be told from a
  click on the empty desktop without the Accessibility permission). A scene on the mirage engine
  takes no clicks. More under "Clicks on the desktop", "What is not known".
- Scene: the pause state requested with `pause` is not saved (as for the other kinds), and
  neither is the scene clock: after a restart of the agent a scene starts at 0.
- Web: a clicked link outside the document (`a.click()` on a detached element) opens a TCP
  connection to its target before the agent can refuse the navigation; nothing is sent on it. To a
  loopback address or the Mac's own LAN address it is direct (a page can learn which ports are open
  there); to other hosts it ends at the dead-end proxy (measured, `NOTES.md`). Links in the document
  are cancelled before they connect.
- Web: `network.blockedRequests` does not count requests stopped in workers or in frames that do not
  inherit the policy (section "Network").
- Web: a hold that keeps a picture (the owner's visible pause) is never unloaded, even for a page
  that keeps working.
- Web: a symbolic link inside the item folder that is replaced between the path check and the
  `open` is caught only for the last path component (`O_NOFOLLOW`); the item folder is the owner's
  own content.
- Audio: the shared ring of SceneHostKit is not plugged in yet (second stage): the helper's
  frames stay in the helper, so with system sound a page gets the silence cadence and `level`
  is 0, while `capturing`, the permission, the helper and its figures are real. The real tap,
  the permission prompt and the helper application have never been run on this machine; the
  owner's agent runs them first (section "Audio response", "Not verified").
- Web: no media integration, no directory or file properties: a preset's value for a `file`
  property is skipped, so the files the capability `preset-files` serves are not asked for by
  real presets yet (section "A preset's files", "Measured"). Slider values a preset writes as
  text (`"10"`) are skipped as well. Clicks are synthetic
  events like the pointer's movements (`isTrusted` is false): the page's listeners hear them and
  the clicked element does what it does on a click (a checkbox is ticked, a link is followed, a
  button's handler runs; measured), but a press gives no keyboard focus, selects no text and
  drives no `:hover` or `:active`. And they are no user gesture: what a browser allows only
  inside a real click (sound in a muted page, the clipboard, a pop-up) stays refused, so a
  wallpaper that starts its music "on the first click" stays silent while it is muted.
- Web: a web content process that ends (killed under memory pressure) is noticed at once, but the
  page is made again only by the watchdog, up to 30 s later (longer with its timer's tolerance);
  until then the status says `health failed` and the page is sent neither the pointer nor
  clicks. What the window shows in that time was not looked at.
- Web: WebKit creates an empty folder `$TMPDIR/driftglass-agent/WebKit/ModelElement/` the first time
  the agent shows a web wallpaper and leaves it there (it does the same for every process that uses
  it, for example the test runner); `--remove-web-data` removes it when it is empty.

## Test wallpapers

`content/test-items/` of the repository holds four web wallpapers written for these tests (our
own files, not Wallpaper Engine content): `canvas-properties` (a canvas animation driven by
properties of every settable type), `network-routes` (tries every way a page has to reach another
host and reports what it saw), `storage-audio` (counts its visits in localStorage and registers the
audio and media listeners) and `click-probe` (shows where it was clicked: a blue square where the
button went down, a green one where the click was, and a panel that turns yellow when the click
was on it). Its `README.md` says more. The renderer tests fail with a clear message
when the folder is missing.

## Test hooks

Only for experiments; each is announced in the log as `TEST HOOK`.

- `DRIFTGLASS_TEST_LOCK_SUFFIX=<suffix>`: observe `com.apple.screenIsLocked<suffix>` instead of the
  real notification (`Experiments/post-notification.swift` posts it).
- `DRIFTGLASS_TEST_IGNORE_OCCLUSION=1`: keep playing while the window is not visible.
- `DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP=1`: the sleep of the display is not read (not at the
  start, not by the watchdog, and the notification is ignored), so a run does not depend on
  whether the owner's display is asleep. It is asleep whenever he has been away for ten minutes,
  and before this hook existed the end-to-end tests failed then: every wallpaper was held as
  `display-asleep` (measured on 2026-11-28, NOTES.md). Every agent a test starts has it.
- `DRIFTGLASS_TEST_SCENEHOST_ARGS=<arguments>`: extra arguments for every scene host, separated by
  spaces (the `--fault` switches of `scenehost-test`).
- `DRIFTGLASS_TEST_SCENEHOST_ARGS_<ENGINE>=<arguments>` (`..._WM`, `..._MIRAGE`): the same for the
  hosts of one engine, after the ones for every host. With `scenehost-test` standing in for both
  engines, this is how one of them is made to fail, to report defects or to take no optional
  part of the protocol.
- `DRIFTGLASS_TEST_HIDDEN_WINDOW=1`: the wallpaper windows sit at desktop-2, below the Dock's
  desktop picture windows (desktop-1, NOTES.md, E3), so the owner never sees a test run even when
  his desktop shows. ScreenCaptureKit's single-window captures still see the window's content
  (measured, NOTES.md, "Increment 4, second stage"). `state.level` says `desktop-2 (test hook)`.
  The window is really covered there, so a run without `DRIFTGLASS_TEST_IGNORE_OCCLUSION` holds the
  wallpaper as `occluded` (the test of `pauseWhenCovered` uses exactly that). Every test of this
  package and every script in `Experiments/` sets it, except `e3-run.sh`, whose subject is where
  the window is seen.
- `DRIFTGLASS_TEST_HOOKS=1`: the request `{"request":"test-hook","hook":...}` (refused as an
  unknown request without it): `clock` (`advance`, `shiftWall`, `timeZone`, for the clock below),
  `sleep` and `wake` (the system's notifications), `occlusion` (`covered` true, false or "real",
  `display`), `power` (`battery`, `lowPower`, for the faked power state below),
  `display-removed` and `display-added` (`display`: the display goes away and comes back through
  the code a real change runs, at once, without the 0.5 s of quiet; a part of the split hook too), `menu` (the menu's entries in the reply's `menu`) and
  `menu-click` (`action`: what that entry does; an entry that opens the window or the help
  pages opens nothing for a test: what it would open is in the reply's `opens` and in the log),
  `steam-processes` (`count`: how many Steam client processes count as running; section "The
  Steam row"), and `click` (hands the agent the left mouse button at a place of the
  screen as if its monitor had reported it: `x` and `y` in points from the top left of the
  display `display`, or of the first one; `phase` `click` (the default: a press and, `hold`
  seconds later (0.05), its release), `down` or `up`; `desktop` true (the press counts as on the
  desktop), false (as on a window) or `"real"` (the default: the window server's list decides,
  as for a real click). **No event is posted to the system**: the hook calls the function the
  monitor's handler calls. The pointer counts as being at that place from then on, as it is
  for a real click (the positions the agent forwards 30 times a second would otherwise pull
  the wallpaper's pointer away between the press and the release: the first run of a click
  on the real engine failed for exactly that). The hook `pointer` puts it somewhere else (`x`,
  `y`), or back where it really is (`real` true)). Round 3 of 1.0.0: `apps` (what the
  application rules look at: `running`, `playingAudio`, and with or without `display`
  `focused`, `covered`, `fullscreen`, each a list of bundle identifiers separated by commas, ""
  for none; a test agent reads none of the owner's applications, windows or sound for the
  rules), and `hotkey` (`index`, or `keyCode` with `modifiers` separated by commas: the
  stand-in registrar's combination counts as pressed; refused by an agent that registers with
  the system; no key event is posted).
- `DRIFTGLASS_TEST_IGNORE_REAL_CLICKS=1` (agent 0.9.0): what the global monitor of the mouse
  button reports is dropped, so the owner's own clicks while a test agent runs on his Mac never
  enter a test's counts; the monitor is still installed (`clicks.monitoring`), and the hook
  `click` presses as before. Every agent a test starts has it (a full run of 2026-11-29 counted
  four presses of the owner in his own windows in the exact counts of a click test).
- `DRIFTGLASS_TEST_REMOVE_WEB_DATA_DELAY=<seconds>` (only with `DRIFTGLASS_TEST_HOOKS=1`; at
  most 60): `--remove-web-data` waits this long after its line `removing M recorded web data
  store(s)` before it tries the first store, so that a test can send a signal in the middle of a
  run (`RemoveWebDataTests`).
- `DRIFTGLASS_TEST_REMOVE_WEB_DATA_END_DELAY=<seconds>` (only with `DRIFTGLASS_TEST_HOOKS=1`; at
  most 60): `--remove-web-data` waits this long after its summary line before it exits, so that a
  test can send a signal after the end (`aSignalAfterTheEndKeepsTheRealStatus`).
- `DRIFTGLASS_TEST_IDLE=<seconds>` (0 to 86400): the screensaver's idle time is a test's, not
  IOKit's `HIDIdleTime`: it is this many seconds at the start and grows with the clock, as the
  real one does. `DRIFTGLASS_TEST_MEDIA=none|held|held:<name>`: the display-sleep assertions of
  other processes are a test's, not the system's. With `DRIFTGLASS_TEST_HOOKS=1` the hooks
  `idle` (`seconds`: the idle time now, 0 is an input; or `real` true), `media` (`held` true,
  false, a process name, or "real") and `system-screen-saver` (`running` true, false or "real")
  change them at run time. With `DRIFTGLASS_TEST_LOCK_SUFFIX` the system's screen saver is
  looked for only through `com.apple.screensaver.didstart<suffix>` and `didstop<suffix>`, which a
  test posts, never through the owner's own (section "Screensaver").
- `DRIFTGLASS_TEST_SPLIT_DISPLAY=<n>` (2 to 4, **only together with `DRIFTGLASS_TEST_HIDDEN_WINDOW=1`**;
  otherwise ignored, with a line in the log): the first real display counts as `n` displays side by
  side, `SplitDisplays.split`: ids `0x7E570000 + i` (2119630849 and up), UUIDs `test-split-<i>`,
  names «Тестовый дисплей <i>», frames dividing the screen (the point edges are the width times i/n
  rounded, the pixel edges the panel's width times i/n rounded), the first one main, each with its
  own hidden window; their sleep is read from the real display. The request
  `{"request":"test-displays","count":<n>}` (1 to 4; one more at the bottom than the variable, so
  that a test can go down to a single display) changes `n` at run time through the same coalescing
  as a real change and replies when the change has been acted on; an agent without the hook
  refuses it as an unknown request. `state.testSplitDisplays` says `n`. `driftglassctl
  test-displays <n>`.
- `DRIFTGLASS_TEST_SPAN_MAX_SIDE=<pixels>` (256 to 7680, only with the hidden windows): the longest
  side a span is drawn at, instead of 7680, so that a box that is too large can be seen being drawn
  smaller and scaled up on this Mac.
- `DRIFTGLASS_TEST_CLOCK=manual`: the playlists read a clock that starts at the real time and
  moves only through the `clock` hook (no timer is set then; the hook looks at the playlists).
- `DRIFTGLASS_TEST_POWER=<battery|ac>[,low-power]`: the power state is this and not the system's;
  the `power` hook changes it.
- Round 2 of 1.0.0 (section "Round 2 of 1.0.0"): the hook `conditions` (`focused`, `fullscreen`,
  `otherAudio`, `windowApp`: what the playback rules look at, instead of the owner's screen,
  applications and sound); `DRIFTGLASS_TEST_LOGIN_SESSION=<text>` (the login session of the
  playlist mode `logon`); `DRIFTGLASS_OTHER_AUDIO_ALLOW_REAL=1` (an agent that is not the owner's
  reads other programs' sound all the same; no test sets it). The hook `clock` also moves the
  5 s after which a mute by rule ends, and the hooks `menu` and `menu-click` know the two lists
  of the catalogue; `menu-items` and `menu-item-click` are the same for the real `NSMenu`. A test agent's window application counts as closed unless the hook says
  otherwise.
- The Steam row (capability `steam-row`), for an agent that is not the owner's (the owner's
  agent ignores all four):
  - with `DRIFTGLASS_TEST_HOOKS=1` the list of Steam client processes is never the system's: it
    is `DRIFTGLASS_TEST_STEAM_PROCESSES=<n>` (0 to 64, default 0) at the start and what the hook
    `steam-processes` says afterwards;
  - `DRIFTGLASS_STEAMROW_HELPER=<absolute path>` (only with `DRIFTGLASS_TEST_HOOKS=1`): the helper
    to run instead of the one next to the agent (a script of the test);
  - `DRIFTGLASS_TEST_STEAMROW_INTERVAL=<seconds>` (0.2 to 60, only with `DRIFTGLASS_TEST_HOOKS=1`):
    the shortest time between two runs instead of a minute; the list is looked at four times
    in it;
  - `DRIFTGLASS_STEAMROW_ROOT=<absolute path>`: the helper next to the agent is run with
    `--steam-root <path>` (a fake Steam root, for a self-test of the bundle). Without the
    override and without this, such an agent runs no helper at all.

## Layout

```
Sources/AgentCore/          no screen needed: protocol, error codes, pause policy, playback director,
                            the displays, the layouts, the geometry of a span and the split hook
                            (Displays.swift),
                            playlists (spec, order, schedule), rules, the menu's entries and texts,
                            the screensaver's settings, state machine and plan (Screensaver.swift)
                            and its readers of the idle time and the assertions (SystemIdle.swift),
                            the decision whether a click was on the desktop (DesktopClicks.swift),
                            item resolution (WEKit), user properties, the renderer interface, the
                            scene-engine registry, the run history and restore guard, web origin,
                            path, type and range rules, remux cache, media probing, time limits,
                            socket transport, run-time paths, argument parsing
Sources/AgentRenderers/     the renderers: video (AVFoundation), web (WKWebView, scheme handler,
                            injected scripts, the courier that reaches the running page without
                            a user gesture (WebCourier.swift), dead-end proxy, data-store index,
                            helper processes) and scene (the client of a scene-host process, the
                            kept picture); the mirrors of a span in the video and scene renderers,
                            and SpanWebRenderer (a page per display of a span)
Sources/driftglass-agent/   AppKit: windows (with a second slot for fades), display sessions, observers,
                            pointer, the monitor for the mouse button and what becomes of a click,
                            the window server's list for it (DesktopWindows.swift), menu-bar item,
                            playlists and rules of the controller (AgentController+Playlists.swift),
                            the power monitor, the playlist clock, the screensaver (Screensaver.swift),
                            the layouts, the span and the changes of the displays
                            (AgentController+Layout.swift); a surface has a window per display of
                            a span (WallpaperSurface.swift)
Sources/driftglassctl/      the client, plus `windows` (window-stack diagnostic)
Sources/AudioCore/          audio response, shared by the agent and the helper: the sink and the
                            in-process ring (PCM.swift), the analysis (SpectrumAnalyzer.swift,
                            Accelerate), the synthetic sources and the WAV reader, the files and
                            reports of the link to the helper (HelperLink.swift), demand, the
                            listener cadence, the interlock and the agent's HelperController
                            (AudioDemand.swift); no Core Audio device is opened in it
Sources/AudioCapture/       the helper's capture: TapBackend and the clock (TapBackend.swift), the
                            engine around the tap (CaptureEngine.swift), the real Core Audio tap
                            and its I/O procedure (CoreAudioTap.swift), the TCC functions
                            (TCCAccess.swift), the helper's life (HelperRuntime.swift)
Sources/driftglass-audio/   the helper's executable: an accessory application without windows
Sources/AgentRenderers/AudioHub.swift   demand, source, analysis, listeners, `state.audio`; the
                            LaunchServices launcher of the helper
Tests/AgentCoreTests/       Swift Testing, no WebKit
Tests/AudioTests/           the audio parts with fakes (a manual clock, a Core Audio stand-in, TCC
                            functions that only count, a launcher that starts nothing)
Tests/AgentRenderersTests/  Swift Testing, real WKWebViews off screen, a server on 127.0.0.1;
                            the scene renderer against scenehost-test; the agent as a process
                            through driftglassctl (AgentEndToEndTests, PlaylistEndToEndTests,
                            ClicksEndToEndTests, LayoutEndToEndTests);
                            LiveWindowTests is a measurement that is off by default
Experiments/                E3 runner and its two helpers; web-probe.swift (W1) and w2-run.sh (W2);
                            web-activation-probe.swift (W3: what hands a page a user gesture);
                            s3-measure.sh (scene figures) and s3-launchd.sh (the agent under a
                            launchd restart rule) of increment 3; s4-measure.sh (one scene on one
                            engine at 30 and 60 frames per second and at scene scale 0.5) and
                            s5-fade-measure.py (fades and the idle playlist timer) of increment 4
                            (not built by SwiftPM)
```

## Playlists

`{"request":"set-playlist","display":<id, optional>,"playlist":{...}}` (capability `playlist`;
docs/02-architecture.md, "Playlists"). The object: `name` (text, at most 200 characters), `items`
(1 to 1000 objects since round 2 of 1.0.0, 500 before, with what `set` takes, `path`, `muted`, `properties`, `allowNetwork`,
`options`, `engine`, plus `key`, the client's text returned unchanged), `order` (`sequence`, the
default, or `shuffle`), `mode` (`manual`, the default; `timer` with `interval`, whole seconds from
10 to 86400; `daily` with `times`, 1 to 100 `"HH:MM"` from 00:00 to 23:59, sorted and without
repeats), `transition` (`none`, the default, or `fade` with `transitionSeconds`, 0.2 to 5,
default 1) and `start` (an index). A field another mode needs is ignored. A missing or mistyped
field is `bad-request`; a value out of its range `invalid-property`; an item's problem says
`item <n>: ...`. Without `display` every display plays the playlist, each with its own state and
the same shuffled order.

`next` and `previous` (`display` optional; without it every display that plays a playlist)
change at once and answer `no-playlist` (a code added to the list) where none plays. A change by
the owner ends his pause, as a `set` does; a change that falls due does not.

**Order.** `sequence` goes round. `shuffle` plays rounds: each a random order of all items, every
item once, and the first of a round is never the last of the round before (with two or more
items). `previous` goes back through what showed (up to 100 items), `next` then comes forward
again before the round goes on. `previous` with nothing left to go back to (right after the
playlist was set, or after going back over everything) takes an item the round has not had yet,
which then counts as had, so the round still shows every item once before any repeats (set,
previous, next, next shows the third of three items); when the round has had every item, it takes
the one before the current item in the round. A playlist begins at `start`, else at 0, else (a
`set-playlist` while one plays) at the item that shows when its `key` is in the new list.

**A new list while one plays** (docs/02-architecture.md, "Clarifications"): when the key of the
item that shows is in the new list, that wallpaper is left untouched (not set again, nothing of
it changed); `index` follows its place in the new list, and the time until the next change is
kept when `mode`, `interval` and `times` are the same, otherwise it starts again. The new
settings of that item are used the next time the playlist sets it. A shuffled playlist goes on
with its round (the client sends the list again at every edit): what the round has had stays had,
items no longer in the list leave it, what it has not had keeps its order, and new items are put
among those at random places. Without the showing item in the new list, or from `sequence` to
`shuffle`, a new round begins at the start item.

**Time** counts only while the wallpaper is seen: ready, held by nothing (not covered, locked,
asleep, in another session, paused by the owner or by a power rule) and its window not covered.
With `pauseWhenCovered` false a covered wallpaper plays and is still not seen. A display that
shows nothing (a round in which every item failed) counts while nothing but a covered window
would hold a wallpaper.

- `timer`: the seconds seen since the last change are summed; the change falls due at
  `interval`. A held display never falls due; its count stands still.
- `daily`: the next of `times` after the last change, in the system's time zone. When it passed
  while the wallpaper was not seen (covered, locked, the Mac asleep, the agent not running), the
  change is made once when it is seen again, however many times passed; `nextChangeSeconds` is 0
  meanwhile. A daylight-saving day keeps the local time.
- A change of the clock (set by hand, or a time-zone change) is told from time that passed by
  comparing the wall clock with a clock that counts sleep and is never set (CLOCK_MONOTONIC):
  a difference of more than 90 s, or another time zone, works the next daily time out again from
  the new clock and changes nothing on its account. A smaller difference (a time server's
  correction) is ordinary time.
- Sleep: both clocks move during sleep, so a timer does not count it (nothing is seen) and a
  daily time that passed is one change after the wake, when the wallpaper is seen.
- `manual`: never due; `nextChangeSeconds` is absent.
- One timer per playlist, set for the moment the change falls due, only while the wallpaper is
  seen, at most 15 minutes ahead; a wake, a clock or time-zone change and every change of what
  can be seen look again. A change that falls due goes through the chain of `set` requests and is
  made only if it is still due then (two reasons to look make one change).

**An item that cannot be shown** is skipped in the direction of the change with its code and
text in `failures`, and the next one is tried; an item that is still showing (the list came
round to it while it stayed) is kept as it is. When every item failed once in a row, the display
shows the error (the window is hidden, the system wallpaper shows, `display.error` says which
item failed how), the playlist stays and tries again at its next change time; the reply to the
`set-playlist` or `next` that ran into it fails with the code of the first failure. Values of
an item that the wallpaper does not accept (a property it does not have) are left out and listed
in `issues`, as at a restore, because a playlist lives long; `allowNetwork` for an item that is
not a web page is ignored.

**An item that showed and was then lost** on the agent's own account (the display gave up on it
after the rebuild limit, or a rebuild, a reload or a load for a new rule failed;
`DisplaySession.onWallpaperLost`) goes into `failures` with its code and text, `key` becomes
absent, and the next item is shown (in the chain of `set` requests, with the time until the next
change starting again). When every item was lost one after another that way (each showed and then
failed, since the owner or the schedule last changed the playlist; a loss after more than 10
minutes of showing starts a new run), the playlist stops skipping, the display shows the error and
the playlist waits for its next change time, so crashing items cannot go round for ever.

**Transition.** `none`: the old renderer is ended, then the new one is made (as for `set`).
`fade`: the new renderer is made and prepared behind the old one, which goes on as it was (the
window has a slot per renderer; the new one is transparent until it is ready), then faded in
over `transitionSeconds`; the old one is torn down when the fade is over (0.15 s after it,
whatever the animation does: a window that is not composited runs none). Two renderers exist
only from the start of the preparation to the end of the fade. When a scene follows a scene, the
old scene's host is ended first and a picture of its last frame at full size stays to fade from
(`SceneRenderer.releaseForTransition`, which waits until the host process is gone), so two scene
hosts do not run at once (measured, NOTES.md; two mirage hosts of the heavy fixture would be about
a gigabyte). Whatever the old host is doing when the fade begins, it is gone before the new one
starts: a host that is being started again (after an idle end) is waited for and then ended; a
host that is loading its scene again inside itself for a property or the sound is waited for, up
to 5 s (the request that loads gets its answer, and the picture to fade from is one of the new
load), and ended first when the load takes longer (that request then fails with `loading the
scene again failed`, and the picture is the last frame from before it); a host that is drawing at
a new size is ended at once; and a renderer that has failed while its host is still there has
that host ended too. (Until the finishing round of increment 4 a load inside the host was an
exception: the new host started next to it. Reproduced and fixed on 2026-11-28, NOTES.md.) When
the new wallpaper cannot be shown, the old one stays and goes on, but
only when the whole change is over (`DisplaySession.finishChange`): a playlist that tries its next
item at once fades from the same picture without starting the old host in between (a chain of
failing scenes runs one host at a time, measured). A new fade that begins while the last one still
runs ends that one: the renderers fading out go at once and the one that shows is shown fully, so
a burst of changes keeps at most one renderer fading out. A fade needs a wallpaper that shows and
a visible window; otherwise the change is a plain one.

**Status:** `state.displays[].playlist`: `name`, `count`, `index` (from 0), `key` (of the item that
shows; absent when none does), `order`, `mode`, `interval` (timer), `times` (daily),
`transition`, `transitionSeconds` (fade), `nextChangeSeconds` (seconds of being seen; absent in
manual), `failures` (`[{"key","code","error"}]`, the failures among the last `count` attempts).
`wallpaper.playlistKey` is the key of the item a wallpaper is. `display.errorCode` is the code of
`display.error` (added for the Russian menu; absent when there is no error).

**Ending, saving, restoring.** `set` of a single wallpaper on a display, and `stop`, end that
display's playlist (for all displays: all). The playlist, its order (with the state of its
random numbers), its position, its failures and its schedule (time seen, next daily time) are
saved in `agent-state.json` with the display (and for all displays, when it was set for all)
before every item is tried and after every change, and come back at the next start: the item it
was at, or, when its change fell due meanwhile, the next one (one load, not two), with the time
seen so far. An item that crashes the agent is where the next start begins; the restore guard
(two abnormal ends within a minute of starting) then shows nothing, so it cannot loop. A
display that goes away keeps its playlist for the run (and in the file) without counting time,
and goes on where it was when it comes back (also with `--no-restore`, which only concerns the
start). `mute` (the request and the menu's sound entry) changes the wallpaper that shows and the
playlist item it is: the item keeps the sound in the saved playlist, as a single wallpaper keeps
its saved value, so it has it the next time the playlist comes to it and after a restart; a
client that sends the playlist again sets it anew. `set-options` and `set-properties` change only
the wallpaper that shows; the playlist item keeps its own settings (the client sends the playlist
again with new ones).

## Rules

`{"request":"set-rules","rules":{...}}` (capability `rules`) changes the names given; JSON null
puts one back to its default; `state.rules` reports every name; they are saved in
`agent-state.json` and apply at once to what shows and to everything set later. The seven
rules of increments 4 to 6 are in this table; the playback rules and the quality rules of
round 2 of 1.0.0 are in the section "Round 2 of 1.0.0" (`onBattery` and `lowPowerMode` take
`stop` since then, and `pauseWhenCovered` is the old name of `whenCovered`: true is `pause`,
false is `run`; it is taken and reported for one more version).

| Name | Values | Default | What the agent does |
|---|---|---|---|
| `onBattery` | `keep`, `pause` | `keep` | `pause`: every wallpaper is held while the Mac runs on battery (pause reason `battery`) |
| `lowPowerMode` | `keep`, `pause` | `keep` | `pause`: the same while Low Power Mode is on (reason `low-power`) |
| `fps` | 10 to 120, whole | 30 | The default of the option `fps`: a wallpaper that never set its own follows it at once (loaded again where its renderer needs that, which `renderer.notes` says) |
| `sceneScale` | 0.5 to 1 | 1 | The share of the display's pixels scenes are drawn with (a host that takes `scale` gets the share; any other draws smaller frames that the layer scales up) |
| `pauseWhenCovered` | true, false | false since 1.1.0 (`whenCovered` `run`) | false: a covered window does not hold the wallpaper (`display.covered` still says it is covered); the old name of `whenCovered` |
| `clicks` | true, false | true | false: clicks on the desktop are not forwarded, and no monitor for the mouse button is installed at all (capability `clicks`; section "Clicks on the desktop") |
| `audio` | `on`, `off` (true and false are taken too) | `on` | `off`: nothing is captured, at once (not after the grace); audio listeners get 128 zeros once a second (capability `audio`; section "Audio response") |

A rule that changes while a wallpaper is starting or fading in reaches it: the renderer being
prepared is told the new size and share of the pixels at once, and when it is ready its frame
rate is compared with the rule then and told the new one. While a fade is prepared the wallpaper
that is fading out is not loaded again for a new `fps` (that would end the fade); if the fade
fails, the one that stays is brought up to date then.

An unknown name is `bad-request`, a wrong value `invalid-property`, and nothing changes then.
The power state is read from IOKit's power sources (`IOPSGetProvidingPowerSourceType`, "Battery
Power") and `ProcessInfo.isLowPowerModeEnabled`, with their notifications and once more at every
watchdog round; `state.power` reports it (`onBattery`, `lowPowerMode`). Neither needs a
permission. A hold for a power rule keeps the picture on screen (the owner still sees it), like
his own pause. With `pauseWhenCovered` false a web page in a covered window is still slowed by
WebKit itself (no public switch turns that off); videos and scenes really play on.

## Menu-bar item

Increment 11: the program is seen as «Wallpaper Engine», and the menu is the menu of Wallpaper
Engine's tray icon on Windows, in its words and its order (docs/02-architecture.md, "Increment 11
contract", round 1). The item's tooltip and accessibility name are «Wallpaper Engine»; when the
symbol picture cannot be made its title is «WE». Every text comes from one table (`MenuText` in
AgentCore); the entries are built from the agent's state (`StatusMenu.entries`) and turned into
menu items one to one, each time the menu opens.

| Entry | Action | What a click does |
|---|---|---|
| one grey line of ours | none | says what shows: `«Море» — играют`, `«Море» — пауза: рабочий стол закрыт окнами`, `«Море» — сцена загрузилась, но рисует пустой кадр`, «Обои на 2 мониторах, играют на 1» when the displays differ, «Обои не выбраны: видны системные обои», «Плейлист не смог показать обои: видны системные обои», or «Ошибка: » with a Russian sentence for `display.errorCode` |
| «Сменить обои» | `show-installed` | the window at «Установлено» |
| «Изменить заставку» | `show-screensaver` | the window at the screensaver |
| «Недавние обои ▸» | `recent:<n>` in its submenu | round 2 of 1.0.0 (capability `catalogue`): sets that wallpaper, or plays that playlist («Плейлист: …»), on every display |
| «Сохраненные списки воспроизведения ▸» | `saved-playlist:<n>` in its submenu | plays that saved playlist on every display |
| — | | |
| «Открыть Мастерскую» | `show-workshop` | the window at «Мастерская» |
| «Настройки» | `show-settings` | the window at the settings |
| — | | |
| «Помощь и FAQ» | `help` | Wallpaper Engine's public help pages, `https://help.wallpaperengine.io/`, in the default browser |
| — | | |
| «Выкл. звук» or «Вкл. звук» | `sound-off`, `sound-on` | the sound of every wallpaper that shows (saved with it, as `mute` does, also into a playlist item); «Вкл. звук» while all of them are muted |
| «Пауза» or «Возобновить» | `pause`, `resume` | every display; «Возобновить» while all that show are paused or stopped (`stop-playback`) by the owner, and it ends both |
| «Следующие обои» | `next` | only while a playlist that can step plays: one of more than one item, on any display, and not one whose wallpaper the clock names (the mode `daytime`) |
| — | | |
| «Выход» | `quit` | ends the agent (the wallpapers go; launchd does not start it again after a requested end) |

- **The grey line's tooltip** (`MenuEntry.detail`, `StatusMenu.details`) holds what the menu
  listed line by line before increment 11: per display (named when there are several) the
  wallpaper, whether it plays or why it is held, a blank picture with the agent's own text, the
  playlist with "Плейлист «…»: 3 из 12" and the time until its next change, the last failure
  with the agent's English text, and audio response in words («Звук: слушаю», …).
- **Without a wallpaper** «Выкл. звук» and «Пауза» keep their places and are grey.
- **What is no longer in the menu**: «Предыдущие обои», the switches «Реакция на звук» and
  «Заставка», and «Показать заставку». The requests behind them are unchanged (`previous`,
  `set-rules`, `set-screensaver`, `screensaver start`); the window has the controls.
- **The entries that open the window** work only when the agent runs from an application bundle:
  its own executable is `<bundle>.app/Contents/Helpers/driftglass-agent` and the bundle has
  `Contents/Info.plist` (`AppBundleLocator`). In a development build they are grey, with the
  tooltip «Окно программы недоступно: запущено не из приложения».
- **How the window is opened**, on the click only: `NSWorkspace.openApplication` with the bundle,
  the arguments `--show <place>` (`installed`, `screensaver`, `workshop`, `settings`; the
  application also takes `monitors`, which no entry opens) and
  `createsNewApplicationInstance`. Arguments reach only a process that is started: when the
  application already runs, the new instance finds its lock held, hands the place to the running
  one and ends (the application's own hand-over); when it does not run, the new instance is the
  application. An agent with a run-time directory of its own hands it over in
  `DRIFTGLASS_RUNTIME_DIR`.
- `--no-status-item` leaves the item out.

### The name

On this Mac the visible name is «Wallpaper Engine»: the menu-bar item, its menu, the titles of
the wallpaper windows (`Wallpaper Engine (<display>)`, and `Wallpaper Engine — заставка
(<display>)` for the screensaver's own windows; seen in window lists) and the name of the audio
tap. Unchanged by the contract: every executable name, the label `local.driftglass.agent`, the
support folder, the file names `Driftglass.app` and `Driftglass Audio.app`, the `DRIFTGLASS_*`
variables. Where «Driftglass» or «агент» can still be read:

- `driftglass-agent --help`, `driftglassctl --help` and `--version` (development tools; the
  executable names stay);
- the log (`agent.log`), the English texts of errors and of `renderer.notes`, and the status in
  words that `driftglassctl` prints: diagnostics in English that say "the agent", and paths that
  hold the folder and file names above;
- `state.audio.lastError` when the audio helper is not found («… Contents/Helpers/Driftglass
  Audio.app», the file name the contract keeps).

No Russian text of the agent names the codename or calls the program an agent (tested:
`theNameIsWallpaperEngine`).

## Clicks on the desktop

docs/02-architecture.md, "Increment 4, finishing round: contract". Capability `clicks`, rule
`clicks` (default true).

**Who takes clicks.** A web page, always. A scene when its host lists `buttons` in `hello.takes`:
the `wm` host does (its engine hands a press and its release to the scene's scripts as
`cursorDown`, `cursorUp` and `cursorClick` on the layer under the pointer; tested in
`Packages/SceneHostWM` with a scripted scene), the mirage host does not (its engine has the
pointer's position and no button input at all: nothing to wire), the test host does (it marks
the place). A video takes none. `renderer.scene.takesClicks` says it for the scene that shows.

**The monitor.** While the rule is on and a wallpaper that takes clicks is playing (or is about
to: the policy says play and a scene host that was ended while unseen is still starting), the
agent has one global event monitor, `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown,
.leftMouseUp])`. It gets copies of the events that go to other applications, cannot change or
hold them, and needs no permission for mouse events (Apple's documentation and the SDK header:
only key-related events need accessibility trust). Installing it caused no permission request
and no prompt on this Mac (measured, NOTES.md); that events then arrive at an agent under
launchd has not been seen yet (see "What is not known"). It is removed the moment no such
wallpaper plays: the desktop is covered, the owner paused, the wallpaper was stopped or is a
video (those four are tested; the lock, sleep and the power rules hold a wallpaper through the
same policy). Two cases were added by the review of this round, both tested through the agent:
a pause while a fade is being prepared (the outgoing wallpaper still plays on then, and the
monitor goes with the pause all the same), and a wallpaper whose renderer has failed, such as
a page whose web content process was killed: the monitor and the pointer go within one tick of
the pointer timer (a thirtieth of a second) and stay away until the watchdog has made the page
again. With the rule `clicks` false it is never installed. `state.clicks.monitoring` says whether it exists now, and the log has a line for
each coming and going (`clicks: watching the left mouse button ...`). The wallpaper window
itself takes no click (`ignoresMouseEvents`, checked at every reassert): Finder gets every click
as always.

**Was it the desktop.** For a press the agent reads the window server's list of windows on
screen (`CGWindowListCopyWindowInfo`: number, owner, level and bounds, which need no permission;
no titles, nothing is captured) and asks it which window a mouse-down at the pointer's place
goes to (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`, the window server's own
hit-test). `DesktopClicks.decide` (AgentCore, a pure function of that list; `DesktopClicksTests`
feeds it lists written by hand) forwards the press when

- one of the agent's wallpaper windows whose wallpaper takes clicks is on screen at that place, and
- the window that takes the click is Finder's desktop window (owner `com.apple.finder`, level
  `kCGDesktopIconWindowLevel`), or the wallpaper window itself, or a window behind the wallpaper
  window (no Finder window is there, and the click fell through to the system's desktop picture).

Everything else is not the desktop and is not forwarded: a window of an application, the Dock,
the menu bar and whatever is above it (a menu, a panel, the lock screen), a widget on the
desktop, a display or a Space where no such wallpaper of ours is on screen. The hit-test is
there because the list alone cannot say which windows take clicks: on this Mac another
application keeps see-through windows over the whole screen at levels 25, 27 and 1000, which the
list shows like any opaque window; the window server passes them over (measured, NOTES.md).
Should the hit-test name nothing that is in the list, the topmost window of the list that is not
fully transparent is taken, which can only err towards not forwarding.

**A click on a Finder icon reaches the wallpaper as well.** It cannot be told from a click on the
empty desktop without the Accessibility permission, which is not asked for (the contract says
so). Finder gets the click in any case.

**The place** is the pointer's position when the handler runs (`NSEvent.mouseLocation`, as for
the pointer), not what the event carries: what a copy of another application's event has in its
location and window fields was never seen here, so they are written into the log line of a
forwarded press (`the event itself named window ... and the place ...`) and decide nothing.

**What the wallpaper gets.**

- A web page: `mousedown` at the element under the pointer; at the release `mouseup` at the
  element under the pointer then, and `click` at the nearest element that holds both (the same
  element when the pointer did not leave it), as a browser does. `button` 0, `buttons` 1 and 0,
  `clientX`/`clientY` in the page's points, mirrored with the page when `flip` is on. Synthetic
  like the pointer's `mousemove` (`isTrusted` false) and no user gesture ("Web wallpapers",
  "Isolation"): the page's listeners hear them. When a listener of the press removed the
  element that was pressed, there is `mouseup` and no `click`, as in a browser. The
  dispatched `click` runs what the element itself does on a click, as `element.click()` would:
  a checkbox is ticked, a button's handler runs, a link is followed (`WebClickTests`); a
  navigation that such a link starts is judged by the rules of "Network" like any other, so a
  link to another host is refused. `mousedown` and `mouseup` alone trigger nothing of the
  browser's own (no focus, no selection). The element of the press is remembered in the script
  world the page cannot reach.
- A scene: `pointer` with `buttons` 1 at the place of the press and 0 at the place of the
  release, through the geometry the pointer's position goes through (the rectangle of the
  scaling mode, the mirror). A press over the bars beside the picture is not on the scene and is
  not forwarded; a release there ends the press at the nearest place of the picture. The
  pointer's positions in between carry the button.

A release is forwarded when its press was, wherever the pointer is then, unless the wallpaper
that took the press is no longer there to take it: the page's process has ended, or the scene's
host was ended, started again or loaded the scene again in between (the log then says `not
forwarded`). A press whose wallpaper stops playing before the button comes up ends there
(`cancel`): the page gets `mouseup` and no `click`; a scene host is told that the button is up,
which for a host is a release (the protocol has the state of the buttons and no other word).
Neither is counted as a click.

**Counts.** `renderer.web.clickEvents`: clicks the page really got, counted when the page
answers that `mousedown`, `mouseup` and `click` were all dispatched (a moment after the
release; not for a release that never reached the page, and not when the page got no `click`).
`renderer.scene.clickEvents`: releases that were sent to the host that took the press, with the
scene still loaded as it was at the press. `state.clicks`, beyond the contract, so that a
click that never arrived can be told from one that was not on the desktop:

| Field | Meaning |
|---|---|
| `monitoring` | the monitor for the mouse button exists now |
| `pointer` | the pointer's position is being read now |
| `presses` | presses of the left button the agent was told of since it started |
| `forwarded` | of those, the ones that went to a wallpaper |
| `ignored` | the ones that did not |
| `lastIgnored` | why the last of those did not: `window`, `dock`, `menu-bar`, `widget`, `no-wallpaper` (no wallpaper of ours that takes clicks is on screen there), `not-ready` (it was the desktop, and the page or the scene host could not take it at that moment, or the place was beside the picture) |
| `hookPresses` | presses that came from the test hook `click`; 0 in an agent without `DRIFTGLASS_TEST_HOOKS` |

A press that is not forwarded is counted and not written anywhere, and nothing says which
application it was in. A forwarded press and its release are log lines of this shape (written
out from the code: the hook's lines end `(the test hook said it was the desktop)`, and a real
click has not produced one yet):

```
click: press at 1012,331 on display 1 [finder-desktop] forwarded to the web wallpaper (a mouse-down there goes to window 62 at level -2147483603; the event itself named window 62 and the place 1012,331)
click: release at 1012,331 on display 1 forwarded to the web wallpaper
```

Whether the release became a click is the wallpaper's count (`clicks N` in `driftglassctl
status`). When it did not, the page's own log line says why (`web <item>: the release gave no
click: ...` or `the mouse button (up) did not reach the page: ...`).

`driftglassctl status` and `driftglassctl rules` print a line `clicks: the left mouse button is
watched ...; N press(es) seen since the agent started, N forwarded to a wallpaper, N not on the
desktop`, and the wallpaper's own count with its page or scene lines. `driftglassctl set-rules
clicks=false` switches the whole thing off.

**Did a real click of the owner arrive?** With an agent of this round installed (`driftglassctl
capabilities` lists `clicks`) and a wallpaper that takes clicks showing on the visible desktop,
after he has clicked on it:

```sh
/Applications/Driftglass.app/Contents/Helpers/driftglassctl status | grep -i 'click'
grep 'click: ' "$HOME/Library/Application Support/Driftglass/agent.log" | tail -5
```

The first prints the line `clicks: the left mouse button is watched ...; N press(es) seen since
the agent started, N forwarded to a wallpaper, N not on the desktop (the last one: ...)` and the
wallpaper's own count (`clicks N`). `0 press(es) seen` after he clicked while it said `watched`
means the monitor was handed nothing; presses seen and none forwarded means the decision said
"not the desktop" (`the last one:` says why). The counts start at 0 with every start of the
agent; the log keeps the forwarded ones.

**What is not known.** No test may post a mouse event to the system, so everything above from
the monitor's handler onwards was driven by the test hook `click`, and the monitor itself was
only installed (in every test agent, for real) and never fed. Not seen on this Mac: a real click
arriving; whether the window server delivers mouse events to the monitor of an agent that runs
under launchd, whose own check for Input Monitoring answers "unknown" (it did for the agent of
increment 4, which had no monitor; from a terminal the answer is the terminal's); what the
event's own location and window fields hold; the list and the hit-test called from the bundled
agent (they were called by test agents started from a terminal); a second display; a real scene
whose scripts listen for clicks.

## A scene that draws nothing (the picture check)

A scene can load "ok" and draw one flat colour: a model the engine reads and cannot draw, a
shader that comes out black. The load report does not show it; the frames do. Agent 0.5.0
announces the capability `picture-check` and looks at the frames (docs/02-architecture.md,
"Agent: a scene that draws nothing").

- **The looks.** At 1, 2, 3 and 4 s of the scene's playing time after the first frame the
  renderer reads **every pixel** of the frame its layer shows: the lowest and the highest value
  of each colour channel (`SceneSurface.colourRange` of SceneHostKit). A scene whose only
  drawing is a line two pixels thick or a dot of a few pixels is a picture, wherever it lies;
  the grid of 384 points that was read until the review of increment 5 missed such a line at
  94 % of its places. The frame is the one the layer keeps marked in use, so the host does not
  draw into it meanwhile; it is read under one `IOSurfaceLock` and nothing of it is kept. A
  frame with a picture in it is left after its first band of rows; a frame of one colour is read
  to its end. The three colour channels count, the alpha channel does not.
- **The scene's own time.** The clock of the check counts the scene's clock, not the wall
  clock: the time that passes is multiplied by the playback rate in force (`renderer.scene.rate`,
  the option `rate`). At rate 0.5 the looks come at 2, 4, 6 and 8 s of the wall clock, at rate 4
  after a quarter, a half, three quarters and one second. A rate that changes in the middle
  counts from there. (Counted in wall time, a scene that is black for its first 3.8 s was called
  blank at rate 0.5, when its own clock stood at 2 s.)
- **The verdict** (`PictureCheck`, AgentCore, pure). When every pixel of every look has the same
  colour, within 2 of 255 per channel over all looks together, the picture is `blank`. As soon
  as one look is not uniform (in itself or against the looks before it: a flat colour that
  changes is a picture) it is `ok` and the looking ends. Until then it is `unchecked`. A scene
  that fades in is black at the first looks and `ok` at a later one.
- **`blank` is not final.** While the picture is blank the frame is looked at again every 5 s of
  playing time (`PictureCheck.againEvery`; about 2 ms for a frame of one colour at 2559x1664).
  The first look that finds something makes the picture `ok`: the note and the menu line go
  away, and under `auto` what the item remembers is corrected (below). Such a look writes a log
  line only when it changes the verdict.
- **Time that does not count.** The clock of the check runs only while the scene plays and its
  frames reach the layer: not while the wallpaper is held (paused by the owner, covered, locked,
  asleep, a power rule), not during a load inside the host or a resize, not without a host. A
  scene that stands still (an engine that draws on demand and publishes one frame) is looked at
  all the same: the check reads the frame the layer has, it does not wait for new ones. A host
  that is started again before the verdict is looked at from its first frame, and so is a scene
  that is loaded again inside its host (a property or the sound that needs a load) before the
  verdict; a verdict that is in stays (a restart of the same engine draws the same picture).
- **The status.** `renderer.scene.picture` is `unchecked`, `ok` or `blank`; `pictureLooks` (0 to
  4, the looks of the check proper) and, for a blank picture, `pictureColour` ("r g b", 0 to 255)
  are beyond the contract. A blank picture adds one sentence to `renderer.notes`: which engine,
  which colour, and whether another engine is being tried, was named, or drew nothing either. A
  blank picture is not a failure: the wallpaper plays, `display.playing` is true, nothing is
  rebuilt. A frame that cannot be read (not a BGRA surface that can be locked; no host of ours
  delivers one, and no test produces it) leaves the picture `unchecked` for as long as that host
  runs, and a note that begins with `PictureCheck.unreadableNote` says so.
- **Under `auto`** a blank picture is treated like a weak load. The next engine of the plan that
  has not already failed to load this scene is started (the engine that drew nothing keeps
  showing until the other one has its first frame, as in the comparison of loads), takes its
  place at once, and is looked at in turn. `renderer.scene.tried` gets the engine that drew
  nothing with the code `scene-blank`; an engine that was started for it and could not load the
  scene is listed with its own failure code. When the new engine draws, it stays. When every
  engine is blank, the one with the better load report stays (fewer issues, then fewer
  unresolved files; on a tie the one that was showing first) and the picture stays `blank`: the
  agent goes back to it with one more start when it is not the one that shows.
- **Remembered per item** like the comparison of loads: `SceneEngineOutcome` gained `picture`
  (`ok`: this engine draws and another drew nothing; `blank`: no engine draws). With that in
  the state the next `set`, a rebuild and a restore start the kept engine alone; the picture is
  still looked at and reported. An outcome without `picture` (only loads were compared) does
  not stop the look at the other engine. A named engine is never switched and nothing is
  remembered.
- **What is remembered can be wrong, and is not kept then** (review of increment 5):
  - An outcome holds only for the host executables it was found with. `SceneEngineOutcome.hosts`
    records, by engine name, the size and the modification time of every host of the order
    (`SceneEngines.hostIdentity`); when one of them is another file now (an update of the
    application, a build), an engine came or went, or the outcome has no `hosts` (written by
    an agent before 0.5.0), the outcome is dropped at the next `set` and the engines are
    compared afresh. So a `blank` found with an older host does not outlive that host.
  - A `set` that names an engine drops what is remembered for the item: the owner overruled the
    agent, and «auto» afterwards compares afresh.
  - A later look that contradicts it corrects it: a remembered `blank` becomes `ok` when the
    kept engine is seen to draw (a scene that stays black for longer than four seconds, or one
    a property change made draw), and a remembered `ok` becomes `blank` when its engine draws
    nothing now (the engine that drew nothing before is not started again for that).
  - Forgotten when the scene file changes, like every outcome.
  The log says each of these (`what was remembered about its engines is dropped (...)`).
- **A property changed** while the picture is `blank`: the four looks are taken again (a value
  may be what the scene was missing); nothing is switched for that.
- **A fade** that begins while another engine is being started for a blank picture gives that
  start up (`releaseForTransition`), so no host of the old scene is left next to the new one;
  nothing is remembered then.
- **In words.** `driftglassctl status` prints `picture: ok`, `picture: BLANK: …` (with "it is
  looked at again every 5 s of playing"), `picture: not checked yet` or `picture: NOT CHECKED:
  …` for frames that cannot be read, and `tried <engine> [scene-blank]: …`. The menu-bar item
  shows «Сцена загрузилась, но рисует пустой кадр» under the state line of the display (the
  agent's own sentence is the tooltip), or «Сцена рисует пустой кадр: пробуем другой движок»
  while the next engine is being started.
- **What it costs.** Nothing runs per frame. A look at a frame with a picture in it reads its
  first 64 rows; a look at a frame of exactly one colour compares every row with the row above
  it (one pass of `memcmp`); rows that differ are counted with vImage's histogram, 64 at a
  time. The figures measured at 2559x1664 are in NOTES.md ("Review of increment 5").
- **Tests without a desktop.** `PictureCheckTests` (AgentCore: the verdict, the later looks, the
  choice between blank engines, the outcome and its hosts, the shapes, the menu),
  `PictureCheckRendererTests` (the renderer against `scenehost-test --picture flat`,
  `flat-for=<s>`, `line=<n>`, `dot=<n>`, still scenes, holds, another rate, a load inside the
  host, `auto`, a remembered answer that is corrected, a fade), `PictureCheckEndToEndTests`
  (the agent as a process with the times of the contract, hidden window: `auto`, a named
  engine, every engine blank, a restart, a pause, a replaced host, half the rate, a scene that
  draws late).

## Screensaver

docs/02-architecture.md, "Increment 7 contract", section "Agent: the screensaver". Capability
`screensaver`. Not the system's screen saver (a `.saver` runs sandboxed in `legacyScreenSaver`
and could reach none of this): the agent shows it itself.

**Settings.** `{"request":"set-screensaver","screensaver":{...}}` changes the names given (JSON
null puts one back to its default); they are saved in `agent-state.json` and restored after a
restart.

| Name | Values | Default | Meaning |
|---|---|---|---|
| `enabled` | true, false | false | It starts by itself |
| `idleMinutes` | 1 to 120, whole | 10 | Minutes without input before it starts |
| `source` | `"current"`, or an object with what `set` takes (`path`, `muted`, `properties`, `allowNetwork`, `options`, `engine`) | `"current"` | Each display's own wallpaper, or one wallpaper on every display |
| `respectMedia` | true, false | true | Not while another program holds a display-sleep assertion |

An unknown name is `bad-request`, a wrong value `invalid-property` (the words of the rules);
`source` is checked as a playlist item is (an absolute path; it need not exist yet, see
`no-wallpaper`).

**`{"request":"screensaver","action":"start"|"stop"}`.** `start` shows it now, also while it is
switched off, a video plays or a power rule holds the wallpapers (the owner asked); it is refused
with `screensaver-blocked` while the screen is locked, a display sleeps or the system's screen
saver runs, and with `no-wallpaper` when there is nothing to show. The reply comes when it
shows: at once for `current`, after the item's wallpaper has its first frame otherwise (as for
`set`; `driftglassctl` waits as long). Input within the first 0.5 s after a `start` does not end
it, so the click that asked for it does not. `stop` ends it (nothing when it does not show).

**`state.screensaver`**: the four settings, `active` (from the start until the end, also while
its own wallpaper loads), `idleSeconds`, `startsIn` (seconds; absent while it cannot start, while
it shows, and while it waits for input after an end that was not input), `blockedBy` (absent, or
the first that holds of `disabled`, `locked`, `display-asleep`, `system-screen-saver`,
`no-wallpaper`, `battery`, `media`; the assertions are read only when nothing before them holds). Beyond the
contract: `starting`, `startedBy` (`idle`, `request`), `endedBy` (`input`, `locked`,
`display-asleep`, `system-asleep`, `system-screen-saver`, `session-inactive`, `request`,
`failed`, `displays-changed`), `waitsForInput`, `shows` (`current`, `item`), `level` (of its
windows while it shows), `intendedLevel` (`NSWindow.Level.screenSaver`, 1000), `hiddenTestWindows`,
`tookKeyboard`, `cursorHidden`, `windows` (`display`, `windowNumber`, `level` per display while it
shows), `error` and `errorCode` (the item could not be shown), `starts`, `ends`, `idleSource`
and `mediaSource` (`system` or `test-hook`), `mediaHeldBy` (with `blockedBy` `media`: the
processes). `battery` stands for both power rules (`onBattery` and `lowPowerMode`).

**Reading.** The idle time is IOKit's `HIDIdleTime` of `IOHIDSystem` (a property of the
registry, nanoseconds; the service is looked up once), read once a second while the screensaver
is enabled, every 100 ms while it shows, and not at all while it is off and not showing (one
`Timer`). No event tap, no global key monitor, no input device, no permission. The display-sleep
assertions are `IOPMCopyAssertionsByProcess`, read only, and only when a start would otherwise
happen (and for the status): the types `PreventUserIdleDisplaySleep` and
`NoDisplaySleepAssertion` at level on count; the agent itself, its scene hosts, the processes of
its renderers (the web content) and the audio helper do not, nor an assertion made on behalf of
one of them. The system's screen saver: its `com.apple.screensaver.didstart` / `didstop`
notifications, and its process (`com.apple.ScreenSaver.Engine` among the running applications).
Locked, asleep and another session come from the pause policy.

**The state machine** (`ScreensaverMachine`, AgentCore, pure). It starts by itself when it is
enabled, armed, the idle time has reached `idleMinutes` and nothing blocks. A start disarms it;
an end by input arms it again; any other end (a `stop`, a failure, a lock) leaves it disarmed
until the idle time has been below the threshold once, so it never starts again on its own
without input after the owner (or a client) stopped it. It ends at the first input: the moment of
the last input (now minus the idle time) lies after its start (0.5 s after it for a `start`
request; 50 ms of tolerance for the readings); at lock, display or system sleep, another session,
the system's screen saver, `stop`, a display that comes or goes, and when its own wallpaper fails.

**Showing `current`.** Each display's own window is raised to the screensaver's look and counts
as uncovered (so the wallpaper plays, also from a full-screen Space); a display without a
wallpaper shows black. No second renderer. Its playlist goes on and counts the time (the
wallpaper is seen). When it ends, the window goes back to its level (hidden again when the display
shows nothing).

**Showing an item.** The wallpaper is made once (`makeWallpaper`, as for a playlist item: values
it does not accept are skipped) and shown by a session of its own per display, in a window of the
screensaver's look (`Wallpaper Engine — заставка (<display>)`). The displays' own wallpapers are held
meanwhile: the pause reason `screensaver` (not a visible hold: nobody sees them), so nothing of
them plays, their playlists' time stands (they are not seen), their options and properties stay as
they are. When the item is a scene, the requests under way in the chain of `set` requests (a
`set`, a playlist change, a fade that is loading) finish first, then every display's own scene
host is ended and a picture of its last frame at full size stays (`releaseForTransition`, as for a
fade), so that two scene hosts never run next to each other. A display's scene that finishes
loading while it is held for the screensaver (that request, a rebuild, a `set` sent while it
shows) ends its host at once and keeps a picture of its frame (`endHostHeldForScreensaver`), not
after the scene idle time. When it ends its windows are hidden at once, its renderers ended (a
scene host is waited for until it is gone), its windows freed at once
(`AgentController.letClosedWindowsGo`), and then the own wallpapers play on: the same
item at the same place, a scene from the clock where it stood, a video from its position, the
playlist with the time it had. An item that cannot be shown fails the start with its own code
(`error`, `errorCode`); a wallpaper that fails while it shows (after its rebuilds) ends it. Its
sound is the item's (`muted`, default true).

**Several displays** (second stage of increment 7). With `current` every window of the
displays' own sessions is raised (in `span` the span's window on each display, which goes on
showing its part); with an item there is one session per display whatever the layout (in `span`
too: the item is not stretched), and only the first display's copy plays the item's sound.
`windows` lists every display. A display that comes or goes (or changes its backing scale or
pixels) while it shows ends it (`displays-changed`), and so does `set-layout`; both end it before
anything of the new arrangement is loaded and wait until its scene hosts are gone
(`ScreensaverController.waitUntilEnded`). Tested on three split displays in both layouts
(`LayoutEndToEndTests.theScreensaverCoversEveryDisplay`) and with slow loads
(`ReviewSevenEndToEndTests`).

**Input.** A real agent raises its windows to `NSWindow.Level.screenSaver` on every Space
(full-screen ones too: `fullScreenAuxiliary`), lets them take mouse clicks (a click ends it
through the idle time and never reaches the application below), reads the front application
(`NSWorkspace.frontmostApplication`) and makes itself the active application with one key window
that swallows every key (no beep), hides the cursor (`NSCursor.hide`), and when it ends shows the
cursor, lets the key window go and gives the front back to that application
(`NSApp.yieldActivation(to:)`, `activate(from:options:)`; `NSApp.deactivate()` when there was
none). No synthetic event, no Accessibility.

**A test agent** (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`) does none of that: `ScreensaverPresentation
.plan` gives it its hidden level (desktop-2, below the desktop picture), no full-screen Spaces, no
clicks, no activation, no cursor, no front application, and `ScreensaverController` checks the
hook again before each of those steps. `state.screensaver` says `hiddenTestWindows`, the `level`
its windows have and the `intendedLevel` a real agent would use;
`ScreensaverEndToEndTests.aTestAgentNeverRaisesActivatesHidesTheCursorOrTouchesTheFrontApplication`
checks it with both sources against the window server's list (no on-screen window of the agent
at or above the desktop level), `NSRunningApplication.isActive` and the front application, and
looks at the picture of the hidden screensaver window.

**In words.** `driftglassctl screensaver` prints one line (`screensaver: on, after 10 min without
input, shows the current wallpapers, not while a video plays; starts in 532 s; idle 68 s`);
`driftglassctl status` has the same line. `set-screensaver <name>=<value>...` (`source=current`
or `source=<path>` with `--sound`, `--engine`, `--option`, `--property`, `--allow-network` for
the item) and `screensaver start|stop`.

**Tests.** `ScreensaverTests` (AgentCore: settings and request, the machine, the blocks, the
plan, the readers with a measurement of the real ones, the status, the menu, the client) and
`ScreensaverEndToEndTests` (the agent as a process with the test hooks: the idle start and the
end at input, the guard, an item over a held playlist with pictures and one scene host, an item
that cannot be shown, the blocks and what ends it, the grace of a request and no restart after a
stop, saved settings, the menu, the client, and the cost of the polling).

## Displays and layouts

docs/02-architecture.md, "Increment 7 contract", section "Agent: displays". Capability `layout`.

**What a display reports.** `state.displays[]` has, besides the fields of before, `uuid`
(`CGDisplayCreateUUIDFromDisplayID`), `name` (`NSScreen.localizedName`), `frame` (`x`, `y`,
`width`, `height` in **AppKit's global points: `NSScreen.frame`, the origin at the lower-left corner
of the main display, y upward**; the window app reads them so), `pixels` (`width`, `height`: the
panel's when the agent can read it, else points times the backing scale), `main` and `builtin`.
In `span` every display of the span reports the one wallpaper (with its playlist), its own window
and, beyond the contract, `spanPart`: its part of the box in points from the box's top-left
corner (y down). The list is sorted by display id. Beyond the contract, `state.span` (`frame` of
the box in global points, `pixels` it is drawn at, `scaled`, the `displays` in the order of their
parts), `state.displayChanges` (changes acted on) and `state.testSplitDisplays` (the hook).

**`{"request":"set-layout","layout":"separate"|"clone"|"span"}`** is carried out in the chain of
`set` requests and replies when every display shows what the new layout gives it; `state.layout`
says the layout in force; it is saved (`PersistedState.layout`) and in force again after a
restart, also with `--no-restore` (which only skips showing the saved wallpapers). An unknown
layout is `bad-request`. `driftglassctl set-layout <name>` and `driftglassctl layout` (the layout
and every display's place in words).

- **`separate`** (the default): as before increment 7.
- **`clone`**: a session per display, each drawing its own copy (its own player, host or page) of
  the one wallpaper or playlist. `set`, `set-playlist`, `stop`, `mute`, `set-properties`,
  `set-options`, `next` and `previous` that name a display are carried out for every display (a
  display that is not there is still `no-display`); `pause` and `resume` stay with the display. A
  playlist runs on every display from the same state (the same order and item), each with the
  time it is seen (as a playlist set for all displays always did). Only the main display's copy
  plays the wallpaper's sound (the others are told muted, a web page silenced through its volume factor, and keep the setting), so that it is not
  heard twice. A display that appears gets what the others show (a copy of the wallpaper, or the
  playlist where it is), whatever `--no-restore` says. That is decided in the chain of `set`
  requests (`showCloneCopy`): a `set` or a playlist change that is loading for the other displays
  when it appears finishes first and the new display gets its result. When no other display shows
  anything it goes on with the playlist it had when it went away during this run, or gets the
  layout's saved wallpaper (only when the agent restores, as at a restart).
- **`span`**: one session (internally the id `0xFFFFFFF0`, which no request needs) with one window
  per display; requests that name any of its displays reach it. Its render target is the
  bounding box of all displays in global points, drawn with the largest pixels per point of its
  displays and at most **7680 pixels a side** (a larger box is drawn smaller: `state.span.scaled`,
  and the window server scales it up). Each window holds the wallpaper laid out at the size of the
  whole box, placed so that the window shows its part (the rest lies outside the window and is
  clipped): the renderer's own layer in the first window, a **mirror** in each other one.
  - Video: the mirror is another `AVPlayerLayer` on the same `AVQueuePlayer` (one player, one item;
    the options, the mirror transform and the bars follow in every window).
  - Scene: one host draws at the box's pixel size; the mirror's live frames are a replica of the
    renderer's `SceneSurfaceLayer` (`SceneSurfaceLayer.makeReplica`, SceneHostKit): the same
    IOSurfaces, no copy, no mark of its own; the kept picture and the options follow. The pointer
    and clicks are mapped into the box (`SpanGeometry`), so a click on the third display lands at
    its place in the scene.
  - Web page: **not stretched**. `SpanWebRenderer` holds a `WebRenderer` per display at the
    display's own size; it is one renderer to the session (one playlist item, one set of options
    and properties); only the first display's page has the wallpaper's sound; the pointer and
    the mouse button go to the page under them. `renderer.notes` says "web pages are not
    stretched across the displays (the layout span): each display shows the page at its own size".
  - A playlist in `span` changes the one wallpaper.
- **What is kept when the layout changes.** From `separate`: the wallpaper or playlist of the main
  display (when it shows nothing: of the first display that shows something; beyond the contract)
  becomes the one of `clone` or `span`, and what each display had is kept in
  `PersistedState.separate`. Between `clone` and `span` the one wallpaper goes over (a playlist
  with its state). Back to `separate`: every display gets its own again from
  `PersistedState.separate`. A display that already shows exactly what it is to show keeps it
  (the main display going to `clone`, for example): its renderer is not made again. Every other
  display's playlist ends and its wallpaper is shown anew; going to `span` the displays' own
  sessions go first and their scene hosts have ended before the span's host starts (one host at a
  time, as for a fade). While the layout is `clone` or `span`, `PersistedState.all` holds the one
  wallpaper or playlist.

**Changes of the displays.** `NSApplication.didChangeScreenParametersNotification` is not acted on
at once: macOS sends several for one change, so the agent waits for 0.5 s without another
(`scheduleDisplayChange`, `performDisplayChange`; the log says how many notifications it acted on,
`state.displayChanges` counts the changes). Then: a display that appeared gets a session; in
`separate` what is saved for its UUID (or the playlist it had when it went away during this run),
in `clone` what the others show; a display that went away is torn down with its renderer, its host
and its windows (closed and freed at once); in `span` the span is made again for the displays there
are now and shows what it showed (its playlist goes on where it was; the old host has ended before
the new one starts). In `span` "what it showed" is decided in the chain of `set` requests, after
the requests under way: a `set` that was loading on the old span counts, a span that was itself
still loading when the next change came hands on what it was given (`spanHandOver`), and so does a
span whose displays all went away for a moment; with nothing to hand on, a restoring agent shows
the layout's saved wallpaper. The span is laid out again when anything it is drawn with changed:
the displays, their frames, and also a backing scale or the panel's pixels behind the same frame.
A display that comes or goes (or changes) ends the screensaver.

**Cost** (`LayoutEndToEndTests.whatASpanCostsAgainstSeparate`, `DRIFTGLASS_MEASURE_SPAN=1`,
debug build, three split displays, NOTES.md "Increment 7, second stage"): the real scene Beach on
`wm` costs the agent 8.7 % of a core in `separate` (three hosts at 853x1664, 311 MB, 166 ms of GPU
per second together) and 4.0 % in `span` (one host at 2559x1664, 136 MB, 81 ms of GPU per
second), all at 30 frames per second; a video costs the agent 6.7 to 7.2 % with three players and
3.2 to 3.3 % with one player and three layers.

**Tests.** `LayoutTests` (AgentCore: the split hook, the geometry, the requests, the status, the
saved state, the client) and `LayoutEndToEndTests` (the agent as a process on two and three split
displays: the display fields, all three layouts with a scene and pictures of every window, a
spanned video, the pointer and a click mapped into the box, a display appearing and going away in
every layout with the hosts and windows counted and changes coalesced, the layout saved and back
after a restart, the screensaver on every display, a web page in `span`, a box beyond the maximum,
and the real scene Beach of `content/real/library` spanned by one `wm` host with a check that the
picture goes on across the edges of the windows). `ReviewSevenEndToEndTests` (the review of
increment 7, with the test host loading slowly as a real scene does): a span still loading when the
displays change again, a change during a `set` in span, every display gone for a moment and back, a
display appearing in `clone` while a `set` loads, the screensaver started during a fade that is
loading (never two hosts), `set-layout` while the screensaver shows (never more hosts than
displays), and the windows of a screensaver started right after a stop.

## Snapshot

Increment 11, capability `snapshot` (docs/02-architecture.md, "Increment 11 contract", round 1).
The window application takes one when its window opens and sends `restore` for «Отмена».

- `{"request":"snapshot","action":"take"}` keeps what the agent would save at that moment
  (`PersistedState.snapshot`): the wallpaper or the playlist for all displays and per display
  (with sound, property values, network switch, engine, options and preset root; a playlist with
  its position, its history and the time it was seen), the layout, and what the layout
  `separate` held while another one is in force. Not the rules, not the screensaver's settings,
  not what was found out about scene engines. One slot: a new `take` replaces it.
- **A playlist's clock stands still in the snapshot** (`PlaylistSchedule.rest`): the time
  between `take` and `restore` is not time the playlist was seen. A timer playlist 100 s into
  its 600 s that is restored 700 s later, after a single wallpaper was looked at, comes back at
  the same item with 500 s to go. (A daily time that passed meanwhile is due, as after a start.)
  The same holds for every playlist that is kept while it does not play and begins again
  (`playPlaylist`, `resumePlaylist`): what `separate` holds during another layout, the saved
  state, a display that was away.
- **What is saved and did not show** is remembered as such (`WallpaperSnapshot.notShown`, by
  display): the agent was started with `--no-restore`, the restore guard kept the saved
  wallpaper away, or it could not be shown. A restore leaves such a display empty; the saved
  state itself comes back whole, so the next start still restores it. A display whose restore
  at the start is still on its way counts as showing its wallpaper (`expectSavedShow`).
- `{"request":"snapshot","action":"restore"}` makes the snapshot the saved state again and shows
  it the way a start does (`restoreSnapshot`, `showSavedState`): the layout becomes the
  snapshot's (sessions are made anew where it needs other ones), and every display shows what
  is saved for it, which is the entry a start takes (`PersistedState.entry(forDisplayUUID:)`),
  in `clone` too, where each display's playlist position is in its own entry. A display that
  already shows exactly that keeps it, with no new load (a wallpaper: the same path, sound,
  values, options, engine, network switch and preset root; a playlist: the same list at the
  same item; such a playlist goes on with its own clock); one the snapshot has nothing for, or
  that showed nothing when it was taken, is stopped. Anything else is loaded again, as a start
  loads it. Like a restore at start it does not end the owner's pause. The snapshot stays in
  its slot. Without one: `no-snapshot`.
- `{"request":"snapshot","action":"drop"}` forgets it; never an error.
- **All three run in the chain of `set` requests, in the order they were asked**, and each is
  answered when its turn has come: a `set` still under way is part of what `take` keeps; a
  `drop` waits for a `take` or a `restore` asked before it (a `take` asked first does not
  survive it, a `restore` asked first is carried out); a `restore` asked right behind a `take`
  finds its snapshot. So a `drop` sent while a scene loads is answered when the load is over.
  A screensaver that shows ends when a snapshot is restored.
- `state.snapshot`: `takenAt` (seconds since 1970), `layout`, `entries` (how many saved entries
  show something; one that no display showed when the snapshot was taken is not counted);
  absent while none is held. `driftglassctl snapshot take|restore|drop`.
- **Held in memory**: it does not outlive the agent. After a restart `restore` answers
  `no-snapshot` and the displays show what was last saved, which is what the owner last chose.

## The Steam row

Increment 11, amendment of 2026-12-02, capability `steam-row` (docs/02-architecture.md, "The real
Steam row, and the Steam client downloads"). The purchased row of Wallpaper Engine in the owner's
Steam shows «ЗАПУСТИТЬ» because one record of the client's application cache is patched; Valve's
newer record replaces the patch now and then, and it can be written again only while no Steam
client runs. The agent is always there, so it asks the row helper to look.

- **What runs**: `<the folder of the agent's executable>/driftglass-steamrow patch --if-needed
  --json` (in the bundle: `Contents/Helpers/driftglass-steamrow`, a product of LibraryKit), as a
  child with no input, its one JSON object read from its standard output
  (`SteamRowHelperOutput.parse`: `installed`, `patched`, `steamRunning` and `result` must be
  there; `changeNumber`, `launcher`, `detail` may be; `backup` is not kept). Never a path from a
  request.
- **When**: at the start of the agent, and after the last `steam_osx` process has ended; at most
  one run a minute (`SteamRowSchedule`). The process list is looked at every 5 s with
  `proc_listallpids` and `proc_name` (`ProcessList`; no permission, no other application
  addressed), so a run begins within about 5 s of the client's end; when the last run began less
  than a minute before, it begins when that minute is over. A client that is seen running again
  before such a delayed run began takes the run back (the helper could only answer
  `steam-running`); its next end makes one due again. The run of the start is made whatever the
  client does. Nothing else makes a run due.
- **The agent reads and writes no file of Steam.** Everything about the Steam folder is the
  helper's, behind its own gate.
- **`state.steamRow`**: `installed` and `patched` (the helper's words; false until a run could be
  read), `steamRunning` (the agent's own look at the process list), `lastRunAt` (seconds since
  1970 when the helper was last started; absent before the first run), `lastResult` (the
  helper's `result`: `ok`, `already`, `patched`, `unpatched`, `steam-running`, `not-installed`,
  `format-changed`, `failed`; or the agent's own: `not-run`, `disabled`, `helper-missing`,
  `helper-failed`), `lastDetail` (the helper's `detail`, or the agent's words). Beyond the
  contract: `runs`, `running`, `launcher`, `changeNumber`, `lastExit`.
- **A missing or failing helper is state, never a loop.** No file at the helper's place:
  `helper-missing`. It cannot be started, prints nothing that can be read, or runs longer than
  60 s (it is ended: SIGTERM, then SIGKILL): `helper-failed`, with the reason in `lastDetail`;
  `installed` and `patched` stay what the last readable run said. Nothing is tried again before
  the next start of the agent or the next end of a Steam client.
- **Only the owner's agent touches the real Steam** (the rule of the audio helper): an agent
  whose run-time directory is the default one runs the helper next to itself, whatever its
  environment says. Any other agent (every test, `tools/real-pass.sh`, the self-test) runs no
  helper and looks at no process list (`lastResult` `disabled`), unless it is given a fake Steam
  root (`DRIFTGLASS_STEAMROW_ROOT`, passed on as `--steam-root`) or, in the test mode, a helper
  of the test's own (section "Test hooks"). The variable `DRIFTGLASS_STEAMROW_ALLOW_REAL` is the
  helper's own and the agent never sets it.
- `driftglassctl status` prints one line about it.

## Round 2 of 1.0.0

docs/02-architecture.md, "Increment 11 contract", "Round 2: the window and the settings as
Wallpaper Engine". Message shapes stay version 2; a client asks `state.capabilities`. What was
decided and measured while building is in `NOTES.md`, "Increment 11, round 2".

### Playlist modes (capability `playlist-modes`)

`set-playlist` takes 1 to 1000 items (500 before). The same wallpaper may be in the list several
times: each place has its own `key` (the agent tells places apart by the key, not by the path).

| Field of `playlist` | Values | Default | Meaning |
|---|---|---|---|
| `mode` | `timer`, `daily`, `manual`, and new: `logon`, `daytime`, `weekday` | `manual` | below |
| `changeOnVideoEnd` | true, false | false | mode `timer`: a video item is left when it has played to its end once, whatever the timer says (whichever comes first). Only video wallpapers end; scenes and pages do not |
| `changeWhilePaused` | true, false | false | the playlist's time counts, and its change is made, also while the wallpaper is held or cannot be seen; the new wallpaper is then held as the old one was |
| `beginFirst` | true, false | false | at a start of the agent the playlist begins with its first item instead of the saved position (not in `daytime` and `weekday`) |
| `intro` | true, false | false | with `beginFirst` and at least two items: the first item shows at a start only; `next`, `previous` and the timer go through the others |
| `weekStart` | 0 (Monday) to 6 (Sunday) | 0 | mode `weekday`: the day the first item belongs to |
| `dayEnd` of an item | a share of the day above 0 and below 1 (Wallpaper Engine's `daytimeend`), or `"HH:MM"` | none | mode `daytime` |

- **`logon`**: one step (in the playlist's `order`) at the agent's first start in each login
  session, none otherwise; `next` and `previous` work. The login session is told by the login
  window's process (its pid and start time, with the time of the boot); an agent that is started
  again in the same login steps nothing. The session the playlist is set in counts as acted in.
- **`daytime`**: the items share the day in the order of the list, from 00:00 to 24:00. An
  item with `dayEnd` ends there; the items without one share the time up to the next marker (or
  midnight) equally; the last item always ends at midnight. The markers must rise, or the
  request is refused (`invalid-property`, the item named). The item whose part holds the local
  clock shows; `next` and `previous` are refused with `no-playlist-step`, and the menu has no
  «Следующие обои». `order` says nothing. A marker is a time on the wall clock (its hour,
  minute and second over 24 hours), also on a day when the clock is set forward or back: "12:00"
  changes at noon, a marker inside the hour that is skipped changes when the clock jumps over
  it, and one inside the hour that is shown twice holds twice (review of round 2: the share was
  taken from the time since midnight, an hour off on such days).
- **`weekday`**: at most 7 items (`invalid-property` beyond); item *n* shows on day
  `weekStart + n`, and fewer than seven items go round. `next` and `previous` work, and what
  they show stays until the day changes.
- In `daytime` and `weekday` the change is made when the wallpaper is seen (or at once with
  `changeWhilePaused`), once, however many parts passed meanwhile; an item that cannot be shown
  is not tried again until the clock names another one. A start of the agent shows the item of
  the hour or the day.

`state.displays[].playlist` gains `canStep` (false in `daytime` and for a list of one item),
`changeOnVideoEnd`, `changeWhilePaused`, `beginFirst`, `intro` (true only when the first item
really is an intro), `weekStart` (mode `weekday`) and `dayEnds` (mode `daytime`: for each item
the share of the day at which its part ends, the last one 1). `nextChangeSeconds` is the time to
the end of the part or to midnight in the two clock modes, and absent in `logon`.

`driftglassctl set-playlist` has `--change-on-video-end`, `--change-while-paused`,
`--begin-first`, `--intro`, `--week-start <0..6>` and the three modes; an item's `dayEnd` only
through `--file`.

Test hooks: the clock of `DRIFTGLASS_TEST_CLOCK=manual` drives every mode (hook `clock`);
`DRIFTGLASS_TEST_LOGIN_SESSION=<text>` names the login session.

### Playback rules (capability `playback-rules`; `other-audio`)

All in `set-rules` and `state.rules`, next to the seven older rules.

| Rule | Values | Default | Condition |
|---|---|---|---|
| `whenFocused` | `run`, `mute`, `pause` | `run` | another application is in front and has a normal window on the display. Finder, the Dock, the login window, Control Centre, Notification Centre, Spotlight and the program's own window do not count |
| `whenCovered` | `run`, `mute`, `pause-picture`, `pause`, `stop` | `run` (1.1.0; `pause` before) | the wallpaper's window is covered, or on another Space (`display.covered`) |
| `whenFullscreen` | `run`, `mute`, `pause-picture`, `pause`, `stop` | `pause-picture` (1.1.0; `pause` before) | a normal window of another application fills the display from edge to edge, the place of the menu bar included, while the wallpaper's window is covered |
| `whenOtherAudio` | `run`, `mute`, `pause` | `run` | another program plays sound. Only in an agent that announces `other-audio` |
| `whenDisplayAsleep` | `pause`, `stop` | `pause` | the display sleeps |
| `onBattery`, `lowPowerMode` | `keep`, `pause`, `stop` | `keep` | as before, with `stop` |
| `audioOutput` | true, false | true | false silences every wallpaper at once, whatever its own switch says |
| `audioGain` | 0 to 200, whole | 50 | «Громкость записи»: the 128 values a web page's audio listeners get are multiplied by `audioGain / 50` and stay within 0 to 1 |
| `audioThreshold` | 0 to 10 | 0 | «Порог записи»: a value below `audioThreshold / 100` is delivered as 0 |
| `safeMode` | true, false | true | «Защита от сбоев»: false switches the restore guard off (the saved wallpaper is restored at every start) |

- **Several rules at once**: every rule whose condition holds acts; the wallpaper is held when
  one says `pause` or `stop`, silenced when one says `mute`, unloaded when one says `stop`.
- **`pause`** holds with a pause reason: `app-focused`, `occluded`, `fullscreen`,
  `other-audio`, `display-asleep`, `battery`, `low-power`.
- **`mute`** silences the wallpaper without touching its own switch: `wallpaper.muted` stays,
  `wallpaper.mutedByRule` is true. The sound comes back 5 s after the last muting condition
  ended (`RuleMuteLatch`); a condition that returns within the 5 s keeps the mute. A `mute` or
  `unmute` of the owner meanwhile is kept and in force afterwards. `audioOutput` acts at once,
  both ways.
- **A rule never loads a wallpaper again, and the wallpaper goes on while it is silenced**
  (review of round 2; until then every mute by rule loaded a web page anew, and once more when
  it ended). A video's player and a scene host take the switch while they play. A web page
  cannot change its sound switch without a load, so it is silenced apart from the switch
  (`WallpaperRenderer.silencesApart`, `setSilenced`): the volume factor of the page (the one the
  option `volume` sets; every media element and every Web Audio destination of the page and of
  the frames of its own origin goes through it) is driven to 0 and, when the silence ends, back
  to the option's value. `renderer.web.silenced` is true meanwhile and `renderer.web.volume` is
  the page's own answer, 0. The option `volume` changed meanwhile is taken when the silence
  ends. The same holds for the second copy of a wallpaper in the layout `clone`. Only the
  owner's own switch still loads a page again; one he changed while a rule silenced the page
  is taken when the silence ends (one load then, with the note in `renderer.notes`). Not
  reached: a frame of another origin inside the page keeps the factor it was loaded with.
- **A rule that changes while a wallpaper loads** (a `set`, a reload, the renderer of a fade)
  reaches the new renderer before it plays: the end of the load compares what the renderer
  was made with to what holds then (review of round 2: a mute that arrived during a load was
  lost, and so was its end; the status said `mutedByRule` all the same). A renderer that does
  not take it is told again when it plays again and at the next watchdog round. The log names every load when it
  begins (`loading scene "…" with its sound on`).
- **The screensaver's own wallpaper** (source item) is silenced by `audioOutput` off and by
  `whenOtherAudio=mute` while another program plays (5 s latch as above), when it starts and
  while it shows; `state.screensaver.silencedBy` names the rules. The rules about what is in
  front of the desktop (`whenFocused`, `whenCovered`, `whenFullscreen`) do not apply to a
  screensaver: nothing is in front of it. For the same reason, while the screensaver shows a
  display's own wallpaper (source `current`), `focused` and `fullscreen` count as false for
  that display.
- **`pause-picture`** (1.1.0): see "Sound wins over a covered desktop" below. A wallpaper that
  plays sound plays on and only its picture is held; one that plays none is held as by `pause`.
- **`stop`** holds the wallpaper and unloads its renderer (the scene host ends, the page and the
  player go); the wallpaper stays chosen (`wallpaper.source`, the playlist, the saved state) and
  is loaded again when the condition ends. `wallpaper.stopped` is `rule: <names>`, and
  `wallpaper.unloaded` says the same in words. The window of a wallpaper stopped by
  `whenCovered` or `whenFullscreen` stays where it is, behind the cover (it is what tells the
  agent that the cover is gone); for every other stop it is ordered out, so that the system
  wallpaper shows and not a black window.
- **Stop is off while the window application is open** (`state.windowAppOpen`: a process with
  the bundle identifier `local.driftglass.app` runs): a rule's `stop` then holds like `pause`
  and nothing is unloaded (`playback.stopHeldBack` names the rules); when the application ends
  while the condition still holds, the rule stops. `stop-playback` is not a rule and always stops.
- **`state.displays[].playback`**: `conditions` (`focused`, `covered`, `fullscreen`,
  `otherAudio`, `displayAsleep`), `mutedBy`, `stoppedBy`, `stopHeldBack` (rule names),
  `muted` (true during the 5 s too) and, since 1.1.0, `soundKeptBy` (the `pause-picture`
  rules whose condition holds while the wallpaper plays sound, so that it plays on; absent when
  none does) and `pictureHeldBy` (the same rules, only while the renderer really holds the
  picture: a scene whose host draws at most 10 frames a second; absent otherwise).
- **Where the conditions come from**, none of it behind a permission: the application in front
  from `NSWorkspace` and its notifications; the windows on screen from the window server's
  list (number, owner, level, bounds; no titles, nothing captured), read only when
  `whenFocused` is not `run` or a wallpaper window is covered while `whenFullscreen` is not
  `run`; the cover from the window's own occlusion state; the display's sleep and the power
  state as before. They are looked at when one of them changes (an application comes to the
  front, starts or ends; the Space changes; the cover changes), at every watchdog round, and
  when the rules change.
- **`whenOtherAudio`** reads Core Audio's process objects every 2 s while the rule is not `run`
  (`kAudioHardwarePropertyProcessObjectList`, and of each object
  `kAudioProcessPropertyIsRunningOutput` and its pid): properties only, no tap, no device, no
  recording, no permission, and no property probe 4b did not read (the bundle identifier of a
  process object was read until the review of round 2; it is not any more). The agent's own
  sound does not count, all of it told by process id: its own process, its scene hosts, the
  WebKit helpers of its pages, the audio helper, and the processes `NSRunningApplication`
  lists for `local.driftglass.app` and `local.driftglass.audio`. A process counts while it
  runs output, also when what it plays is silence. Only the owner's own agent reads it (its run-time directory is the application's
  own, or `DRIFTGLASS_OTHER_AUDIO_ALLOW_REAL=1`); any other agent takes the test hook's word.
- **What the two capture rules reach**: `state.audio.gain`, `threshold` and `shapes`
  (`["web"]`). Scene hosts read the shared ring themselves, unshaped: for a scene the two
  rules are accepted and change nothing, which `shapes` says.
- Test hook `conditions` (with `DRIFTGLASS_TEST_HOOKS=1`): `focused`, `fullscreen`, `otherAudio`
  (for the display named, or for all) and `windowApp`, each true, false or `"real"`. A test
  agent never reads the real window application, and with `DRIFTGLASS_TEST_IGNORE_OCCLUSION=1`
  never the owner's windows: what is not said by the hook is false. The hook `clock` moves the
  5 s of a mute.

### Quality (capability `quality`)

Six more rules, Wallpaper Engine's «Качество»:

| Rule | Values | Default |
|---|---|---|
| `msaa` | `none`, `x2`, `x4`, `x8` | `none` |
| `postprocessing` | `disabled`, `enabled`, `ultra` | `enabled` |
| `shadows`, `volumetrics` | `disabled`, `low`, `medium`, `high`, `ultra` | `medium` |
| `reflection` | true, false | true |
| `textureResolution` | `full`, `half` | `full` |

The defaults are Wallpaper Engine's first-run preset «Среднее», which is what the wm engine
drew with before. The first five go to a scene host that lists `quality` in `hello.takes` (the
wm host) with every load; **a change loads the scene again** (`renderer.notes`: "the scene was
loaded again for the new quality settings"). `renderer.scene.quality` says what became of them:

```json
{"support":"host",
 "asked":{"msaa":"x4","postprocessing":"ultra","shadows":"medium","volumetrics":"medium","reflection":false},
 "inForce":{"msaa":0,"postprocessing":"ultra","shadows":"disabled","volumetrics":"disabled","reflection":false},
 "withoutEffect":["msaa","shadows","volumetrics"],
 "sceneScale":1}
```

- `support` `host`: the host took them. `inForce` is what the engine itself reports it draws
  this scene with, read back after the load; `withoutEffect` names the settings whose value in
  force is not the one asked for. The wm engine honours all five, each where the scene has
  something for it: multisampling only for a scene with 3D models (and at most 4 samples on
  this Mac's GPU: `x8` reads back 4), shadows only where the scene has lights that cast them,
  volumetrics only where it has volumetric lights; post-processing and reflections read back
  as asked. So for one of his flat 2D scenes `msaa`, `shadows` and `volumetrics` are listed in
  `withoutEffect`, truthfully.
- `support` `none`: the host has no quality settings (the mirage host, the test host). The
  rules are accepted and saved, nothing is loaded again, and `withoutEffect` lists all five.
- `textureResolution` is not a host setting here: `half` halves the share of the pixels scenes
  are drawn with (the rule `sceneScale` times 0.5, for both engines; `quality.sceneScale` and
  `renderer.scene.sceneScale` report the product). Textures themselves are not reduced.
- How they travel: `SceneHostKit`'s message types have no place for `quality` in `load` and no
  request `setQuality`, and that package is not this one's to change. The agent puts the
  settings into the `properties` of the `load` under the name `$driftglass.quality`, only for a
  host that lists `quality`; the wm host takes that entry out before the engine sees the
  properties (Packages/SceneHostWM/README.md, "Quality").

### Stop and play (capability `stop-play`), and `restore`

- `{"request":"stop-playback","display":<id, optional>}` is Windows «stop»: the wallpaper is
  held with the pause reason `stopped`, its renderer is unloaded and its window ordered out
  (the system wallpaper shows); the choice, the playlist and the saved state stay.
  `wallpaper.stopped` is `user`.
- `{"request":"play","display":<id, optional>}` is Windows «play»: it ends what `stop-playback`
  and `pause` asked for, and the wallpaper is loaded again. `resume` ends a pause only. A `set`
  or a `set-playlist` of the owner ends a stop, as it ends a pause. The menu's «Возобновить»
  is `play`.
- Neither is an error without a wallpaper. Not saved: after a start the wallpaper plays.
- The existing `stop` stays «Удалить обои»: the wallpaper is removed and forgotten.
- `{"request":"restore"}`: after a start that did not restore (`state.restoreSkipped`, the
  restore guard, the rule `safeMode`), shows the saved wallpapers and playlists the way a start
  does and takes `restoreSkipped` away. Without a skipped restore it changes nothing and is no
  error. (`driftglassctl stop-playback | play | restore`.)

### Options (capability `options`)

| Option | Values | Default | Meaning |
|---|---|---|---|
| `audio` | true, false | true | «Запись звука»: false gives this wallpaper silence instead of the captured sound (a page's listeners get one block of 128 zeros and are not served after it, a scene host is told that sound is off), and its display asks for no capture |
| `scaling` | also `free` | | «Свободный»: all of the picture at `zoom` percent of the size `fit` gives it, placed by `panX` and `panY` |
| `position` | 0 to 100 | 50 | «Позиция»: where the picture sits along the axis on which it does not match the display, for `fill` (what is cropped) and `fit` (the bars); 0 puts its left or top edge on the display's, 100 its right or bottom edge |
| `panX`, `panY` | 0 to 100 | 50 | `free`: the same for each axis |
| `zoom` | 10 to 1000 | 100 | `free`: percent of the `fit` size |

`wallpaper.optionSupport` says what each does for the wallpaper that shows: a video places its
picture in the agent's layer (all live). A scene whose frames the agent's layers place: `position`
only in `fit` (in `fill` the host crops the scene evenly itself: `none`), `panX`, `panY` and
`zoom` in `free`; a scene whose host places the picture itself is told `fit` for `free`, and the
four are `none`. A web page lays itself out: `none`. `audio` is `live` for a page and for a scene
whose host takes sound, `none` for a video.

### The catalogue (capability `catalogue`)

The window application writes `<run-time>/agent-catalog.json` (mode 0600, a file beside it
renamed into place):

```json
{"playlists":[{"name":"Вечер","playlist":{<what set-playlist takes>}}],
 "recent":[{"title":"Море","kind":"wallpaper","payload":{"path":"/abs/item","muted":false,"options":{...},"properties":{...},"engine":"auto","presetRoot":"/abs/preset","allowNetwork":false}},
           {"title":"Вечер","kind":"playlist","payload":{<what set-playlist takes>}}]}
```

The agent reads it for its menu: «Недавние обои ▸» (a playlist among them as «Плейлист: …»)
and «Сохраненные списки воспроизведения ▸», after «Изменить заставку». A click sets the
wallpaper or plays the playlist on every display, exactly as the request would (the playlist's
own `key`s and settings; a wallpaper's `payload` is what `set` takes without `request` and
`display`, only `path` is needed).

- The file is looked at when the menu opens and for every status reply (one `lstat`), and read
  again only when it is another file than last time. At most 50 playlists and 20 recent
  entries are shown. The file may be 32 MiB (4 MiB until the review of round 2, which was less
  than what the menu may show: 30 saved playlists of 1000 items are 4.5 MB).
- What is checked is what is read: the file is opened without following a link and without
  waiting (`O_NOFOLLOW | O_NONBLOCK`), its kind, owner, mode and size are read from that
  descriptor, and at most the limit is read from it. A link, a pipe and a folder are never opened.
- **A missing file, a file that is not the shape, a file that is no plain file of this user or
  that others may write, and an entry the agent would refuse** give empty lists (one grey
  «Пусто») or leave that entry out; nothing else is touched, nothing is retried in a loop, and
  the log says it once per file. `state.catalogue` reports `file` (`missing`, `ok`,
  `unreadable`), `playlists`, `recent`, `problem` and `skipped` (the entries left out, in words).
- A click on an entry that cannot be shown fails like the request it stands for.
- Wallpaper Engine's «Очистить список» is not there: the list is the application's.
- The reply to the test hook `menu` carries the submenus as `children` of their entry; the
  hook `menu-click` takes `recent:<n>` and `saved-playlist:<n>`.
- The hook `menu-items` answers with the real `NSMenu` the menu-bar item gets, built off screen
  by the same code (it belongs to no status item and is never shown) and read back from its
  items, submenus included; `menu-item-click` (`action`: `recent:<n>` or `saved-playlist:<n>`
  only) sends such an item's target its selector, as a click does.

### A preset's files and folders reach the page

Round 1 served a preset's `files/` behind the item folder; his real presets still asked for
nothing there. Since round 2:

- **A preset's value for a `file` property** (`"files/picture.png"`, either separator) and for
  a `directory` property (`"directories/pictures"`) is taken, when it is a path inside the
  preset's own `files/` or `directories/` folder: no `..`, no absolute path, no drive letter.
  A path of the Windows PC the preset was made on names nothing here and is left out with a
  line in `wallpaper.issues`. `set` and `set-properties` take the same values (with
  `presetRoot` for a client that sends a preset's values itself); `settable` in the status
  stays false for the two types (there is no control for them yet).
- **What the page gets** as the property's `value` is an address relative to the page,
  percent-encoded component by component: `files/my%20picture.png`. A page that uses it
  relatively gets the file. A page that builds `'file:///' + value`, as Wallpaper Engine's
  guide says and his base pages do, is helped by a page script (`WebScripts.presetAddresses`):
  exactly a `file:` address whose path begins with `files/` or `directories/` is turned into the
  page's own origin, where the item scheme answers it from the item folder and then from the
  preset's folder. It catches `src` and `poster` of pictures and media (also outside a
  document), `setAttribute`, style declarations, `fetch`, `XMLHttpRequest.open`,
  `new Audio(...)`, and through an observer what reaches the document as markup. Any other
  `file:` address stays what it was: refused by WebKit.
- **`directories/` is served like `files/`**: a second folder of the preset behind the item
  folder, under the first path component `directories`, with the same rules (nothing outside
  it, no link out of it, read only). `renderer.web.files.underFiles` counts requests under
  either.
- **A folder property's files** are listed by the agent (regular files below the folder, no
  hidden files, no links, at most 2000, sorted) and handed to the page once it has its
  properties: `wallpaperPropertyListener.userDirectoryFilesAddedOrChanged(name, files)` for a
  property that is not `"mode": "ondemand"`, and for every folder property as the pool
  `wallpaperRequestRandomFileForProperty(name, callback)` answers from (a request that came
  before the list is answered when it arrives). A property without a folder of the preset
  stays unanswered, as before. A change of such a property while the page runs is not handed
  over; it shows with the next `set`.
- **A slider a preset writes as text** (`"10"`) and a switch written as `"true"`, `"0"` or 1 are
  taken (read as the item's own defaults are read).
- **`renderer.web.files`** gains `rewrittenAddresses`, `directoryFiles` and `randomFileAnswers`
  (absent while 0).
- **Measured on his library** (2026-12-02, the same two web presets rated Everyone as in round
  1, each once through a private agent with the hidden window, muted, network off, status 12 s
  after the `set`; before: the agent of the round 1 bundle, after: this tree):

  | | answered | unanswered | under `files/` | of them unanswered | from the preset | values skipped as text | file values skipped |
  |---|---|---|---|---|---|---|---|
  | first preset, before | 5 | 0 | 0 | 0 | 0 | 10 | 1 |
  | first preset, after | 5 | 0 | 0 | 0 | 0 | 0 | 0 |
  | second preset, before | 50 | 1 | 0 | 0 | 0 | 0 | 3 |
  | second preset, after | 51 | 1 | 1 | 0 | 1 | 0 | 0 (one path of the Windows PC left out) |

  The second preset's picture is asked for and answered from the preset's folder now. The
  first preset's base page never defines its property listener with the network off (it loads
  a script library from a public CDN, one blocked request), so nothing is handed to it and it
  asks for nothing, before and after; with `allowNetwork` it was not run (no test uses the
  network).

## Round 3 of 1.0.0

docs/02-architecture.md, "Increment 11 contract", "Round 3: the rest of one to one, then 1.0.0",
with the amendment of 2026-12-02. Message shapes stay version 2; every addition is announced in
`state.capabilities` and nothing that existed changes meaning (one exception, said below: a web
wallpaper's `file` and `directory` properties now report `settable: true`). What was decided and
measured while building is in `NOTES.md`, "Increment 11, round 3".

| Capability | What it adds |
|---|---|
| `app-rules` | `set-app-rules`, `state.appRules`, `state.activeAppRule`, the pause reason `app-rule`, the test hook `apps` |
| `hotkeys` | `set-hotkeys`, `state.hotkeys`, `state.hotkeyRegistrar`, the test hook `hotkey` (only in a build whose probe 4a passed: `HotkeyProbe.passed`) |
| `profiles` | `profile save|load|delete`, the reply's `profile`, `state.profiles`, the catalogue's `profiles`, the menu's «Сохраненные профили ▸», the code `no-profile` |
| `screensaver-displays` | `displays` of `set-screensaver` and `state.screensaver` (a source per display) |
| `image` | a picture file is a wallpaper of the kind `image`; `renderer.image` |
| `web-user-files` | a web wallpaper's `file` and `directory` properties take a file or folder of this Mac, served under `~user/` |
| `reset-web-storage` | `resetStorage` of `set`, and the request `reset-web-storage` |
| `set-transition` | `transition` and `transitionSeconds` of `set` («Выцветание») |

### Application rules (capability `app-rules`)

```json
{"request":"set-app-rules","rules":[
  {"app":"com.example.game","name":"Game","condition":"fullscreen","action":"pause"},
  {"app":"com.example.player","condition":"playingaudio","action":"mute"},
  {"app":"com.example.editor","condition":"focused","action":"loadwallpaper","target":{"path":"/abs/item","muted":true}},
  {"app":"com.example.stream","condition":"running","action":"loadprofile","target":"Стрим"}]}
```

- The list replaces the rules (an empty array removes them); at most 100; saved in
  `agent-state.json` (`appRules`) and in force after a restart. `app` is the application's bundle
  identifier, `name` its name as the window shows it (the bundle identifier when absent).
- **Conditions**: `running` (the application runs; every display), `focused` (it is in front
  and has a normal window on the display), `covered` (the display's wallpaper window is covered
  while the application has a normal window on that display: macOS has no «Развёрнуто»),
  `fullscreen` (a normal window of the application fills the display from edge to edge while the
  wallpaper window is covered), `playingaudio` (a process of the application runs sound output;
  every display).
- **Actions**: `run` («Продолжать работу»), `mute`, `pause` (on the displays the condition holds
  on), `pauseall` (every display), `stop` (held and unloaded; held back as a pause while the window
  application is open, as for the lists), `loadwallpaper` (`target`: an absolute path or what
  `set` takes), `loadplaylist` (`target`: the name of a saved playlist of the catalogue file, or
  what `set-playlist` takes), `loadprofile` (`target`: the name of a profile, or a profile).
  Every condition takes every action.
- **The first rule in the list whose condition holds is the active one** (`state.activeAppRule`:
  `index`, `app`, `name`, `condition`, `action`, `target` in words, `holdsOn`, `appliesTo`,
  `since`; for a loading rule `loaded`, `error` and `restoresAtEnd`). On the displays it applies
  to, its action replaces the four playback lists about other applications (`whenFocused`,
  `whenCovered`, `whenFullscreen`, `whenOtherAudio`): they say nothing meanwhile, and the rule
  counts as `appRule` in `playback.mutedBy` and `stoppedBy`, with the pause reason `app-rule`.
  `run` therefore keeps a covered wallpaper playing. The rules about the Mac (`onBattery`,
  `lowPowerMode`, `whenDisplayAsleep`) stay in force.
- **A loading rule** shows its target when it begins to hold (once per activation), on the
  displays it applies to (every display for `running` and `playingaudio`; a profile always on
  all). What was saved before is put aside first (`agent-state.json`, `appRuleHold`, so it
  survives a restart) and comes back when no loading rule holds any more. When the owner changes
  what shows meanwhile (`set`, `set-playlist`, `stop`, `set-layout`, `profile load`,
  `snapshot restore`, the menu, a hot key), his choice stays when the rule ends
  (`restoresAtEnd: false`). Only a request that changed something counts: one that fails (a
  missing file, an unknown display or profile) leaves `restoresAtEnd` as it was; one that fails
  on some displays and changes others counts. A choice of his that waits in the chain of `set`
  requests when the rule ends also stays (the give-back is skipped when its turn comes). A rule
  of one display (`focused`, `covered`, `fullscreen`) that begins to hold on another display
  while it holds loads a wallpaper or playlist target there too, under the same put-aside state;
  a display it stops holding on keeps the target until the rule ends. While it holds, the
  target is the saved state (a restart shows it). The playback lists act on a loading rule's
  displays as they always do. A `loadplaylist` name that the catalogue file does not list gives
  `not-found` (in `activeAppRule.error`, and as the code of a hot key's failure).
- **Where the conditions come from**, none of it behind a permission: the running applications
  from `NSWorkspace` (read for each look while a rule about `running` exists); the application
  in front and the window server's list of windows (number, owner, level, bounds; no titles,
  nothing captured), read only while a rule needs them; the cover from the wallpaper window's own
  occlusion state; sound from Core Audio's process objects (the source of `other-audio`, every
  2 s while a rule about `playingaudio` exists). A process that plays counts for an application
  when it is one of the application's own processes, when the system names the application
  responsible for it (`responsibility_get_pid_responsible_for_pid`: a browser's web content
  process), or when its executable lies inside the application's bundle (a helper). The agent's
  own processes never count. They are looked at when an application starts, ends or comes to the
  front, when the Space or a cover changes, at every watchdog round and when the rules change.
- A test agent reads none of the owner's applications: the hook `apps` says what holds.
- `driftglassctl set-app-rules --file <rules.json>` and `driftglassctl app-rules`.

### Hot keys (capability `hotkeys`)

```json
{"request":"set-hotkeys","hotkeys":[
  {"action":"pause","keyCode":35,"modifiers":["control","option","command"]},
  {"action":"wallpaper","keyCode":18,"modifiers":["control","shift"],"value":"/abs/item","display":"<display uuid>","title":"Море"},
  {"action":"playlist","keyCode":19,"modifiers":["control","shift"],"value":"Вечер"},
  {"action":"profile","keyCode":20,"modifiers":["control","shift"],"value":"Работа"}]}
```

- Probe 4a of step 0 (NOTES.md, round 3) answered for the registration only: `RegisterEventHotKey`
  registers in an accessory process started by launchd with no permission and no prompt. No
  press was delivered (a test posts no key event) and `SystemHotkeyRegistrar`'s Carbon handler
  has never run in a test, so **`registered: true` says that the system holds the combination,
  not that a press arrives**. `presses` of the owner's own agent counts the presses that did
  arrive; his first press at the sitting answers the rest. It is no event tap and no monitor of
  the keyboard: the system hands the agent exactly the combinations it registered.
- **Actions**, Wallpaper Engine's groups without «Скрыть ярлыки рабочего стола», «Сделать
  снимок экрана» and «Редактор»: `pause` (pause, or go on when everything that shows is paused by
  the owner), `stop` (stop playback, or play when everything is stopped), `mute` (sound off, or on
  when everything is silent), `nextwallpaper`, `togglerecord` (the rule `audio` on or off),
  `screensaver` (show it now), `windowbrowser` and `windowsettings` (the window at «Установлено»
  or «Настройки», as the menu opens it), `wallpaper` (`value`: a path or what `set` takes;
  `display`: one display, else every display), `playlist` (`value`: the name of a saved playlist
  of the catalogue file, or what `set-playlist` takes; `display` likewise; a name the catalogue
  does not list fails with `not-found`), `profile` (`value`: a name, or a profile). A press is the
  owner's wish.
- **`display`** is a display's UUID (a text, as `set-screensaver` keys displays) or a display id
  (a number). An id the agent knows is kept as that display's UUID, because ids change between
  starts; a press looks the UUID up among the displays attached then (`no-display` when it is
  not attached). An id it does not know stays as given and fails when pressed if it is still
  unknown.
- **Keys**: `keyCode` is the macOS virtual key code (0 to 127), `modifiers` any of `command`,
  `option`, `control`, `shift`; at least one, and Shift alone only with F1 to F20 (Wallpaper
  Engine's rule). A combination twice in one list is refused. Since macOS 15 the system refuses
  a combination whose only modifiers are Option or Option and Shift: such a hot key is kept and
  reported `registered: false` with the reason, never asked.
- `state.hotkeys[]`: what was set, `keys` ("⌃⌥⌘P"), `displayUUID` and `display` (the display's
  id now, absent while it is not attached), `registered`, `error` (another program has the
  combination, or the system's status) and `presses`. Saved in `agent-state.json`
  (`hotkeys`) and registered again at every start; let go of when the agent ends.
- **Only the owner's own agent registers with the system** (`state.hotkeyRegistrar` `system`: its
  run-time directory is the application's own). Every other agent (the tests,
  `tools/real-pass.sh`, the self-test) has a stand-in (`test`) that registers nothing and counts
  every combination the system would take as registered; the hook `hotkey` (`index`, or
  `keyCode` with `modifiers`) presses one, and its reply's `opens` says what a window action would
  have opened. No key event is ever posted.
- `driftglassctl set-hotkeys --file <hotkeys.json>` and `driftglassctl hotkeys`.

### Profiles (capability `profiles`)

```json
{"request":"profile","action":"save","name":"Работа"}
{"request":"profile","action":"load","name":"Работа"}
{"request":"profile","action":"load","profile":{"layout":"separate","all":{"wallpaper":{"path":"/abs/a"}},
                                               "displays":{"<display uuid>":{"playlist":{<what set-playlist takes>}}}}}
{"request":"profile","action":"delete","name":"Работа"}
```

- **A profile** is the layout plus, per display (by its UUID), a wallpaper (what `set` takes), a
  playlist (what `set-playlist` takes; `start` is the item that showed) or `{"none":true}`;
  `all` serves every display without an entry of its own (in `clone` and `span` the one wallpaper
  or playlist of every display). The reply's `profile`, the catalogue's entries and the saved
  state hold this shape (`ProfileSpec`, AgentCore/Profiles.swift).
- **`save`** describes what shows now (in `separate` each display's wallpaper or playlist, and
  the main display's as `all`), keeps it under the name in the agent's own list
  (`agent-state.json`, `profiles`, at most 100; the same name is replaced) and returns it in the
  reply's `profile`, for the window application to keep in its library and list in the catalogue
  file. It runs in the chain of `set` requests.
- **`load`** shows the profile the request carries, or the one of that name: the catalogue's
  first, then the agent's own (`no-profile` when neither has it). It becomes the saved state
  (the layout, `all` and the displays' own; what `separate` gets back from `clone` and `span`
  stays) and every display shows it the way a start restores (a display that already shows
  exactly that keeps it). A playlist begins anew at its `start`. A display the profile does not
  name shows `all`, or nothing.
- **`delete`** forgets the agent's own copy; never an error. A profile of the catalogue file is
  the window application's: it goes when the application writes the file without it.
- **The catalogue file** may list `"profiles":[{"name":"Работа","profile":{…}}]` (at most 50; a
  name twice, an unusable name or profile is left out with a note). `state.catalogue.profiles`
  counts them.
- **`state.profiles`**: `name`, `layout`, `entries` (how many show something), `origin`
  (`catalogue` or `agent`), the catalogue's first. **The tray** lists them in «Сохраненные
  профили ▸» after «Сохраненные списки воспроизведения ▸» (`saved-profile:<index>` into
  `state.profiles`); a click loads it. Application rules (`loadprofile`) and hot keys (`profile`)
  load them by name.
- `driftglassctl profile save|load|delete <name>`, `profile load --file <profile.json>`,
  `driftglassctl profiles`.

### The screensaver's source per display (capability `screensaver-displays`)

`set-screensaver` takes `"displays":{"<display uuid>":"current" | {<what set takes>} | null}`
(«Совпадает с обоями / Настраивается отдельно»): a display named there shows its own source, any
other display `source`; null gives a display the common source again; displays not named keep
theirs. `state.screensaver.displays` lists them (absent while none has one), and `shows` is
`current`, `item` or `mixed`. A display with `current` has its own window raised; a display with
an item gets a window of the screensaver with one wallpaper per distinct item (the first such
display's copy has the sound), and only those displays' own wallpapers are held for it (pause
reason `screensaver`). In the layout `span` every display shows `source` (the span is one window).
`driftglassctl set-screensaver source=<path>|current --for-display <uuid>`.

### Pictures (capability `image`)

A `set` of a file whose name ends in png, jpg, jpeg, heic, heif or gif (any case) shows a
picture: Wallpaper Engine's «Открыть фоновое изображение». The kind is `image`. It is decoded
once with ImageIO (its orientation applied), from a copy whose larger side is at most one and a
half times the display's larger side in pixels (at most 8192), and placed with the options of a
video: `scaling` (`fill`, `fit`, `stretch`, `center`, `free`), `position`, `panX`, `panY`, `zoom`,
`background`, `flip`, the colour settings and the image filter, all live. A gif with several
frames plays them with their own delays, looped (`rate` sets its speed; it stands still while
held); its frames together may take 256 MiB and 600 frames, beyond that its first frame shows
still and a note says so. Every other file with several pictures shows its first. Nothing runs
while a still picture shows. A picture has no properties and no sound (`mute` changes nothing).
`renderer.image`: `file`, `width`/`height` (what it is shown from), `originalWidth`/
`originalHeight`, `frames`, `animated`, and the picture's place in points as for a video.
Saved, restored, in playlists and as the screensaver's item like any wallpaper.

### Files and folders chosen for a web wallpaper (capability `web-user-files`)

- A web wallpaper's `file` property takes, in `set` and `set-properties`, the absolute path of
  a regular file of this Mac, and a `directory` property the absolute path of a folder: what
  the owner chose in the window. It must be there, of the right kind, and readable
  (`invalid-property` otherwise). A preset never names one: its values stay limited to its own
  `files/` and `directories/`. A wallpaper that is not a web page takes none.
- The page never gets the path (it holds the account's name and the owner's folders, and a page
  that may use the network could send it away). It gets an opaque address relative to the page:
  `~user/f<n>/<the file's name, percent-encoded>` for the n-th chosen file
  (`~user/f0/sea%20picture.png`), `~user/d<n>` for the n-th chosen folder and
  `~user/d<n>/<path inside it>` for each of its files in the listing; n counts in the sorted
  paths of the chosen files, or folders. `'file:///' + value` is turned into it by the page
  script, as for a preset's files. The item scheme answers under `~user/` exactly the chosen
  files and the regular files below the chosen folders, read-only: no sibling, no parent, no
  hidden file, no symbolic link out of a chosen folder, nothing else of the disk. A chosen file
  or folder that is itself a symbolic link is followed, as the owner chose it, for the listing
  and for the files alike. A folder property's files are handed to the page as a preset folder's are
  (`userDirectoryFilesAddedOrChanged`, `wallpaperRequestRandomFileForProperty`).
- A change of such a property while the page runs loads the page again with it (a note in
  `renderer.notes`).
- `renderer.web.files` gains `userFiles`, `userFolders` and `fromUser` (absent while none is chosen).
- The status shows the path itself as the property's value, and **`settable` is now true for a
  web wallpaper's `file` and `directory` properties** (it was false, with no control for them).

### «Сбросить» empties the page's storage (capability `reset-web-storage`)

- `set` takes `"resetStorage": true` (a web wallpaper only; `bad-request` otherwise): the page's
  own web data store (local storage, IndexedDB, caches, cookies of its origin) is emptied before
  this load, and only this one (a later reload does not empty it again). `renderer.notes` says so.
- `{"request":"reset-web-storage","path":"/abs/web-item"}`: the same without a new `set`. A display
  that shows the item loads the page again on the emptied store (no wish of the owner: a pause
  stays); for an item that shows nowhere its store is emptied when WebKit has one (none is made
  for it). `unsupported-kind` for a wallpaper that is no web page.
- `driftglassctl set <path> --reset-storage`, `driftglassctl reset-web-storage <path>`.

### «Выцветание» for a change made in the window (capability `set-transition`)

`set` takes `"transition":"fade"` and `"transitionSeconds"` (0.2 to 5, default 1; the names and
range of a playlist): the new wallpaper is prepared behind the one that shows and faded in, as a
playlist's change is (`DisplaySession.crossfade`: a scene after a scene ends the old host first
and fades from its last frame; when the new one cannot be shown the old one stays). Without it,
or with `"transition":"none"`, a `set` loads as before. A fade needs a wallpaper that shows and a
visible window; otherwise the new one simply loads. `driftglassctl set <path> --transition fade
[--transition-seconds <s>]`. The playlists' own transition is unchanged.

## 1.1.0: sound wins over a covered desktop (capability `pause-picture`)

docs/02-architecture.md, "Increment 12 contract", rule 3: a wallpaper that plays sound keeps
playing its sound when another window covers it, when another application is focused, maximised
or full screen; only the picture may pause. Message shapes stay version 2.

- **The action `pause-picture`** of `whenCovered` and `whenFullscreen` (not of `whenFocused`,
  `whenOtherAudio`, `whenDisplayAsleep`): while its condition holds, a wallpaper that *plays
  sound* plays on and only its picture is held where the renderer can hold it
  (`playback.soundKeptBy` names the rules, `playback.pictureHeldBy` names them only while the
  picture really is held, no pause reason is given); a wallpaper that plays none is held exactly as by `pause` (reason
  `occluded` or `fullscreen`). It never stops anything. `pauseWhenCovered` (the old name)
  reports true for it.
- **Plays sound** (`DisplaySession.playsSound`): its own switch is on, no rule silences it
  (`mute`, `audioOutput` off, the 5 s after a mute), it is not the silent second copy of a
  `clone` layout, and what it shows has sound of its own (`ShownWallpaper.hasSound`,
  `WallpaperSound.audible`): nothing at a volume of 0 (the option `volume`), whatever the kind;
  a video with an audio track; a scene whose description has a sound layer (an
  object with `sound`, read once at `set` from the loose scene file or the package entry by
  `SceneSound`; a description that cannot be read counts as having one); any web page (whether
  a page will play sound cannot be known before it does); never a picture. When this changes
  (the owner's `mute`/`unmute`, a rule's silence, the volume, another wallpaper) the cover and
  the rules are looked at again at once.
- **What "only the picture is held" does** (`WallpaperRenderer.setPictureHeld`, `PictureHold`),
  chosen so that the sound has no gap:
  - a **scene**: its host is *not* paused, because the engine's pause silences the scene's sound
    as well and the scene-host protocol has no request that stops the drawing alone. The host
    draws at most `PictureHold.sceneFrameRate` (10) frames a second while it takes a new rate
    while it runs (`HostTake.fps`: `setOptions`, nothing is loaded again) and at its own rate
    when the picture is free; `renderer.scene.pictureHeld` is true and `renderer.scene.frameRate`
    is the rate asked for. A host that cannot change the rate live plays on as it is, and then
    neither `renderer.scene.pictureHeld` nor `playback.pictureHeldBy` is reported
    (`WallpaperRenderer.holdsPicture` is false).
  - a **video** plays on as it is (`soundKeptBy` only, no `pictureHeldBy`): the decoder is in hardware, the window server does not
    composite a covered window, and disabling the video track or hiding the layer could cost a
    gap in the sound or a black frame when the desktop shows again.
  - a **web page** plays on as it is (`soundKeptBy` only, no `pictureHeldBy`): WebKit itself stops `requestAnimationFrame` and slows
    timers for a covered window, while media and Web Audio go on.
- **Defaults** (Wallpaper Engine on Windows): `whenFocused` `run`, `whenCovered` `run`,
  `whenFullscreen` `pause-picture`. With `whenCovered` `run` a covered wallpaper plays, sound or
  not (videos and scenes at full cost; WebKit slows a covered page by itself); a playlist still
  counts only the time its wallpaper is seen.
- **His saved rules are moved once** at the agent's start (`PersistedState.migrateSoundRules`):
  `whenFocused`, `whenCovered` and `whenFullscreen` take the defaults above, every other rule is
  kept, and `agent-state.json` gets `"soundRulesMigration": "1.1.0"`, so a choice made
  afterwards (for example `whenCovered=pause` again) is kept at every later start. The log says
  `rules: moved once to the defaults of 1.1.0 …` with the names that changed. A state without
  saved rules only gets the mark with its next save.
- `driftglassctl set-rules whenFullscreen=pause-picture whenCovered=pause-picture`; `status` prints
  `rules: the sound plays on; only the picture is held (at most 10 frames a second) (…)` for a
  scene whose host slows down, and `rules: the sound plays on; the picture is not held, the
  wallpaper plays on as it is (…)` for a video, a page or a host that cannot change its rate.
- Tests: `SoundWinsTests` (AgentCore: the action, the outcome with and without sound, the cover,
  the migration, `SceneSound`, `PictureHold`) and `SoundWinsEndToEndTests` (through the agent with
  the engine-less test host, which makes no sound: a scene with a sound layer covered, with
  another application focused and full screen keeps playing, host not paused, frames arriving,
  switch, volume and `mutedByRule` unchanged, drawn at 10 frames a second while full screen;
  muted or with `audioOutput` off it is held; a scene without one is held; the one-time move of
  saved rules across two starts; review of 1.1.0: a scene and a web page at volume 0 are held as
  a whole and play on again at a volume above 0, and a page reports `soundKeptBy` without
  `pictureHeldBy`). No video or page with sound is played by a test (the page of the test has
  no sound source).

## 1.1.1: the rule `hideIcons`, and no scene faster than its screen

- **The rule `hideIcons`** (asked by the owner: show the whole wallpaper). Off by default, saved
  with the other rules, last in `AgentRules.names`: `driftglassctl set-rules hideIcons=true` (or
  `false`); the window's command line `-control hideIcons|showIcons` sends it, and the menu-bar
  menu has the switch «Скрыть значки рабочего стола» (`StatusMenu`) where «Помощь и FAQ» was.
  - On, every wallpaper window of the agent's own displays sits at `kCGDesktopIconWindowLevel + 1`:
    above the Finder's desktop icons and below every window of an application. The Finder, its
    settings and its process are not touched (nothing of the Finder is written, nothing is
    restarted).
  - While covering, the windows take the clicks themselves, so nothing reaches the hidden icons; a
    local event monitor hands them to a wallpaper that takes clicks (`DesktopClicks` decides
    `own-window`). The wallpaper window is an `NSPanel` with `.nonactivatingPanel`, so a click on
    the covered desktop does not activate the agent: the application in front keeps the front and
    its menu bar.
  - Windows that a test hides below the desktop picture (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`) never
    move.
- **A scene is never drawn faster than its screen shows pictures.** `RenderTarget.displayMaximumFPS`
  is the display's `NSScreen.maximumFramesPerSecond` (for a span, the slowest screen of it), and the
  scene's rate is capped by it: on a 60 Hz MacBook Air the old limit of 120 had the host and the
  window server do twice the work for nothing.

## For whoever continues

- **1.1.0, sound wins**: `RuleAction.pausePicture`, `AgentRules.soundDefaults`/`withSoundDefaults`
  (`Rules.swift`); `PlaybackRules.outcome(…, audible:)`, `RuleOutcome.pictureHeldBy`,
  `PlaybackRules.coverHolds`, `PlaybackRuleState.soundKeptBy`/`pictureHeldBy`/`reporting(pictureHeld:)`
  (`PlaybackRules.swift`);
  `PersistedState.migrateSoundRules` and the call at the top of `AgentController.start`;
  `SoundWins.swift` (`PictureHold`, `SceneSound`, `WallpaperSound`);
  `WallpaperRenderer.holdsPicture` (true only in `SceneRenderer`, while its host takes `fps`); in `DisplaySession`: `coverAction`,
  `playsSound`, `holdsForCover`, `syncPictureHold`, `soundMayHaveChanged`/`onSoundChange`;
  `ShownWallpaper.declaresSound`/`hasSound`; `SceneRenderer.setPictureHeld` and `wantedSize`.

- **Increment 11, round 3**: the pure parts are in AgentCore: `AppRules.swift` (the rules, the
  match, `ActiveAppRuleState`), `Hotkeys.swift` (the hot keys, `HotkeyProbe`), `Profiles.swift`
  (profiles, `ProfileBook`, `LoadTarget`), `JSONAny.swift` (`RequestShaped`: request shapes as
  `Codable`), `WebUserFiles` in `WebResources.swift`, `ScreensaverSettings.displays`,
  `ItemKind.image`; `PlaybackRules.outcome(…, appRule:)`. The agent's side:
  `AgentController+AppRules.swift` (observation, loading rules, `ApplicationSound`, the hook
  `apps`), `AgentController+Hotkeys.swift` (`SystemHotkeyRegistrar` on Carbon,
  `TestHotkeyRegistrar`, the hook `hotkey`), `AgentController+Profiles.swift`,
  `AgentController+WebStorage.swift`, `present` and `plan` in `Screensaver.swift`,
  `evaluatePlaybackRules` in `AgentController+Rules.swift`, `makeSnapshot`/`showSnapshot` in
  `AgentController+Snapshot.swift`; `ImageRenderer.swift` (AgentRenderers).

- **Increment 11, round 2**: the rules are `Rules.swift` (every name, its values and defaults) and
  `PlaybackRules.swift` (AgentCore: conditions, outcome, the mute latch, the readers of the window
  list as pure functions, the login session); `AgentController+Rules.swift` reads the system and
  carries the outcome out (`evaluatePlaybackRules`, `OtherAudioReader`, `restoreAfterSkip`,
  `applyCatalogueChoice`); the session's part is `applyRules`, `syncStop` and `setRuleSilenced`
  in `DisplaySession.swift`. The playlist modes are in `Playlist.swift` (`scheduledIndex`,
  `dayEnds`, `followClock`, `beginAtStart`, `noteLogin`, `rotation`) and
  `AgentController+Playlists.swift` (`counts`, `videoEnded`, `resumePlaylist(atStart:)`). The
  catalogue is `Catalogue.swift`. Quality: `SceneQuality.swift`, `SceneQualityCarrier.swift` and
  `SceneRenderer.loadParameters`. A preset's values: `PropertySet` (`validate`, `payload`,
  `directoryAddresses`), `PresetAddress` and `WebPresetFiles.directoryListing` (AgentCore),
  `WebScripts.presetAddresses` and `WebRenderer.deliverDirectories`.

- **Increment 11**: the menu is `StatusMenu` and `MenuText` (AgentCore) and `menuAction`/`openFromMenu`
  at the end of `AgentController.swift`; the snapshot is `AgentController+Snapshot.swift` on
  `PersistedState.snapshot`/`apply` and on `showSavedState` (`AgentController+Layout.swift`,
  shared with a change of the layout); a preset's files are `WebPresetFiles` and
  `WebPathResolver.resolve(encodedPath:root:preset:)` (AgentCore), `ItemSchemeHandler` and
  `makeWallpaper` (where `presetRoot` is decided); the Steam row is `SteamRow.swift` (AgentCore:
  status, the helper's JSON, the schedule, the plan, the runner, the process list) and
  `SteamRowWatcher.swift` (the timers).

- **Where a `set` is carried out.** `AgentController.setWallpaper` makes the `ShownWallpaper`
  with `makeWallpaper(_:tickets:)` (item, properties, prepared media, scene plan) and calls
  `DisplaySession.start(_:ticket:fade:)` per display. A playlist change does the same per item
  (`showPlaylistItem` in `AgentController+Playlists.swift`). Everything that changes what shows
  runs through `serialized(tickets:)`.
- **The pure parts** are in AgentCore and tested without a screen: `PlaylistSpec` (the request),
  `PlaylistRunner` (order, history, failures), `PlaylistSchedule` (time seen, daily times, clock
  changes), `AgentRules`/`RuleChanges`, `StatusMenu`/`MenuText`.
- **Fades** are `DisplaySession.crossfade` and `WallpaperSurface.attach(_:hidden:)`/`fadeIn`.
- **Clicks**: the monitor and what becomes of a press are in `AgentController` ("Clicks":
  `updateClickMonitor`, `mouseButton`, `endPress`), the decision in `DesktopClicks.decide`
  (AgentCore), the list and the hit-test in `DesktopWindows`, and what a wallpaper does with a
  button in `WebRenderer.pointerButton` and `SceneRenderer.pointerButton`.
- **The picture check** is `PictureCheck` and `BlankEngine` in AgentCore and the section "The
  picture check" of `SceneRenderer.swift` (`updatePictureClock`, `takePictureLook`,
  `pictureIsBlank`, `tryOtherEnginesForBlankPicture`, `concludeAllBlank`, `replaceHost`).
- **Audio response**: `AudioHub` (AgentRenderers) is the agent's whole side (demand, source,
  analysis, listeners, status, the permission request); `AgentController.audioConsumers` feeds
  it from the sessions (`DisplaySession.asksForAudio`, `audioListener`, `hostPid`). The helper
  is `Sources/driftglass-audio/main.swift` on `HelperRuntime` and `CaptureEngine` (AudioCapture).
  The interlock is `AudioInterlock` and `HelperController.mayStart` (AudioCore).
- **Displays and layouts**: `AgentController+Layout.swift` (the layouts, the span session, the
  coalesced changes, `test-displays`), `DisplaySession` (a `DisplayDescription` instead of a
  screen; `panes` and `attach(_:hidden:)` for a span; `silenced`), `WallpaperSurface` (a pane per
  display), the mirrors (`makeMirror`) of `VideoRenderer` and `SceneRenderer`, `SpanWebRenderer`;
  the pure parts in `Displays.swift` (AgentCore).
- **The screensaver**: `ScreensaverController` (`Sources/driftglass-agent/Screensaver.swift`) reads
  and carries out; the pure parts are `Screensaver.swift` and `SystemIdle.swift` in AgentCore.
  `DisplaySession.raise(to:)`/`lower()` (source `current`), `releaseSceneHost()`, `releaseAndEnd()`.
- **Real Wallpaper Engine content** went through the agent on 2026-11-28 with `tools/real-pass.sh`
  (every wallpaper of `content/real/library`, hidden window). Playlists and fades were run with
  videos, the test web page and synthetic scenes only.

# SceneHostWM

`driftglass-scenehost-wm`: the second scene host of Driftglass. It speaks scene-host protocol v1
(`Packages/SceneHostKit/README.md`) and renders Wallpaper Engine scenes into `IOSurface`s with the
WallpaperMachine engine core (GPL-3.0-only, C++ and Metal with a Rust shader translator). No
window, no network, no audio capture of its own: since increment 6 it reads the agent's audio
ring (SceneHostKit README, "The audio ring") and hands that sound to the engine's analysis.

**The executable links GPL-3.0 code and is a GPL-3.0 program** (`LICENSE`, `PROVENANCE.md`). It
runs only as its own process behind the protocol. This package contains only source written
here; the engine is built from its pinned commit and twenty-seven patches by `engine/build-engine.sh`.

State on 2026-11-28: every request and event of protocol v1 is implemented, and of its optional
parts the ones this engine can do with a correct result (sound level, playback rate, a new
frame rate without a load, the count of unchanged ticks; increment 4; the mouse buttons of
`pointer`, in the finishing round of increment 4; sound from the agent's ring and Wallpaper
Engine's per-wallpaper options, increment 6); 149 tests pass (the review of 2026-11-18 and
what was done about each finding: `NOTES.md`, section 7). Version 0.10.0
(`driftglass-scenehost-wm --version`), engine patch set 6.

**The owner's own library since 2026-11-29** (increment 10; `NOTES.md`, section 17): of his 313
scenes drawn with this host, seven failed in ways the synthetic scenes never asked for. Patches
0021 to 0027: a sprite sheet of several large pictures is read a picture at a time and, above
256 MB of textures, held two pictures at a time (a sheet of four 8192 x 8192 pictures took the
host over its limit and it was killed); a picture a layer cannot load (a `.tex` that holds
JSON text) leaves the scene drawn without it, named once, instead of failing the load; a
fragment shader may read a varying only its vertex shader declares; a local array declared
without a size takes the size of what initializes it; a material constant that names no
uniform is information, not an error; the map-sequence `bounds` are two numbers; and
`createLayer` finds a model of the item its script names without a file-system error on the
way, and names a model that is nowhere once. Every one has a test with a scene written by
hand (`IncrementTenTests.swift`) that fails on the host of patch set 3. Patch 0028, from
looking at his pictures (`NOTES.md`, section 17.5): a rope fed at a rate above the frame rate
is measured against rate x lifetime, so its texture covers every piece (a lightning bolt along
a blade was drawn as a short streak). Patches 0029 and 0030, from the review of that work
(`NOTES.md`, section 17.6): a streamed sheet keeps the pictures every draw of it asks for, so two
layers that show it at different pictures no longer decode it again on every frame; its decoder
reads the file it holds without copying it for each picture, and gives a picture's memory back
the moment it lets the picture go.

**Real content since 2026-11-28** (increment 5; `NOTES.md`, section 11): the base installation
of Wallpaper Engine and one Workshop scene are on this Mac, 17 scenes in all. The first half of
the scene work made the engine read what they needed and the synthetic scenes never asked for:
a project without a type, `usershadervalues`, comments in JSON, a fullscreen layer in clip
space, `ddy` as Direct3D has it, a script-made layer of a sprite sheet, scripts of handlers
only (patches 0007 to 0013). The second half (`NOTES.md`, section 12) was the six scenes of 3D
models that drew nothing: a scene file that names no orthogonal projection is a 3D scene, an
object without an id is an object, MDL version 4 with its skins, a uniform that a shader
declares narrower than its value, and a load report that names an object drawn with a gap
(patches 0014 to 0018). A review of both halves then found that the glass of a car was missing:
the meshes of a model that blend are drawn after its other meshes (patch 0019), and four
smaller things (`NOTES.md`, section 13). All 17 scenes draw now; what each draws at 3, 20 and
60 s, and where a picture differs from its preview, is in `NOTES.md` 13.3, 12.4 and 12.5. Four tests walk the real
library (`RealLibraryTests`) and are skipped where it is absent.

## Build and test

```sh
# 0. The static libraries of both scene hosts, once (increment 8; about four minutes the first
#    time, seconds when everything is there). Takes the build lock by itself for each library.
tools/static-libs.sh
tools/static-libs.sh --check                            # every archive, header, licence and stamp verified

# 1. The engine, once (and again whenever engine/PINNED_COMMIT, engine/patches or the static
#    libraries change). Takes the build lock by itself for every step; do not wrap it in the lock.
#    About three minutes when nobody else builds.
Packages/SceneHostWM/engine/build-engine.sh
Packages/SceneHostWM/engine/build-engine.sh --check     # is dist/ what the commit, the patches and the static libraries say?
                                                        # 0 yes; 2 compiled against other static libraries; 1 otherwise

# 2. The host.
cd Packages/SceneHostWM && ../../tools/with-build-lock.sh swift build -j 2

# 3. The tests (146, about 180 s; one of them runs 10,000 frames).
tools/swift-test.sh Packages/SceneHostWM

# 4. Proof that the binary imports no socket and no process-spawning function.
Packages/SceneHostWM/engine/check-imports.sh
```

What must be on the machine (nothing is installed by the scripts): Rust 1.99.1 under
`vendor/_build/toolchains` (the one command is in `docs/engines/wallpapermachine.md`, section 4),
Homebrew `cmake`, `ninja`, `nlohmann-json` (headers only), `lz4` and `libpng` (their own static
archives, which `tools/static-libs.sh` copies), and the static libraries of `tools/static-libs.sh` in
`vendor/_build/static`. **The host loads nothing of Homebrew at run time** (since increment 8;
`otool -L` lists only `/usr/lib` and `/System`): quickjs-ng 0.18.0, lz4 1.10.0, libpng 1.6.59 and
brotli 1.2.1 are linked statically. `Package.swift` names their five archives by full path, and the
engine is compiled against their headers: `build-engine.sh` puts `vendor/_build/static` first on
CMake's and pkg-config's paths, configures nlohmann-json from its keg (whose include folder holds
only `nlohmann/`), stops when CMake finds one of the four anywhere else, and stops when any compile
step of the engine names an include folder of Homebrew other than that keg's
(`engine/check-include-paths.sh` reads `build.ninja`). Until the review of increment 8,
nlohmann-json's target put `-isystem /opt/homebrew/include` ahead of the static headers in 78
compile steps, `ScriptEngine.cpp` (quickjs.h) and `WPTexImageParser.cpp` (lz4.h) among them; the
headers there were byte for byte ours that day, so the dist of then was not wrong. Until
increment 7 the host loaded `libqjs`, `liblz4`, `libpng16`, `libbrotlidec` and `libbrotlicommon`
from `/opt/homebrew` (and the bundle copies of them, with an entitlement that switched library
validation off). What that changed in size, start and memory: `NOTES.md`, section 16.

The engine is built optimised (`cargo --release`, `CMAKE_BUILD_TYPE=Release`, for the bundle's
minimum system) and installed into `vendor/_build/WallpaperMachine/dist` (42 MB: 19 static
libraries, four headers, the licence, `BUILD_INFO` with the commit, the checksums of the patches,
the version and SHA-256 of each static library it was compiled against, the SHA-256 of each of
their five archives and of their headers). `--check` exits 2 when those static lines differ from what
`vendor/_build/static` holds now, and `tools/build-app.sh` then stops (a patch or commit difference
alone, status 1, is only a warning there). The checkout in
`vendor/_checkouts/WallpaperMachine` is treated as disposable: the script resets it to the pinned
commit and removes untracked files before it applies the patches.

## Layout

| Path | What |
|---|---|
| `engine/PINNED_COMMIT`, `engine/patches/` | The engine commit and our twenty-seven patches (reasons in `PROVENANCE.md`; 0007 onwards each carry a header) |
| `engine/build-engine.sh` | From nothing to `dist/`: fetch, patch, Rust crate, CMake, install |
| `engine/check-imports.sh` | Lists the imports of the built binary and fails on a socket or process function |
| `engine/check-include-paths.sh` | Reads the engine's `build.ninja` and fails on an include folder of Homebrew in a compile step (`build-engine.sh` runs it after the configure) |
| `engine/cmake-stubs/` | An empty CMake package for `argparse`, which the engine's build asks for and no source uses |
| `Sources/CWallpaperMachine` | The engine's C interface as one module (three `#include`s) and two small C helpers |
| `Sources/SceneHostWMSupport` | What needs no engine: `project.json` and its user properties (read with comments and trailing commas, `LenientJSON`), which items are scenes (`SceneKindRule`), the load report built from the engine's probe, counts and log. The tests link this, never the engine |
| `Sources/driftglass-scenehost-wm` | The host: protocol loop (`WMHost.swift`), surface pool and frame bookkeeping (`FrameBoard.swift`), what the engine's threads report (`EngineSignals.swift`), the event channel (`EventOutput.swift`) |
| `Tests/SceneHostWMTests` | Through the real `SceneHostClient` and through `scenehost-view` as a second client process; fixtures in `Fixtures/` and in `Packages/SceneHostMirage/Tests/.../Fixtures` |

Language: Swift 6 for the host, with the engine reached through its C interface. Reasons in
`NOTES.md`, section 1.

## How a client runs it

Exactly like the mirage host: `SceneHostClient.Configuration(executable:)` with this binary, or

```sh
B=Packages/SceneHostWM/.build/debug          # scenehost-view is built there too (the tests use it)
$B/scenehost-view --host $B/driftglass-scenehost-wm --item <folder> --assets <assets folder> \
    --size 2560x1664 --fps 30 --frames 30 --png /path/out.png [--property name=value]...
```

`hello` says `"engine":"wm"`, `"engineVersion":"a27c032+driftglass.6"`, limit 2560x1664,
`"takes":["setMuted","setVolume","setRate","fps","buttons","audio","color","brightness","contrast","saturation","hue","filter","filterStrength","parallax"]`,
`"rateMin":0.1`, `"rateMax":2`. (The engine was not changed in increment 6: what it needed for
sound and the options was in its C interface already.) `driftglass-scenehost-wm --version` prints
`driftglass-scenehost-wm 1.0.0 (engine wm a27c032+driftglass.6)` and exits 0 (0.10.0 until the
release 1.0.0, increment 11 round 3).

`driftglass-scenehost-wm --audio-probe <source> [--blocks <n>]` is a tool mode, not a host: it
feeds the engine's audio analysis with a synthetic source (`tone:<Hz>[+<Hz>...][@<dBFS>]`,
`sweep[@<dBFS>]`, `file:<WAV>`; the sources of SceneHostKit's "Synthetic sources"), without a
scene, a window, Metal or any audio device, and prints one JSON object: `engine`,
`engineVersion`, `source`, `sampleRate` (48000), `blockFrames` (1600), `stereo` (whether the
engine took the input as two channels: always true, the host submits stereo), `clamped` (true:
the values come through `owe_audio_current_spectrum_128`, which clamps each to 0...1), and
`blocks`, one per 33.3 ms block (default 6, 1 to 300), each `{"generation": n, "bins": [128
numbers: left bands 0-63, right 64-127]}`. A source it cannot use ends it with status 64 and
the reason on standard error. The agent's own analysis is checked against it.

A scene in which nothing changes publishes one frame and then only `stats` lines (see "What
differs" below). **Such a scene is alive, and the host says so:** every `stats` line carries
`unchanged`, the count of ticks on which the engine ran a frame to its end and presented nothing
because the picture would have been the same (SceneHostKit README, `stats`). A client that
judges a host by its frames must take a growing `unchanged` for a sign of life; the agent's
scene renderer does (its stall rule), and its status says `still`. A tool that waits for frame
30 of such a scene waits for ever: start the host with `--every-frame` then (`scenehost-view ...
--host-arg --every-frame`). The agent does not use `--every-frame`: drawing on demand is what
makes a still scene cost next to nothing (figures in `Packages/WallpaperAgent/NOTES.md`,
increment 4).

## The host's own two limits and the client's limit

The host ends itself with a fatal `error` and exit status 1 in two cases; the texts say which.

| Limit | Default | Who sets it | What happens |
|---|---|---|---|
| `--footprint-budget` | 1024 MB | **The agent passes it**: two thirds of its own limit for a scene host (`SceneEngineEntry.hostArguments`), so 1024 MB for the agent's default of 1536 MB, following `DRIFTGLASS_SCENE_MEMORY_MB` | Above it for 3 s: "the scene host used N MB of memory for 3 s, more than its budget of 1024 MB; the scene is given up" |
| `--stop-timeout` | 5 s | Nobody; the default stands | The engine does not stop a scene in time: "the engine did not stop the scene within 5 s ..." |
| The client's `footprintLimit` | 1536 MB in the agent | The agent (`DRIFTGLASS_SCENE_MEMORY_MB`) | The client kills the host at once and reports `overBudget` |

How they relate, on purpose. The budget is the polite limit and lies below the client's: a scene
that settles above it (a steady 1.2 GB) is given up by the host itself, three seconds later, with
a reason in the host's own words that reaches the agent's status. The client's limit is the hard
one above it: read twenty times a second and enforced with a kill, for a script that takes
gigabytes within a second, where a host is in no state to say anything; such a host is dead
before its own three seconds are over. The stop limit of 5 s lies inside the 10 s the client
gives any request, so the host's reason arrives before the client would kill it as unanswered.
For the agent both ends are a host that is gone: before the first frame a failed load of this
engine (under `auto` the next engine is tried), afterwards a failure of the renderer (rebuilt
with this engine within the rebuild limit, then under `auto` the next engine gets one try).
Tested end to end in `Packages/WallpaperAgent`
(`aHostThatGivesTheSceneUpOverItsOwnBudgetIsRebuiltAndThenReplaced`).

Options beyond the common ones (`--rendezvous`, `--surface-transport`, `--pool`):

| Option | Meaning |
|---|---|
| `--load-timeout <seconds>` | Longest time the engine gets for a load: its parse-only probe and the load itself up to the first frame, together. Default 45, below the client's 60. It bounds the **answer**, not the engine: the failed `loaded` and `reply` are sent at the limit, and the host waits for the engine afterwards |
| `--stop-timeout <seconds>` | Longest wait for the engine to stop a scene (unload, a new load, a failed load), and for a probe that ran out of time to come back. Default 5. The engine's shutdown joins its threads, and a thread inside a built-in function of the script runtime cannot be interrupted. After the limit: `error` with `fatal` true ("the engine did not stop the scene within 5 s ...", or "the engine did not finish reading the item within 5 s after the load was answered ...") and exit status 1 |
| `--footprint-budget <MB>` | Physical footprint the host allows itself while a scene is loaded. Default 1024, below the client's 1536; 0 for none. Above it for 3 s: `error` with `fatal` true ("... used N MB of memory for 3 s, more than its budget of 1024 MB; the scene is given up") and exit status 1 |
| `--raster display\|canvas` | Pixels a 2D scene is drawn with: the size it is shown at (default, what Wallpaper Engine does) or its authored size (cheaper for a small canvas, softer) |
| `--every-frame` | Publish a frame on every tick, also when the picture did not change (switches the engine's reuse of unchanged work off) |
| `--post-processing enabled\|ultra` | Wallpaper Engine's post-processing quality. `enabled` (default, the engine's and Wallpaper Engine's first-run level): bloom in 8 bits. `ultra`: a scene that says `"hdr": true` is drawn through its HDR pipeline (16-bit float buffers, the HDR bloom with its own settings). The output is 8-bit SDR either way. The agent does not pass it (two of the 17 real scenes ask for HDR; what it costs at the full size is not measured) |
| `--pipeline-archive` | Keep Metal's binary pipeline archive in `cacheDir`. Off by default because Metal leaves a scratch directory outside `cacheDir` each time it writes one |
| `--report-ports <seconds>` | A `log` event (level `debug`) with the host's Mach port counts this often, for leak accounting |

## What the host does for each part of the protocol

| Protocol v1 | In this host | Tested |
|---|---|---|
| Process rules | Standard output is moved aside at start; descriptor 1 points at standard error. Input is read on its own thread. End of input, the death of the parent process, and a failed write each end the host (`_exit`), within 0.8 s at most. `SIGPIPE` ignored. `SIGTERM`, `SIGINT` and `SIGHUP` end it by the signal after the temporary directory is removed | yes |
| `hello` | First line | yes |
| Lines | The codec and line framer of `SceneHostProtocol`, as they are: 1 MiB, 64 levels, unknown request answered with a failed reply | yes |
| `load` | 1. the directories; 2. `project.json` read by the host; 3. the engine's parse-only capability probe, on a thread of its own (it also starts the scene's scripts, so it can be as slow as a script); 4. the pool; 5. the engine (`new`, HDR off, `init`, `set_storage` after `init`, the callbacks, scaling "fill", a layer no window owns, `init_metal`, `apply_config`); 6. wait for the engine's load report, its first-frame callback **and a frame that really is in a surface**, polling its failure state; steps 3 to 6 share one time limit (`--load-timeout`); 7. the surface message, `loaded`, `surfaces`; `reply`; then frames | yes |
| A failed load | With the reason: unreadable or non-scene `project.json` (the host's own check, same words as the mirage host; which items are scenes is the rule of increment 5, see below), a refusal of the probe, a refusal of the load (patch 0003), a renderer that gives the scene up (until increment 10 one texture that could not be loaded was enough; now such a layer is drawn without its picture, see "What differs"), no first frame within the limit, an authored size that is not positive or above 32768, no drawable object, none of the drawable objects built. The host is left with no scene and stays up. A load that failed after the engine was started is answered first and the engine stopped afterwards (`--stop-timeout`). `loaded.scene` of a failed load holds the parser's counts: "3 of 3 built" next to a renderer that gave the scene up means that the parser made three objects, not that they were drawn | yes |
| A request refused before it starts | Size, frame rate, relative paths, and a `time` above 1,000,000,000 s (a clock that large no longer moves, and the largest doubles overflowed into `"time":null`) | yes |
| `loaded.issues`, `unresolved` | The probe's missing files (kind from the path, with the object id; a texture the engine found neither as a TEX container nor as a picture is `texture not found: materials/<name>.tex`, and `unresolved` holds the path as the engine asked for it, `materials/<name>`); for an object the engine gave up, the engine's own words; **for an object the engine counts as built and draws with a part left out, the same, as "object N (name) is drawn without a part of it: ..."** (engine patch 0018); broken shaders; script errors; a sound that cannot be played; entries of the object list the engine ignores | yes |
| `loaded.properties` | Read from `general.properties` of `project.json` the way the engine reads it (a member with a `value`), in display order, with the value in effect | yes |
| `loaded.scene` | Authored size, drawable objects (image, model, text, particle entries that are not statically hidden) and how many were built: the engine's numbers (patch 0003) | yes |
| `surfaces`, `frame` | A pool of 3 (`--pool` up to 8) BGRA surfaces tagged sRGB, sent once by Mach rendezvous (or listed for `global-id`). `generation` grows by one with every pool that is announced; a load that fails takes no number. The engine's render thread asks for a surface per frame; the rules of README section 6 decide which, or that the frame is skipped. `frame.time` is the engine's scene clock of that frame (patch 0003), `gpuMs` the command buffer's GPU time, `renderMs` the time from handing out the surface to the end of GPU work | yes |
| Pacing | The engine's own timer at the asked rate (rounded to a whole number of frames per second); nothing queues | yes, 30 and 240 |
| `setProperties` | Validated against the declared names; the whole property state goes to the engine as a preview document and is applied to the running scene on its render thread. The reply's `reload` names what the engine reads only while it loads (its own list, patch 0003). The values are kept for the next resize | yes |
| `pause`, `resume` | `owe_scene_wallpaper_set_paused`: the engine's timer, clock and video decoders stop. The paused host wakes for its `stats` line every 2 s and for nothing else | yes |
| `pointer` | Position 0...1, origin top left. Buttons are passed on as press and release of button 0, 1, 2 (`owe_scene_wallpaper_mouse_button`); the host lists `buttons` in `hello.takes`. The engine calls the scripts of the layer under the pointer: `cursorDown` at the press, `cursorUp` and `cursorClick` at a release over the layer that took the press | position yes; the left button yes (`ClickTests`: a script on a layer hears `cursorDown` and `cursorClick`, a press beside the layer is not for it, a press released elsewhere is no click); the other two buttons accepted, their effect not |
| `resize` | A new load at the new size with the clock continued (patch 0003), the frame numbers continued, the pause state and all property values kept. Scene-internal state (particles, script variables) restarts, as the protocol allows. The surfaces of the old pool are kept until the engine's threads are joined (a resize right after a load used to be able to crash the host; `NOTES.md`, section 9) | yes |
| `unload`, `quit` | The engine's scene object is shut down and deleted, the pool released, the temporary directory emptied | yes |
| `setMuted` (newer, optional) | `owe_scene_wallpaper_set_audio_muted` on the running scene | accepted without a reload; not listened to |
| `load.time` (newer, optional) | Where the scene clock starts | yes |
| `setVolume`, `volume` in `load` (increment 4) | `owe_scene_wallpaper_set_audio_volume` on the running scene; in a load the level is the volume argument of `apply_config` | taken without a load; not listened to |
| `setRate`, `rate` in `load` (increment 4) | The engine's playback rate (10 to 200 percent, so 0.1 to 2, announced as `rateMin` and `rateMax`): `owe_scene_wallpaper_set_user_options` with `playback_rate`. That call carries all of Wallpaper Engine's per-wallpaper options at once; the host sends the engine's defaults for the others (no colour grading, no mirror, mouse parallax on), which is what a scene has that was never given any. A rate outside the limits is refused with the limits, in `setRate` and before a `load` starts. A `resize` keeps the rate | yes: the clock of the frames and the pixels at 2 and 0.25, the refusals, after a resize, from a load |
| `fps` in `setOptions` (increment 4) | `owe_scene_wallpaper_set_target_fps` on the running scene: the engine's own timer takes the new rate, nothing is loaded, the frame numbers and the clock go on. A `resize` keeps it | yes, 10 and 60 |
| `scaling`, `flip`, `scale` (increment 4) | **Not taken**, although the engine has calls for all three. Its scaling modes draw their bars in the scene's own scheme colour, which cannot be given another one, and the protocol promises `background`. Mirror and render scale the client does with the same picture: it mirrors in its layer and asks for a smaller output, which also makes the surfaces smaller. `setOptions` with one of them is refused by name; in a `load` and a `resize` the fields are ignored | yes |
| `unchanged` in `stats` (increment 4) | Frames the engine completed (its own count) minus the frames that were published and the ones that were lost, summed since the load; kept over a resize, started again by a load | yes: 45 to 150 in three seconds of a still scene at 30 per second, at most 3 next to 90 frames of a moving one |
| `stats` | Every 2 s in every state; footprint from `task_info` | yes |
| Keep-alive | Frames, and when none was written for a second a `stats` line, but only if the engine's count of completed frames moved since the last one: a stuck render thread makes the host silent | yes |
| `log`, `error` | The engine's error-level lines while a scene runs, at most 20 per 10 s, as `warning` (a script that is switched off is among them). A `warning` of the host's own when a running scene completes fewer than a quarter of the asked frames over 5 s ("the scene completes 39.9 frames per second of the 240 asked, with the host at 100 % of one processor core"), at most every 30 s; the host does not act on it. A failed GPU frame is an `error` (at most one per 5 s). `error` with `fatal` and exit status 1: when the engine stops drawing after a failure, when the engine does not stop a scene within `--stop-timeout`, and when the host stays above `--footprint-budget` | log yes; fatal: the stop limit and the budget yes, "the engine stops drawing" was seen once by accident, not in a test |
| Limits on a scene script | The engine's: 50 ms per call (250 ms for the start), 64 MiB, and a script that breaks one on three calls in a row is switched off; the scene goes on. Unpatched, that held only for loops in script code. With patch 0005 it also holds for a call that spends its time inside built-in functions (measured by processor time, after the call: a single such call cannot be cut short and still takes as long as it takes) and for a call that runs out of memory. With patch 0006 a script that builds and drops large arrays on every frame no longer inflates the host | yes |
| Sound | Only when `muted` is false. Muted is the default | load and switch yes; see `NOTES.md` 5.6 for what was observed |
| Audio response (increment 6) | `audio` request: the host opens the ring (a ring it cannot open makes the request fail with the reason, and it reads none), and while a ring is given, `enabled` is true and a scene plays (loaded, not paused) a reader on a queue of its own wakes every 8 ms and hands every new frame to `owe_audio_submit_frames` at 48 kHz (a ring at another rate is resampled linearly first: the engine analyses 48 kHz and refuses any other rate). The engine property `audio_response_enabled` of the scene follows `enabled` (set on the running scene and before every load; off until an `audio` request came). Without a ring or with `enabled` false nothing is submitted and the engine lets its spectrum fall to 0 within 250 ms. The setting needs no scene and outlives loads. A scene that reads the spectrum (`g_AudioSpectrum...` in a shader, `registerAudioBuffers` in a script, audio-processing particles) is never refused for it. Once per load the host says whether it gets sound: a line in `loaded.diagnostics`, or a `log` event of level `info` when the engine's mark comes after the load report: "the scene responds to sound (it reads the audio spectrum): this host hands it the sound of the audio ring", or "... this host has no audio ring to read (no audio request, or one with enabled false), so the scene is given silence and draws its resting state". `stats.readsAudio` is the engine's mark (`owe_scene_wallpaper_set_audio_requirement_callback`), false for a scene that has not marked itself and without a scene; a `stats` line goes out at once when the mark comes. `stats.audioFrames` counts the ring's frames handed on since the host started; `stats.audioPeak` is the largest of `owe_audio_current_spectrum_128` | yes: a shader and a script that read the sound hear a tone (picture, `readsAudio`, `audioPeak`), go back to rest with `enabled` false, a ring at 44.1 kHz, pause stops the reading, hostile rings refused; on the real scenes, by eye (`NOTES.md`, section 14) |
| Wallpaper Engine's per-wallpaper options (increment 6) | `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`, `filterStrength`, `parallax` in `load` and `setOptions`: the whole `owe_user_options` goes to the engine every time (with the playback rate of `setRate` and the mirror off), kept by the host for the scene it shows, so that a change of one name keeps the others; a `resize` keeps them; a `load` starts from the defaults with what it carries (and a load that carries none of them, and no rate, makes no call at all, as before). The engine draws them as Wallpaper Engine's `ccsimple` pass of the assets folder (`materials/util/ccsimple.json`) after bloom; when the colour pass or the filter is switched on or off or another filter is chosen, the engine loads the scene again by itself, and the host first sets the engine's start time to the scene clock so that the clock goes on. `filter` is checked twice: the protocol allows only a plain name (no path, no "..", at most 64 characters), and the host refuses a name whose `materials/lut/<name>.tex` is not in the load's assets folder (any name without an assets folder), in `setOptions` and before a load starts. `setRate` now sends the options in force with the rate (it used to send the defaults). Mirror: not taken, as before (the client mirrors) | yes: brightness, saturation and hue on a scene with a colour pass written for the tests, live and from a load, the clock across the engine's own reload, the rate and a resize keep them, hostile names; the real colour tables when `content/real/library` is here |
| Quality (round 2 of 1.0.0) | `quality` in `load` and as `setQuality` (and as the entry `$driftglass.quality` of `properties`): `owe_scene_wallpaper_set_quality` before the scene is built; the engine's read-back goes into the diagnostics of `loaded`. Listed in `hello.takes` as `quality`. Section "Quality" | yes, on a flat scene and on a scene with a model |
| User shortcuts | `engine.openUserShortcut` reaches the host as a callback. The host logs it and does nothing | yes |
| Where it writes | `cacheDir/shaders/` (the engine's translated shader programs), `cacheDir/tmp-<pid>/` (the engine's `TMPDIR`: copies of videos that lie inside a package), `storageDir/global.json` and `screen-0.json` (script `localStorage`). Without `cacheDir` the host and the engine write nowhere, and a packaged video cannot be played. **One exception that no Metal program can switch off:** the Metal framework keeps its own per-user shader cache, `<DARWIN_USER_CACHE_DIR>/com.apple.metal/<number>/` (`libraries.list`, `libraries.data`, `functions.list`, `functions.data`), and writes to it when a shader is compiled that it has not seen, with or without `cacheDir` (review of 2026-11-18: `libraries.list` grew by 56 bytes during one load; any Metal host has this) | the host's own directories yes; Metal's cache was observed by the reviewer, not by a test |

## What the real scenes needed (increment 5)

| Part of the format | What the host and the engine do now | Tested |
|---|---|---|
| **A project without a type** | When `project.json` has no usable `type` (absent, not text, blank, or a word that names no kind), the item is what its `file` is: a scene for `.json` and `.pkg`, unless the project refers to another item (`dependency`: a preset; only text that is not blank or a whole number that is not negative refers to one). A project that names `video`, `web`, `application` or `preset` is refused with that word. The rule of `Packages/WEKit` (`Project.Kind`): `SceneKindRule` in the host, patch 0007 in the engine | yes |
| **`usershadervalues`** | A material pass hands constants of its shader to properties of the project. The value in effect (default or override of the load) is in the shader at load; `setProperties` changes it while the scene runs, without a load. For layers, effect passes, models and particle systems alike (patch 0008) | yes: a layer, a particle system, an undeclared property, a value of the pass, a binding of the constant's own |
| **Scripts of handlers only** | `applyUserProperties` without `update`, on a constant of an effect pass (`thisObject` is the pass's material) and on a member of `general` (`thisObject` is the scene), runs at the start and at every property change (patch 0013) | yes: a constant of an effect and the clear colour |
| The other forms that bind a property | `{"user": "name", "value": ...}` and `{"user": {"name", "condition"}, ...}` on visibility, colour, effect-pass constants, `instanceoverride.count`, bloom settings; scripts with `update`: the engine had them | on the real scenes, by eye (`NOTES.md` 11.3) |
| **JSON as Wallpaper Engine writes it** | `//` and `/* */` comments and a comma before a closing bracket, in `project.json` (host: `LenientJSON`; engine) and in every document of an item and of the assets (engine patch 0009) | yes; and every `.json` of the real library when it is there |
| **A fullscreen layer** | Its quad is in clip space for a vertex shader that hands its position out untransformed (patch 0010). Decided by the variant that is compiled, from the translator's reflection of the program: a transform in a branch the material does not switch on, or a matrix named in a comment, does not count. Not decided, and left as a card in canvas pixels: a shader whose position the translator cannot trace and that reads a matrix somewhere, even only in its fragment stage | yes: five forms of the shader |
| **`ddx`, `ddy`** | Direct3D's: to the right and down the picture (patch 0011) | yes |
| **A layer made by a script from a sprite sheet** | Sized by one frame (patch 0012) | yes, with a TEX container the test writes |
| Particles and colours | `colorrandom`, `instanceoverride.colorn` (the engine had them) and `usershadervalues` on the particle material (patch 0008) | the last one yes |
| **A scene that names no orthogonal projection** | `general.orthogonalprojection` with a size (or `auto`) is a flat canvas; `null`, no such member, or no `general` block at all is a 3D scene seen through its `camera` block (patch 0014). A member that is neither null nor an object (`false`, a number, text) is taken for a canvas of 1920 x 1080 and is an issue of the load ("scene file: general.orthogonalprojection is neither null nor an object ..."). `loaded.sceneWidth` and `sceneHeight` of a 3D scene are the engine's nominal 1920 x 1080 | yes |
| **Objects without an id** | An image, model, particle or text object that states no `id` is built; it is given an id above every id of the file (patch 0015) | yes |
| **Models** | MDL versions 4 and 13 to 23 are read. In version 4 a mesh has as many material names as the header says, and an object's `"skin": n` picks one (the first when the object names none, or one the model lacks). Another version, and a version 4 file that goes on after its last mesh, is an issue of its object ("unsupported MDL version 9"); the other objects are built (patch 0016). A model is drawn with the camera, depth, the four legacy lights and the ambient and skylight colours of the scene, and with a mirror image where a material samples `_rt_Reflection` (the engine had all of that). **The meshes of a model that blend (translucent, additive) are drawn after its other meshes**, each group in the order of the file (patch 0019): a pane of glass listed before the seats behind it is on the picture. A model none of whose vertex positions is a finite number is not built; one with some such vertices is an issue (patch 0020) | yes: versions 4, 14, 17 and 23, skins, the refusals, depth, the order of blended meshes, positions that are no numbers, ambient colour and a point light; the mirror on the real scenes, by eye |
| **A uniform declared narrower than its value** | `uniform mat3 g_ModelMatrix;` takes the upper left of the model matrix and nothing is written past it (patch 0017) | yes |

## What the owner's library needed (increment 10)

| Part of the format | What the host and the engine do now | Tested |
|---|---|---|
| **A sprite sheet of several large pictures** | Read a picture at a time, each picture's pixels let go once its texture holds them. Above 256 MB of textures (more than two pictures, a file of at most 64 MB without variant records) the picture shown and the next are textures, the next is decoded on a worker thread, the others are let go; the engine says once "sprite sheet '<name>': N pictures of W x H, M MB in all; two at a time are textures ..." (patch 0021). Several draws of one sheet at different pictures (two layers, a script that sets or pauses an animation) each keep their two: a picture is let go once no draw asked for it in this frame or the one before (patch 0029); the decoder reads the file it holds without a copy per picture, and a picture's buffer is an anonymous mapping given back the moment it is let go, not a block left in malloc's cache (patch 0030) | yes: six pictures of 4096 x 4096, each shown in order, the host under 320 MB (384 MB held whole; killed at a limit of 640 MB on patch set 3); two layers on one sheet of eight such pictures, one paused at picture 2: under 40 % of a core and under 480 MB (82 to 87 % of a core on patch set 5) |
| **A picture a layer cannot load** | The scene is drawn without it (the slot reads transparent black), named once; a `.tex` that holds JSON text (import settings, no pixels) is named for what it is (patch 0022) | yes |
| **A varying only the vertex shader declares** | Declared in the fragment stage as the vertex stage declares it, when the fragment stage reads it (patch 0023) | yes, and in the shader crate's own tests |
| **A local array without a size** | Sized by its initializer: a uniform array it copies, or a list (patch 0024) | yes, and in the shader crate's own tests |
| **A material constant that names no uniform** | Information, never an error, also for the material of a layer a script makes (patch 0025) | yes |
| **`bounds` of the map-sequence initializers** | Two numbers; three are taken by their first two (patch 0026) | yes: no error line for "0 1" or "0 1 0"; "0.5 1" lays the particles on the second half of the line only (on patch set 3 they lay on the whole line) |
| **`createLayer` of a model the item holds under `models/workshop/<id>/`** | Found through the script's `__workshopId` without a file-system error on the way; a model no spelling finds is named once ("createLayer: model not found: ..."), a `model` issue or a `log` event (patch 0027) | yes |
| **A rope with `uvsmoothing` fed faster than the frame rate** | Measured against rate x lifetime; the frame-rate bound only for a rope whose emitter gives one particle a frame (emitter flag 2) (patch 0028) | yes: a rope of about 8 particles (rate 100, count 0.4, lifetime 0.2) keeps its texture coordinate in 0...1 on every piece (155 of 720 samples outside on patch set 3) |

## Quality (round 2 of 1.0.0)

docs/02-architecture.md, "Increment 11 contract": «SceneHostWM: `quality` in `load` and as
`setQuality`, announced in `hello.takes`». The host lists `quality` in `hello.takes`.

The settings are one object; a name that is absent keeps what the host holds (at first the
engine's defaults, Wallpaper Engine's first-run preset «Среднее»):

```json
{"msaa":"none|x2|x4|x8", "postprocessing":"disabled|enabled|ultra",
 "shadows":"disabled|low|medium|high|ultra", "volumetrics":"disabled|low|medium|high|ultra",
 "reflection":true}
```

It arrives in three ways, all read by `HostQuality` (SceneHostWMSupport, no engine in it):

| Way | Shape | Who can send it |
|---|---|---|
| in `load` | the field `"quality": {...}` of the line | a client that writes the line itself |
| `setQuality` | `{"type":"setQuality","seq":n,"quality":{...}}` | a client that writes the line itself |
| the carrier | the entry `"$driftglass.quality": {...}` of `properties`, in `load` and in `setProperties` | `SceneHostClient`, whose message types have no field and no request for it; this is what the agent sends |

- **`load`**: the settings are handed to the engine (`owe_scene_wallpaper_set_quality`) before
  it builds the scene; the field of the line wins over the carrier, and a name the load does
  not give keeps what the host holds. The carrier is taken out
  of the properties first: it is no property of the project, is not reported as an override the
  project does not declare, and never reaches the engine as one. The settings stay for later
  loads that name none; they win over the host's own argument `--post-processing`.
- **`setQuality`** (and the carrier alone in `setProperties`): the names given change. Without a
  loaded scene they are kept for the next load. With one, the scene is loaded again inside the
  host with its clock kept and answered like a `resize`: a `loaded` event with the request's
  `seq`, new surfaces, then the reply. The same settings as before load nothing.
- **Refused**, with the reason, and nothing changes: a value that is not one of the names, a
  name the host does not know (`textureResolution` is the agent's own, the scene scale), an
  object that is none, the carrier next to real properties in `setProperties`. A refused `load`
  is a failed `loaded` and a failed reply, and the scene that shows stays.
- **What is in force**: after every successful load the diagnostics of `loaded` carry one line,
  `quality in force: {"msaa":0,"postprocessing":"enabled","shadows":"disabled",
  "volumetrics":"disabled","reflection":true}`, which is the engine's own read-back
  (`owe_scene_wallpaper_quality_in_force`), `msaa` as the number of samples. The engine honours
  all five settings where the scene has something for them: multisampling only for a scene with
  3D models (at most 4 samples on this Mac: `x8` reads back 4), shadows only with lights that
  cast them, volumetrics only with volumetric lights. For a flat 2D scene those three read back
  off, whatever was asked; post-processing and reflections read back as asked.

Tests: `RoundTwoQualityTests.swift` (the shapes without an engine; the host with a flat scene
and with a scene the test builds around a model, through the client; and the contract's own two
line shapes written into the host's input). Not verified by a run: shadows and volumetrics on a
scene that has lights (no fixture has them).

## What differs from the mirage host

Seen by a client:

| | mirage host | this host |
|---|---|---|
| A scene in which nothing changes | A frame on every tick | One frame, then `stats` every second as keep-alive, each with a growing `unchanged`; a frame again when something changes. `--every-frame` gives the other behaviour |
| Playback rate | Any rate above 0 (the clock is the host runtime's) | 0.1 to 2 (the engine's own playback rate) |
| `dg-loop` (a script that never returns from a loop in script code) | The host hangs; the client kills it as hung | The engine interrupts the call after 50 ms and switches the script off after three; the scene goes on, the client gets `log` lines |
| `dg-runaway` (a script that allocates without end inside built-in calls), and any script whose call is slow inside one built-in function | The host grows until the client kills it at its memory limit | The call cannot be interrupted (the engine's limit is asked for between bytecodes only). It ends by itself, out of memory or late; three such calls in a row and the script is switched off (patch 0005). Until then the scene stands: about 1 s per call for `dg-runaway`, 1.7 s for `new Array(1e8).join('')`. A single call that takes longer than that takes that long |
| One layer whose texture is missing | The layer gets a transparent placeholder and the scene plays, with a `texture` issue (read in `vendor/mirage`, not run here) | **The same since increment 10** (engine patch 0022): the slot reads transparent black, the scene plays, the texture is named once (a missing file by the probe, "texture not found: materials/<name>.tex ..."; a file without pixels, such as a `.tex` that holds JSON text, by the renderer, "texture not loaded: <name> ..."). Until then the whole load failed ("an image a layer needs could not be loaded") |
| A damaged authored size (`general.orthogonalprojection` negative, zero or absurdly large) | Not compared | A failed load ("the scene's authored size ... is not usable"); the engine itself would draw its clear colour |
| A `project.json` without a usable `type` | A scene when `file` is a `.json` or `.pkg` (the host writes the type in before its engine sees the project) | The same rule, in the host and in the engine (patch 0007): "A project without a type" below |
| A scene of 3D models | Refused when it has no 2D layer; otherwise the models are left out (read in the first report of the real content, not run again here) | Drawn: "What the real scenes needed" |
| `dg-badshader` | The object is left out (1 of 2 built) | The object is drawn with the engine's fallback shader, an opaque dark red rectangle (2 of 2 built), with a `shader` issue |
| `dg-badimage` (`"image": 123`) | Counted as a drawable object that failed, with its id | Not an object for this engine: 1 of 1 built, and an issue that one entry was ignored (no id) |
| A user binding on an object's `size` (`dg-reload`) | Read at load, named in `reload` | Not read at all; the property changes nothing |
| A property read only at load | Named in `reload` (found by walking `scene.json`) | Named in `reload` (the engine's own list: effect visibility, text style, user textures, bloom and camera parallax settings) |
| Float `%` in a shader (`dg-repair`) | Integer remainder | Floating-point remainder |
| A video texture on a larger layer (`dg-video`) | Drawn at the clip's own pixel size in the middle | Stretched over the layer |
| Camera parallax | Follows the pointer at once, whatever `cameraparallaxdelay` says; no displacement at rest | A delay above 3 holds the camera still; with delay 0 the layer follows, and at rest it is displaced by a quarter of the amount times the scene size |
| `localStorage` | Also the browser's `getItem` and `setItem`; one file `scripts.localStorage.default.json` | `get`, `set`, `delete`, `clear` only; `global.json` and `screen-0.json`, values kept as JSON text |
| No `assets` folder | Works with embedded fallback shaders | Works for items that need no stock file; the engine is given the system's empty directory `/var/empty` as its assets folder |
| No `cacheDir` | No shader cache, no video textures, no packaged sound | No shader cache; a video inside `scene.pkg` (or larger than 8 MiB in a TEX container) cannot be played and fails the load of a scene that needs it |
| `frame.time` | The runtime's clock, which the engine is given | The engine's own clock, read per frame |
| Statistics `skipped` | Timer ticks without a frame | Frames the engine wanted to present and could not (no free surface, a frame still in flight, a failed frame). Ticks that repeat the picture are not counted |
| Footprint at 2560x1664, running | 158 MB (two layers), 476 MB (seven layers) | 129 MB, 127 MB (measured before engine patches 0005 and 0006). Again on 2026-11-18 through the agent, release builds, 2559x1664 at 30 per second: 130 MB and 127 MB here against 160 MB and 468 MB (`Packages/WallpaperAgent/NOTES.md`, increment 4) |
| A scene in which nothing changes, cost (same run) | 2.2 % of a core, 149 MB | 0.4 % of a core, 46 MB (1.7 % and 128 MB with `--every-frame`) |

Which of the two engines matches Wallpaper Engine in each row is not known until real scenes are
compared.

Details, measurements and what is not verified: `NOTES.md`.

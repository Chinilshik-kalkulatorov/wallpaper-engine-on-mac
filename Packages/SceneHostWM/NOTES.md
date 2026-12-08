# SceneHostWM: notes, measurements and what is not verified

Date: 2026-11-18. Machine: Apple M3, 8 GB RAM (memory pressure "warning", most of the swap in use),
macOS 26.5.2, Command Line Tools only, built-in panel of 2560x1664 pixels. Other people's builds and
tests were running during everything below (load average 2 to 3).

Words used: **ran** means it was executed on this Mac today, by a test or by hand as stated;
**read** means the source was read; **not verified** means neither.

**Sections 1 to 10 used no real Wallpaper Engine content**: until 2026-11-28 none of the four
Steam content folders existed on this Mac, and everything in them is on synthetic items written
for our tests. Sections 11 and 12 (2026-11-28) are the first real content.

## 1. Decisions

### Swift, with the engine reached through its C interface

The host is Swift 6. `Sources/CWallpaperMachine` is a C target that only makes the engine's three C
headers a module and adds two helpers of a few lines. There is no Objective-C++ in the package.

Why not Objective-C++ throughout: the part of a host where mistakes are costly is the protocol
(line limits, nesting limit, request order, the surface rules, the Mach message), and that part
exists, tested, in `SceneHostProtocol` and `CSceneHostTransport`. Linking those as they are means
the two hosts cannot drift apart in the codec, and the client and the host are tested against the
same types. The engine's interface is plain C (`owe_*`), which Swift calls directly; its callbacks
are C function pointers that carry nothing, and reach two process-wide objects. What an
Objective-C++ shim would have added is a second, hand-written interface between two languages
with nothing behind it.

Why not `SceneHostRuntime` for the loop: that runtime owns the frame timer and asks its engine to
draw one frame into one surface at a given time. This engine cannot be asked. It has its own timer,
control thread and render thread, and asks for a surface when it has a frame to present. Two timers
that do not know of each other would beat against each other. So the loop is in this package
(`WMHost.swift`, about 1,050 lines with its comments), modelled on the runtime's, and uses its public pieces: `HostOptions`,
`LineFramer`, `ProtocolCodec`, `SceneSurface`, `SurfaceSender`, `ProcessMetrics`, `PortCounts`.

**What a shared self-paced mode in `SceneHostRuntime` would need**, so that this host could move
onto it later and a third engine of the same kind would not need its own loop:

1. A second engine protocol next to `SceneEngine`, without `render(surfaceIndex:time:completion:)`.
   The runtime gives the engine two things it may call from its own threads:
   `acquireSurface() -> (index, IOSurfaceRef)?` (the pool rule, or nil to skip) and
   `frameFinished(index, clock:, renderMs:, gpuMs:, ok:)`.
2. The pool and the frame counters behind a lock instead of confined to the render queue (in this
   package: `FrameBoard`), with "not announced yet" as a state: a self-paced engine draws while the
   load is still being answered, and the client does not have the pool then. The newest finished
   frame is kept and becomes frame 1 after the reply.
3. The scene clock supplied by the engine (per frame, and for `stats`), and a start value handed
   to the engine at load (`load.time`, and the clock kept across a resize).
4. Pause, resume and the frame rate delegated to the engine; no frame timer in the runtime.
5. A keep-alive that does not assume the runtime's queue is the render thread: an engine-supplied
   "proof of life" counter that must have moved before a `stats` line may be written.
6. `HostOutput` made public (this package has a copy of its 60 lines, `EventOutput`).

### Six engine patches

`PROVENANCE.md` lists them with their reasons. Two came from the audit. Two were written with
the host, and two after its review (section 7):

- **0003, a real load report instead of log parsing.** The engine reports six kinds of whole-scene
  refusal only as log lines, counts a scene of which nothing was built as drawing, and says which
  properties wait for a load in a log line that it writes only when that set changes. A host that
  decides from log wording breaks silently when the wording changes. The patch (170 added lines,
  additions only) hands the host numbers and names; the log now supplies only the text of an issue.
  The same patch exposes the scene clock per frame and a start value for it.
- **0004, a switch for Metal's pipeline archive** (19 added lines). See 5.3.
- **0005, strikes for script calls that no interrupt reaches** (74 added lines). See 5.8.
- **0006, the script runtime's large blocks straight from the kernel** (115 added lines). See 5.8.

### Things the host decides differently from the engine's defaults

| | Engine default | Host | Why |
|---|---|---|---|
| Scaling | "fit" (bars) | "fill" (mode 3) | The protocol's picture covers the output |
| Raster of a 2D scene | canvas size | the size it is shown at (`--raster display`) | What Wallpaper Engine does; sharper on a panel larger than the canvas. Costs 16 MB and 0.2 ms of GPU more for a 1280x720 scene at 2560x1664, and less than canvas raster for a scene authored larger than the panel (section 3) |
| HDR output | allowed | off | The surface is 8-bit BGRA, sRGB |
| Display id | none | none | With id 0 the engine never asks `NSScreen` for anything (read) |
| Pipeline archive | on | off | 5.3 |
| On-demand updating | off | off | Would stop the frame counter that the keep-alive relies on |
| `TMPDIR` | inherited | `<cacheDir>/tmp-<pid>/`, or a path that cannot exist when there is no `cacheDir` | 5.2 |
| Assets folder absent | the probe and the load are refused ("the shared assets folder is empty") | the engine is given `/var/empty` | The protocol allows `assets: null`; the host never searches for an assets folder |

### How a load is decided

1. The host's own checks (folders, `project.json`, type), with the mirage host's wording.
2. `owe_scene_capability_probe` (parse only): a `read_error` or a `failure_stage` fails the load;
   `missing_files` become `unresolved` and issues. **"Parse only" includes the start of every
   scene script**: the parser creates the script programs, and their top level runs. So a load
   starts each script twice (probe, then load), and the probe can be as slow as a script. It runs
   on a thread of its own (`ProbeRun`), and the host waits for it inside the load's time limit.
3. The engine loads. The host waits, for what is left of `--load-timeout` (45 s for steps 2 and
   3 together), for all of: the load
   report of patch 0003 (refused: failed load with the engine's reason), the first-frame callback,
   and **a frame that really finished in a surface**; and between waits it asks
   `owe_scene_wallpaper_backend_failure` (failed load with the stage and the reason).
4. With a frame in hand, the counts decide: an authored size that is not positive or is above
   32768, no drawable object, or none built, is a failed load.
5. A load that failed after the engine was started is answered at once (`loaded`, `reply`) and
   the engine is stopped after that, with `--stop-timeout` (5 s) as the limit. Stopping joins the
   engine's threads; one of them may be inside a built-in function of the script runtime, which
   nothing can interrupt. A probe that ran out of time is treated the same way: the load is
   answered, then the host waits up to `--stop-timeout` for the probe's thread to leave the
   engine, because nothing else may enter the engine before that. Every other stop (unload, a new
   load, quit) has the same limit. When it runs out the host sends a fatal error and exits with
   status 1 (after `quit` or the end of input: it just exits, with status 0).

Found by running: **the engine raises its first-frame callback also when its renderer gives the
scene up** (so that its own application stops waiting). A host that takes the callback for a frame
reports such a load as a success, and then the scene never draws. Seen with `wm-pkgvideo` and no
cache directory ("stage compile: failed to parse video texture"); that case is now a test.

### Naming

`hello.engine` is `wm`, the last part of the executable's name, because the agent finds a host as
`driftglass-scenehost-<engine>`. The audit's plan had `wallpapermachine`. One constant
(`WMHost.engineName`) and two tests change it. `hello.engineVersion` is `a27c032+driftglass.3`:
the commit and the number of the patch set (2 since patches 0005 and 0006, 3 since 0007 to
0013 of increment 5, section 11).

## 2. Tests

`tools/swift-test.sh Packages/SceneHostWM`: 78 tests in 3 suites (three of them with several
cases), about 200 s; 69 before increment 4, whose nine are the last row of the table. The host tests are one serialized suite (they start processes, use the GPU
and measure time).

| Group | Tests |
|---|---|
| Same pixels as the mirage host's tests | synthetic scene at the reported clock (tolerance 1), orientation and channel order, property override at load, `setProperties` on the running scene, 2560x1664 with the cover crop, resize, packed item (`scene.pkg`) |
| Load results | nothing built (`dg-missing`), part load (`dg-partial`, the same single issue as mirage), items that are not scenes, six kinds of damaged item, no first frame within the limit, bad requests |
| Explained differences (`EngineDifferenceTests.swift`) | broken shader, non-material, `"image": 123`, float modulo, video placement and pause cost, parallax delay, parallax at delay 0, `localStorage` (both interfaces), endless script loop, load-only property, user binding on `size`, still scene and keep-alive, `--every-frame`, video inside a package |
| Protocol and process | hello, requests without a scene, malformed and too deeply nested lines, end of input, missing rendezvous name, `global-id`, the whole surface opaque and tagged sRGB, a held surface never drawn over, `load.time`, pause cost (CPU and wake-ups) |
| Where it writes | the cache directory's content, stale `tmp-<pid>` removal, no cache directory, storage files, nothing in the user's temporary directory, the temporary directory gone with the host |
| Sound | muted by default, unmuted load, `setMuted` on the running scene, missing sound file |
| Long run | 10,000 frames at 240 per second; 40 loads in one host |
| Second client | `scenehost-view` writes a PNG with the scene's pixels; killing it with `SIGKILL` ends the host |
| Without an engine (`SupportUnitTests.swift`) | `project.json` properties, the probe's answer, the load report from probe, counts and log, the name of a missing texture, a damaged authored size |
| Limits (`LimitsTests.swift`, one test per finding of the review, section 7) | a script that runs out of memory on every call; three ordinary scripts that allocate on every frame, with the highest footprint the process ever had; `dg-runaway` and a call that is slow inside one built-in function; a scene far below its frame rate; the load time limit (inside the probe and inside the load); an engine that does not come back; a running scene that cannot be stopped; the footprint budget; a missing texture; a damaged authored size; generation numbers without gaps; an absurd `load.time`; SIGTERM, SIGINT and SIGHUP |
| Optional parts of the protocol (`IncrementFourTests.swift`, increment 4) | what `hello` lists and the rate limits; a still scene counts its ticks as `unchanged` (45 to 150 in three seconds at 30 per second, never going back, kept over a resize, started again by a load) and a moving one counts next to nothing (at most 3 next to 90 frames); `setRate` at 2 and 0.25 with the clock of the frames and the pixels following, the refusals at 3 and 0.05, the rate kept over a resize and taken from a load; 10 and 60 frames per second in the running scene, 500 refused, the rate kept over a resize; `setVolume` without a load; `scaling`, `flip` and `scale` refused by name and ignored in a load; a start time of 1.7e308 sent through the client is refused; a resize right after a load, 60 times, and an unload right after a load, 10 times, without a crash (section 9) |

Two races were found in the tests' own assumptions and one in the host while running the suite
repeatedly: a test cleared its recorder after the load and lost frame 1 (the tests now read
everything since the load); and the host could end, when the end of input and the death of the
parent arrived together, between "took the path of the temporary directory" and "removed it"
(`ExitDoor.leave` now removes and exits under one lock).

## 3. Measurements

### 3.1 At 2560x1664 and 30 frames per second, next to the mirage host

Method of `Packages/SceneHostKit/NOTES.md`, so that the columns can be compared: release build of
host and viewer (deleted afterwards), `scenehost-view --measure 20 --measure-paused 10`, headless,
`mach-rendezvous`, pool of 3, muted, no assets folder, fresh cache directory. One run each.
**The mirage columns are quoted from that file (measured earlier the same day on this Mac); the
mirage host was not built or run again here.** The engine libraries are optimised builds in both.
**The wm columns were measured with patch set 1 (patches 0001 to 0004) and the host as it was
before the review; they were not measured again with patches 0005 and 0006**, which add two
thread-clock readings to every script call and change where the script runtime's large blocks
come from. At 640x360 in the debug host the plain scene is at 56 to 61 MB before and after.

| | mirage, dg-synthetic | **wm**, dg-synthetic | mirage, dg-heavy | **wm**, dg-heavy |
|---|---|---|---|---|
| Host CPU, running (share of one core) | 1.49 % | **1.43 %** | 2.02 % | **2.63 %** |
| Host CPU, paused | 0.02 % | **0.02 %** | 0.01 % | **0.01 %** |
| Host physical footprint, running | 157.6 MB | **128.6 MB** | 476.1 MB | **127.1 MB** |
| Host physical footprint, paused | 115.9 MB | **78.8 MB** | 425.9 MB | **77.4 MB** |
| Host wake-ups per second, running | 177.5 | **33.8** | 41.4 | **34.3** |
| Host wake-ups per second, paused | 1.3 | **0.7** | 0.6 | **0.6** |
| GPU time per frame, mean (max) | 0.565 ms (0.572) | **0.842 ms (1.379)** | 4.113 ms (5.152) | **2.366 ms (2.691)** |
| Frame start to GPU end, mean | 1.331 ms | **1.527 ms** (from the surface hand-out, see below) | 5.064 ms | **3.352 ms** |
| Frames delivered per second | 30.01 | **30.00** | 30.03 | **30.00** |
| Frames dropped by the client (late / stale) | 0 / 0 | **0 / 0** | 0 / 0 | **0 / 0** |
| Skipped by the host | 1 | **0** | 1 | **0** |
| Load time, request to reply | 303 ms | **727 ms** in the first process after the build, **115 ms** after that with a fresh cache, **56 to 60 ms** with a warm shader cache | 266 ms | **118 ms** (fresh cache), **51 to 60 ms** warm |

`dg-synthetic`: authored at 1280x720, two layers, one script. mirage renders it at 1280x720 and
scales; this host rasterises it at the size it is shown at (2958x1664 before the crop), which is
why its GPU time is higher there. `dg-heavy`: seven full-screen layers authored at 3840x2160.

The same with `--raster canvas` (the engine's default): dg-synthetic 2.65 % CPU (one run; the
machine was busier), 112.6 MB running, 71.2 MB paused, GPU 0.636 ms (0.965 max), 1 skipped, load
117 ms; dg-heavy 2.46 % CPU, 143.9 MB running, 99.4 MB paused, GPU 2.747 ms (3.997 max), load 111 ms.

Reading these: the footprint is the clear difference (a quarter of mirage's on seven layers). CPU
is the same within what one run on a busy machine can show. The paused host costs what the mirage
host costs. `renderMs` is not the same quantity in the two hosts: the engine does not say when a
frame starts, so this host measures from the moment the engine asks for the surface (after it has
encoded the scene's passes) to the end of GPU work; it leaves out the CPU time of the encode.

Not measured: peak footprint during load (the viewer reads the footprint at the end of its
window), the client showing the frames in a window, anything over more than 20 seconds at this
size, anything on a real scene.

### 3.2 Other figures (debug build of the host, from the tests)

| What | Result |
|---|---|
| 10,000 frames at 320x180, 240 frames per second asked | Four runs: 10,005 to 10,470 frames in 39 to 42 s; 234 to 240 frames per second in every `stats` line; 11 to 24 skipped; Mach port names of the host after 1,000 frames and at the end 75 and 73, 79 and 77, 81 and 73, 75 and 74 (no growth); footprint 61.9 to 59.5 MB, 61.7 to 61.8 MB, 61.7 to 63.4 MB, 61.9 to 61.8 MB; the client dropped 1 to 4 frames as late and none as stale |
| 40 loads in one host, two scenes in turn, 640x360 | Footprint after each load between 57 and 60 MiB, flat from the second load on. Mach receive rights: 42 after 5 loads and 67 after 40 before the fix of 5.10 (one more per load); after it, by hand at 320x180, 36 after one load, 40 after 31, 37 after the unload, and in two runs of the suite 41 after 5 loads and 46 after 40, then 39 and 38; the test allows 12 more over 35 loads |
| Pause, `dg-synthetic`, 3 s | Under 0.03 s of CPU, under 8 wake-ups per second (the test's limits); the measurement above: 0.002 s of CPU in 10 s |
| Pause with a video texture (`dg-video`), 4 s | Under 0.04 s of CPU and under 8 wake-ups per second (the test's limits, those of the mirage host's test): the engine's decoder stops with its clock, without a patch (the mirage engine needed one) |
| A still scene, 5 s | Within the test's limits: at most 2 frames, 4 to 7 `stats` lines, and a client with a hang limit of 2 s does not take the host for hung |
| End of input to exit | The test allows 2 s after 0.5 s of life; the host's last resort fires at 0.8 s |
| Engine build from nothing | 110 s, 97 s and 137 s wall (three runs of `engine/build-engine.sh`, two of them from a fresh clone), about 200 s of processor time; never waited for the lock for long. After the review: 132 s with five patches, and 434 s wall (232 s of processor time) with all six, most of it waiting for a colleague's build between the steps |
| Host build from nothing | 34 to 38 s (`swift build -j 2`, debug); 13.3 MB binary; 1,189 imported symbols (1,176 before the changes of the review; `mmap`, `munmap` and `JS_NewRuntime2` of patch 0006 are among the new ones) |
| Disk | `dist` 42 MB, checkout 104 MB, `.build` up to 650 MB with a release build (removed) |

## 4. What `engine/check-imports.sh` shows (ran)

`nm -u` on the built binary, debug and release: no socket, name-resolution, CFNetwork or Network
framework function; no `fork`, `exec*`, `posix_spawn*`, `system`, `popen`; no reference to
`NSTask`, `NSURLSession`, `NSXPCConnection`, `NSAppleScript`, `NSWorkspace` or `NSUserDefaults`.
`dlopen` and `dlsym` are imported: the vendored miniaudio opens CoreFoundation, CoreAudio and
AudioToolbox by fixed absolute path when an audio context is created (audit, section 3.1).
`bootstrap_look_up` and `mach_msg` are the surface rendezvous. The binary is linked without
`-force_load` and with `-dead_strip` (`Package.swift`).

After the changes of the review (section 7) the check ran again on the debug binary only: 1,189
imported symbols, the same two "ok" lines, exit status 0. No release binary was built again.

## 5. Findings

### 5.1 What the engine does with the shared fixtures

In the "What differs" table of `README.md`; each row is a test. Two that matter beyond the
fixtures:

- **A still scene presents nothing.** That is good for power and correct by the protocol, and it
  breaks any tool that waits for frame N. `scenehost-view --frames 30` on a still scene with this
  host runs into its timeout; `--host-arg --every-frame` avoids it. `tools/engine-compare.py`
  passes `--frames`: it needs that argument for this host.
- **An object with a broken shader is drawn as an opaque dark red rectangle** (the engine's
  fallback shader) instead of being left out. On a real scene that would be far more visible than
  a missing layer. The host reports the `shader` issue; whether to refuse such a scene or prefer
  the other engine for it is the agent's decision.

### 5.2 Temporary files

The engine copies a clip that lies inside a `scene.pkg` to `$TMPDIR/wallpaper-machine-video-<sha1>.mp4`
and never removes it (audit 3.2; the audit could not exercise it). **Ran** with the new fixture
`wm-pkgvideo`: the copy appears in `<cacheDir>/tmp-<pid>/`, nothing appears in the user's temporary
directory, the directory is emptied on `unload` and removed when the host ends (end of input, quit,
death of the parent, `SIGTERM`, `SIGINT`, `SIGHUP`, a fatal error). After `SIGKILL` it stays; the
next host that is given the same cache directory removes every `tmp-<pid>` whose process is gone.

Without a cache directory the host sets `TMPDIR` to a path under `/var/empty` that cannot be
created, so the engine cannot write a copy anywhere; a scene that needs one fails to load with the
engine's reason. `setenv` is called on the control queue while no scene exists.

Not exercised: the spill of a video larger than 8 MiB in a TEX container (an already unlinked
file in `$TMPDIR`; read only).

### 5.3 Metal's scratch directory

**Ran**, both ways. Default (archive off): after all test runs and measurements of today (several
hundred loads) `<DARWIN_USER_CACHE_DIR>/com.apple.gpuarchiver` held the same four directories as
before, all older and not ours; the cache directory holds `shaders/` and `tmp-<pid>/` only. With
`--pipeline-archive`: one run wrote `shaders/pipelines-Apple-M3-<hash>.metallib-archive` and left
one new `gpuarchiver-*` directory of 432 KB, which was removed by name afterwards.

What the archive would buy on real scenes (faster pipeline creation on a later load) is not
measured; the load times above are without it.

**What the host cannot keep inside `cacheDir`: Metal's own shader cache.** Found by the reviewer
(not reproduced by me, not in a test): the Metal framework keeps a per-user cache of compiled
shaders in `<DARWIN_USER_CACHE_DIR>/com.apple.metal/<number>/` (`libraries.list`,
`libraries.data`, `functions.list`, `functions.data`) and writes to it whenever a process compiles
a shader it has not seen, with or without a `cacheDir`. In the reviewer's run `libraries.list`
grew from 11020 to 11076 bytes during one load, and `lsof` showed the four files open for writing
in the host. No public interface switches this off; any Metal host has it (the mirage host
presumably too, not checked). So "the host writes only below the two directories named in `load`"
holds for the host's and the engine's own files, and not for this cache of the system framework.
The protocol text in `Packages/SceneHostKit/README.md` should name the exception (not my file).

### 5.4 The engine wants a folder for the shared assets

`assets: null` is refused by the engine. The host passes `/var/empty` then. With it, every scene
lists four stock bloom materials as unresolved (the engine prepares bloom for every scene); the
host notes that once in `diagnostics` and does not make issues of them. With an assets folder
given, a missing stock file is an issue.

### 5.5 Script storage format

`localStorage` values are kept as JSON text inside the JSON file: the number 1 as `"1"`, the string
`g1` as `"\"g1\""`. `engine.openUserShortcut(name)` throws in the script when the project does not
declare a property of that name; when it does, the host's callback is called (and does nothing).

### 5.6 Sound

**Ran, by sampling the process once** (`/usr/bin/sample`), on `dg-corners` plus a looping WAV of
digital silence: with `muted: true` the engine logs "sound device inited" and the process has no
audio IO thread; with `muted: false` it has one (`com.apple.audio.IOThread.client`). So a muted
scene with sound objects initialises an output device object and does not run it. The capability
probe also logs "sound device inited" and "uninit sound device" for such a scene. Nothing was
listened to. `setMuted` on a running scene is answered and does not reload; its effect on the
device was not sampled.

### 5.7 Statistics

`skipped` has a different meaning than in the runtime (README table). `fps` counts published
frames, so it is 0 for a still scene that is perfectly alive; `time` shows that the clock runs.

### 5.8 Scene scripts: time and memory (review of 2026-11-18, findings 1 to 3)

**What the engine's limits really bound, unpatched (ran, each reproduced before the fix).** The
limits are 50 ms per call, 250 ms for a script's start, 64 MiB, and "switched off after three
interruptions in a row". They are enforced by an interrupt handler that the script runtime
(quickjs-ng) asks between bytecodes, and only once in several thousand backward jumps and calls.

| Script (on the tile of `dg-synthetic`, 640x360, 30 fps) | Unpatched engine | With patches 0005 and 0006 |
|---|---|---|
| `update`: `new Array(1e9).fill(1)` (reaches the memory limit on every call) | "out of memory" on every frame for ever. The host passed 1500 MB of footprint within 1.3 s of the reply (my watchdog killed it there; the reviewer let it run: 3.0 to 3.5 GB) | Switched off after three calls, the first of them during the load. Highest footprint the process ever had: 131 MB; 60 MB four seconds later; 30 frames per second throughout |
| `update`: `new Array(1000000).fill(0)` (nothing wrong with it) | 780 to 1010 MB (three `stats` lines), peak 1054 MB | 61 MB, highest 82 MB; 183 frames in 6 s; the script keeps running |
| `update`: 300,000 `push` into a local array | 303 to 315 MB, peak 350 MB | 60 to 61 MB, highest 67 MB |
| `update`: `new Float64Array(2000000)` | 74 MB (reviewer) | 59 MB, highest 60 MB |
| `update`: `new Array(100000000).join('')` (one built-in call of 1.7 s) | Never switched off: one frame every 2 s, 9.95 s of CPU in 10 s, no log line at all | Three calls of 1.65 s (the first during the load), each logged ("used 1659 ms of processor time, past its limit of 50 ms"), then switched off; 30 frames per second from then on |
| `dg-runaway` (a megabyte of text per loop round until the memory limit; about 1.1 s per call) | Never switched off: 1 frame per second, 8.9 s of CPU in 9 s, "out of memory" for ever | Switched off after three calls (3.6 s after the load was sent); 30 frames per second from then on; footprint 128 MB during the calls, 57 MB after |

Why the unpatched limits miss these: `dg-runaway` loops in script code, but each round is a
millisecond inside `join`, so the memory limit is reached (about 64 rounds) long before the
handler is asked for the first time; and an "out of memory" exception is caught by the engine's
own script library, reported as a script error, and the call counts as completed.

**Patch 0005** makes a host-initiated call that used more processor time than its budget, or
that ended in "out of memory", count like an interruption. Processor time of the calling thread
(`CLOCK_THREAD_CPUTIME_ID`), not wall time: with wall time, `vmmap` on the running host (which
suspends it for a second and a half) produced "ran for 1512 ms, past its limit" for a call that
otherwise takes some tens of milliseconds. The check runs after the call. **It cannot cut a call short**: a single
built-in call takes as long as it takes, and a script start that sits in one for a minute holds
the load for a minute (twice, see section 1). What the host does about that is the time limit of
the load and `--stop-timeout`.

**Patch 0006** exists because of the second and third row, which the strikes do not touch
(nothing is wrong with those scripts). Seen with `vmmap --summary` on the running host:
`MALLOC_LARGE (empty)`, 320 MB in 20 regions, 244 MB of it swapped (compressed). These are
blocks the script runtime had freed; the system allocator keeps them in its cache, and their
pages, compressed by a system that is always under pressure, stay in the footprint. Tried first
in the host and dropped: `malloc_zone_pressure_relief(nil, 0)` every half second above 384 MB
changed nothing (994, 704, 1043 MB in three `stats` lines). So the runtime's large blocks (1 MiB
and more) are now anonymous mappings of their own, unmapped when freed.

**The host's own two limits**, for whatever gets past the engine's:

- `--footprint-budget` (1024 MB): above it for 3 s, a fatal error with the figures and exit 1.
  Fatal, not "unload and say so", because a host without a scene that keeps running is a state
  the protocol cannot report: the agent's renderer acts on a host that ends (`fatalError` with
  the text), and only logs an `error` that is not fatal. Read every 250 ms while a scene runs,
  with the `stats` wake-up while paused; not during a load, where the control queue is waiting
  (the client's limit of 1536 MB covers that). Tested with a budget of 4 MB.
- The pace warning: a `log` line (level `warning`) when a running scene completed fewer than a
  quarter of the asked frames over 5 s, at most every 30 s. Tested with a script that waits 25 ms
  per call at 240 frames per second asked ("the scene completes 39.9 frames per second of the 240
  asked, with the host at 100 % of one processor core"); checked not to fire on a still scene and in the 10,000-frame run. The host does
  nothing else about it.

Not done: a limit on a single script call that is inside a built-in function. That needs the
script runtime to ask its interrupt handler inside `js_array_join` and its relatives, which is a
change to quickjs-ng (a Homebrew library here), not to the engine.

### 5.9 One missing texture fails the whole load (finding 4)

**Ran** (test `aMissingTextureFailsTheLoadAndIsNamed`): `dg-synthetic` plus a third layer with
`dg-video`'s model, material and shader and without `materials/dg_video.tex`. The engine's
parser builds all three objects; its renderer then gives the whole scene up
(`MetalRender.mm`, "an image a layer needs could not be loaded"; the comment there calls it "a
whole-scene fallback"). The host reports a failed load with that reason, and since this fix the
issue is `{"kind":"texture","object":30,"message":"texture not found: materials/dg_video.tex (and
no picture file of that name)"}` instead of "material not found: materials/dg_video" (the engine
names a texture it found neither as a container nor as a picture by its folder and name, without
an extension). `loaded.scene` says 3 drawable, 3 built: the parser's counts.

The mirage host binds a transparent placeholder for a missing texture and plays the scene with
an issue (read: `vendor/mirage/Sources/MirageRender/SceneRenderer.swift`; not run here). So for
an item with one stale texture reference, or for any scene that needs a stock texture when the
assets folder is incomplete, this host fails where the other plays. The failure is explicit,
with the file named, so the agent can fall back.

Not done: an engine patch that binds a placeholder. It would have to match what the slot's
shader declares (2D, cube, depth, comparison sampler), it changes what the engine draws, and
whether a transparent layer is what Wallpaper Engine shows in that case cannot be checked
without real content. Left for the comparison on real scenes.

**Superseded in increment 10** (section 17, engine patch 0022): the renderer binds the
transparent stand-in of the slot's type (which the engine already had for slots nothing binds)
and the scene is drawn without the picture; the test is now
`aMissingTextureIsNamedOnceAndTheSceneIsDrawnWithoutIt`.

### 5.10 One `CAMetalLayer` stayed alive per load (finding 7)

The reviewer saw the host's Mach receive rights grow by about one per load (36 after one load,
281 after 301) and fall back after an unload and a few idle seconds, and guessed at objects
autoreleased on the control queue. **Ran:** an autorelease pool per work item on that queue
changed nothing (42 after 5 loads, 67 after 40; the pool is kept all the same). `heap` on the host before and after 20 loads
showed what stays: 21 `CAMetalLayer` objects instead of 1, each with a `CAImageQueue` and an
`IOSurfaceSharedEventListener` whose `IONotificationPort` is the receive right. Cause: setting
a layer's properties opens an implicit Core Animation transaction on the calling thread, which
keeps the layer until it is committed; a dispatch queue's thread has no run loop that commits
it, so the layers went only when that thread ended (some seconds after the host had nothing to
do). The host now calls `CATransaction.flush()` after it has set a layer up and after it has let
one go. Loads that the host refuses before the engine starts never made a layer and never grew.

## 6. Not verified

1. Any real scene: stock shaders and effects, particles, puppets, text, bloom, HDR, 3D models.
   Memory and frame time there. Which of the differences of the README table is right.
2. Mouse buttons: (Was: no fixture reacts to a click. The left button now ran, see section 10.)
   The right and the middle button are passed on the same way and nothing here reacts to them;
   what a real scene's scripts do with `cursorEnter`, `cursorLeave`, `cursorMove` and the
   `event` they are handed (`localPosition`, `hitBox`) was not looked at.
3. That sound is audible and stops when muted (5.6 is the extent of it). Audio response
   (`owe_audio_submit_frames`) is not wired: this host has no audio capture, the spectrum is silent.
4. The fatal path (`error` with `fatal: true`, exit status 1) when the engine stops drawing after
   a successful load: seen once before the load check was tightened, not in a test, because
   nothing we have makes the engine fail after its first frame.
5. (Was: a load that takes long. Now ran, see 5.8 and the tests of the load time limit.) What
   stays unverified there: a script start slower than the client's 60 s with the default limits
   was not run to its end; the limits were run at 0.5 s to 3.8 s.
6. Hours of running, memory pressure "critical", sleep and wake, a display change.
7. `--raster canvas` and `--pipeline-archive` beyond one measurement run each.
8. The property types of real projects through the preview document: tested with a colour, a
   slider and a text value.
9. `resize` through the engine's surface-reconfigure calls, which would keep the compiled scene:
   not used; a resize is a load.
10. Frame rates that are not whole numbers are rounded for the engine's timer (29.97 becomes 30).
11. Whether patch 0002 is needed for real Workshop items.
12. Patches 0005 and 0006 on real scene scripts. The strikes follow the engine's own rule (three
    calls in a row over the limit switch a script off), now also for calls the interrupt never
    reached; whether real, heavy scripts of the owner's wallpapers get switched off by it, and
    what Wallpaper Engine itself does with them, is unknown. The cost of two thread-clock
    readings per script call was not measured on a scene with hundreds of scripts.
13. The footprint budget of 1024 MB against real scenes at 2560x1664: no real scene has been
    measured. The host does not watch its footprint during a load.
14. Metal's own shader cache in the user cache directory (5.3): the reviewer's observation, not
    reproduced here.
15. A single script call that sits in a built-in function for longer than the client waits
    (60 s for a load): run only up to 3.8 s with the limits lowered.

## 7. Review of 2026-11-18: what was found and what was done

Every finding was reproduced on this Mac before anything was changed, except where stated.

| # | Finding (severity) | Reproduced | What was done | Test |
|---|---|---|---|---|
| 1 | A one-line script takes the host to 3.0 to 3.5 GB; ordinary scripts to 0.3 to 1.0 GB (high) | Yes: past 1500 MB within 1.3 s of the reply (killed there); 780 to 1010 MB; 303 to 315 MB | Engine patch 0005 (out of memory is a strike), patch 0006 (large blocks of the script heap are mappings), host `--footprint-budget`. Now 131 MB at most and 60 MB after; 61 and 60 MB. `malloc_zone_pressure_relief` was tried and dropped (no effect). A malloc zone of its own for the runtime was not tried: the mappings solve it | `aScriptThatRunsOutOfMemoryOnEveryCallIsSwitchedOff`, `anOrdinaryScriptThatAllocatesOnEveryFrameDoesNotInflateTheHost` (three scripts), `aHostAboveItsFootprintBudgetGivesTheSceneUp` |
| 2 | The script time limits do not hold inside built-in calls (medium) | Yes: `dg-runaway` 1 frame per second for ever; `join` 5 frames in 10 s, no log line | Patch 0005 (processor time of every call, after the call), the pace warning in the host, README row narrowed. A single call still cannot be cut short | `aScriptThatIsSlowInsideBuiltInCallsIsSwitchedOff` (`dg-runaway`, `wm-join-1e8`), `aSceneFarBelowItsFrameRateIsReportedToTheClient` |
| 3 | `--load-timeout` does not bound a load (medium) | Yes, and with the suggested fix alone (answer before the shutdown) still 10.4 s with a limit of 3 s. The cause was not only the shutdown the reviewer named: the engine's parse-only probe starts the scripts too and ran on the control queue before any limit applied (`sample` showed the queue inside `owe_scene_capability_probe`) | The probe runs on its own thread inside the limit; a failed load is answered before the engine is stopped; `--stop-timeout` bounds every stop, with a fatal error after it | `theLoadTimeLimitBoundsTheAnswerNotTheEngine` (0.51 s with a limit of 0.5 s, 3.82 s with 3.81 s, where the load takes 5.1 s), `anEngineThatDoesNotComeBackEndsTheHostWithAReason`, `aSceneThatCannotBeStoppedEndsTheHostWithAReason` |
| 4 | One missing texture fails the whole load; the issue says "material not found" (medium) | Yes | The issue is now a `texture` issue that names the file; README "What differs" and 5.9 state the rule. **Declined:** an engine patch that binds a placeholder (reasons in 5.9) | `aMissingTextureFailsTheLoadAndIsNamed`, `aMissingTextureIsNamedWithItsFile` |
| 5 | A damaged authored size loads as a success (low) | Not before the fix; the tests show the behaviour after it | Refused in `LoadReportBuilder.refusal`: not positive, or above 32768. A 3D scene (no orthogonal projection) reports the engine's 1920x1080 and an `auto` projection the largest image layer, so neither is touched (read in the parser; `auto` also ran) | `aDamagedAuthoredSizeIsAFailedLoad`, `aDamagedAuthoredSizeIsRefused` |
| 6 | README: "writes nowhere without cacheDir", but Metal's own shader cache is written (low) | No (taken from the review) | README row and 5.3 say so. The protocol text is not mine | - |
| 7 | Mach receive rights pile up across loads (low) | Yes: 42 after 5 loads, 67 after 40 | The suggested autorelease pool was not the cause; `CAMetalLayer` objects held by uncommitted transactions were (5.10). Fixed with `CATransaction.flush()` | `manyLoadsInOneHostDoNotPileUp` now counts receive rights |
| 8 | `generation` skips a number after a failed load (low) | Not before the fix (read in the code: the number was taken before the engine decided) | The number is taken when the pool is announced | `generationNumbersHaveNoGaps` |
| 9 | An absurd `load.time` yields `"time":null` (low) | Yes (raw line; through `SceneHostClient` the value does not arrive as it is, its encoder rounds) | `time` above 1,000,000,000 s is refused before the load starts | `anAbsurdStartTimeIsRefusedBeforeTheLoadStarts` |
| 10 | The tests leave an empty directory in the temporary folder (low) | By reading | The scratch directory is made directly in the temporary folder | - |
| 11 | SIGINT and SIGHUP leave `tmp-<pid>` behind (low) | Not before the fix (read: only SIGTERM had a handler) | Handled like SIGTERM | `aSignalEndsTheHostAndRemovesItsTemporaryDirectory` (three signals) |
| 12 | A `project.json` without `type`: the error quotes an empty type (low) | By reading | The error says that the type is missing; README "What differs" names the case for the agent. Patch 0002 was not extended: whether real items lack `type` is unknown | `whatIsNotASceneIsRefusedWithTheMirageHostsWords` |

## 8. State left behind

`vendor/_checkouts/WallpaperMachine`: the shallow clone at the pinned commit with the six
patches applied in the working tree (the build script resets it and applies them on every
build). `vendor/_build/WallpaperMachine/dist`: built by `engine/build-engine.sh` from that tree
with all six (`BUILD_INFO`; `engine/build-engine.sh --check` answers "matches commit a27c032 and
the 6 patches"). The audit's own files in
`vendor/_build/WallpaperMachine` (probe, scripts, results, its two patches) are as the audit left
them; its build scripts and its `patches/` folder are superseded by `engine/` of this package, and
its probe binary was built against the earlier `dist`. `.build` of this package is removed.
No process and no temporary directory of ours is left.

## 9. Increment 4: the optional parts of the protocol (2026-11-18)

The agent got playback options and a choice between the two engines; the protocol got optional
parts for them (SceneHostKit README, "Optional parts"). What this host does with each, and why.
No engine patch was needed: everything uses calls the pinned engine already has, so
`engine/patches`, `PROVENANCE.md` and `dist/` are as they were (`build-engine.sh --check`:
"matches commit a27c032 and the 6 patches").

**Taken** (`hello.takes`): `setMuted`, `setVolume`, `setRate`, `fps`.

- `setVolume`: `owe_scene_wallpaper_set_audio_volume`; in a load the level is the volume argument
  of `apply_config` (it was the constant 1 before).
- `setRate`: the engine's playback rate, `playback_rate` of `owe_scene_wallpaper_set_user_options`
  in percent, which the engine accepts from 10 to 200; the host announces 0.1 to 2 and refuses
  anything else with the limits, before the engine is asked. That call carries all of Wallpaper
  Engine's per-wallpaper options in one struct. The host fills the others with the engine's
  defaults (colour grading off, brightness, contrast, saturation and hue 50, no lookup table, no
  mirror, mouse parallax on). Nothing else in the host sets them, so nothing is overwritten
  today; whoever wires one of them later must keep the whole struct in one place. In a load the
  rate is set before `apply_config`, so the first frame is drawn at it; a resize keeps it.
- `fps` in `setOptions`: `owe_scene_wallpaper_set_target_fps` on the running scene, and the
  host's pace window starts again (the warning about a scene that completes too few frames
  compares with the asked rate).
- `unchanged` in `stats`: the engine's own count of completed frames, minus the frames the host
  published and the frames it lost, since the last `stats` line; summed since the load. It is
  the difference of three counters read at one moment each, not at the same moment, so a tick
  can land in the next line; a moving scene showed at most 3 next to 90 frames. This is what
  the agent's stall rule needed: a scene in which nothing changes used to be failed after ten
  seconds without a frame, and is now `still` with a count that grows.

**Not taken**, on purpose: `scaling`, `flip`, `scale`. The engine has all three
(`owe_property_scaling_mode`, `flip_horizontal` in the user options,
`owe_scene_wallpaper_set_render_scale`).

- Scaling: the protocol promises bars of the `background` colour. The engine's own modes clear
  with the scene's colour, which a client cannot set. (That is the statement of the colleague
  who wrote this part, from reading the engine; it was not drawn and looked at.) The agent's
  layers place the frame instead and the host is asked for frames of the scene's shape, which
  gives the promised picture on both engines with one piece of code.
- Flip and scale: the agent mirrors in its layer and asks for a smaller output. The picture is
  the same and the surfaces are smaller by the square of the scale, where the engine's render
  scale would keep full-size surfaces. **Not tried:** the engine's render scale with its MetalFX
  upscaling (`owe_set_metalfx_upscaling_enabled`), which may give a sharper picture at scale 0.5
  than the layer's plain enlargement, at the price of the full-size pool.

**The budget comes from the agent now.** `--footprint-budget` is given by the agent as two
thirds of its own limit for a scene host (README, "The host's own two limits and the client's
limit"). The default of 1024 MB stands when the host is started by anything else.

**A crash that the agent's new use of `resize` uncovered, and its fix.** A `set` with a scaling
mode other than `fill` sends a `resize` right after the `load` (the scene's size is only known
then). In the second full run of the agent's suite the host died there with a segmentation
fault (crash reports `driftglass-scenehost-wm-2026-11-18-131836.ips` and, from the test written
for it, `...-132035.ips`): the engine's render thread was in `DgOutputTextureFor`, making a
Metal texture for a surface, while the control queue was in the engine's shutdown, joining that
thread. Cause, in the host and not in the engine: `stopEngine` let the pool go (`FrameBoard.clear`)
*before* it shut the engine down, and the render thread is handed a surface as a plain pointer
(`acquire`) that it uses after the board's lock is released. A frame that was being started at
that moment used freed memory. Every unload, resize and second load had this window; the first
frames of a pool are the wide part of it, because each makes a texture. Fix: a cleared pool is
kept (`FrameBoard.retired`) until the engine's threads have been joined and its texture table
emptied (`releaseRetired`, the last step of `stopEngine`). Test
`aResizeRightAfterALoadNeverCrashesTheHost`: 60 rounds of load and resize at 240 frames per
second with a pool of 8 and the resize at twelve different delays, then ten rounds of load and
unload. Before the fix the host crashed in the first second of it (one run); after the fix it
passed (5.3 s). The 40 loads of the long-run test never hit it: they wait for frames in between.

Not verified in this increment: that a scene is quieter at a lower volume (no test listens);
what the playback rate does to sound, particles and scripts of a real scene (the synthetic
backdrop follows the clock, which is all the fixtures have); `setRate` and `setVolume` while
the host is paused beyond the request being accepted; the engine's own flip, scaling modes and
render scale, which stay unused.

## 10. Clicks: the mouse button of `pointer` (2026-11-28)

The finishing round of increment 4 forwards clicks on the desktop to a scene whose host lists
`buttons` in `hello.takes` (docs/02-architecture.md, "Clicks on the desktop"; SceneHostKit
README, "Optional parts"). This host has passed buttons to the engine since it was written
(`owe_scene_wallpaper_mouse_button`, button index 0, 1, 2, on a change of the bit mask) and had
never seen one. What was found by reading the engine at the pinned commit and by running it:

- The engine keeps the level of each button and the edges since the last frame, and on its
  render thread calls the scripts of the scene: `cursorDown` for the layer under the pointer at
  the press, `cursorUp` and then `cursorClick` at a release over the layer that took the press;
  a release elsewhere brings that layer its `cursorUp` and no click
  (`tests/mouse_input_test.cpp` of the engine says so in words; it is not part of our build).
- **Ran** (`ClickTests`, two tests, 1.4 s and 1.5 s): `dg-synthetic` with a script on the alpha
  of its tile that returns 0.25, then 0.75 once it heard `cursorDown`, then 1 once it heard
  `cursorClick`. With the pointer on the tile, `buttons` 1 makes the tile three quarters orange
  and `buttons` 0 fully orange (read from the frames: the red of the tile's middle goes from
  about 112 past 200 to 255). A press and release on the backdrop leaves it at a quarter. A press
  on the tile released on the backdrop leaves it at three quarters: a `cursorDown`, no click.
- So a property script (the form `"alpha": {"script": ...}` of a scene file) gets cursor events
  for its layer; no engine patch was needed, and `engine/patches`, `PROVENANCE.md` and `dist/`
  are as they were.
- `takes` now lists `buttons`, which is what lets the agent send one and watch the mouse button
  for a scene on this engine at all. The suite is 80 tests with the two new ones.
- Through the agent (its `ClicksEndToEndTests`): a click handed to the agent at the tile's place
  on the display turns the tile fully orange in a picture of the wallpaper window.

Not run: a real Wallpaper Engine scene with click scripts; a press and its release inside one
frame at a low frame rate (the engine keeps both edges, by its own test); buttons while the
scene is paused (the agent sends none then).

## 11. Increment 5, first half: the first real content (2026-11-28)

On 2026-11-28 the base installation of Wallpaper Engine (19 stock wallpapers) and one Workshop
scene arrived; a development copy of the library is `content/real/library` (git-ignored). It
holds 17 scenes. Everything before this section was proven on scenes of our own making. This
section is what the first half of "Scenes" of the increment 5 contract
(`docs/02-architecture.md`) found and did; the second half (the model scenes) continues from it.

Pictures are the evidence here. Mine are in `content/reports/scenes-a/` (git-ignored, on this
Mac only): `before/` is every scene with the host of this morning, `final/` with the host as it
is now, both the frame after 3 s at 1280x720, each with its log; `final/sheet-0N.jpg` puts
preview, before and now side by side. `content/reports/scenes-a-first-content/` is a whole
`tools/first-content.sh` pass with both hosts of the working tree (17 scenes drawn). Words:
**looked** means I opened the picture.

### 11.1 Seven engine patches (patch set 3, `a27c032+driftglass.3`)

`PROVENANCE.md` has the table; each patch file has a header. In the order they were found:

| Patch | Found on | What was wrong |
|---|---|---|
| 0007 | the two stock scenes whose `project.json` names no `type` | The engine's manifest reader called such a project "unknown" and the resolver refused it. Rule now: the kind follows from the extension of `file`, as in `Packages/WEKit` |
| 0008 | a flag drawn in grey; a retro poster, a neon scene and particles in their shaders' default colours | `usershadervalues` was not read at all |
| 0009 | a car scene whose load ended with "a layer has no shader" | A `//` comment inside a material |
| 0010 | a neon scene's sky in one flat colour | The quad of a `"fullscreen": true` layer was built in canvas pixels; a vertex shader that writes its position out as it comes needs it in clip space |
| 0011 | the same scene's terrain lit from the wrong side | `ddy` was translated negated (right for OpenGL, wrong for Metal) |
| 0012 | a coin sixteen times too wide in a pixel-art scene | A layer a script makes from a sprite-sheet model was sized by the sheet |
| 0013 | a combo property and a slider that did nothing | A script of handlers only (`applyUserProperties`, no `update`) on an effect-pass constant or on a member of `general` was never made |

Upstream's head (`efd8723`, 84 commits after the pin by `git rev-list --count
a27c032..upstream/main`; an earlier text here said 98) was fetched into the checkout as
`upstream/main` and read for each of these: none is solved there, nothing was ported.

How each was pinned down, where it was not obvious:

- **0008, values, not gamma.** The colour of a property goes to the shader as its numbers stand.
  Checked on the flag, on its green field: the property is `0.18 0.38 0.184`, and the field
  measures (25, 39, 25) a tenth in and a fifth down in the picture and (25, 39, 25) at the
  same place of the item's preview (the review's measurement; mine on another frame of the
  waving flag: (25, 40, 25) against (25, 37, 25)). Read as sRGB and linearised, 0.38 would be
  0.12 and the field a third as bright. (The first text here named the red of the star,
  (126, 11, 11) against (126, 13, 13). That colour is `1 0 0`, and 0 and 1 are the same under
  any curve: it proved nothing.) A bound constant with no value in the pass starts from the shader's declared default
  with as many lanes, so a property the project does not declare leaves that default
  (`wm-usershader`, right band).
- **0010, measured.** The fixture `wm-fullscreen` showed (128, 128, 128) at every pixel before
  the patch: the middle of the quad. The engine's own special case for the shader called
  `passthrough` (`shape.clip_space = image.material.shader == "passthrough"`, on passthrough
  cards) is untouched. The first form of the rule asked the vertex shader's source whether it
  names a matrix at all; the review showed that a switched-off branch or a comment answers
  that wrongly, and the rule now asks the translator's reflection of the compiled variant
  (section 13).
- **0011, measured.** `wm-ddy`: the texture coordinate of an upright layer grows downwards
  (the shared fixtures have always proven that: "row 0 is the top row"), so Direct3D's `ddy` of
  it is positive; the engine gave a negative one, in a layer's own pass and in an effect pass
  alike (tried both). The translator wrote `dfdy(-(x))` into the Metal text (seen in the stored
  program of the old build). The crate has `#![deny(warnings)]`: an unused helper is a build
  error. Its cache identity is now `11:naga-29.0.3-msl2.0-untransformed-dg1`; whoever changes
  the translator again must change that string again (`Renderer/Shader/src/identity.rs`), or
  stored programs of the cache directory are reused.
- **0013, found by measuring, not by reading.** Changing the combo of the vortex scene changed
  no pixel (mean difference 0.0 between its three modes), and a controlled run of the particle
  scene (one host, the slider set to 0, 5, 0, 5, 0, 5 a second apart) showed no effect of its
  glow slider. Probes of mine (`content/reports/scenes-a/probes/probe-bloom*`): a script with
  `update` on `general.bloomstrength` ran; one with only `applyUserProperties` never did, not
  even a `throw` in it was logged; and inside a script on a scene setting `typeof thisObject`
  was `undefined`. The gate is `wpscene::SettingIsDriven` ("a handler-only script drives
  nothing"), which is right for what it decides (a timeline still plays) and wrong as the
  reason not to make the program at all.

### 11.2 The host

- `SceneKindRule` (the rule of increment 5, with the words of a refusal) and `LenientJSON`
  (comments and trailing commas for `project.json`) in `SceneHostWMSupport`.
- `--post-processing enabled|ultra` (README). Found while looking for the glow of the particle
  scene: the engine's default quality is Wallpaper Engine's first-run preset, in which a scene
  that says `"hdr": true` is still drawn in 8 bits with the plain bloom. The switch is off by
  default and the agent does not pass it. What it costs at the full size was not measured.
- `hello.engineVersion` is `a27c032+driftglass.3`.

### 11.2a Tests and cost

`tools/swift-test.sh Packages/SceneHostWM`: 98 tests in 6 suites, 174 s (80 before). New:
`IncrementFiveTests.swift` (13 tests, one or more per patch, on fixtures of ours; every one of
them fails on the host of this morning: run once with `SCENEHOST_BUILD_DIR` pointing at the
stand's programs of commit b6d1cda, 29 failed expectations in 12 tests, and the thirteenth, the
post-processing switch, is refused by that host as an unknown argument), two more in
`SupportUnitTests.swift` (the kind rule, a `project.json` with comments), and
`RealLibraryTests.swift` (3 tests that walk `content/real/library` and are skipped without it:
every `.json` of the library is readable, every scene gets an answer and none is refused for
its kind, and a colour that a layer or particle material hands to a property changes the
picture while the scene runs). `engine/check-imports.sh`: no network and no process function
among the 1209 imported symbols of the debug binary (1189 before).

Cost at the full size (2560x1664, 30 frames per second, `scenehost-view --measure 10`, one run
each unless stated; the host of this morning is the stand's release build, the new one a debug
build of the host on the same optimised engine; a colleague's builds and tests ran meanwhile):

| Scene | Footprint before, now (MB) | GPU per frame before, now (ms) | Frames per second |
|---|---|---|---|
| `beach` (three runs each) | 153.6 to 153.8, 153.6 to 155.3 | 3.0 to 3.8, 3.2 to 4.7 | 30, 30 |
| `razer_bedroom` (three runs each) | 304.3 to 304.8, 304.5 to 305.5 | 5.3 to 6.0, 5.7 to 9.6 | 30, 30 |
| `ricepod` (three runs each) | 177.5 to 200.0, 200.0 | 2.2 to 2.4, 2.2 to 2.3 | 30, 30 |
| `deep_space` | 170.9, 170.8 | 3.0, 3.3 | 30, 30 |
| `dino_run` | 211.5, 211.9 | 9.6, 10.2 | 29.5, 29.5 |
| `razer_vortex` | 286.9, 287.7 | 1.4, 1.4 | 30, 30 |
| the Workshop scene | 228.1, 227.1 | 2.3, 2.4 | 30, 30 |
| `eagleflag` (picture changed) | 153.2, 153.3 | 2.3, 2.9 | 30, 30 |
| `neon_sunset` (picture changed) | 201.6, 201.9 | 6.0, 7.0 | 30, 30 |
| `retro` (picture changed) | 195.8, 195.8 | 3.9, 3.6 | 30, 30 |
| `shimmering_particles` (picture changed) | 266.6, 267.7 | 12.3, 12.4 | 30, 30 |

The footprints are the same. The GPU times of the scenes whose picture did not change differ
no more between the two hosts than between two runs of one host on this busy machine (the one
9.6 ms of `razer_bedroom` was followed by 6.8 and 5.7). No frame rate fell.

### 11.3 Census: how the 17 real scenes bind a user property to what is drawn

Counted with a script of mine over every `.json` of the 16 stock scenes and the unpacked
Workshop scene (`content/reports/scenes-a/census/census.py`). "Looked" in the last column
means a picture with the property given another value **with the load**
(`content/reports/scenes-a/m4`, `m6`). A change **while the scene runs** is proven by tests:
for `usershadervalues` and for scripts of handlers only on fixtures of ours, and for colours
bound through `usershadervalues` on the real scenes themselves (`RealLibraryTests`). The other
forms were not changed live on real scenes.

| Form | Where | Occurrences | State |
|---|---|---|---|
| `"usershadervalues": {"<property>": "<constant>"}` in a material pass | 9 scenes, 34 passes: materials of image layers, of models and of particle systems | 34 | patch 0008; before: ignored |
| `{"user": "<property>", "value": v}` on a constant in the `constantshadervalues` of an effect pass in the scene file | 2 scenes | 24 | the engine had it; looked (sliders of the vortex scene change the picture) |
| the same on an object's `visible` | 1 scene | 3 | had it; looked (score and rays switch off) |
| the same on an object's `color` | 1 scene | 1 | had it; looked (background colour of the particle scene) |
| the same on `instanceoverride.count` of a particle object | 1 scene | 2 | had it; looked (count 0.1 against 2) |
| the same on `general.bloomhdrstrength` | 1 scene | 1 | had it, but it only matters with `--post-processing ultra` (measured: 41 against 51 to 61 mean brightness for glow 0 against 5) |
| `{"user": {"name": "<property>", "condition": "<choice>"}, "value": b}` on an object's `visible` | 1 scene | 5 | had it; looked (the two styles of the particle scene) |
| a script with `applyUserProperties` and no `update` on an effect-pass constant (`thisObject.<constant> = ...`) | 1 scene | 3 | patch 0013; before: never run |
| the same on a member of `general` (`thisObject.bloomstrength = ...`) | 1 scene | 1 | patch 0013; before: never run. Proven on a probe with the real assets (a white box on black, the pixel beside it: 0, 7, 12 levels for the slider at 0, 2, 5; before the patch 9, 9, 9). On the real scene, inside one host 30 s after the load, slider at 0, 5, 0, 5, 0, 5: mean brightness 37.9, 48.1, 33.1, 31.9, 26.6, 34.9: higher at 5 than the mean of its neighbours each time, by 7 to 35 %, on a scene whose own brightness drifts as much; before the patch 43.7, 40.4, 40.0, 42.0, 44.1, 42.3 |
| the same on the `visible` of an effect (`thisObject.getMaterial(i).<constant> = ...`) | 1 scene | 1 | the engine makes this program (an effect's visibility script has the effect as its object); its effect on the picture was not isolated |
| a script with `update` and `applyUserProperties` on an object's `visible` (reads several properties) | 1 scene | 1 | had it; looked (level and character change) |
| `"shadername": "<constant>"` on a property in `project.json` | 1 scene (one of the two without a type) | 2 | not a binding by itself: the same scene's materials carry `usershadervalues` for the same constants |
| a property bound to a combo of a shader (`combos`) | none | 0 | does not occur in this content |

### 11.4 The 17 scenes

By folder name of the library. "As its preview" is a judgement by eye of `final/<name>.png`
next to the item's preview at 1280x720, 3 s into the scene.

| Scene | This morning | Now |
|---|---|---|
| `beach`, `deep_space`, `razer_bedroom`, `ricepod`, the Workshop scene `9000000119` | as their previews | unchanged |
| `dino_run` | as its preview, except that every coin was a block sixteen times too wide (it happened not to be in the frame of the first report) | coins at their size (0012); level, character, score and rays follow their properties |
| `razer_vortex` | as authored; its mode combo did nothing | unchanged at the default mode; the three modes differ (0013) |
| `eagleflag` | grey | red, green and white as its preview (0008) |
| `neon_sunset` | flat blue sky, dark blue terrain | as its preview: dark sky with a glow at the horizon, magenta terrain with blue lines (0008, 0010, 0011) |
| `retro` | cream background, the default of its shader | **khaki background**: the project's own default for `schemecolor` is `0.72 0.64 0.42`, and its material hands that property to the shader (0008). With `schemecolor` at the shader's default `0.95 0.85 0.7` the picture is this morning's, pixel for pixel in kind (`m6/retro-cream.png`). The preview was made with a lighter colour than the project's default. This is the one scene whose picture moved away from its preview, by the rule |
| `shimmering_particles` | grey discs | orange and olive discs: the two colours of its properties (0008). **Dim at 3 s**, bright and dense like the preview at 30 s (`m4/sheet-30s.jpg`): all 200 particles are born in the first five seconds of the 50 s prewarm and are near the end of their 48 to 70 s when the scene starts. Whether Wallpaper Engine starts as dim is not known. The preview's pink needs another `schemecolor` (shown with pink and yellow in the same sheet) |
| `fantasticcar` | refused ("a layer has no shader") | loads, 4 of 4 objects built, **draws black** (0009 got it past its material) |
| `audiophile`, `techno` | refused for having no type | recognised as scenes (0007); the load fails with "the scene has no image, model, text or particle object that is shown" |
| `arsenal` | black | black |
| `demon_core` | one flat grey | one flat grey |
| `dna_fragment` | black, 1 of 6 built | black, 1 of 6 built |

### 11.5 For the second half: what stops the model scenes next

- **`audiophile`, `techno`: their objects have no `id`.** The scene files are the old
  hand-written form: `{"model": "models/x.mdl"}`, with `"skin"` and `"reflected"` here and
  there, no `id`, no `name`. `PlanEntries` in `WPSceneParser.cpp` skips every image, model and
  particle entry without an id (`if (! has_id) plan.admission = Admission::Skip`), so nothing is
  admitted and the host reports 0 of 0. After that: their models are MDL 4 and 23, and their
  shaders read the audio spectrum.
- **`dna_fragment`: MDL version 4** ("model ... has the unsupported MDL version 4", five
  objects); the one object that is built is its particle system.
- **`arsenal`, `demon_core`, `fantasticcar`: MDL 14 is read** ("MDL version 14, 6 meshes, no
  skeleton") and every object counts as built, yet nothing of the models is on the picture.
  It is not MDL 14 as such and not the camera path: `ricepod` (MDL 14, a camera path, shaders
  of its own) and the two models of `neon_sunset` draw. What differs was not looked into:
  `arsenal` uses the stock shader `generic` with two point lights; the other two have shaders
  of their own.
- The four patches that touch `WPSceneParser.cpp` (0008, 0010, 0012, 0013) are small and
  marked "Driftglass patch 00NN". `RegisterDrivenMaterialConstants` now takes the material's
  script object as a last argument; only `BuildEffect` passes one. A model's materials go
  through the same function without it, so a script of handlers only on a model's constant is
  still not made (none of the 17 scenes has one).
- `usershadervalues` on the model scenes cannot be judged until they draw: the materials of
  `demon_core`, `dna_fragment`, `fantasticcar`, `audiophile` and `techno` all use it.
- The real-library test for colours (`RealLibraryTests`) skips a scene whose frame is one flat
  colour and looks only at image layers and particle systems; when the models draw, widen it.

### 11.6 Working on the engine: what I would have liked to know

- `engine/build-engine.sh` resets the checkout. For incremental work the kept scripts of the
  audit still do: `tools/with-build-lock.sh vendor/_build/WallpaperMachine/configure-engine.sh`
  once (it makes `engine-build/`), then
  `tools/with-build-lock.sh vendor/_build/WallpaperMachine/build-engine.sh wescene-renderer`
  (20 to 50 ninja steps after an edit, under a minute), `install-dist.sh`, and
  `rm Packages/SceneHostWM/.build/debug/driftglass-scenehost-wm` before `swift build`: SwiftPM
  does not see that a static library changed. The shader crate is separate:
  `build-shader.sh`, then copy `cargo-target/release/libwm_shader.a` into `dist/lib`. After
  this `--check` still answers "matches" although `dist/` holds unsaved work: only the full
  script makes it true again.
- To cut a patch against the state after the patches before it, I committed that state inside
  the checkout (a third-party clone; the commits are thrown away by the next full build) and
  took `git diff --cached` after each matter. Text before the first `diff --git` line of a
  patch file is ignored by `git apply`: that is where the headers are.
- A scene in which nothing moves publishes one frame. A test of such a fixture waits for one
  frame or for a condition on the newest frame, never for N frames; a change of a property is
  what brings the next frame (`IncrementFiveTests`, `frame(in:where:)`).
- Without an assets folder there is no bloom (its materials are stock files). A fixture that
  needs exact colours with the real assets says `"bloom": false`.
- `tools/engine-compare.py` and `tools/first-content.sh` take their programs from
  `vendor/_build/stand/bin` (a commit). `DRIFTGLASS_STAND_BIN=<folder>` points them at other
  builds, for example a folder of links to the debug hosts of the working tree.
- The viewer cannot set a property while a scene runs; for that a test (or a temporary one)
  through `SceneHostClient` is the tool. Particle scenes differ from load to load, so a
  property's effect on them has to be measured inside one host.

## 12. Increment 5, second half: the model scenes (2026-11-28)

The second half of "Scenes" of the increment 5 contract. It started from section 11.5: six of
the 17 real scenes drew nothing useful, all of them scenes of 3D models. It ends with all 17
drawing; what each draws is in 12.4. Five more engine patches, 0014 to 0018 (the version stays
`a27c032+driftglass.3`: it names the patch set of this increment).

Pictures are the evidence, again. Mine are in `content/reports/scenes-b/` (git-ignored, on
this Mac only). `final/` is every scene at 3 s, 20 s and 60 s with the host as it is now
(`final/f90`, `f600`, `f1800`, each picture with its log) and `final/sheet-1.jpg` to
`sheet-6.jpg`, one row per scene: preview, 3 s, 20 s, 60 s. `m1` to `m6` are the steps on the
way, `probes/` the modified copies of scenes that pinned a cause down. **Looked** means I
opened the picture.

### 12.1 One cause for six scenes, and four more

| Patch | Found on | What was wrong |
|---|---|---|
| 0014 | the three scenes that loaded "completely" and were black or one flat colour, and the three behind them | Their scene files name no `orthogonalprojection` at all. The engine read that as a canvas of 1920 by 1080 pixels; the model, a few units large, lay inside one pixel of it. A missing member now means what `null` means: a 3D scene seen through its camera |
| 0015 | the two scenes without a type | Their objects state no `id` (`{"model": "models/x.mdl"}`), and the plan of the object list skipped such entries. They get ids now |
| 0016 | a helix, bars and a floor | MDL version 4. Also the skins of a model: the header's second word counts the material names of each mesh, and an object picks with `"skin": n` |
| 0017 | a car's tiled floor that was not there | A shader that declares `uniform mat3 g_ModelMatrix;` got the engine's sixteen floats, four of them written over the next uniform |
| 0018 | going through the loads | An object the parser draws with a gap counted as built, with no issue |

How each was pinned down:

- **0014, by the census.** Section 11.5 looked for the difference among the MDL 14 scenes in
  shaders and lights. It is one line of the scene file: the two MDL 14 scenes that drew say
  `"orthogonalprojection": null`, the three that did not say nothing, and so do the three
  that failed earlier for other reasons (a table of all 17 is in 12.4). Every 2D scene of the
  library states a width and a height. The engine's own comment describes `is_ortho` as
  "`orthogonalprojection` present and not null"; its default for a missing member said the
  opposite. After the one change three scenes drew their models (`m1/sheet.jpg`).
- **0016, by reading the files.** A script of mine parsed all eight version 4 files of the
  base installation with the layout in the patch header; each ends exactly at its last byte
  (the same model exists in the library once as version 4 and once as 14: the newer file is
  one zero byte longer). One file has a header word of 2 and two material names, and the one
  object that uses it says `"skin": 1`. Whether a file with several meshes lists its names
  mesh by mesh (as the patch reads) or skin by skin cannot be told from these files: all
  eight have one mesh. MDL 23 needed nothing: the engine read it, and the scene that carries
  it only lacked 0014 and 0015.
- **0017, by probes.** The car scene drew everything but its floor (`m3/fantasticcar.png`).
  A copy of the scene with the floor's fragment shader replaced by one colour showed no
  pixel of it (`m3/probe1`), not without the dome either (`m3/probe2`); with culling off it
  appeared as a sliver through the car (`m3/probe3/car1.png`): the geometry was wrong, not
  the depth or the blending. The floor's vertex shader is the only one that declares the
  model matrix with three columns. After the patch: `m4/fantasticcar.png`, tiles and the
  mirror image of the car.
- **Reflection** (`_rt_Reflection`, the objects marked `"reflected": true`) needed nothing:
  the engine draws the mirrored scene into that target once a model's material samples it.
  An object that does not state `reflected` is mirrored too in this engine; the two old
  scenes mark only some of their objects. What Wallpaper Engine does with the unmarked ones
  is not known here (12.5).
- **Lights.** The stock shader for models reads four legacy lights (`g_LightsPosition`,
  `g_LightsColorRadius`), the ambient and the skylight colour. The engine fills them; a
  fixture pins the ambient colour and colour times intensity of a point light. The dark rim
  around the lit floor of the pistol scene is its own baked lightmap (looked at the picture
  file that lies beside the texture: `m5/arsenal-lm.jpg`).

### 12.2 Audio response without audio

Two of the 17 scenes read the audio spectrum in a shader that is in use (bars whose height is
the level of their band, a core whose spikes grow with it; the engine marks exactly these
two, `final/f90/*.log`). The engine has no audio input: the spectrum is
what a host pushes in, this host pushes nothing, and the arrays are zero. Such a scene is not
refused and has no issue; it draws its resting state (bars of no height, short spikes), and
the host says so once per load: the engine reports that the scene reads the spectrum
(`owe_scene_wallpaper_set_audio_requirement_callback`), and the note "the scene responds to
sound ... is given silence and draws its resting state" goes into `loaded.diagnostics`, or
into a `log` event of level `info` when the engine's mark comes after the load report.

That the bars scene is otherwise whole was checked on a copy whose vertex shader was handed a
made-up level instead of the spectrum (`m4/probe-audio/audio1.png`): bars, their mirror image
in the floor and the clouds, as its preview. Nothing of that copy is in a test.

### 12.3 Honest loads

- Patch 0018 and `LoadReportBuilder`: an object drawn with a gap is an issue with its id and
  the engine's words ("object 6 (sampler) is drawn without a part of it: render target
  '_rt_NoSuchPicture' is not registered, leaving the texture slot unbound"). `EngineLoadCounts`
  has `objectsIncomplete`; when the engine's count is higher than the lines the host found,
  an issue says so without naming the object.
- A material file a model names and that is missing, or a shader that does not exist: the
  model is not built, and the file is an issue of its object ("material not found:
  materials/x.json", "shader not found: shaders/x.vert"). Beside another object that is
  built the load succeeds ("1 of 2 built"); alone it fails as "the scene produced nothing:
  none of its 1 drawable object(s) could be built (material not found: ...)". (The first
  text here said that the engine's probe fails the whole load with "a layer has no shader";
  that wording never appears for a model. Corrected after the review, which ran both cases;
  run again here on its probes.)
- An MDL version the engine does not read: "model ... has the unsupported MDL version 9" as
  an issue of that object, the other objects are built (tested).
- Went through the logs of all 17 scenes at 3 s (`final/f90/*.log`): no engine error line in
  any of them, every scene "N of N built", no issue, no unresolved file. And through the
  pictures: none is one flat colour (`RealLibraryTests`, which now fails if a real scene
  loads as a success and shows one flat colour at 1, 2 and 3 s).

### 12.4 The 17 scenes

"Canvas" is what the scene file says about `orthogonalprojection`. The judgement is by eye, of
the row of the scene in `final/sheet-N.jpg` (preview, 3 s, 20 s, 60 s at 1280x720).

| Scene | Canvas | Before this half | Now |
|---|---|---|---|
| `arsenal` | nothing | black | two pistols, a knife and cartridges on a plank floor in a pool of light, the camera moving along its path; as its preview (0014) |
| `audiophile` | nothing | load failed, nothing to draw | green clouds over a mirror floor and the bars lying flat: the resting state (0014, 0015, 0016, 0017). The preview shows the bars standing, in yellow: sound, and another colour than the project's default |
| `beach` | 1920 x 1080 | as its preview | unchanged |
| `deep_space` | 1920 x 1080 | as its preview | unchanged |
| `demon_core` | nothing | one flat grey | a dark red spiked core in yellow and orange fire with sparks; as its preview, with shorter spikes: they grow with the sound (0014) |
| `dino_run` | (2D) | as its preview | unchanged: coins at their size at 20 s and 60 s, in the pixel grid of the scene |
| `dna_fragment` | nothing | black, 1 of 6 built | the glass helix, two light curves, the dotted green background and motes; as its preview (0014, 0016). The helix stands left of the middle at all three moments; the camera looks beside it by the scene file |
| `eagleflag` | 2200 x 1080 | as its preview | unchanged |
| `fantasticcar` | nothing | black with a speck | the car in its dome on the tiled mirror floor with its shadow (0014, 0017). **Not yet as its preview at the end of this half:** the car had no glass, no window panes and no cover over the headlight. The review found it; patch 0019 drew it (section 13) |
| `neon_sunset` | null | as its preview | unchanged |
| `razer_bedroom` | 3840 x 2160 | as its preview | unchanged |
| `razer_vortex` | 3840 x 2160 | drawn | unchanged. The contract's table calls its logo layer missing: it is there, 219 of 3840 canvas pixels wide in the middle (73 pixels at 1280), in the colour of the moment (`m4/vortex.jpg`); the preview is a close-up of it. The hue runs through the colours: purple at 3 s, yellow-green at 20 s, blue at 60 s |
| `retro` | 2520 x 1080 | khaki background | unchanged (11.4) |
| `ricepod` | null | as its preview | unchanged |
| `shimmering_particles` | 5760 x 1080 | orange and olive discs | unchanged: dim at 3 s, bright at 20 s, dim again at 60 s (12.5) |
| `techno` | nothing | load failed, nothing to draw | the blue hexagon sphere with yellow and white seams, glow and rays; as its preview (0014, 0015) |
| the Workshop scene `9000000119` | (2D) | as its preview | unchanged |

The colour properties of the model scenes work, given with the load (`m6/sheet.jpg`: a blue
car with white stripes and gold rims in an orange dome, a green core in cyan, red seams with
green accents, a magenta helix) and changed while the scene runs (`RealLibraryTests`, which
now reads the materials of models too).

### 12.5 Not verified, and what differs from the previews

- **No reference renderer.** Everything is judged against the item's preview and the format's
  own numbers. A preview is a picture its author chose: several are square close-ups, three
  were made with other colours than the project's defaults (`retro`, `audiophile`,
  `shimmering_particles`), two with sound.
- **`shimmering_particles` pulses.** Its 200 large motes are born within five seconds (rate
  40, at most 200) and live 48 to 70 s, fading out over the second half of their lives; the
  system starts 50 s into its own time. So the scene is dim at its start, bright around 20 s
  and dim again around 60 s, each generation a little more spread than the one before.
  Whether Wallpaper Engine starts as dim was not found out.
- **`reflected`.** This engine mirrors an object that does not say `"reflected"`; the two
  hand-written scenes that use a mirror floor mark only some objects. If Wallpaper Engine
  leaves the unmarked ones out, their mirror images (clouds, a glow, a shadow) should not be
  in the floor. Not decided from the previews.
- **Sound.** What the two scenes look like with a spectrum: only the probe of 12.2, for one
  of them.
- **A version 4 model with several meshes and several skins**, a version 4 model with a
  skeleton, versions 5 to 12: no file seen. The first is read mesh by mesh, the second and
  third are refused by name.
- **0017 for a vector** declared narrower than its value (`uniform vec3` for a value of four
  floats): the same rule by construction, no fixture.
- **0018's other marks** (an unresolved layer picture, a puppet that cannot be used, a
  texture channel, a shadow caster): read, not run; the fixture exercises the unbound render
  target and the model without a material.

### 12.6 Tests and cost

`tools/swift-test.sh Packages/SceneHostWM`: 113 tests in 7 suites, 175 s (98 before). New:
`ModelSceneTests.swift` (13 tests on scenes the tests write themselves, model files included:
the camera of a scene that names no orthogonal projection; depth between two models; objects
without an id, alone and beside one with an id; MDL 4, 14, 17 and 23; skins; an unknown
version, a version 4 file that goes on, and one that counts no material, each an issue of its
object; a `mat3` before the view projection, and what it holds; the ambient colour and a point
light; the audio spectrum at silence with the note; an object drawn with a gap; a model
without a material), one more in `SupportUnitTests.swift` (the issue of an incomplete object
from numbers and log), and in `RealLibraryTests.swift` one more test (no real scene that
loads as a success shows one flat colour) and the colour test widened to the materials of
models. Run against the host of this morning (`SCENEHOST_BUILD_DIR=vendor/_build/stand/bin`),
12 of the 13 model tests fail (23 failed expectations); the thirteenth, the model without a
material, was a failed load before too, for the probe's reason.

Cost at the full size (2560x1664, 30 frames per second, `scenehost-view --measure`, the debug
host on the optimised engine against the stand's release host of commit b6d1cda; the owner was
working at the Mac, WindowServer at 46 % of a core, so one run of GPU time says little). The
first three columns are the agent's figures of this morning
(`content/reports/pass-041-check/SUMMARY.txt`, the 0.4.1 bundle, 2559x1664); "now" is one run
of 10 s (`content/reports/scenes-b/cost.out`).

| Scene | This morning: fps | MB | GPU ms | Now: fps | MB | GPU ms |
|---|---|---|---|---|---|---|
| `arsenal` | 30.3 (black) | 212 | 2.0 | 30.0 | 224 | 5.1 |
| `audiophile` | refused | | | 30.0 | 249 | 4.6 |
| `beach` | 30.0 | 144 | 3.2 | 30.0 | 136 | 4.1 |
| `deep_space` | 30.0 | 164 | 3.4 | 30.0 | 151 | 4.8 |
| `demon_core` | 30.0 (one colour) | 202 | 2.0 | 30.0 | 217 | 7.3 |
| `dino_run` | 30.2 | 253 | 8.1 | 28.8 | 209 | 19.2 |
| `dna_fragment` | (mirage) | | | 29.9 | 200 | 3.0 |
| `eagleflag` | 30.1 | 141 | 2.0 | 30.0 | 134 | 3.9 |
| `fantasticcar` | refused | | | 30.0 | 245 | 2.5 |
| `neon_sunset` | 29.9 | 194 | 5.2 | 29.9 | 220 | 6.5 |
| `razer_bedroom` | 29.8 | 249 | 5.3 | 29.9 | 365 | 8.6 |
| `razer_vortex` | 30.0 | 301 | 1.5 | 30.0 | 296 | 2.2 |
| `retro` | 29.8 | 184 | 4.0 | 30.0 | 196 | 4.4 |
| `ricepod` | 30.0 | 187 | 2.1 | 30.0 | 212 | 3.5 |
| `shimmering_particles` | 29.7 | 280 | 13.0 | 29.9 | 302 | 18.4 |
| `techno` | refused | | | 30.0 | 200 | 4.3 |
| the Workshop scene | 30.0 | 184 | 2.1 | 30.0 | 176 | 5.0 |

Read alone, that table says that everything became slower. It did not (and the 28.8 frames
and 19.2 ms of `dino_run` are one bad run: the next one in the same file has 29.7 and 8.8):
the same minutes measured the host of this morning just as high (`cost.out`, the lines "old": `beach` 3.5,
`deep_space` 2.7, `dino_run` 10.5, `eagleflag` 6.6, `razer_bedroom` 7.0 with 367 MB,
`shimmering_particles` 14.0, the Workshop scene 4.1). So the scenes that looked suspicious
were run again old, new, new, old, twice each, six seconds a run
(`content/reports/scenes-b/cost-ab.out`):

| Scene | GPU ms of the four runs, this morning's host | The host now | Footprint, both |
|---|---|---|---|
| `beach` | 3.80, 3.55, 3.88, 3.33 | 3.31, 3.35, 3.32, 3.78 | 153 to 155 MB |
| `deep_space` | 3.60, 3.30, 3.24, 3.73 | 3.17, 3.50, 3.21, 3.76 | 170 to 171 MB |
| `razer_bedroom` | 7.80, 9.24, 8.36, 9.15 | 9.05, 8.96, 8.97, 9.05 | 434 to 436 MB |
| `shimmering_particles` | 12.75, 12.36, 12.04, 13.19 | 12.53, 11.91, 13.72, 13.05 | 298 to 303 MB |
| `dino_run` | 10.44, 8.58, 9.08, 9.21 | 10.20, 10.34, 9.79, 10.15 | 212 to 215 MB |
| `dino_run` with `god_rays` off (six runs) | 3.91 to 4.03 | 3.85 to 4.18 | |

Four of them are the same within their own spread; the frame rate is 29.9 to 30.0 in every
run of both hosts, 29.7 to 29.9 for `dino_run` in both. `dino_run` takes about a millisecond
more with its light shafts on (middle run 10.2 against 9.1) and the same without them: the
shafts are the effect whose constants a script sets per level, a script the engine did not
run before patch 0013 of the first half. It is a picture that changed by the rule, not a cost
of the second half, whose patches touch no 2D scene (0014 and 0015 change nothing for a scene
that states its canvas and its ids, 0016 is the model reader, 0017 only shortens a copy, 0018
counts while parsing).

The footprint of one scene differs between runs by more than between hosts (`razer_bedroom`:
365 MB in one batch, 435 MB in the next, in both hosts alike; 304 MB in the first half's
runs): this Mac is under memory pressure and the figure includes what the system compressed.
The six scenes that are new take 200 to 250 MB and 2.5 to 7.3 ms.


### 12.7 Working on the engine: additions to 11.6

- `install-dist.sh` of the audit copies `DriftglassOutput.h` and not `DriftglassReport.h`.
  After a change of the report header copy it into `dist/include/Engine/Platform/Apple`
  yourself, or the host does not see the new member (the full `engine/build-engine.sh`
  copies both).
- To cut patches in order: `git reset --soft dg-0018` inside the checkout (the tag of the
  state after the last patch; the working tree is that state after a full build), edit,
  then for each matter `git add -A`, `git diff --cached` under a header into
  `engine/patches/00NN-<what>.patch`, commit and tag `dg-00NN`. Two matters in one file: put
  the later one's lines aside, cut the first, put them back.
- A probe is a copy of a scene in a scratch folder with one thing changed (a fragment shader
  that writes one colour answers "is this mesh drawn at all, and where"). `cp -c -R` makes
  the copy for free; it stays under `content/`, which git ignores.
- `scenehost-view` runs in real time: the frame at 60 s takes a minute. Three hosts side by
  side draw all 17 scenes at three moments in about eight minutes.
- GPU time per frame on this Mac depends on what else is on the screen. Compare two hosts
  only in interleaved runs (old, new, new, old), several times.

## 13. The review of the scene work of increment 5, and what was done (2026-11-28)

A reviewer drew all 17 scenes again at 3 s, 20 s and 60 s, wrote scenes, shaders and model
files of its own, and returned six findings: one high, one medium, four low. Each was
reproduced before anything was changed, on the reviewer's own small scenes
(`content/reports/scenes-review/probes`, git-ignored, on this Mac only). My pictures and logs
are in `content/reports/scenes-fix/` (git-ignored): `repro/` before and after on the
reviewer's probes, `final/` every scene at the three moments with the host as it is now
(`final/sheet-1.jpg` to `sheet-6.jpg`: preview, the frame before this stage, 3 s, 20 s,
60 s; `final/car-closer.jpg`), `logs/` the builds and the test runs.

### 13.1 The findings

| Finding | Reproduced | What was done | Test |
|---|---|---|---|
| **High. A blended mesh of a model that the file lists before an opaque mesh was not on the picture**: the glass of a stock car, the second of six meshes and the only one with `"blending": "translucent"`. Both halves had called the scene "as its preview" | The reviewer's model of two meshes, near square blended and listed first: centre pixel (255, 0, 0), the far colour alone; listed last: (128, 128, 0) (`repro/order-translucent-first-v14.png`, `-last-`) | Engine patch 0019: the meshes of a model object that do not blend are drawn first, the ones that blend after them, each group in file order, in the mirrored pass too. The engine's rule that a blended draw tests the depth and writes none (after Wallpaper Engine's device) is untouched. Both probes now give (128, 128, 0); the car has its window panes and the cover over its headlight at 3 s and 20 s | `theMeshesOfAModelThatBlendAreDrawnAfterItsOtherMeshes` (translucent and additive, both orders), `aBlendedMeshBehindAnOpaqueOneStaysHidden` |
| **Medium. Patch 0010 decided by the word "Matrix" anywhere in the vertex shader's text** | Three copies of `wm-fullscreen`: the fixture gives a gradient, corners (2, 4, 128) and (253, 251, 128) at 640x360; the transform inside `#ifdef TRANSFORM` and a comment that names the uniform both give (127, 127, 128) everywhere, with "load ok, 0 issues" | The patch asks the shader translator's reflection of the compiled program instead (below). All three give the gradient | `theQuadOfAFullscreenLayerFollowsTheShaderVariantThatIsCompiled`: five forms of the shader |
| Low. Patch 0014 did not reach a scene file without a `general` block; `"orthogonalprojection": false`, `7` or `"yes"` loaded as a canvas without a word | Not run before the change; read in the source (the defaults of the structure said "canvas") and taken from the reviewer's runs | The defaults of the structure say "no canvas". A member that is neither null nor an object is still a canvas of 1920 by 1080 and now an issue of the load: the engine logs "scene file: general.orthogonalprojection is neither null nor an object (boolean); a canvas of 1920 by 1080 is assumed", and `LoadReportBuilder` makes an issue of every error line that begins "scene file: " | `aSceneFileWithoutAGeneralBlockIsSeenThroughItsCameraToo`, `anOrthogonalProjectionThatIsNeitherNullNorAnObjectIsAnIssue`, `aSceneFileMemberTheEngineReplacesByAnAssumptionIsAnIssue` |
| Low. A `dependency` that is a negative or fractional number made a preset of a project that WEKit lists as a scene | Read in the four places (both hosts, the engine, the stand), against `Project.identifier` of WEKit | One rule in all four: text that is not blank, or a whole number that is not negative (`SceneKindRule.namesDependency` in both hosts, `NamesDependency` in patch 0007, `names_dependency` in `tools/engine-compare.py`) | `aDependencyIsTextOrAWholeNumberThatIsNotNegative` in both packages, `aDependencyThatNamesNothingLeavesTheProjectAScene` (through the host and the engine) |
| Low. A model with vertex positions that are not numbers loaded "1 of 1 built, 0 issues" and drew nothing | Not run before the change; the reviewer's probe `honest/nan-model` now answers "1 of 2 built" with the issue "object 2 (nanmodel) was not built: model 'models/b.mdl': none of its 4 vertex position(s) is a finite number, nothing of it can be drawn" | Engine patch 0020, in the loader of a model object and not in the model reader: a model none of whose positions is finite is not built; one with some such vertices is drawn as far as it goes and is an issue ("drawn without a part of it"). The reviewer proposed to refuse the mesh in the reader. That reader also reads the puppets of image layers, and a file with one such vertex is still drawn by Wallpaper Engine as far as anyone here knows: refusing it whole could take a picture away that is there today | `aModelWhoseVerticesAreNowhereIsNotBuiltAndOneWithSomeIsAnIssue` |
| Low. Four statements of these notes and of the reports that the runs do not bear out | Each checked: the two cases of a missing material and shader run again on the reviewer's probes; the green of the flag measured; `git rev-list --count a27c032..upstream/main` is 84 | Corrected where they stood: 12.3 (a missing material or shader of a model), 11.1 (the evidence for raw colour values; the commit count), `PROVENANCE.md` (the count). The fourth is in a report, not here: the mirage host refuses four of the model scenes, the car too, not three | |

**0010, how the variant is asked.** The translator (`Renderer/Shader/src/reflect`) already
writes two facts into the reflection of every program it compiles, with the combos of the
pass applied: `vertex_position`, the proven source of the clip-space position (`{"input":
"a_Position"}`, or with `"matrix": "g_ModelViewProjectionMatrix"`), and `read_uniforms`, the
uniforms anything the program produces can depend on. The parser has the reflection as soon
as the material is loaded (`SceneShader::rust_reflection_json`). So: position proven without
a matrix, clip-space card; proven with a matrix, the card in canvas pixels; not proven, the
clip-space card only when no matrix (a block member of more than four scalars) is among the
uniforms read. Seen on the real content with a cache folder
(`repro/cache-neon`): the sky of the neon scene and the stock `passthrough` shader both
report the position input alone, although the text of `passthrough` names the matrix.
**The limit that is left:** a program whose position the translator cannot trace and that
reads a matrix in its fragment stage only keeps the canvas-sized card. No scene here has one.

### 13.2 Not done, and why

- **Opaque objects first for the whole 3D scene** (the reviewer's "better"). The objects of a
  scene are drawn in the order of the scene file, and sorted by depth where a scene says
  `transparentsorting`; the engine's sources give both as Wallpaper Engine's own behaviour.
  A blended mesh of one model is therefore still painted over by an opaque object that the
  file lists later and that lies behind it on the screen. In the car scene the glass is
  drawn before the floor: where the floor would be seen through a pane, the pane would be
  lost. I saw no such place in the pictures of the three moments, of this scene or of the
  other sixteen; the model files were not scanned for it. What Wallpaper Engine does there
  is not known here; changing the order of objects on a guess could move scenes that are
  right.
- **A model whose positions are finite and absurd** (1e30), or whose layout word was
  overwritten so that other numbers are read as positions: still "built" and invisible.
  Nothing in such a file says that it is wrong. The agent's picture check
  (`picture-check`) is what sees a scene that draws nothing.
- **An `orthogonalprojection` object without a size** (`{}`) is a canvas of 1920 by 1080
  without an issue: an object is a canvas by the format, and the engine's own default size
  for it stands.

### 13.3 The 17 scenes at the end of this stage

All 51 runs (17 scenes at frames 90, 600 and 1800, 1280x720, three hosts side by side) ended
with exit status 0, "N of N built", no issue and no engine error line
(`content/reports/scenes-fix/logs/walk-final.out`). Looked at all six sheets. Against the
frames the reviewer drew before this stage, the mean difference is under 1 level of 255 for
every scene but four: the car (1.0 to 2.2: its glass), the neon scene (2.2 to 2.8: the
terrain scrolls and the two runs are not at the same instant), the pixel-art scene at 60 s
(5.0: other coins in flight) and the particle scene (random).

| Scene | What the wm host draws now | Against its preview |
|---|---|---|
| `arsenal` | two pistols, a knife and cartridges on planks in a pool of light; a close view at 60 s | as its preview |
| `audiophile` | green clouds over a mirror floor, the bars a thin line at the horizon | the resting state at silence; the preview has standing bars (sound) in yellow |
| `beach` | palms over a hazy bay | as its preview |
| `deep_space` | the galaxy | as its preview |
| `demon_core` | the dark red spiked core in yellow and orange fire, the camera moving | as its preview, with shorter spikes (sound) |
| `dino_run` | moon, mountains, forest, the character and the score; coins of their size at 20 s and 60 s | as its preview |
| `dna_fragment` | the glass helix with two light curves, dotted green background, motes | as its preview; the helix stands at a quarter of the width, by the scene's own camera |
| `eagleflag` | red star, white eagle and stripes, green field | as its preview |
| `fantasticcar` | the red car with black stripes in its dome on the tiled mirror floor, with its shadow and **its glass: milky windscreen and side panes over the seats, a pane over the headlight**; a close view of the wheel at 60 s | as its preview in everything but the headlight, which is a light grey pane here and a white glow there. The glass shader's highlight (power 50, strength 5) depends on the angle of view, and the preview was taken from another one; not pinned down further |
| `neon_sunset` | striped sun, dark sky with a teal glow, magenta terrain with blue lines, pink grid | as its preview; the sun is about a fifth smaller against the height of the frame (the reviewer's measurement; no cause known) |
| `razer_bedroom` | the room with its cycling neon colours | as its preview, smaller in the frame |
| `razer_vortex` | dark tiles with coloured edges around the logo; the hue cycles (purple, yellow-green, blue) | the preview is a close-up of the logo in green |
| `retro` | stripes and dots on a khaki background | the preview's background is cream: the project's own default colour gives khaki (11.4). Still the one scene that moved away from its preview |
| `ricepod` | the ship over the planet with its three jets; a close view at 60 s | as its preview |
| `shimmering_particles` | orange and olive discs, dim at 3 s, bright at 20 s, dim at 60 s | the preview is pink and bright (another colour than the default; 12.5) |
| `techno` | the blue hexagon sphere with glowing seams, yellow and white accents, glow and rays | as its preview |
| the Workshop scene `9000000119` | the star over the clouds at dusk | as its preview |

### 13.4 Patches, tests, cost

- Twenty patch files. Changed in place: 0007, 0010, 0014 (their headers say what the review
  changed). New: 0019, 0020. The files 0009, 0012, 0013, 0015, 0016 and 0018 were cut again
  from the same changes (other line numbers and index lines, the same added and removed
  lines), so that every file applies without an offset. `hello.engineVersion` stays
  `a27c032+driftglass.3`. The twenty files applied in order to an archive of the pin give the
  tree of the checkout, file for file; the full `engine/build-engine.sh` ran after the last
  file was cut, and `--check` answers "matches commit a27c032 and the 20 patches".
- `tools/swift-test.sh Packages/SceneHostWM`: 122 tests in 7 suites, 175 s (113 before): five
  more in `ModelSceneTests.swift`, two in `IncrementFiveTests.swift`, two in
  `SupportUnitTests.swift`. `Packages/SceneHostMirage`: 47 tests (46 before).
  `Packages/SceneHostKit`: 142, untouched by this stage.
- Whether each new test fails on the engine before this stage was shown for two of the
  matters only, by the probes above (the order of meshes, the fullscreen shader). For the
  others (no `general` block, positions that are no numbers, a negative `dependency` in the
  engine) the engine of before was not kept; the reviewer's runs are the evidence.
- Cost: nothing in the frame changed but the order of six draws of one model. The car at
  2560x1664, two runs of 8 s: 30.0 frames per second, 210 to 213 MB, 3.1 ms of GPU time per
  frame (`content/reports/scenes-fix/cost`). The other scenes were not measured again; their
  pictures are the reviewer's within a level.

### 13.5 Working on the engine: one more way to cut patches

To change a patch that is not the last one: `git reset dg-0018` in the checkout (after a full
build the working tree is that state), edit, commit each change with `git commit
--fixup=dg-00NN` (or as a new commit for a new patch), then `git rebase --autosquash
dg-base-0006`, which needs no editor since git 2.44. Each commit above `dg-base-0006` is then
one patch; `content/reports/scenes-fix/cut/recut.sh` (on this Mac only) writes every file
from its commit under its header and tags the commits again. Check with `git archive` of the
pin into a scratch folder, `git apply` of the twenty files, and `diff -r` against the
checkout.


## 14. Increment 6: sound from the agent's ring, and Wallpaper Engine's per-wallpaper options (2026-11-28)

**The engine was not changed.** Everything was in its C interface already
(`SceneWallpaperBindings.h`): `owe_audio_submit_frames`, `owe_audio_current_spectrum_128`,
`owe_audio_spectrum_is_stereo`, the audio-requirement callback, the property
`audio_response_enabled`, and `owe_user_options` with `owe_scene_wallpaper_set_user_options`.
`hello.engineVersion` stays `a27c032+driftglass.3`; `engine/build-engine.sh --check` passes with
the 20 patches.

### 14.1 Sound

- What the engine does with frames (read in `Renderer/Engine/src/Audio/AudioResponseService.cpp`):
  one process-wide analysis; `owe_audio_submit_frames` takes interleaved stereo **at 48000 Hz
  only** ("audio response needs sample_rate 48000 Hz; resample before submitting"), queues it,
  and a worker thread of the engine analyses blocks of 1600 frames back to back (30 spectra a
  second). When no frame came for 250 ms the queue is dropped and the spectrum falls to zero
  once. A scene gets the spectrum only while its `audio_response_enabled` is true **and** it has
  marked itself as reading audio (`SceneRuntimeContext::AudioResponseActive`); otherwise every
  read is silence at once. `audio_response_enabled` is false by default and is kept by the
  scene object across its loads.
- The host: an `AudioRingFeeder` (SceneHostKit) on a queue of its own, every 8 ms while a ring
  is given, `enabled` is true and a scene plays; the sink resamples to 48 kHz when the ring has
  another rate (`AudioLinearResampler`, linear, no filter: for a ring at 96 kHz a few percent of
  energy above 24 kHz folds down; the helper of the agent will mostly deliver the device's 48
  kHz) and calls `owe_audio_submit_frames`. A refusal of the engine is written to standard error
  at most once a minute. `audio_response_enabled` follows `enabled`: set on the running scene
  with the request and before `apply_config` of every load.
- `readsAudio` is the engine's mark for the scene of the current load. The mark arrives on the
  engine's main looper; the host answers it on its control queue with the note (load report or
  `log`) and an immediate `stats` line.
- The note says whether sound is delivered: "this host hands it the sound of the audio ring" or
  "this host has no audio ring to read ..., so the scene is given silence and draws its resting
  state" (the old test that looks for "is given silence" still holds).
- `audioPeak` is the largest of `owe_audio_current_spectrum_128`, which clamps every value to
  0...1. `--audio-probe` prints the same clamped values; the engine's own scene values can lie
  a little above 1 for a full-scale tone (the agent's comparison has to clamp too).
- Measured with `--audio-probe tone:95+3000@-12 --blocks 3`: band 3 (95 Hz) 0.750, band 42
  (3 kHz) 0.809, left and right equal, `stereo` true, three generations in 0.5 s of wall time.

### 14.2 The per-wallpaper options

- The host keeps the options of the scene it shows in `loaded.options` (`SceneOptions`) and sends
  the whole `owe_user_options` every time (with the rate and the mirror off). Before increment 6
  `setRate` sent the engine's defaults for everything else: with a colour pass on, that would
  have switched it off and made the engine load the scene again.
- A load that carries no option of increment 6 and no rate makes no call, exactly as before.
- When the colour pass or the filter is switched on or off or another filter is chosen, the
  engine loads the scene again on its control thread (`SceneWallpaper.cpp`, `reshaped`), and
  patch 0003 starts every load at `g_dg_scene_start_time`. The host sets that to the scene
  clock right before such a change, so the clock goes on (tested: no frame after the change has
  an earlier time). Scene-internal state (particles, script variables) starts again, as for a
  `resize`.
- The colour pass is the assets' `materials/util/ccsimple.json` (Wallpaper Engine's file). Without
  it the engine writes "the colour options and image filter are not drawn: ccsimple did not
  load" and draws the scene without them; the host does not refuse that load (no assets folder
  is a legal load). A shader the translator refuses is drawn with the engine's fallback shader
  (dark red); that is how a test shader with GLSL's `fract` showed (the dialect writes `frac`).
- `filter` must be `materials/lut/<name>.tex` of the load's assets folder; checked in
  `setOptions` and before a load starts (a refused load leaves the scene playing).
- Parallax off: the engine reads `g_ParallaxPosition` as the centre and moves nothing with the
  pointer. On `wm-parallax0` that also removes the rest displacement the camera has with the
  pointer in the middle (README, "What differs"): the tile lies where the scene file puts it.
- Flip: not taken (as in increment 4). The engine's `flip_horizontal` would mirror the picture and
  the pointer as the client's layer already does; nothing would be gained.

### 14.3 The real scenes (pictures in `content/reports/increment-6-hosts`, on this Mac only)

Every one of the 17 scenes of `content/real/library` through `scenehost-view` with this host at
1280x832, `--every-frame`, load time 20 s, frame 90 (scene time 22.94 to 22.98 s), once in
silence and, for every scene whose `stats` said `readsAudio`, once with
`--audio tone:95+760+3000@-12`:

| Scene | `readsAudio` | With the tone |
|---|---|---|
| Audiophile | true | `audioPeak` 0.809, 96867 frames handed on; six green bars stand up from the floor (in silence none), 8.4 % of the pixels changed (`audiophile-pair.png`) |
| Demon Core | true | `audioPeak` 0.809, 96640 frames; the spikes of the core are longer and more of them stand out, 1.3 % of the pixels changed (`demon_core-pair.png`) |
| the other 15 | false | not drawn with the tone (the host would give them nothing to read) |

The frame rate with the tone was not measured in this pass. That the bars and the spikes follow the music
the way they do in Wallpaper Engine is not checked: there is no picture of Wallpaper Engine
with the same sound to compare with.

Options on two real scenes (`beach-options-sheet.png`, `ricepod-options-sheet.png`): plain;
colour on with brightness 65, contrast 60, saturation 15, hue 62; and each of two colour tables
of the base files (the first by name and the middle one by name) at strength 100. All loads
succeeded. Share of pixels that changed by more than 24 levels against plain: Beach 58 % (the
colour settings blow the sky out), 9 % and 3 % for the two tables; Ricepod 24 % (the hue turn
makes the blue rim of the planet violet and the orange flames yellow-green), 20 % and 0.3 %
(the second table darkens and warms; small per-pixel steps).

### 14.4 Tests and what they prove

`IncrementSixTests.swift` (11): `hello`; a shader that reads `g_AudioSpectrum64...`
(`wm-audio-shader`): silence (26, 26, 77) and the note, `readsAudio` true, a tone ring makes red
and green above 150 and `audioPeak` above 0.5, `enabled` false brings the resting picture back,
a new load says the sound is delivered, pause stops `audioFrames`; a script with
`registerAudioBuffers` (`wm-audio-script`): the tile shows only with the tone; a ring at 44.1
kHz is resampled; `dg-synthetic` reads no sound; four hostile rings and five hostile filter
names, a filter without assets, a filter not in the assets, a load with such a filter (refused
before it starts, the scene plays on); colour options on a colour pass written for the test
(brightness, saturation, hue, live and from a load, the clock across the engine's own reload,
the rate and a resize keep them); parallax off and on; the real colour tables (skipped without
the real library); `--audio-probe`. `IncrementFourTests` and `WMHostTests` now expect the longer
`takes` list.

## 15. The review of increment 6: the colour test that failed now and then (2026-11-28, evening)

`WMIncrementSixTests.colourOptionsChangeThePictureLiveAndKeepTheClock` failed in some full runs
of this suite at the brightness-100 step ("bright != nil"), never alone. The test now records
when every frame and every `stats` line arrived (`SceneSample.received`,
`SceneRecorder.statsReceived`) and how its wait went, and prints all of it with a failure
(`WMIncrementSixTests.timeline`, `lastWait`). What the failures showed (full runs 1 and 3 of
seven, logs in `content/reports/review6-fix/wm-test-{1,3}.log`, git-ignored):

- **The host and the engine were right and fast.** `setOptions` was answered at once; the first
  frame after it (scene time 1.501, still the old picture) and the next one (1.528, the
  brightness-100 picture (104, 104, 255)) arrived within 10 ms, and 300 frames of that picture
  followed at 30 a second for the whole 10 s, with the scene clock going on. There is no slow
  reload and no frame 10 s late: the reviewer's last sample (104, 104, 255) was that picture.
- **The test's wait refused a pixel its predicate accepts.** The wait evaluated its condition
  751 times, the last at +10.006 s with 300 samples whose newest pixel was (104, 104, 255), and
  every time the predicate `isClose(to: (102, 102, 255), tolerance: 3)` came back false. In
  every passing run the same pixel made the same predicate true at the first look (the same test
  binary passed in run 2 and failed in run 3). Nothing in `isClose` or the recorder explains
  that; the cause is not established.
- **What changed.** The wait now takes the predicate's verdict as a step of its own
  (`let verdict = test(pixel)`, counted) instead of inside `guard let pixel, test(pixel)`, and a
  failure says how often the predicate said true and false and what it says to (104, 104, 255)
  and (26, 26, 77) (so that a predicate that is not the one the call passed would show). Since
  then the suite passed four full runs in a row (runs 4 to 7) plus the final run of this round,
  where the old form had failed two of three. That is evidence, not proof: if it fails again, the
  message holds what is needed to go further.

## 16. Increment 8: no Homebrew library at run time (2026-11-29)

quickjs-ng, lz4, libpng and brotli are linked statically from `vendor/_build/static`
(`tools/static-libs.sh`; versions, sources and SHA-256 in `PROVENANCE.md` and in
`docs/engines/wallpapermachine.md`, section 14). `Package.swift` names the five archives by full path
and drops `-L/opt/homebrew/lib`; `engine/build-engine.sh` compiles the engine against their headers
and fails when CMake finds one of them elsewhere. No source of the host or the engine changed.

**Ran** on 2026-11-29 (load average 3 to 5: colleagues built at the same time):

- `otool -L` of the debug and the release build: only `/usr/lib` and `/System`.
  `engine/check-imports.sh` passes (1230 imports, no network, no process function).
- `tools/swift-test.sh Packages/SceneHostWM`: 132 tests passed (179 s).
- The 17 real scenes with the host of the 0.7.0 bundle and the new release build: the same
  pictures within the noise of two runs of one build (numbers in the engine document, section 14;
  pictures in `content/reports/increment-8-static/real-wm`, git-ignored).

Size, start and memory, release builds, Beach at 2560x1664 (`scenehost-view`; start is the wall time
of a viewer run that asks for frame 1 as a PNG, median of five runs, two rounds; memory is the
host's physical footprint after 10 s):

| | 0.7.0 bundle (Homebrew's dylibs in `Contents/Frameworks`) | static (release, not yet signed) |
|---|---|---|
| Host binary | 13,306,016 bytes | 14,612,024 bytes |
| With the libraries it loaded | 14,774,304 bytes (qjs 828,800, lz4 176,064, png16 208,304, brotlidec 87,776, brotlicommon 167,344) | 14,612,024 bytes (nothing else) |
| Start to the first frame | 352 and 305 ms | 393 and 357 ms |
| Physical footprint after 10 s | 137.0 and 137.1 MB | 137.2 and 137.0 MB |
| CPU while it plays | 0.81 and 0.70 % of a core | 0.77 and 0.86 % |

The start of the new build was 40 to 50 ms later in both rounds. Not explained: the old binary was
signed and in place, the new one only linker-signed in a temporary folder, and the machine was
busy. The bundle that the next stage builds is to be measured again in place.

### 16.1 The review of increment 8 (2026-11-29, same morning)

Four medium findings and two low ones, all reproduced and fixed:

- **The engine took Homebrew's `quickjs.h` and `lz4.h`.** nlohmann-json's imported target, found
  through `/opt/homebrew`, put `-isystem /opt/homebrew/include` ahead of the static include folder.
  Reproduced with the old configure arguments in a scratch build folder: 78 of 214 compile steps
  named it first, `ScriptEngine.cpp` and `WPTexImageParser.cpp` among them (the headers were
  byte for byte ours that day). Now nlohmann-json is configured from its keg, whose include folder
  holds only `nlohmann/`, and `engine/check-include-paths.sh` reads `build.ninja` after every
  configure and stops the build on any include folder of Homebrew but that keg's. The rebuilt
  engine: 214 steps, 106 name the static include folder, none Homebrew's.
- **`--check` trusted what the files said.** `tools/static-libs.sh --check` exited 0 with a
  replaced `libqjs.a`, a stamp of another release and a wrong SPIRV-Cross line (reproduced with the
  old script on a scratch copy). Now a manifest of SHA-256 (every archive, header and licence, and
  Homebrew's SPIRV-Cross archives and headers) is written at the end of a complete run and
  recomputed; every stamp must name what `provenance.tsv` names; `provenance.tsv` and the manifest
  are removed when a run starts. `dist/BUILD_INFO` now records the SHA-256 of the five archives and
  of the four libraries' headers.
- **`tools/build-app.sh` only warned about a dist of other static libraries.** `build-engine.sh
  --check` now exits 2 for that case and the bundle build stops ("rebuild the engine"); another
  commit or other patches (status 1) stays a warning with a corrected text.
- **glslang was not rebuilt after SPIRV-Tools.** A stamp now holds the stamps of the libraries it is
  compiled against (SPIRV-Tools: SPIRV-Headers; glslang: both). The first run after the change
  built SPIRV-Tools and glslang again (140 s); the next built nothing (7 s).
- Low: lz4's licence text is now the BSD 2-Clause notice from the header comment of `lz4.h` (with
  the copyright line), followed by the repository's summary, and `--check` requires a copyright
  notice in every licence text and the BSD clause in lz4's; the summary line of `--check` no
  longer says "no newer" after an archive was found to need a newer system;
  `SPIRV-Tools-shared.pc` moved to `build-support/pkgconfig` with its dylib, and `--check` fails on a
  pkg-config file that names a library `lib/` does not hold.

Regression tests: `PackagingScriptTests` (six tests, on scratch copies made of clones, never the real
files): the replaced archive, the stamp of another release, the SPIRV-Cross line, a missing
provenance or manifest, the licence text, a stale pkg-config file, the summary of the minimum
system, the stamp that follows SPIRV-Tools (through the new `tools/static-libs.sh --stamp
<library>`), the three exit statuses of `build-engine.sh --check`, and the include check on
written `build.ninja` files. `tools/swift-test.sh Packages/SceneHostWM`: 138 tests passed (173 s).

The bundle built afterwards (`DRIFTGLASS_AUDIO_HELPER=required tools/build-app.sh --selftest`, build
202611290706, 0.8.0 with the window side's changes): no `Contents/Frameworks`, both hosts signed
with the hardened runtime and no entitlement, every reference of the six programs `/usr/lib` or
`/System`, the bundled hosts in the sandbox that denies `/opt/homebrew` drawing what the hosts as
built draw (mirage 0 pixels apart; wm `dg-corners` 0, `dg-synthetic` one level of blue, the scene
clock), self-test 448 of 448. Size: 54,411,056 bytes (53,368 KiB) for the 0.7.0 bundle, of which
9,044 KiB in `Contents/Frameworks`; 53,957,123 bytes (52,912 KiB) now. The wm host in the bundle is
14,545,408 bytes (13,306,016 plus five dylibs of 1,468,288 before), the mirage host 13,488,144
(6,485,280 plus 7,781,280 of dylibs before). Start time and memory of the bundled hosts were not
measured in this round.

## 17. Increment 10: the owner's library on the engines (2026-11-29)

Contract: "Increment 10 contract", item 1, in `docs/02-architecture.md`. Baseline: every present
scene of his library (313 with the stock ones) drawn at 3 s, 1280 x 720 with the stand tools of
`fce3164` (`content/reports/owner-sheets-2026-11-29/compare/report.json`, git-ignored): wm drew
310, 2 without a picture, 1 blank. My pictures, logs and reports are in `content/reports/wm10/`
(git-ignored, on this Mac only). Every scene named below is rated Everyone; I looked at the
pictures of those and of no other scene of his. Engine patch set 4 (`a27c032+driftglass.4`),
patches 0021 to 0027; host 0.10.0 (`--version`).

### 17.1 Each failure, its cause and what was done

| Scene | What it did | Cause (read in the engine, then shown with logging or a probe) | Patch |
|---|---|---|---|
| 9000000120 (5 MB package) | Killed by the client at 1646 MB, 0.5 s into the load | Its one texture is a sprite sheet of four pictures of 8192 x 8192 RGBA in LZ4 (94 frames of 1920 x 1080; 1024 MB decoded). `MetalRender::Impl::resolveTexture` called `Parse`, which decoded every picture (`LoadContainer`), then made the textures; the pixels were let go at the end. Footprint logged in the engine at each upload: 1216 MB after the first texture, the kill at the second | 0021: read a picture at a time (`ParseSlot`), let each go once its texture holds it (peak 1383 MB, steady 1107 MB: under the kill, over the host's budget of 1024 MB); then, for sheets above 256 MB of textures, the picture shown and the next are textures and the next is decoded on a worker (`MakeSlotDecoder`, from a copy of the file in memory), decoded buffers on whole pages so the worker's texture is made over them without a copy. Measured with `scenehost-view --measure 12`: 1280 x 720: 856 to 985 MB, 19 % of a core, 28.8 frames per second (before the copy was avoided); 2560 x 1664: 524 to 803 MB, 10 % of a core, 29.5 frames per second, 7 frames skipped in 12 s |
| 9000000237 | "texture: the stamps are not TEXV and TEXI", the load failed | One `.tex` of its package (texture `flag`) is 54 bytes of JSON text (two import settings: the power-of-two choice and the pixel format), the import settings Wallpaper Engine's editor keeps as `<name>.tex-json`, under the container's name (WEKit's `wetool tex info`: "unexpected stamp: expected TEXV000n, found {"). It holds no pixels; there is nothing to read. The renderer gave the whole scene up for one picture it could not load (`missing_image` in the compile of a pass) | 0022: the reader names such a file for what it is; the renderer binds the transparent stand-in of the slot's type (`standInTexture`, which the engine had), names the texture once ("texture not loaded: flag ..."), and never parses it again. The scene draws; the flag object (at the canvas's corner, not on the preview) is drawn without its picture |
| 9000000177 (blank), 9000000171 (fallback shader) | `effects/foliagesway`: "GLSL parse failed: Unknown variable: v_Bounds" | Their packages carry a copy of `foliagesway` whose fragment shader reads `v_Bounds`, declared only in its vertex shader. Wallpaper Engine gives a program's two stages one set of varyings. The translator's `legalize` matched varyings by name but declared nothing for the fragment stage | 0023: such a varying is declared in the fragment stage, as the vertex stage declares it |
| 9000000235 | A Workshop audio-bars effect: "Local variable ... has a type that can't be stored in a local variable" | The effect copies a uniform audio-spectrum array into a local array declared without a size; the dialect converter kept `[]`, and naga made an array of no fixed size of it | 0024: the converter sizes it by its initializer (a uniform array's size, an initializer list's length) |
| 9000000211, 9000000231 | "ShaderValue: <two scroll keys> not found in glsl" | The material of a Workshop audio-bars asset sets two scroll constants; its shader hides its uniforms behind blank material names, so the keys name nothing. The layers are made by a script (`createLayer`); their material is loaded outside the scene parse, whose tally says such keys as information, so each was an error line | 0025: information everywhere, in the tally's words. Nothing drawn changes |
| 9000000023 | "ReadVec3: "bounds" has the wrong number of elements: "0 1"" | The particle initializer `mapsequencearoundcontrolpoint` read `bounds` as three numbers; the file has two | 0026: two numbers (three are taken by their first two). The only scene of his whose `bounds` the old reader refused (the baseline's logs) is this one, with "0 1", the old fallback: its picture does not change |
| 9000000174, 9000000188, 9000000211, 9000000218, 9000000231 | "not found "/assets/models/<name>.json" in any mounted file system" | The bar object of a Workshop audio-visualiser asset carries a script that declares the Workshop id of the asset it came from (an exported `__workshopId`) and makes 63 layers of one model with `thisScene.createLayer('models/<name>.json')`; the package holds the model as `models/workshop/<id>/<name>.json`, where the editor puts an imported asset (the item's own objects name it so). The runtime (`CreateLayerFromTemplate`) tried the plain path first; the VFS logged the miss; then the item's path was found and the bars were made (they were drawn before this patch too: at silence they are zero high). No model is missing. What Wallpaper Engine does with a model that truly is missing was not found in public documentation; the script's call throws, as here | 0027: spellings are asked for with `VFS::Contains`, silently; a path no spelling finds is named once per scene ("createLayer: model not found: ..."), a `model` issue when it comes before the load report, a `log` event after |

### 17.2 Tests

`IncrementTenTests.swift` (8 tests, every scene, shader and TEX container written by the test):
`theHostSaysItsVersion`, `aSpriteSheetOfLargePicturesIsHeldTwoPicturesAtATime` (six 4096 x
4096 pictures, LZ4 written by the test; every picture shown in order; footprint under 320 MB;
client limit 640 MB), `aTexFileThatHoldsJSONTextLeavesTheSceneDrawnWithoutIt`,
`aFragmentShaderReadsAVaryingOnlyItsVertexShaderDeclares`,
`aLocalArrayWithoutASizeTakesTheSizeOfWhatItCopies`,
`createLayerFindsTheModelOfTheItemItsScriptNamesAndNamesAMissingOneOnce`,
`theBoundsOfAMapSequenceAreTwoNumbers`; `SupportUnitTests.aTextureNotLoadedAndAModelNotFoundAreIssuesOnce`;
`LimitsTests.aMissingTextureFailsTheLoadAndIsNamed` became
`aMissingTextureIsNamedOnceAndTheSceneIsDrawnWithoutIt`. **Ran against the host of patch set 3**
(`SCENEHOST_BUILD_DIR=vendor/_build/stand/bin`, the stand of `fce3164`): all eight host tests fail
there (the sheet: "used 733 MB of memory, more than the 640 MB ... killed"; the two texture
tests: "an image a layer needs could not be loaded"; the two shader tests: the fallback colour
(128, 0, 0) and a shader issue; createLayer: no "model not found" line, the "not found
"/assets/models/bar.json"" and "not found in glsl" lines; bounds: the ReadVec3 lines; version:
status 64). With patch set 4: `tools/swift-test.sh Packages/SceneHostWM`, 146 tests in 10 suites
passed (177 s). The shader crate's own tests for 0023 and 0024 (`legalize/tests/interface.rs`,
`layout.rs`): `cargo test -p wm-shader --lib -- legalize:: dialect::`, 342 passed.

### 17.3 His library again (`content/reports/wm10/full`, release host, 2026-11-29 22:24 to 22:50)

Flags: before 310 drawn, 2 no picture, 1 blank; now 313 drawn. No scene got a worse flag.
Median difference to the preview 41.1 both times, 57 scenes above 60 both times. Run-to-run
noise: ten scenes (every 31st of the baseline's list) drawn twice with the same build: the
difference to the preview moved by at most 0.2 (picture to picture up to 2.85 of 255). That
understates animated scenes: the 17 scenes whose difference moved by 1.0 or more against the
baseline were drawn four more times, interleaved, with the host of `fce3164` and this one
(`content/reports/wm10/ab-summary.txt`): one build alone moves them by up to 6.3
(9000000275), and the mean of the new host differs from the mean of the old by -2.0 to +1.55,
inside that. None of the 17 reaches a changed code path (no sprite sheet above the limit, no
picture that cannot be loaded, no changed shader construct, no map-sequence bounds other than
"0 1", no missing model). Beyond the noise only the intended: 9000000177 127.1 to 60.2,
9000000171 63.1 to 16.8, and the two scenes that had no picture now have one (9000000120:
10.5, 9000000237: 20.1).

### 17.4 Not verified, and what is left

- What Wallpaper Engine draws for a picture it cannot load, and whether it names a missing
  model; the stand-in is transparent black, as the mirage host's.
- A streamed sheet whose animation does not run picture after picture (a script that sets
  frames at random) decodes the picture it needs where it is needed: a pause of about 0.1 s per
  8192 x 8192 picture; only the forward order is prefetched. Not seen in his library.
- One of four runs of 9000000218 under a machine load of 10 had its bar script's `init` (63
  `createLayer` calls) interrupted at the engine's start limit ("script error in init:
  interrupted after 50 ms") and the bars' `update` failing after it; three more runs of each
  host had no issue. The limit is the engine's (patch 0005 era), not of this round.
- The host's footprint budget (1024 MB) and the streamed sheet: 524 to 985 MB measured; a
  larger sheet of pictures over 8192 x 8192 is refused by the reader as before.

### 17.5 What looking at the pictures found for wm (item 2, 2026-12-01)

The colleague who looked at the pictures named five defects for wm (or both engines). My
pictures and logs are in `content/reports/wm10-look/` (git-ignored). All five scenes are rated
Everyone; `9000000084`, used as a second witness below, is rated Everyone too. Patch set 5
(`a27c032+driftglass.5`) adds patch 0028.

| Scene | What was seen | What I found | Done |
|---|---|---|---|
| 9000000171, 9000000177 | A flat dark red picture (`foliagesway`, "Unknown variable: v_Bounds") | Fixed by patch 0023 in the first stage. Drawn again at 20 and 60 s: the train station and the train are drawn at both times, 0 issues (difference to the preview 16.9 and 60.2, as at 3 s) | nothing new |
| 9000000087 | The yellow lightning along the sword is not seen | Object 283 uses `particles/presets/discharge.json`: a `rope` (`uvsmoothing` on by default) fed by a `sphererandom` emitter at 100 a second (no one-per-frame flag), lifetime 0.2, `mapsequencebetweencontrolpoints` count 10, mirror, from the object's origin to control point 1. A trace of the engine (temporary) showed the rope holding 16 to 20 particles along the whole line, but the generator measured its texture against frame rate x lifetime (30 x 0.2 = 6, less one) whenever the rope held fewer than rate x lifetime (20), which on frame steps of 25 to 41 ms it did nearly always: the texture coordinate ran from 1 to below -3, and the stock beam texture (32 x 128, `clampuvs`, transparent at its v = 0 end) left all but the first few pieces transparent. The same preset in `9000000084` (no instance override) shows a blue-white bolt along the whole sword in that scene's preview, and a short streak in the baseline picture. The frame-rate bound (0x1402309B5) makes sense for an emitter that gives one particle a frame (flag 2; the stock vapour and trail presets set it), not for one fed at its rate | **0028**: the bound only for a rope whose first emitter gives one particle a frame. `9000000084` now shows the bolt along the whole blade at 3 and 20 s. In `9000000087` the rope now shows its texture over all its pieces, but the object's own `instanceoverride` (alpha 0.12, count 0.4) keeps it faint (at most about 30 of 255 added over the fire) and about 8 particles long; the preview's bright yellow line is not reproduced (see below) |
| 9000000176 | The clock's seconds run past the right edge | Not a defect of wm. The text layer's `size` 584 x 156 is what Wallpaper Engine's editor computed and saved for 8 characters of a clock with seconds in `systemfont_consolas` at `pointsize` 32: 300 dpi gives an em of 133.3 px, a Consolas advance of 73 px (8 x 73 = 584) and a line of 156 px. wm and mirage draw that size. The box at `origin` 1445,414, `scale` 0.726 x 1, angle -0.627 reaches x = 1663 in a 1600-wide scene, so the last characters leave the screen in Wallpaper Engine as well | none |
| fantasticcar | The headlight is a grey pane, the preview a white glow | Experiments on a copy of the stock scene (`content/reports/wm10-look/carx`): the glass of the headlight is the `glass.json` material (a solid colour on it shows on the windshield and the headlight); its specular term (strength 5, power 50) is above 1 over the headlight at the camera of 3 s (shown by drawing the term itself). The material is `translucent` with alpha 0.4, and the scene is not `hdr`, so the targets are RGBA8 as in Wallpaper Engine: the colour is clamped to 1 before it is blended, giving 0.4 white over the grey bowls (the `matte` material). The `#ifdef` combos of `car.frag` behave as `#if` (no difference when rewritten). The preview's camera is elsewhere on the scene's camera path | none: no fault found |

Patch 0028's test, `IncrementTenTests.aRopeFedFasterThanTheFrameRateShowsItsTextureOverEveryPiece`:
a rope of about 8 particles (rate 100, count override 0.4, lifetime 0.2) on a line of 800
units, drawn by a `genericropeparticle` written for the test that paints a piece white where its
texture coordinate is in 0...1 and red outside; 8 points on the line over 90 frames. Patch set
3 (stand host of `fce3164`): 155 of 720 samples red, 248 white. Patch set 5: 0 red.
Full suite with patch set 5: `tools/swift-test.sh Packages/SceneHostWM`, 147 tests in 10
suites passed (174 s); `engine/build-engine.sh` from nothing with 28 patches and `--check` pass.

Not verified: whether Wallpaper Engine includes the object's count override in the rate it
measures a rope against (the decompiled reading takes the file's rate; with the bound gone this
no longer decides what is drawn for `9000000087`), whether it multiplies the map sequence's
`count` by that override (an unfinished experiment of an earlier attempt did; not kept), and
whether the bright line in the preview of `9000000087` was made with other settings than the
saved alpha 0.12 (the alpha fade and the alpha override follow the decompiled code). The ramp-up
of a rope fed at its rate above the frame rate (its first lifetime) is now drawn as without
smoothing until it holds rate x lifetime less one; the earlier rule bounded it by the frame
rate.

### 17.6 The review of the wm work of increment 10, and what was done (2026-12-01)

Pictures, logs and measurements: `content/reports/wm10-fix/` (git-ignored). Patch set 6
(`a27c032+driftglass.6`) adds patches 0029 and 0030.

| Finding | Severity | What I found | Done |
|---|---|---|---|
| A test wrote a byte copy of a `.tex` of his library (54 bytes of import settings); NOTES and the headers of 0024 and 0027 quoted lines of his items | critical | True. The literal was copied, not written | The test writes JSON of its own (`{"format": "r8", "clampuvs": true}`, LF), which still reaches the reader's check for JSON text; the test's material keys are new names too. NOTES 17.1 and 17.5, PROVENANCE and the headers of 0024, 0025 and 0027 say in words what the quotes said (only the headers changed, not the diffs). The copy is still in the history of `cb1b523`: amending that commit is the coordinator's (workers run no git that changes the repository) |
| Two draws of one streamed sheet at different pictures decode it again on every frame | medium | Reproduced: a test with two layers on one sheet of eight 4096 x 4096 pictures, the right one paused at picture 2 by its script, used 82 to 87 % of a core on patch set 5. The review's own scenes at 6144 x 6144: 94 % of a core, up to 952 MB, 25.7 frames per second; at 8192 x 8192 the host was given up (1374 MB) | **0029**: the renderer counts its frames; each picture of a streamed sheet remembers the last frame a draw asked for it (shown, or as the one after the one shown), and is let go once none has in the current or the previous frame. The test: 4 to 7 % of a core, under 480 MB. The review's scenes: 8.5 % of a core, at most 659 MB, 30 frames per second at 6144; at 8192 the host now plays (12.7 %, median 850 MB, at most 1107 MB for 0.3 s) |
| The decoder copies the whole file for every picture | low | True (read; the copy is 5 MB for his sheet) | **0030**: each decode reads the held bytes through a stream of its own (`SharedBytesStream`) |

What 0029 brought to light, and the second half of 0030. With 0029 alone, the owner's sheet
(four pictures of 8192 x 8192) at 2560 x 1664 stayed above the host's budget of 1024 MB for
1.3 to 3.4 s once a cycle, and in one of eight runs the host was given up; patch set 5 stayed
at 800 MB. A trace in the renderer (temporary) showed it never holding more than two pictures;
`footprint` showed 917 MB of `MALLOC_LARGE` against 533 MB, and with `MallocLargeCache=0` the same
build stayed at 650 to 720 MB. The cause: the TEX reader took its picture buffers from malloc,
whose cache of large blocks keeps a freed block, counted in the footprint, until a block of that
size is asked for again; 0029 keeps the picture shown last one frame longer, so the worker asked
for the next block before the last was freed. 0030 makes a buffer of a megabyte or more an
anonymous mapping of its own, unmapped when it is let go. Measured with interleaved runs of 20 s
(`content/reports/wm10-fix/measure`, footprint sampled every 0.1 s): at 2560 x 1664 patch set 5
had a median of 782 MB and a highest of 800 to 802 MB, patch set 6 a median of 664 MB and a
highest of 721 to 821 MB (kernel's lifetime highest 777 to 923: a third picture for a moment
while the next is decoded), never above 1024 MB; at 1280 x 720, 722/727 against 593/766 MB. CPU
the same (5 to 8 % of a core).

Low finding 4 (the map-sequence test only checked that the error line is gone): a new test,
`aMapSequenceBetweenControlPointsKeepsToItsBounds`, puts five particles on a line with `bounds`
"0.5 1" and checks that none is on its first half and that those at 0.625 and 0.875 are drawn. On
patch set 3 they lay at 0, 0.25, ... of the whole line (it fails there with 4 issues); passes now.

Tests: 149 (two new: the one above and
`twoLayersShowingOneStreamedSheetAtDifferentPicturesDoNotDecodeItAgainEveryFrame`). Against
patch set 5 (`content/reports/wm10-fix/ab/set5`, a host linked with the engine of patches 0001 to
0028) the two-layer test fails (87 % of a core); against patch set 3 it fails (killed at 815 MB),
and so does the rewritten `.tex` JSON test ("an image a layer needs could not be loaded").

His library again with patch set 6 (`content/reports/wm10-fix/full`, release host, 3 s, 1280 x
720, all 313 scenes; table `content/reports/wm10-fix/comparison.json`): 313 drawn (baseline 310
drawn, 2 without a picture, 1 blank); no scene got a worse flag; median difference to the
preview 40.4 (baseline 41.1), 56 scenes above 60 (57). Against the run of patch set 5
(`content/reports/wm10-look/full`) 8 scenes moved by 1.0 or more; drawn twice more, each moved
as much within the same build (up to 3.7 for 9000000187 and 9000000275, 6.4 for
`shimmering_particles`), as the earlier stages measured. Only 9000000120 has a streamed sheet; its
difference stays 10.5 and its highest footprint at 3 s 624 MB. Engine error lines over all 313
logs: 4, as with patch set 5. The highest footprint per scene against patch set 5: median ratio
0.997.

Not verified: what Wallpaper Engine itself does with two layers on one sheet (the engine's
`setFrame`/`pause` and the two pictures drawn are what the test checks); a streamed sheet shown
by more draws than it has pictures to spare still holds as much as the whole sheet (the union of
what the draws ask for), so a sheet whose pictures together exceed the budget, shown at several
places, would still exceed it.

## Round 2 of 1.0.0: the quality settings (2026-12-02)

docs/02-architecture.md, "Increment 11 contract", round 2. What the host does is in the README,
"Quality". No engine patch was needed: the engine at patch set 6 already has
`owe_scene_wallpaper_set_quality` and its read-back `owe_scene_wallpaper_quality_in_force`
(`SceneWallpaperBindings.h`), and the engine check of `tools/verify-all.sh` is untouched.

- **Three ways in, one type.** The contract writes `quality` in `load` and a request
  `setQuality`. The host reads lines itself (`WMHost.handle`), so it can take both: the field
  from the raw line (the protocol's decoder drops what it does not know; the line is parsed a
  second time only when it holds the word), and `setQuality` where the decoder reports an
  unknown request. `SceneHostClient` can write neither, and `SceneHostKit` is not this round's
  to change, so the settings also travel as the entry `$driftglass.quality` of `properties`:
  that is what the agent sends and what the tests drive.
- **`setQuality` loads through the host's own load**, not through the engine's reload (the
  engine reloads a loaded scene by itself when the quality changes): the host's load is what
  keeps the clock, announces the surfaces and writes the report, and a second way to reload
  would have to do all of that again.
- **A trap of the JSON type**: `JSONValue` takes the literal `nil` (it is JSON's null), so
  `value.isNull ? nil : value` returns `.null` wrapped in an optional. `HostQuality.object` and
  `takeCarrier` spell `Optional<JSONValue>.none`.
- **Measured** (debug build, 2026-12-02): flat scene `wm-usershader`: asked x4, ultra, high,
  ultra, no reflections; in force: msaa 0, post-processing ultra, shadows and volumetrics
  disabled, reflections off. A scene with one model: msaa asked none, x2, x4, x8; in force 0,
  2, 4, 4; the model drawn where it belongs each time. The seven tests take about 1 s.

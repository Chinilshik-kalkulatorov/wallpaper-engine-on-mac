# SceneHostKit: experiment records and measurements

All runs on the target Mac: Apple M3, 8 GB, macOS 26.5.2, Command Line Tools (Swift 6.2.3), one
built-in panel of 2560x1664 pixels, 2026-11-18, while the owner used the machine and other builds
ran through the build lock. Everything below was run unless it says "not run".

## E4: how an IOSurface made by the host reaches the client

### Question

The host creates the frame surfaces; the client (the agent later, the viewer and the tests now)
must obtain the same kernel objects. Three candidates, in order of preference:

1. **Mach port rendezvous.** The client registers a receive right under a unique name in its
   bootstrap namespace (`bootstrap_check_in`), passes the name to the child on its command line;
   the host looks the name up (`bootstrap_look_up`) and sends one Mach message that carries a send
   right per surface (`IOSurfaceCreateMachPort`); the client calls `IOSurfaceLookupFromMachPort`.
2. **XPC** with `IOSurfaceCreateXPCObject`: needs a Mach service declared in a launchd plist.
3. **Global surface ids** (`kIOSurfaceIsGlobal` + `IOSurfaceLookup`): deprecated.

Requirement: the route must work when the client is started by hand in a terminal, as a launchd job,
and inside the test runner.

### Method

- `Experiments/e4-rendezvous.c` links the package's own `Sources/CSceneHostTransport/dg_transport.c`
  (the code that ships). `e4 client <mach|global> <rounds>` registers a name, starts itself as the
  host with pipes on standard input and output, and asks for `<rounds>` pools of three 64x48
  surfaces; the host writes a round-specific value into one pixel of every surface, hands the pool
  over, and the client reads the pixel back and releases everything. Both print their Mach port name
  counts after round 1 and at the end. Built with
  `tools/with-build-lock.sh clang ... -o vendor/_build/scenehost/e4` (command in the file header).
- The launchd case: a temporary job in the user's GUI domain (`launchctl bootstrap gui/<uid>
  <plist>`, `RunAtLoad`, no `KeepAlive`; plist, script and logs in a `mktemp -d` directory) that ran
  `e4 client mach 200`, `e4 client global 50` and the real Swift client (`scenehost-view` with
  `scenehost-test`, 64x48, frame 20 to a PNG). Afterwards `launchctl bootout` and the directory was
  deleted; `launchctl print` confirmed the job was gone.
- The test runner case: the package tests (`tools/swift-test.sh Packages/SceneHostKit`), where the
  client is the Swift Testing runner process started by `swift test`.

### Results

| Client context | Route 1, Mach rendezvous | Route 3, global ids |
|---|---|---|
| Shell (started by hand) | `e4 client mach 200`: 200 rounds, 0 failures, `bootstrap_check_in` = 0. Port names: client 40 after round 1, 40 at the end; host 39 and 39 | `e4 client global 200`: 200 rounds, 0 failures, port names 40/40 and 39/39 |
| launchd job (gui domain, parent pid 1) | `e4 client mach 200`: 200 rounds, 0 failures, port names 40/40, host 39/39. The Swift client (`scenehost-view` + `scenehost-test`) loaded, received 20 of 20 frames, 0 dropped, wrote the PNG, ended the host on request, exit 0 | `e4 client global 50`: 50 rounds, 0 failures |
| Test runner (`swift test`) | Every client test runs on this route: `RendezvousTests` (order and pixels, sender check, older generations skipped, wrong size or count refused, timeout, unknown name, unique names, no accumulation) and all `HostProcessTests` and `Misbehaviour` tests | `theGlobalIdFallbackDeliversTheSamePicture` |

Route 2 (XPC) was **not run**. It needs a `MachServices` entry in the launchd plist of the client,
so it cannot work for a client started by hand or by the test runner: it fails two of the three
required contexts by construction. Route 1 works in all three and needs no plist, so there was no
reason to build it.

Cross-process use counts (needed by the frame rules, README section 6): the client marks a frame's
surface with `IOSurfaceIncrementUseCount` and the host, another process, sees it through
`IOSurfaceIsInUse`. Test `aSurfaceBeingShownIsNeverDrawnInto`: host at 120 fps, the client's frame
handler looks at each frame for 60 ms (seven host frame periods) and checks the moving bar and the
frame-number attachment six times: 0 mismatches over 20 frames.

### Decision

**Route 1, the Mach rendezvous, is the default transport** (`mach-rendezvous`). Reasons: it works in
all three contexts on this macOS; it uses only public, non-deprecated API (`bootstrap_check_in`,
`bootstrap_look_up`, `IOSurfaceCreateMachPort`, `IOSurfaceLookupFromMachPort`); only the host
the client started can supply the pool, because the client checks the sender's process id in the
kernel-supplied audit trailer of the message and discards a message from any other process (tests
`aMessageFromAnotherProcessIsSkipped` and `aSurfaceMessageFromAnotherProcessIsIgnored`); and
nothing moves per frame. (Until the review of 2026-11-18 a foreign message was a protocol
violation, which let any process of the user end a host by sending one; it is now skipped.)

Route 3 stays as a documented fallback behind a switch: `SceneHostClient.Configuration.transport =
.globalID`, which starts the host with `--surface-transport global-id`. Any process of the user that
guesses an id can read a global surface, and the flag is deprecated, so it is not the default.

What could break route 1 later: a sandboxed host (it would need a `mach-lookup` exception for the
name prefix `dev.driftglass.scenehost.`) or a future macOS that refuses dynamic `bootstrap_check_in`
of names no plist declared. The protocol does not change if that happens: the `surfaces` event
already names the transport, and the global-id fallback exists.

### Mach port accounting

No port right moves per frame: frames are announced by `frame` lines only. A pool moves one send
right per surface once, at load and at every resize; the client releases its right right after
`IOSurfaceLookupFromMachPort`, the host releases its own after the send (the message carries
copies).

| Test | Client port names | Host port names |
|---|---|---|
| `tenThousandFramesDoNotLeakPortRights` (64x64, 240 fps, 10,000 frames after a 500-frame warm-up; host reports every 500 frames) | 81 -> 81 (10,002 frames) | 50 -> 48 |
| `resizingDoesNotLeakPortRights` (60 resizes, a new pool and a new Mach message each) | 81 -> 81 | 51 -> 51 |
| `e4 client mach 200` from the shell (200 pools) | 40 -> 40 | 39 -> 39 |

The tests allow a drift of at most 8 names in the client (other threads of the test runner open and
close ports) and 2 in the host; the measured drift is in the table.

## Orientation and channel order

- Host side, in the client process: the test host draws quarters (top-left red, top-right green,
  bottom-left blue, bottom-right white) and a moving bar. `framesArriveTopRowFirstInBGRA` reads the
  received surface on the client side through the CPU mapping: row 0 holds red and green, bytes in
  memory are blue, green, red, alpha.
- Mirage: `framesAreTopRowFirstAndBGRA` (SceneHostMirage) renders the fixture `dg-corners` (a red
  tile near the top-left corner, a blue tile near the bottom-right corner, in Wallpaper Engine's
  y-up scene coordinates) and finds red in the top rows and blue in the bottom rows of the surface.
- Display: `theLayerShowsASurfaceUprightInTheRightColours` puts a surface into
  `SceneSurfaceLayer`, renders the layer tree off screen with `CARenderer` into a Metal texture and
  locates the top of the picture with a marker layer placed at the top-left corner in Core
  Animation's own coordinates, so the test assumes nothing about the renderer's row order. The
  surface's row 0 shows at the top, and red shows as red.

A finding on the way: a layer changed outside an explicit transaction is retained by the thread's
implicit `CATransaction` until it commits. On a thread without a run loop (a test) that is only at
`CATransaction.flush()`; until then `SceneSurfaceLayer.deinit` does not run and its surfaces stay
marked in use. Measured with a probe: alive after its autorelease pool, released by the flush. In
the agent the layers live on the main thread, whose run loop commits every turn.

## Measurements

Release builds (`swift build -c release`, deleted afterwards), `scenehost-view` headless with
`--measure 20 --measure-paused 10`: the viewer loads the item, captures frame 30, then measures the
host with `proc_pid_rusage` (CPU time, footprint, wake-ups) and itself the same way, then pauses and
measures again. Output 2560x1664 pixels at 30 fps, `mach-rendezvous`, pool of 3, muted, no assets
folder. Load average about 3 (other people's builds and tests were running).

Scenes: `dg-synthetic` (fixture of SceneHostMirage: authored at 1280x720, two layers, one script;
mirage never upscales, so it renders at 1280x720 and the present pass scales to 2560x1664) and
`dg-heavy` (`Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures/dg-heavy`, not used by the tests: seven full-screen layers authored at
3840x2160, rendered at 2560x1664 after the cover crop; our own shaders).

| | dg-synthetic, running | dg-synthetic, paused | dg-heavy, running | dg-heavy, paused |
|---|---|---|---|---|
| Host CPU (share of one core) | 1.49 % | 0.02 % | 2.02 % | 0.01 % |
| Host physical footprint | 157.6 MB | 115.9 MB | 476.1 MB | 425.9 MB |
| Host wake-ups per second (`ri_pkg_idle_wkups + ri_interrupt_wkups`) | 177.5 | 1.3 | 41.4 | 0.6 |
| GPU time per frame, mean (max) | 0.565 ms (0.572) | none | 4.113 ms (5.152) | none |
| Frame start to GPU end, mean | 1.331 ms | none | 5.064 ms | none |
| Frames delivered per second | 30.01 | 0 | 30.03 | 0 |
| Frames dropped by the client (late / stale) | 0 / 0 | | 0 / 0 | |
| Ticks skipped by the host since the load | 1 | | 1 | |
| Client CPU, receiving only (headless viewer) | 0.32 % | 0.02 % | 0.46 % | 0.02 % |
| Client footprint | 19.9 MB | 19.8 MB | 19.9 MB | 19.9 MB |
| Load time (request to reply, includes the first frame) | 303 ms | | 266 ms | |

Showing the frames (`--window --measure 15`, dg-synthetic, a 480x312-point window ordered behind
all other windows, scale 2): client CPU 0.71 % of one core with `SceneSurfaceLayer` setting
`contents` 30 times a second, client footprint 11.9 MB, host 1.73 % and 162.3 MB, 456 frames
delivered in 15.2 s, 4 dropped late over the whole run, 0 stale. Not measured: the window server's
own cost of compositing the layer, and whether the window was on a visible Space at the time (the
owner was working in another Space; nothing was captured from his screen).

Readings:

- Paused costs no CPU: 0.01 to 0.02 % of a core, the stats line every 2 s being the only timer of
  the host. This held only for scenes without video textures: the review of 2026-11-18 measured a
  paused scene with one 30 fps video texture at 56.7 wake-ups per second and 0.21 % CPU, because
  mirage's decoder kept polling. Since vendor/mirage change (f) the decoder stops while paused;
  see "Review fixes of 2026-11-18" below. The wake-up count while paused (0.6 to 1.3 per second) is above the 0.5 of the stats
  timer; the difference was not attributed (the counter includes interrupt wake-ups of the whole
  process, not only its timers).
- Running wake-ups (41 to 178 per second) were not attributed either. Why the light scene has four
  times the wake-ups of the heavy one is not known; it did not cost measurable CPU.
- The heavy scene's 476 MB is mirage's two eager RGBA8 composites per layer at render size
  (`docs/engines/mirage.md` section 6); lazy composites are the first follow-up in
  `vendor/mirage/PROVENANCE.md`.
- The footprint drops by about 40 to 50 MB when paused. Not investigated.
- The pool itself is 3 x 2560 x 1664 x 4 bytes = 51 MB, shared with the client. Which process's
  footprint it is charged to was not checked; the client's footprint (12 to 20 MB) shows it is not
  charged to the client.

### What a real scene will add

**Unknown.** No Wallpaper Engine content and no `assets` folder exist on this Mac, so no real scene
was rendered. Not measured and not estimated here: shader compile time on first load (a disk cache
under the client's cache directory exists for it), texture memory, effect pass counts, particles,
text, puppets, video textures, scripts per frame, sound, and the footprint of many-layer scenes.
The synthetic numbers above are lower bounds for the protocol, the transport and the timer; they
say nothing about the engine's cost on real content.

## Review fixes of 2026-11-18

A review found eight problems; each was reproduced on an unmodified copy of the packages (scratch
build, deleted afterwards) before it was fixed. Measured on this Mac:

| Finding | Reproduced (unmodified code) | After the fix |
|---|---|---|
| A short event line nested 450 or 500 arrays deep (fake host written in Python) | `scenehost-view` died with SIGBUS (exit 138); 100 and 400 levels survived. `scenehost-test` died with SIGBUS on a `setProperties` request nested 500 deep | Lines deeper than 64 levels are refused on the raw text before parsing: a protocol violation on the client, a dropped request on the host. Tests `NestingTests` (depths 65, 450, 600, 100,000), `aDeeplyNestedEventIsAViolationNotACrash`, `theHostDropsADeeplyNestedRequestAndLives`, `aRequestNestedTooDeeplyIsRefusedBeforeItIsSent` |
| A 1.1 MB `setProperties` | still waiting after 10 s; the host had dropped the line | refused at once with `requestTooLarge`, nothing written (`anOversizedRequestFailsAtOnceAndNothingIsSent`) |
| A fake host that writes `stats` every second and answers nothing | `scenehost-view` still waiting in `load` after 75 s (`loadTimeout` 60 s) | the oldest request has a deadline (`loadTimeout` for load and resize, `requestTimeout` 10 s otherwise, counted from the previous reply); the host is killed as `unanswered` (`aHostThatKeepsWritingButNeverAnswersIsKilled`, `aRequestQueuedBehindASlowOneWaitsForItsTurn`) |
| A 300 KB request while the host was stopped with SIGSTOP | the call threw "the host is gone (exited by itself with status -1)" while the host lived; the torn line stayed in the pipe, and the next request failed with "the host is not reading its input" | requests are queued whole and finished through a write source when the host reads again (`aLineTheHostCannotTakeYetIsFinishedLaterNotTorn`) |
| A paused scene with one 30 fps video texture (fixture `dg-video`, 640x416, 10 s paused, debug build) | 56.8 wake-ups per second, 0.54 % CPU (`dg-synthetic`: 0.9 per second) | 1.4 wake-ups per second, 0.03 % CPU; vendor/mirage change (f) (`aPausedVideoTextureCostsNoWakeUps`) |
| A tile whose model points at a non-material; a tile whose `"image"` is 123 | `load: ok`, "1 of 2" and "1 of 1" drawable objects, `issues: 0` | "1 of 2" both times, with one issue for object 20 (`other`: not built; `model`: not a path). Fixtures `dg-notmaterial`, `dg-badimage` |
| A surface hand-over to an unregistered name | `loaded` ok, then `error`, then a failed reply: the client said only "the load failed" | the surfaces are handed over before `loaded`, which carries the failure and its reason (`aFailedHandOverIsAFailedLoadWithItsReason`) |
| A DGS1 message from the test process to the host's rendezvous name, then `resize` | the host was killed as a protocol violation ("surface message came from process ...") | the message is released and skipped, counted in `statistics.foreignSurfaceMessages`; the resize succeeds (`aSurfaceMessageFromAnotherProcessIsIgnored`) |

The two SIGBUS reproductions left two crash reports in `~/Library/Logs/DiagnosticReports`
(`scenehost-view-2026-11-18-061719.ips`, `scenehost-test-2026-11-18-061725.ips`); they were not
deleted.

A test of the viewer (`killingTheClientEndsEvenAHungHost`) once hung for more than ten minutes in
`Process.waitUntilExit()` after the viewer was already gone: the wait spins the run loop of the
calling thread, which after an `await` need not be the thread that started the process. It now
polls `isRunning` with an `await` instead.

## Real content

None was present during this work (2026-11-18, checked at the start: none of the four Steam content
folders named in the task existed). Nothing real was rendered.

## Increment 3 additions (2026-11-18)

For the scene renderer of the agent (`Packages/WallpaperAgent`) three optional parts were added to
protocol v1 (README sections 3 and 4) and one rule to "Rules for the host". All measured in the
tests of this package (`AdditionTests.swift`):

| Addition | What the tests show |
|---|---|
| `setMuted` request | The test host draws a yellow square while its sound is on: it appears after `setMuted` false and goes after `setMuted` true, in the same pool, with frame numbers and clock going on; a `resize` keeps the switch; without a scene the reply is `no scene is loaded`; with `--fault no-set-muted` the reply is a failure and the host goes on drawing |
| `time` in `load` | A load with `time` 1000: frame 1 has a scene clock between 1000 and 1002; a load without it starts below 5 s again. Left out of the line at 0 |
| `reload` in the reply to `setProperties` | `bottomright` of the test host is taken, named in `reload`, and not shown until a `load` carries it; `topleft` is shown at once and `reload` is empty |
| The host leaves when its parent ends | A host started by a shell with its standard input held open by the test: it was running after 0.5 s, and gone within 5 s after the shell was killed with `SIGKILL` although nobody closed its input (`theHostLeavesWhenItsParentDiesEvenWithItsInputOpen`). Before the change the only exit was the end of input |

**A pool exhausted from outside.** Found with the agent (its `NOTES.md` has the run): one
ScreenCaptureKit capture of a window whose layer shows the frames left a scene standing for good.
The capture keeps the surface it captured marked in use until it sees another one; with
`SceneSurfaceLayer` marking two of a pool of three, the host has none to draw into, so no other
one ever comes. Nothing in the host or the client was wrong by the rules of README section 6; the
rules had no answer for a third party. Added: `SceneHostStatistics.poolExhaustedSeconds` (the
client samples `IOSurfaceIsInUse` of the pool four times a second) and
`SceneSurfaceLayer.keepsPreviousFrame`. Tests `theClientSaysForHowLongThePoolHasBeenExhausted`
(all three surfaces marked by the test: no frame in 0.5 s, more than 10 skipped ticks, the figure
above 0.5 s; unmarked: back to 0 and frames again) and `theLayerCanGiveUpItsMarkOnTheFrameBefore`.
With them the suite is 109 tests. The default pool of the Swift runtime is still three surfaces
(17 MB each at 2560x1664); with `--pool 5` six captures in a row cost 48 skipped ticks and no
stall, without any help from the client.

Not run: a C or C++ host implementing the additions (the second engine's host is being written by
a colleague against this README); a client older than the additions against a new host (covered
only by the rule that unknown fields are ignored).

## Review round of increment 3 (2026-11-18)

Three additions for the agent's fixes (its `NOTES.md` has the whole table), all in the client;
the protocol and the host runtime did not change.

- **A memory limit for the host** (`SceneHostClient.Configuration.footprintLimit`, 1536 MiB by
  default, `SceneHostExit.overBudget`). The first version read the footprint in the watchdog,
  four times a second. Measured with the mirage host and a scene script that allocates in a loop
  (`dg-runaway`, limit 350 MB): the host went from 114 MB to **903 MB** between two readings.
  So the footprint is now read every 50 ms while the host may be working (from its start, from a
  `load`, `resize` or `resume` being sent, and while `stats` says a scene is loaded and not
  paused), and every 250 ms otherwise; the same test then ended at **364, 409 and 485 MB** in
  three runs, 0.30 s after the load was sent (debug builds). One reading (`proc_pid_rusage`) took 0.46
  microseconds in a loop of 200,000 from Python, so the close watch costs about a thousandth of
  a percent of a core; it adds a 20 Hz timer on the client's queue while a scene plays (frames
  wake that queue 30 times a second anyway) and none while the host is paused.
  Tests `FootprintLimitTests` with the test host's `grow-on-load` and `grow-while-running`,
  which take exactly what they name: under a limit of 120 MB a host that grows by 400 MB a
  second was killed inside the load, and one that grows by 480 MB a second while it plays was
  killed with the reason `overBudget`; a host of 160 MB under a limit of 600 MB, and without a
  limit, was left alone.
- **Ending a host without waiting**: `beginTermination()` and `killNow()`. `killNow` reads the
  process id under the lock that `processExited` now takes to clear it *before* it collects the
  process, so the signal can never reach a process id that was given away. Test
  `killNowEndsAHostThatCooperatesWithNothing`: a host that hangs, ignores the end of its input
  and ignores SIGTERM was gone within the 2 s the test allows (0.43 s for the whole test), and
  its exit was `requested`.
- **`poolSurfaces` and `surfacesInUse`** in `SceneHostStatistics`, read with the pool
  exhaustion. Test `theClientCountsTheSurfacesInUse`: 1 or 2 with a client that holds only the
  delivered frame, never below 2 over eight readings while the test holds one surface the way a
  screen capture does, and back to 1 after it lets go.

- **The order of requests** (found while fixing, not in the review). The `async` request
  methods were ordinary nonisolated functions: called from a task of the main actor, each first
  moved to the global executor and queued its line from there. Two requests started from two
  tasks therefore had no order. The agent's scene renderer sent `pause` and `resume` exactly
  that way, and in one run of its tests a pause followed at once by a resume left the host
  paused for good. Measured here with the old methods put back: of 60 pairs of pause, resume,
  each from two tasks created one after the other, 8 left the host paused (rounds 0, 12, 16, 28,
  31, 35, 37, 55). Now the methods take the caller's isolation and `post` queues without any
  task; the same test passes, and 200 posted requests come back in the order they were made
  (`RequestOrderTests`).

The suite is 120 tests with them. The test host got four more faults for this:
`grow-on-load`, `grow-while-running`, `frames-fail-after`, `frames-fail-from-load` (README,
"scenehost-test").

## Increment 4 additions (2026-11-18)

For the playback options of the agent and for its choice between two engines, protocol v1 got
more optional parts (README section 3, "Optional parts"): `takes`, `rateMin` and `rateMax` in
`hello`; the requests `setVolume`, `setRate` and `setOptions`; `volume`, `rate`, `scaling`,
`background`, `flip` and `scale` in `load`; `scale` in `resize`; `unchanged` in `stats`. The
protocol number is still 1. All measured in the tests of this package (`IncrementFourTests.swift`,
15 tests; the suite is 135 tests with them) against `scenehost-test`, which takes all seven
parts by default and none with `--takes none`:

| Addition | What the tests show |
|---|---|
| `takes` | By default the test host lists all seven names; with `--takes none` it lists an empty array, refuses every optional request by name (`this host does not take scaling, scale, fps`) and goes on drawing; with `--takes setVolume,fps` exactly those two work. A host without the field decodes as "no list" |
| `setVolume`, `volume` in `load` | The yellow square of the test host is (255 v, 255 v, 0): (51, 51, 0) after a load with 0.2, (153, 153, 0) after `setVolume` 0.6 in the same pool with the frame numbers going on, and still that after a `resize` |
| `setRate`, `rate` in `load` | The clock of the frames ran 3.2 to 4.6 times the wall clock at rate 4 and 0.18 to 0.32 times at 0.25 (the limits the test allows; a debug build with other tests running), never went back, and kept the rate over a `resize`. With `--rate-range 0.5-2` `hello` carries the limits and `setRate` 3 is refused with them |
| `scaling`, `background` | A scene of 200x50 in an output of 256x160: `fit` puts the pattern into rows 48 to 111 with the background colour above and below, `stretch` fills the output, `center` shows 200x50 pixels in the middle with a new colour around them, `fill` crops left and right. All four in one pool: nothing is loaded |
| `flip`, `scale` | Mirrored quarters and a bar that runs from the right; a bar of 16 pixels at scale 0.5, 8 at 1, 32 after a `resize` with scale 0.25 |
| `fps` in `setOptions` | 15 to 25 frames in 2 s at 10 per second, in the same pool with the numbers going on; 500 is refused; a `resize` keeps the rate |
| `unchanged` in `stats` | With `--fault still-after-frames=4` exactly four frames arrive in more than four seconds, `stats` lines keep coming with a count that only grows (above 60), `skipped` stays 0, the clock goes on, and the client does not take the host for hung. A host that draws on every tick never writes the field |

**A start time of 1.7e308 was accepted** (reported by the colleague who wrote the second host).
What happened: the encoder rounded `time` to six decimal places by multiplying with a million,
which overflows to infinity for a number that large, and infinity is written as JSON `null`. The
host read "no start time", started its clock at 0 and loaded the scene, although it refuses a
start time above 1,000,000,000 s. The value never reached the host as sent. Fixed in the codec
(`ProtocolCodec.rounded`: a number too large to be scaled is written as it is; it has no decimal
places to round), and the Swift runtime now has the same limit as the second host
(`SceneHostRuntime.maximumStartTime`), so both refuse it with `the start time ... is above the
limit of 1000000000 s`. Tests `aStartTimeTooLargeToRoundTravelsAsItIs` (the line carries no `null` and decodes
back to 1.7e308; 12.34567891 is still written as 12.345679) and `aStartTimeBeyondTheLimitIsRefusedByTheHost` (1.7e308 and 2,000,000,000 refused,
1,000,000,000 loads), and through the client against the second host in its own package.

**Metal's shader cache** is now named in README section 1 as the one place a Metal host writes
outside its two directories. It was observed in the review of the second host (`libraries.list`
grew by 56 bytes during one load); no test of this package looks there, and the test host does
not use Metal.

Not run: a host that takes `scaling`, `flip` or `scale` other than the test host (neither real
host takes them, on purpose; their READMEs say why); a client older than the additions against
a new host (covered by the rule that unknown fields are ignored and by `takes` being optional).

## Finishing round of increment 4: `buttons` (2026-11-28)

The agent forwards clicks on the desktop to a scene (docs/02-architecture.md, "Clicks on the
desktop"). The field `buttons` has been in the `pointer` request since the first version of the
protocol; what was missing was a way for a client to know whether a host does anything with it,
because the agent installs its monitor for the mouse button only while a wallpaper that takes
clicks is playing. So `buttons` became a `takes` name (README, "Optional parts"). No message
changed its shape; the protocol number is still 1.

- The runtime hands the engine the buttons of a request only when the engine lists `buttons`,
  and 0 otherwise (`SceneHostRuntime`, the `pointer` case). A host that does not list it can
  therefore never act on a button a client sends by mistake.
- Of the hosts here: `scenehost-test` lists it by default, the wm host lists it (its engine
  calls `cursorDown`, `cursorUp` and `cursorClick` of the scene's scripts; tested there), the
  mirage host does not (its engine has no button input).
- `scenehost-test` shows a click, so that a picture can prove the whole path: next to the
  pointer square that is magenta while button 1 is down, a click leaves an orange square of
  96x96 pixels where the button went down, until the next load.

Measured in `ButtonTests.swift` (3 tests; the suite is 138 with them): at 256x160 a press at
(0.25, 0.75) makes the square there magenta and leaves no mark; the button stays down while the
pointer goes to (0.75, 0.25); its release there leaves the mark around (63, 119), where it went
down, and the square is cyan again; a second click keeps the first mark; the right button alone
is no click; a load clears the marks. With `--takes setMuted,fps` the square stays cyan under
`buttons` 1 and no mark appears; with `--takes buttons` `hello.takes` is `["buttons"]`.
`thePointerReachesTheHost` (an older test) pressed button 1 and then moved on with no button:
that is a click now, and the test expects the mark where it expected the white of the quarter.

Not run: a client older than this against a host that lists `buttons` (it sends 0, as before).


## Increment 5 additions: looking at a frame (2026-11-28)

For the agent's picture check (Packages/WallpaperAgent, "A scene that draws nothing"). Nothing
of the protocol changed (still version 1): the check reads frames the client already has.

- `SceneSurface.pixels(_:at:)` (SceneHostProtocol): several pixels of a surface under one read
  lock. Nil for a surface that is not BGRA, cannot be locked, or a place outside it.
- `scenehost-test --picture flat`, `flat=<r>,<g>,<b>`, `flat-for=<seconds>`: a picture that is
  one colour everywhere, always or for the first seconds of the scene clock after a load. A
  value that makes no sense is a usage error (exit 64).
- Tests: `PictureTests` (4). SceneHostKit 142 tests in 25 suites passed (138 in 24 before).


## Review of increment 5: the whole frame (2026-11-28)

The agent's picture check read a few hundred single pixels of a frame and missed a line two
pixels thick. It reads the whole frame now, and the reading lives here because it is about the
frame format.

- `SceneSurface.colourRange(_:stopBeyond:)` (SceneHostProtocol) with the type `ColourRange`:
  the lowest and highest value of each colour channel over every pixel, under one read lock,
  alpha ignored, nothing copied. A row that equals the row above it byte for byte is only
  compared (`memcmp`); rows that differ are counted in bands of 64 rows with
  `vImageHistogramCalculation_ARGB8888` (Accelerate is linked by SceneHostProtocol for this
  alone). With `stopBeyond` the reading ends after the first band whose spread goes beyond the
  limit (`complete` is false then). Nil for a surface that is not BGRA with four bytes per
  pixel, or that cannot be locked.
- `SceneSurface.pixels(_:at:)` stays as a general helper; the agent no longer uses it.
- `scenehost-test --picture line=<thickness>` and `dot=<size>`: black with a white line across
  the whole width, or a white square, standing still at a third of the height (and of the
  width). They are what the old grid missed: at 320x200 the line lies on row 66 and the dot
  at column 106, between the points that were read.
- Tests: `PictureTests` has 8 (4 new: the range covers every pixel, the spread and the early
  end, a surface that is not a frame, the line and the dot of the host). SceneHostKit 146 tests
  in 25 suites passed (142 before).


## Increment 6: the audio ring, the `audio` request, the options of Wallpaper Engine (2026-11-28)

What was decided, and why:

- **A file, not a socket.** The ring is a plain file in the agent's run-time directory mapped
  `MAP_SHARED` by everyone: the audio helper (a separate application, started through
  LaunchServices) writes from its I/O proc, where nothing may block or allocate; a socket or a
  Mach message would need a thread of its own on the writer's side. Readers poll every 8 ms
  (the hosts) or as they like (the agent's analysis). The layout is in the README.
- **Atomics in C.** Swift's `Synchronization.Atomic` cannot be laid over memory that another
  process maps; the accessors are `static inline` C11 functions in `dg_audio_ring.h`
  (`atomic_load_explicit` acquire, `atomic_store_explicit` release, one fetch-add for the
  sequences), which the Swift writer and reader call and which a C++ host can include as it is.
  The Swift writer's methods are plain loops over raw pointers into the mapping: no allocation,
  no lock, no Objective-C, no logging (checked by reading the code; no tool here measures it).
- **Overrun and torn frames.** A writer publishes at most `capacity / 4` frames at a time
  (`max_write_frames`), so a reader knows which slots the writer may be filling while it copies:
  after the copy it reads the count again and drops the frames that may have been overwritten.
  A reader that fell further behind than `capacity − max_write_frames` skips to the newest.
  After the review of 2026-11-28 the writer also puts a release fence after each count it
  publishes: without it the samples of the next chunk could have become visible before the
  count of the one before (a release store does not order the stores after it), so that a
  reader almost a full ring behind could take a few overwritten samples for intact ones. No test
  can make that reordering happen on demand; the writer and reader tests still pass with it.
- **Restart.** `generation` changes every time a writer begins (the helper restarts, the device
  or the rate changes); a reader that sees a new one starts at the beginning of the new stream.
  The first read of a reader starts at the newest 1/30 s, not at whatever the ring held.
- **Hostile files.** The header is read with `pread` and checked before anything is mapped;
  the reader maps exactly the size its own checked geometry needs and never reads the static
  fields again; the file's size is checked with `fstat` before every read, so a file that
  shrank stops the reader instead of faulting. The one window that is left (a truncation
  between that `fstat` and the copy) is written down in the README.
- **Samples are sanitised by the reader** (not finite: 0; beyond full scale: clamped), so that
  no consumer has to trust the writer.
- **The feeder rests.** A host's feeder wakes only while a ring is given, `enabled` is true and
  a scene plays; a paused host keeps its one wake-up every 2 s (the protocol's promise).
- **The engine options are one `takes` name each**, as the contract asks ("takes named after
  them"), although the `wm` host takes all eight or none: a host that had a colour pass and no
  filter could say so. `EngineOptions` (every value filled in) is what a host keeps for its
  scene so that a `setOptions` of one name keeps the others.
- **The test host draws the colour options and reports the rest**, so that the agent's tests can
  check its own path with pictures (the sound bar, the quarters) and with a log line.
- **Synthetic sources live here**, with the ring, so that the agent's `DRIFTGLASS_TEST_AUDIO`,
  the viewer's `--audio` and the `wm` host's `--audio-probe` make the same sound from the same
  text (default level −12 dBFS; the sweep is 20 Hz to 20 kHz, exponential, in 10 s).

Tests (`AudioRingTests`, `IncrementSixTests`): the layout byte by byte against the README and
the C header; mono, separate and wide frames; one writer at 48 kHz in 10 ms blocks with three
readers on threads of their own every 4 ms for 2 s: every reader got every frame once, in
order, nothing skipped; an overrun (13000 frames into a ring of 4096: 3072 read, the rest
skipped, the newest last); a writer that begins again at another rate; fifteen hostile files
(missing, directory, named pipe, empty, short, wrong magic, version, header size, channels,
capacity 5000, 0 and 2^31, wrong largest write, shorter than its capacity) each with its own
reason, and in a valid file NaN, infinite and out-of-range samples, a count of 2^64 − 1, a
sample rate of 0, a capacity changed under the mapping, the file truncated under the mapping;
the control fields between this process and `scenehost-test --audio-ring-helper` (wanted one
way; idle, capturing, granted, the helper's pid, its tone at −12 dBFS (peak 0.251), not
running with pid 0 the other way); the feeder (nothing while not active, about 48000 frames a
second, the level falls to 0 when the writer stops, a new file at the path is followed, a
failed request leaves no ring); sources, WAV and the resampler; the codec of the new request,
options and `stats` fields; the test host's bar, `readsAudio`, hostile rings and filters,
colour options live and from a load; the viewer's `--audio`, `--option`, `--time`.

One existing test was changed in this round: `tenThousandFramesDoNotLeakPortRights` compared the
client's port count before and after 10,000 frames with `abs(...) <= 8`. With the new suites
running in parallel in the same test process it once saw 98 names before and 87 after: the
other tests had let go of theirs. A leak is growth; the check is now `after − before <= 8`.

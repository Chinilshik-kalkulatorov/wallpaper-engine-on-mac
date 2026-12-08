# SceneHostKit

A scene host is a separate process that renders one Wallpaper Engine scene into `IOSurface`s at a
fixed size and frame rate. This package holds everything about that boundary and no engine code:

| Part | What it is |
|---|---|
| **Protocol v1** | Specified in this file. A host in any language can be written from it |
| `CSceneHostTransport` | The one Mach message of the protocol, in plain C (`dg_transport.h`, `dg_transport.c`); a C or C++ host can compile the two files as they are |
| `SceneHostKit` (library) | `SceneHostClient`: starts a host, loads an item, delivers frames, watches for hangs, ends the host. `SceneSurfaceLayer`: a `CALayer` that shows the frames. This is what the agent links |
| `SceneHostRuntime` (library) | The host side for hosts written in Swift: protocol loop, surface pool, frame timer, scene clock, statistics. An engine implements `SceneEngine` |
| `SceneHostAudio` (library, increment 6) | The audio ring (specified in this file, "The audio ring"): `AudioRingFile` (make or open it for writing), `AudioRingWriter` (real-time safe), `AudioRingControl` (the agent's and the helper's fields), `AudioRingReader`, `AudioRingFeeder` (what a host runs), and the synthetic sources (`AudioTestSignal`, `AudioTestSource`, `AudioRingPump`, `WAVSound`, `AudioLinearResampler`). Foundation and Darwin only. `SceneHostKit` re-exports it |
| `CSceneHostAudio` | The ring's layout in plain C (`dg_audio_ring.h`): offsets, constants and the atomic accessors, so that a C or C++ host can read the ring with that one header |
| `scenehost-test` | A host without an engine: a generated moving pattern, and switches to misbehave on purpose |
| `scenehost-view` | Development viewer: frame N to a PNG, or a small window |

No third-party code. Swift 6 language mode, Command Line Tools only.

```sh
cd Packages/SceneHostKit && ../../tools/with-build-lock.sh swift build -j 2
tools/swift-test.sh Packages/SceneHostKit          # 169 tests, about 75 s (one test runs 10,000 frames)
```

Experiment records and measurements: `NOTES.md`.

---

# Protocol v1

## 1. Processes and channels

The **client** starts the **host** as a child process and gives it three descriptors:

| Descriptor | Direction | Content |
|---|---|---|
| standard input | client to host | requests, JSON lines |
| standard output | host to client | events, JSON lines |
| standard error | host to anywhere | human-readable log; not part of the protocol |

Command line of the host, added by the client:

```
<host> --rendezvous <name>                  default transport (section 5.1)
<host> --surface-transport global-id        deprecated fallback (section 5.2)
```

Rules for the host:

- **It exits when its standard input reaches end of file**, whatever else it is doing, within two
  seconds. This is what guarantees that a dead client leaves no host behind. Read the input on a
  thread of its own, so that a stuck render thread cannot prevent the exit.
- **It exits when its parent process ends** (the client started it, so the client is its parent).
  This covers the case the first rule cannot: some other process still holds the writing end of
  the input pipe. A host watches for it with a kernel event (`EVFILT_PROC` with `NOTE_EXIT` on
  `getppid()`, in Swift a `DispatchSource` process source), and exits at once when `getppid()` is
  already 1 at start. Added on 2026-11-18 (increment 3); the Swift runtime does it.
- It writes nothing but protocol lines to standard output. (A host should move the descriptor aside
  at start and point descriptor 1 at standard error, so that a stray `printf` in a library cannot
  corrupt the stream. The Swift runtime does this.)
- It ignores `SIGPIPE` and exits when a write to standard output fails.
- It opens no window, and it writes only below the two directories named in `load`.
  **One exception that no host can avoid:** a host that draws with Metal makes the Metal
  framework keep its own per-user shader cache, `<DARWIN_USER_CACHE_DIR>/com.apple.metal/<number>/`
  (`libraries.list`, `libraries.data`, `functions.list`, `functions.data`), and Metal writes there
  whenever a shader is compiled that it has not seen, whatever `cacheDir` says and also without
  one (seen on 2026-11-18 in the review of the second host: `libraries.list` grew by 56 bytes
  during one load). The directory belongs to the system, holds compiled shader code and nothing
  of the scene, and a program cannot move it or switch it off.

## 2. Lines

- One message is one line: a JSON object in UTF-8, ended by a line feed (`\n`). A carriage return
  before the line feed is tolerated. Empty lines are ignored.
- A line has at most 1,048,576 bytes. A longer request is dropped by the host with an `error` event
  (and gets no `reply`); a longer event is a protocol violation. `SceneHostClient` never sends a
  longer request: it fails with `requestTooLarge` before anything is written.
- Arrays and objects nest at most **64 levels** deep in a line, the line's own object included (so
  a property value may nest 62 levels). Both sides check this on the raw text, without recursion,
  before they parse: a deeper request is dropped by the host with an `error` event and no
  `reply`, a deeper event is a protocol violation, and `SceneHostClient` refuses to send a deeper
  request (`requestTooDeep`). Reason: JSON parsers recurse once per level, and a short line nested a
  few hundred levels deep overflows the stack of a worker thread.
- Inside a line, control characters must be escaped (any standard JSON writer does that).
- Unknown fields are ignored. A client ignores events of an unknown `type`; a host answers a request
  of an unknown `type` with a failed `reply`.
- Numbers are JSON numbers. "Integer" below means a number without a fraction.
- Paths are absolute.

## 3. Requests (client to host)

Every request has `seq` (integer, 0 or more, chosen by the client, never reused) and `type`. Every
request gets **exactly one** `reply` event with the same `seq`. Requests are handled in the order
they arrive.

| `type` | Fields | Meaning |
|---|---|---|
| `load` | see below | Load an item and start rendering. Replaces whatever is loaded |
| `setProperties` | `properties`: object | Change user properties of the loaded scene. The reply may carry `reload` (section 4) |
| `setMuted` | `muted`: boolean | **Optional request** (added in increment 3). Switch the scene's own sound off or on while the scene runs. A host or engine that cannot answers with a failed `reply`; the client then sends a new `load` with the value |
| `setVolume` | `volume`: number 0...1 | **Optional request** (increment 4, `takes` name `setVolume`). Loudness of the scene's own sound while it is not muted |
| `setRate` | `rate`: number above 0 | **Optional request** (increment 4, `setRate`). How fast the scene clock runs; 1 is real time. A host whose engine has limits says them in `hello` and refuses a rate outside them |
| `setOptions` | any of `scaling`, `background`, `flip`, `scale`, `fps`; since increment 6 also `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`, `filterStrength`, `parallax` | **Optional request** (increment 4). Changes the values that are given, in the running scene. A value whose part the host does not take makes the whole request fail, and nothing changes. See "Optional parts" |
| `audio` | `ring`: string (absolute path) or null; `enabled`: boolean | **Optional request** (increment 6, `takes` name `audio`). Sound for scenes that read it: the host reads the agent's audio ring (section "The audio ring") and hands every new frame to its engine while `enabled` is true; null or `enabled` false is silence. **Needs no loaded scene** and is kept across `load`, `resize` and `unload`. The host opens the ring when the request comes: a ring it cannot open makes the request fail with the reason (`the audio ring cannot be read: the ring file does not start with "DGAR" ...`), and the host then reads none |
| `pause` | | Stop rendering and the scene clock. Idempotent |
| `resume` | | Start again where the clock stopped. Idempotent |
| `pointer` | `x`, `y`: numbers 0...1; `buttons`: integer (optional, default 0) | Pointer position, origin at the top left of the picture, y grows downwards. `buttons` is a bit mask of the buttons that are down: 1 left, 2 right, 4 middle. A press is a `pointer` with the bit set, its release the next one without it; there is no other word for a click. A button reaches the engine only in a host that lists `buttons` in `takes` (see "Optional parts") |
| `resize` | `width`, `height`: integers; `fps`: number (optional); `scale`: number (optional, increment 4) | New output size. Answered like a `load` |
| `unload` | | Stop rendering and free the scene. Succeeds when nothing is loaded |
| `quit` | | Reply, then exit with status 0 |

`setProperties`, `setMuted`, `setVolume`, `setRate`, `setOptions`, `pause`, `resume`, `pointer` and
`resize` fail with the error text `no scene is loaded` when nothing is loaded. `audio` does not.

**What was added to version 1 and stays optional.** Both sides ignore unknown fields and a host
answers an unknown request with a failed reply, so these work between a new client and an old
host and the other way round, and the protocol number is still 1:

| Addition | A side that does not have it |
|---|---|
| `setMuted` request | The host answers `unknown request "setMuted"`; the client loads again with `muted` set |
| `time` in `load` | The host starts its scene clock at 0 |
| `reload` in the reply to `setProperties` | The client loads nothing again; such a property shows at the next load |
| `takes` in `hello` (increment 4) | The client takes a host without the list for one that takes none of the parts below (and still tries `setMuted`, as before) |
| `setVolume`, `setRate`, `setOptions`; `volume`, `rate`, `scaling`, `background`, `flip`, `scale` in `load`; `scale` in `resize` (increment 4) | The host answers `unknown request` (or, for a part it does not take, `this host does not take ...`) and ignores the fields of a `load`; the client only sends what `takes` lists and does the rest itself where it can |
| `unchanged` in `stats` (increment 4) | The client reads 0: a host that publishes a frame on every tick has nothing to count |
| `buttons` as a `takes` name (finishing round of increment 4) | A host without it is told no button by its own runtime, whatever a client sends; a client sends a button only to a host that lists it (the agent watches the mouse button at all only then) |
| `audio` request; `readsAudio`, `audioFrames`, `audioPeak` in `stats` (increment 6) | The host answers `unknown request "audio"` (a host of this repository that does not take it: `this host does not take audio`); its `stats` leave the three fields out, which the client reads as "says nothing" (nil) |
| `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`, `filterStrength`, `parallax` in `load` and `setOptions` (increment 6) | A host ignores them in a `load` and refuses them by name in `setOptions` (`this host does not take color, hue`); the client does what it can itself (the agent puts the colour options on its layer) |

### Optional parts (increment 4)

A host says in `hello` which of these it implements: `"takes":["setMuted","setVolume","setRate","fps"]`.
The names:

| `takes` | What the host then does | A client without it |
|---|---|---|
| `setMuted` | the `setMuted` request | loads again with `muted` |
| `setVolume` | the `setVolume` request, and `volume` in `load` | has no volume for this scene |
| `setRate` | the `setRate` request, and `rate` in `load`. `rateMin` and `rateMax` in `hello` are the rates the engine can play at, when it has limits; a `load` or a `setRate` outside them is refused (`the rate 3.0 is outside 0.1...2.0, which is what this engine plays at`) | has no rate for this scene |
| `scaling` | `scaling` (`fill`, `fit`, `stretch`, `center`) and `background` (`"r g b"`, 0...1) in `load` and `setOptions`: the host places the scene in its output itself and draws what the scene does not cover in the background colour. Default: `fill`, which is what every host does | asks for an output of the scene's own shape and places the frame itself (the agent's layer does; `loaded.scene` gives the size) |
| `flip` | `flip` in `load` and `setOptions`: the picture is mirrored left to right, the pointer with it | mirrors the frame itself |
| `scale` | `scale` (above 0 up to 1) in `load`, `resize` and `setOptions`: the scene is drawn with this share of the output's pixels and scaled up into the surface | asks for a smaller output and scales the frame up itself, which also makes the surfaces smaller |
| `fps` | `fps` in `setOptions`: a new frame rate without a new load | sends a `resize` with the new `fps` |
| `buttons` | does something with `buttons` in `pointer`: a mouse button that goes down and comes up over the picture (bit 0 is the left one). The field itself has been in `pointer` since the first version; the name says that the engine acts on it | sends no button (always 0), and does not watch the mouse button for this scene |
| `audio` (increment 6) | the `audio` request; `stats` carry `readsAudio`, `audioFrames` and `audioPeak` | gives such a host no sound; its scenes draw their resting state |
| `color` | `color` (boolean, default false) in `load` and `setOptions`: Wallpaper Engine's «Показать настройки цвета»; the four sliders below are in force while it is true | applies the colours to its layer itself, or has none |
| `brightness`, `contrast`, `saturation`, `hue` | each a number 0 to 100 (default 50, which changes nothing), in `load` and `setOptions` | as `color` |
| `filter` | `filter` (string, default `""`): Wallpaper Engine's «Фильтр изображений», the stem of a colour table `<assets>/materials/lut/<stem>.tex`. `""` is none. The protocol allows only 1 to 64 of `[A-Za-z0-9._-]` and not `.` or `..` (no path, no way out of that folder); anything else is a bad field. A host refuses a name whose file is not in the load's assets folder (and any name when the load named no assets folder), in `setOptions` and before a `load` starts | has no filter for this scene |
| `filterStrength` | a number 0 to 100 (default 100) | as `filter` |
| `parallax` | a boolean (default true): mouse parallax, for scenes whose camera follows the pointer | has no switch for it |

Each option name of increment 6 is its own `takes` name (`HostTake.engineOptions` lists the
eight in the order of the contract's table). The options are kept by the host for the scene it
shows: a `setOptions` with one of them keeps the others, a `resize` keeps all, a `load` starts
from the defaults with the values it carries. `rate` of the contract's table is the `rate` of
`load` and the `setRate` request of increment 4 (`takes` name `setRate`). `EngineOptions` is the
Swift form with every value filled in, `EngineOptionDefaults` the defaults and the name rule.

`fps` in `load` and `resize` belongs to the protocol proper and needs no entry.

What the three hosts of this repository take:

| Host | `takes` | Why not the rest |
|---|---|---|
| `scenehost-test` | all seventeen by default (`HostTake.all`); `--takes none` or `--takes a,b` for fewer | |
| `driftglass-scenehost-mirage` | `setMuted`, `setVolume`, `setRate`, `fps` | The engine draws a scene one way only (covering the output) and has neither a mirror nor a render scale. It has no button input either: its scripts get the pointer's position and no `cursorDown`, `cursorUp` or `cursorClick`. It has no audio analysis and no colour pass (increment 6) |
| `driftglass-scenehost-wm` | `setMuted`, `setVolume`, `setRate` (0.1 to 2), `fps`, `buttons`, `audio`, `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`, `filterStrength`, `parallax` | The engine has a scaling mode, a mirror and a render scale, but its bars have the scene's own colour, which cannot be set, and the protocol promises `background`; mirror and scale the client does with the same result and smaller surfaces |

### load

```json
{"seq":1,"type":"load","item":"/Users/x/items/123","assets":"/Users/x/assets","width":2560,"height":1664,"fps":30,"properties":{"schemecolor":"0.1 0.2 0.3"},"cacheDir":"/c","storageDir":"/s","muted":true,"time":0}
```

| Field | Type | Meaning |
|---|---|---|
| `item` | string | Folder that holds `project.json` |
| `assets` | string or null | The Wallpaper Engine `assets` folder. The host never searches for one |
| `width`, `height` | integers | Output size in **pixels**, at least 16x16 and at most `maxWidth` x `maxHeight` of `hello` |
| `fps` | number, 1...240, default 30 | Frame rate |
| `properties` | object, default `{}` | User property overrides by name. A value is what Wallpaper Engine stores for that property: a colour is the string `"r g b"` with components 0...1, a slider is a number, a checkbox is a boolean, a combo is its option value |
| `cacheDir` | string or null | The only directory the host may use for caches. Null: no disk cache |
| `storageDir` | string or null | The only directory the host may use for persistent scene data (script `localStorage`). Null: memory only. Give each item its own |
| `muted` | boolean, default **true** | The scene's own sound is played only when this is false |
| `time` | number, 0 to 1,000,000,000, default 0 | **Optional** (added in increment 3). Where the scene clock starts, in seconds. A client that ended a host and starts another one for the same wallpaper passes the `time` of the last frame it showed, so that everything driven by the clock goes on from there. Scene-internal state (particles, script variables) starts afresh all the same. A larger value is refused before the load starts (`the start time ... is above the limit of 1000000000 s`): a clock that large no longer moves |
| `volume`, `rate`, `scaling`, `background`, `flip`, `scale` | see "Optional parts" | **Optional** (increment 4). How the scene starts. A host reads the ones it takes and ignores the others; a value of the wrong type or outside what the protocol allows (a volume of 2, a colour that is not three numbers) makes the request a bad one, with a failed `reply` naming the field |
| `color`, `brightness`, `contrast`, `saturation`, `hue`, `filter`, `filterStrength`, `parallax` | see "Optional parts" | **Optional** (increment 6). The same rules; a slider outside 0 to 100 or a `filter` that is not a plain name is a bad field |

What the host sends for a `load` (and for a `resize`), in this order:

1. If the engine loaded the item: the surface message (section 5.1; nothing for `global-id`).
2. `loaded` with the same `seq`: the result, with everything the engine can say about it. A
   surface hand-over that failed makes it a failed load (`ok` false, `error` says why).
3. If the load succeeded: `surfaces`.
4. `reply` with the same `seq`: `ok` true, or false with the error text of `loaded`.
5. `frame` events.

A request the host refuses before it starts (size above the limit, bad frame rate, relative path)
leaves the loaded scene as it is. **A load or resize that fails after that leaves the host with no
scene.** A host must report a load that would draw nothing (no object could be built) as a
failure, not as a success with an empty picture.

`resize` keeps the scene clock, the pause state, the frame numbering and every property value
(overrides of the load plus later `setProperties`). The engine may restart scene-internal state
(particles, script variables).

## 4. Events (host to client)

### hello

The first line, sent once, without being asked:

```json
{"type":"hello","protocol":1,"engine":"mirage","engineVersion":"a0c3335+driftglass.2","pid":4242,"maxWidth":2560,"maxHeight":1664,"transport":"mach-rendezvous"}
```

`protocol` is 1. `pid` is the host's process id. `transport` is the surface transport this process
will use. The client ends a host whose first line is anything else, whose `protocol` differs from
its own, whose `pid` is not the child's, or whose `transport` is not the one it asked for.

Optional fields (increment 4): `takes`, an array of the names of "Optional parts" (an empty array
says "none of them"; no field at all is an older host), and `rateMin`, `rateMax`, the rates the
engine can play at when it has limits.

```json
{"type":"hello","protocol":1,"engine":"wm","engineVersion":"a27c032+driftglass.2","pid":4242,"maxWidth":2560,"maxHeight":1664,"transport":"mach-rendezvous","takes":["setMuted","setVolume","setRate","fps"],"rateMin":0.1,"rateMax":2}
```

### reply

```json
{"type":"reply","seq":3,"ok":true}
{"type":"reply","seq":3,"ok":false,"error":"no scene is loaded"}
{"type":"reply","seq":4,"ok":true,"reload":["tilesize"]}
```

`reload` (optional, only in a successful reply to `setProperties`, left out when empty): the
names of properties whose new value the engine took but **cannot show in the running scene**,
because it reads them only while it loads. The host keeps the values (a later `resize` uses
them); the client makes them visible by sending `load` again with all values, in the same host
process, with `time` set to the clock of its last frame.

### loaded

```json
{"type":"loaded","seq":1,"ok":true,"diagnostics":[],"unresolved":["models/util/solidlayer.json"],"issues":[{"kind":"model","object":1,"message":"model not found: models/util/solidlayer.json"}],"properties":[{"name":"tilecolor","type":"color","label":"Tile colour","value":"1 0.5 0"}],"scene":{"width":1280,"height":720,"drawableObjects":3,"layersBuilt":2}}
```

| Field | Type | Meaning |
|---|---|---|
| `seq` | integer | The `load` or `resize` this answers |
| `ok` | boolean | False: nothing is loaded, `error` says why |
| `error` | string | Only when `ok` is false |
| `diagnostics` | array of strings | Notes that are not failures (what is switched off, script console output) |
| `unresolved` | array of strings | Resource paths the engine asked for and found nowhere |
| `issues` | array | What is missing or failed. `kind`: `model`, `material`, `shader`, `texture`, `effect`, `particle`, `puppet`, `text`, `target`, `script`, `pipeline`, `sound` or `other`. `object`: scene object id, when known. `message`: text |
| `properties` | array | The user properties as the engine sees them: `name`, `type` (the Wallpaper Engine type string), `label`, `value` (the value in effect), and when the project has them `min`, `max`, `step`, `options` (array of `label` and `value` strings) |
| `scene` | object, optional | `width`, `height` (authored size), `drawableObjects` (objects meant to draw), `layersBuilt` (how many of them the engine built) |

`ok` true with a non-empty `issues` means: it plays, with parts missing.

### surfaces

```json
{"type":"surfaces","generation":1,"count":3,"width":2560,"height":1664,"pixelFormat":"BGRA","colorSpace":"sRGB","transport":"mach-rendezvous"}
```

A new pool. `generation` starts at 1 and grows by one with every pool of this host process.
`count` is 3 to 16. With `"transport":"global-id"` there is also `ids`, an array of `count`
surface ids. The client obtains the surfaces (section 5) before it reads on; from then on frames
of older generations are ignored.

### frame

```json
{"type":"frame","generation":1,"surface":2,"frame":17,"time":0.566667,"renderMs":1.25,"gpuMs":0.31}
```

| Field | Meaning |
|---|---|
| `generation`, `surface` | Which surface holds the frame: index into the pool of that generation |
| `frame` | Frame number: 1 for the first frame after a `load`, then counting up. Numbers continue across `pause` and `resize` |
| `time` | Scene clock of this frame in seconds: time spent running since the load, without the paused time |
| `renderMs` | Wall time from the start of the frame to the end of its GPU work |
| `gpuMs` | GPU execution time; 0 when the engine cannot measure it |

### stats

```json
{"type":"stats","footprint":104857600,"fps":30,"frames":60,"skipped":0,"paused":false,"loaded":true,"time":2}
```

`footprint`: physical footprint of the host in bytes (`task_info`, `TASK_VM_INFO`,
`phys_footprint`). `fps`: frames published per second since the previous `stats`. `frames`: frames
published since the load. `skipped`: timer ticks since the load that produced no frame.
`time`: scene clock.

`unchanged` (optional, increment 4, left out while it is 0): ticks since the load on which the
engine ran and found that the picture of the last frame is still the right one, so that no frame
was published. This is how a host whose engine draws on demand stays distinguishable from one
that stopped: a scene in which nothing moves publishes one frame and then only `stats` lines, with
`frames` standing and `unchanged` growing. A client that judges a host by its frames (the agent
fails a host that should play and has shown nothing for ten seconds) must take a growing
`unchanged` for a sign of life. A tick that was lost (no free surface, a failed frame) is
`skipped`, never `unchanged`.

```json
{"type":"stats","footprint":104857600,"fps":0,"frames":1,"skipped":0,"paused":false,"loaded":true,"time":2,"unchanged":59}
```

Three optional fields of increment 6, written only by a host that says them (a client reads a
missing one as "the host says nothing"):

| Field | Meaning |
|---|---|
| `readsAudio` | boolean: the scene shown reads the sound (the engine's own mark: an audio spectrum in a shader, `registerAudioBuffers` in a script, audio-processing particles). Reported **whether or not sound is delivered**, so that the agent knows the demand before it captures anything. False without a scene. The `wm` host writes a `stats` line at once when the mark comes, so the client need not wait two seconds |
| `audioFrames` | integer: frames of the audio ring handed to the engine since the host started (at the ring's rate). Grows only while a ring is given, `enabled` is true and a scene plays |
| `audioPeak` | number 0 to 1: the largest of the 128 values of the engine's current spectrum (the `wm` host), or the largest absolute sample of the ring's newest 1/30 s (the test host). 0 in silence: the engine lets its spectrum fall to 0 within 250 ms of the last frame |

```json
{"type":"stats","footprint":180355072,"fps":30,"frames":300,"skipped":0,"paused":false,"loaded":true,"time":10,"readsAudio":true,"audioFrames":480000,"audioPeak":0.8125}
```

### log, error

```json
{"type":"log","level":"info","text":"..."}
{"type":"error","text":"frame failed: ...","fatal":false}
```

`level` is `debug`, `info`, `warning` or `error`. After an `error` with `fatal` true the host exits
with a status other than 0.

### Keep-alive

- `stats` is sent every 2 seconds in every state: without a scene, running and paused.
- **While a scene is loaded and not paused, the host writes at least one line per second.** Frames
  count. When no frame was written for a second (a frame rate below 1, or every tick skipped), an
  extra `stats` is written.
- These lines must come from the thread that renders, because their purpose is to prove that it
  is alive: a scene script in an endless loop stops them.
- While a `load` or `resize` is being answered the host may be silent for as long as the load takes.

The client's side of this: silence longer than its limit (5 s by default; 60 s while a `load` or
`resize` is unanswered; 10 s before `hello`) means the host hangs. It is killed and reported as hung.
A host that keeps writing lines but does not answer is caught by a second limit: the oldest
unanswered request must be answered within 60 s (`load`, `resize`) or 10 s (anything else),
counted from when it was sent or the request before it was answered, whichever is later (requests
are answered in order). A host that misses it is killed and reported as `unanswered`.

A third limit is on memory, because silence is allowed for a minute while a scene loads and an
engine may run scene scripts then: the client reads the host's physical footprint (twenty times a
second while the host may be working, four times a second while it is paused or has no scene)
and kills a host above its limit (1536 MB by default), reported as `overBudget`. A host needs to
do nothing for this.

## 5. How the surfaces reach the client

### 5.1 `mach-rendezvous` (the default)

1. Before it starts the host, the client registers a receive right under a unique name in its
   bootstrap namespace: `bootstrap_check_in(bootstrap_port, name, &port)` (`<servers/bootstrap.h>`).
   The name is shorter than 128 bytes; the client uses
   `dev.driftglass.scenehost.<client pid>.<16 hex digits>`. It passes the name as `--rendezvous <name>`.
2. For every new pool the host makes one send right per surface with `IOSurfaceCreateMachPort`,
   looks the name up with `bootstrap_look_up`, and sends **one** Mach message (below) **before** it
   writes the `surfaces` event. Then it releases its own rights (`mach_port_deallocate`): the
   message carried copies.
3. On `surfaces`, the client receives the message of that generation from its port, checks from
   the kernel-supplied audit trailer that the sender is the host's process, calls
   `IOSurfaceLookupFromMachPort` for every port and releases the port right afterwards. A message of
   an older generation is released and skipped. So is a message from any other process: the name
   is on the host's command line, so any process of the user can send to it, and such a message
   must neither become the pool nor end the host (`SceneHostStatistics.foreignSurfaceMessages`
   counts them).

No port moves per frame. Frames are announced by `frame` lines only.

#### Surface message

`msgh_id` = `0x44475331` (ASCII "DGS1"). `msgh_bits` = `MACH_MSGH_BITS_COMPLEX |
MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0)`. No reply port. Mach message structures are packed to
4 bytes, so with `count` surfaces:

| Offset (bytes) | Size | Content |
|---|---|---|
| 0 | 24 | `mach_msg_header_t`; `msgh_size` = 28 + 12 x count + 20 |
| 24 | 4 | `mach_msg_body_t`; `msgh_descriptor_count` = count (1...16) |
| 28 | 12 x count | `mach_msg_port_descriptor_t` each: `name` = the surface's send right, `disposition` = `MACH_MSG_TYPE_COPY_SEND`, `type` = `MACH_MSG_PORT_DESCRIPTOR`; in pool order |
| 28 + 12 x count | 20 | five `uint32_t` in host byte order: `version` (1), `generation`, `count`, `width`, `height` |

`dg_rendezvous_send` and `dg_rendezvous_receive` in `Sources/CSceneHostTransport` build and parse
exactly this.

### 5.2 `global-id` (deprecated fallback, behind a switch)

The host creates its surfaces with the deprecated `kIOSurfaceIsGlobal` property and lists their ids
in `surfaces`; the client calls `IOSurfaceLookup(id)`. Any process of the user that guesses an id
can read such a surface. It exists because it worked on macOS 26.5.2 when measured and needs no
Mach message; use it only if the rendezvous stops working. The client asks for it with
`configuration.transport = .globalID`, which starts the host with
`--surface-transport global-id`.

## 6. Frames

### Format

- 32-bit BGRA: the bytes of a pixel in memory are blue, green, red, alpha (`kCVPixelFormatType_32BGRA`).
- Opaque: alpha is 255 everywhere. The client treats the picture as opaque.
- Tagged sRGB: the host sets the surface's `kIOSurfaceColorSpace` attachment to the property list
  of the sRGB colour space when it creates the surface.
- **Row 0 is the top row of the picture.** That is how `CALayer.contents` shows an `IOSurface`, and
  it is the row order of a Metal texture.
- All surfaces of a pool have exactly `width` x `height` pixels. A client must refuse a pool that
  does not.

### Who may touch a surface

The host must never draw into a surface the client may be showing. The tools are the IOSurface use
count and one attachment.

- Attachment `DriftglassFrame` (`IOSurfaceSetValue` / `IOSurfaceCopyValue`, a `CFNumber`): the
  number of the frame the surface holds, or -1 while the host draws into it. A new surface has -1.
- **Host, before drawing into a surface**: skip the surface of its last `frame` event; skip a
  surface for which `IOSurfaceIsInUse` is true; set the attachment to -1; check `IOSurfaceIsInUse`
  **again** and skip the surface if it is true now. If no surface is left, skip the frame.
- **Host, when the frame is complete on the GPU**: set the attachment to the frame number, then
  write the `frame` event.
- **Client, on a `frame` event**: call `IOSurfaceIncrementUseCount`; then read the attachment. If
  it is not the frame number of the event, the host has already taken the surface back: call
  `IOSurfaceDecrementUseCount` and drop the frame. Otherwise the frame is valid and stays valid
  until the client decrements the count.

The host stamps first and checks second, the client marks first and checks second. Whatever the
timing, at least one of them sees the other and backs off, so a frame the client accepted is never
drawn over. Use counts are per process and disappear with a process that dies.

With a pool of three: one surface on display, one published or in flight, one free to draw into.
A client that falls behind makes the host skip frames; nothing queues.

**A pool can be exhausted from outside.** The use count is shared by every process, and a screen
capture of the client's window keeps the surface it captured marked until it sees another one
(measured on macOS 26.5.2 with ScreenCaptureKit, increment 3). With a pool of three and a client
that marks two (`SceneSurfaceLayer` marks the frame on display and the one before it), that leaves
the host no surface, so no new frame arrives, so nothing ever changes: the scene stands for good.
A host must not hang or fail in that state (it skips ticks, counts them in `skipped` and keeps
writing its `stats` line once a second), and a client must get it out of it:
`SceneHostStatistics.poolExhaustedSeconds` says for how long every surface has been in use,
`SceneSurfaceLayer.keepsPreviousFrame = false` gives up the second mark, and a `resize` to the
same size gets a new pool. The agent's scene renderer does both. A host may also simply make its
pool larger (`count` is 3 to 16): with five surfaces the same captures only cost a few frames.
A client that gave up its second mark must not take it back blindly: the capture may still hold
its surface (it does until it sees another one), and then the pool is exhausted again at once.
`SceneHostStatistics.poolSurfaces` and `surfacesInUse` say whether a surface would stay free.

### Pacing

- The host renders on a timer at the requested rate. A tick that comes while the previous frame is
  still being rendered, or that finds no free surface, is skipped and counted; ticks are never
  queued, and the scene clock is real time (a slow host shows fewer frames, not slow motion).
- Paused: no rendering, the clock stands, and the host's only wake-up is the `stats` line every
  2 seconds. The engine's own decoders stop too (`SceneEngine.setPaused`; the mirage host pauses
  its video textures).

## 7. Ending a host

A client ends a host by sending `quit` and closing the host's standard input. If the process is
still there after a grace period it sends `SIGTERM`, then `SIGKILL`, and always collects the child
(`waitpid`). The host may be killed at any time: it must keep nothing that needs an orderly exit.

---

# The audio ring (increment 6)

The sound that wallpapers react to travels in one file per agent:
`<run-time directory>/audio/pcm.ring`, mode 0600, made by the agent. **One writer at a time**
(the audio helper application for the system's sound, or the agent itself for a synthetic
source), **any number of readers** (the agent's analysis for web pages and its status, and every
scene host). It is a plain file mapped with `mmap(MAP_SHARED)`: no socket, no Mach port, no lock.
A reader maps it read-only. The layout below is the whole contract; `Sources/CSceneHostAudio/include/dg_audio_ring.h`
is the same in C (offsets, constants, and inline atomic accessors), so a C or C++ host needs
that one header and nothing else.

## Layout

Little-endian. Offsets in bytes from the start of the file. The file is exactly
`4096 + capacity_frames * 8` bytes long.

| Offset | Type | Field | Written by | Meaning |
|---|---|---|---|---|
| 0 | uint32 | `magic` | maker | `0x52414744`: the bytes `D` `G` `A` `R` |
| 4 | uint32 | `version` | maker | 1 |
| 8 | uint32 | `header_bytes` | maker | 4096: the frames start here |
| 12 | uint32 | `channels` | maker | 2: every frame is left, right |
| 16 | uint32 | `capacity_frames` | maker | a power of two, 4096 ... 1048576. The agent makes 65536 (1.37 s at 48 kHz) |
| 20 | uint32 | `max_write_frames` | maker | `capacity_frames / 4`: the most frames a writer puts in before it publishes them |
| 24 | | | | zero up to 64 |
| 64 | uint64 | `frames_written` | writer | frames written in this generation. Stored with **release** order after the frames it counts; read with **acquire** order |
| 72 | uint64 | `generation` | writer | 0 until a writer began; a different number (never 0) every time a writer begins |
| 80 | uint64 | `last_write_ns` | writer | `CLOCK_UPTIME_RAW` in nanoseconds at the last write |
| 88 | uint32 | `sample_rate` | writer | frames per second of this generation, 8000 ... 384000 |
| 92 | uint32 | `running` | writer | 1 while a writer writes, 0 after it ended |
| 96 | int32 | `writer_pid` | writer | process id of this generation's writer |
| 100 | | | | zero up to 128 |
| 128 | uint32 | `wanted` | agent | 1: the agent wants capture; 0: it does not |
| 132 | uint32 | `helper_state` | helper | 0 not running, 1 idle (running, device stopped), 2 capturing, 3 failed |
| 136 | uint32 | `permission` | helper | 0 unknown, 1 granted, 2 denied, 3 not determined |
| 140 | int32 | `error_code` | helper | 0, or the `OSStatus` of the helper's last failure |
| 144 | int32 | `helper_pid` | helper | the helper's process id; 0 when it ended |
| 148 | uint32 | `helper_sequence` | helper | one more after every change of 132 ... 144 (written after them) |
| 152 | uint64 | `helper_updated_ns` | helper | `CLOCK_UPTIME_RAW` in nanoseconds of that change |
| 160 | uint32 | `wanted_sequence` | agent | one more after every change of `wanted` |
| 164 | | | | zero up to 4096 |
| 4096 | float32 × 2 × `capacity_frames` | frames | writer | interleaved left, right. Frame *n* of the generation (counting from 0) is at index `n % capacity_frames` |

Everything from offset 64 on is read and written with atomic operations (acquire loads,
release stores; `dg_ar_load_u64` and the others). The fields before 64 are written once by the
maker before anyone else opens the file (the agent writes the new file under another name and
renames it into place) and never change.

What a word of the agent's status is for each value: `AudioRingHelperState.word` (`not-running`,
`idle`, `capturing`, `failed`) and `AudioRingPermission.word` (`unknown`, `granted`, `denied`,
`not-determined`). The words in a small JSON status file next to the ring are the agent's and
its helper's business (contract of increment 6), not part of this layout.

## Writing

`writer.begin(sampleRate:)` starts a generation: `running` 0, `frames_written` 0, `sample_rate`,
`writer_pid`, then `generation` (release), then `running` 1. A writer begins again whenever its
stream starts anew (another output device, another rate, the helper started again). A write
copies at most `max_write_frames` frames into their slots, stores `frames_written + count` with
release order and then puts a release fence (`dg_ar_publish_fence`), and so on for the rest;
then `last_write_ns`. The fence is what keeps the samples of the next chunk from becoming visible
before the count of this one (a release store orders the stores before it, not those after it),
so that a reader never sees more than the one chunk in flight it allows for.
`writer.end()` stores `running` 0. The frames written so far stay readable.

The Swift writer (`AudioRingFile.writer`, an `AudioRingWriter`) is safe on a real-time audio
thread: its write methods allocate nothing, take no lock, call no Objective-C and log nothing.
`write(stereo:frames:)` takes interleaved stereo, `write(interleaved:channels:frames:)` any
channel count (1 is copied to both sides, more than 2 take the first two), and
`write(left:right:frames:)` two separate buffers (`right` nil for mono).

## Reading

A reader keeps its own position (a frame number of the current generation) and, each time:

1. loads `generation`; 0 means nothing to read yet;
2. loads `sample_rate` (outside 8000 ... 384000: read nothing) and `running`;
3. loads `frames_written` = *w* (acquire);
4. on a generation it has not seen: starts at *w* − rate/30 when it was the reader's first, or
   at 0 when a writer began again and *w* is still within what the ring holds safely;
5. if *w* is below its position (a count that ran backwards), takes *w*;
6. **overrun**: if more than `capacity_frames − max_write_frames` frames are new, skips to the
   newest that many and counts the rest as skipped;
7. copies the frames from their slots (two pieces when they wrap);
8. puts a full fence, loads `frames_written` again = *w2* and `generation` again. A changed
   generation discards the copy. Frames before *w2* − (`capacity_frames` − `max_write_frames`)
   may have been overwritten while they were copied (the writer may be filling up to
   `max_write_frames` slots past *w2*): they are dropped and counted as skipped;
9. replaces every sample that is not finite by 0 and clamps the rest to −1 ... 1.

`AudioRingReader` does exactly this (`read(into:maximumFrames:)`), and `readNewest(_:into:)`
copies the newest frames without moving the position (a level meter).

**A missing, truncated or hostile file never makes a reader crash or read outside its
mapping.** Before anything is mapped the reader reads the first 4096 bytes with `pread` and
refuses, each with its own `AudioRingError` and words: a path that is not absolute, a missing
file, something that is not a regular file (a directory, a named pipe), a file shorter than
its header, another magic, version, header size or channel count, a capacity that is not a
power of two in range, `max_write_frames` that is not a quarter of it, and a file shorter than
its capacity needs. It maps exactly the size that geometry needs and never reads the static
fields again (a header changed later cannot move a read). Before every read it checks the
file's size with `fstat`: a file that shrank under the mapping stops the reader (`shrank`,
`stopped` says so) instead of faulting on the lost pages. **What is left:** a file truncated
in the microseconds between that check and the copy would still fault; only a process of the
same user can do that to a file in the agent's private directory, and such a process can
do anything else to the agent too.

A ring replaced by a new file at the same path (the agent made it again) is not seen by a
reader that has the old one open: `AudioRingFeeder` compares the path's inode with its open
file once a second and opens the new one.

## A host's feeder

`AudioRingFeeder` is what a host runs for the `audio` request: `configure(ring:enabled:)` opens
the ring at once (and throws the reason when it cannot), `setActive(_:)` says whether a scene
plays (loaded and not paused). While a ring is given, `enabled` is true and the host is active,
it wakes every 8 ms on a queue of its own, reads everything new (up to 8 reads of 8192 frames)
and hands it to its sink with the `AudioRingRead` that says the rate, the generation and
whether the stream started anew. Otherwise it does not wake at all. `statistics` gives the
frames handed on, the frames skipped, the generations seen, and, for a host made with
`measuresNewestPeak`, the largest absolute sample of the newest 1/30 s (0 when no new frame
came for 250 ms).

## Synthetic sources

For tests and tools (no test of this repository ever opens a real audio device):
`AudioTestSignal.parse` reads the text of `DRIFTGLASS_TEST_AUDIO`:

| Text | Sound |
|---|---|
| `off` | none |
| `tone:<Hz>[+<Hz>...][@<dBFS>]` | sines of these frequencies (1 to 16, each above 0 and below half the rate), each with amplitude 10^(dBFS/20) (default **−12 dBFS**), summed, the same on left and right, phase 0 at the start |
| `sweep[@<dBFS>]` | one sine gliding exponentially from 20 Hz to 20 kHz in 10 s (f = 20 × 1000^(t/10)), then again from 20 Hz, phase continuous, default −12 dBFS, both sides the same |
| `file:<absolute path>` | a WAV file (PCM 8, 16, 24 or 32 bits or float 32 or 64; 1 to 8 channels; at most 64 MiB), looped; mono to both sides; another rate resampled linearly |

`AudioTestSource` renders one as interleaved stereo, block after block; `AudioRingPump` writes
one into a ring at real speed (every 5 ms the frames that are due) on a thread of its own.
`AudioLinearResampler` resamples an interleaved stereo stream between blocks without a gap
(linear, no filter).

---

# Using the client

```swift
import SceneHostKit

var configuration = SceneHostClient.Configuration(executable: hostURL)
let client = SceneHostClient(configuration: configuration, deliveryQueue: .main)
let layer = SceneSurfaceLayer()                       // add it to a view's layer tree

client.onFrame = { frame in layer.show(frame) }       // on the delivery queue
client.onStats = { stats in /* footprint, fps, skipped */ }
client.onExit = { exit in /* .requested, .exited, .crashed, .hung, .unanswered, .protocolViolation, .fatalError, .overBudget */ }

let hello = try await client.start()
do {
    let loaded = try await client.load(LoadParameters(
        item: itemPath, assets: assetsPath, width: 2560, height: 1664, fps: 30,
        properties: [:], cacheDirectory: cachePath, storageDirectory: storagePath, muted: true))
    // loaded.issues, loaded.unresolved, loaded.properties ...
} catch SceneHostClientError.loadFailed(let report) {
    // report.error, report.issues: nothing is loaded, the host is still running
}
try await client.pause()
try await client.resume()
let needLoad = try await client.setProperties(["schemecolor": "1 0 0"])   // names only a load can show; usually []
try await client.setMuted(false)                      // throws requestFailed when the host cannot
if hello.doesTake(HostTake.setVolume) { try await client.setVolume(0.5) }
if hello.doesTake(HostTake.setRate) { try await client.setRate(2) }        // hello.minimumRate, hello.maximumRate
if hello.doesTake(HostTake.fps) { try await client.setOptions(SceneOptions(fps: 60)) }
if hello.doesTake(HostTake.color) { try await client.setOptions(SceneOptions(color: true, saturation: 0)) }   // increment 6
if hello.doesTake(HostTake.audio) { try await client.setAudio(ring: "/rt/audio/pcm.ring", enabled: true) }  // no scene needed
// stats: client.onStats gets StatsEvent.readsAudio, .audioFrames, .audioPeak (nil when the host says nothing)
client.pointer(x: 0.5, y: 0.5)                        // does not wait
try await client.resize(width: 1280, height: 832)
await client.terminate()                              // always ends and collects the host
```

`terminate()` is how a client unloads a scene for good: it sends `quit`, closes the host's input
and collects the process. `unload()` sends the protocol's `unload` and keeps the host for another
`load`.

**The order of requests.** A request is queued for the host at the moment its method is called:
the `async` methods take the caller's isolation (`isolation: isolated (any Actor)? = #isolation`)
instead of moving to the global executor first, so calls made one after another from one actor
reach the host in that order, also when each is made in a task of its own. `post(_:completion:)`
queues a `HostRequest` before it returns, from any thread, for code that is not asynchronous
(the agent's scene renderer sends `pause` and `resume` this way); the completion gets the reply
(with the `loaded` event of a `load` or `resize`; `SceneHostClient.loadResult` reads it like the
`async` methods do) or the error, on the client's own queue. Before this, a `pause()` and a
`resume()` started from two tasks of the main actor arrived reversed in 8 of 60 pairs (test
`aPauseAndAResumeFromTwoTasksArriveInThatOrder` run against the old methods), which leaves a host
paused behind a client that believes it is playing.

Two more ways to end a host, for code that cannot wait. `beginTermination()` starts exactly what
`terminate()` does and returns at once (`onExit` and `waitForExit()` report the end).
`killNow()` sends `SIGKILL` before it returns and relies on nothing in the host: it is for a
client process that is about to exit, where the asynchronous steps of `terminate()` would never
run and a host that hangs and ignores the end of its input would stay behind as an orphan. Its
exit is reported as `requested`.

What the client guarantees:

- Frames are delivered one at a time on the delivery queue. If the queue is busy, only the newest
  frame waits; older ones are dropped and counted (`statistics.framesDroppedLate`).
- The surface of a delivered frame is marked in use until the next frame has been delivered.
  `SceneSurfaceLayer` adds its own mark for the surface on display and the one before it.
- The host is ended on `terminate`, on a fatal error, on any protocol violation, when it stops
  sending lines ("hung"), when its physical footprint is above `footprintLimit` ("overBudget":
  `used 1612 MB of memory, more than the 1536 MB a scene host may use, killed`), and when the
  client object is released. `onExit` is called once.
- If the client process dies, even by `SIGKILL`, the host exits by itself (its input closes).
- Writing to a dead or stuck host never blocks the client and never raises `SIGPIPE` in it.
- A request reaches the host whole or not at all. A line the pipe cannot take at once is queued
  and finished when the host reads again, before the next request; a host that does not read at
  all makes new requests fail with `inputBlocked` once about 4 MiB wait. A request over the line
  limit or nested too deeply fails at once (`requestTooLarge`, `requestTooDeep`) and nothing is
  sent.
- Every request ends: with its reply, with an error, or, when the host misses the request
  deadline, with `hostEnded(.unanswered)` after the host was killed.
- A failed `load` or `resize` throws `loadFailed` with the host's report; if the engine loaded but
  the request still failed, it throws `requestFailed` with the reply's text.

Time limits (`Configuration`): `helloTimeout` 10 s, `loadTimeout` 60 s (silence and reply of a
`load` or `resize`), `requestTimeout` 10 s (reply of any other request), `hangTimeout` 5 s,
`terminationGrace` 1 s.

Memory limit (`Configuration.footprintLimit`, bytes; nil for none): `defaultFootprintLimit`,
1536 MiB. The footprint is what `proc_pid_rusage` reports as `ri_phys_footprint` (Activity
Monitor's "Memory", compressed pages included). It is read every 50 ms while the host may be
working (from its start; from a `load`, `resize` or `resume` being sent; while its `stats` say a
scene is loaded and not paused) and every 250 ms otherwise (by the same watchdog that looks for
silence). Between two readings a host can pass the limit by what it allocates in that time, and
a script that allocates in a loop takes gigabytes per second: with a first version that read
only four times a second, a runaway script in the mirage host was killed at 903 MB under a limit
of 350 MB (one run); at twenty times a second, between 364 and 485 MB (six runs;
`Packages/SceneHostMirage`, test `aScriptThatAllocatesWithoutEndIsStoppedAtTheMemoryLimit`, and
the same scene through the agent).

`statistics.poolExhaustedSeconds`, `poolSurfaces`, `surfacesInUse` and
`SceneSurfaceLayer.keepsPreviousFrame` are for the case that something outside holds a surface of
the pool (section 6, "A pool can be exhausted from outside"). `surfacesInUse` counts the marks of
everybody at the last reading (four times a second): 1 for a client that shows one frame, 2 with
a layer that keeps the frame before, briefly one more while a frame is handed over, and one more
for good for each surface held outside.

`SceneSurfaceLayer` shows the surface upright, opaque, colour-managed from sRGB, without an
implicit cross-fade. `fill` is `.cover` (default: fill the bounds, keep the aspect ratio, crop
evenly) or `.stretch`. The surface has a fixed pixel size; the layer scales it to its bounds, so
the backing scale of the screen needs no extra handling. Use the layer from the main thread.

# Writing a host in Swift

Implement `SceneEngine` (`Sources/SceneHostRuntime/Engine.swift`) and call:

```swift
let (options, rest) = try HostOptions.parse(Array(CommandLine.arguments.dropFirst()))
SceneHostRuntime(engine: MyEngine(), options: options).run()        // never returns
```

The runtime owns the protocol, the pool, the timer, the clock and the keep-alive. The engine gets
`load(parameters, surfaces)`, `render(surfaceIndex:time:completion:)`, `setProperties`,
`setPointer`, `setPaused` and `unload`, all on one serial queue. Two more have defaults an engine
may replace: `propertiesNeedingReload(among:)` (default: none; what it returns becomes `reload`
in the reply) and `setMuted(_:)` (default: throws, so the client loads again). `Packages/SceneHostMirage` is the
real example, `Sources/scenehost-test` the small one.

The optional parts of increment 4: an engine lists what it implements in `takes` (the default is
`["fps"]`, which the runtime does itself, because the frame timer is its own). With `setRate` in
the list the runtime runs the scene clock it hands to `render` at the rate and tells the engine
(`setRate(_:)`, for what the engine drives itself); `rateRange` gives the limits for `hello`.
`setVolume(_:)` and `setOptions(_:)` (scaling, background, flip, scale) are called only for parts
the engine lists. `setPointer(x:y:buttons:)` gets the buttons of the request only when the engine
lists `buttons`, and 0 otherwise. Increment 6: an engine that lists `audio` implements `setAudio(ring:enabled:)`
(called with or without a scene; throwing refuses the request with its words) and
`audioStatistics` (what `stats` says: `readsAudio`, `frames`, `peak`; nil, the default, says
nothing); the options of increment 6 reach `setOptions(_:)` under their own names, each only
when listed. A `render` that answers `FrameTimings(unchanged: true)` publishes no frame and
is counted in `stats.unchanged`. The values of a load are in `LoadParameters.options`; the runtime
keeps them up to date over later requests, so a `resize` loads with what is in force.

# scenehost-test

`scenehost-test` speaks the protocol through the same runtime and draws on the CPU: the top-left
quarter red (or the colour of the property `topleft`), top-right green, bottom-left blue,
bottom-right white (or the colour of the property `bottomright`), a black bar 8 pixels wide whose
left edge is at `(frame x 4) mod (width - 8)`, and after a `pointer` request a 16x16 square at the
pointer (magenta with button 1, cyan without). A click (button 1 went down and came up again)
leaves an orange square (255, 128, 0) of 96x96 pixels centred where the button went down, drawn
below the pointer square; the marks of the last 32 clicks stay until the next load. A picture of
a wallpaper window can prove with it that a click travelled the whole way to a host.

`--picture` (increment 5) replaces the pattern by a picture with nothing in it, for a client
that looks at what a host draws (the agent's picture check). `--picture flat` is one colour
(black) over the whole surface in every frame, `--picture flat=<r>,<g>,<b>` the same in that
colour (0 to 255 each): a scene that loads and draws nothing. `--picture flat-for=<seconds>` is
black for the first seconds of the scene clock after a load and the pattern from then on: a
scene that fades in. `--picture line=<thickness>` is a white line of that many pixels across
the whole width on black, and `--picture dot=<size>` a white square of that many pixels on
black, both standing still at a third of the height (the dot also at a third of the width): a
scene whose only drawing is thin or small. The load reports success in every case.

A client looks at a frame with `SceneSurface.colourRange(_:stopBeyond:)`: the lowest and the
highest value of each colour channel over **every** pixel, read under one lock, alpha ignored,
nothing copied and the surface not kept. A frame of exactly one colour is one pass of `memcmp`
(each row against the row above it); rows that differ are counted 64 at a time with vImage's
histogram; with `stopBeyond` the reading ends after the first band whose spread is beyond that
limit, and `ColourRange.complete` says whether the whole frame was read. This is what the
agent's picture check uses. `SceneSurface.pixels(_:at:)` reads several single pixels under one
lock, in the order of the places given.

Two things stand for what a real engine may do. `bottomright` is read **only while the host
loads**: `setProperties` takes it, names it in `reload`, and the picture keeps the old colour until
the next `load`. And while the sound is on (`load` with `"muted": false`, or `setMuted` false) a
yellow 16x16 square is drawn in the middle of the picture; the host itself plays nothing.

`--fault <name>` (repeatable): `no-hello`, `wrong-protocol`, `garbage-hello`, `load-error`,
`hang-on-load`, `crash-on-load`, `crash-after-frames=<n>`, `exit-after-frames=<n>`,
`hang-after-frames=<n>`, `garbage-after-frames=<n>`, `fatal-after-frames=<n>`, `slow-frames=<ms>`,
`slow-load=<ms>`, `deep-line=<depth>` (a `log` line nested that deep after three frames),
`no-reply=<type>` (requests of that type are read and never answered), `no-set-muted` (`setMuted`
is refused, like an engine without live sound control), `wrong-surface-size`, `ignore-eof` (the
host also ignores the end of its parent then), `ignore-term`, `grow-on-load=<MB>` (takes that
much memory during a load, 8 MB every 20 ms, every page written, and keeps it),
`grow-while-running=<MB>` (from the tenth frame on 8 MB per frame up to that much; both take
exactly what they name, at most 2048, so a client whose limit failed is left with a host of that
size, not a runaway), `frames-fail-after=<n>` (after n frames of a load every further frame
fails: the host stays, answers, writes its lines and shows nothing new) and
`frames-fail-from-load=<n>` (the same from the n-th load on) and `still-after-frames=<n>` (after n
frames the picture stops changing: no further frame, and the ticks are counted as `unchanged`,
like an engine that draws on demand). `--log-ports-every <n>` reports the host's Mach
port count. The "crash" faults kill the process with `SIGKILL` to itself, so that macOS writes no
crash report each time the tests run.

The optional parts of increment 4, so that a client can be tested against a host that takes
everything and against one that takes nothing:

| Option | Meaning |
|---|---|
| `--takes all` (default), `none`, or names separated by commas | What `hello.takes` lists and what the host then accepts |
| `--scene-size <W>x<H>` | The size of the scene the pattern stands for, reported in `loaded.scene` (default: the output size, so that every scaling mode gives the same picture) |
| `--rate-range <min>-<max>` | The rates `setRate` accepts, like an engine with limits |
| `--issues <n>`, `--unresolved <n>` | Every successful load reports n issues, n files that were not found: a load with parts missing |
| `--fail-items <text>` | A load of an item whose folder name contains the text fails (one item of a playlist fails inside the host) |
| `--footprint-budget <MB>` | Accepted and ignored: an option of the second real host, which this host can stand in for |

The parts of increment 6, so that the agent can see delivery and the options in a picture:

| Option or part | What the test host does |
|---|---|
| `audio` | While an `audio` request gave a ring and `enabled` is true, a bar in the **bottom-left corner of the surface** (drawn over everything, not mirrored, not scaled): 32 pixels wide, a black track a quarter of the height high (`height / 4`, rounded down), and from the track's bottom up a pink (255, 0, 128) bar of `round(level × track height)` pixels, where `level` is the largest absolute sample of the ring's newest 1/30 s (0 when no new frame came for 250 ms). In a 256 x 160 frame the track is x 0...31, y 120...159; a tone at −6 dBFS (0.501) gives 20 pink rows, 140...159. No ring, or `enabled` false: no bar, the picture as before. The ring is read while a scene is loaded and not paused |
| `stats` | `readsAudio` (true only with `--reads-audio`, false otherwise), `audioFrames` (frames read from the ring since the host started), `audioPeak` (the bar's `level`). A host started without `audio` in `--takes` leaves the three out |
| `color`, `brightness`, `contrast`, `saturation`, `hue` | **Drawn.** While `color` is true, the colours of the four quarters (not the moving bar, not the squares, not the click marks, not the sound bar) go through, per channel x in 0...1: x × (b/50)², then (x − 0.5) × (c/50)^0.5 + 0.5, then luma + (x − luma) × (s/50)^0.5 with luma = 0.2126 r + 0.7152 g + 0.0722 b, then clamped to 0...1, then a hue turn of h/100 − 0.5 of a full turn (in HSV), then rounded to 0...255. All at 50 changes nothing. Examples: grey 128 at brightness 100 is white; at saturation 0 green is (182, 182, 182) and blue (18, 18, 18); at hue 75 blue is (255, 0, 128) and green (0, 128, 255) |
| `filter`, `filterStrength`, `parallax` | **Reported, not drawn.** A `filter` must name a file `<assets>/materials/lut/<name>.tex` of the load's assets folder (any file; the test host does not read it): a name without such a file, or any name when the load named no assets folder, is refused (in `setOptions`; a `load` with it fails) |
| a `log` line | After every `load` that carries one of the eight names of increment 6, and after every `setOptions` that does, a `log` event (level `info`): `options in force: color=true brightness=50 contrast=50 saturation=50 hue=75 filter= filterStrength=100 parallax=true` (numbers as JSON writes them; `filter=` is followed by the name or nothing) |

Two more switches of increment 6: `--reads-audio` (above), and `--audio-ring-helper <path>`, which
makes the program no host at all but a stand-in for the agent's audio helper on that ring, for
tests of the control fields across two processes: it opens the ring for writing, says `idle` and
`granted` with its process id, and polls `wanted` every 2 ms; when the agent wants capture it
says `capturing` and writes a 440 Hz tone at −12 dBFS at real speed (a new generation at
48 kHz); when the agent no longer wants it, it ends the writer, says `not running` with process
id 0 and exits with status 0. It gives up after 30 s (state `failed`, error code −1, status 3)
and also ends when its parent has gone.

What each part looks like: with `setVolume` the sound square is (255 v, 255 v, 0) for a volume v;
with `setRate` the `time` of the frames runs at the rate; with `scaling` the pattern is drawn into
the rectangle the mode gives a scene of `--scene-size`, and what it does not cover has the
`background` colour; with `flip` the picture is mirrored, the bar and the pointer square included;
with `scale` the bar is 8 / scale pixels wide; without `buttons` the pointer square stays cyan
and no click leaves a mark.

# scenehost-view

```sh
B=Packages/SceneHostKit/.build/debug
# Headless: frame 30 as a PNG, the load result, the statistics. Exit 2 when the load failed.
$B/scenehost-view --host <host executable> --item <folder> --assets <folder> \
    --size 2560x1664 --fps 30 --frames 30 --png /path/out.png [--property name=value]...
# Measure host and client for 20 s running and 10 s paused:
$B/scenehost-view --host <host> --item <folder> --size 2560x1664 --frames 30 --measure 20 --measure-paused 10
# A small window behind the other windows, never activated, for 10 seconds:
$B/scenehost-view --host <host> --item <folder> --size 2560x1664 --window --seconds 10
```

```sh
# Increment 6: a synthetic sound for a scene that reads it, next to silence at the same scene time,
# and Wallpaper Engine's per-wallpaper options.
$B/scenehost-view --host <host> --item <folder> --assets <assets> --size 1280x832 --frames 90 --time 20 \
    --audio tone:95+760+3000@-12 --png /path/tone.png
$B/scenehost-view --host <host> --item <folder> --assets <assets> --size 1280x832 --frames 90 --time 20 \
    --host-arg --every-frame --png /path/silence.png
$B/scenehost-view --host <host> --item <folder> --assets <assets> --option color=true --option saturation=20 \
    --option filter=<table> --option filterStrength=80 --png /path/graded.png
```

`--audio <source>` (the sources of "Synthetic sources": `tone:...`, `sweep`, `file:...`; `off`
for none) makes a ring in a temporary directory of its own, writes the source into it at real
speed from before the load, sends the host `{"type":"audio","ring":...,"enabled":true}` before the
`load` (a host that does not take it ends the run with status 4), and removes the directory at
exit. `--option name=value` puts one of the eight options of increment 6 into the `load`;
`--time <seconds>` is the `time` of the load. At the end the viewer prints the host's
`readsAudio`, `audioFrames` and `audioPeak` when its last `stats` line had them
(`host audio: readsAudio true, audioFrames 96000, audioPeak 0.8125`).

Without `--cache` the viewer gives the host a temporary cache directory and removes it at exit.
`--property` values are JSON when they parse as JSON (`speed=2`, `on=true`) and text otherwise
(`"tilecolor=0 0 1"`). Exit status: 0 ok, 2 load failed, 3 timed out, 4 the host ended, 64 bad
arguments. `scenehost-view --help` lists every option.

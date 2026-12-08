# SceneHostMirage

`driftglass-scenehost-mirage`: a scene host that renders Wallpaper Engine scenes with the vendored
mirage engine (MIT, `vendor/mirage`, see its `PROVENANCE.md`) and speaks scene-host protocol v1
(`Packages/SceneHostKit/README.md`, which is the specification). It is started by a client
(`SceneHostClient`, `scenehost-view`), never by hand.

```sh
cd Packages/SceneHostMirage && ../../tools/with-build-lock.sh swift build -j 2
tools/swift-test.sh Packages/SceneHostMirage          # 96 tests, about 30 s
.build/debug/driftglass-scenehost-mirage --version     # driftglass-scenehost-mirage 1.0.0 (mirage a0c3335+driftglass.3)

# One frame of a scene as a PNG, through the development viewer of SceneHostKit:
K=Packages/SceneHostKit/.build/debug M=Packages/SceneHostMirage/.build/debug
$K/scenehost-view --host $M/driftglass-scenehost-mirage --item <item folder> --assets <assets folder> \
    --size 2560x1664 --fps 30 --frames 30 --png /path/out.png [--property name=value]...
```

**Loads nothing but the system's libraries** (increment 8). glslang 16.6.0 and the SPIRV-Tools
1.4.363.0 it calls are linked statically from `vendor/_build/static/lib`, which
`tools/static-libs.sh` makes once (from the release archives, checked against Homebrew's SHA-256;
`tools/static-libs.sh --check` recomputes the SHA-256 of every archive and header against the
manifest of the last complete run and compares each stamp with the provenance record). glslang is
built again whenever SPIRV-Tools or SPIRV-Headers is (its stamp holds theirs), so it is never linked
with a SPIRV-Tools of another release than the one it was compiled against. SPIRV-Cross is linked
statically from Homebrew's own archives, as before; `--check` fails when Homebrew's keg is no longer
the release, archives and headers that the provenance and the manifest name. At build time it needs those archives and Homebrew's `glslang`
and `spirv-cross` headers (`vendor/mirage` compiles its shader shim with `-I/opt/homebrew/include`,
and `tools/static-libs.sh --check` proves that those glslang headers are byte for byte the ones of
the archives). `otool -L` of the host lists only `/usr/lib` and `/System`, so the bundle signs it
without any entitlement. How the link works: `Package.swift` names the four archives by their full
paths; the module map of `vendor/mirage` asks for `glslang` by auto-linking, which the linker looks
at only after the command line, when the archives have defined every symbol, so Homebrew's dynamic
glslang is never recorded. Since then the package's platform is macOS 26.0, the system the archives
are built for (the bundle's minimum already was 26.0).

What it changed (**ran** on 2026-11-29, load average 3 to 5): `tools/swift-test.sh
Packages/SceneHostMirage` 49 tests passed; the ten synthetic fixtures drawn by the host of the 0.7.0
bundle and by the new release build (in a sandbox that denies `/opt/homebrew`; 1280x800, frame 5):
eight pixel for pixel the same, `dg-badimage` at most 2 levels apart in a channel, `dg-missing`
refused by both. Release build with Beach at 2560x1664 (median of five starts, two rounds;
footprint after 10 s):

| | 0.7.0 bundle (glslang and SPIRV-Tools dylibs) | static (release, not yet signed) |
|---|---|---|
| Host with what it loads | 6,485,280 + 7,781,280 bytes of libraries = 14,266,560 | 13,548,760 bytes |
| Start to the first frame | 574 and 535 ms | 475 and 452 ms |
| Physical footprint | 206.2 and 207.9 MB | 198.0 and 202.1 MB |

The engine's module is called `WEKit` upstream; it is **not** Driftglass's `Packages/WEKit`, and this
package never depends on that one.

## Layout

| Target | What it is |
|---|---|
| `SceneHostMirageCore` | `MirageEngine`: a `SceneEngine` (SceneHostRuntime) on top of mirage's `SceneRenderer`. `EmbeddedEngineAssets`: the engine's own three asset files compiled in |
| `driftglass-scenehost-mirage` | The executable: parses the host options and runs `SceneHostRuntime` with `MirageEngine` |
| `SceneHostMirageTests` | Starts the built host through `SceneHostClient` and checks pixels; fixtures in `Tests/SceneHostMirageTests/Fixtures` (our own synthetic items, see the README there) |

## Behaviour

- **Output size** is the `width` x `height` of `load`, at most 2560x1664 (`hello` says so), never the
  2x backing size. mirage crops the scene to the output aspect (cover) and renders at the output
  resolution when the scene is authored larger; it never upscales a smaller scene, the present pass
  scales it.
- **Frames**: BGRA8, opaque, sRGB, top row first, into the pool the runtime creates; one Metal
  texture per `IOSurface`. The frame timer, the scene clock, pausing, skipping and the statistics are
  the runtime's (SceneHostKit README section 6).
- **Which items are scenes** (increment 5, `SceneKindRule.swift`). The declared `type` decides
  when it is a kind word; a `project.json` without a usable `type` (absent, not text, blank, or
  a word that names no kind) is what its `file` is: a scene when that is a `.json` or a `.pkg`,
  unless the project refers to another item (`dependency`: a preset; only text that is not
  blank or a whole number that is not negative refers to one, as WEKit reads the member). The rule of the
  application's formats library (`Packages/WEKit`, `Project.Kind`) and of the second host. The
  vendored engine knows a scene only by its `type`, so for such a project the host writes the
  type in before the engine sees it, and says so in `diagnostics` ("project.json names no
  type: a scene by its file ..."). A project that names another kind is refused with that word
  ("not a scene item (project.json says type "video")"), one without a type and without a scene
  file with what was found.
- **Load result.** The host renders one frame before it answers, because mirage creates render
  pipelines on first draw. `loaded.ok` is false when the item is not a scene, a path does not exist,
  **the scene's authored size is not usable** (`general.orthogonalprojection` states a width or
  height that is not a whole number from 1 to 32768, the same limit as the second host's; the
  text names the size, "the scene's authored size 0 x 0 is not usable (...)"; a scene that states
  no size or says `auto` is left to the engine, which takes the extent of its objects; increment
  4: before, mirage substituted a size of its own and drew part of the canvas, which the owner
  saw on 2026-11-18), the scene has no drawable object, **no drawable object could be built** (the picture would be the
  clear colour only), or the first frame fails on the GPU. Otherwise `ok` is true and `issues` lists
  every layer, shader, material, texture, effect, particle, puppet, text, target, script or pipeline
  problem with its object id (mirage's `SceneLoadReport`, local change (b) in `vendor/mirage`).
  Every drawable object without a built layer has at least one issue with its id: when the engine
  wrote no diagnostic for it, an issue of kind `other` says it was not built. An object whose
  `"image"` is present but not a path counts as drawable and has an issue of kind `model`.
  `unresolved` lists every resource path the engine found nowhere.
- **User properties**: `load.properties` become mirage's property overrides; `setProperties` goes to
  `SceneRenderer.setUserProperties` and takes effect at the next frame. A name the project does not
  declare is refused with an error. `loaded.properties` lists the project's properties with the
  values in effect.
- **Properties only a load can show.** mirage resolves some bindings for every frame and reads
  others once, while it builds the scene. The host walks `scene.json` at load and notes every user
  property bound at a key outside the list of per-frame ones (`MirageEngine.liveBindingKeys`:
  `origin`, `scale`, `angles`, `alpha`, `color`, `brightness`, `visible`, `parallaxDepth`,
  `volume`, an animation layer's `rate` and `blend`, the scene's `clearcolor`, `zoom`,
  `ambientcolor`, `skylightcolor` and camera parallax values, and anything below
  `constantshadervalues`). When `setProperties` changes such a property, the reply names it in
  `reload` (SceneHostKit README section 4) and the client loads again; the agent does that in the
  same host process with the scene clock kept. Measured with the fixture `dg-reload` (an object's
  `size`). The list was made by reading where `SceneRenderer` resolves values per frame; a
  property bound only in a material or effect file of the package is not seen, and a key missing
  from the list only costs a load that was not needed. A binding below `combos` is named too,
  although `WEMaterialPass.parseCombos` keeps integer values only, so by reading the engine a
  user-bound combo is not resolved even by a load (not run: no fixture has one).
- **Pointer**: `x`, `y` set `SceneRenderer.pointerPosition` (parallax, `g_PointerPosition`, the
  scripts' cursor). **mirage has no button input, so this host does not list `buttons`** in
  `hello.takes` (looked for again in the finishing round of increment 4, for clicks on the
  desktop): the engine has the pointer's position and nothing else of the mouse, and of a
  scene script it calls `init`, `update`, `applyUserProperties` and `mediaPlaybackChanged` only
  (`vendor/mirage/Sources/WEKit/ScriptEngine.swift`), never `cursorDown`, `cursorUp` or
  `cursorClick`. There is nothing to wire a click to. The runtime hands the engine no button,
  and the agent neither sends one nor watches the mouse button for a scene on this engine
  (`renderer.scene.takesClicks` is false). A scene that reacts to clicks needs the `wm` engine.
- **Pause**: the runtime stops the frame timer and the clock; the engine pauses sound and the
  decoders of video textures (local change (f) in `vendor/mirage`), so a paused host wakes only
  for its `stats` line (test `aPausedVideoTextureCostsNoWakeUps`).
- **Sound**: muted unless `load` says `"muted": false`; only then is mirage's `WallpaperSoundPlayer`
  created for the scene's sound objects. `setMuted` switches it while the scene runs: false
  builds and starts the same player then, true stops and releases it (a muted host holds no
  player), and a `log` event says which. Nothing is loaded again; a later `resize` keeps the
  switch. A scene without sound objects takes either value. There is **no audio capture**: the system-audio code is
  not vendored; a scene that reads the audio spectrum gets silence and a diagnostic says so.
- **Increment 6** (SceneHostKit README, "Optional parts"): this host takes neither `audio` nor
  Wallpaper Engine's per-wallpaper options (`color`, `brightness`, `contrast`, `saturation`,
  `hue`, `filter`, `filterStrength`, `parallax`): the engine has no audio analysis fed from
  outside and no colour pass. The runtime refuses the `audio` request (`this host does not take
  audio`) and the options in `setOptions` by name (`this host does not take color, hue`); in a
  `load` they are ignored. Its `stats` carry no `readsAudio`, `audioFrames` or `audioPeak`. The
  agent gives its scenes silence and puts the colours on its layer itself
  (`IncrementSixTests.swift`).
- **Optional parts of the protocol** (increment 4; SceneHostKit README, "Optional parts").
  `hello` says `"takes":["setMuted","setVolume","setRate","fps"]`, with no `rateMin` or `rateMax`.
  - `setVolume`, and `volume` in `load`: the level goes to the application volume of mirage's
    `WallpaperSoundPlayer`, which the engine multiplies into the volume of every sound object. It
    is taken while the scene runs, nothing is loaded again, and a `log` event says `scene sound
    volume 0.25`. While the sound is off there is no player: the level is kept and the player
    that a later `setMuted(false)` builds starts with it (`... (the sound is off; kept for when
    it is switched on)`). Whether the scene is quieter was not listened to: the test clip is
    digital silence.
  - `setRate`, and `rate` in `load`: the scene clock is the runtime's (SceneHostRuntime), and
    everything this engine draws is driven by the time it is handed, so the runtime's clock at
    another rate is all there is to it and any rate above 0 is taken. Measured: at rate 3 the
    clock of the frames ran 2.4 to 3.6 times the wall clock and the pixels of the backdrop were
    the ones computed for the frame's time; at 0.25 it ran 0.18 to 0.33 times. **Not covered:**
    the sound players keep their own speed and pitch. A video texture should follow, because
    the engine decodes it for the time it is handed (`VideoTexture` reads with an
    `AVAssetReader`, not with a player that has a clock of its own); that was read, not run at
    another rate.
  - `fps` in `setOptions`: the runtime's frame timer takes the new rate; nothing is loaded, the
    frame numbers and the clock go on.
  - **Not taken:** `scaling`, `flip`, `scale`. The engine draws a scene one way only (covering
    the output, see "Output size"), has no mirror and no render scale. `setOptions` with one of
    them is refused by name (`this host does not take scaling`) and the scene goes on; in a
    `load` the fields are ignored. The client does all three itself: the agent asks for frames
    of the shape the scaling mode needs and places and mirrors them in its layers, and asks for
    a smaller output for a scene scale below 1 (`Packages/WallpaperAgent/README.md`, "Playback
    options", "Scenes").
- **Disk**: only the two directories of `load`.
  - `cacheDir`: `shaders/` (compiled shader programs), `audio/<wallpaper key>/` (sound clips from a
    package, only when unmuted), `video/` (the MP4 of a video texture while it plays; stale ones are
    removed at the next load), `engine-assets/` (the engine's three own files). Without a cache
    directory there is no shader cache, no video texture, no packaged sound and no engine fallback
    shader, and the load says so in `diagnostics`.
  - `storageDir`: `scripts.localStorage.<workshop id or "default">.json`, the `localStorage` of the
    scene's scripts. Without it, storage lives in memory only. Give each item its own directory.
  - Nothing under `~/Library/Caches`, nothing in `UserDefaults`, nothing in the temporary directory.
    Tests `cachesGoOnlyToTheDirectoryTheClientNamed` and `scriptStorageGoesToTheDirectoryTheClientNamed`.
  - One exception, as for every host that draws with Metal: the Metal framework's own per-user
    shader cache, `<DARWIN_USER_CACHE_DIR>/com.apple.metal/` (SceneHostKit README, section 1). It
    was seen growing with the second host; for this host it was not looked at, and the two tests
    above do not look there.
- **Assets**: the `assets` folder is the one in `load`, or none. There is no search for a Steam
  folder (local change (d)).
- **No window, no network, no process spawning.** The engine code has no network client
  (`docs/engines/mirage.md` section 3); the vendored subset leaves out the app and its web view.
- **A scene script in an endless loop** blocks the render thread; the keep-alive lines stop, and
  the client kills the host as hung (test `anEndlessScriptLoopIsDetectedAndTheHostIsKilled`).
  That takes 5 s of silence while the scene plays, and 60 s when the loop is in a script the
  engine runs for the first frame, which it draws before it reports the load: the engine has no
  time limit for a script call (JavaScriptCore's is not a public interface).
- **A scene script that allocates without end** is stopped by the client's memory limit
  (`SceneHostClient.Configuration.footprintLimit`, 1536 MB by default; the host does nothing for
  it). Fixture `dg-runaway`, test `aScriptThatAllocatesWithoutEndIsStoppedAtTheMemoryLimit`: with
  a limit of 350 MB the host was killed at 364, 409 and 485 MB in three runs, 0.30 s after the
  load was sent (debug build, 640x360; the same scene that behaves needs 114 MB there). Without a limit this script
  took the host to 25 GB in 28 s on this Mac (review of increment 3; not repeated).
- Environment variables still read by the engine: `MIRAGE_DEBUG` (a line per pass, to standard
  error), `MIRAGE_NO_PUPPET`.

## Increment 10: the owner's library on this engine (0.10.0)

Host version **1.0.0** since the release 1.0.0 (0.10.0 in increment 10; `--version`, first line of `--help`; `MirageEngine.hostVersion`), engine
`a0c3335+driftglass.3` in `hello`. What the engine now does that it refused on the owner's scenes
(changes (g) to (n) in `vendor/mirage/PROVENANCE.md`, each with a regression test built from a
scene, shader, particle system, script or texture written by hand):

- **Shaders** (g). glslang's warnings that an extension must be enabled never refused a shader;
  the failure text named the first of them and cut off the error. A refused shader is now named
  by its error. The errors were HLSL rules, now followed: intrinsics with vectors of different
  widths truncate to the narrowest (`lerp(float4, float3, float)`); a float array index; a
  shader's own `mod` (a redefined built-in, refused for the precision of its parameters) is
  renamed with its calls; a `float4` coordinate of a 2D texture; a written fragment input; bool
  arithmetic; a varying only the vertex shader declares (`effects/foliagesway` of two packages);
  a uniform both stages declare under different material keys has a value per stage (the same
  effect's `g_Strength`, 100 in the vertex stage and 0.3 in the fragment stage); a variable named
  like a C++ operator word (`vec2 or`, the dot-matrix effect), which Metal's compiler refused
  after glslang and SPIRV-Cross had passed it, is renamed. A pipeline that cannot be made names
  the first error line of its reason. A material's `usershadervalues` (user property → shader
  constant) bind the constant to the property (the stock flag, DNA and neon scenes drew their
  defaults). A `fullscreen` model's quad is given in clip space with an identity matrix, its
  `g_ModelMatrix` too, so a shader that ignores the matrix covers the screen (the stock neon
  scene's sky) and one that positions through the model matrix still does.
- **Particles** (h): the initializers `mapsequencearoundcontrolpoint` and
  `mapsequencebetweencontrolpoints`, from the public particle documentation (the meaning of the
  `flags` bits was not checked against Wallpaper Engine).
- **Scripts** (i), as the public SceneScript reference defines them: `AudioBuffers.average`/`left`/
  `right` as Float32Arrays, `engine.registerAsset`, `thisScene.getInitialLayerConfig`, a sound
  layer's `play`/`pause`/`stop`/`isPlaying` (reaching the scene's sound player by object name
  when the sound is on), a value of numbers as a Vec whatever it is called (`Vec3.multiply` on a
  shader constant), `localStorage.get/set/delete/clear` with its two locations (`clear()` alone
  clears the screen's values only), `thisScene.getLayer(n)` by index in scene order. A layer a script
  creates is not drawn by this engine; each one is named once in `diagnostics`
  (`scripts: thisScene.createLayer(...)`), and a missing asset (`models/bar.json`) as not found.
- **Textures, items, models** (j): a user texture property without a value draws the material's
  own texture (a note, not an issue), and a solid layer is the size of its object, never of its
  texture (a custom-background placeholder drew as a 32 x 32 square); a sheet of several large images is drawn from its first
  image (only that one is decoded), and no texture keeps a copy of its pixels in memory after
  its upload; a texture that cannot be read is named once with the reason;
  a scene file is found in the package named after it (`gifscene.json` in `gifscene.pkg`); a 3D
  model object is an issue of kind `model`, and a scene of models only fails with "it has N 3D
  model object(s), and this engine has no model renderer".
- **Animated values and combo conditions** (k): a value with the editor's keyframe animation
  follows its keys at the scene time (a ring's tint running magenta, cyan, magenta stayed red);
  a combo-bound layer or effect whose condition is one of the combo's options (`"spin"`) is shown
  when the combo holds it (a whole background and its vignette were hidden).
- **Particles** (l), each checked against the WallpaperMachine engine with hand-written systems:
  sprites the right way up and turning the right way; a system's `starttime` run before its first
  frame (light shafts are there from the start); control points in the object's space, world
  points through its placement, and moved by `instanceoverride.controlpointN`; a child without a
  type is a static child placed at its origin in the parent's space, and every child is drawn in
  its parent's space (a snow storm's fog had put a white mass over a scene from the scene's
  corner).
- **Compose layers of a scene larger than the output** (m) cover the scene; they covered the
  output's share of it (a third of a 4K scene drawn at 1280 x 720).
- **Older puppet files** (n): `MDLV0013` puppets are read (a face drawn as its atlas of parts),
  and a puppet with effects draws what its effects made (the skinned copy covered them with the
  plain picture). A particle child takes its instance's overrides; a start time runs at the
  system's own rate.

## What mirage cannot draw

From `docs/engines/mirage.md` section 6: no 3D model objects and no perspective camera (the stock
3D scenes Arsenal, Audiophile, Fantastic Car and Techno have models only and fail to load, each
model named; Demon Core, DNA Fragment and Ricepod have, besides their models, only particles placed
in world units for a perspective camera this engine does not have, and come out one flat colour;
Neon Sunset draws its sky and film grain since increment 10, without its sun and grid, which are
models); no layer a script creates; `MDLV0021` puppets with `MDLS0003`/`MDLA0006` sections parse
but are not drawn (their rest pose block is not read and animations after the first are
misread); a `systemfont_consolas` text is set in Menlo, wider than the face the editor measured
the layer with; lights
stubbed; several float texture formats undecoded; HDR not handled; multi-image animated textures
show image 0; float `%` in shaders is repaired as an integer modulo. None of this was tried on real
content: there is none on this Mac yet.

## Tests

| Test | What it proves |
|---|---|
| `theSyntheticSceneHasTheComputedPixelsAtTheReportedTimes` | Pixel values at known positions equal the values computed from the shaders for the scene time of each frame |
| `framesAreTopRowFirstAndBGRA` | Orientation and channel order with an asymmetric scene (`dg-corners`) |
| `aPropertyOverrideAtLoadChangesThePicture`, `setPropertiesChangesThePictureWhileItRuns` | User properties at load and while running |
| `pauseStopsTheFramesTheClockAndTheCPU` | No frames, a standing clock and (almost) no CPU while paused |
| `thePanelSizeIsTheLargestOutput`, `resizeKeepsThePropertiesAndTheClock` | Size limit and resize |
| `aLoadThatProducesNothingIsAFailure`, `aPartLoadSucceedsAndListsWhatIsMissing`, `aShaderThatDoesNotCompileIsNamed`, `itemsThatCannotBeScenesAreRefusedWithAReason`, `anObjectThatWasNotBuiltIsAnIssueEvenWithoutADiagnostic`, `anImageFieldThatIsNotAPathIsCountedAndReported` | The load result |
| `aPausedVideoTextureCostsNoWakeUps` | A video texture plays, costs no wake-ups while paused (fewer than 8 per second; 56.7 before change (f)) and plays again after resume |
| `cachesGoOnlyToTheDirectoryTheClientNamed`, `scriptStorageGoesToTheDirectoryTheClientNamed` | Where the engine writes |
| `thePointerMovesAParallaxLayer`, `sceneSoundIsOffUnlessAskedFor` | Pointer and sound |
| `theSoundOfARunningSceneIsSwitchedWithoutALoad`, `setMutedNeedsAScene` | `setMuted`: the player is built and released while the scene runs, frame numbers and clock go on |
| `aPropertyTheEngineReadsOnlyAtLoadIsNamedInTheReply`, `bindingsAreSortedByWhereTheEngineReadsThem` | `reload`: the size of an object is not shown until a load, a colour is shown at once; which bindings count as read at load |
| `anEndlessScriptLoopIsDetectedAndTheHostIsKilled`, `theHostLeavesWhenItsInputCloses`, `theHostRefusesToStartWithoutARendezvousName` | Process behaviour |
| `MirageIncrementFourTests`: `helloSaysWhatTheEngineTakes`, `scalingFlipAndScaleAreRefused`, `setRateRunsTheSceneClockFasterAndSlower`, `theFrameRateChangesInTheRunningScene`, `setVolumeReachesTheSoundPlayer` | The optional parts of the protocol: what `hello` lists; a part that is not taken is refused by name in `setOptions` and ignored in a `load` (the picture is the one of a plain load); the clock of the frames and the picture follow the rate, at 3, at 0.25 and from a `load` with `rate` 2; 10 and 60 frames per second in the running scene with the frame numbers going on; the level reaches the sound player, also while the sound is off |
| `aScriptThatAllocatesWithoutEndIsStoppedAtTheMemoryLimit`, `aSceneThatBehavesStaysUnderTheSameLimit` | The client's memory limit ends a host whose script allocates in a loop while the scene loads, and leaves a scene that behaves alone |
| `aDamagedAuthoredSizeIsAFailedLoadThatNamesTheSize`, `theAuthoredSizeRuleOnItsOwn` | Copies of `dg-synthetic` with an authored size of 0 x 0, -1280 x -720, 2000000000 x 2000000000, 1280 x 0, 32769 x 720 and 1280.5 x 720 fail to load with a text that names the size; the host stays; 32768 x 720, `auto` and the fixture itself load and draw |
| `SceneKindRuleTests`, `MirageIncrementFiveTests`: `aProjectWithoutATypeIsASceneByItsFile`, `aProjectThatIsNoSceneIsRefusedWithWhatWasFound` | Increment 5: the synthetic scene without a `type` and with its scene file under another name loads and has the computed pixels; a `type` that is no text is no usable type; a project whose file is a program, that names no file, that refers to another item or that names another kind is refused with what was found. `aDependencyIsTextOrAWholeNumberThatIsNotNegative` (review of increment 5): `"dependency": -1` or `1.5` names nothing, and the project stays a scene |
| `EngineUnitTests` | Embedded assets equal the vendored files, value conversions, the diagnostic classifier |
| `EngineIncrementTenTests.swift`: `HLSLConstructTests`, `StageConstantTests`, `ParticleSequenceTests`, `SceneScriptReferenceTests`, `TextureCaseTests`, `ItemLayoutTests` | Increment 10, in-process on the engine (WEKit and MirageRender only): each construct of the owner's scenes that was refused, rebuilt by hand. The same file (without the tests of functions that did not exist) was run against the engine as committed before the change: all 21 of those tests failed there, each for the reason the owner's scene was refused |
| `EngineIncrementTenTests.swift`: `PipelineConstructTests`, `UserShaderValueTests`, `TextureCaseTests.aSolidLayerWithATextureIsTheSizeOfItsObject` | Increment 10, second stage: a variable named `or` (and the other operator words) compiles for Metal; a fullscreen model whose shader ignores the matrix covers the scene with its texture coordinates 0 to 1, like one that uses it; `usershadervalues` bind constants to properties, also after a property changes; a solid layer with a 4 x 4 texture covers its object's 1280 x 720. Each failed with its fix taken out (run) |
| `EngineIncrementTenTests.swift`: `KeyframeAnimationTests`, `ConditionTests`, `OutputScaleTests`, `ParticlePlacementTests`, `PuppetLayoutTests`, and the review cases in `PipelineConstructTests` (model matrix, with an effect) and `SceneScriptReferenceTests` (`clear()`, `getLayer(n)`) | Increment 10, after the review and the look at the pictures (changes (k) to (n)): an animated constant at its keys in a loop and a single play, a mirror; a combo condition by option value; a compose layer of a 2560 x 1440 scene drawn at 1280 x 720 covers the frame; a sprite the right way up, a start time, local, world and overridden control points, a static child at its origin and with its instance's overrides, a start time at the system's own rate; an `MDLV0013` puppet is read, and a puppet with an effect draws the effect's result. Run in a scratch copy against the engine as the second stage left it (2026-12-01): 14 of these 15 fail there (the puppet-chain test already at the parse); `theStartTimeRunsAtTheSystemsOwnRate` passes there because that engine ran no start time at all: it guards the rate during the start, which an earlier draft of this change got wrong (run with it: 56 particles where the other engine has 24). `theScenesScriptPropertiesWinOverTheScriptsDefaults` passes there too: the engine already used the scene's values (the clock's seconds were drawn past the screen's edge, not left out) |
| `MirageIncrementTenTests` | Increment 10 through the host: the HLSL constructs together draw their computed colour (102, 153, 102) with no issue; an item whose scene is in `gifscene.pkg` loads and draws; a scene of models fails and names them; `--version` |

Measurements (CPU, footprint, GPU time per frame, paused cost at 2560x1664 and 30 fps) are in
`Packages/SceneHostKit/NOTES.md`.

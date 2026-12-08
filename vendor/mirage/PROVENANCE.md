# Provenance: mirage engine (vendored)

| | |
|---|---|
| Origin | https://github.com/maxxu123456/mirage |
| Commit | `a0c3335a958194a2ebfbd9873eb00da6c8203a2e` (branch `main`, 2026-09-04) |
| Licence | MIT, "Copyright (c) 2026 Max Xu"; the unchanged licence text is in `LICENSE` |
| Vendored on | 2026-11-18, from the unmodified checkout `vendor/_checkouts/mirage` |
| Audit | `docs/engines/mirage.md` (security audit, build, capabilities, gaps) |
| Version string of this copy | `a0c3335+driftglass.3` (reported by `driftglass-scenehost-mirage` in its `hello`; `.2` since change (f) and the load-report addition to (b), 2026-11-18; `.3` since changes (g) to (n), increment 10, 2026-11-29 to 2026-12-01) |

Not to be confused with laobamac/MirageWallpaper (GPL-3.0), a different project.

The author states that the renderer's behaviour was derived by studying linux-wallpaperengine
(GPL-3.0) and wallpaper-scene-renderer without copying code (upstream `CLAUDE.md`, section 9). That
statement was not checked against those sources.

## What was taken

Only what a scene host needs: the two library modules, the C shim for the shader tools, and the
engine's three own asset files.

| Path here | Upstream path | State |
|---|---|---|
| `LICENSE` | `LICENSE` | unchanged |
| `Sources/CShaderTools/` (2 files) | same | unchanged |
| `Sources/WEKit/` (14 upstream files) | same | 11 changed, 3 unchanged |
| `Sources/WEKit/EngineStorage.swift` | none | **ours** |
| `Sources/MirageRender/` (12 upstream files) | same | 7 changed, 5 unchanged |
| `Sources/MirageRender/LoadReport.swift` | none | **ours** |
| `Resources/WEAssets/` (3 files) | same | unchanged |
| `Package.swift` | replaces upstream's | **ours** |
| `driftglass-changes.diff` | none | **ours**: every change to upstream files as one unified diff |

Changed upstream files: `Sources/WEKit/AssetLocator.swift`, `Sources/WEKit/DynamicValue.swift`, `Sources/WEKit/ParticleModel.swift`, `Sources/WEKit/PuppetModel.swift`,
`Sources/WEKit/ScriptEngine.swift`, `Sources/WEKit/ScriptRuntime.swift`,
`Sources/WEKit/SceneModel.swift`, `Sources/WEKit/ShaderPreprocessor.swift`, `Sources/WEKit/ShaderRepair.swift`, `Sources/WEKit/WEProject.swift`,
`Sources/WEKit/WETexture.swift`, `Sources/MirageRender/ImageLayer.swift`, `Sources/MirageRender/ParticleLayer.swift`,
`Sources/MirageRender/SceneRenderer.swift`, `Sources/MirageRender/ShaderCompiler.swift`,
`Sources/MirageRender/SoundPlayer.swift`, `Sources/MirageRender/TextureStore.swift`,
`Sources/MirageRender/VideoTexture.swift`.

Every other vendored file is byte-identical to the commit above (checked with `cmp` against the
checkout on 2026-11-18).

## What was left out

| Upstream | Why |
|---|---|
| `Sources/Mirage/` (the menu-bar app, its window, library, settings, web view) | Not a scene host. The web view sets private WebKit flags that our rules forbid |
| `Sources/wetool/` (the command-line tool) | Not needed; `scenehost-view` renders through the host |
| `Sources/MirageRender/SystemAudioCapture.swift` | Change (c): system audio capture must not be reachable from the host. It is the only code that asks for the Audio Capture permission |
| `Sources/MirageRender/SpectrumAnalyzer.swift` | Used only by the audio capture. `SceneRenderer.setAudioSpectrum` is still there for a spectrum fed from outside, later |
| `Sources/MirageRender/ResourceLocator.swift` | It found the engine's own assets through `MIRAGE_RESOURCES`, the main bundle or the source path. The host passes that directory explicitly instead (it writes the three files into its cache directory from copies compiled into it) |
| `Tests/` | XCTest, which the Command Line Tools do not have. The colleague ran them on the unmodified checkout through a stand-in (54 tests, `docs/engines/mirage.md` section 4); they were not run on this copy |
| `scripts/`, `.github/`, `README.md`, `CLAUDE.md` | Build and release tooling and documents of the app |

## Local changes

Each change is marked in the source with a comment that starts with "Driftglass change" or
"Driftglass local addition". `driftglass-changes.diff` holds them all (2780 lines, 111 hunks, regenerated 2026-12-01 after changes (g) to (n), with `cd vendor && diff -ruN -x SystemAudioCapture.swift -x SpectrumAnalyzer.swift -x ResourceLocator.swift -x Mirage -x wetool _checkouts/mirage/Sources mirage/Sources`; checked: upstream `Sources` without the left-out files, patched with `patch -p1`, equals `Sources` here, `diff -r` prints nothing).

### (a) Every cache and storage location comes from the caller

Reason: run-time data belongs under the directories the client names (in production
`~/Library/Application Support/Driftglass/cache/scenehost/mirage/`), never under
`~/Library/Caches/Mirage`, the temporary directory or `UserDefaults`.

- New `Sources/WEKit/EngineStorage.swift`: `EngineStorage.configure(cacheDirectory:scriptStorageDirectory:)`.
  Until it is called, nothing is written anywhere.
- `ShaderCompiler.swift`: `cacheDirectory` is `EngineStorage.cacheSubdirectory("shaders")` (was
  `~/Library/Caches/Mirage/shaders`, created in the initializer before a caller could change it).
- `SoundPlayer.swift`: packaged sound clips are extracted to `<cache>/audio/<wallpaper key>/`
  (was `~/Library/Caches/Mirage/audio/...`). Without a cache directory, packaged sound is
  unavailable and says so.
- `VideoTexture.swift`: the MP4 of a video texture is written to `<cache>/video/` (was the
  temporary directory). Without a cache directory a video texture is unavailable.
- `ScriptEngine.swift`: the `localStorage` of scene scripts is the file
  `<script storage directory>/scripts.localStorage.<workshop id or "default">.json` (was
  `UserDefaults.standard`). Without a directory it lives in memory only. The limits (256 keys,
  64 KiB per value) are unchanged and are applied when the file is read, too.

### (b) A real load result

Reason: upstream reports a broken load as free text and still presents a picture of the clear
colour (`docs/engines/mirage.md` section 5, finding 1).

- New `Sources/MirageRender/LoadReport.swift`: `SceneLoadReport` (drawable objects, layers built,
  passes compiled, issues with kind and object id, notes, `producedNothing`) and
  `SceneLoadReport.classify`, which sorts each line of `SceneRenderer.diagnostics` into an issue or
  a note. The lines are written inside this package, so the wording is known; a line that matches
  nothing is reported as an issue of kind `other`, never hidden.
- `SceneRenderer.swift`: `loadReport`; `pipelineFailures` (render pipelines are created when a
  pass is first drawn, and the three places that dropped a failed pipeline silently now record it);
  the present pass ends its encoder when its pipeline is missing.
- `loadReport` accounts for every drawable object (added after the review of 2026-11-18): an
  object without a built layer and without any diagnostic naming it gets an issue of kind `other`
  ("object was not built, and the engine gave no reason"; for example a model whose `material`
  is not a material), and an object whose `"image"` is present but not a string counts as
  drawable and gets an issue of kind `model`. Upstream silently dropped both. Fixtures
  `dg-notmaterial` and `dg-badimage` of `Packages/SceneHostMirage`.

### (c) No system audio capture

`SystemAudioCapture.swift` and `SpectrumAnalyzer.swift` are not vendored (see above). Nothing else
referred to them.

### (d) No Steam-folder lookups

- `AssetLocator.swift`: `defaultAssetsDirectories()` and `defaultWorkshopDirectories()` are
  removed. They looked for `.../Steam/steamapps/common/wallpaper_engine/assets`,
  `.../Steam/steamcmd/...`, `~/Library/Application Support/Mirage/assets` and the Workshop content
  folders. The assets root is always the caller's `assetsDirectories` argument.

### (e) The debug pass log goes to standard error

- `SceneRenderer.swift`: with `MIRAGE_DEBUG` set, upstream prints one line per pass to standard
  output. Standard output of a scene host carries the control protocol, so the four `print` calls
  became calls of a file-private `passLog` that writes to standard error. (The host also moves
  its protocol channel away from descriptor 1 at start, as a second line of defence.)

### (f) Paused video textures do not decode

Reason: a paused scene host must not wake up (scene-host protocol, README section 6 of
`Packages/SceneHostKit`). Upstream never paused video textures from the scene host's side, and the
decoder rescheduled itself every half frame interval even with a full ring: measured 56.7 wake-ups
per second for a paused scene with one 30 fps video texture (review of 2026-11-18).

- `VideoTexture.swift`: the decode pump stops when it finds the texture paused and does not
  reschedule; `resume()` starts it again (a `pumping` flag prevents a second pump).
- `TextureStore.swift`: `setVideoTexturesPaused(_:)` pauses or resumes every video-backed texture,
  and one created while paused starts paused.
- The host calls it from `MirageEngine.setPaused` (`Packages/SceneHostMirage`). Test
  `aPausedVideoTextureCostsNoWakeUps` with the fixture `dg-video` (a 64x64 H.264 clip of our own in
  a TEX container).

### (g) HLSL constructs of Wallpaper Engine's shaders (increment 10)

Reason: effects of the owner's wallpapers were refused (hue, chromatic aberration, dot matrix,
VHS, scan line, hex pattern, foliage sway). The failure text named a glslang warning
("The following extension must be enabled to use this feature: GL_EXT_spec_constant_composites"),
which with relaxed errors never refuses a shader; the error that did came after a page of such
warnings and was cut off. Each refusal was an HLSL rule that GLSL does not have. The rules are
general; none is keyed to an effect.

- `ShaderCompiler.swift`: `errorsFirst`: a refused shader is named by glslang's errors; its
  warnings are counted, not shown.
- `ShaderPreprocessor.swift`: `mixedWidthOverloads` in the prelude: `mix`, `min`, `max`, `step`,
  `pow`, `clamp`, `smoothstep` with vectors of different widths truncate every vector argument to
  the narrowest, as HLSL's intrinsics do (`lerp(float4, float3, float)`). `finalize`: a varying
  that only the vertex shader declares is an input of the fragment shader that reads it.
- `ShaderRepair.swift`, repairs driven by glslang's diagnostics: an array index that is a float
  becomes `int(...)`; a shader's own definition of a built-in (`float mod(float, float)`, which
  glslang refuses for the precision of its parameters) is renamed with every call in that stage,
  so the calls reach the shader's function as in Wallpaper Engine; a `texture()` call on a
  `sampler2D` with a wider coordinate takes `.xy`; an input the fragment shader writes is copied
  into a global of its name; bool operands of `* / + -` become floats. `scanLeftPrimary` no
  longer takes `return` before a parenthesis for the name of a called function.
- `ImageLayer.swift`, `SceneRenderer.swift`: a uniform both stages declare under different
  material keys has a value per stage (`fragmentConstants`), as each stage has its own constants
  in Wallpaper Engine. `effects/foliagesway` declares `g_Strength` as "strength" (default 100)
  in its vertex shader and "strengthuv" (0.3) in its fragment shader; once the effect compiled,
  the shared value displaced the picture by its whole size. Test `StageConstantTests`.
- `ShaderPreprocessor.swift`: C++'s alternative operator tokens (`and`, `or`, `xor`, `bitand`,
  `bitor`, `compl`, `not_eq`, `and_eq`, `or_eq`, `xor_eq`, and `not` where it is no call) are
  renamed `we_<word>` like the GLSL keywords before them: they are identifiers in Wallpaper
  Engine's shader language and pass glslang and SPIRV-Cross, but Metal's compiler reads them as
  operators (the dot-matrix effect's `vec2 or = ...`: "expected unqualified-id", the pipeline
  was not made). Test `PipelineConstructTests.aVariableNamedLikeACPlusPlusOperatorWordCompilesForMetal`.
- `SceneRenderer.swift` (load report): a pipeline that cannot be made names the first error line
  of its reason (`pipeline could not be created: <shader> (MSL compile failed: ... error: ...)`);
  it was the shader's name alone.
- `ImageLayer.swift`: a `fullscreen` model that is not `passthrough` gets its quad in clip space
  with an identity matrix (the positions a shader that multiplies by the matrix computes): its
  shader may write `gl_Position = vec4(a_Position, 1.0)` (the stock neon scene's sky,
  `cloudsbg`), which drew a corner of itself stretched over the screen. `g_ModelMatrix` and
  `g_EffectModelMatrix` of such a pass are the identity too (`ImageLayer.modelMatrix`, after the
  review of 2026-12-01): a shader that positions through `g_ModelMatrix * g_ViewProjectionMatrix`
  (the LIGHTING variants) applied the copy matrix to clip-space positions and shrank the model
  to one pixel. Test `PipelineConstructTests.aFullscreenModelWhoseShaderIgnoresTheMatrixCoversTheScene`
  (positioned by nothing, by the MVP and by the model matrix, each with and without an effect).
- `SceneModel.swift`: `usershadervalues` of a material pass (user property → material key of a
  shader constant; the stock flag, DNA and neon scenes) bind the constant to the property, as a
  `{"user": ..., "value": ...}` entry of `constantshadervalues` does; they were ignored and the
  constant kept the shader's default. Test `UserShaderValueTests`.
- Tests: `Packages/SceneHostMirage`, `HLSLConstructTests` and
  `MirageIncrementTenTests.theHLSLConstructsCompileAndDrawTheirComputedColour`.

### (h) Two particle initializers (increment 10)

`ParticleModel.swift`, `ParticleLayer.swift`: `mapsequencearoundcontrolpoint` ("position around
control point") and `mapsequencebetweencontrolpoints` ("position between control points"), from
the public particle documentation (docs.wallpaperengine.io): `count` positions (a fraction of a
count drifts), `bounds`, `limitbehavior` repeat or mirror, the control point(s), the circle's
`axis` and the emitter's distance as its radius, `speedmin`/`speedmax` in the frame of the spot,
and for the line `flags` 1, 2, 4 (reduce the offset, velocity and size towards the ends) and 8
(an arc of `arcamount`, towards `arcdirection`). The bit meanings were read from the editor's
option order and from the base assets' own systems; they were not checked against Wallpaper
Engine. Tests: `ParticleSequenceTests`.

### (i) Scene scripting calls of the public reference (increment 10)

`ScriptEngine.swift`, `ScriptRuntime.swift`, `SceneRenderer.swift`, `SoundPlayer.swift`, as the
SceneScript reference defines them: `AudioBuffers.average`, `.left` and `.right` are
Float32Arrays of the resolution (they were the number 0 and plain arrays); the constants
`AUDIO_RESOLUTION_16/32/64`; `engine.registerAsset(file)` returns an IAssetHandle;
`thisScene.createLayer` takes a path, a handle or a configuration and every request is named once
in the script diagnostics (this engine draws no layer a script creates; a path that does not
exist, such as the `models/bar.json` some wallpapers create, is named as not found);
`thisScene.getInitialLayerConfig(layer by name, index or object)` returns a copy of the object as
`scene.json` holds it; a layer's `play`, `pause`, `stop` and `isPlaying` (ISoundLayer), which
reach the scene's sound player by object name (`WallpaperSoundPlayer.setScriptState`); a value of
two to four numbers reaches a script as a Vec2/3/4 whatever the property is called (a shader
constant's `g_Scale`, which a script multiplied); `localStorage.get/set/delete/clear` with
`LOCATION_GLOBAL` and `LOCATION_SCREEN` (ILocalStorage; `clear()` without a location clears
`LOCATION_SCREEN` only, the reference's default, after the review of 2026-12-01: it cleared
every key). `thisScene.getLayer(n)` and `getObject(n)` with a number return the layer at that
index in scene order (`__weLayerByNameOrIndex`), the layer `getInitialLayerConfig(n)` reads; a
number became a layer keyed "1" that no object has. Tests: `SceneScriptReferenceTests`.

### (j) Textures, packages, models (increment 10)

- `SceneRenderer.swift`: a `usertextures` entry names a user property (`scenetexture`); without a
  value the material's own texture of that slot is drawn and a note (not an issue) says so; with
  one, the texture it names. A name the project does not declare is a texture name, as before.
- `WETexture.swift`, `TextureStore.swift`: only the first image of a multi-image texture is
  decoded (it is the only one drawn); sheets of several 8192 x 8192 images went over the
  decoder's 256 MiB limit and were lost. A texture that is there but cannot be read is named with
  the reason (`texture could not be decoded: ...`, a stamp shown as printable text), once. A GPU
  texture keeps its source's description without the pixels (`WETexture.withoutPixels`): every
  texture was held twice, on the GPU and in memory (test `anUploadedTextureKeepsNoCopyOfItsPixels`).
- `SceneRenderer.swift`: a solid layer (`"solidlayer": true`) is the size its object gives even
  when its material or a material instance has a texture (`util/white`, or the user texture of
  a custom background, stretched over it); the texture's size made it a 32 x 32 square in the
  middle of the scene. Test `TextureCaseTests.aSolidLayerWithATextureIsTheSizeOfItsObject`.
- `WEProject.swift`: the package is named after the scene file (`gifscene.json` in
  `gifscene.pkg`, the editor's GIF template), `scene.pkg` the fallback.
- `SceneRenderer.swift` (load report): a 3D model object is an issue of kind `model`
  ("model not drawn: ... (this engine has no 3D model renderer)"); upstream dropped it in silence.
  An issue the engine met twice is listed once.
- Tests: `TextureCaseTests`, `ItemLayoutTests`, `MirageIncrementTenTests`.

### (k) Keyframe animations and combo conditions (increment 10, 2026-12-01)

- `DynamicValue.swift`: a scene value that carries the editor's keyframe animation
  (`{"value": ..., "animation": {"c0": [keys], ..., "options": {"fps", "length", "mode"}}}`) takes
  the animation's value at the scene time (`KeyframeAnimation`, `PropertyStore.animationTime`,
  set by `SceneRenderer.render` each frame) and counts as bound, so it is resolved every frame;
  the static value was drawn, and a shader constant written this way was not set at all (its
  object is no number), so it kept the shader's default (the Cybering ring stayed red where its
  tint runs magenta, cyan, magenta). The playhead is `seconds * fps` frames, wrapped by `loop`,
  run back and forth by `mirror`, held at the end by `single`; between keys the value follows
  the cubic Bezier of the outgoing and incoming handles (`front`, `back`: x in frames, y in
  value units), linear without them. Written from the file format; the easing between keys is
  an inference that matched the other engine's colours at 3, 20 and 60 s on the scene it was
  found on, not a measurement of Wallpaper Engine. A missing `mode` is taken as `loop`.
  Tests `KeyframeAnimationTests`.
- `DynamicValue.swift` (`ConditionEvaluator.matches`): a combo-bound value's `condition` that
  is the value of one of its options, written bare (`"condition": "spin"`), is true when the
  combo holds it; read as an expression, the word named a property that does not exist and every
  option-bound layer and effect stayed hidden (a whole background, a vignette, a chromatic
  aberration). Test `ConditionTests`.

### (l) Particles: orientation, start time, control points, children (increment 10, 2026-12-01)

Each found on the owner's scenes and checked against the WallpaperMachine engine with
hand-written systems drawn by both hosts.
- `ParticleLayer.swift`: `g_OrientationUp` and `g_ViewUp` are `(0, -1, 0)`, the screen's up in
  this layer's y-mirrored space; with `+y` every sprite was drawn upside down and turned the
  other way (light shafts rose from the bottom instead of falling from the top).
- `ParticleLayer.swift`: a system's `starttime` is run before its first frame (`prewarm`, steps
  of a 30 fps frame, at most about six million particle steps); it was read and never used, so
  slow systems (light shafts born every five seconds, a snow storm) were empty or thin at first.
  The start runs at the system's own rate, without the instance's `rate`: with a hand-written
  system (rate 1, instance `rate` 5, start 10 s, drawn at 3 s) the WallpaperMachine engine leaves
  24 particles, the instance rate during the start would leave 56, and a scene's light shafts
  with five times the rate came out far brighter than there.
- `ParticleLayer.swift`, `ParticleModel.swift`: control points are in the layer's own space: a
  local offset with y flipped like the emitter's origin, a world-space or cursor point through
  the inverse of the object's placement (scale and turn included); `instanceoverride` moves a
  control point (`controlpoint0` to `controlpoint7`, in the space the point's flags name).
  Upstream kept local offsets unflipped, subtracted only the origin from world points and
  ignored the override.
- `ParticleModel.swift`, `SceneRenderer.swift`: a child without a `type` is a static child (a
  system of its own at the child's `origin`, `angles` and `scale` in the parent's space), as
  the editor writes it; upstream made it a spawn child (a snow storm put a huge fog sprite at
  every flake's birth: a white mass over the scene). Every child is drawn in its parent's space;
  it had the placement of an object with none (the scene's bottom left corner). An event child
  gets particles only from its parent's events; its own emitters no longer run as well. A child
  takes its instance's `instanceoverride` (rate, size, alpha, colour, ...), as the other engine
  draws it: a static child ran at its file's own rate beside a slowed parent. The
  particle layer's turn in the plane is the resolved one (scripts, parents), as its origin is.
- Tests: `ParticlePlacementTests`.

### (m) Render-target sized layers under a reduced output (increment 10, 2026-12-01)

`SceneRenderer.swift`: a layer sized by a render target (a compose layer's `_rt_FullFrameBuffer`)
takes that target's size in scene units when the scene is drawn into smaller targets
(`renderScale` below 1); in target pixels, a compose layer of a 3840 x 2160 scene drawn at
1280 x 720 covered a third of the screen, its effects (vignette, scan lines, reflections) a
rectangle in the middle. Test `OutputScaleTests`.

### (n) Older puppet files (increment 10, 2026-12-01)

`PuppetModel.swift`: in an `MDLV0013` puppet the word after the tag is the vertex layout's herald
and the vertex block's byte count follows the material directly; the reader scanned for a
herald past it and the puppet "could not be parsed", so the layer drew its atlas of parts
unskinned (a face in pieces). `SceneRenderer.swift`: when a puppet layer has effects, the skinned
pass appended after the chain takes the chain's end as its slot 0 (and texture coordinates
without the texture's padding ratio, `puppetBinding`), not the material's own texture: it covered
every effect's work with the plain picture (found once the older files parsed: a scene's shine
and iris effects were gone). Tests `PuppetLayoutTests` (the chain test also fails before for the
parse alone: its puppet is of the older layout).

### Manifest

`Package.swift` is ours: tools version 6.0 with `swiftLanguageModes: [.v5]` (the sources are not
written for Swift 6 concurrency checking; our packages import them with `@preconcurrency`),
platform macOS 15, products `WEKit` and `MirageRender` only. The Homebrew prefix is fixed to
`/opt/homebrew` (upstream probed for an Intel prefix).

## What is still as upstream and worth knowing

- Environment variables `MIRAGE_DEBUG` (pass log, see (e)) and `MIRAGE_NO_PUPPET` are still read.
- The in-memory shader cache is unbounded: one host process per scene is the intended use.
- `SceneRenderer.dayTime()` reads the wall clock (`g_Daytime`, scripts).
- Scene scripts run in JavaScriptCore without a time limit; a script in an endless loop blocks the
  render thread. The client's watchdog kills such a host (tested with a synthetic scene).
- Scene sound (`WallpaperSoundPlayer`, AVAudioPlayer) is in the library; the host creates it only
  when a load says `muted: false`.

## Follow-ups (not done in this increment)

| Change | Why |
|---|---|
| Allocate a layer's two composites only when it has more than one pass or another object samples it | Memory: a synthetic scene of seven full-screen layers has a 476 MB footprint at 2560x1664 (`Packages/SceneHostKit/NOTES.md`) |
| Repair float `%` as `mod()` instead of an integer cast, after checking against real shaders | Fidelity (`docs/engines/mirage.md` section 5, finding 2) |
| Resolve combo-changing user properties without a reload | A property that changes a shader combo has no effect until the scene is loaded again |
| A 3D model renderer with a perspective camera, depth and lighting | Stock arsenal, audiophile, fantasticcar, techno (no picture), demon_core, dna_fragment, ricepod (blank), retro's background and neon_sunset's sun and grid. Retro's `bgfade` is the cheapest case: a four-vertex `.mdl` whose own shader places it from its texture coordinates, no camera needed |
| Puppets of `MDLV0021` with `MDLS0003` and `MDLA0006` sections | They parse, but the block after the bones (the rest pose) is not read and every animation after the first is misread; the figure is not drawn (a scene's samurai) |
| Fonts named `systemfont_<face>` that the Mac lacks | `consolas` falls back to Menlo, wider than the face the editor measured the layer with, so a clock grows past its box |
| A structured diagnostic at the source instead of classifying text | Would make `SceneLoadReport.classify` unnecessary; touches about 25 places |

## How to update

Check out the new upstream commit under `vendor/_checkouts/mirage`, copy the same directories,
delete the three files listed under "left out", apply `driftglass-changes.diff` with
`patch -p1 < driftglass-changes.diff` run in this directory (`vendor/mirage`), run
`tools/swift-test.sh Packages/SceneHostMirage`, and update this file.

The diff is generated in `vendor/` with

```sh
diff -ruN -x SystemAudioCapture.swift -x SpectrumAnalyzer.swift -x ResourceLocator.swift -x Mirage -x wetool \
    _checkouts/mirage/Sources mirage/Sources > mirage/driftglass-changes.diff
```

(`diff` exits with status 1 because the trees differ.) Check on 2026-11-18, after change (f): a
copy of upstream `Sources` at the commit above, without the three left-out files, patched with
`patch -p1` from a directory beside it, equals `vendor/mirage/Sources` (`diff -r` prints nothing).

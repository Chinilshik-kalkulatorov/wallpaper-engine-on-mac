# Test fixtures of the WallpaperMachine host

Small scene items written for the Driftglass tests. Nothing here comes from Wallpaper Engine: the
shaders, models and materials are our own and use Wallpaper Engine's file layout and GLSL dialect.

Most tests use the fixtures of the mirage host
(`Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures`, see the README there), on purpose:
the two hosts are compared on the same items. The four below are the ones the engine audits used
and that the mirage host's tests do not have. They were copied here on 2026-11-18 from the
(git-ignored) evaluation directories so that the tests do not depend on them.

| Item | From | What it is for |
|---|---|---|
| `dg-packed` | `vendor/_build/wallpaperengine-mac-renderer/synthetic` | `dg-synthetic` as a `project.json` plus one `scene.pkg` (written by our own packer): a packed item gives the same pixels |
| `dg-repair` | the same | A backdrop shader with HLSL habits: `(g_Time * 4.0) % 2.0`, `lerp`, `saturate`, a `vec4` assigned to a `vec3`. This engine computes a real floating-point remainder, mirage an integer one |
| `wm-parallax0` | `vendor/_build/WallpaperMachine/fixtures` | `dg-parallax` with `cameraparallaxdelay` 0 and a constant alpha: in this engine a delay above 3 holds the camera still |
| `wm-storage` | the same | `dg-storage` with Wallpaper Engine's `localStorage.get` and `set` (the mirage fixture uses the browser's `getItem` and `setItem`, which this engine does not have); it also writes a global key, calls `engine.openUserShortcut`, and shows the run count in the tile's alpha |

Two more were written for this host on 2026-11-18:

| Item | What it is for |
|---|---|
| `wm-reload` | `wm-parallax0` with the scene's `cameraparallaxamount` bound to the user property `parallaxamount` and the tile's colour bound to `tilecolor`: a property this engine reads only while it loads, next to one it applies to the running scene |
| `wm-pkgvideo` | The scene of `dg-video` as one `scene.pkg` in which the clip is a plain MP4 (the same generated test pattern, taken out of its TEX container): this engine plays such a clip from a copy in the temporary directory. Written by `make-wm-pkgvideo.py`, which documents the package layout it writes |

Five more were written on 2026-11-28 for increment 5 (the first real content), each for a part of
the format that the stock scenes of Wallpaper Engine use and no fixture had
(`IncrementFiveTests.swift`):

| Item | What it is for |
|---|---|
| `wm-usershader` | One layer in three bands. Its material hands three constants of its shader to properties through `usershadervalues`: a colour (`backcolor`), a slider (`level`), and a colour for a property the project does not declare (`ghost`), which keeps the default the shader declares |
| `wm-motes` | A particle system (a shader of our own that draws each particle as a plain square) whose material hands its two colours to properties of the project through `usershadervalues`; the particles' own red picks between them |
| `wm-handlers` | A card under an effect whose pass constant `mode` carries a script of handlers only (`applyUserProperties` writes `thisObject.mode` from the combo `choice`), and a scene whose `clearcolor` carries one too (`thisObject.clearcolor` from the colour `sky`) |
| `wm-fullscreen` | A `"fullscreen": true` layer whose vertex shader writes the position out as it comes, so the quad has to arrive in clip space; red and green follow the texture coordinate across the whole picture |
| `wm-ddy` | A layer that shows the signs of `ddy` and `ddx` of its texture coordinate: green and blue when both are Direct3D's |

The variants the tests of increment 5 make in their scratch directory: `dg-synthetic` and
`dg-packed` without a `type` and with the scene file under another name; `wm-usershader` with
every document written with comments and trailing commas; `dg-synthetic` with a script that
makes a layer from a model whose texture is a sprite sheet (the TEX container, four frames of
64 x 64 in opaque white, is written by the test itself); `wm-fullscreen` with five other
forms of its vertex shader (the transform inside a branch that is switched off, and the same
branch switched on by a combo of the material; a comment that names the matrix; a matrix that
is multiplied into a value nothing uses; a shader that does transform), which all have to
give the picture of the fixture itself.

**The model scenes of `ModelSceneTests.swift` (increment 5, second half) are not here at all.**
Each test writes its item into its scratch directory with `ModelSceneBuilder`: `project.json`,
a scene file with a camera three units in front of the origin and a `general` block that says
nothing about an orthogonal projection, shaders of ours (one colour from a material constant;
a model matrix declared with three columns; the ambient colour and the first light; the sum
of the audio spectrum; one colour at half coverage, for a material that blends), materials,
and model files that the test builds byte by byte: one mesh or two, each a square of two
triangles in the layout "position, texture coordinate", in the MDL version the test asks for
(4 with one or two material names, 14, 17, 23; 9, and a version 4 file with bytes after its
last mesh, for the refusals; squares whose positions are NaN or infinite). Three tests write
their scene file in another way: without a `general` block, and with an
`orthogonalprojection` that is `false`, a number or text. The layout written is the one
`engine/patches/0016-mdl-version-4-and-skins.patch` describes. No model, shader or number of
it is taken from a Wallpaper Engine file.

`wm-storage` was changed here: its `project.json` declares the property `dg_shortcut` (type
`usershortcut`, a value that names nothing), because this engine refuses
`engine.openUserShortcut` for a property the project does not declare.

Tests that need a variant of an item (a scene without its backdrop, a sound object, a damaged file)
make it in their scratch directory from one of these.

The items of `LimitsTests.swift` are such variants of `dg-synthetic`, made by
`WMSupport.scripted` with another script on the tile's alpha (nothing is checked in for them):

| Variant | Script | What it is for |
|---|---|---|
| `wm-fill-1e9` | `update`: `new Array(1e9).fill(1)` | Reaches the script runtime's memory limit on every call |
| `wm-fill-1e6`, `wm-push-3e5`, `wm-typed-2e6` | `update`: a million-element array, 300,000 pushes, a 16 MB typed array | Ordinary scripts that allocate on every frame |
| `wm-join-1e8` | `update`: `new Array(100000000).join('')` | One built-in call of 1.7 s that no interrupt reaches |
| `wm-top-join`, `wm-top-join-long` | top level: `join` over 150 million and 2,000 million elements | A script start that outlasts the load time limit, and one that outlasts the stop limit |
| `wm-late-join` | `update`: from its fourth call on, `join` over 2,000 million elements | A running scene whose script does not come back, so that the engine cannot be stopped |
| `wm-slow` | `update`: waits 25 ms | A scene far below its frame rate that breaks no limit |
| `wm-missing-texture` | (no script) a third layer with `dg-video`'s model, material and shader, without `materials/dg_video.tex` | One missing texture |
| `wm-size-*` | (no script) `general.orthogonalprojection` negative, huge, zero, half zero, `auto` | A damaged authored size |

`dg-runaway` of the mirage host's fixtures (a megabyte of text per loop round, without end) is
used as it is. **Start it only through a client with a memory limit or with this host's patched
engine**: see the README there.

Two more were written on 2026-11-28 for increment 6 (sound; `IncrementSixTests.swift`), each a
scene that reads the sound in one of the two ways Wallpaper Engine's scenes do. The agent may
use them too: they are the smallest scenes for which the `wm` host reports `readsAudio`.

| Item | What it is for |
|---|---|
| `wm-audio-shader` | One layer over the whole 1280 x 720 canvas whose vertex shader reads `g_AudioSpectrum64Left` and `g_AudioSpectrum64Right` and hands the loudest band of each side to the fragment shader: red is 0.1 + 0.8 x left, green 0.1 + 0.8 x right, blue 0.3. In silence the picture is (26, 26, 77) everywhere; a tone of 1 kHz at −6 dBFS on both sides makes red and green about 204 |
| `wm-audio-script` | A tile of 640 x 360 in the middle (colour 1 0.5 0) on the clear colour 0.05 0.05 0.08, whose `alpha` a script sets from `engine.registerAudioBuffers(engine.AUDIO_RESOLUTION_16)`: 1 while a band of the average is above 0.25, 0 otherwise. Silence shows (13, 13, 20) in the middle, a tone the tile (255, 128, 0) |

The colour tests of increment 6 write an assets folder of their own into their scratch
directory with a colour pass written for them (`materials/util/ccsimple.json`, and
`shaders/ccsimple.vert` and `.frag` with the combos `COL` and `LUT`): the parameters Wallpaper
Engine documents for its pass ((b/50)², (c/50)^0.5, (s/50)^0.5, h/100 − 0.5) applied as
brightness times, contrast around 0.5, saturation towards Rec. 709 luma and a hue turn in HSV.
It is not Wallpaper Engine's shader (which stays in the owner's assets and is used only by the
test that is skipped without `content/real/library`). One lesson: the engine's translator
refuses GLSL's `fract` (Wallpaper Engine's dialect writes `frac`) and draws the pass with its
fallback shader, dark red (128, 0, 0).

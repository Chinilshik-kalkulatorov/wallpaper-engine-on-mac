# Provenance of SceneHostWM

## What this package is, in terms of origin and licence

| | |
|---|---|
| Source in this package | Written here for Driftglass on 2026-11-18, 2026-11-28 and 2026-11-29: `Package.swift`, `Sources/`, `Tests/`, `engine/build-engine.sh`, `engine/check-imports.sh`, the twenty-seven patch files, the fixtures. **No file of the engine is copied in.** |
| What the executable links | The static libraries of the WallpaperMachine engine core, built by `engine/build-engine.sh` into `vendor/_build/WallpaperMachine/dist` (git-ignored) |
| Licence of the executable | **GPL-3.0-only**, because it links the engine. The licence text is `LICENSE` (byte-identical to the `LICENSE` file of the engine's repository). The source of this package is offered under the same licence |
| How it is kept apart | The binary runs only as its own process, started by a client through scene-host protocol v1 (JSON lines and IOSurfaces). Nothing of it is linked into the agent, the app or any other package. `Packages/SceneHostKit`, whose library products this package links, is our own code with no third-party source |
| Distribution | None. A personal tool on one Mac. If that ever changes, the GPL's obligations apply to this binary: the corresponding source is this package plus the engine at the pinned commit plus the patches |

## The engine

| | |
|---|---|
| Project | WallpaperMachine, https://github.com/MMFoundation/WallpaperMachine |
| Commit | `a27c032953dca2909b270d760d98bc6ba71ae4bd` (`engine/PINNED_COMMIT`), fetched shallow by the build script |
| Licence | GPL-3.0-only (`LICENSE`, `LICENSING.md` of the repository) |
| What is built | Only `Renderer/Engine` (CMake target `wescene-renderer` and the static libraries it needs: `Renderer/Media`, `Renderer/Sound`, `Renderer/Surface`) and the Rust crate `Renderer/Shader` (`wm-shader`, C interface). Nothing of the application, its updater, telemetry, Steam or system-wallpaper code |
| Audit | `docs/engines/wallpapermachine.md` (2026-11-18): no network, process-spawning, Steam or private-API code in the built subset; what a scene script can reach; where the engine writes |
| Their own provenance note | `LICENSING.md` says the project began from a GPL-2.0-only renderer and was rewritten under a clean-room protocol; the tree documents behaviour by addresses inside the Windows program. That is their conduct; nothing of it is copied here |

Libraries vendored inside the engine's repository and linked into the binary, with their own
licences: FreeType (used under GPL-2.0-or-later), HarfBuzz (Old MIT), msdfgen (MIT), stb_vorbis and
miniaudio (public domain or MIT-0), naga 29.0.3 (MIT or Apache-2.0, with one documented upstream
patch). The Rust crate's 28 dependencies come from crates.io, pinned by checksum in the
repository's `Renderer/Cargo.lock` and built with `--locked`.

Libraries from outside the engine's repository, linked statically since increment 8 (until then
they were Homebrew's dynamic libraries, loaded at run time): quickjs-ng 0.18.0 (MIT) and brotli
1.2.1 (MIT; the bundle had 1.1.0, Homebrew's formula names only 1.2.1), both built by
`tools/static-libs.sh` from the release archive Homebrew's formula names, checked against its
SHA-256; lz4 1.10.0 (BSD-2-Clause) and libpng 1.6.59 (libpng-2.0), Homebrew's own static archives.
The archive URLs, versions and SHA-256 are in `vendor/_build/static/PROVENANCE.md` (the bundle
carries a copy as `Contents/Resources/Licenses/static-libraries-PROVENANCE.md`), the licence texts
in `vendor/_build/static/licenses/`. quickjs-ng is built without its `quickjs-libc` part (files,
processes), which the engine never calls. nlohmann-json 3.12.0 (MIT) is a library of headers,
compiled in from Homebrew's copy (configured from its keg, whose include folder holds only
`nlohmann/`, so no other header of Homebrew reaches the engine; `engine/check-include-paths.sh`).
lz4's licence text there is the BSD 2-Clause notice of its `lib/` (the header comment of `lz4.h`,
with Yann Collet's copyright line), followed by the repository's summary of its licences.

## Our patches to the engine (`engine/patches`, applied in name order)

Patch set 6, the `driftglass.6` in the version the host reports (`a27c032+driftglass.6`):
patches 0029 (a streamed sprite sheet keeps the pictures every draw of it asks for) and 0030 (a
streamed sheet is decoded without copying its file, and a picture it lets go is given back at
once) were written on 2026-12-01 after
the review of increment 10's wm work (`NOTES.md`, section 17.6); both change only what our patch
0021 added and are our own, under the engine's licence. Patch set 5 (`a27c032+driftglass.5`):
patch 0028 (a rope fed at its rate is measured against rate x lifetime, not the frame rate) was
written on 2026-12-01 from the pictures of his library (increment 10, item 2; `NOTES.md`,
section 17.5). Upstream's head `efd8723` changes nothing in `Scene/Particle` or in the rope
measure; it is our own, under the engine's licence. Patch set 4 (`a27c032+driftglass.4`):
patches 0021 to 0027 were written on 2026-11-29 from the owner's own library (increment 10,
"Increment 10 contract" in `docs/02-architecture.md`; `NOTES.md`, section 17). Upstream's head
`efd8723` was read for each of them: its TEX reader still says "the stamps are not TEXV and
TEXI", its renderer still reads a sprite sheet whole and gives a scene up for a picture it
cannot load, its particle reader still reads `bounds` as three numbers, its parser still says
"ShaderValue: ... not found in glsl", and neither the shader crate's `legalize` nor its
`dialect/convert/stmt.rs` changed since the pin; nothing was ported, all seven are our own,
under the engine's licence. Patch set 3 (`a27c032+driftglass.3`) was 0001 to 0020. Patch
set 1 was patches 0001 to 0004; 0005 and 0006 (patch set 2) were added on 2026-11-18 after the
review of the host; 0007 to 0020 were written on 2026-11-28 from the first real content
(increment 5, "Scenes" in `docs/02-architecture.md`: 0007 to 0013 in its first half, 0014 to
0018 in its second, the model scenes; 0019 and 0020 after the review of both halves, which
also changed 0007, 0010 and 0014: `NOTES.md`, section 13). Each of 0007 to 0030 has a header
that says what it is for.

**Upstream.** The pinned commit does not move. Upstream's head on 2026-11-28 is `efd8723`
(84 commits since the pin by `git rev-list --count a27c032..upstream/main`, fetched into the checkout as the ref `upstream/main` without touching
the working tree). Its log and the diffs of every file the seven patches change were read:
`Project/ProjectProperties.cpp` gained a flag for `usershortcut` properties, `WPSceneParser.cpp`
changes for puppets, text and parallax, the shader crate and the particle code are unchanged.
None of it reads `usershadervalues`, accepts a project without a type, reads comments in JSON,
builds a fullscreen layer in clip space, changes the sign of `ddy`, sizes a script-made layer
by a sprite frame or makes a program for a script of handlers only. For the second half the
same head was read again, file by file: `Scene/Parse/wpscene/WPScene.cpp` (unchanged since the
pin: a scene without `orthogonalprojection` is still a canvas), `WPSceneParser.cpp` (the plan
of the object list still skips entries without an id), `WPMdlParser.cpp` (206 changed lines,
all for puppets; the lowest version read is still 13 and the header's second word is still
read past), `wpscene/WPMiscObject.hpp` (no `skin`), `Scene/MetalRender/MetalRender.mm` (253
changed lines; the copy of a uniform value into its block is the same line). For the two
patches of the review it was read once more: `Scene/RenderCommon/SceneToRenderGraph.cpp`
draws the submeshes of a node in the order of their index (the same loop, with one more
argument), and `WPMdlParser.cpp` and the model loader of `WPSceneParser.cpp` check no vertex
position for being a number. **Nothing was ported;** all fourteen are our own, under the
engine's licence (GPL-3.0-only).

| Patch | Files it changes | Why |
|---|---|---|
| `0001-iosurface-output.patch` | `Scene/MetalRender/MetalRender.mm`, new `Platform/Apple/DriftglassOutput.h` (138 added lines, 6 changed) | The engine presents only into the drawables of a `CAMetalLayer`. With a provider installed, the final composition goes into an IOSurface the host hands out, at an explicit size, and nothing is presented. Written and proven by the engine audit; unchanged |
| `0002-project-without-general-properties.patch` | `Project/ProjectProperties.cpp` (8 added lines, 1 changed) | A `project.json` without `general` or `general.properties` is refused by the engine; with the patch it declares no properties. Needed for 11 of the 31 synthetic items of the audit. Whether real Workshop items lack that object is not known; if none does, the patch can go. From the engine audit; unchanged |
| `0003-load-report-preview-report-scene-clock.patch` | `Scene/SceneWallpaper.cpp`, `Scene/Parse/WPSceneParser.cpp`, `Scene/include/Scene/Scene.h`, new `Platform/Apple/DriftglassReport.h` (170 added lines, 1 changed) | Four things the protocol needs and the engine says only in its log or not at all: (1) a **load report** as numbers, for every load attempt: refused with the engine's reason, or parsed with the authored size and how many image, model, text and particle objects the parser set out to build and built (the unpatched engine reports six kinds of whole-scene refusal only as log lines, and a scene of which nothing was built counts as drawing); (2) the names of the **properties the engine reads only while it loads**, after each property document (unpatched: one log line, and only when the set changes); (3) the **scene clock** of the frame being drawn, so that `frame.time` is the clock the shaders saw; (4) a **start value for the clock**, so that a resize, which loads again, continues it |
| `0004-pipeline-archive-switch.patch` | `Scene/SceneWallpaper.cpp`, `Platform/Apple/DriftglassReport.h` (19 added lines, 1 changed) | A process-wide switch for the Metal binary pipeline archive. Each time Metal serialises one, it leaves a scratch directory in the user's cache folder (`com.apple.gpuarchiver`, about 0.4 MB, found by the audit and seen again here), outside every directory the host was given. The host switches the archive off unless started with `--pipeline-archive`; the translated shader programs are cached either way |
| `0005-script-strikes-for-uninterruptible-calls.patch` | `Scripting/ScriptEngine.cpp` (74 added lines, 2 changed) | The engine's limits for a scene script (50 ms per call, 64 MiB) are enforced by an interrupt that the script runtime asks for between bytecodes, and only every few thousand of them. Two kinds of call are therefore never interrupted, and the unpatched engine repeats them on every frame for as long as the scene is loaded: a call that spends its time inside one built-in function (`new Array(1e8).join('')`: 1.7 s per call, the host at a full core and one frame every two seconds), and a call that reaches the memory limit (the script library catches the "out of memory" exception and the call counts as complete; every such call fills the script heap first). With the patch a host-initiated call that used more **processor time** than its budget, or that ran out of memory, counts like an interruption: three in a row switch the program off, with a log line. A call that was only slow keeps its result. Processor time of the thread and not wall time, because this check looks at every call and must not count a suspended process or a wait for a page against a script |
| `0006-script-heap-large-blocks.patch` | `Scripting/ScriptEngine.cpp` (115 added lines, 1 changed) | The script runtime is created with allocator functions of ours (`JS_NewRuntime2`). Blocks under 1 MiB use `malloc` as before; a block of 1 MiB or more is its own anonymous mapping and is unmapped the moment the runtime frees it. Reason, measured in the host: a script that builds and drops a large array on every frame made the system allocator keep the freed blocks, dirty, in its cache (`MALLOC_LARGE (empty)` in `vmmap`), and the host went from 60 MB to 0.7 to 1.0 GB of physical footprint. The table that tells a mapping from a malloc block is outside the script's memory, so nothing a script writes can make the engine unmap something else |
| `0007-project-without-type.patch` | `Project/ProjectManifest.cpp`, `Project/ProjectManifest.hpp`, `Scene/SceneWallpaper.cpp` | A `project.json` that names no usable `type` was "unknown" to the engine's manifest reader and refused by its scene source resolver; a `type` that was not text failed the read. Two stock scenes of Wallpaper Engine are written that way. With the patch such a project is a scene when its `file` is a `.json` or `.pkg`, unless it only refers to another item (`dependency`: text that is not blank, or a whole number that is not negative; a negative or fractional number names nothing, as WEKit reads the member; changed after the review); a project that names another kind is refused as before, with the word it names. The rule of `Packages/WEKit` (`Project.Kind`) |
| `0008-usershadervalues.patch` | `Scene/Parse/wpscene/WPMaterial.h`, `WPMaterial.cpp`, `Scene/Parse/WPSceneParser.cpp` | `"usershadervalues": {"<property>": "<constant key>"}` in a material pass was not read at all, so nine of the seventeen real scenes kept the defaults of their shaders (a flag in grey). The patch makes each named constant follow its property exactly like a constant written as `{"user": ..., "value": ...}`: in the shader at load, changed by a property document while the scene runs. A bound constant without a value of its own starts from the default its shader declares |
| `0009-json-comments.patch` | `Scene/WPJson.cpp`, `Scene/WPJson.hpp`, `Scene/Parse/wpscene/WPObjectSchema.hpp`, `Project/ProjectManifest.cpp`, `Project/ProjectProperties.cpp`, `Platform/Apple/SceneWallpaperBindings.mm` | Wallpaper Engine writes and reads `//` and `/* */` comments (and a comma before a closing bracket, which the engine already took). One material of a stock scene has a member commented out, and the load ended with "a layer has no shader". The patch strips comments in the lenient second pass, checks the nesting limit on the text the parser sees, and gives the three readers that used the strict parser directly (manifest, properties, scene traits) the same reading |
| `0010-fullscreen-layer-clip-space.patch` | `Scene/Parse/WPSceneParser.cpp` | The quad of a `"fullscreen": true` layer is given in clip space by Wallpaper Engine. The engine builds a card of the canvas size under a camera; a vertex shader that writes its position out as it comes (the sky of a stock scene) was handed canvas pixels, and the whole sky had the colour of its centre. A fullscreen layer whose vertex stage hands its position out untransformed now gets the card from -1 to 1. Which shader that is, is asked of the variant that is compiled: the translator's reflection of the program (`vertex_position`, and `read_uniforms` where the position's source is not proven). The first form of the patch looked for the word "Matrix" in the shader's text, where a switched-off branch or a comment answered wrongly (changed after the review) |
| `0011-ddy-direct3d-orientation.patch` | `Renderer/Shader/src/dialect/convert/call.rs`, `identity.rs`, `dialect/tests/vocabulary.rs` | The shader translator wrote `ddy(v)` as `dFdy(-(v))`, which keeps Direct3D's orientation on OpenGL and turns it round on Metal (measured: `ddy` of a value that grows downwards was negative). A normal built from `cross(ddy(p), ddx(p))` pointed into the surface, and the terrain of a stock scene was lit from behind. `ddy` is now `dFdy`; the translator's cache identity gains `-dg1`, so stored programs of earlier builds are not used |
| `0012-script-layer-sprite-frame-size.patch` | `Scene/Parse/WPSceneParser.cpp` | A layer that a script makes from a model without a size of its own (`createLayer` of a registered asset, `"autosize": true`) was sized by its texture; for a sprite sheet that is the sheet, not a frame, and the coins of a stock scene were drawn sixteen times too wide. The template is now sized by the first frame of a sprite sheet |
| `0013-handler-only-scripts.patch` | `Scripting/ScriptLibraryPrograms.hpp`, `Runtime/SceneSettingResolver.cpp`, `SceneSettingResolver.hpp`, `Scene/Parse/WPSceneParser.cpp` | A script that exports `applyUserProperties` and no `update`, on a constant of an effect pass or on a member of `general`, was never made (only a script that drives its setting each tick was), and a script on a scene setting had no `thisObject`. Two stock scenes tie a property to their picture this way (`thisObject.colormode = ...`, `thisObject.bloomstrength = ...`). The patch makes those programs, gives a script on a pass constant the pass's material as `thisObject` and a script on a scene setting the scene |
| `0014-scene-without-orthogonal-projection.patch` | `Scene/Parse/wpscene/WPScene.cpp`, `WPScene.h` | A scene file whose `general` names no `orthogonalprojection` at all was read as a canvas of 1920 by 1080 pixels. The scene files of Wallpaper Engine's first years are written that way and are 3D scenes: a camera a few units from models of a few units. Six of the 17 real scenes are such files; three of them loaded "completely" and were black or one flat colour (the whole model inside one pixel), the other three would have been. With the patch a missing member is read like `null`: a 3D scene seen through its `camera` block; so is a scene file without a `general` block at all (the defaults of the structure; changed after the review). A member that is neither null nor an object is still taken for a canvas, and the engine says so in an error line the host makes an issue of |
| `0015-objects-without-id.patch` | `Scene/Parse/WPSceneParser.cpp` | The plan of the object list skipped every image, model, particle and text entry that states no `id`. Two stock scenes are written by hand with objects of the form `{"model": "models/x.mdl"}`; they loaded as "nothing to draw". With the patch each such entry is given an id before the list is planned, above the highest id the file states, in the order of the list |
| `0016-mdl-version-4-and-skins.patch` | `Scene/Parse/WPMdlParser.cpp`, `WPMdlParser.hpp`, `Scene/Parse/wpscene/WPMiscObject.hpp`, `Scene/Parse/WPSceneParser.cpp` | Model files below version 13 were refused. Three stock scenes carry models of version 4, whose layout was read from the eight files of that version in the base installation (each parses to its last byte): the header's second word counts the material names each mesh begins with, the vertex layout is the header's, and nothing follows the last mesh. With the patch version 4 is read; a model object's `"skin": n` picks among the material names (one stock model has two); a version 4 file that goes on after its last mesh, and every version from 5 to 12, of which no file was seen, are refused by name |
| `0017-uniform-write-stays-in-its-member.patch` | `Scene/MetalRender/MetalRender.mm` | A uniform value was copied into the shader's uniform block at its full length. A stock scene's floor shader declares `uniform mat3 g_ModelMatrix;` (and never uses it); the engine has four columns for that name, and the fourth was written over the uniform declared next, the first column of the view projection: the floor with its mirror image was drawn as a sliver through the scene. With the patch the copy of a value that is no array stops at the member's size, which for a narrower matrix or vector is the part Direct3D and OpenGL hand such a uniform |
| `0018-objects-drawn-with-a-gap.patch` | `Scene/Parse/WPSceneParser.cpp`, `Scene/include/Scene/Scene.h`, `Scene/SceneWallpaper.cpp`, `Platform/Apple/DriftglassReport.h` | The parser leaves a part of an object out in several places (a mesh whose material cannot be loaded, a texture slot whose target or layer picture cannot be resolved, a puppet that cannot be used), logs a line and still counts the object as built. With the patch those places mark the object, the load report gains `objects_incomplete`, and the log names the object ("object <id> (<name>) is drawn without <n> part(s) of it"). A model none of whose meshes has a loadable material is not built instead of built and invisible |
| `0019-model-blended-meshes-last.patch` | `Scene/RenderCommon/SceneToRenderGraph.cpp` | The meshes of a model were drawn in the order of the model file. A draw that blends (translucent, additive) tests the depth and writes none, so a pane listed before the opaque meshes behind it was painted over by them: the glass of a stock car, the second of six meshes, was not on the picture. With the patch the meshes of a model object that do not blend are drawn first and the ones that blend after them, each group in file order, in the mirrored pass too. Every other node keeps the order of its submeshes. From the review of increment 5 |
| `0020-model-vertices-nowhere.patch` | `Scene/Parse/WPSceneParser.cpp` | A model object whose vertex positions are not finite numbers (NaN, infinite) counted as built and drew nothing. With the patch a model none of whose positions is finite is not built, and one that has some such vertices is drawn as far as it goes and marked as drawn with a gap (0018). From the review of increment 5, on damaged files of its own; no stock file has such a vertex |
| `0021-sprite-sheets-a-picture-at-a-time.patch` | `Interface/IImageParser.h`, `Runtime/RuntimeImageSource.hpp`, `Scene/Parse/WPTexImageParser.cpp`, `.hpp`, `Scene/MetalRender/MetalRender.mm` | The renderer read a sprite sheet whole and let the decoded pixels go only after every picture was a texture: a Workshop sheet of four 8192 x 8192 pictures (896 MB of textures, a 5 MB package) took the host over its client's limit of 1536 MB, and it was killed. With the patch a sheet is read a picture at a time (`ParseSlot`) and each picture's pixels are let go as soon as its texture holds them; a sheet of more than two pictures whose textures would take more than 256 MB (file at most 64 MB, no variant records) is streamed: the picture shown and the next are textures, the next is decoded on a worker thread from a copy of the file in memory (`MakeSlotDecoder`), the others are let go. Buffers of a megabyte or more are allocated on whole pages, so such a picture becomes a texture over its decoded bytes without a copy. The owner's sheet: 30 frames per second in 524 to 803 MB at 2560 x 1664 |
| `0022-picture-that-cannot-be-loaded.patch` | `Scene/Parse/WPTexImageParser.cpp`, `Scene/MetalRender/MetalRender.mm` | One picture a layer could not load made the renderer give the whole scene up. A Workshop item ships a `.tex` that holds JSON text (the texture's import settings, Wallpaper Engine's `.tex-json`, under the container's name). With the patch the reader names such a file for what it is, and the renderer binds a picture it cannot load as the transparent stand-in of the slot's type, says once "texture not loaded: <name> ...; the layer is drawn without it", and does not try it again every frame. That is what the mirage host draws there |
| `0023-fragment-sees-vertex-varyings.patch` | `Renderer/Shader/src/legalize/interface.rs`, `mod.rs`, `tests/interface.rs` | A fragment shader read `v_Bounds`, which only its vertex shader declares (a Workshop copy of `foliagesway`); Wallpaper Engine gives both stages one set of varyings. The translator refused it ("Unknown variable") and the layer was drawn with the fallback shader. With the patch such a varying is declared in the fragment stage as the vertex stage declares it |
| `0024-local-array-sized-by-initializer.patch` | `Renderer/Shader/src/dialect/convert/stmt.rs`, `legalize/tests/layout.rs` | A local array copied from a uniform array (`float a[] = u;`, as a Workshop audio-bars effect does) and `float w[] = {...}` are declared without a size; naga refused it ("a type that can't be stored in a local variable"). With the patch the local takes the size of its initializer |
| `0025-unmatched-constant-is-information.patch` | `Scene/Parse/WPSceneParser.cpp` | A material constant whose key names no uniform of its shader was an error line ("ShaderValue: <key> not found in glsl") when the material was loaded outside a scene parse (the layer a script makes); inside a parse it was already information. Now it is information everywhere, in the parse's words. Nothing drawn changes |
| `0026-map-sequence-bounds-two-numbers.patch` | `Scene/Parse/WPParticleParser.cpp` | The map-sequence initializers read `bounds` as three numbers and logged "ReadVec3: "bounds" has the wrong number of elements: "0 1"" for every such initializer (falling back to 0 and 1). With the patch it is two numbers; three are still taken, by their first two |
| `0027-create-layer-model-spellings.patch` | `Runtime/SceneRuntimeContext.cpp`, `.hpp`, `Scene/Parse/WPSceneParser.cpp` | `createLayer('models/<name>.json')` of a script that declares `__workshopId` asked the file system for the plain path first, which logged "not found "/assets/models/<name>.json"" on five of the owner's scenes before the item's own `models/workshop/<id>/<name>.json` was found and drawn. With the patch a spelling is asked for with `Contains`, which logs nothing, and a requested path that no spelling finds is named once per scene ("createLayer: model not found: ...") |
| `0028-rope-texture-measured-against-what-it-holds.patch` | `Interface/IParticleRawGener.h`, `Scene/Parse/WPSceneParser.cpp`, `Scene/Particle/ParticleSystem.cpp`, `include/Particle/ParticleSystem.h`, `WPParticleRawGener.cpp` | A rope with `uvsmoothing` fed at a rate above the frame rate was measured against frame rate x lifetime whenever it held fewer than rate x lifetime particles, so its texture coordinate left 0...1 and the later pieces took the clamped end of the texture (a lightning bolt along a blade drawn as a short streak). With the patch the frame-rate bound applies only to a rope whose first emitter gives one particle a frame (emitter flag 2) |
| `0029-sheet-pictures-every-draw-asks-for.patch` | `Scene/MetalRender/MetalRender.mm` | Patch 0021 kept the two pictures of a streamed sheet that the last draw asked for and let the others go, so two draws of one sheet at different pictures (two layers, or a script that sets or pauses a layer's animation) decoded both again on every frame (a review measured 92 % of a core at 6144 x 6144; the test here 82 to 87 % before the patch). With the patch the renderer counts its frames and a picture is let go once no draw has asked for it in the current or the previous frame |
| `0030-sheet-decoding-without-copies-or-cached-buffers.patch` | `Scene/Parse/WPTexImageParser.cpp` | The decoder of a streamed sheet (0021) copied the whole file it holds in memory for every picture it decoded, and once more to look for variant records; and the TEX reader took its large buffers from malloc, whose cache of large blocks kept a let-go picture in the footprint until a block of that size was asked for again (with 0029 alone a sheet of 8192 x 8192 pictures held a third picture's 256 MB for a second at a time). With the patch each decode reads the held bytes through a read stream of its own (`SharedBytesStream`), and a buffer of a megabyte or more is an anonymous mapping, unmapped when let go; nothing decoded changes |

Why 0003 is a patch and not log parsing: the decisions a host has to take (did the load fail, was
anything built, which properties wait for a load) would otherwise hang on the wording of log lines
of a project that changes daily. With the patch the log supplies only the words of an issue; no
decision reads it.

Patches 0001 to 0004 add; none of them changes what the unpatched engine draws. 0005 changes
when a script is switched off and 0006 where the script runtime's memory comes from; neither
changes what a scene draws whose scripts keep the engine's limits. **0007 to 0017 and 0019 change what
is drawn, on purpose**: each makes the engine read or draw a part of the format the way
Wallpaper Engine does, and each has a test with a fixture of ours that fails on the engine
without it (`Tests/SceneHostWMTests/IncrementFiveTests.swift` and `ModelSceneTests.swift`;
`NOTES.md`, sections 11 to 13). 0018 and 0020 change no picture of a scene that is whole, only
what the load report says. Of patch set 4, **0021 to 0024 change what is drawn** (a sheet that
was killed now plays; a scene with a picture it cannot load is drawn without it instead of not
at all; two kinds of shader compile instead of the fallback shader), each with a test of
`Tests/SceneHostWMTests/IncrementTenTests.swift` that fails on the host of patch set 3; 0025
to 0027 change only what the log and the load report say. The
synthetic comparisons of before (the pixels of `dg-synthetic` and the other shared fixtures)
are unchanged. `git apply --check` of each patch, in order, is part of the build script.

## Fixtures

`Tests/SceneHostWMTests/Fixtures`: written for the Driftglass tests, see the README there. The
shaders, models, materials, particle systems, scripts and the generated test-pattern clip are
our own. Nothing comes from Wallpaper Engine. The model scenes of `ModelSceneTests.swift` are
not checked in at all: each test writes its scene, its shaders and its model files (squares
of two triangles, one mesh or two, in the MDL version it asks for) into its scratch directory. The tests that walk the real content
(`RealLibraryTests.swift`) read `content/real/library` where it lies (git-ignored) and copy
nothing of it.

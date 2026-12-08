# WallpaperMachine engine core: build without Xcode, audit, first pictures, host plan

> **Since 2026-11-28 (increment 5, the first real content): twenty patches, and the host
> reports `a27c032+driftglass.3`.** Patches 0007 to 0013 make the engine read what the stock
> scenes of Wallpaper Engine needed: a project without a type, `usershadervalues`, comments in
> JSON, the quad of a fullscreen layer in clip space, `ddy` as Direct3D has it, the size of a
> layer a script makes from a sprite sheet, and scripts of handlers only. Patches 0014 to 0018
> are the scenes of 3D models: a scene file that names no orthogonal projection, objects
> without an id, MDL version 4 with its skins, a uniform declared narrower than its value, and
> a load report that names an object drawn with a gap. Patches 0019 and 0020 came out of the
> review of that work: the meshes of a model that blend are drawn after its other meshes (the
> glass of a stock car), and a model whose vertices are not numbers is not built; the review
> also changed 0007, 0010 and 0014 (12.4 below). All 17 real scenes draw. What each
> patch does and what was found: section 12 below, `Packages/SceneHostWM/PROVENANCE.md` and
> `Packages/SceneHostWM/NOTES.md`, sections 11 to 13. Upstream's head of that day (`efd8723`)
> was read for every one of these matters; none is solved there.
>
> **What came after this report (same day).** The host planned in section 9 exists:
> `Packages/SceneHostWM` (`driftglass-scenehost-wm`, 69 tests). The engine build now belongs to
> that package: `Packages/SceneHostWM/engine/build-engine.sh` builds `vendor/_build/WallpaperMachine/dist`
> from the pinned commit with **six** tracked patches at that time (`engine/patches`; reasons in the
> package's `PROVENANCE.md`), and the host reported `a27c032+driftglass.2`. The build scripts and the
> two-patch `dist` described in sections 5 and 7 below are the audit's own and are superseded; the
> probe `wm-probe` of section 6 was linked against the earlier `dist` and was not rebuilt. Patches
> 0003 to 0006 answer gaps this report names: a real load report and the scene clock for the host,
> a switch for Metal's pipeline archive, script calls that overrun inside built-in functions
> (three strikes switch the script off), and script-heap blocks that are returned to the system.
> One difference that matters for the agent: on this engine one texture that cannot be loaded
> fails the whole load, where the mirage host plays such a scene; the agent falls back between
> the engines ("Increment 4 contract" in `docs/02-architecture.md`).

Date: 2026-11-18. Machine: Apple M3, 8 GB, macOS 26.5.2, Command Line Tools only (Apple clang 17.0.0,
SDK 26.2), cmake 3.30.5, ninja 1.12.1. No Xcode, no `xcodebuild`, no offline Metal compiler.

Subject: the scene engine of https://github.com/MMFoundation/WallpaperMachine at commit
`a27c032953dca2909b270d760d98bc6ba71ae4bd` (GPL-3.0-only), the candidate named in
`docs/engines/landscape.md` section 7.1. Only the engine subset was built and run: `Renderer/Engine`
(target `wescene-renderer`), `Renderer/Media`, `Renderer/Sound`, `Renderer/Surface`, the Rust crate
`Renderer/Shader` (`wm-shader`) and the vendored libraries they need. The application, its Rust "core" and
"bridge" crates, the updater, telemetry, Steam and system-wallpaper code were neither built nor run.

Words used: **ran** means I executed it on this Mac today; **read** means I read the source at the
pinned commit; **not verified** means neither. Line numbers are those of the pinned commit (for
`MetalRender.mm`, before our patch).

Paths below are relative to the project root. `$B` is `vendor/_build/WallpaperMachine`, `$C` is
`vendor/_checkouts/WallpaperMachine`.

## 1. Result in brief

| Question | Answer |
|---|---|
| Does the engine core build here without Xcode? | **Yes, at the first attempt, without changing a source file.** Shader crate 35 s, engine 70 s (232 build steps), at `-j 2` and `-j 3`. No compiler error, 13 warnings |
| What had to be installed | Homebrew `rustup` 1.29.3, `quickjs-ng` 0.18.0, `nlohmann-json` 3.12.0, and Rust 1.99.1 (minimal profile) under `vendor/_build/toolchains` (475 MB). `argparse` was **not** needed: an empty CMake package file stands in for it |
| Does it draw? | Yes. Offscreen, no window, through the C interface `owe_*` only. The shared synthetic item gives the same pixels as mirage and the linux-wallpaperengine port: backdrop (128, 36, ~128) and blended tile (159, 159, ~64) two seconds after the first frame |
| IOSurface output | **Proven with a patch of 104 changed lines in one file plus one new header** (`$B/patches/0001-iosurface-output.patch`). The final composition goes into IOSurfaces the host creates, at an explicit size; pixels were read back from the surface memory |
| Footprint and frame time, synthetic scene at 2560x1664, 30 fps | Physical footprint 96 MB steady (peak 136 MB during load), CPU 0.8 ms per frame (2.5 % of one core), GPU 0.6 to 0.7 ms per frame. At an asked rate of 1000 fps the engine completed 996 frames per second |
| Safety of the built subset | No network, process or Steam code. Writes go to the cache and storage directories the caller names, **plus the temporary directory** (video cache, see 3.2) and one scratch directory Metal itself leaves in the user cache when a pipeline archive is written (3.3). Scripts cannot reach files, network or processes |
| Gaps found by running | A `project.json` without `general.properties` is refused (patched, 9 lines); several load failures are reported only in the log, never through the failure calls; a scene in which no object could be built still counts as drawing; default scaling is "fit", not "fill"; script `console.log` is discarded |
| Host for protocol v1 | Feasible. 5 to 6 working days on top of `SceneHostRuntime` with a small extension for engines that pace themselves, or 7 to 8 days as a stand-alone Objective-C++ host (section 9) |
| Recommendation | Keep it as the primary candidate and write the host. Nothing found here speaks against it; what remains unknown needs the owner's real scenes (section 10) |

## 2. What was done, in order

1. Read `docs/02-architecture.md`, `docs/PROJECT_LOG.md`, the WallpaperMachine parts of
   `docs/engines/landscape.md`, `Packages/SceneHostKit/README.md`, the fixture README, and the result
   sections of `docs/engines/mirage.md` and `docs/engines/linux-wallpaperengine.md`.
2. Cloned the pinned commit (shallow, 29 MB pack, 104 MB with the working tree) and read `LICENSE` and
   `LICENSING.md`.
3. Audited the subset before anything was compiled (section 3). The pattern searches are kept as
   `$B/audit/grep-audit.sh` and its output `$B/audit/grep-audit.txt`.
4. Installed the toolchain (section 4), built the shader crate and the engine through
   `tools/with-build-lock.sh` (section 5).
5. Wrote a small host, `$B/probe/wm-probe.mm` (about 600 lines of Objective-C++ of our own), that
   calls only `owe_*` functions, and ran the capability probe and offscreen renders on 31 synthetic items
   (section 6).
6. Patched the present path for IOSurface output and proved it (section 7).
7. Measured (section 8), cleaned up (section 11).

## 3. Audit of the built subset

Coverage: every file under `Renderer/Engine/src` (349 files), `Renderer/Media`, `Renderer/Sound`,
`Renderer/Surface`, `Renderer/Shader/src` by pattern search (network, process, dynamic loading, Steam,
system wallpaper store, private API, keychain, defaults, environment, well-known directories, file
writes), with every hit read in context. Read in full: the build files, `SceneWallpaperBindings.h`, the
native function table of the script engine, `SceneScriptStorage.cpp`, `WPVideoCache.cpp`, `PhysicalFs.h`,
the present path of `MetalRender.mm`. The vendored FreeType, HarfBuzz, msdfgen, stb and miniaudio were
searched for process, socket and loader calls only.

### 3.1 Findings

| Topic | Finding | File and line |
|---|---|---|
| Network | **None.** The only hits of the search are a `connect` method of a value class and of the render graph | `Engine/src/Runtime/DynamicValue.hpp:91`, `Engine/src/Scene/RenderGraph/RenderGraph.cpp:232` |
| Process spawning | **None** in the engine. One hit is a unit test of the shader crate that re-runs its own test binary; it is not part of the library | `Shader/src/ffi/tests.rs:79` |
| Dynamic loading | None in the engine's own sources. The vendored miniaudio opens three system frameworks by fixed absolute path (`CoreFoundation`, `CoreAudio`, `AudioUnit` or `AudioToolbox`) when an audio context is created. These are the only two loader imports of the linked program (`_dlopen`, `_dlsym`, from `libwpAudio.a`) | `ThirdParty/miniaudio/miniaudio.h:34951-34988` |
| Steam files, system wallpaper store, private API, keychain, user defaults | **None** | search output, section "steam, wallpaper store, private API" |
| Display queries | Read-only: `NSScreen.screens` for the dynamic range of the display whose id the host passed (never with id 0), `CGDisplayCopyDisplayMode` for its refresh rate, an observer for screen-parameter changes | `Engine/src/Scene/MetalRender/MetalDisplayOutput.mm:36-56`, `:91` |
| Audio | Output only (`ma_device_type_playback`). No capture, no microphone, no tap: audio response data must be pushed in by the host (`owe_audio_submit_frames`) | `Engine/src/Audio/miniaudio-wrapper.hpp:212`, `:119`; `SceneWallpaperBindings.h:270-273` |
| Environment | Reads 20 `WALLPAPER_MACHINE_*` tuning switches and `TMPDIR`. None selects a path except `TMPDIR` | for example `Engine/src/Scene/MetalRender/MetalRender.mm:1404`, `Engine/src/Video/NativeVideoBackend.cpp:57`, `Media/ByteSource.cpp:206` |
| Rust library symbols | The linked program imported `socket`, `connect`, `fork`, `execvp` and similar when the Rust library was linked with `-force_load`, as the project's CMake does (`Engine/CMakeLists.txt:80`): that pulls in all of Rust's standard library. No code of the crate calls them (only `std::process::abort` is referenced). Linked normally with `-dead_strip`, the program imports none of them (ran: `nm -u`; the kept probe is linked that way) | `$B/build-probe.sh` |

### 3.2 Where the engine writes

| Write | Where | File and line |
|---|---|---|
| Translated shader programs | `<cache_path>/<scene folder name>/programs01/` | `Engine/src/Scene/Parse/WPShaderParser.cpp:192`, `:317-322`, `:529`; mount at `Engine/src/Scene/SceneProjectLoading.cpp:80-82` |
| Metal pipeline archive | `<cache_path>/pipelines-<GPU>-<hash>.metallib-archive`, staged in `NSTemporaryDirectory()` as `owe-pipelines-<pid>-<n>.metallib-archive` and moved | `Engine/src/Scene/MetalRender/MetalRender.mm:1095-1114`, `:1285-1330` |
| Script `localStorage` | `<storage directory>/global.json` and `screen-<key>.json`; memory only when the host passes NULL. File names are fixed; a script supplies JSON keys, never a path | `Engine/src/Runtime/SceneScriptStorage.cpp:56-58`, `:156-170` |
| **Video cache** | A clip that lies inside a `scene.pkg` is copied to `<temporary directory>/wallpaper-machine-video-<sha1><ext>` and **never removed**. Not under `cache_path` | `Engine/src/Scene/Parse/WPVideoCache.cpp:87-89`, caller `Engine/src/Scene/Parse/WPTexImageParser.cpp:1250` |
| Video payload spill | A video held in a TEX container larger than 8 MiB is written to an already unlinked file in `$TMPDIR` | `Media/ByteSource.cpp:203-216`, caller `Engine/src/Video/NativeVideoBackend.cpp:362-372` |
| Render graph dump | A function that writes a Graphviz file to a path given by its caller. Nothing in the library calls it | `Engine/src/Scene/RenderGraph/DependencyGraph.cpp:122`, `include/RenderGraph/RenderGraph.hpp:79` |
| Log | Standard error, or the host's callback | `Engine/src/Utils/Logging.cpp:80` |

The file space a scene sees is a set of mounts: the item folder and its `scene.pkg` as `/assets`, the
shared assets folder as `/assets`, the cache as `/cache`. A path with `..`, an empty segment or a NUL
names nothing (`Engine/src/Fs/include/Fs/PhysicalFs.h:66-80`). A symbolic link inside an item folder is
followed like any file; with no network in the process, nothing read that way can leave it.

**Consequence for a host:** set `TMPDIR` to a directory of its own (below `cacheDir`) before the first
load, and empty it on unload, otherwise packaged videos accumulate in the user's temporary directory.
In all runs here `TMPDIR` pointed into `$B/run/tmp`; it stayed empty (the one video fixture holds its
clip in a TEX container of 6 KB, so neither path was exercised: **not verified**).

### 3.3 A side effect of Metal that the engine triggers

Found by running, not by reading. When the engine writes its pipeline archive
(`MTLBinaryArchive serializeToURL:`), Metal creates a scratch directory
`<DARWIN_USER_CACHE_DIR>/com.apple.gpuarchiver/gpuarchiver-<6 hex digits>` (about 0.4 MB) and leaves it
there. Reproduced in a controlled series: the first run of 4 s with a fresh cache directory left one
such directory and wrote the archive; later runs with the archive in place left none; runs without a
cache directory left none. My runs left eight; I identified them by the entry-point names of the shader
library inside (`main_`, `__main__1`: the names naga generates) and their creation times, and removed
exactly those eight by name. Four older directories with other entry-point names (`vmain`, `fmain`,
dated 00:34 to 00:44) are not mine and were left alone.

In about 14 runs the archive write failed with `Failed to generate machO ... expecting 'fragment' stage
in pipeline no. '4'` (logged at `MetalRender.mm:1295`); those attempts cleaned up after themselves. The
scene drew normally each time.

**Consequence for a host:** either pass no cache directory (no shader cache, no archive, no residue; the
synthetic scene then loads in 15 to 60 ms instead of 10 to 30 ms), or pass one and accept the residue.
`$B/with-metal-residue-check.sh` shows how the residue can be recognised and removed after a run.

### 3.4 Build-time downloads

| Item | Finding |
|---|---|
| CMake | `FetchContent` of googletest appears only in `Engine/tests/CMakeLists.txt:4-14` (with `BUILD_TESTS=ON`) and in the stand-alone build of `Media/CMakeLists.txt:56-68`. With `BUILD_TESTS=OFF` nothing is fetched. No `ExternalProject`, no `file(DOWNLOAD)`, no `execute_process` in the files used |
| Cargo | `naga` 29.0.3 is vendored (`ThirdParty/naga`, one documented patch). Its dependencies are not: 28 crates came from crates.io (1.9 MB compressed), pinned by checksum in `Renderer/Cargo.lock` and built with `--locked` |
| Code that ran inside the build | Build scripts of `libm`, `num-traits`, `proc-macro2`, `quote`, `thiserror`, `zerocopy` and the vendored `naga`; procedural macros `thiserror-impl` and `zerocopy-derive`. They ran unsandboxed, as in any Cargo build. I did not read them; they are the published crates the lock file names |

### 3.5 SceneScript: what a wallpaper's script can reach

The script engine is quickjs-ng (`JS_NewRuntime`, `JS_NewContext`, `Engine/src/Scripting/ScriptEngine.cpp:1311-1316`).
No module loader is installed and the `std` and `os` modules of quickjs are never initialised (no
`js_std_*`, `js_init_module_*` or `JS_SetModuleLoaderFunc` reference in the engine: ran `nm -u` on the
library), so `import` of anything fails and the language's own built-ins are all a script has besides
the engine's library. Limits: 50 ms per call, 250 ms for creation, 64 MiB of memory, 2 MiB of stack; a
script interrupted three times in a row is switched off (`Engine/src/Scripting/ScriptEngine.hpp:45-56`).
**Ran:** the fixture `dg-loop` (an endless loop from its thirteenth call) logged `interrupted after 50
ms` three times, then `script tile was interrupted on 3 consecutive calls and is switched off`, and the
scene kept drawing at 29 frames per second.

The script library is written in JavaScript by the project (`ScriptLibraryCore.hpp`,
`ScriptLibraryScene.hpp`, `ScriptLibraryPrograms.hpp`) and reaches the engine through one table of 105
native functions (`ScriptEngine.cpp:1076-1096`, dispatch at `:1848-2534`). I read every case of the
dispatch. By group:

| Natives | What they touch | Files, network, processes? |
|---|---|---|
| `error`, `waiting` | Error log, timer bookkeeping | No |
| `resolve`, `hasNode`, `layerCount`, `layerNameAt`, `layerIndex`, `sortLayer`, `layerById`, `authoredName`, `requestConfig`, `initialConfig`, `parent`, `setParent`, `renameLayer`, `destroyLayer`, `isCamera`, `layerFlag`, `setLayerFlag`, `sortOrder`, `setSortOrder` | Scene graph in memory | No |
| `visible`, `origin`, `scale`, `rotation`, `size`, `color`, `alpha`, `parallax`, `matrix`, `rotateObjectSpace` and their setters, `attachmentIndex`, `attachmentMatrix`, `attachmentTexture` | Node state in memory | No |
| `text`, `setText`, `setAlignment`, `textStyle`, `setTextStyle`, `createText` | Text layers. A font name is one of eight system font keys (resolved through CoreText, read-only) or a file **of the mounted file space** | Reads a font file below the item, the assets folder or the cache only (`Scene/Parse/WPSceneParser.cpp:4994-5021`) |
| `createFromTemplate` | Creates a layer from a model file of the mounted file space | Reads below the mounts only (`Runtime/SceneRuntimeContext.cpp:3198`) |
| `hasSound`, `soundPlay`, `soundPause`, `soundStop`, `soundPlaying`, `soundVolume`, `soundSetVolume`, `soundMuted`, `soundSetMuted`, `soundMember`, `setSoundMember` | Sound layers the scene already declares | No new file can be named |
| `puppet`, `puppetName`, `puppetCreate`, `bone`, `timeline`, `sheet`, `sheetInfo` | Animation state | No |
| `video` | Play, pause, seek of a video texture the scene already has | No |
| `effectVisible`, `setEffectVisible`, `effectExists`, `effectCount`, `effectAt`, `effectByName`, `effectName`, `effectMaterialCount`, `effectMaterialByName`, `materialConstant`, `setMaterialConstant`, `setMaterialProperty`, `executeMaterialFunction` | Material values in memory | No |
| `light`, `setLight`, `sceneGeneral`, `setSceneGeneral`, `cameraTransforms`, `setCameraTransforms`, `hasParticles`, `particle`, `particleInstance`, `setParticleInstance`, `modelDataCreate`, `modelDataUpdate`, `modelDataDestroy`, `modelDataLayer` | Scene state and generated geometry in memory | No |
| `audioMark`, `audioGeneration`, `audio` | The spectrum the host pushed in | No |
| `cursorTarget`, `setCursorTarget`, `cursorData` | Pointer state the host pushed in | No |
| `storage` | `localStorage`: `get`, `set`, `delete`, `clear` on the two JSON files of section 3.2; 100,000 bytes per location | Writes those two files only |
| `shortcutValue`, `requestShortcut` | `engine.openUserShortcut(name)`: queues the name and value of a user property for the host. "The engine neither interprets the value nor acts on it" (`SceneWallpaperBindings.h:165-177`) | No. **A host must not act on it**; the probe only prints it |
| `timeOfDay` | The local time of day | No |

Conclusion: a script can change what the scene draws and plays, read the pointer and the spectrum the
host supplies, keep up to 200 KB of JSON in the storage directory, and ask the host for a "user
shortcut". It has no call that opens a file by host path, a socket or a process. `console.log` and its
relatives are empty functions (`ScriptLibraryCore.hpp:301-305`), so script console output cannot be
reported.

### 3.6 Provenance note (unchanged from the landscape audit)

`LICENSING.md` states that the project began from a GPL-2.0-only renderer and was rewritten under a
clean-room protocol by 2026-10-22; the tree documents behaviour by addresses inside the Windows program
(for example `SceneWallpaperBindings.h:99-100`). For a private tool that is never distributed this is
their conduct, not ours. Nothing of it is copied into our packages.

## 4. Toolchain: what was installed and where

| What | Command | Where | Size |
|---|---|---|---|
| Homebrew bottles | `HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 brew install --force-bottle rustup quickjs-ng nlohmann-json` | `/opt/homebrew/Cellar/rustup/1.29.3` (keg-only, not linked), `.../quickjs-ng/0.18.0`, `.../nlohmann-json/3.12.0` | 11.8 MB, 1.0 MB, 1.4 MB |
| Rust 1.99.1, minimal profile, host target only | `RUSTUP_HOME=$T/rustup CARGO_HOME=$T/cargo /opt/homebrew/opt/rustup/bin/rustup toolchain install 1.99.1 --profile minimal --no-self-update` with `T=vendor/_build/toolchains` (23 s) | `vendor/_build/toolchains/rustup` | 445 MB |
| Crates from the registry | fetched by the build | `vendor/_build/toolchains/cargo/registry` | 31 MB (1.9 MB of `.crate` files, 14.9 MB index cache, 14.4 MB unpacked sources) |

Notes:

- `brew install` reported "The post-install step did not complete successfully" for `rustup`. That
  step only makes convenience links in `/opt/homebrew/bin` and the completion folders (read: the
  formula). The links were not made and are not needed; I did not retry it.
- Nothing was written to `~/.rustup`, `~/.cargo` or any shell profile (checked after each step).
- `argparse` was not installed. `Engine/Dependencies/CMakeLists.txt:7` says
  `find_package(argparse CONFIG REQUIRED)`, but no source file of the engine includes it. The empty
  package file `$B/cmake-stubs/argparse/argparseConfig.cmake`, passed as `-Dargparse_DIR=`, satisfies it.
- The component `rust-src` named in `Renderer/rust-toolchain.toml` was not installed: the build does not
  need it. To keep rustup from installing it on its own, every Rust command uses the toolchain's own
  `cargo` and `rustc` (first in `PATH`, see `$B/env.sh`), not rustup's proxies.
- `xz`, which `rustup` depends on, was already installed.

## 5. Build

Every step ran through `tools/with-build-lock.sh`. All scripts are in `$B`.

| Step | Command (inside the script) | Wall time | Result |
|---|---|---|---|
| Shader crate | `build-shader.sh`: in `$C/Renderer`, `cargo build -p wm-shader --features ffi --release --locked -j 2` with `CARGO_TARGET_DIR=$B/cargo-target` | 35 s (95 s waiting for the lock before it) | `libwm_shader.a`, 26 MB, 13 exported `rs_shader_*` functions (ran `nm`), as the header declares |
| Configure | `configure-engine.sh`: `cmake -S $C/Renderer/Engine -B $B/engine-build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ -DCMAKE_OBJCXX_COMPILER=/usr/bin/clang++ -DCMAKE_PREFIX_PATH=/opt/homebrew -Dargparse_DIR=$B/cmake-stubs/argparse -DBUILD_TESTS=OFF -DRUST_SHADER_FFI=ON -DRUST_SHADER_STATICLIB=$B/dist/lib/libwm_shader.a` | 2.8 s | Succeeded at the first run. Every framework was found in the Command Line Tools SDK, MetalFX included |
| Third-party | `build-engine.sh freetype harfbuzz msdfgen stb_vorbis` (`cmake --build ... -j 3`) | 17.0 s | ok |
| Small libraries | `build-engine.sh wmMedia wmSound wmMediaApple wmSurface wpUtils wpAudio wpLooper wpTimer wpRGraph` | 6.8 s | ok |
| Scene libraries | `build-engine.sh wpScene wpParticle wpRenderCommon` | 6.5 s | ok |
| Metal renderer | `build-engine.sh wpMetalRender` | 7.5 s | ok (`MetalRender.mm`, 475 KB, compiles in 6.2 s) |
| Engine | `build-engine.sh wescene-renderer` | 31.9 s | `libwescene-renderer.a`, 10.4 MB, 81 exported `owe_*` functions |
| After the patches | `build-engine.sh wpMetalRender wescene-renderer` | 6.6 s | ok |
| Probe | `build-probe.sh $B/probe/wm-probe -DDG_IOSURFACE_OUTPUT` | 1.4 s | 11.8 MB executable |

Totals: 70 s wall and 156 s of processor time for the engine, largest compiler process 786 MB resident;
35 s wall and 40 s of processor time for the crate, largest process 473 MB. The lock was held for at most
35 s at a time.

Errors and warnings:

| What | Resolution |
|---|---|
| No build error at all | - |
| `warning: stripping debug info with rust-objcopy failed ... Library not loaded: @rpath/libLLVM.dylib` | The minimal Rust profile ships `rust-objcopy` without the LLVM library it needs. The archive is complete, only unstripped (26 MB). Left as it is; the component `llvm-tools` would fix it |
| 59 warnings from the build script of the vendored `naga` (a macro pattern that a future compiler will reject) | None needed today; it will matter when the pinned Rust version is raised |
| 13 clang warnings (a class declared as `struct` in one place and `class` in another) | None needed |
| Apple's `nm` cannot read the object of Rust's standard library inside `libwm_shader.a` (`Unknown attribute kind (102) (Producer: 'LLVM23.1.1-rust-1.99.1-stable' Reader: 'LLVM APPLE_1_1700.6.3.2_0')`) | Only a limit of the inspection tool. The linker accepts the archive |
| First probe run: `owe_scene_wallpaper_set_storage` before `owe_scene_wallpaper_init` fails with "failed to enqueue object property message" | Call it after `init` (the header's comment "kept for the load that follows" is true only then) |

The link line a host needs is in `$B/build-probe.sh`: the 19 static libraries of `dist/lib`, Homebrew's
`libqjs`, `liblz4`, `libpng`, `libbrotlidec`, `libbrotlicommon` (dynamic: the host depends on those
Homebrew libraries at run time), `libz`, `libbz2`, and 17 system frameworks. It uses `-dead_strip`
and no `-force_load` (section 3.1). **Since increment 8 those five are static archives** of
`tools/static-libs.sh` and the host loads nothing of Homebrew (section 14).

## 6. What was run without real content

There is no Wallpaper Engine content on this Mac. The inputs were the 14 fixtures of
`Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures` with the assets folder of the mirage
evaluation (two files of ours), and 17 items of `vendor/_build/wallpaperengine-mac-renderer/synthetic`
with its `assets-synthetic` (12 stub files of ours). Two more fixtures were written for this engine
(`$B/fixtures/wm-parallax0`, `wm-storage`). Raw results: `$B/results/`.

### 6.1 The probe

```
wm-probe capability <project.json> <assets|-> [--cache DIR] [--overrides JSON]
wm-probe render <project.json> <assets|-> --size WxH [--fps N] [--seconds S] [--cache DIR]
         [--storage DIR] [--overrides JSON] [--resolution canvas|display] [--scaling 0..4]
         [--sample T:x,y;x,y]... [--ppm T:file] [--set T:JSON] [--preview T:JSON]
         [--pointer T:x,y] [--pause T] [--resume T] [--set-fps T:N] [--iosurface] [--counters]
```

It creates a `CAMetalLayer` that belongs to no window and no layer tree, calls
`owe_scene_wallpaper_new`, `_init`, `_set_storage`, `_init_metal(layer, W, H, 0, 0, 1.0)`,
`_apply_config(project.json, assets, cache, fps, false, 0, true, false, overrides)`, waits for the
first-frame callback, and prints one JSON object per line. It creates no `NSApplication`. **Ran:**
while it rendered at 2560x1664 the window server listed no window for its process (the colleague's
`winlist` tool) and LaunchServices did not know the process.

Without the output patch the pixels come from the engine's own "poster" mechanism: a notification
`WallpaperMachine.requestDesktopPoster` aimed at the layer is answered with
`WallpaperMachine.desktopPosterReady` carrying the composed picture as BGRA bytes
(`SceneWallpaperBindings.mm:174-175`, `:270-335`). With the patch they come from the IOSurface.

### 6.2 Capability probe (parse only, no GPU)

`owe_scene_capability_probe` ran on all 31 items in 0 to 46 ms each with a peak footprint of 2 to 5 MB.
It translates the item's shaders (2 programs in 2.7 ms) and returns
`{"read_error","failure_stage","failure_reason","missing_files":[{"layer","object_id","path"}]}`.

| Item | Answer |
|---|---|
| `dg-synthetic` and the other complete items | No refusal. With the mirage assets folder it lists four stock bloom materials as missing (`materials/util/downsample_quarter_bloom.json`, `downsample_eighth_blur_v.json`, `blur_h_bloom.json`, `combine_ldr.json`), with the other folder only `combine_ldr.json`: the engine prepares bloom for every scene |
| `dg-partial` | `missing_files`: `models/does_not_exist.json` for object 30 "missing model" |
| `dg-missing` | Three missing files with their object ids: `models/util/solidlayer.json` (1), `particles/presets/rain.json` (2), `materials/fonts/basefont.json` (3) |
| `not-a-scene` | `read_error`: "the project is not a scene" |
| The 11 items whose `project.json` has no `general` object (unpatched engine) | `read_error`: "the project properties cannot be read: project has no general object: <path>" |
| `dg-badshader`, `dg-notmaterial`, `dg-badimage` | **Nothing reported**: no refusal, no missing file. The broken shader, the invalid material and the non-string `image` show up only as log lines during a load |

### 6.3 Offscreen render, 1280x720, 30 fps: pixels against the two other engines

Sample points as in the other two documents: backdrop (640, 100) and tile (320, 540). Expected at
t = 2 s: (128, 36, 128) and (159, 159, 64) (`docs/engines/mirage.md` section 5,
`docs/engines/linux-wallpaperengine.md` section 6). The blue channel is the scene clock
(`fract(time / 4)`, one step per 15.7 ms). This engine has no call that sets the clock, so the sample
is taken two seconds of wall time after the first-frame callback and lands within two steps of 128.

| Item | This engine (ran) | mirage | linux-wallpaperengine port |
|---|---|---|---|
| `dg-synthetic`, backdrop at t = 2 s | (128, 36, 125 to 129) across the runs | (128, 36, 128) | (128, 36, 128) |
| `dg-synthetic`, tile at t = 2 s (scripted alpha 0.5) | (159, 159, 63 to 65) | (159, 159, 64) | tile invisible: its script is not run and zeroes the alpha |
| Same at t = 1 s | (128, 36, 63), (159, 159, 32) | - | constant alpha 0.5 gives (159, 159, 32) |
| First frame | blue 0 to 2 | - | blue 2 at frame 1 |
| Corner (10, 10) | (2, 4, b): row 0 is the top row | same convention | same |
| `dg-packed` (`project.json` + `scene.pkg`) | Same pixels as the loose item | same | same |
| `dg-corners` | (160, 90) = (255, 0, 0), (1120, 630) = (0, 0, 255) | as its tests expect | - |
| Tile colour property `tilecolor = "0 0 1"` at load, t = 3 s | (32, 96, 223) | (32, 96, 223) | - |
| `dg-repair`: float `%` in a shader | **Real float modulo**: the value follows `(g_Time * 4) % 2` as a sawtooth with a period of 0.5 s (14 samples) | integer modulo (its repair casts to `int`) | real float modulo |
| The nine `v-*` variants of the port's evaluation | All draw the expected tile. `v-showalpha` shows (128, 128, 128): the object alpha, plain or scripted, arrives in `g_UserAlpha`, in `g_Alpha` and in `g_Color4.a` | alpha in `g_Color4.a` | alpha in `g_UserAlpha` only |

So on the shared item the three engines agree, and this engine agrees with mirage on the scripted
alpha and with the port on float modulo.

### 6.4 Refusals, partial scenes and what the engine says

| Item | What happened (ran) | What the host learns |
|---|---|---|
| `project.json` without `general` or `general.properties` (11 of the 31 items) | **Not loaded.** Log: `scene not loaded, the project properties cannot be read: project has no general object: <path>` (`Project/ProjectProperties.cpp:169-171`, `Scene/SceneWallpaper.cpp:2375`) | Nothing through the interface: `owe_scene_wallpaper_backend_failure` stays `NONE`, backend -1, no first-frame callback, no failure callback. The probe waited until its own timeout. Only the capability probe's `read_error` and the log line say why |
| The same 11 items with `patches/0002` | Load and draw | - |
| `not-a-scene` (type `video`) | Not loaded. Log: `scene not loaded, the project is not a scene (video)` (`SceneWallpaper.cpp:2417`) | As above: silent in the interface |
| `dg-missing` (every object needs absent stock files) | **Counts as a success**: first frame reported, 79 frames of the clear colour (51, 102, 153) | Log lines `object N (name) could not be built` (`Scene/Parse/WPSceneParser.cpp:7757`) and the probe's `missing_files` |
| `dg-empty` (no objects) | Success: the clear colour (13, 13, 20) | Nothing |
| `dg-partial` | Draws the two good objects with the expected pixels | Log line for object 30, `missing_files` in the probe |
| `dg-badshader` | Draws; the tile with the broken shader is drawn as an opaque (128, 0, 0) rectangle | Log only: `the shader 'dg_tile' could not be translated to Metal (error: unbalanced delimiters ...); it is drawn with the fallback shader` (`WPSceneParser.cpp:195`) |
| `dg-notmaterial` | Draws the backdrop, not the tile | Log only: `material has no passes`, `object 20 (tile) could not be built` |
| `dg-badimage` (`"image": 123`) | Draws the backdrop, not the tile | **No log line at all** |
| `dg-loop` | Draws; the script is switched off after three interruptions (section 3.5) | Log lines |
| `dg-storage` (uses `localStorage.getItem`) | Draws; log: `script error in update: not a function`. Wallpaper Engine's script interface is `localStorage.get(key)` and `set(key, value)`, which this engine implements; `getItem` is the browser's name. The fixture fits mirage, not this engine | Log lines |
| `wm-storage` (our variant with `get` and `set`) | Two runs with the same storage directory: `screen-0.json` holds `{"entries":{"dg_runs":"2"},"version":1}`, `global.json` the global key; the second run shows the alpha the script chooses for a second run, (112, 175, 48). Nothing was written outside that directory | - |
| `dg-video` | Draws the H.264 clip of the TEX container through VideoToolbox (`native video "dg_video": avc1 64x64, 60 samples, hardware decoder`); the picture changes over time, stands still while paused and continues after resume. The clip fills the object's 1280x720 rectangle; mirage draws it at 64x64 in the middle | - |
| `dg-parallax` | Draws. The pointer has no effect: with `cameraparallaxdelay: 30` this engine's easing step `(1 - delay / 3) * 10 * frametime` is negative and clamps to zero (`Scene/WPShaderValueUpdater.cpp:391-404`) | - |
| `wm-parallax0` (our variant with delay 0) | `owe_scene_wallpaper_mouse_input(1, 1)` moves the picture left and up, `(0, 0)` right and down, `(0.5, 0.5)` back to rest. At rest the layer with parallax depth is already displaced from its authored place by (-32, -18) pixels, which mirage does not do | - |
| `dg-heavy` (seven full-screen layers, canvas 3840x2160) | Draws | section 8 |

The engine's own documentation says a scene it cannot draw is held, not drawn in part. What I saw is
softer: single objects that fail are left out (or drawn with a fallback shader) and the scene counts as
drawing. Only whole-scene refusals stop it, and of those the ones met here were silent.

## 7. IOSurface output

### 7.1 Without a patch

The engine presents with `[impl.layer nextDrawable]`, `encodeComposition(command, drawable.texture,
scene, true)` and `presentDrawable:` (`MetalRender.mm:8883`, `:8905`, `:8954-8956`). The interface has
no other output. The poster mechanism (6.1) returns the composed picture as a copy in memory; it is a
way to read a still, not a frame transport.

### 7.2 The patch

`$B/patches/0001-iosurface-output.patch`: 104 changed lines in `MetalRender.mm` and the new header
`Engine/src/Platform/Apple/DriftglassOutput.h`.

```c
typedef IOSurfaceRef (*owe_dg_surface_acquire)(void* user_data, uint32_t width, uint32_t height);
typedef void (*owe_dg_surface_done)(void* user_data, IOSurfaceRef surface, bool ok, double gpu_seconds);
void owe_dg_set_output_surface_provider(owe_dg_surface_acquire acquire, owe_dg_surface_done done,
                                        void* user_data);
```

With a provider installed, the present path asks the host for a surface instead of asking the layer
for a drawable, wraps it in a render-target texture (`newTextureWithDescriptor:iosurface:plane:`, one
texture per surface, kept in a small table), composes into it with the unchanged
`encodeComposition`, never presents, and calls `done` from the command buffer's completion handler
with the GPU time. If the host returns NULL (no free surface) the frame is skipped the way the engine
already skips a frame when the layer has no drawable. The layer is still passed to `_init_metal`: the
engine takes the device, the pixel format and the size (`drawableSize`) from it. Process-wide, like the
engine's other `owe_set_*` switches, which fits one scene per host process.

Why a patch and not a wrapper: the choice of the destination texture is made inside the frame
function; no interface call reaches it.

### 7.3 Proof (ran)

`wm-probe render ... --iosurface` creates three 32-bit BGRA surfaces tagged sRGB, hands them out by the
rule of protocol v1 (never the surface of the last published frame, never one in use), and reads pixels
by locking the surface and reading its memory:

| Run | Read from the surface |
|---|---|
| `dg-synthetic` 1280x720, at 2.03 s | surface id 188, 1280x720, 5120 bytes per row: (640, 100) = (128, 36, 129, 255), (320, 540) = (159, 159, 65, 255), (10, 10) = (2, 4, 129, 255), (1270, 710) = (253, 252, 129, 255) |
| Same, at 1.0 s | surface id 158: (128, 36, 63, 255), (159, 159, 32, 255) |
| `dg-synthetic` 2560x1664, scaling "fill", at 2.0 s | 10240 bytes per row; left edge (0, 832) red 17, right edge (2559, 832) red 238, centre (128, 128, 127): the cover crop the port's document computes |
| All 31 items | Same results as through the poster path |

Alpha is 255 everywhere, row 0 is the top row, and consecutive frames alternate between surfaces.
Pictures: `$B/results/dg-synthetic-1280x720-t2-iosurface.png`,
`$B/results/dg-synthetic-2560x1664-fit-t2-iosurface.png`.

Two things a host has to set because the defaults differ from ours:

- **Scaling.** The default mode is "fit": a 1280x720 scene at 2560x1664 gets black bars of 112 pixels
  at top and bottom (ran). `owe_scene_wallpaper_set_property_int32(scene, owe_property_scaling_mode(), 3)`
  selects "fill".
- **Raster size.** By default a 2D scene is rasterised at its canvas size and stretched in the
  composition; `owe_set_scene_resolution(OWE_SCENE_RESOLUTION_DISPLAY)` rasterises at the output size.

### 7.4 The second patch

`$B/patches/0002-project-without-general-properties.patch` (a patch file of 20 lines, 9 changed lines in `Project/ProjectProperties.cpp`):
a project file without `general` or without `general.properties` declares no properties instead of
being refused. Needed for 11 of our 31 synthetic items. Whether real Workshop items lack that object is
**not verified**; if none does, the patch can be dropped.

Both patches are applied in the working tree of the checkout (`git status` there shows two modified
files and one new one) and `git apply --check -R` confirms that each reverses cleanly, that is, applies
to the pinned commit.

## 8. Measurements on this Mac

The machine was in its usual state: 8.2 of 9.2 GB of swap in use, other people's builds running.
Each figure is one run.

### 8.1 Build and sizes

| Item | Value |
|---|---|
| Build time, shader crate | 35 s wall, 40 s processor |
| Build time, engine (232 steps, `-j 3`) | 70 s wall, 156 s processor |
| Configure | 2.8 s |
| Rust toolchain and Cargo home | 445 MB + 31 MB |
| Cargo target directory | 166 MB (removed) |
| CMake build directory | 34 MB at its largest (removed) |
| Checkout | 104 MB, of which 29 MB Git data |
| Kept: `dist` | 42 MB (19 static libraries, of which `libwm_shader.a` 26 MB; four headers; the licence text) |
| Kept: probe | 11.8 MB |
| Kept: everything in `$B` | 54 MB |
| Homebrew formulae | 14.2 MB |

### 8.2 The synthetic scene at 2560x1664

All with IOSurface output and "fill" scaling, sound muted.

| Run | Physical footprint | Processor time per frame | GPU time per frame | Frames |
|---|---|---|---|---|
| `dg-synthetic`, 30 fps, 20 s, canvas raster | 96 MB at the end, 136 MB peak | 0.85 ms (2.5 % of one core) | 0.63 ms mean, 1.36 ms worst | 585 in 19.5 s, none failed |
| Same, display raster | 111 MB, 145 MB peak | 0.86 ms | 1.17 ms mean | 585, none failed |
| Same, 10 s, final binary | 96 MB, 137 MB peak | 0.76 ms | 0.69 ms | 286 in 9.5 s |
| `dg-synthetic`, 1000 fps asked, 6 s | 98 MB, 137 MB peak | 0.23 ms | 0.53 ms | **996 completed per second**; 880 per second reached a surface (the pool of three refused the rest) |
| `dg-heavy` (canvas 3840x2160, seven layers), 30 fps, 20 s, canvas raster | 127 MB, 162 MB peak | 0.85 ms | 2.50 ms mean, 3.95 ms worst | 585, none failed |
| `dg-heavy`, display raster | 110 MB, 144 MB peak | 0.82 ms | 1.78 ms | 585 |
| `dg-heavy`, 1000 fps asked | 129 MB, 178 MB peak | 0.21 ms | 0.99 ms | 988 completed per second |
| At 1280x720, any of the simple items | 68 to 72 MB, 72 to 78 MB peak | 0.8 to 1.3 ms | 0.24 ms | - |
| With a video texture, 1280x720 | 104 MB | 1.6 ms | - | - |

Reading these:

- **Time per frame.** The interface does not report when a frame starts, so there is no direct wall
  time per frame. Bounds: at an asked rate of 1000 the engine completed 996 frames per second, so a
  frame of this scene takes under 1 ms end to end; the time from composing to the GPU finishing is 1.6
  ms on average and 3 to 4 ms at worst at 30 fps. For comparison, mirage measured 1.24 ms per frame
  wall and 0.58 ms GPU for the same scene and size, the port 9 ms.
- **Footprint.** 96 MB against mirage's 148 MB and the port's 483 to 554 MB for the same scene. For
  `dg-heavy` 127 MB against the 713 MB peak `docs/engines/mirage.md` reports for mirage. The three
  IOSurfaces of the pool (51 MB at this size) are inside the figure. The peak comes at load: the engine
  captures a poster of its first frame for whoever listens (17 MB of pixels plus a texture), then lets it go.
- **Load.** Process start to first frame: 0.6 s for the very first run of the day, 10 to 60 ms after
  that, with or without a cache directory. This says nothing about real scenes.
- **Pause** (`owe_scene_wallpaper_set_paused`): in six seconds of pause no frame was completed, the
  process used 0.03 s of processor time (most of it the probe's own two pixel reads), the scene clock
  stood still and continued where it had stopped (blue 128 before, 189 one second after resume).
- **Shutdown** (`_shutdown` and `_delete`): 5 to 10 ms.

## 9. Plan for the host `driftglass-scenehost-wm`

### 9.1 Which call serves which request

| Protocol v1 | Engine calls | State |
|---|---|---|
| Process rules (exit on end of input, standard output for protocol lines only, `SIGPIPE`) | Host code. The engine logs through `owe_set_log_callback`, so nothing of it writes to standard output | to write |
| `hello` | Host code: engine "wallpapermachine", version "a27c032+driftglass.1", maximum 2560x1664 | to write |
| `load`: checks | `owe_scene_capability_probe(project.json, assets, cacheDir, properties)`: `read_error` or a `failure_stage` becomes a failed `loaded`; `missing_files` becomes `unresolved` and `issues` (kind from the path: `models/` model, `materials/` material, `particles/` particle, fonts text; object id included) | ran, section 6.2 |
| `load`: surfaces | Host code: three `IOSurfaceCreate`, `IOSurfaceCreateMachPort`, `dg_rendezvous_send` from `Packages/SceneHostKit/Sources/CSceneHostTransport` (compiled as it is), then `owe_dg_set_output_surface_provider` | patch ran; transport to wire |
| `load`: engine | `owe_set_scene_resolution`, `owe_scene_wallpaper_new`, `_set_display_hdr_output_allowed(false)`, `_init`, `_set_storage(storageDir or NULL, "0", false)`, the first-frame, render-failure and user-shortcut callbacks, `_set_property_int32(owe_property_scaling_mode(), 3)`, a layer no window owns with `drawableSize` = the output size, `_init_metal(layer, w, h, 0, 0, 1.0)`, `_apply_config(item/project.json, assets, cacheDir, fps, false, 1, muted, false, properties as a flat JSON object)` | ran |
| `load`: result | Success: the first-frame callback. Failure: `owe_scene_wallpaper_backend_failure` and `_backend_failure_reason`, **or** a log line starting `scene not loaded`, **or** no first frame within the load time limit (the silent cases of 6.4) | ran; mapping to write |
| `loaded.properties` | Not offered by the engine. The host reads `general.properties` of `project.json` itself (nlohmann-json is linked anyway) and overlays the overrides | to write |
| `loaded.issues`, `diagnostics` | Log lines `object N (name) could not be built`, `the shader '...' could not be translated ...`, `script error in ...`, plus the probe's list | to write |
| `loaded.scene`, and "a load that would draw nothing is a failure" | Not offered. The host counts the objects of `scene.json` (for a packed item it needs the entry from `scene.pkg`) and subtracts the "could not be built" lines; zero built means failure. A third small patch that returns the engine's own count would be cleaner | missing |
| `surfaces`, `frame` | `acquire` callback: pick a surface by the rules of README section 6, stamp `DriftglassFrame` -1. `done` callback: stamp the frame number, write the `frame` line with `gpuMs` from the callback | ran in the probe, without the attachment |
| `frame.time`, `frame.renderMs` | The engine exposes neither its clock nor the start of a frame. The host keeps its own clock (real time since the first frame, minus pauses; the engine's clock was 15 to 30 ms ahead of that in every run) and reports the time from `acquire` to `done` | partly missing |
| Pacing | The engine's own timer at the asked rate (`fps` of `_apply_config`, `_set_target_fps`); ticks are not queued and the clock is real time, as the protocol wants. A tick that finds no free surface is skipped by `acquire` returning NULL | ran |
| `setProperties` | `owe_scene_wallpaper_set_property_string(scene, owe_property_project_property_preview_json(), all properties as one flat JSON object)`: applied on the running scene without a reload, clock undisturbed (ran with a colour). The host keeps the merged set for later loads. `owe_property_project_property_override_json()` also works but **reloads the scene** and restarts its clock (ran) | ran for one property type |
| `pause`, `resume` | `owe_scene_wallpaper_set_paused` | ran |
| `pointer` | `owe_scene_wallpaper_mouse_enter(true)` once, `owe_scene_wallpaper_mouse_input(x, y)` with the same 0...1 coordinates; buttons by `owe_scene_wallpaper_mouse_button(bit index, pressed)` for every bit that changed | position ran; buttons read only |
| `resize` | New pool, new `drawableSize`, `owe_scene_wallpaper_begin_surface_reconfigure` and `_finish_surface_reconfigure(layer, w, h, 0, 0, 1.0)` (keeps the compiled scene), `_set_target_fps` | read only |
| `unload` | `owe_scene_wallpaper_shutdown`, `_delete`, clear the provider, release the pool | ran |
| `stats` | `task_info` for the footprint; frames from the `done` callback; `owe_scene_wallpaper_surface_health` (`frames_completed`, `failed_frames`, `stop_reason`) | ran |
| Keep-alive | A still scene skips its presents ("unchanged"), so no `frame` line appears although the render thread runs. `frames_completed` keeps counting then: a watchdog thread writes `stats` each second only while that counter advances, so a stuck render thread still goes silent | to write |
| `error` | The render-failure callback and a latched `stop_reason` | to write |
| `muted` | `muted` argument of `_apply_config`, `owe_scene_wallpaper_set_audio_muted` | read only |

### 9.2 What is missing in the engine for our protocol

1. IOSurface output: patch 0001 (done).
2. Projects without `general.properties`: patch 0002 (done, perhaps unnecessary).
3. A load report: objects found and built, authored size. Today only log text.
4. Failure reporting for a scene that is not loaded at all: today only log text.
5. The scene clock and the start time of a frame.
6. Script console output (`console.log` is an empty function).
7. Rendering one frame on request at a given time: the engine paces itself. This matters for the next point.

### 9.3 Two ways to build it, and the effort

`SceneHostRuntime` (Swift) owns the timer and asks its engine to draw a given surface at a given time.
This engine cannot be asked; it draws on its own timer.

| Route | Work | Days |
|---|---|---|
| **A. Swift host on `SceneHostRuntime`**, after giving the runtime a second engine kind that paces itself (the runtime hands the engine "give me a surface" and "this surface holds frame N" instead of calling `render`) | Runtime extension with tests 1.5; adapter (module map for the two C headers, the calls of 9.1, load report from probe and log) 2; linking the static libraries, Homebrew libraries and frameworks into a SwiftPM executable or a link script 0.5 to 1; running the host tests on fixtures that fit this engine 1 to 1.5 | **5 to 6** |
| **B. Stand-alone Objective-C++ host** with its own protocol loop | JSON lines, limits, `hello`, exit rules 1; pool, rendezvous, `global-id`, use-count rules, frame events 1; load path and report 1.5; the other requests, statistics, keep-alive 1.5; build script and tests 1.5 to 2; review and fixes 1 | **7 to 8** |

I recommend route A: the protocol logic stays in one implementation that already has 98 tests. A first
usable host (load, frames, pause, properties, statistics; no `resize`, no `global-id`) is about 4 days
on either route. The host's source would be ours and contain no engine code; the executable links
`$B/dist/lib` and is therefore a GPL-3.0 program that stays a separate process.

Things the host must do that the probe taught:

- Call `_set_storage` after `_init`.
- Set `TMPDIR` to a directory of its own before the first load (section 3.2).
- Decide about the cache directory knowing section 3.3.
- Never act on a user-shortcut request.
- Link with `-dead_strip` and without `-force_load` (section 3.1).
- Treat "no first frame" and "nothing built" as failures itself.

## 10. What remains unknown until real scenes are here

1. Every stock shader, effect, particle system, puppet, text layer with real font materials, bloom (the
   engine asks for the stock bloom materials for every scene; with the real assets it will run them),
   HDR, 3D models: nothing of that exists in the synthetic items.
2. Memory and frame time on real scenes. The figures above are for two flat layers and for seven.
3. Whether real `project.json` files ever lack `general.properties` (patch 0002).
4. Which property types apply live through the preview property and which need a reload.
5. Sound: whether an output device is opened for a muted scene; no sound fixture exists.
6. The video cache and spill paths in the temporary directory (3.2): not exercised.
7. `resize` through the surface-reconfigure calls, mouse buttons, audio response: read, not run.
8. Whether the rest displacement of parallax layers, the stretched video and the easing formula match
   Wallpaper Engine, or mirage does. They differ from each other (6.4).
9. Why the pipeline archive write fails for some scenes ("expecting 'fragment' stage in pipeline no. 4").
10. Behaviour over hours, under memory pressure "critical", and after sleep.
11. Whether `NSTemporaryDirectory()` follows `TMPDIR` for the archive's staging file.

## 11. State left behind

| | |
|---|---|
| Free disk | 10 to 11 GiB at the start (`df -g`), **8.10 GiB at the lowest point I saw** (right after the Cargo build, while other builds and the swap files were also moving it), 9.14 GiB at the end. Never below 7 |
| Kept | `$B/dist` (libraries, headers, licence), `$B/probe` (source and binary), `$B/patches`, `$B/logs`, `$B/results`, `$B/fixtures`, `$B/audit`, the scripts, `$B/PROVENANCE.md`; the checkout with both patches applied; `vendor/_build/toolchains` (475 MB, under the 1 GiB limit, free disk above 8 GiB) |
| Removed | `$B/cargo-target` (166 MB), `$B/engine-build` (34 MB), `$B/run` (caches, storage, temporary files, 28 MB), eight `gpuarchiver-*` directories of mine in the user cache (3.3) |
| Processes | None left (`pgrep`) |
| Homebrew | `rustup`, `quickjs-ng`, `nlohmann-json` stay installed. The probe needs `quickjs-ng` (and the already present `lz4`, `libpng`, `brotli`) at run time |
| Not touched | Steam, the system wallpaper, security settings, the Desktop, `Packages/`, existing files under `docs/` |

To remove the toolchain: `rm -rf vendor/_build/toolchains`. To put it back:

```sh
T=$PWD/vendor/_build/toolchains
RUSTUP_HOME=$T/rustup CARGO_HOME=$T/cargo /opt/homebrew/opt/rustup/bin/rustup toolchain install 1.99.1 --profile minimal --no-self-update
```

To rebuild everything from the kept checkout (each line takes the build lock):

```sh
B=$PWD/vendor/_build/WallpaperMachine
tools/with-build-lock.sh $B/build-shader.sh
mkdir -p $B/dist/lib && cp $B/cargo-target/release/libwm_shader.a $B/dist/lib/ && rm -rf $B/cargo-target
tools/with-build-lock.sh $B/configure-engine.sh
$B/build-engine-all.sh            # five groups, each takes the lock itself
$B/install-dist.sh && rm -rf $B/engine-build
tools/with-build-lock.sh $B/build-probe.sh $B/probe/wm-probe -DDG_IOSURFACE_OUTPUT
```

To render one item:

```sh
export TMPDIR=$B/run/tmp/; mkdir -p $TMPDIR
$B/probe/wm-probe capability <item>/project.json <assets folder>
$B/probe/wm-probe render <item>/project.json <assets folder> --size 2560x1664 --fps 30 --seconds 5 \
    --iosurface --scaling 3 --sample "2.0:1280,832" --ppm 2.0:/path/out.ppm
```

Output: JSON lines on standard output (`first_frame`, `surface` with the pixel values or the PPM file
written from the IOSurface, `summary` with frames, footprint, processor and GPU time per frame); the
engine's log on standard error. Exit status 0 drew, 2 the engine reported a failure, 3 no first frame.
`$B/run-fixtures.sh <probe> <output folder> [--iosurface]` runs all 31 synthetic items and
`python3 -I $B/summarise.py <output folder>` prints one block per item.

## 12. Increment 5: the first real content (2026-11-28)

Sections 1 to 11 are the audit of 2026-11-18, on synthetic items. On 2026-11-28 the base
installation of Wallpaper Engine and one Workshop scene arrived (17 scenes). This section is
what the engine needed for them: 12.1 and 12.2 from the first half of the scene work, 12.3
from the second (the scenes of 3D models), 12.4 from the review of both. The details, the
census of how the real scenes bind their properties and what every scene draws now are in
`Packages/SceneHostWM/NOTES.md`, sections 11 to 13, and every patch is described in `Packages/SceneHostWM/PROVENANCE.md` and
in its own header.

### 12.1 What the pinned engine did with real scenes, and the seven patches

| The engine at the pin with patches 0001 to 0006 | Patch | Now |
|---|---|---|
| Refused a `project.json` that names no `type` ("the project is not a scene (unknown)") | 0007 | The kind follows from the extension of `file`, as in `Packages/WEKit` (a `dependency` makes a preset of it only when it is text or a whole number that is not negative) |
| Did not read `usershadervalues`: nine of 17 scenes kept the default colours of their shaders | 0008 | A constant named there follows its property, at load and while the scene runs |
| Read a comma before a closing bracket, but no comment: one `//` in a material ended a load | 0009 | `//` and `/* */` are read in every document of an item and of the assets, and in `project.json` |
| Built a `"fullscreen": true` layer as a card in canvas pixels: a vertex shader that writes its position out as it comes showed one texel | 0010 | Such a layer gets its quad in clip space. Which shader is one, the reflection of the compiled variant says (12.4) |
| Translated `ddy(v)` as `dFdy(-(v))`: on Metal the derivative ran up the picture | 0011 | `ddy` is `dFdy`; the translator's cache identity ends in `-dg1` |
| Sized a layer that a script makes from a sprite-sheet model by the sheet | 0012 | By one frame |
| Made no program for a script of handlers only on an effect-pass constant or a scene setting; `thisObject` of a scene setting's script was undefined | 0013 | Both are made; `thisObject` is the pass's material, or the scene |

Things the engine already did right on real content and that the audit could not know: effects
of the stock library (scroll, tint, god rays, film grain, water flow), bloom, particle systems
with trails, text layers with the stock fonts, puppets and scene scripts of a small game, MDL
14 models with a camera path and shaders of their own, and every property form of section
11.3 of the notes other than the two above.

### 12.2 What the audit's open questions (section 10) look like now

1. Stock shaders, effects, particles, text, bloom: drawn on eleven of the 17 scenes as their
   authors' previews show them. HDR: a scene that says `"hdr": true` is drawn in 8 bits unless
   the host is started with `--post-processing ultra` (the engine's default quality is
   Wallpaper Engine's first-run preset). 3D models: after 12.3 every model of the 17 scenes
   is drawn (MDL 4, 14 and 23).
2. Memory and frame time on real scenes: 77 to 230 MB per host at 1280x720 in the debug host
   (`content/reports/scenes-a/final/*.log`); the agent's own measurement at the full size is in
   the increment 5 contract.
3. Real `project.json` files do lack things: two of the 19 stock projects name no `type`
   (patch 0007). None lacked `general.properties`, so patch 0002 is still unproven on real
   content.
4. Which property types apply through the property documents: colours, sliders, combos and
   checkboxes of the 17 scenes all changed the picture when given with the load (looked at,
   one scene per form of the census). Changed while the scene runs, without a load: colours
   bound through `usershadervalues` on the real scenes (a test that walks the real library),
   and colours, sliders and combos through `usershadervalues` and through scripts of handlers
   only on fixtures. The other forms were not changed live on real scenes.

### 12.3 What the real content needed, second half: the scenes of 3D models

Six of the 17 scenes are 3D scenes of Wallpaper Engine's first years. With the engine of 12.1
three of them loaded "completely" and showed black or one flat colour, one drew black, and
two failed as "nothing to draw". What the audit could not know, because no synthetic item was
written that way:

| The engine with patches 0001 to 0013 | Patch | Now |
|---|---|---|
| Read a scene file whose `general` has no `orthogonalprojection` member as a canvas of 1920 by 1080 pixels, and drew the 3D models of such a scene inside one pixel of it. Its own sources describe the opposite ("present and not null") | 0014 | No member, and no `general` block at all, means what `null` means: a 3D scene, a perspective camera placed by the `camera` block |
| Skipped every image, model, particle and text object that states no `id` | 0015 | Such an object gets an id above every id of the file and is built |
| Read MDL files of the versions 13 to 23 only; read past the header's second word | 0016 | Version 4 is read (layout in the patch header); its header's second word counts the material names per mesh, and `"skin": n` on an object picks one. Versions 5 to 12 stay refused by name |
| Copied a uniform value into the shader's uniform block at its full length, whatever the shader declared: sixteen floats into a `mat3` | 0017 | The copy of a value that is no array stops at the member's size |
| Counted an object as built when a part of it was left out (a mesh without a loadable material, an unbound texture slot) | 0018 | `owe_dg_load_report.objects_incomplete`, and a log line that names the object |

What the engine already did right for these scenes: MDL 14 and 23 as such, the camera block
with its paths and fades, depth between models, back-face culling with the winding the stock
models have (counter-clockwise is the front), the four legacy lights with the ambient and
skylight colours as the stock model shader reads them, lightmaps on a second texture
coordinate set, the planar mirror (`_rt_Reflection` with `"reflected": true`), additive and
translucent model materials, particle systems in a 3D scene, and bloom.

Audio: two of these scenes move with the audio spectrum. The engine captures nothing (3.1);
a host has to push samples in (`owe_audio_submit_frames`), and ours does not. The spectrum
arrays are zero and the scenes draw their resting state; the engine tells the host that a
scene reads the spectrum (`owe_scene_wallpaper_set_audio_requirement_callback`), and the host
passes that on as a note, never as an issue.

Answers to more of section 10's questions: 3D scenes cost about what 2D scenes cost (the
table of costs at 2560x1664 is in `Packages/SceneHostWM/NOTES.md`, 12.6); the planar mirror
adds a second pass over the mirrored objects.

Working on the engine, added to `NOTES.md` 11.6: `install-dist.sh` of the audit copies
`DriftglassOutput.h` and not `DriftglassReport.h`; after a change of the report header copy
it into `dist/include/Engine/Platform/Apple` by hand (the full `engine/build-engine.sh` copies
both). The work scripts of the second half are in `content/reports/scenes-b` (`rebuild.sh`,
`draw.sh`, `walk.sh`, `rows.py`, `cut-patch.sh`): on this Mac only, not tracked.

### 12.4 What the review of the scene work found in the engine (same day)

A reviewer drew all 17 scenes again, wrote model files, shaders and scene files of its own
and found five things in the patched engine. Each was reproduced first, on the reviewer's own
small scenes (`content/reports/scenes-review/probes`, on this Mac only):

| The engine with patches 0001 to 0018 | Patch | Now |
|---|---|---|
| Drew the meshes of a model in the order of the model file. A draw that blends tests the depth and writes none (the engine's own rule, after Wallpaper Engine's device), so a blended mesh listed before the opaque meshes behind it was painted over: a near square that blends, listed first, over a far opaque one gave the far colour alone, and the glass of a stock car was not on the picture | 0019 (new) | The meshes of a model object that do not blend are drawn first, the ones that blend after them, each group in file order; the mirrored pass too. Other nodes keep the order of their submeshes |
| Decided "this fullscreen layer's shader transforms nothing" by the word "Matrix" being absent from the shader's text. The layout of the stock `passthrough` vertex shader (the transform inside `#ifdef TRANSFORM`) and a comment that names the uniform both answered wrongly, and the layer was one flat colour with a load that reported no issue | 0010 (changed) | The translator's reflection of the compiled program is asked: `vertex_position` (the position input alone, or times a matrix uniform), and where that is not proven, whether the program reads a matrix at all (`read_uniforms` with the member types of `uniform_blocks`). `Renderer/Shader/src/reflect` computes both for every program; nothing was added to the translator |
| Read a scene file without a `general` block as a canvas (patch 0014 had changed the reader of the block, not the defaults of the structure) | 0014 (changed) | The defaults say "no canvas". An `orthogonalprojection` that is neither null nor an object is still a canvas of 1920 by 1080, with an error line "scene file: ..." that the host reports as an issue |
| Took any number in `dependency` for a reference to another item, where `Packages/WEKit` ignores a negative or fractional one | 0007 (changed) | The same reading as WEKit |
| Counted a model whose vertex positions are NaN or infinite as built, and drew nothing | 0020 (new) | Not built when no position is finite; drawn with a gap, as an issue, when some are not |

Not changed, and why: the order of the objects of a 3D scene among each other stays the
scene file's (and `transparentsorting` where a scene asks for it). A blended mesh of one
model is therefore still painted over by an opaque object that the scene file lists later
and that lies behind it on the screen. The pictures of the 17 scenes show no such loss, and
what Wallpaper Engine does there is not known here.

## 13. Increment 6: sound and Wallpaper Engine's per-wallpaper options (2026-11-28)

No patch. The pinned engine with the twenty patches of increment 5 had everything the host
needed in its C interface, and the host uses it as it is (`Packages/SceneHostWM/NOTES.md`,
section 14; `hello.engineVersion` stays `a27c032+driftglass.3`).

What was read in the engine to learn how Wallpaper Engine behaves (constants and behaviour,
not code; the host's code is its own):

| Matter | What the engine does | Where |
|---|---|---|
| Rate | The analysis takes 48000 Hz only and refuses another rate; the host resamples | `Renderer/Engine/src/Audio/AudioResponseService.cpp`, `include/Audio/AudioResponseService.h` (`kAudioResponseSampleRate`) |
| Blocks | 1600 frames (33.3 ms) back to back, no overlap: 30 spectra a second | the same (`kAudioResponseWindowFrames`, `kHopSize`) |
| Silence | No frame for 250 ms: the queue is dropped and the spectrum falls to zero once | the same (`kSnapshotStaleAfter`) |
| Which scene hears it | A scene gets the spectrum while its `audio_response_enabled` is true and it has marked itself (shader uniforms `g_AudioSpectrum...`, `registerAudioBuffers`, audio particles); otherwise silence at once. The switch is false by default and kept across the scene object's loads | `Runtime/SceneRuntimeContext.cpp` (`AudioResponseActive`), `Scene/SceneWallpaper.cpp` |
| Script API | `engine.registerAudioBuffers(16, 32 or 64)` returns `left`, `right`, `average` arrays filled once per spectrum; `engine.AUDIO_RESOLUTION_16/32/64` | `Scripting/ScriptLibraryScene.hpp`, `ScriptLibraryCore.hpp` |
| Values the host reads | `owe_audio_current_spectrum_128` clamps each value to 0...1 (left 0-63, right 64-127) | `Platform/Apple/SceneWallpaperBindings.mm` |
| Colour pass | Wallpaper Engine's `materials/util/ccsimple.json` from the assets, with combos `COL` and `LUT`, `g_Params` = ((b/50)², (c/50)^0.5, (s/50)^0.5, h/100 − 0.5), `g_LutParams` = strength/100, drawn after bloom; not built while it would change nothing | `Scene/include/Scene/WeUserOptions.hpp`, `Scene/Parse/WPSceneParser.cpp` (`BuildColorCorrection`) |
| A change of shape | Switching the pass or the filter on or off, or another filter, loads the scene again on the engine's control thread; a value, the flip, the rate or parallax is applied live | `Scene/SceneWallpaper.cpp` (`reshaped`) |
| Parallax off | `g_ParallaxPosition` reads the centre; no draw follows the pointer | `docs/features/scene-rendering.md` of the engine |
| Shader dialect | The translator refuses GLSL's `fract` ("the dialect writes `frac`") and draws the pass with the fallback shader | seen in a test of ours |

Not used: the engine's own capture (it has none: `miniaudio` is playback only, section 3),
`owe_audio_submit_mono_frames` (the ring is always stereo; a mono tap is copied to both sides
by the helper's writer), and the engine's mirror (`flip_horizontal`, the client mirrors).

## 14. Increment 8: the libraries outside the engine, linked statically (2026-11-29)

No patch, no engine source change: `hello.engineVersion` stays `a27c032+driftglass.3` (the
contract kept `0021` and `driftglass.4` for a source change; none was needed). What changed is where
the four libraries the engine takes from outside its repository come from.

| Library | Until increment 7 | Since increment 8 |
|---|---|---|
| quickjs-ng | Homebrew 0.18.0, `libqjs.0.dylib` (with `quickjs-libc`) | 0.18.0 built by `tools/static-libs.sh` from the release archive (SHA-256 of Homebrew's formula), `libqjs.a` without `quickjs-libc` (`QJS_BUILD_LIBC=OFF`; the engine never calls its `std` and `os` modules) |
| brotli | Homebrew 1.1.0, `libbrotlidec.1.dylib`, `libbrotlicommon.1.dylib` | 1.2.1 built the same way (Homebrew's formula names only 1.2.1 now) |
| lz4 | Homebrew 1.10.0, `liblz4.1.dylib` | Homebrew's own `liblz4.a` 1.10.0, copied |
| libpng | Homebrew 1.6.59, `libpng16.16.dylib` | Homebrew's own `libpng16.a` 1.6.59, copied |

`engine/build-engine.sh` puts `vendor/_build/static` first on `CMAKE_PREFIX_PATH` and
`PKG_CONFIG_PATH`, builds for the bundle's minimum system (`CMAKE_OSX_DEPLOYMENT_TARGET=26.0`, what
the default had given before), and stops when the CMake cache names one of the four anywhere else
(the run of 2026-11-29: 22 entries, all in `vendor/_build/static`; `nlohmann-json`, headers only,
still comes from Homebrew). FreeType inside the engine is compiled against those brotli and libpng
headers. `dist/BUILD_INFO` names each of the four by version and SHA-256 and the minimum system, so
`--check` fails once `vendor/_build/static` holds something else. The host's `Package.swift` names
the five archives by full path.

**Corrected by the review of increment 8 (same day).** The configure above still let 78 compile
steps of the engine find Homebrew's headers first: nlohmann-json, found through `/opt/homebrew`, has
an imported target whose include folder is `/opt/homebrew/include`, and CMake put that `-isystem`
ahead of `-isystem vendor/_build/static/include`, so `ScriptEngine.cpp` took Homebrew's `quickjs.h`
and `WPTexImageParser.cpp` Homebrew's `lz4.h` (byte for byte ours that day, so that dist was not
wrong; `/opt/homebrew/include/brotli` is 1.1.0 against our 1.2.1, so drift is real). Reproduced
with the old arguments in a scratch build folder: 78 of 214 compile steps named
`/opt/homebrew/include`. Now:

- nlohmann-json is configured from its keg (`-Dnlohmann_json_DIR=<keg>/share/cmake/nlohmann_json`),
  whose include folder holds `nlohmann/` and nothing else (the script checks that);
- after the configure, `engine/check-include-paths.sh` reads every compile step of `build.ninja`
  and stops the build when one names an include folder under `/opt/homebrew` or `/usr/local` other
  than that keg's (the run of 2026-11-29: 214 steps, 106 of them name the static include folder,
  none names Homebrew's);
- `dist/BUILD_INFO` also carries `archive <file> <SHA-256>` for each of the five archives the host
  links and `headers <SHA-256>` of the four libraries' headers (15 files), computed from the files;
  `--check` exits 2 when those, the releases or the minimum system differ from what
  `vendor/_build/static` holds now, 1 for another commit or other patches, 0 when all agree, and
  `tools/build-app.sh` stops on 2 (it only warns on 1).

The engine was rebuilt so (2 min 10 s); its 132 tests and the six new ones of
`PackagingScriptTests` pass (see the host's `NOTES.md`, section 16.1).

Results (2026-11-29; the engine rebuilt in 2 min 48 s, the host's 132 tests passing):

- `otool -L` of the host: only `/usr/lib` and `/System`; `engine/check-imports.sh`: no network and
  no process function among 1230 imports (debug build).
- The 17 real scenes, frame 90 at 1280x832 with `--every-frame`, drawn by the host of the 0.7.0
  bundle (Homebrew's dynamic libraries) and by the new host (release): all 17 loaded and drew; the
  stand's difference (`tools/engine-compare.py`, mean per channel on a 96x54 copy) old against new
  was 0.01 to 1.29 for 16 scenes and 11.9 for Shimmering Particles, against 0.01 to 0.77 and 10.5
  between two runs of the old host. The five animated scenes whose difference was above the
  difference of two old runs were drawn four times more by each host: old against new 0.16 to 0.96
  on average, within two old runs 0.18 to 1.15, within two new runs 0.14 to 1.12. The difference is
  the scenes' own motion and randomness, not the libraries. The pictures side by side were looked at.
- Synthetic fixtures (1280x800, frame 5, the new host in the sandbox that denies `/opt/homebrew`):
  nine drew, the same pictures within one level; `dg-missing` refused by both, as before.
- Size, start and memory of the host with Beach at 2560x1664: `Packages/SceneHostWM/NOTES.md`,
  section 16.

# Engine notes: linux-wallpaperengine (Almamu) and its macOS OpenGL 4.1 port (3x-haust)

Evaluated 2026-11-18 on the target Mac (Apple M3, 8 GB, macOS 26.5.2, Command Line Tools only,
AppleClang 17, cmake 3.30.5, ninja 1.12.1). Everything marked **ran** was executed here; everything
marked **read** comes from the source and was not executed.

Paths below are relative to the repository root. `$B` is `vendor/_build/wallpaperengine-mac-renderer`.

## 1. Identity and provenance

| | Upstream | macOS port (the tree that was built) |
|---|---|---|
| Repository | https://github.com/Almamu/linux-wallpaperengine | https://github.com/3x-haust/wallpaperengine-mac-renderer |
| Commit evaluated | `a0ddce586e9ff12e9d31ca6b103f6036cc1b68fe` (`main`, 2026-10-30) | `22e81811c707e8a2d6e7b0f17124a25e36ef7f86` (`main`, 2026-09-10) |
| Checkout | `vendor/_checkouts/linux-wallpaperengine` (read only, no submodules fetched) | `vendor/_checkouts/wallpaperengine-mac-renderer` (unmodified, `git status` clean, submodules fetched shallow) |
| License | GPL-3.0, `LICENSE` (`packaging/archlinux/PKGBUILD:9` says `GPL-3.0-only`; no SPDX headers in sources) | Same `LICENSE` file, byte for byte (same SHA-1); README: "GPL-3.0 (same as upstream)" |
| History | 643 commits, many authors | Upstream at `b016d7d` (2026-06-09) plus 15 commits by one author (14) and one contributor (1), all between 2026-07-04 and 2026-09-10 |
| Language | C++20, OpenGL, CMake | Same, plus one Objective-C++ file of 7 lines |
| Own source size | about 31,750 lines outside `src/External` | Port delta on `src`: 36 files, +1548 / -128 lines |

The port is 16 upstream commits behind. Of those, the ones that matter for a scene host are:
`1a856e8` (do not open an audio device with `--silent`), `eff5d74` (`"particle": "None"` on text
objects), `01bebb2` (scalar where a vector is expected), `bbd59c0` (effect FBO size), `58a7f14` and
`5da5073` (scripting fixes), `84e3b26` (fallback for a GL 4.5 call in album textures). The rest are
PulseAudio, X11, Wayland and CEF fixes that do not exist in a macOS scene-only build.

Submodules pinned by the port (identical pins upstream for the three that matter):

| Path under `src/External` | Commit | License |
|---|---|---|
| `glslang-WallpaperEngine` (Almamu's fork) | `b775500a` | glslang licences (BSD-3-Clause, MIT, Apache-2.0 and others, `LICENSE.txt`) |
| `SPIRV-Cross-WallpaperEngine` (Almamu's fork) | `ad4d0222` | Apache-2.0 / MIT |
| `quickjs` (quickjs-ng) | `72ba50f6` | MIT |
| `kissfft` | `febd4cae` | BSD-3-Clause |
| `argparse` | `d924b84e` | MIT |
| `json` (nlohmann) | `4424a0fc` | MIT |
| `stb` | `f0569113` | MIT / public domain |
| `MimeTypes` | `8990d6a7` | MIT |
| `Catch2` (tests only) | `b3fb4b9f` | BSL-1.0 |

The port's repository also carries leftovers of its author's debugging sessions that are not part of
the program: `.tmp/gpl-renderer-smoke/` (104 files: logs, small PNGs and three `.mdl` puppet files
that come from somebody's Workshop item) and `.omo/ulw-loop/.../ledger.jsonl` (an agent-loop ledger).
Nothing from these folders is built, read at run time or copied anywhere by us.

## 2. Which tree to build on macOS 26.5.2, and why

**The port.** Decided from the source, then confirmed by building.

Upstream cannot be configured on macOS without rewriting its build:

- `CMakeLists.txt:31` `find_package(DBus REQUIRED)` and `:38` `find_package(PulseAudio REQUIRED)` are
  unconditional, and `PulseAudioPlaybackRecorder.cpp` (`:332`), `DBusMediaSource.cpp` (`:360`) and
  `CWeb.cpp` (`:422`) are unconditional members of the source list.
- `CMakeLists.txt:113-114` always calls `DownloadCEF(...)`, which downloads a Chromium Embedded
  Framework archive from `https://cef-builds.spotifycdn.com` at configure time
  (`CMakeModules/DownloadCEF.cmake:24-38`), and `:599`, `:625` always link it. We must not install CEF.
- `ApplicationContext.cpp:734` resolves the default assets folder through `/proc/self/exe`.
- There is no `__APPLE__` code path anywhere in `src` (only a CEF platform switch in the build file).

The port removes exactly these obstacles and nothing else of substance in the build:
`option(WPENGINE_SCENE_ONLY ...)` (`CMakeLists.txt:19`) gates X11, Wayland, DBus, PulseAudio and the
whole CEF block (`:33-35`, `:54-57`, `:65-163`, `:285-292`, `:565-589`, `:647-653`); libmpv is not
linked on Apple platforms but loaded with `dlopen` on first video use
(`CMakeLists.txt:43-48`, `src/WallpaperEngine/VideoPlayback/MPV/DynamicAPI.h:28-35`); the executable
path comes from `_NSGetExecutablePath` (`ApplicationContext.cpp:785-793`). On top of that it adds what
a comparison harness needs: offscreen recording to PNG or raw frames, exact output size, loud failure
when stock assets are missing, an HDR composite with a final tonemap, and fixes for things Apple's
strict GLSL compiler rejects.

Cost of choosing the port: it lags 16 upstream commits (list above), it is a single-author fork that
has been quiet since 2026-09-10, and it contains heuristics tuned on the author's test scenes (for
example `findMagentaCompositeTint`, `src/WallpaperEngine/Render/Objects/CImage.cpp:41-66`, `:781-799`).
The right long-term base is "upstream head with the port's delta rebased on it"; both trees touch
`CMakeLists.txt`, `WallpaperApplication.cpp`, `GLPlayer.cpp`, `CImage.cpp` and `CScene.cpp`, so that
rebase is a manual merge (estimated one day; not attempted).

"OpenGL 4.1" in the port's README means the context macOS hands out, not the request: the code asks
GLFW for a 3.3 core profile (`GLFWOpenGLDriver.cpp:46-48`) and its generated shaders are
`#version 330`. **Ran:** the context it gets here reports `4.1 Metal - 90.5`, renderer `Apple M3`.

## 3. Verdict

A working, safe, easily built reference renderer. Good as the comparison baseline and as a fallback
scene host. Not my first choice for the primary host on this machine.

- Builds from a clean clone in 58 seconds with Command Line Tools, three small Homebrew bottles and
  four header files. No Xcode, no Rust, no CEF, no mpv.
- Security audit of the scene-only configuration: no network client, no process spawning, no
  Steamworks, no credential handling, no access to the macOS wallpaper store (section 4).
- Renders without showing a window, to PNG frames or to a raw frame stream, at an exact pixel size
  and with a deterministic clock. Verified on a synthetic scene with pixel values computed by hand.
- Embedding is proven, not only argued: with a 142-line patch its final image goes into an
  `IOSurface`, and a second process read the live frames from that surface at 2560x1664 (section 8).
- Problems found by running it: SceneScript on object properties never runs and zeroes the property
  (section 6.1); a missing particle file ends in a segmentation fault; text falls back to Linux font
  paths and draws nothing on macOS; `--scaling fit` and `default` stretch instead of fitting; memory
  footprint is 483 to 554 MB at panel size for a two-layer scene.
- Not proven: fidelity on real Wallpaper Engine scenes. There is no content and no `assets` folder
  on this Mac, so textures, stock effects, particles, puppets, text with bundled fonts, bloom, sound
  and video textures were not exercised.
- Structural risks: OpenGL is deprecated on macOS and capped at 4.1; no light objects, no
  perspective scenes, puppet meshes are drawn without bone animation.

## 4. Security audit (done before building or running anything)

Method: read the build files, `main.cpp`, `ApplicationContext.cpp`, `WallpaperApplication.cpp`, the
GLFW driver and output, the file-system adapters, the script host setup and the mpv player; pattern
searches over `src` (without `src/External`), `CMakeLists.txt`, `CMakeModules`, `tools` and
`packaging` for network, process, credential, Steam, file-write, environment and wallpaper-store
APIs. All paths in this table are in `vendor/_checkouts/wallpaperengine-mac-renderer`.

| Topic | Finding | Where |
|---|---|---|
| Network access in engine code | None. No sockets, HTTP client, update check or telemetry in any file that is compiled in the scene-only build. The only `<sys/socket.h>` include is in the Wayland mouse driver, which is not compiled | `src/WallpaperEngine/Input/Drivers/WaylandMouseInput.cpp:9` (not built) |
| Network access at configure time | A full (non scene-only) configure downloads CEF. With `-DWPENGINE_SCENE_ONLY=ON` the block is skipped. **Ran:** the configure log contains no download | `CMakeLists.txt:65-163`, `CMakeModules/DownloadCEF.cmake:24-38` |
| Network through web wallpapers | CEF code (custom scheme handler, mock keychain switch, temp cache directory) exists in the tree but is excluded from the scene-only build; web items fail with "Web wallpapers are not supported in the scene-only renderer" | `src/WallpaperEngine/WebBrowser/` (not built), `Render/CWallpaper.cpp:429-432` |
| Network through libmpv | libmpv can open URLs and, in a default Homebrew install, run its `yt-dlp` hook. The engine only ever passes it a canonical file path inside a mounted folder or an in-memory stream, sets `config=no`, and libmpv is not installed here, so the path fails at `dlopen` | `VideoPlayback/MPV/GLPlayer.cpp:213-225`, `:269-281`, `Render/Wallpapers/CVideo.cpp:19-27`, `VideoPlayback/MPV/DynamicAPI.h:29-35` |
| Process spawning | None (`fork`, `exec*`, `posix_spawn`, `popen`, `system`, `NSTask`: no matches). The word "subprocess" appears only for CEF helpers, not built | `src/main.cpp:25-40` (argument check only) |
| Dynamic loading | One `dlopen` of the libmpv path fixed at configure time | `VideoPlayback/MPV/DynamicAPI.h:29` |
| Credentials, cookies, keychain | None. "cookie" matches are the mpv stream-callback parameter name; the CEF `use-mock-keychain` switch is not built | `VideoPlayback/MPV/MemoryStreamProtocol.cpp:10-42`, `WebBrowser/CEF/BrowserApp.cpp:43-44` (not built) |
| Steam client files | No Steamworks library, no VDF or ACF parsing. The engine only probes four Linux-layout folders under `$HOME` (`.steam/steam`, `.local/share/Steam`, the Flatpak and Snap variants) with `exists()`. None is the macOS Steam folder, and none exists here (checked). They are consulted when `--assets-dir` is absent, when the item is given as a bare id without `/`, or when `--playlist` is used; `--playlist` additionally reads `wallpaper_engine/config.json` from those Linux folders | `src/Steam/FileSystem/FileSystem.cpp:9-21`, `:39-69`; `Application/ApplicationContext.cpp:60-67`, `:164-220`, `:766-799` |
| Reads outside the item and assets | The current working directory is mounted as an extra asset root, last in the search order, so a scene can read any file under the directory the process was started in. Directory mounts are confined with a canonical-path prefix test (a string prefix, so `/x/item` also admits `/x/item-other`) | `Application/WallpaperApplication.cpp:325-328`, `FileSystem/Adapters/Directory.cpp:12-30`, `:56-64` |
| Writes | Only to paths named on the command line: `--record-dir` (PNG), `--record-raw` (file or FIFO, `O_CREAT\|O_TRUNC`), `--screenshot`, `--dump-passes`; plus `$WPENGINE_DUMP_FAILED_SHADERS` if that variable is set. Nothing is written to the home folder, to caches or to the item | `WallpaperApplication.cpp:86`, `:1024-1028`, `:1057`, `:1414`; `Render/Objects/Effects/CPass.cpp:121-147`; `Render/Shaders/GLSLContext.cpp:25-33` |
| System wallpaper store | Not touched. The only root-window code is X11 (`_XROOTPMAP_ID`), not built. On macOS the only AppKit call sets the activation policy to "prohibited" so that no Dock icon appears while recording | `Render/Drivers/Output/X11Output.cpp:232-241` (not built), `Render/Drivers/MacOSProcessPolicy.mm:5-7` |
| SceneScript sandbox | QuickJS context with the engine's own objects only (`engine`, `input`, `thisScene`, `console`, `shared`, `WEMath`, `WEColor`). The module loader resolves two built-in modules and nothing from disk. **Ran:** the build log shows `QJS_BUILD_LIBC: OFF`, so the `std` and `os` modules (file and process access) are not even compiled | `Scripting/ScriptEngine.cpp:73-84`, `:205-249` |
| Audio | SDL opens the default output device at start even with `--silent` (the upstream fix `1a856e8` is not in the port). No capture: the audio recorder in this build is the empty base class | `Audio/Drivers/SDLAudioDriver.cpp:82-104`, `WallpaperApplication.cpp:1092-1101` |
| Build tooling | `tools/run-over-all-backgrounds.sh` iterates `~/.steam/steam/...` and runs the binary on every item. Not run. `tools/reversing/` holds a Visual Studio project and a RenderDoc capture. Not used | `tools/` |
| Unknown options | `parse_known_args` silently ignores options it does not know, so a misspelt flag is not reported | `ApplicationContext.cpp:707` |

Behaviour that must not run on the owner's machine: none was found in the scene-only build. The
rules I applied anyway, and that the harness should keep: always pass `--assets-dir` and an item path
containing `/` (no Steam folder probing), never pass `--playlist`, start the process in an empty
working directory, never run it without `--record-dir` or `--record-raw` (the other modes show a
window), and do not install mpv.

## 5. Build (ran)

Installed with Homebrew (bottles, no dependencies pulled in): **glfw 3.5.1** (Zlib licence),
**glew 2.3.1** (BSD-3-Clause), **glm 1.0.3** (MIT). Already present and used: sdl2, freetype, lz4,
ffmpeg, pkgconf; zlib, OpenGL, GLUT and Cocoa come from the SDK.

**mpv was deliberately not installed.** On this machine `brew deps --missing mpv` lists about 55
formulae, including upgrades of ffmpeg, a second ICU and a replacement of sdl2. The engine needs mpv
only for video-type items (which our agent plays with AVFoundation) and for video textures inside
scenes. The build needs only its four public headers, so I downloaded `client.h`, `render.h`,
`render_gl.h` and `stream_cb.h` (ISC licence) from the mpv tag `v0.40.0` into `$B/mpv-headers/mpv/`
and pointed the build at them. Consequence, by design of the port: a scene that uses a video texture
fails with `Cannot load libmpv for video playback: ...` (read, `DynamicAPI.h:30-34`; not triggered
here). If mpv is installed later at `/opt/homebrew/lib/libmpv.dylib`, the feature starts working
without a rebuild.

```sh
git clone https://github.com/3x-haust/wallpaperengine-mac-renderer vendor/_checkouts/wallpaperengine-mac-renderer
git -C vendor/_checkouts/wallpaperengine-mac-renderer submodule update --init --depth 1   # Catch2 only for tests
S=$PWD/vendor/_checkouts/wallpaperengine-mac-renderer; B=$PWD/vendor/_build/wallpaperengine-mac-renderer
tools/with-build-lock.sh cmake -S $S -B $B/build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DWPENGINE_SCENE_ONLY=ON -DBUILD_TESTING=OFF -DCMAKE_PREFIX_PATH=/opt/homebrew \
  -DMPV_INCLUDE_DIR=$B/mpv-headers -DMPV_LIBRARY_mpv=/opt/homebrew/lib/libmpv.dylib \
  -DENABLE_GLSLANG_BINARIES=OFF -DGLSLANG_TESTS=OFF -DSPIRV_CROSS_CLI=OFF -DSPIRV_CROSS_ENABLE_TESTS=OFF \
  -DCMAKE_CXX_FLAGS=-DGL_SILENCE_DEPRECATION -DCMAKE_OBJCXX_FLAGS=-DGL_SILENCE_DEPRECATION
tools/with-build-lock.sh cmake --build $B/build -j 3            # add --target linux-wallpaperengine to skip the QuickJS tools
```

| Step | Result |
|---|---|
| Configure | 4.4 s, no errors, no download |
| Build, `-j 3` | 205 steps, **58 s** wall (171 s of compile time), exit 0, 8 warnings (kissfft alignment casts, one `sprintf` deprecation, one duplicate-library note), no errors on the first attempt |
| Output | `output/wwb-scene-renderer` (59 KB) and `output/liblinux-wallpaperengine-lib.dylib` (7.3 MB), `lib/libkissfft-float.131.dylib`; links OpenGL, GLUT, Cocoa, GLEW, GLFW, SDL2, FreeType, LZ4, FFmpeg |
| Build type | Must be Release. Every KHR_debug call (`glObjectLabel`, `glPushDebugGroup`, `glDebugMessageCallback`) is behind `#if !NDEBUG`; macOS OpenGL 4.1 does not have them, so a Debug build would call missing functions (read, not run) |
| Bundled tests | The `tests` target does not link in scene-only mode on macOS as shipped (it still names the CEF libraries and omits the macOS source and Cocoa; read). With a 9-line build-file patch (`$B/patches/tests-scene-only-macos.patch`) it built in 66 s and **ran: "All tests passed (23 assertions in 9 test cases)"**. The cases cover coordinate conversions and two property-parser behaviours, not rendering |
| Disk | Peak build directory 72 MB; checkout with submodules 170 MB; kept output 18 MB. Free disk 13 GiB before, 11 to 12 GiB during and after (other team members were building at the same time) |

## 6. What was run, and what it proves

There is no Wallpaper Engine content here. I reused the synthetic item written for the mirage
evaluation (copied to `$B/synthetic/dg-synthetic`: two solid layers with shaders in Wallpaper
Engine's GLSL dialect, one user property, one scripted value) so that both engines are measured on the
same input, and wrote a stand-in assets folder (`$B/synthetic/assets-synthetic`, 12 files of my own:
pass-through shaders and material stubs for the paths the port insists on). Nothing in either folder
comes from Wallpaper Engine.

| Check | Result (ran) |
|---|---|
| `wwb-scene-renderer --help` | Prints the full usage, exit 0, 12 MB resident |
| No arguments | `At least one background ID must be specified. Use ... --help`, exit 1 |
| Item folder missing | `The specified mount cannot be handled by any of the filesystem adapters`, exit 1 |
| Assets folder empty | Exit 1 before any OpenGL context exists, with the list of the 12 missing stock files and "Provide the real Wallpaper Engine assets folder with --assets-dir" |
| Record 60 frames 1280x720 to PNG | Exit 0, 4.9 s, files `frame_00001.png` to `frame_00060.png`, 8-bit RGB |
| Pixel values, frame 60 (t = 2.0 s) | Backdrop (640,100) = (128, 36, 128): identical to the hand calculation and to mirage. Blue follows the clock: 2 at frame 1, 64 at frame 30, 128 at frame 60 |
| Translucent blending | A constant alpha of 0.5 gives (159, 159, 32) at t = 1.0, as computed |
| User property | `--set-property "tilecolor=0 0 1"` logs "Applying override value for tilecolor"; `--list-properties` prints the property with its default and exits 0 without creating a window |
| Item packed as `project.json` + `scene.pkg` | Renders the same pixels as the loose item |
| Shader with HLSL-isms (implicit `vec4` to `vec3`, float `%`, `lerp`, `saturate`, `CAST3`) | Compiles and renders. Float modulo is a real float modulo: frame 34 gives (130, 61, 82) as HLSL semantics predict (an integer modulo would give (96, 27, 48)) |
| Output size 2560x1664, `--scaling fill` | Exact size; cover crop as computed (left edge red 17, right edge 238) |
| Raw stream to a file, to `/dev/null` and to a FIFO read by ffmpeg | Exit 0; the FIFO run produced an H.264 file of 60 frames 1280x720 |
| Off-screen | While recording at 2560x1664 the window server lists two windows for the process, **none on screen**; `lsappinfo` reports `BackgroundOnly` (probe: `$B/probes/winlist`) |
| Bundled tests | 9 cases pass after the build-file patch (section 5) |

### 6.1 Defects and surprises found by running

1. **SceneScript on object properties does not run, and it zeroes the property.** With
   `"alpha": {"script": "export function update(value) { return 0.5; }", "value": 1.0}` the layer
   became fully transparent: the shader received `g_UserAlpha = 0`, and a `console.log` inside
   `init` and `update` printed nothing. Cause, verified with a 20-line probe linked against the
   QuickJS revision the engine pins (`$B/probes/qjs_module_probe.c`): `JS_Eval(...,
   JS_EVAL_TYPE_MODULE)` returns a Promise, the engine then looks for `update` on that Promise
   (`Scripting/ScriptEngine.cpp:555-565`, `:581`, `:602`, `:627`), finds nothing, and writes "null" into the
   value (`:117-119`). Upstream pins the same QuickJS commit and has the same code, so this is not a
   port regression. Text-layer scripts use a different mechanism (`createLayerScript`, a global-scope
   wrapper) that this probe does not cover. The same scene with a plain `"alpha": 0.5` renders
   correctly. To re-check on real content before trusting any scripted scene.
2. **A missing particle file crashes the process.** A scene whose only object references an absent
   `particles/presets/rain.json` logs `Cannot load particle file: ...` and then dies with exit status
   139 (SIGSEGV). A missing image model aborts cleanly (exit 1, the file is named). There is no
   per-layer fail-soft: one missing model stops the whole scene.
3. **Text is not drawn on macOS when the font is not in the item.** The fallback list contains only
   Linux font paths (`Render/Objects/CText.cpp:28-31`); the run logs `CText: no usable system font
   found` and continues with exit 0.
4. **`--scaling fit` and `default` stretch.** At 2560x1664 with a 1280x720 canvas, `fit`, `stretch`
   and `default` produced identical, non-uniformly stretched frames. The port clamps the final UV
   range to 0..1 (`Render/CWallpaper.cpp:335-338`), which removes the letterbox. Only `fill` keeps the
   aspect ratio. For a wallpaper on this panel `fill` is the mode we want anyway.
5. **Object alpha is not in `g_Color4`.** This engine passes colour in `g_Color4` with alpha 1 and
   the object alpha in `g_UserAlpha` / `g_Alpha` (`Effects/CPass.cpp:996-1000`); mirage puts the alpha
   into `g_Color4.a`. The shared synthetic tile shader therefore gives different pixels in the two
   engines. Which convention matches the real stock shaders has to be read from the real `assets`.
6. **The alpha channel of recorded raw frames and of the IOSurface is 0.** Consumers must treat the
   frames as opaque (ffmpeg: `-pix_fmt rgb0`).
7. **The frame limiter also applies while recording.** With the default `--fps 30`, 300 frames take
   11.4 s; with `--fps 240` they take 4.1 s. Pass a high `--fps` for offline rendering.
8. **Memory.** Peak physical footprint for the two-layer synthetic scene: 187 to 197 MB at 1280x720,
   **483 MB for a two-frame still and 530 to 554 MB for a stream at 2560x1664**. The canvas was
   1280x720 in all runs, so the difference comes from buffers sized by the output: the hidden window
   is created with 4x multisampling (`GLFWOpenGLDriver.cpp:45`) and the recorder keeps several
   full-size CPU copies. mirage measured 148 MB for the same scene at the same size. A host build
   would drop the multisampled window buffer and the read-back (saving not measured).
9. **The port shadows seven stock files with its own versions** (`models/util/composelayer.json` and
   six `materials/util/*.json`), because its virtual files are searched before the assets folder
   (`WallpaperApplication.cpp:372-404`, `FileSystem/Container.cpp:27-33`, `:82-96`). With the real
   assets in place, those seven still come from the port.

Throughput on the synthetic scene (it says nothing about real scenes): 300 frames at 2560x1664
including read-back in 4.1 s end to end, and in 2.8 s when the frames go to an IOSurface; a two-frame
PNG still at that size takes 1.8 s end to end; one frame at 1280x720 takes 0.3 s (1.1 s on a cold start).

Not verified here (needs the owner's content and the `assets` folder): TEX textures and compressed
formats, every stock effect, particles, puppets, text with bundled fonts, bloom and the HDR path,
sound, video textures, parallax, camera shake, performance and memory on real scenes.

## 7. How to render one item (what a comparison harness calls)

Inputs: the item folder (contains `project.json` and either `scene.pkg` or loose files), the assets
root (the real Wallpaper Engine `assets` folder), output size, frame rate, duration, output target.

```sh
B=$PWD/vendor/_build/wallpaperengine-mac-renderer
cd "$EMPTY_DIR"                                   # the working directory is mounted as an asset root
$B/build/output/wwb-scene-renderer \
  --window 0x0x2560x1664 --scaling fill --fps 240 \
  --silent --noautomute --no-audio-processing --disable-mouse \
  --assets-dir "$ASSETS" \
  --record-dir "$OUT" --record-fps 30 --record-seconds 2 \
  [--set-property name=value]... \
  "$ITEM"                                         # must contain a '/', otherwise it is looked up as a Workshop id
```

- Output: `$OUT/frame_00001.png` ... `frame_NNNNN.png`, 8-bit RGB, exactly the `--window` size, top row
  first. Frame `n` shows scene time `n / record-fps` seconds; the clock is stepped, not wall time, so
  runs are repeatable. A still at t = 2 s: `--record-fps 1 --record-seconds 2`, take
  `frame_00002.png` (particle simulation then advances in 1 s steps; use a higher rate and take the
  last frame if that matters).
- Raw alternative: `--record-raw <file or FIFO>` instead of `--record-dir` writes tightly packed
  RGBA, top row first, alpha 0, and prints `RECORD_RAW format=rgba width=W height=H fps=F frames=N`
  on stdout first. At 2560x1664 this is 17 MB per frame; a 4 s recording to a file was 2.0 GB. Use a
  FIFO or `/dev/null`.
- No window is shown in either record mode (verified). All other modes (`--screenshot` alone, plain
  preview) call `showWindow()` (`Drivers/Output/GLFWWindowOutput.cpp:17-20`) and were not run.
- Exit status: 0 on success; 1 with a message on stderr for a missing item, missing stock assets, a
  missing model or a scene parse error; 139 on the particle crash above. Shader compile failures of a
  single object are logged (`Failed to setup object N: ...`) and the run continues (read, from the
  author's logs in `.tmp/`; not reproduced here). The harness has to keep stderr.
- Options must be passed as separate arguments; unknown options are ignored silently.
- Useful for diagnosis: `--dump-structure`, `--list-properties`, `--gl-debug`, `--dump-passes <dir>`,
  `--render-debug pass-log|base-only|object=<id>|skip-object=<id>|skip-effect=<id>`.

## 8. Embedding as a scene host

### 8.1 What exists today

One process, one hidden GLFW window, one OpenGL context. No run-time control channel: everything is
set by command-line arguments at start. The scene is rendered into the engine's own framebuffer at
canvas size and then drawn once more ("final blit") into a destination framebuffer, which is the
window back buffer by default and can be changed with
`WallpaperApplication::setDestinationFramebuffer(GLuint)` (`WallpaperApplication.cpp:1554-1560`,
`Render/CWallpaper.cpp:235`, `:346`).

### 8.2 Proof: frames in an IOSurface, read by another process (ran)

Patch `$B/patches/driftglass-iosurface-probe.patch` (142 lines: one new file of 102 lines, 37 lines in
`GLFWOpenGLDriver.cpp`, a build-file change). When `DG_IOSURFACE_PROBE` is set it creates a BGRA
`IOSurface` of the output size, binds it to a rectangle texture with `CGLTexImageIOSurface2D`, wraps
it in a framebuffer object and passes that to `setDestinationFramebuffer`. Built as
`$B/build-probe/output/wwb-scene-renderer` (49 s); the checkout was restored afterwards.

- Same pixels as the PNG path, read from the surface memory rather than through OpenGL, at 1280x720
  and at 2560x1664 with `--scaling fill`: (128, 36, 128) at t = 2 s, tile (255, 128, 0), crop edges 17
  and 238.
- Second process: with `DG_IOSURFACE_PROBE=global` the surface is created with the deprecated global
  flag, and `$B/probes/iosurface_peek <id> ...` in another process looked it up by the id printed on
  the renderer's stdout and read live frames while the renderer ran: surface seed 70, 97, 124 with
  blue 149, 206, 9, exactly the scene clock at those frames. After the renderer exited the lookup
  failed, as it should.
- 300 frames at 2560x1664 in 2.8 s end to end.

Three properties of the surface the agent must handle: rows are bottom-up (OpenGL order), alpha is 0,
and the probe uses a single surface, so a reader can catch a frame mid-draw.

### 8.3 What a real scene host needs

| Change in the engine | Why | Effort |
|---|---|---|
| Host driver in place of the record path: no multisampled window buffer, no swap, no CPU read-back; a pool of two or three surfaces, flipped rows, alpha forced to 1, "frame ready" message per frame | Tear-free frames and several hundred MB less memory | 2 days |
| Surface handover | Our contract says "IOSurface ids". Lookup by id needs the global flag, which worked here on macOS 26.5.2 but has been deprecated since 10.11. The durable route is a Mach port from `IOSurfaceCreateMachPort` sent over XPC or a bootstrap port | 1 to 2 days for the Mach route, 0 for global ids |
| Control channel (JSON lines on stdin): `pause`, `resume`, `unload`/quit, `setProperties`, pointer position | Today only argv. `load` can stay "start a new process per item" (process start to first frame on disk was 0.3 s warm and 1.1 s cold at 1280x720 for the synthetic scene; real scenes will add texture and shader load time). Run-time properties are feasible: values are `DynamicValue` objects with an update call (`WallpaperApplication.cpp:806-812`), but nothing calls it after start | 2 to 3 days |
| Status reporting: load result, frame time, footprint as JSON; turn `sLog.exception` and the particle crash into a reported load error | Contract; today the agent would only see stderr text and an exit status | 1 day |
| Pacing: replace the `usleep` limiter and vsync swap with a timer the agent can retarget | fps cap and pause on occlusion are agent policy | 0.5 day |
| Fixes from section 6.1 needed for real content: property scripts (resolve the module namespace instead of using the Promise), particle-file crash, macOS font fallback through CoreText or bundled fonts | Otherwise scripted scenes, clocks and text are wrong | 2 to 4 days |
| Audio spectrum for audio-reactive scenes | The only capture back end is PulseAudio; on macOS the recorder is the empty base class, so shaders get a zero spectrum. Needs a CoreAudio tap or spectrum data sent by the agent | 2 to 3 days, optional at first |
| Rebase the port delta onto upstream head | 16 commits of fixes | 1 day |

Minimal host (one item per process, IOSurface out, pause and quit on stdin, status line): about
**3 working days**. Host that meets the v1 contract in `docs/02-architecture.md`: about **2 to
2.5 weeks**, before any fidelity work on real scenes.

### 8.4 Alternatives considered

- **Child window.** macOS has no public way to place one process's window inside another's. The host
  could put its own GLFW window at desktop level itself (about 30 lines through
  `glfwGetCocoaWindow`), which is zero-copy and needs no surface handover, but then a GPL process owns
  the desktop window and the agent loses the "one owner of desktop windows" rule. Keep as a fallback.
- **Raw frames over a pipe** (works today, no patch): 17 MB per frame at panel size, about 510 MB/s at
  30 fps through a pipe plus an upload in the agent. Acceptable for the comparison harness, not for
  live wallpaper on an 8 GB machine.
- **Pre-rendering scenes to video**, which is what the port's author does in Workshop Wallpaper
  Bridge. It discards interactivity, scripts, clocks and properties; the owner brief rules out
  replacing scenes by video.

### 8.5 What GPL-3.0 means for the design

- The engine, and every change we make to it (the host driver, the control channel, the fixes), is
  GPL-3.0. It lives in its own executable and its own source directory, with a `PROVENANCE.md`
  naming both repositories and commits. Nothing from it is copied into `WEKit`, the agent or the
  window app, and those never link against it.
- The boundary between the agent and this host is a process boundary with a narrow, documented
  protocol: start arguments, JSON lines, and an `IOSurface`. No shared address space and no shared
  internal data structures. That is the "separate programs" arrangement the licence expects, and it
  is the same split the architecture already prescribes for technical reasons.
- For a tool that never leaves this Mac the licence imposes no further duty; its conditions attach
  to conveying copies. If the application is ever given to anyone, this host must go with its
  complete corresponding source under GPL-3.0 (the port's author does exactly this for his MIT app),
  while the rest of the application can keep another licence as long as the boundary above holds.
- Do not use this engine's source as the reference when writing code for our permissively licensed
  packages. Format readers stay ported from MIT sources, as the architecture file says.
- Linking: the binary links Homebrew FFmpeg (a GPL build) and would load mpv (GPL-2.0-or-later).
  Both are compatible with GPL-3.0; neither can be carried into a non-GPL process.

## 9. Capabilities and gaps

Capabilities (read from the source unless marked ran):

- Scene items from a folder or `scene.pkg` (ran, synthetic package); `gifscene.pkg` is mounted too.
- Image layers with multi-pass materials, effects with their own render targets, composite layers,
  blend modes, colour, alpha, brightness, visibility, parent transforms (ran: solid layers, normal and
  translucent blending, colour, alpha).
- Shader pipeline: Wallpaper Engine dialect, combos and annotations, patched glslang to SPIR-V, to
  GLSL 330 through SPIRV-Cross; implicit conversions and float modulo handled (ran).
- Particle systems (2,300 lines: emitters, operators, turbulence, sprite sheets), text objects through
  FreeType, sound through SDL and FFmpeg, video textures through libmpv (not available in this build).
- Textures: TEXV0005 containers with TEXB0001 to TEXB0004 and animated TEXS0001 to TEXS0003.
- Orthographic camera, parallax, camera shake, bloom, an HDR composite with tonemap (port addition).
- User properties: listing and start-time overrides (ran).
- SceneScript host on QuickJS with `engine`, `input`, `thisScene`, `console`, `shared`, timers, media
  events, `WEMath` and `WEColor` modules (object-property scripts do not work as built, section 6.1).
- Offscreen recording to PNG or raw frames at an exact size with a stepped clock (ran); debugging
  switches for passes, objects and effects.

Gaps:

- Light and volume-light objects: "not supported yet" (`Data/Parsers/ObjectParser.cpp:76-79`).
- No perspective camera and no 3D model scenes; orthographic projection only
  (`Render/Wallpapers/CScene.cpp:34-74`).
- Puppets: mesh versions MDLV0013, 0021 and 0023 only, drawn as a static mesh, no bone animation
  (`Render/Objects/CImage.cpp:458-480`).
- Web and application items: excluded from this build. Video items: need mpv, which is not installed.
- No run-time control at all; one item per process; properties only at start.
- No audio capture on macOS, so audio-reactive scenes see silence; media integration is a stub.
- Opens the audio output device even when silent.
- Scaling modes other than `fill` stretch; no per-layer fail-soft; the defects of section 6.1.
- Upstream's open issues named in the audit (timeline animations, SceneScript modules, text
  transforms, rope particles) apply to the port as well; not re-checked.
- OpenGL: deprecated on macOS, fixed at 4.1, S3TC only; its presence in future macOS releases is not
  guaranteed.

## 10. Recommendation

1. **Build on the port, not on upstream**, at the commit above, with the configure line of section 5.
2. **Use it now as the reference renderer in the comparison harness.** It is the only candidate whose
   lineage is the long-established open implementation, it renders deterministically to files without
   a window, and its command line already takes exactly the inputs the harness has. Run it beside
   mirage on the owner's scenes as soon as the content and the `assets` folder arrive; compare frames
   at fixed times and collect stderr.
3. **Do not make it the primary scene host unless it clearly wins that comparison.** The reasons are
   the OpenGL dependency, three to four times mirage's memory on the same scene, no run-time control,
   the property-script defect, missing lights and perspective, and a fork maintained by one person.
   The embedding itself is not the obstacle: it is proven and costs days, not weeks.
4. If it does win, or as a per-item fallback for scenes the primary engine renders wrongly: implement
   the host of section 8.3 on "upstream head plus rebased port delta", in its own GPL-3.0 directory,
   and fix the three run-time defects first.
5. Never install CEF for it. Install mpv only if real scenes turn out to need video textures, and
   only after checking what `brew install mpv` would upgrade on this machine.

## 11. What is kept on disk

```
vendor/_checkouts/wallpaperengine-mac-renderer/   port at 22e8181, unmodified, submodules shallow (170 MB)
vendor/_checkouts/linux-wallpaperengine/          upstream at a0ddce5, for reading only (23 MB)
vendor/_build/wallpaperengine-mac-renderer/       18 MB in total
  build/output/wwb-scene-renderer                 stock scene-only build (+ liblinux-wallpaperengine-lib.dylib, ../lib/libkissfft*)
  build-probe/output/wwb-scene-renderer           same source + IOSurface probe patch (DG_IOSURFACE_PROBE=1|global)
  patches/                                        driftglass-iosurface-probe.patch, tests-scene-only-macos.patch
  probes/                                         winlist, iosurface_peek, qjs_module_probe (sources and binaries)
  synthetic/                                      synthetic items and stand-in assets (no Wallpaper Engine content), px.py
  mpv-headers/                                    four libmpv public headers, tag v0.40.0
  run/                                            logs and a few sample frames of the runs described above
  *.log                                           configure and build logs
```

Intermediate objects and static libraries were deleted after the build (a rebuild takes one minute).
The QuickJS command-line tools that the default target also produces were deleted. Homebrew packages
installed for this evaluation: glfw 3.5.1, glew 2.3.1, glm 1.0.3. Nothing else was installed.

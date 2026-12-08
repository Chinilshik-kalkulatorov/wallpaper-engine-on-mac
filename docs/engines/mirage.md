# Engine notes: mirage (maxxu123456)

Evaluated 2026-11-18 on the target Mac (Apple M3, 8 GB, macOS 26.5.2, Command Line Tools only,
Swift 6.2.3). Everything marked **ran** was executed here; everything marked **read** is from the
source or the author's documents and was not executed.

## 1. Identity and provenance

| | |
|---|---|
| Repository | https://github.com/maxxu123456/mirage |
| Commit evaluated | `a0c3335a958194a2ebfbd9873eb00da6c8203a2e` (default branch `main`, 2026-09-04) |
| License | MIT, `LICENSE`, "Copyright (c) 2026 Max Xu" |
| Language | Swift (tools 5.9, language mode 5), Metal, JavaScriptCore. No SwiftPM dependencies |
| Native libraries | Homebrew glslang (dylib) and SPIRV-Cross (static), through a system-library shim |
| Size | 56 tracked files, about 18,800 lines; 29 commits, one author, all between 2026-08-28 and 2026-09-04; no tags |
| Checkout | `vendor/_checkouts/mirage` (unmodified; `git status` is clean) |
| Kept build output | `vendor/_build/mirage/` (20 MB, see section 9) |

Not to be confused with laobamac/MirageWallpaper (GPL-3.0, Vulkan), which the audit also lists.

License remarks. The code is MIT and can enter our own packages. The author states (`CLAUDE.md`
section 9) that the renderer's behaviour was derived by studying linux-wallpaperengine (GPL-3.0) and
wallpaper-scene-renderer, with no code copied; I did not compare the sources. glslang is linked
dynamically (Homebrew lists it as BSD-3-Clause AND GPL-3.0-or-later AND MIT AND Apache-2.0),
SPIRV-Cross statically (Apache-2.0 / MIT). The repository ships no Wallpaper Engine assets; its
`Resources/WEAssets` holds three small files written by the author (a copy shader pair and a bloom
model).

## 2. Verdict

A strong candidate, and the cheapest one to embed.

- It builds here from a clean clone in about one minute with Command Line Tools only (no Xcode, no
  Rust), after installing three Homebrew bottles.
- The security audit found no network client, no process spawning, no Steamworks, no credential or
  cookie handling and no access to the system wallpaper store in the code a scene host would use.
- It renders offscreen without a window, both to a PNG (`wetool render`) and, through its public
  API with no source change, into an `IOSurface`-backed Metal texture. Both were run here on a
  synthetic scene and produce the same pixels.
- Not proven: fidelity on real Wallpaper Engine scenes. No content and no `assets` folder exist on
  this Mac, so effects, particles, text, puppets, video textures, sound and bloom were not exercised.
- Main risks: a one-week-old single-author project that has been quiet since 2026-09-04, verified
  by its author on 12 to 25 wallpapers; no 3D model objects; lights stubbed; an eager render-target
  allocation that costs about 66 MB per full-screen 4K layer (measured, section 6).

## 3. Security audit (done before building or running anything)

Method: read the manifest, the build script, both CI workflows and the sources that matter for a
host (`WEKit`, `MirageRender`, `wetool`, and the app's window, library, settings and web view), plus
pattern searches over `Sources`, `Tests`, `scripts`, `.github` and `Package.swift` for network,
process, credential, Steam, file-write and wallpaper-store APIs.

| Topic | Finding | Where |
|---|---|---|
| Network access | None in native code. No `URLSession`, sockets, `Network` framework, update check or telemetry. The only `URLRequest` loads `about:blank` when a web wallpaper is stopped | `Sources/Mirage/WebWallpaperView.swift:202` |
| Network through web wallpapers (app only) | The `WKWebView` host sets the private flags `allowFileAccessFromFileURLs` and `allowUniversalAccessFromFileURLs`, allows media autoplay, and lets the page load any sub-resource or iframe; only main-frame navigation to a remote page is blocked. A web wallpaper can therefore reach the network and read every file under its own folder. Not part of the scene path; we would not reuse this file as is | `WebWallpaperView.swift:61`, `:67-68`, `:96`, `:237-254` |
| Process spawning | None in Swift sources (`Process`, `posix_spawn`, `system`, `NSAppleScript`: no matches). `NSWorkspace` is used for notifications and for "Show in Finder" | `Sources/Mirage/WallpaperController.swift:331-348`, `Sources/Mirage/LibraryView.swift:107` |
| Process spawning in build tooling | `scripts/build-app.sh` runs `swift build`, `otool`, `install_name_tool`, `codesign --sign -`, `mktemp`. Not run here | `scripts/build-app.sh:19-21`, `:64`, `:70`, `:92-104`, `:109-110` |
| Credentials, cookies, keychain | None. No `SecItem`, no keychain, no cookie store, no password or token handling. A `GH_TOKEN` appears only in the release workflow, which runs on GitHub | `.github/workflows/release.yml:86` |
| Steam client files, Steamworks | No Steamworks, no `.vdf` or `.acf` parsing, no Steam binaries. Two hard-coded read-only lookups inside the Steam folder: the `assets` folder (an existence check on `.../assets/shaders`, then file reads below it) and the Workshop content folder (directory listing by the app's library) | `Sources/WEKit/AssetLocator.swift:179-187`, `:190-196`; `Sources/Mirage/Library.swift:81-89` |
| Writes outside its working directory: shader cache | `~/Library/Caches/Mirage/shaders/<sha256>.json`, created when the shader compiler is first used | `Sources/MirageRender/ShaderCompiler.swift:99-102`, `:114`, `:198-201` |
| Writes: sound cache | Clips extracted from `scene.pkg` into `~/Library/Caches/Mirage/audio/<id>/` | `Sources/MirageRender/SoundPlayer.swift:357`, `:366-382` |
| Writes: video textures | An MP4 embedded in a `.tex` is written to the temporary directory as `mirage-video-<uuid>.mp4` and removed afterwards | `Sources/MirageRender/VideoTexture.swift:81-87`, `:108`, `:151` |
| Writes: preferences | Scene scripts get a `localStorage` backed by `UserDefaults.standard` of the hosting process (key `scripts.localStorage.<id>`, at most 256 keys of 64 KiB). The app also stores search paths, assignments and property edits there | `Sources/WEKit/ScriptEngine.swift:108`, `:725-737`; `Sources/Mirage/Library.swift:92`; `Sources/Mirage/WallpaperController.swift:118`, `:128`, `:172`, `:184`; `Sources/Mirage/Settings.swift:56` |
| Writes: output | `wetool render` and `wetool tex` write the PNG path given on the command line | `Sources/wetool/main.swift:40-50` |
| System wallpaper store | Not touched. No `setDesktopImageURL`, no wallpaper plist. The app shows a borderless window at the desktop window level | `Sources/Mirage/WallpaperWindow.swift:17-32` |
| System audio capture | A global Core Audio process tap plus a private aggregate device; macOS asks for the Audio Capture permission. Started only by the app for a scene that reads the spectrum, and by `wetool audio`. **`wetool audio` must not be run on the owner's Mac without his consent; I did not run it** | `Sources/MirageRender/SystemAudioCapture.swift:68-136`, `:310`; `Sources/Mirage/WallpaperWindow.swift:61-64`; `Sources/wetool/main.swift:90-107` |
| Login item | The app can register itself with `SMAppService.mainApp` from its settings | `Sources/Mirage/Settings.swift:59-69` |
| Other system reads (app only) | Window list for the "covered" pause rule (`CGWindowListCopyWindowInfo`, bounds and layer only), idle time, power source | `Sources/Mirage/Settings.swift:75-97` |
| Third-party script execution | Scene scripts run in a `JSContext`. The native bridge exposes logging, timers and the bounded storage above, nothing else: no file, network or process access. There is no execution watchdog, so an endless loop in a wallpaper script hangs the render thread (the author lists this as open item 10) | `Sources/WEKit/ScriptEngine.swift:683-722`; `CLAUDE.md` section 7.5 |
| Hostile input | Parsers bound sizes and counts; path lookups reject `..` | `Sources/WEKit/AssetLocator.swift:126`; `Sources/WEKit/WEPackage.swift:13-16` |
| Manifest | `Package.swift` runs one `fileExists` check to pick the Homebrew prefix and passes `-I`/`-L` as unsafe flags | `Package.swift:7-14` |
| Environment variables | `MIRAGE_RESOURCES` (resource root), `MIRAGE_DEBUG` (pass logging), `MIRAGE_NO_PUPPET` | `Sources/MirageRender/ResourceLocator.swift:7`; `Sources/MirageRender/SceneRenderer.swift:84`, `:1263` |

Decisions taken from the audit:

- `Mirage` (the menu-bar app) was built but **never launched**: it scans the Steam Workshop folder
  and `~/Documents/wallpaper-engine`, restores wallpaper windows and writes preferences, and the
  owner was using the Mac.
- `wetool audio` and `wetool sound` were not run (audio capture prompt; audible output).
- `scripts/build-app.sh` was not run (it bundles and ad-hoc signs an app we do not need).
- All runs used `CFFIXED_USER_HOME=<build dir>/fakehome`, which moves the home directory seen by
  Foundation into the build directory. With it, the shader cache landed under the build directory
  and nothing appeared in the real `~/Library/Caches`, `~/Library/Preferences` or
  `~/Library/Application Support` (checked afterwards). One exception: a single test run with
  only `HOME` changed showed that `HOME` is not honoured, so that run performed the two read-only
  existence checks on the real `~/Library/Application Support/Steam/.../wallpaper_engine/assets/shaders`
  paths. It wrote nothing.

## 4. Build

Installed with Homebrew (bottles, nothing compiled): `glslang 16.6.0`, `spirv-cross 1.4.363.0`,
`spirv-tools 1.4.363.0`, and the automatic dependency `spirv-headers 1.4.363.0`. About 28 MB.

Commands (all through the build lock), **ran**:

```sh
cd <repo>
# all targets, debug: 68 s wall, exit 0, 370 MB scratch
tools/with-build-lock.sh swift build -j 2 \
  --package-path vendor/_checkouts/mirage --scratch-path vendor/_build/mirage/debug
# wetool only, release: 63 s wall, exit 0, 254 MB scratch
tools/with-build-lock.sh swift build -j 2 -c release --product wetool \
  --package-path vendor/_checkouts/mirage --scratch-path vendor/_build/mirage/release
```

Result: `Mirage` (app executable), `wetool` (CLI), libraries `WEKit` and `MirageRender`. No errors.
About 80 warnings: Swift 6 concurrency diagnostics in `SystemAudioCapture.swift` (the package is in
language mode 5, so they are warnings) and linker notes that the Homebrew SPIRV-Cross objects were
built for macOS 26 while the package targets macOS 14. Free disk stayed at 12 to 13 GiB.
The scratch directories were deleted afterwards; the release `wetool` was copied to
`vendor/_build/mirage/bin/wetool`. It needs the Homebrew glslang dylibs and the checkout (it finds
`Resources/WEAssets` through a compiled-in source path, or through `MIRAGE_RESOURCES`).

Tests. `tools/swift-test.sh vendor/_checkouts/mirage` **fails to compile**: the tests import
`XCTest`, and Command Line Tools ship no `XCTest.framework` (`error: no such module 'XCTest'`).
To run them anyway I wrote a small stand-in `XCTest` module (the dozen assertions the tests use and
a runner that discovers `test*` methods through the Objective-C runtime) in an overlay package,
`vendor/_build/mirage/test-overlay`, that depends on the checkout by path and compiles verbatim
copies of the four test files. **Ran**: `Executed 54 tests in 5 classes, 0 failed`. A self-test
mode confirms the stand-in really records failures (8 of 8 deliberate failures). This is not
Apple's XCTest; with Xcode installed the stock `swift test` should be used instead. The tests
cover formats, the shader preprocessor, scripting, geometry and the spectrum analyser; none of
them renders.

## 5. What was run, and what it proves

There is no Wallpaper Engine content here, so I wrote a synthetic item
(`vendor/_build/mirage/synthetic/dg-synthetic`: `project.json`, `scene.json`, two models, two
materials and two shader pairs of my own, in Wallpaper Engine's GLSL dialect, one user property and
one scripted value). It contains nothing from Wallpaper Engine.

| Check | Result (ran) |
|---|---|
| `wetool` with no arguments | Prints `usage: wetool <ls\|info\|tex\|shader\|compile-all\|render\|pipelines\|scripts\|sound\|puppet\|audio> ...`, exit 2. Each subcommand without arguments prints its own usage, exit 1 |
| `wetool info` | Lists the project, the property and both objects |
| `wetool scripts` | `1 scripted values, 1 registered`, `tile.alpha: 1 -> 0.5` (JavaScriptCore runs the script) |
| `wetool compile-all`, `pipelines` | 2 shader variants through GLSL, SPIR-V, MSL and `MTLRenderPipelineState`, 0 failures |
| `wetool render ... --time 2 --size 1280x720` | PNG written, 0.12 s. Pixels match the values computed by hand from the shaders: backdrop (640,100) = (128, 36, 128), blended tile (320,540) = (159, 159, 64) |
| `--property "tilecolor=0 0 1"`, `--time 3` | Tile pixel becomes (32, 96, 223), backdrop blue follows the clock: both as computed |
| `--size 2560x1664 --frames 60` (release) | 1.24 ms per frame wall, 0.58 ms GPU, peak footprint 148 MB for this trivial scene |
| Item packed as `project.json` + `scene.pkg` (own packer, PKGV layout) | Renders byte-identical to the loose item |
| Shader with HLSL-isms (implicit truncation, float `%`, `lerp`, `saturate`) | Compiles after two automatic repairs and renders |
| Scene that needs stock assets, none present | **Exit 0 and a PNG of the clear colour**, with `unresolved: [...]` and per-object diagnostics on stdout |
| Debug and release builds | Same PNG, byte for byte |
| Assets root redirection | With `CFFIXED_USER_HOME=<dir>`, a shader placed in `<dir>/Library/Application Support/Mirage/assets/shaders` is found, also when `assets` is a symlink |
| Embedding probe (section 7) | Same pixels read back from an `IOSurface` |

Two findings from these runs that a comparison harness must know:

1. **The exit status does not signal a broken render.** Missing models, materials, textures or
   particle files are reported on stdout (`unresolved: [...]`, `[id] model not found: ...`) and the
   command still exits 0. The harness has to parse stdout.
2. **Float `%` is repaired as integer modulo.** `ShaderRepair` casts both operands to `int`
   (`CLAUDE.md` section 5). In my probe shader `(g_Time * 4.0) % 2.0` at t = 0.125 evaluated to 0,
   where HLSL's float modulo gives 0.5. Stock or Workshop shaders that use `%` on floats may
   therefore animate differently. To check against real content.

Not verified here (needs the owner's content and the `assets` folder): every stock effect, particles
(`genericparticle`), text layers (need `materials/fonts/basefont.json` from the assets), puppets,
video textures, sound, bloom, parallax, audio reactivity, any performance figure on a real scene.
The author's own figures (`CLAUDE.md` section 3: 6.6 to 51 ms per frame at 3008x1692 on five sample
wallpapers) are his claims.

## 6. Capabilities and gaps

From the source and the author's documents (**read**), unless marked as measured.

Implemented: scene items (`scene.pkg` or loose files) with image layers, effect pass chains with
ping-pong composites and named render targets, blend modes, sprite sheets, user-property bindings
with live edits, parallax, CPU particle systems (ten operators, child systems, ropes and trails),
CoreText text layers, video textures (`TEXB0004`), puppet warp (`.mdl` skinned meshes), bloom,
SceneScript in JavaScriptCore, sound objects, 64-band audio spectrum. Textures: RGBA8, RGB888,
DXT1/3/5 (GPU or CPU fallback), BC7 (GPU), RG88, R8, embedded PNG/JPEG, LZ4. The app also plays video, image,
GIF and web items; those parts are outside a scene host.

Gaps:

- Object kinds are image, particle, sound, text, light and group
  (`Sources/WEKit/SceneModel.swift:139`). There is no 3D model object and the camera is always
  orthographic with an identity view matrix, so 3D scenes will not render.
- Lights are not implemented; `PerformLighting_V1` is stubbed to return black.
- Texture formats RGB565, RG1616F, R16F, RGBA1010102 and the two 16-bit float RGB(A) formats are
  declared in the enum but decode to `unsupportedFormat`
  (`Sources/WEKit/WETexture.swift:402-421`); render targets are always RGBA8 and HDR scenes are not
  handled (`general.hdr` is parsed only).
- Multi-image animated textures upload image 0 only. Script-driven puppet animation and media
  integration (now playing) are stubs. `camerashake`, `camerafade`, `camerapreview` are ignored.
- Shader combos resolve once at load: a property that changes a combo needs a reload.
- Eleven open defects are listed by the author in `CLAUDE.md` section 7.5 (layer ordering with boxed
  text, double scaling of compose layers at display resolution, stale crop after a resolution
  change, a lock held across MSL compiles, unbounded shader memory cache, no script watchdog).
- Memory (**measured**): every image layer allocates two RGBA8 composites at layer size when it is
  built, even a layer with a single pass (`Sources/MirageRender/SceneRenderer.swift:800-806`). A
  synthetic scene with seven full-screen 3840x2160 layers has a peak footprint of 713 MB at native
  resolution and 486 MB with `--display-res` on the 2560x1664 panel, against 148 MB for a one-layer
  scene. That is about 66 MB per full-screen 4K layer, or 34 MB at panel resolution. A 40-layer
  scene could exceed 1 GB on this 8 GB Mac.
- The stock app view is an `MTKView` with automatic drawable resizing, so it presents at the 2x
  backing size, which our resource policy forbids. A host of ours passes its own target size.

## 7. How to render one item

### Command line (what a comparison harness calls). No window is opened.

```sh
CFFIXED_USER_HOME=<sandbox-home> \
<repo>/vendor/_build/mirage/bin/wetool render \
  <item-dir> <out.png> --time <seconds> --size <W>x<H> \
  [--frames <N>] [--display-res] [--property <name>=<value>]... [--hide <id,id>] [--cache-counts]
```

| Input | How it is given |
|---|---|
| Item folder | First argument: the folder that holds `project.json` (and `scene.pkg` or loose files) |
| Assets root | **Not an argument.** `wetool` uses the first existing of `~/Library/Application Support/Steam/steamapps/common/wallpaper_engine/assets`, `~/Library/Application Support/Steam/steamcmd/steamapps/common/wallpaper_engine/assets`, `~/Library/Application Support/Mirage/assets` (each must contain `shaders/`). To point it elsewhere without patching, set `CFFIXED_USER_HOME=<sandbox-home>` and make `<sandbox-home>/Library/Application Support/Mirage/assets` a symlink to the real folder. This also keeps the shader, sound and preference writes inside `<sandbox-home>` |
| Output size | `--size WxH` (default 1920x1080). The scene is cropped to that aspect ("cover"). It renders at its authored resolution and is scaled into the output unless `--display-res` is given, which renders at the output resolution (never upscaled) |
| Time and frame rate | `--time t` is the scene clock of the written frame (default 1). There is no fps option: `--frames N` steps the clock in N equal steps up to `t`, so the simulated rate is N / t. Particles and video textures need several steps before anything shows |
| Output target | One PNG, RGBA8, of the last frame, at exactly `WxH`. With `--frames` above 1 it also prints `setup .. ms, .. ms/frame (.. fps), gpu .. ms` |
| Result reporting | stdout: scene summary, `unresolved: [...]`, diagnostics. Exit 1 only for a missing `project.json`, a missing scene file or a Metal error |

Example that was run here:

```sh
B=<repo>/vendor/_build/mirage
CFFIXED_USER_HOME=$B/fakehome $B/bin/wetool render $B/synthetic/dg-packed $B/synthetic/out/packed-t2.png \
  --time 2 --size 1280x720
```

### API (what a scene host calls). No window, no `MTKView`.

```swift
let project  = try WEProject.load(directory: itemURL)
let locator  = try AssetLocator(project: project, assetsDirectories: [assetsRootURL],
                                fallbackDirectory: ResourceLocator.fallbackAssetsDirectory())
let context  = try RenderContext()                       // default Metal device
let renderer = try SceneRenderer(project: project, locator: locator, context: context,
                                 propertyOverrides: [:], outputSize: (width, height),
                                 scaleToOutput: true)
// per frame; target may be any MTLTexture, including one backed by an IOSurface
renderer.render(into: target, time: seconds, commandBuffer: commandBuffer)
// or: let rgba = try renderer.renderOffscreen(width: w, height: h, time: seconds)   // RGBA8 Data
```

Here the assets root, the size and the clock are explicit arguments. Load problems are in
`renderer.diagnostics`, `renderer.scriptDiagnostics` and `locator.unresolvedPaths`.

## 8. Embedding as a scene host

What the code already offers, mapped to the scene-host contract of `docs/02-architecture.md`:

| Contract | mirage |
|---|---|
| `load(item, assetsRoot, size, scale, fpsCap)` | The three constructors above. `size` is `outputSize`; `scale` is our choice of target pixels; `fpsCap` is the host's own timer, the renderer has no clock |
| `setProperties` | `SceneRenderer.setUserProperties(_:)`, a lock-guarded mailbox drained at the next frame; safe from another thread. Combo-changing properties need a reload |
| `pause` / `resume` | Stop and restart the host's timer and keep the accumulated clock, as `SceneWallpaperView` does (`Sources/Mirage/WallpaperWindow.swift:137-152`) |
| `unload` | Drop the renderer, or end the process (cleaner: the shader memory cache is unbounded) |
| Frames as `IOSurface` | `render(into:time:commandBuffer:)` accepts any target; the present pass builds its pipeline for the target's pixel format (`SceneRenderer.swift:2000-2019`), so a BGRA `IOSurface` texture works unchanged |
| Load result, frame time, footprint | Diagnostics arrays; `MTLCommandBuffer.gpuStartTime/gpuEndTime`; `task_info(TASK_VM_INFO).phys_footprint` in the host |
| Pointer, audio, sound | `renderer.pointerPosition`, `renderer.setAudioSpectrum(left:right:)`, and the public `WallpaperSoundPlayer`; the agent can feed the cursor and, later, a spectrum |

Proof (**ran**). `vendor/_build/mirage/test-overlay/Sources/iosurface-probe/main.swift` (about 150
lines, mine) links `WEKit` and `MirageRender` as library products, creates a 32BGRA `IOSurface`,
wraps it with `makeTexture(descriptor:iosurface:plane:)`, renders through the calls above and reads
the pixels back through the `IOSurface` CPU mapping:

```
$ bin/iosurface-probe-debug render synthetic/dg-synthetic - 1280x720 1 0.5 640,100 320,540
surface id 227, 1280x720 BGRA, ... gpu 0.27 ms/frame, 1 frames, footprint 92 MB
  host pixel (640,100) = (128, 36, 128, 255)
  host pixel (320,540) = (159, 159, 64, 255)        # identical to the wetool PNG
$ ... 2560x1664 60 30
surface id 198, 2560x1664 BGRA, setup 6 ms, 0.86 ms/frame wall (unthrottled), gpu 0.27 ms/frame, 60 frames, footprint 108 MB
```

A point for the contract ("frames arrive as `IOSurface` ids"), also **ran**: a child process calling
`IOSurfaceLookup(id)` gets `nil` for a normally created surface and succeeds only when the surface
was created with the deprecated `IOSurfaceIsGlobal` property. The host-to-agent hand-off should
therefore pass a Mach port (`IOSurfaceCreateMachPort`) or an XPC object, or let the agent create the
surfaces and send them to the host, rather than rely on bare ids.

Options and effort:

1. **Separate scene-host process rendering into `IOSurface`s (recommended).** New code of ours:
   one small executable (argument or socket handling, a pool of two or three surfaces, a frame timer
   at the cap, the command set above, footprint and frame-time reports) and the agent side that sets
   the surface as layer contents. No change to mirage is required. Estimate: 2 to 4 days for a
   working host and agent path, given the probe.
2. Child window: the host could show its own desktop-level window with an `MTKView` (what the app
   does). It works without any surface transport but puts window policy into third-party-facing
   code and presents at the backing size unless the view is reconfigured. Not recommended.
3. Source reuse: because it is MIT Swift, parts could move into our packages later. Note the name
   clash: its library is also called `WEKit` and its CLI `wetool`, the names planned for our own
   package. A process that links both needs SwiftPM module aliasing; the simple route is that the
   scene host links only mirage's modules.

Changes to mirage that I would make as a small local patch set (none blocks option 1):

| Change | Why | Effort |
|---|---|---|
| Allocate layer composites only when a layer has more than one pass or is sampled by another object | Memory on the 8 GB Mac (section 6) | about 1 day with verification |
| Make the shader cache, sound cache and script storage locations injectable (`ShaderCompiler.cacheDirectory` is already a public variable, but the default directory is created before it can be changed) | Keep run-time data under `~/Library/Application Support/Driftglass/`. Until then `CFFIXED_USER_HOME` on the host process does it | half a day |
| Add an assets-root option to `wetool` | Harness convenience; today only the home-directory redirection works | 1 hour |
| Float `%` repair as `mod()` instead of an integer cast, after checking against real shaders | Fidelity | half a day |
| Watchdog: none possible inside JavaScriptCore's public API; the agent must detect a missing frame heartbeat and kill the host | An endless script loop hangs the render thread | in the agent |
| Return a load result instead of exit 0 with warnings | Honest error reporting | half a day |

Other embedding notes: the audio tap needs `NSAudioCaptureUsageDescription`, which a bare command
line host does not have; audio reactivity would need a bundled or plist-embedded host and the
owner's consent (not tested). `SceneRenderer` is not thread-safe apart from the property mailbox;
drive it from one thread.

## 9. Files kept

```
vendor/_checkouts/mirage/                     the clone at a0c3335 (unmodified)
vendor/_build/mirage/bin/wetool               release build of the CLI
vendor/_build/mirage/bin/iosurface-probe-debug   the embedding probe (debug build)
vendor/_build/mirage/bin/mirage-tests-debug   the test runner (debug build)
vendor/_build/mirage/test-overlay/            overlay package: XCTest stand-in, test copies, probe source
vendor/_build/mirage/synthetic/               synthetic items, packer, pixel reader, rendered PNGs
vendor/_build/mirage/fakehome/                the redirected home used for all runs
vendor/_build/mirage/*.log                    build and test logs
```

The SwiftPM scratch directories were removed. To rebuild the tools:

```sh
cd <repo>
tools/with-build-lock.sh swift build -j 2 -c release --product wetool \
  --package-path vendor/_checkouts/mirage --scratch-path vendor/_build/mirage/release
tools/with-build-lock.sh swift build -j 2 --package-path vendor/_build/mirage/test-overlay
CFFIXED_USER_HOME=$PWD/vendor/_build/mirage/fakehome vendor/_build/mirage/test-overlay/.build/debug/mirage-tests
```

## 10. Recommendation

Take mirage into the comparison as the primary MIT candidate and as the default basis for the
scene host: it is the only engine examined that uses our own toolchain (Swift, Metal, SwiftPM on
Command Line Tools), needs no code change to render into an `IOSurface`, and may legally be
modified and merged. Before committing to it, run the owner's real scenes through
`wetool render` against a more mature engine as soon as the content and the `assets` folder exist,
and look first at 3D scenes, lighting, HDR and float or 10-bit textures, float-modulo shaders, and
memory on many-layer scenes. Keep a second engine available for the scenes it cannot draw.

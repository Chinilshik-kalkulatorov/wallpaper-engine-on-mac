# Engine landscape: source-level and safety audit of existing solutions

Date: 2026-11-18. Purpose: decide which scene engine goes into Driftglass's scene host
(`docs/02-architecture.md`, "Scene host"), and whether any ready-made application covers the owner's
whole need (`docs/00-owner-brief.md`, section 3, items 5 and 6).

## 0. Method and limits of this audit

- **Read-only.** No third-party program was installed, built or run for this document. Source was read
  through `raw.githubusercontent.com` at the commits named below, repository facts through the public
  GitHub REST API and Atom feeds, store facts through the public Steam store and news endpoints. Nothing
  was sent that identifies the owner; all requests were anonymous.
- **Local checks that were run** (read-only): `brew list --versions`, `brew deps`, `brew info --json`,
  `xcrun --show-sdk-path`, `xcrun -f metal`, `clang --version`, `df`. Results are quoted where used.
- **Words used below.** "Read" means I read that file at that commit. "Stated" means the authors say so
  and I did not check it. "Estimate" means a number I did not measure. Nothing in this document is a
  measurement of rendering quality: no scene was rendered by me. The only run results cited are those of
  the colleague who built `mirage` here (`docs/engines/mirage.md`).
- Line numbers refer to the pinned commits. Each section gives one base URL; append the path and
  `#L<line>` to open the exact line.
- Counts from the GitHub API (stars, issues) are as of 2026-11-18.

## 1. Result in brief

| Question | Answer |
|---|---|
| Primary engine to embed | **WallpaperMachine's engine core** (`Renderer/Engine` in C++/Objective-C++ on Metal plus the `wm-shader` Rust crate), GPL-3.0, called through its C interface `owe_*` from our own scene host. Not the app, not its Rust "core" and "bridge" crates |
| Fallback | **mirage** (maxxu123456, MIT, Swift and Metal). Already built on this Mac by a colleague, renders into an `IOSurface` texture without a source change, nothing further to install |
| Reference only | The macOS port of linux-wallpaperengine (GPL-3.0, OpenGL 4.1): useful as a second opinion on how a scene should look, not as the embedded engine |
| Not recommended for embedding | PaperFlow (young, small corpus), kirie (a stand-alone AGPL program, heavy build), Loomscreen (needs Xcode 27.2 and Apple's Metal Shader Converter), MirageWallpaper (Vulkan through MoltenVK, needs a 1.9 GB compiler upgrade, repository carries what looks like a copy of Wallpaper Engine's `assets`) |
| Ready-made app that covers the whole need | **No closed app does**, by their own statements. LiveWall's "Workshop" is its own Steam Workshop, not Wallpaper Engine's. The open WallpaperMachine app is the only product whose documented features cover every item on the owner's list, but it does so with its own Steam sign-in (password, Steam Guard, cookies), writes the system wallpaper store by default and updates itself, which conflicts with the owner's standing rules. It was not run |
| Must be installed for the primary | A Rust toolchain 1.99.1 (90 MB download, about 0.6 GB installed, estimate) and three Homebrew formulae (2.6 MB installed). No Xcode |
| Main risk of the primary | Its build without Xcode is derived from reading the build files and has not been tried; the engine presents only to a `CAMetalLayer`, so delivering frames as `IOSurface` needs a small patch of ours in GPL code |
| Main risk of the fallback | Maturity: one author, one week of history, checked by him on 12 to 25 wallpapers; lights are a stub; no 3D model objects |

## 2. WallpaperMachine

Base URL for file references in this section:
`https://github.com/MMFoundation/WallpaperMachine/blob/a27c032953dca2909b270d760d98bc6ba71ae4bd/`

### 2.1 Identity

| | |
|---|---|
| Repository | https://github.com/MMFoundation/WallpaperMachine (its README badges point at `github.com/WallpaperMachine/WallpaperMachine`; the API still answers under `MMFoundation`) |
| Commit read | `a27c032953dca2909b270d760d98bc6ba71ae4bd`, 2026-11-17 18:38 UTC, branch `main` |
| License | GPL-3.0-only (`LICENSE`, `Renderer/Cargo.toml` line 11) |
| Numbers | 1,521 stars, 52 forks, created 2026-09-14, 4,149 files, repository size 51 MB (GitHub API) |
| Releases | v1.13.0 on 2026-11-16; ten releases between 2026-11-03 and 2026-11-16 (https://github.com/MMFoundation/WallpaperMachine/releases.atom) |
| Requirements stated | Apple silicon, macOS 15 or later (`README.md`, `docs/build.md` lines 14-15) |

The project is maintained with heavy use of AI agents: the tree contains `AGENTS.md`, `CLAUDE.md`,
`.claude/skills`, `.agents/skills` and the workflows `claude.yml` and `claude-code-review.yml`, and 117
of 119 issues carry a model label ("Sonnet" 105, "Opus" 6, "Haiku" 6; GitHub API,
https://github.com/MMFoundation/WallpaperMachine/issues?q=is%3Aissue). That explains the release pace and
is a reason to pin a commit rather than follow `main`.

### 2.2 Repository map

Sizes are sums of blob sizes from the Git tree API
(https://api.github.com/repos/MMFoundation/WallpaperMachine/git/trees/main?recursive=1).

| Path | Language | Size | Role |
|---|---|---|---|
| `Renderer/Engine` | C++20 6.2 MB, Objective-C++ 2.5 MB, headers 1.5 MB (575 files, 349 under `src`) | 10.4 MB | **The scene engine**: package reader, scene and material parsers, puppets (skinning, physics, IK, morphs), particles, SceneScript on quickjs-ng, text (FreeType, HarfBuzz, msdfgen), render graph, the Metal renderer (`src/Scene/MetalRender`, of which `MetalRender.mm` alone is 475 KB and 9,325 lines), video textures, the C interface |
| `Renderer/Shader` | Rust 1.8 MB (crate `wm-shader`) | 1.9 MB | **Shader layer**: Wallpaper Engine shader text to Metal Shading Language with reflection, through a vendored `naga`. Exposes a C ABI of thirteen functions (`Renderer/Shader/include/rs_shader.h`) |
| `Renderer/Media`, `Renderer/Sound`, `Renderer/Surface` | C++ and Objective-C++ | 0.9 MB | Container readers (MP4, WebM, Matroska) over VideoToolbox, scene sound decoding, the still preview shown for a scene that cannot be drawn. Linked into the engine |
| `Renderer/Core` | Rust 1.1 MB (crate `wallpaper-core`) | 1.1 MB | **App-side runtime, not engine**: display discovery, the wallpaper `NSWindow`s (`Renderer/Core/src/window.rs`, 64 KB), audio capture, native video, and the Rust wrappers of the `owe_*` functions |
| `Renderer/Bridge` | Rust 3.1 MB (crate `wallpaper-bridge`) | 3.1 MB | **App shell in Rust**: UniFFI surface, actor, configuration store, library scanner, login item, Steam depot decompression |
| `App` | Swift (AppKit shell 0.2 MB, `Services` 3.1 MB in 267 files, SwiftUI `Views` 2.4 MB in 336 files) | about 6 MB of Swift | **App shell**: control panel, Workshop browser, SteamCMD and QR downloaders, updater, telemetry, desktop picture and Spaces handling |
| `Extension`, `Shared` | Swift | 0.4 MB | Lock-screen and screen-saver ExtensionKit extension |
| `ThirdParty` | C, C++, Rust | about 28 MB | Vendored FreeType, HarfBuzz, naga (patched, `ThirdParty/naga/PATCHES.md`), miniaudio, msdfgen, stb, mediaremote-adapter |
| `Tests`, `scripts`, `docs` | Swift, Python, Markdown | 6.5 MB, 1.2 MB, 4 MB | Tests, build and release scripts, very detailed documentation |

### 2.3 How the engine is exposed to Swift

Read in `docs/architecture.md` lines 14-33 and 686-700, `Renderer/Core/build.rs`, `Renderer/Bridge/Cargo.toml`:

```
Swift app  ->  App/Bridge/Generated/WallpaperBridge.swift (UniFFI, generated, 489 KB)
           ->  libwallpaper_bridge.a   (Rust crate wallpaper-bridge)
           ->  wallpaper-core          (Rust: windows, displays, audio, owe_* wrappers via bindgen)
           ->  wescene-renderer        (C++ static library built by CMake from Renderer/Engine)
           ->  libwm_shader.a          (Rust crate wm-shader, C ABI rs_shader_*)
```

The seam that matters for us is one level below the app: the **C interface of the engine**,
`Renderer/Engine/src/Platform/Apple/SceneWallpaperBindings.h` (562 lines, plain C, `extern "C"`).
It maps almost one to one onto our scene-host contract:

| Our contract (`docs/02-architecture.md`) | Engine function (line in `SceneWallpaperBindings.h`) |
|---|---|
| `load(item, assetsRoot, size, scale, fpsCap)` | `owe_scene_wallpaper_new` (47), `_init` (49), `_init_metal(scene, metal_layer, width, height, render_width, render_height, scale)` (60), `_apply_config(scene, source, assets, cache_path, fps, paused, volume, muted, ...)` (81) |
| `setProperties` | `owe_scene_wallpaper_set_property_bool/int32/float/string` (220-232), `project_property_override_json` argument of `_apply_config` |
| `pause/resume`, fps | `owe_scene_wallpaper_set_paused` (93), `_set_target_fps` (92), `_set_render_scale` (95) |
| `unload` | `owe_scene_wallpaper_shutdown` (50), `_delete` (48) |
| load result, health | first-frame and render-failure callbacks (149, 208), `owe_scene_wallpaper_backend_failure_reason` (438), `_surface_health` (396), per-scene counters (537) |
| pre-check without a GPU | `owe_scene_capability_probe(project_file, assets_dir, cache_dir, overrides, &json)` (556): parses a scene, translates its shaders and reports missing files and refusals, "without a display, a GPU or audio output" (540-555) |
| audio response, pointer | `owe_audio_submit_frames` (272), `owe_scene_wallpaper_mouse_input` (212) |

Two facts limit a clean embedding:

1. **Output is a `CAMetalLayer` only.** `_init_metal` takes a layer pointer, and the frame is presented with
   `[impl.layer nextDrawable]` and `presentDrawable:` (`Renderer/Engine/src/Scene/MetalRender/MetalRender.mm`
   lines 8883 and 8954-8956). A search of `MetalRender/*.mm`, `*.hpp` and `SceneWallpaperBindings.mm`
   for `IOSurface` finds nothing. The final composition is already a separate call that takes any
   texture, `encodeComposition(command, drawable.texture, scene, true)` (line 8905), and the same call
   draws the "poster" into "a texture this process owns" (lines 8913-8923). So an `IOSurface` output is a
   local change of a few dozen lines at one place, but it is a change in GPL code that we carry.
2. **The Rust `wallpaper-core` crate is entangled with the app** (it creates the windows). We do not
   need it: the C interface is complete without it.

### 2.4 Build requirements, and whether the engine core builds here without Xcode

The whole application: no. `docs/build.md` line 16 says "A full Xcode selected with `xcode-select` ...
Command Line Tools alone are not enough", plus XcodeGen, Homebrew, Python 3.11 or newer and Rust (lines
17-20). `scripts/build.py` calls `xcodegen generate` (line 192) and `xcodebuild` (line 199), and reads
`xcode-select -p` to set `LIBCLANG_PATH` to the Xcode toolchain (line 79), a path that does not exist
with Command Line Tools.

The offline Metal compiler is needed by exactly one file, `Shared/WallpaperEngineColor.ci.metal`, a
Core Image kernel of the lock-screen extension (`docs/build.md` lines 16 and 486). The engine does not
use it: it compiles Metal Shading Language at run time with `newLibraryWithSource:`
(`MetalRender.mm` lines 798 and 3017), and the tree contains no other `.metal` file. On this Mac
`xcrun -f metal` answers "unable to find utility" (run locally).

The engine core alone: **yes by reading, not tried.** The project itself builds exactly that subset for
its renderer checks, with no Xcode step (`scripts/check_renderer.py` lines 625-627):

```
cargo build -p wm-shader --features ffi --release --locked          # in Renderer/
cmake -S Renderer/Engine -B <build> -DCMAKE_BUILD_TYPE=Release \
      -DRUST_SHADER_FFI=ON -DRUST_SHADER_STATICLIB=Renderer/target/release/libwm_shader.a
cmake --build <build> --target ...
```

What that subset needs:

| Need | Detail | State on this Mac (checked locally 2026-11-18) |
|---|---|---|
| Rust toolchain | Pinned to `1.99.1`, target `aarch64-apple-darwin`, component `rust-src` (`Renderer/rust-toolchain.toml`); edition 2024 (`Renderer/Cargo.toml` line 10). Release 1.99.1 is dated 2026-10-15 (https://static.rust-lang.org/dist/channel-rust-1.99.1.toml) | Not installed (`cargo`, `rustup` not found) |
| C++ compiler | Clang family, C++20, Objective-C++ (`Renderer/Engine/CMakeLists.txt` lines 4-18) | Apple clang 17.0.0 from Command Line Tools |
| CMake, pkg-config | `find_package(PkgConfig REQUIRED)` (line 20) | cmake 3.30.5, ninja 1.12.1, pkgconf 3.0.4 installed |
| Homebrew libraries | `quickjs-ng libpng brotli lz4 nlohmann-json argparse` (`docs/build.md` line 26; `Renderer/Engine/Dependencies/CMakeLists.txt` lines 5-38) | libpng, brotli, lz4 installed; **quickjs-ng, nlohmann-json, argparse missing** |
| System frameworks | Accelerate, AppKit, AudioToolbox, CoreGraphics, CoreMedia, CoreVideo, Foundation, IOSurface, Metal, MetalFX, OpenGL, QuartzCore, VideoToolbox (`Renderer/Core/build.rs` lines 44-58) | Metal, MetalFX, OpenGL present in the Command Line Tools SDK |
| `bindgen`/libclang, UniFFI, XcodeGen, Python 3.11 | Only for `wallpaper-core`, `wallpaper-bridge` and the scripts | Not needed for the subset. (libclang exists at `/Library/Developer/CommandLineTools/usr/lib/libclang.dylib`; `python3` here is 3.10.15, Homebrew `python@3.13` is installed) |

Sizes:

| Item | Size | Source |
|---|---|---|
| Rust 1.99.1 download, minimal profile | 90.4 MB compressed: `rustc` 50.7, `rust-std` 30.7, `cargo` 9.0 (plus `rust-src`, not sized) | `Content-Length` of the three archives named in the channel manifest above |
| Rust 1.99.1 installed | **about 0.6 GB (estimate from the compressed size; not measured)**. The default profile adds documentation and is larger; use `--profile minimal` | estimate |
| Homebrew `rustup` | 4.9 MB bottle, 11.8 MB installed | bottle manifest annotations on ghcr.io |
| Homebrew `quickjs-ng` 0.18.0, `nlohmann-json` 3.12.0, `argparse` 3.2 | 1.0 + 1.5 + 0.1 MB installed | same |
| Source checkout | 51 MB of files (GitHub API `size`), less with a shallow clone | GitHub API |
| Build directory, engine subset | **0.5 to 1.5 GB (estimate; not measured)**: FreeType, HarfBuzz, msdfgen and about 10 MB of C++ in release mode, plus the small `wm-shader` target tree (its only dependency is the vendored `naga`, `Renderer/Shader/Cargo.toml`) | estimate |
| Build directory, full Rust workspace | larger (tokio, UniFFI, bindgen, objc2, image); not needed and not estimated further | `Renderer/Bridge/Cargo.toml` |

Build time on an 8 GB M3 with `-j 3` was not measured. `MetalRender.mm` (475 KB) and
`SceneRuntimeContext.cpp` (275 KB) are single translation units that will each take noticeable memory.

### 2.5 Security-relevant code

Coverage: I read or pattern-searched `App/Services/{Telemetry,GitHub,Steam,Keychain,Network,Workshop,Desktop,Pixiv,Diagnostics,Lifecycle,Automation,SystemMedia}`,
`App/AppDelegate.swift`, `Extension/`, `Renderer/Core/src`, parts of `Renderer/Bridge/src`, and all of
`Renderer/Engine/src`, `Renderer/Media`, `Renderer/Sound`, `Renderer/Surface` (408 files). `App/Views`
was not read apart from five files.

**App shell (none of this is in the engine subset):**

| Topic | Finding | File and line |
|---|---|---|
| Hosts contacted | `www.wallpapermachine.app` (telemetry), `api.github.com` and `github.com` (updates), three public GitHub proxies, `api.steampowered.com`, `steamcommunity.com`, `login.steampowered.com`, `steamcdn-a.akamaihd.net` (SteamCMD packages), `www.pixiv.net` | URL search over the fetched sources; first hits `App/Services/Telemetry/TelemetryClient.swift:19`, `App/Services/GitHub/AppUpdateModels.swift:42` and `:61`, `App/Services/Workshop/WorkshopService.swift:301-302`, `App/Services/Steam/SteamCMDPackages.swift:25` |
| Telemetry, opt-in part | A performance report (Mac model, chip, memory, displays, Workshop ids of wallpapers used, frame statistics) is sent only when "Send performance data" is on; default off | `App/Services/Telemetry/TelemetryPreferences.swift:15`, `TelemetryReport.swift:11-47`, `TelemetryService.swift:80` |
| Telemetry, always-on part | A daily "active" ping (random per-day id, UTC day, app version, source-build flag) is sent "for everyone and with no switch", one minute after launch and then daily | `App/Services/Telemetry/TelemetryActiveCount.swift:28-40`, `:149-154`; endpoint `TelemetryClient.swift:45-47` |
| Update checks | Every six hours. A fresh install defaults to the mode `automatic`, which installs unattended | `App/Services/GitHub/AppUpdatePolicy.swift:11`, `:43`, `:57-61`; stated in `docs/features/updates.md:343` |
| Update transport | When GitHub is unreachable, the manifest and the disk image are fetched through `ghfast.top`, `gh-proxy.com`, `gh.llkk.cc`, described as "untrusted transport" | `App/Services/GitHub/AppUpdateModels.swift:56-62` |
| Update verification | The mounted app must satisfy a code-signing requirement naming the project's Developer ID team before it is installed; the installer strips the quarantine attribute from the new copy | `App/Services/GitHub/AppUpdateInstaller.swift:274-282`, `:155` |
| Steam sign-in 1: SteamCMD | The app shows prompts for "Steam password" and "Steam Guard code" and writes what is typed to SteamCMD's terminal ("The only place a secret goes: the terminal's input, never an argument or a file") | `App/Services/Workshop/WorkshopDownloader.swift:8-9`, `:828-835`, `:1113-1126` |
| SteamCMD session storage | The session files of its private SteamCMD home (`registry.vdf`, `ssfn*`, `config/config.vdf`, `loginusers.vdf`, `local.vdf`) are copied into its own `SteamSession` folder and restored for later runs. These are SteamCMD's files under the app's own folder, not the Steam client's | `App/Services/Workshop/WorkshopDownloader.swift:1326-1340`, `:1530-1556`; `docs/build.md:458-467` |
| Steam sign-in 2: Steam Community | "Your subscriptions" uses a web sign-in whose cookies `steamLoginSecure` and `steamRefresh_steam` are saved as a generic password in the login keychain (service `app.wallpapermachine.steam-community`) and renewed through `login.steampowered.com/jwt/ajaxrefresh` | `App/Services/Workshop/SteamWebSessionStore.swift:17-18`, `:47`; `App/Services/Workshop/WorkshopSource.swift:83-92`; `App/Services/Workshop/WorkshopService.swift:244`, `:299-326` |
| Steam sign-in 3: QR | `IAuthenticationService/BeginAuthSessionViaQR` as platform type "Steam client"; the refresh token is saved in the login keychain (service `app.wallpapermachine.steam-client`). "The token stands in for the password" | `App/Services/Steam/SteamQRSignIn.swift:22-45`; `App/Services/Steam/SteamClientTokenStore.swift:14-19` |
| Downloader, SteamCMD path | SteamCMD is downloaded from Valve's CDN, each package checked against the manifest's SHA-256 and SHA-1; integrity "rests on HTTPS from Valve's host" because the manifest signature cannot be checked. The quarantine attribute is removed from the private copy so that its libraries load. Commands: `+login <account>`, `+workshop_download_item 431960 <id>`, and for the shared assets `+@sSteamCmdForcePlatformType windows` with `+download_depot 431960 <depot>` | `App/Services/Steam/SteamCMDPackages.swift:11-13`, `:25`; `App/Services/Steam/SteamCMDRuntime.swift:115`, `:327-331`; `App/Services/Workshop/WorkshopDownloader.swift:926-937` |
| Downloader, native path | Own Steam connection-manager client, depot manifest and chunk decryption in Swift, decompression (zstd, LZMA, zip) in Rust | `App/Services/Steam/SteamCMConnection.swift`, `SteamContentClient.swift`, `SteamDepotCrypto.swift`, `App/Services/Workshop/NativeWorkshopDownloader.swift:8`, `:148`; `Renderer/Bridge/Cargo.toml:54-59` |
| The real Steam client folder | Default library and assets roots point into it for reading: `~/Library/Application Support/Steam/steamapps/workshop/content/431960` and `.../steamapps/common/wallpaper_engine/assets`. I found no read of the client's token files and no write into the client folder in the files covered | `Renderer/Bridge/src/paths.rs:46`, `:65` |
| System wallpaper, private API | `dlsym` of `_CGSDefaultConnection`, `CGSCopyManagedDisplaySpaces`, `DesktopPictureCopyDisplayForSpace`, `DesktopPictureSetDisplayForSpace`; plus the public `NSWorkspace.setDesktopImageURL` | `App/Services/Desktop/DesktopSpaceWallpaperAPI.swift:34-39`, `:317` |
| System wallpaper store | Reads and **writes** `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist` and signals the system `WallpaperAgent` so that it reloads | `App/Services/Desktop/SystemWallpaperStore.swift:38`, `:61`, `:150`, `:202` |
| Desktop picture default | "Use the wallpaper as the macOS desktop picture" (`PlaybackPreferences.writesDesktopPicture`) is on by default | `docs/features/desktop-picture.md:47` |
| Spaces, private API | `CGSCopySpacesForWindows`, `CGSMoveWindowsToManagedSpace`, `CGSAddWindowsToSpaces`, `CGSRemoveWindowsFromSpaces` | `App/Services/Desktop/WallpaperSpacePinning.swift:428-435`; `WallpaperSpaceMonitor.swift:219-221` |
| Other private calls | `SACLockScreenImmediate` from the private `login.framework`; `responsibility_get_pid_responsible_for_pid`; `coalition_info_resource_usage`; in the extension the private `WallpaperExtensionKit` and `CAContext remoteContextWithOptions:` | `App/Services/Desktop/ScreenLock.swift:10-12`; `OtherAudioMonitor.swift:23`; `App/Services/Diagnostics/CoalitionEnergySource.swift:45-46`; `Extension/WallpaperRuntime.swift:18-19`, `:95-106` |

Against the owner's rules, the application as shipped: asks for the Steam password and Guard code
(forbidden), keeps Steam session material and cookies (a second session beside the client), writes the
system wallpaper store by default (our architecture forbids changing the system wallpaper setting),
updates itself by default, and sends a daily ping that cannot be turned off.

**Engine subset (what we would embed):**

| Topic | Finding | Evidence |
|---|---|---|
| Network | None. No socket, `NSURLSession`, CFNetwork or curl call in `Renderer/Engine/src`, `Renderer/Media`, `Renderer/Sound`, `Renderer/Surface`; the only URL is a googletest repository in a test build file | pattern search over 408 files at the pinned commit; `Renderer/Media/CMakeLists.txt:60` |
| Process spawning | None (`system`, `popen`, `fork`, `exec*`, `posix_spawn`, `dlopen`: no call) | same search |
| File writes | Script `localStorage` in a directory the host names (or memory only when the host passes NULL), a video cache, and the shader cache under the `cache_path` the host passes | `Renderer/Engine/src/Runtime/SceneScriptStorage.cpp:160-170`; `SceneWallpaperBindings.h:113-117`; `Renderer/Engine/src/Scene/Parse/WPVideoCache.cpp:57`, `:113-114`; `SceneWallpaperBindings.h:81-91` |
| Third-party script execution | SceneScript runs in quickjs-ng with an execution deadline (`docs/build.md:29-31`); the script library is the project's own (`Renderer/Engine/src/Scripting/`). I did not review the exposed script API function by function | `Renderer/Engine/src/Scripting/ScriptEngine.cpp` (145 KB, read in outline only) |
| Provenance | The repository states that the project "began on 2026-09-14 from the GPL-2.0-only renderer" and that the code was "rewritten under a clean-room protocol" (`LICENSING.md:28-36`; 115 of the 490 `Renderer/` files I fetched carry a clean-room header). The same tree documents behaviour by addresses inside the Windows program: 220 lines in 54 files cite `wallpaper64.exe` or `sub_14…` functions, for example `SceneWallpaperBindings.h:99-100` ("Levels follow wallpaper64.exe sub_14010DF40") and `Renderer/Engine/src/Type.hpp:75-89`. That is evidence of disassembly of the Windows application, which the Steam Subscriber Agreement forbids to its subscribers (https://store.steampowered.com/subscriber_agreement/english/, section 2.G). For a private, never distributed tool this is their conduct, not ours, and the risk is low; it would matter if Driftglass were ever distributed with this engine | pattern search at the pinned commit |

### 2.6 The project's own compatibility data

| Data | Value | Source |
|---|---|---|
| Stock shaders, whole pipeline to Metal | 158 of 159 programs; the one failure is `shadowcasterfoliage4` (reads an undeclared uniform). A later sweep that includes `volumetricsfront` reports 167 programs compiled, the same one failing | `Renderer/Shader/NOTES.md:611-615`, `:1156-1158` |
| Workshop shaders from the authors' own library | 798 of 813 programs, then 807 of 813 after repairs; 1,665 of 1,680 stages in the dialect sweep. Remaining failures: an undeclared varying, a `#if` the preprocessor refuses, a swizzle on a two-component varying | `Renderer/Shader/NOTES.md:618-622`, `:847-850` |
| Metal compiler acceptance | All 316 stages of the stock programs and all 430 stages of 215 Workshop programs given to it | `Renderer/Shader/NOTES.md:623-625` |
| Translation time | Median 0.4 ms per stock program, 1.0 ms per Workshop program | `Renderer/Shader/NOTES.md:626-627` |
| Scene corpus | "every one of the 91 scenes still draws" in one optimisation check; a 60-scene sweep is mentioned as taking 6 minutes. The corpus is private and not in the repository | `docs/features/scene-rendering.md:2231`; `docs/testing/renderer.md:742`; `docs/testing/wallpaper-corpus.md` |
| Policy for a scene it cannot draw | No partial drawing: the scene is "held" with its last frame or preview picture, and the stage (`unsupported`, `prepare`, `compile`, `frame`, `surface`) and reason are reported | `docs/features/scene-rendering.md:1753-1766` |
| Unsupported by statement | Application wallpapers; "compatibility varies by wallpaper" | `README.md` (FAQ) |

Issue tracker (GitHub API, all 119 issues, 2026-09-30 to 2026-11-17, 3 open): 29 are per-wallpaper
scene reports (title prefix `[Scene]`), 6 `[Web]`, 6 `[Video]`; about 19 concern Steam sign-in, SteamCMD
or Workshop downloads (for example #231 "Cannot connect to Steam Workshop", #228 large downloads
failing, #163 repeated keychain prompts, and three "SteamCMD ... released" breakages #135, #191, #212);
about 17 concern the lock screen, the system wallpaper and Spaces (#197 quitting restores the default
picture, #199 two code paths writing the system wallpaper store, #79 "com.apple.wallpaper.caches taking
up 100GB"); memory was reported once (#66 "app is using 400-500mb"). Nearly all are closed within days.
The recurring trouble is in the parts we would not take (Steam, system wallpaper); the scene reports
show a long tail of individual wallpapers, as with every engine.

### 2.7 Can the engine be embedded, and at what cost

Yes, as a separate scene-host process of ours that links `wescene-renderer` and `libwm_shader.a` and
calls `owe_*`. GPL-3.0 stays inside that host, as `docs/02-architecture.md` requires.

Costs:

1. One toolchain install (Rust 1.99.1) and three small formulae (section 2.4).
2. A build recipe of our own (two commands, section 7), since `scripts/build.py` assumes Xcode.
3. A host of roughly 200 to 400 lines (Swift with a module map for the header, or Objective-C++).
4. A patch for `IOSurface` output at `MetalRender.mm` lines 8883-8956, or, until then, a host that owns a
   `CAMetalLayer`. Our contract says frames arrive as `IOSurface` ids, so the patch is the conforming
   route. Whether a drawable's texture exposes a usable `IOSurface` without a patch was not checked.
5. Tracking upstream: the engine changes daily; a pinned commit plus a recorded patch (`PROVENANCE.md`)
   keeps us independent, at the price of merging by hand when we want a fix.
6. Unknown until measured: memory per scene on 8 GB, and whether the 475 KB translation unit compiles
   comfortably at `-j 3` under memory pressure.

## 3. Other open projects, briefly

### 3.1 PaperFlow (NOOB-3301/LiveWallpaper, MIT)

Base: `https://github.com/NOOB-3301/LiveWallpaper/blob/566acdefae1fe98af4058d303c2b0f7b094ea6b2/`
(`main` on 2026-11-09; 29 stars; release "PaperFlow 7.1.0" on 2026-11-09).

- **Map.** `SceneRenderer/` is one Rust crate, 0.58 MB in 17 files (`engine.rs` 128 KB, `particles.rs`
  106 KB, `shader.rs` 85 KB, `puppet.rs`, `script.rs` on QuickJS through `rquickjs`), rendering with
  Metal through `objc2-metal`; shader path GLSL to `naga` 29 to MSL (`SceneRenderer/Cargo.toml`). The
  app is SwiftPM: a SwiftUI settings app and an AppKit background service (`Package.swift`).
- **Exposure to Swift.** UniFFI; the generated bindings are checked in (`Sources/SceneBridge/SceneRenderer.swift`,
  `Sources/SceneBridge/FFI/scene_rendererFFI.h`). API in `SceneRenderer/src/api.rs`: `Renderer::new(pkg_path)`
  (113), `attach_layer(display_id, layer_ptr, width, height)` taking a `CAMetalLayer` pointer (182),
  `apply_property` (237), `set_fps_cap` (284), and `render_frame(time) -> Vec<u8>` (329), an offscreen
  path that returns pixels in memory.
- **Build.** `rust-toolchain.toml` says `stable`; `scripts/build-scene-renderer.sh` runs `cargo build --release`
  and `build.sh` runs `swift build`; no `xcodebuild`, no offline Metal compiler. The README states
  "macOS 26 with Xcode 26 or matching Command Line Tools, and Rust stable (rustup). No Homebrew libraries
  are needed." 133 packages in `Cargo.lock`. The release profile sets `lto = true` and one codegen unit
  (`SceneRenderer/Cargo.toml`), which is memory-hungry at link time on 8 GB. Needs the same Rust install
  as section 2.4 (about 0.6 GB, estimate).
- **Security.** Renderer: no network or process code (`std::process` appears once, to read the process id,
  `SceneRenderer/src/video.rs:388`). App: a GitHub release check that only opens the release page
  (`Sources/PaperFlow/UpdateChecker.swift:9`, `:49`); a Steam password field and Guard code form whose
  values go to SteamCMD's terminal (`Sources/PaperFlow/SteamWizardView.swift:433-460`, `:498-534`;
  `Sources/PaperFlow/SteamTools.swift:11-14`); an offer to install Rosetta with an administrator prompt
  because it treats SteamCMD as Intel-only (`Sources/PaperFlow/SteamWizardView.swift:377-392`); the lock
  screen works by placing a video into the system's Aerial folder and calls `setDesktopImageURL`
  (`Sources/PaperFlowService/LockScreen.swift:69`, `:445`). No private window-server calls found.
- **Compatibility data.** Web wallpapers are not supported (README, FAQ). The author's log records a
  shader corpus result of "80 ok / 8 fail" and checks on four to about ten of his own scenes; the
  lighting chunk `LightingV1` is his own approximation (`SceneRenderer/NOTES.md`, "Log of inspiration").
  One issue in total.
- **Provenance.** The repository vendored a copy of WallpaperMachine in `RenderService/` until 2026-10-22,
  then deleted it and audited its own files against it (`SceneRenderer/NOTES.md`, "Provenance audit").
- **Verdict.** Embeddable with moderate effort (same `CAMetalLayer` limitation), MIT, but its evidence
  base is the smallest of the Metal engines. Not chosen; worth a second look only if both recommended
  engines fail on the owner's scenes.

### 3.2 kirie (UnhingedSoftware/kirie, AGPL-3.0-or-later)

Base: `https://github.com/UnhingedSoftware/kirie/blob/e6fa67a4860fc512c18373cec02a67579bcb4873/`
(`main` on 2026-10-09; 4 stars; release v0.8.2 on 2026-09-27; no issues).

- **Map.** A Rust workspace of 15 crates, 2.7 MB of Rust: formats, scene, shader (`naga` 30 and `shaderc`),
  render on `wgpu` 30 (Metal on macOS), script (`rquickjs`), video (`ffmpeg-next`), web, platform
  (`crates/kirie-platform/src/macos.rs`), IPC, a launcher and a Steam helper (`Cargo.toml`).
- **Shape.** One command-line program with a control socket, drawing "in one borderless window per
  screen, at the desktop window level" (README, macOS section; `crates/kirie-platform/src/macos.rs:704`).
  Not a library with a frame output; it has a `--screenshot` mode.
- **Build.** Rust stable plus `brew install ffmpeg pkg-config cmake ninja`, then
  `cargo build --release --no-default-features --features web-webview` (README). On this Mac the missing
  pieces are Rust and `shaderc` (32.7 MB installed). The release profile is `lto = "fat"` with one codegen
  unit (`Cargo.toml`), the heaviest link of all candidates.
- **Security.** A self-update command reading the GitHub release feed (`crates/kirie/src/update.rs:3`).
  The Steam helper loads the Steam client's `libsteam_api` and calls `SteamAPI_InitFlat` and `SteamUGC`
  under the Wallpaper Engine app id (`crates/kirie-steam-helper/src/steam.rs:8`, `:34`, `:123`, `:148`,
  `:171`); our architecture excludes a Steamworks session under 431960. The library names searched are
  Linux ones (`steamrt64/libsteam_api.so`).
- **Compatibility data.** Its public list has 10 entries: 6 scenes, 2 web, 1 video marked "works"
  (`site/wallpapers.json`). The README says of macOS: "audio-reactive wallpapers render but do not react".
- **Verdict.** A stand-alone AGPL program, not an embeddable engine; a possible reference renderer in a
  separate process. Not chosen.

### 3.3 Loomscreen (Paradox07127/macos-wallpaperengine, MIT)

Base: `https://github.com/Paradox07127/macos-wallpaperengine/blob/c1844a5e3c0957bb4f6e63e7391d37ff0ca3b639/`
(`main` on 2026-11-16; 72 stars; release 1.0.2 on 2026-11-16).

- **Map.** 3,287 files, 20.5 MB of Swift. `Packages/LiveWallpaperProWPE` is a SwiftPM package (137 Swift
  files, 1.6 MB: scene schema, uniforms, particles, script, text, HLSL rewriter, with vendored FreeType,
  HarfBuzz and msdfgen; `Packages/LiveWallpaperProWPE/Package.swift`). The Metal renderer itself lives in
  the app target `LiveWallpaper/Runtime/Metal` (66 files) inside the Xcode project, with four `.metal`
  files compiled offline. `WPEShaderCompiler/` is a helper that loads Microsoft's DXC and Apple's Metal
  Shader Converter with `dlopen` and produces metallib bytes.
- **Build.** "Xcode 27.2 ... The project uses Xcode's JSON project format, which needs Xcode 27 or later",
  plus the Metal Toolchain component (`docs/en/building.md`, "Requirements"). Real scene shaders need
  DXC v1.9.2609 built from source (an LLVM-sized build) and "Metal Shader Converter 4.0 beta 3", an Apple
  download that is not in the repository (`WPEShaderCompiler/README.md`, "Pinned build inputs").
- **Security.** Sparkle updater with optional system profile (`LiveWallpaper/Infrastructure/Services/SparkleUpdaterController.swift:155-162`;
  `docs/en/privacy.md`). SteamCMD sign-in with password and Guard prompts (`SteamConnector/SteamCMDLogin.swift:95`, `:113-116`).
  It **writes into the user's Steam library**: "Every write Loomscreen makes to the user's Steam library
  goes through here", into `steamapps/workshop/content/431960/<id>/`, `steamapps/common/wallpaper_engine/`
  and `appworkshop_431960.acf` (`SteamConnector/SteamLibraryWriter.swift:3-12`), which our rules forbid.
  Private classes `WallpaperRemoteContextXPC` and `WallpaperSnapshotXPC` in its system-wallpaper extension
  (`SystemWallpaperProvider/PrivateClassFactory.swift:22`, `:43`).
- **Verdict.** Cannot be built here (no Xcode 27.2, no Metal Shader Converter), and its renderer is not a
  package. Useful only as MIT Swift reading material. Not chosen.

### 3.4 MirageWallpaper (laobamac/MirageWallpaper, GPL-3.0)

Base: `https://github.com/laobamac/MirageWallpaper/blob/e66f14b9cffa8129602b3582711f5881df91d159/`
(`main` on 2026-11-08; 787 stars; release v1.1.6 on 2026-11-08; 6 open issues of 48).

- **Map.** `SceneRenderer/` is C++20 on Vulkan through MoltenVK: 2.4 MB of own sources in 139 files and
  51 MB of vendored code (glslang, Eigen, nlohmann-json, quickjs, `rstd`, `wavsen`). It builds a separate
  program `SceneWallpaper` that the app drives with line-delimited JSON on standard input (`README_EN.md`,
  "Rendering Architecture"; `SceneRenderer/Tools/SceneWallpaper/ControlChannel.h`). `Mirage/` is the
  SwiftUI app, `SteamService/` a C# service on SteamKit2, `StandaloneEditor/` a proprietary editor that
  downloads the original Windows program from Steam and runs it under Wine, DXVK and MoltenVK
  (`StandaloneEditor/README.md`).
- **Build of the scene renderer alone.** `scripts/build_all.sh scene` uses CMake presets with Homebrew
  LLVM ("Clang 22 compiler (C++20 modules)"), `vulkan-loader`, `vulkan-headers`, `molten-vk`, `glfw`,
  `freetype`, `fontconfig`, `lz4`, `dav1d`, `glslang`, and builds its own FFmpeg from source
  (`SceneRenderer/scripts/build.sh:101-114`, `:158-162`). No `xcodebuild` for this part. Here: four
  formulae missing (131 MB installed), and Homebrew LLVM is 19.1.7 while the current formula is 23.1.5
  (457 MB bottle, 1.86 GB installed).
- **Security.** Steam sign-in with password, Guard or QR through SteamKit2, refresh token in the keychain
  (`SteamService/SteamSession.cs:125-158`, `:180`; `README_EN.md`, "Highlights"). A built-in shared Steam
  Web API key and an optional third-party browsing proxy `steams.524228.xyz`
  (`Mirage/Mirage Wallpaper/Services/SteamWebAPI.swift:33-34`; `README_EN.md`, "Steam Workshop"). It reads
  the system wallpaper store `com.apple.wallpaper/Store/Index.plist`
  (`Mirage/Mirage Wallpaper/Services/DesktopWallpaperStore.swift:83`).
- **Bundled assets.** The repository contains `assets/` with 79.5 MB in the layout of Wallpaper Engine's
  own `assets` folder: `effects` (1,041 files), `materials` (586), `presets` (880), `shaders` (137,
  including `shaders/HLSL/dx11fallback.frag`), `zcompat/scene/shaders/<workshop id>/` (Git tree API). I
  did not compare the bytes with an original (there is none on this Mac), so this is a strong indication,
  not proof, that Wallpaper Engine's proprietary assets are redistributed there. **We must not take the
  `assets` folder from this repository**: the owner's copy has to come from his own account.
- **Compatibility data.** The README says "Compatibility with Wallpaper Engine scene content is still
  improving". Issue themes: lock screen and desktop-picture fallback (#93, #95), a leftover Steam service
  at 100 % CPU (#78), cache disk use (#77), black scenes (#66), text orientation (#75).
- **Verdict.** A separate renderer process is the right shape, but the cost here is the highest (compiler
  upgrade, MoltenVK layer, FFmpeg build) for an engine with less published evidence than
  WallpaperMachine's. Not chosen.

## 4. The two engines being built by colleagues, from their public source

### 4.1 mirage (maxxu123456/mirage, MIT)

Base: `https://github.com/maxxu123456/mirage/blob/a0c3335a958194a2ebfbd9873eb00da6c8203a2e/`
(`main` on 2026-09-04; 0 stars; no releases; 56 files, 0.8 MB of Swift).

- **Map.** `Sources/WEKit` (formats, shader preprocessor, script engine on the system JavaScriptCore,
  `Sources/WEKit/ScriptEngine.swift:2`), `Sources/MirageRender` (Metal renderer; shaders through glslang
  and SPIRV-Cross to MSL at run time), `Sources/Mirage` (menu-bar app), `Sources/wetool` (command-line
  tool that can render a scene to PNG) (`Package.swift`).
- **Exposure.** A Swift library with the call we want:
  `SceneRenderer.render(into target: MTLTexture, time:, commandBuffer:)` (`Sources/MirageRender/SceneRenderer.swift:1441`)
  and `renderOffscreen(width:height:time:)` (`:2040`). The host supplies the texture, so an
  `IOSurface`-backed one works without a patch; the colleague's notes report that this was run here
  (`docs/engines/mirage.md`, section 2).
- **Build.** SwiftPM only, plus `brew install glslang spirv-cross spirv-tools` (README, "Requirements").
  All three are installed on this Mac now (glslang 16.6.0, spirv-cross and spirv-tools 1.4.363.0;
  `brew list --versions`). No Rust, no Xcode, no offline Metal compiler.
- **Security.** No network client, no process spawning, no keychain, no Steam code in the sources; a login
  item (`Sources/Mirage/Settings.swift:63`) and a desktop-level window (`Sources/Mirage/WallpaperWindow.swift:19`)
  exist only in the app, which we would not use. My pattern search agrees with the fuller review in
  `docs/engines/mirage.md`, section 3.
- **Compatibility data (author's).** "All 243 shader variants used by the 12-wallpaper sample corpus
  compile ... with zero failures"; lights are stubbed ("`PerformLighting_V1` is stubbed to return black");
  media integration missing; multi-image animated textures upload only the first image; combos resolve
  once at load; script-driven puppet animation is inert; HDR bloom chain not implemented (`CLAUDE.md`,
  sections 3 and 7).
- **Assessment.** The cheapest engine to embed and the only one that is MIT, small enough to own (about
  19,000 lines) and already running here. Its weakness is breadth, not shape.

### 4.2 linux-wallpaperengine macOS port (3x-haust/wallpaperengine-mac-renderer, GPL-3.0)

Base: `https://github.com/3x-haust/wallpaperengine-mac-renderer/blob/22e81811c707e8a2d6e7b0f17124a25e36ef7f86/`
(`main` on 2026-09-10; 0 stars; a fork that is 15 commits ahead of and 16 behind
https://github.com/Almamu/linux-wallpaperengine, whose `main` moved last on 2026-10-30 and which has
4,718 stars and 303 open issues; GitHub compare API).

- **Map.** Upstream C++ engine on OpenGL, with the port's changes in 147 files: an OpenGL 4.1 core build
  for Apple silicon, a `WPENGINE_SCENE_ONLY` option that drops X11, Wayland, DBus, PulseAudio and CEF
  (`CMakeLists.txt:16-19`, `:33-56`), offscreen recording (`--record-dir` PNG, `--record-raw` RGBA stream),
  HDR compositing fixes, lazy loading of libmpv (README, "Changes from upstream").
- **Exposure.** A command-line program, `wwb-scene-renderer`. "It renders a Wallpaper Engine scene to
  frames — no window, no desktop integration" (README). Frames leave the process as a raw RGBA stream,
  that is a GPU read-back and a copy per frame; an `IOSurface` path would need a patch in its GLFW driver.
- **Build.** `brew install cmake lz4 sdl2 ffmpeg glfw glew glm mpv freetype`, then CMake (README, "Build");
  nine Git submodules including forks of glslang and SPIRV-Cross (`.gitmodules`). Here, `glfw`, `glew`,
  `glm` and `mpv` are missing; with `mpv`'s dependencies that is 32 formulae, 99 MB of bottles, 363 MB
  installed (bottle manifests on ghcr.io; includes `molten-vk` 87 MB, `icu4c@79` 89 MB, `vulkan-headers`
  42 MB, `shaderc` 33 MB).
- **Risks.** OpenGL is deprecated on macOS; the port is one person's work of July to September 2026 and
  lags upstream; video textures need libmpv at run time.
- **Assessment.** Upstream is the engine with the longest history, so it is valuable as a reference for
  "how should this scene look" during the comparison. As the embedded engine it is the wrong shape for
  our contract (program with a pixel pipe, deprecated graphics API).

## 5. Ready-made applications

The owner's list (brief, section 3, item 6): his existing library, Workshop browsing and downloading,
favourites, collections, per-wallpaper settings, format compatibility. His Windows files do not exist,
so "his library" means the Workshop subscriptions of his Steam account for app 431960.

### 5.1 LiveWall (Steam app 4681350, closed source)

Sources: store API https://store.steampowered.com/api/appdetails?appids=4681350&cc=us&l=english, store
page https://store.steampowered.com/app/4681350/, news feed
https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=4681350, Workshop hub
https://steamcommunity.com/app/4681350/workshop/, discussions https://steamcommunity.com/app/4681350/discussions/.
All fetched 2026-11-18.

| Item | What is stated |
|---|---|
| Name, publisher | "LiveWall Wallpaper for Mac", developer and publisher "DiscoRoflan" |
| Price | **$5.99** (US store, no discount). The earlier audit recorded $3.99; the store API now returns 599 cents |
| Release, platform | 2026-09-16; macOS only, macOS 14 or later, Apple silicon and Intel, 4 GB RAM minimum |
| Types | "Import and run Wallpaper Engine web, video, and Scene wallpapers"; scenes with "particles, clocks, text, scripts, sounds, animated characters, and 3D scenes with cameras"; video MP4, MOV, M4V only (WebM, MKV, AVI are refused, announcement of 2026-10-20) |
| How content is obtained | "Import your existing wallpaper collection into LiveWall." Scenes "rely on built-in effects and resources from Wallpaper Engine's own files on your Mac"; "Without those files the effects are skipped" (announcement of 2026-10-12). No statement anywhere that it downloads Wallpaper Engine Workshop items or Wallpaper Engine's assets |
| Workshop | The store categories list "Steam Workshop" for app 4681350, the text says "your LiveWall Workshop subscriptions", and the app has a publish function ("Every wallpaper you publish now needs an age rating", 2026-10-20). **This is LiveWall's own Workshop, not Wallpaper Engine's.** Its first browse page lists about 30 items; the total was not established |
| Favourites, collections | Yes: "Favorites and collections" (store text; added in 1.1, 2026-10-07) |
| Per-wallpaper properties | Yes: "sliders, switches, colors, dropdowns ... Save and recall named profiles". Known gap: "only simple display conditions are supported so far" (2026-10-20) |
| Update cadence | Four announcements: 1.1 on 2026-10-07, 1.2 on 2026-10-12 (first scene support), 1.2 build 8 on 2026-10-20, 1.3 on 2026-10-24. Nothing since |
| Reviews | The store page shows "All Reviews: No user reviews". The review API endpoint answered with a redirect, so no review text could be read. The discussion board has one topic with two replies |
| Recurring complaints | None can be established: there are no reviews. The vendor's own notes admit a serious past defect: "Earlier versions could rewrite some of a wallpaper's scripts and its project.json on disk, which broke a few wallpapers for good" (2026-10-20) |

Verdict: **LiveWall does not cover the whole need, on its own statements.** It has the library features
(favourites, collections, properties) and claims scene, web and video playback, but it offers no route
to the owner's existing subscriptions: its Workshop is a separate, small catalogue, and Wallpaper Engine
content has to be imported from files that he does not have, with Wallpaper Engine's own assets already
on the Mac. Scene support is five weeks old.

What could not be established without buying and running it: real scene fidelity and memory use on this
Mac; whether its import can read a `steamapps/workshop/content/431960` folder directly; where it looks
for Wallpaper Engine's assets; what network traffic it produces; the size of its Workshop; whether its
Workshop items are re-uploads of other creators' Wallpaper Engine wallpapers.

### 5.2 Vivid Walls (closed source)

Source: vendor guide https://vividwalls-site.pages.dev/guide (fetched 2026-11-18; vendor statements only).
Scenes are "rendered live"; pure video wallpapers supported; Workshop web wallpapers "supported only
partially right now". Content arrives through a free Windows "Companion" over local Wi-Fi, or through
SteamCMD run by the user; there is no Workshop browser. Favourites, collections and playlists are not
mentioned. "Free to download, 3-day trial, then $9.99 once". Apple silicon, macOS 14 or later. Three
queries of the App Store search API (https://itunes.apple.com/search, terms "vivid walls", "vividwalls",
"vivid walls wallpaper engine") did not return it, so I could not confirm its store listing, rating or
update dates. Verdict: does not cover the need (no Workshop browsing, partial web, a Windows PC or manual
SteamCMD for content).

### 5.3 Allure (closed source)

Sources: https://tryallure.co/ and the author's post
https://www.producthunt.com/p/self-promotion/allure-a-native-wallpaper-engine-for-macos-steam-workshop-imports-included
(fetched 2026-11-18; vendor statements only, no replies, no independent review found). Scene, web and
video; "integrated Steam Workshop importing ... through DepotDownloader", "Import through Steam QR
sign-in, an existing Wallpaper Engine library, or local ... files"; "Favorites, search, playlists,
automatic rotation"; collections are not mentioned; per-wallpaper "playback settings, mouse parallax,
positioning, filters"; $5.99 once after a three-day trial; Apple silicon, macOS 14 or later. Verdict:
cannot be said to cover the need: importing is not Workshop browsing, a QR sign-in creates a second
Steam session with a GPL-2.0 downloader inside a closed app, and nothing about it is verifiable.

### 5.4 WallpaperMachine as a ready-made app (open source)

By its documentation it covers every item on the list: library with **Favorites** and **local
collections** (`docs/features/control-panel.md:58-59`), playlists (`docs/features/playlists.md`), a
Workshop browser with **Wallpapers, Collections, Your subscriptions** and downloads
(`docs/features/control-panel.md:59`, `docs/features/workshop-downloads.md`), per-wallpaper properties
(`docs/features/wallpaper-properties.md`), scene, video and web playback (`README.md`); base URL as in
section 2. It is the only product for which that can be said.

It is not proposed as the solution, for three reasons that are the owner's rules, not opinions about its
quality: it reaches his subscriptions only through its own Steam sign-ins (section 2.5); it changes the
system wallpaper and updates itself by default; and he asked for an application of his own, not a wrapper.
It was not installed or run, so its real behaviour on this Mac is unknown. If he ever wants to see the
reference behaviour, the precautions in `docs/01-technical-audit.md` section 6.3 apply.

## 6. Comparison of engines for the scene host

| | WallpaperMachine engine | mirage | linux-wallpaperengine port | PaperFlow | kirie | Loomscreen | MirageWallpaper |
|---|---|---|---|---|---|---|---|
| License | GPL-3.0-only | MIT | GPL-3.0 | MIT | AGPL-3.0-or-later | MIT | GPL-3.0 |
| Engine language, graphics | C++/ObjC++ and Rust, Metal | Swift, Metal | C++, OpenGL 4.1 | Rust, Metal | Rust, wgpu on Metal | Swift, Metal | C++20, Vulkan on MoltenVK |
| Form | Static library with a C interface | Swift library | Command-line program | Static library (UniFFI) | Command-line program with socket | App target in an Xcode project | Separate program, JSON on stdin |
| Frame output today | `CAMetalLayer` | Any `MTLTexture` (so `IOSurface`) | RGBA stream or PNG | `CAMetalLayer`, or pixels in memory | Own window, screenshot | Own views | Own window |
| Builds without Xcode | Yes by reading (not tried) | Yes (run by a colleague) | Yes by reading | Yes by reading | Yes by reading | No | Scene renderer only, by reading |
| To install here | Rust 1.99.1 (about 0.6 GB, estimate) + 2.6 MB of formulae | nothing more | 32 formulae, 363 MB | Rust stable (about 0.6 GB, estimate) | Rust + `shaderc` 33 MB | Xcode 27.2, DXC, Metal Shader Converter | 4 formulae 131 MB + LLVM upgrade 1.86 GB + FFmpeg build |
| Shader path | Own Rust translator over `naga`, run-time MSL | glslang + SPIRV-Cross, run-time MSL | glslang + SPIRV-Cross forks to GLSL | Rewriter + `naga`, run-time MSL | `naga` + `shaderc` | DXC + Metal Shader Converter | glslang to SPIR-V |
| Published evidence | 807/813 Workshop shader programs; 91-scene private corpus; 29 scene reports in 7 weeks, nearly all closed | 243 shader variants of 12 wallpapers | upstream since 2019, 303 open issues | 80 ok / 8 fail shader corpus; a handful of scenes | 10 listed wallpapers | not collected | not collected |
| Network or Steam code inside the engine part | none found | none found | CEF and DBus compiled out by `WPENGINE_SCENE_ONLY` | none found | separate crates (update, Steam helper) | in app and helper | in app and service |
| Activity | daily commits | quiet since 2026-09-04 | quiet since 2026-09-10 | last release 2026-11-09 | last commit 2026-10-09 | last release 2026-11-16 | last release 2026-11-08 |

## 7. Recommendation

The decision stays what `docs/01-technical-audit.md` section 6.3 says: the final ranking comes from the
owner's own scenes. This audit fixes the two engines that go into that comparison and their order.

### 7.1 Primary: WallpaperMachine's engine core in our scene host

Why: the owner's goal is "the highest feasible functional compatibility", and this is the engine with by
far the widest implemented surface and the most published evidence (section 2.6); it has a clean C
interface that matches our contract (section 2.3), a parse-only probe for triaging a whole library, no
network or process code (section 2.5), and it compiles shaders at run time, so the missing offline Metal
compiler does not matter. GPL-3.0 is acceptable for this personal tool and stays inside the host.

Everything to install (the coordinator has to authorise it; nothing was installed by me):

| Package | Size |
|---|---|
| Homebrew `rustup` | 11.8 MB installed |
| Rust toolchain `1.99.1`, profile minimal, target `aarch64-apple-darwin`, component `rust-src` | 90 MB download, about 0.6 GB installed (estimate) |
| Homebrew `quickjs-ng`, `nlohmann-json`, `argparse` | 2.6 MB installed |
| Checkout at commit `a27c032953dca2909b270d760d98bc6ba71ae4bd` | up to 51 MB |
| Build output | 0.5 to 1.5 GB (estimate) |

Steps to a first real scene (all untried; every build command through `tools/with-build-lock.sh`):

1. `brew install rustup quickjs-ng nlohmann-json argparse`; put `$(brew --prefix rustup)/bin` on `PATH`;
   `rustup toolchain install 1.99.1 --profile minimal --target aarch64-apple-darwin --component rust-src`.
2. Clone into `vendor/_checkouts/WallpaperMachine`, check out the pinned commit, write `PROVENANCE.md`.
3. In `Renderer/`: `tools/with-build-lock.sh cargo build -p wm-shader --features ffi --release --locked -j 2`.
   Result: `Renderer/target/release/libwm_shader.a`.
4. Configure with Apple clang and the Homebrew prefixes that `scripts/build.py` would set
   (`CC=/usr/bin/clang`, `CXX=/usr/bin/clang++`, `CMAKE_PREFIX_PATH` with the `opt` roots of `quickjs-ng`,
   `nlohmann-json`, `argparse`, `lz4`, `libpng`, `brotli`, the matching `PKG_CONFIG_PATH`):
   `cmake -S Renderer/Engine -B vendor/_build/wm-engine -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTS=OFF -DRUST_SHADER_FFI=ON -DRUST_SHADER_STATICLIB=<abs>/libwm_shader.a`,
   then `tools/with-build-lock.sh cmake --build vendor/_build/wm-engine --target wescene-renderer -j 3`.
   The project's troubleshooting table says a first configure can fail once after an environment change
   and succeed on retry (`docs/build.md` line 474).
5. Before any GPU work, call `owe_scene_capability_probe` on a scene to get the parse and shader verdict
   as JSON.
6. First picture without a desktop window: either build the project's own `offscreen_scene_probe`
   (`Renderer/Engine/tests/offscreen_scene_probe.mm`, "Draws one imported scene with Native Metal into
   private GPU images: a CAMetalLayer no window owns ... Writes the scene's own render target after every
   frame (`frame-<n>.ppm`)"; it needs `-DBUILD_TESTS=ON`, which fetches googletest), or write our host:
   an unattached `CAMetalLayer`, `owe_scene_wallpaper_new`, `_init`, `_init_metal`, `_apply_config`, wait
   for the first-frame callback, report `owe_scene_wallpaper_backend_failure_reason` on failure.
7. Then the `IOSurface` patch at `MetalRender.mm` lines 8883-8956 and the v1 host protocol.

A real scene needs the owner's `assets` folder and at least one of his scenes, which are not on this Mac
yet. Until then only step 5 on a hand-written scene, or the project's generated scenes ("The generated
scene matrix in `scripts/check_renderer.py` needs no private assets", `docs/testing/wallpaper-corpus.md`;
that script needs Python 3.11 or newer), can be exercised.

Main risk: the build without Xcode has only been derived from the build files. If it fails for a reason
that cannot be fixed in a day, or the engine does not fit the memory budget of this Mac, the fallback
becomes the working engine and this one is retried later. Secondary risks: carrying a patch in fast-moving
GPL code; the provenance note in section 2.5 if distribution is ever considered.

### 7.2 Fallback: mirage

Why: it is already built here, needs nothing installed, renders into an `IOSurface` texture through its
public API, has no network, process or Steam code, and is MIT, so its code may also move into our own
packages and become the base of an in-house renderer (the audit's option "В").

Steps to a first real scene: it is one step behind the owner's content. The colleague's notes
(`docs/engines/mirage.md`) record the build and a synthetic scene rendered to PNG and to an `IOSurface`.
With the `assets` folder and a scene in place: `wetool render <item> out.png --time 2 --size 1280x720`
(README, "Development"), then a host that calls `SceneRenderer.render(into:time:commandBuffer:)` on an
`IOSurface`-backed texture at 30 fps. Nothing further to install; glslang, spirv-cross and spirv-tools are
present.

Main risk: breadth and stamina. One author, 29 commits in one week, silent since 2026-09-04, verified by
him on 12 to 25 wallpapers, no 3D model objects (figures from `docs/engines/mirage.md`, sections 1 and 2);
lights stubbed and script-driven puppet animation inert (`CLAUDE.md`, sections 3 and 7.3, base URL as in
section 4.1).
Every gap found on the owner's scenes becomes our own work.

### 7.3 The linux-wallpaperengine port

Keep the colleague's build as a reference renderer for side-by-side frames during the comparison. Do not
embed it: OpenGL is deprecated on macOS, frames leave it through a pixel pipe, and it costs 363 MB of
Homebrew packages.

## 8. What remains open

1. Does `wescene-renderer` configure and compile with Command Line Tools, Apple clang 17 and `-j 3` on
   8 GB? Not tried.
2. Physical footprint and frame time of the WallpaperMachine engine on real scenes at 2560x1664 and 30 fps.
   The project reports one user complaint of 400 to 500 MB for the whole app (#66) and no figure for the
   engine alone.
3. Can the engine's drawable be shared as an `IOSurface` without a patch? Not checked.
4. How mirage and the WallpaperMachine engine score on the owner's own scenes. No scene or `assets` folder
   is on this Mac.
5. Whether MirageWallpaper's `assets` directory is byte-identical to Wallpaper Engine's. Not compared.
6. LiveWall's real behaviour (section 5.1, last paragraph). Buying it is not needed for the engine
   decision.

## 9. Sources

Repositories (commits as named in each section):

- https://github.com/MMFoundation/WallpaperMachine
- https://github.com/NOOB-3301/LiveWallpaper
- https://github.com/UnhingedSoftware/kirie
- https://github.com/Paradox07127/macos-wallpaperengine
- https://github.com/laobamac/MirageWallpaper
- https://github.com/maxxu123456/mirage
- https://github.com/3x-haust/wallpaperengine-mac-renderer
- https://github.com/Almamu/linux-wallpaperengine

Data endpoints:

- GitHub REST API: `https://api.github.com/repos/<owner>/<repo>`, `/git/trees/<branch>?recursive=1`,
  `/issues?state=all`, `/compare/main...3x-haust:wallpaperengine-mac-renderer:main`
- Atom feeds: `https://github.com/<owner>/<repo>/commits/main.atom`, `/releases.atom`
- Rust channel manifest: https://static.rust-lang.org/dist/channel-rust-1.99.1.toml
- Homebrew bottle manifests: `https://ghcr.io/v2/homebrew/core/<formula>/manifests/<version>`
  (annotations `sh.brew.bottle.size` and `sh.brew.bottle.installed_size`)
- Steam: https://store.steampowered.com/api/appdetails?appids=4681350&cc=us&l=english,
  https://store.steampowered.com/app/4681350/,
  https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=4681350,
  https://steamcommunity.com/app/4681350/workshop/, https://steamcommunity.com/app/4681350/discussions/
- Steam Subscriber Agreement: https://store.steampowered.com/subscriber_agreement/english/
- Vivid Walls: https://vividwalls-site.pages.dev/guide
- Allure: https://tryallure.co/ and the Product Hunt post linked in section 5.3

Project documents referred to: `docs/00-owner-brief.md`, `docs/01-technical-audit.md` (sections 4.3 and
6.3), `docs/02-architecture.md`, `docs/engines/mirage.md`.

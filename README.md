# Wallpaper Engine on Mac (Driftglass)

Driftglass is an independent macOS application that plays **Wallpaper Engine** wallpapers (scenes,
videos and web pages from the Steam Workshop) as live desktop wallpapers on a Mac.

> **Not affiliated.** Driftglass is a personal, unofficial project. It is not made, endorsed or
> supported by the Wallpaper Engine team, Kristjan Skutta, or Valve. "Wallpaper Engine" and "Steam"
> are trademarks of their owners and are used here only to describe what the program is compatible
> with. The built app shows itself as «Wallpaper Engine» in the Dock and in Finder because its
> author uses it in place of the Windows program; it is still this independent program. No code,
> shader, picture or other file of Wallpaper Engine or Valve is in this repository.

## Status

- Version **1.0.0**. Written for and tested on one Mac: Apple M3, 8 GB RAM, macOS 26.5, Command
  Line Tools (Swift 6.2.3), no Xcode.
- The user interface is in **Russian only**.
- The builds are signed with a local self-signed identity made on the build machine. They are
  **not** signed with an Apple Developer ID and **not** notarized. No binary is published here.
- Automated checks at the time of publication (run on the author's Mac, see "Tests"): 2,457 Swift
  tests across seven packages and the bundle self-test of 600 steps, all passing. Some end-to-end
  tests need an awake, unlocked display and can fail on a busy or locked Mac (see `CONTRIBUTING.md`).
- Checks that need a person at the Mac (a real Steam subscription, the Steam library button, a real
  hot-key press, the names in the Dock and the app switcher) have **not** been done for 1.0.0 yet.

## What it does

- **Wallpapers.** Scene wallpapers through two separate scene-host processes (see "Engines"),
  video wallpapers through AVFoundation, web wallpapers through WebKit with network access off by
  default. Wallpaper Engine "application" wallpapers (Windows programs) are not supported.
- **Library.** Imports items from the Steam client's Workshop folder on this Mac, keeps their
  settings, favourites, playlists and per-display choices in its own SQLite library, and can bring
  over a Windows installation's configuration (copied by the user).
- **Window.** A Wallpaper Engine–like window: installed items with filters and sorts, the Workshop
  (public, signed-out pages of steamcommunity.com; subscribing opens the item page in the user's own
  Steam client), properties, presets, playlists, settings, displays.
- **Background agent.** A launchd agent with a menu-bar item; playlists (timer, time of day,
  weekday), pause and mute rules (focus, cover, full screen, other audio, battery), application
  rules, profiles, hot keys, a screensaver, audio response to system audio (asks for macOS's
  system-audio recording permission once).
- **Steam library button (optional, advanced).** A helper, `driftglass-steamrow`, can patch the
  Steam client's cached app info for Wallpaper Engine's entry so that an installed Wallpaper Engine
  row shows a launch button that opens this app. It writes only two files in the Steam folder, only
  while Steam is not running, and keeps backups; it does nothing unless the Wallpaper Engine row is
  installed in Mac Steam. Read `Packages/LibraryKit/README.md` ("SteamRowGate") before using it.

## What you must provide yourself

- A Mac with **macOS 26 or later** on Apple Silicon (the bundle's minimum system is taken from its
  programs; only Apple Silicon was tested).
- **Wallpaper Engine content you are entitled to use.** Driftglass does not include, download or
  unlock any. Workshop items come from your own Steam client (your own subscriptions); the stock
  scenes and the base assets come from your own copy of Wallpaper Engine. The program never asks for
  a Steam password and never downloads Workshop content itself.
- For building: Command Line Tools with Swift 6.2 or later. The full app bundle additionally needs
  the toolchain of the WallpaperMachine engine (Homebrew `cmake`, `ninja`, `rustup`, `quickjs-ng`,
  `nlohmann-json`; see `docs/engines/wallpapermachine.md`) and the static libraries built by
  `tools/static-libs.sh`.

## Repository layout

| Path | What it is | Licence |
|---|---|---|
| `Packages/WEKit` | Readers for Wallpaper Engine's file formats (`project.json`, `PKG`, `TEX`) and the `wetool` CLI | MIT; vendors `bcdec.h` (MIT or Unlicense) |
| `Packages/SceneHostKit` | The scene-host protocol (JSON lines + IOSurfaces), client and viewer | MIT |
| `Packages/SceneHostMirage` | Scene host built on the vendored mirage engine | MIT |
| `vendor/mirage` | mirage by Max Xu, vendored with documented changes | MIT (its own `LICENSE`) |
| `Packages/SceneHostWM` | Scene host that links the WallpaperMachine engine core (fetched at a pinned commit and patched at build time) | **GPL-3.0-only** (its own `LICENSE`) |
| `Packages/WallpaperAgent` | The background agent `driftglass-agent`, `driftglassctl`, the audio helper | MIT |
| `Packages/LibraryKit` | The library store, Steam client reading, Workshop catalogue, `driftglass-library`, `driftglass-steamrow` | MIT |
| `Packages/DriftglassApp` | The window app and its self-test | MIT |
| `tools/` | Build, packaging and verification scripts | MIT |
| `content/test-items` | Small synthetic web wallpapers written for the tests | MIT |
| `docs/` | Architecture overview, the technical audit, engine audits | MIT |

Every package has its own `README.md` (interfaces) and most have `NOTES.md` (measurements and
decisions). Third-party code and its licences are listed in `THIRD_PARTY_NOTICES.md`.

## Engines

Driftglass does not reimplement Wallpaper Engine's renderer in this repository. Scenes are drawn by
one of two open-source engines, each in its own process:

- **WallpaperMachine** (GPL-3.0-only), https://github.com/MMFoundation/WallpaperMachine, pinned in
  `Packages/SceneHostWM/engine/PINNED_COMMIT`, patched by the patches in
  `Packages/SceneHostWM/engine/patches`. The default engine.
- **mirage** (MIT), https://github.com/maxxu123456/mirage, vendored in `vendor/mirage`.

The GPL scene host runs only as a separate executable that talks to the rest over a documented
protocol; nothing of it is linked into the MIT parts.

## Compatibility and limits

- Scene coverage depends on the engines. On the author's library of 391 items: 313 scenes drew a
  picture with no reported issue, 30 videos and 26 web wallpapers played, 20 presets could not be
  shown because their base item was missing, and 1 Windows program was refused. "Drew a picture"
  is a numeric check, not a claim that every scene looks exactly as on Windows.
- Not supported: Windows "application" wallpapers, the scene editor, desktop icon hiding, wallpapers
  per Space, a second interface language, several transition effects. See
  `docs/ARCHITECTURE.md` ("Not supported").
- Web wallpapers run without network access unless the item declares it and the user allows it.

## Build

```sh
# Each package builds on its own (Command Line Tools, no Xcode):
cd Packages/WEKit && swift build
cd Packages/LibraryKit && swift build
cd Packages/WallpaperAgent && swift build
cd Packages/DriftglassApp && swift build

# The whole app bundle (needs the engine toolchain above; builds the engine on first use):
tools/static-libs.sh              # once: static libraries for the scene hosts
tools/build-app.sh                # writes build/Driftglass.app, signed with a local identity
tools/build-app.sh --selftest     # the same, then the bundle's self-test in hidden windows
```

`tools/build-app.sh` signs ad hoc (with a warning) unless you have created a local self-signed
identity with `tools/signing-identity.sh ensure`; that identity lives in its own keychain file in
`vendor/_signing` (git-ignored), changes no trust setting and keeps macOS's audio permission across
rebuilds. `tools/with-build-lock.sh` serialises builds when several run at once.

## Tests

```sh
tools/swift-test.sh Packages/WEKit
tools/swift-test.sh Packages/LibraryKit
tools/swift-test.sh Packages/WallpaperAgent     # ~16 min; opens hidden windows, needs an unlocked display
tools/swift-test.sh Packages/DriftglassApp
tools/verify-all.sh <report-folder>             # every package, the engine check, the bundle self-test
```

Tests use only synthetic fixtures written for them (invented Workshop ids, hand-written pages and
files). No test reads a real Steam folder or a real library, uses the network, or needs a macOS
permission prompt. `tools/real-pass.sh` runs real wallpapers through a built app and needs your own
library; it is optional.

## Examples

`content/test-items` holds small synthetic web wallpapers (property handling, clicks, network
routes, storage and audio) that the tests use and that can be imported as a library to try the app
without any Wallpaper Engine content. See `content/test-items/README.md`.

## Contributing and bugs

See `CONTRIBUTING.md`. Bug reports: use the issue template; never attach Workshop files, your
library or Steam files, and remove user names from paths.

## Licence

The code written for Driftglass is under the MIT licence (`LICENSE`). `Packages/SceneHostWM` is under
GPL-3.0-only because it links the GPL engine. Vendored third-party code keeps its own licence (see
`THIRD_PARTY_NOTICES.md`).

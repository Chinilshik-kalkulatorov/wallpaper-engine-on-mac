# Architecture overview

Driftglass is a set of Swift packages built with the Command Line Tools (no Xcode project). The
detailed interfaces live in each package's `README.md`; this page shows how they fit together.

```
 Driftglass.app (window, Russian UI)            driftglass-agent (launchd, menu-bar item)
   Packages/DriftglassApp                         Packages/WallpaperAgent
   ├─ LibraryKit: SQLite library, Steam  ──────▶  one desktop-level window per display
   │  client reading, Workshop catalogue  socket   ├─ video  (AVFoundation)
   └─ WEKit: project.json / PKG / TEX              ├─ web    (WebKit, item:// scheme, no network by default)
                                                   ├─ image
                                                   └─ scene ─▶ scene host process (protocol v1:
                                                               JSON lines + IOSurfaces, SceneHostKit)
                                                                ├─ driftglass-scenehost-wm     (GPL-3.0-only)
                                                                └─ driftglass-scenehost-mirage (MIT)

 Contents/Helpers, from Packages/LibraryKit:
   driftglass-steamrow   the Steam library row: patch, launcher, and the keeper `watch`
                         (launchd job local.driftglass.steamrow)
   driftglass-steamugc   one-click subscribe through the Steam client's own libsteam_api.dylib
```

- **The window app** (`Packages/DriftglassApp`) owns the library and every user decision. It never
  draws wallpapers; it sends requests to the agent over a Unix socket (`driftglassctl` speaks the
  same protocol, version 2) and installs the agent as a launchd job.
- **The agent** (`Packages/WallpaperAgent`) runs without the window: it shows wallpapers, runs
  playlists and rules, pauses on full-screen apps or battery, answers the menu-bar menu, and keeps
  its state on disk so it can restore it at login.
- **Scene hosts** are separate executables so that an engine crash or the GPL engine never shares a
  process with the rest. The agent picks an engine per scene and falls back to the other one.
- **LibraryKit** reads the Steam client's own Workshop folder and logs through a read gate (it never
  reads login, token or cookie files), imports items into the library, and queries public Workshop
  pages signed out. `SteamRowGate` is the only code that may write below the Steam folder, and it
  writes exactly two files: Wallpaper Engine's entry in `appcache/appinfo.vdf` (only while the
  Steam client is not running) and the launcher script in `steamapps/common/wallpaper_engine`.
- **The row keeper** (`driftglass-steamrow watch`, 1.1.1) looks at the Steam client every 2 s. It
  patches the row again after a Steam update reset it: by default it starts the window, which asks
  the user before it restarts Steam; with the setting «Перезапускать Steam сразу» the window
  restarts Steam at once unless something runs in it; with «Ничего не делать» nobody is asked and
  the row is patched the next time Steam is not running. It waits while Steam updates Wallpaper
  Engine, and it lets the row stand for the wallpapers (Steam shows the app as running while they
  play; Steam's stop button stops them, and Steam quitting does not leave them stopped).
- **The subscribe helper** (`driftglass-steamugc`, 1.1.0) loads the Steam client's own
  `libsteam_api.dylib` from the user's Steam installation after a check of its signature, runs as
  Wallpaper Engine's app through the signed-in client, and only subscribes, unsubscribes and reads
  subscription states. The Steam client downloads; the library imports.
- **WEKit** parses Wallpaper Engine's formats and is shared by the app and the agent.

## Permissions

The only macOS permission the program asks for is system-audio recording (audio response), and
only from the user's own installed agent. Nothing uses the Accessibility API, synthetic input,
global key monitors or event taps; hot keys use `RegisterEventHotKey`, which needs no permission.
Hiding the desktop icons puts the wallpaper windows above the icons; it changes no Finder setting.
The only signing entitlements are `com.apple.security.device.audio-input` (the audio helper) and
`com.apple.security.cs.disable-library-validation` (`driftglass-steamugc`, so that it can load the
Steam client's library).

## Not supported

- Windows "application" wallpapers, the Wallpaper Engine editor, lighting plugins, Wallpaper
  Engine's Android app (no wallpapers are sent to a phone).
- Publishing presets or wallpapers to the Workshop.
- Desktop icon opacity, wallpapers per Space, writing the system desktop or lock-screen picture.
- Wallpaper Engine's private backend features (its server-made Discover rows, message of the day),
  Steam voting, ratings and achievements.
- Most transition effects (only a fade), nested folders, mini mode, playing in a window, a second
  interface language.

## Documents that are not published

The package READMEs, NOTES and code comments often cite `docs/02-architecture.md` (the binding
engineering contract, increment by increment), `docs/PROJECT_LOG.md`, `docs/00-owner-brief.md`,
`docs/01-technical-audit.md`, `docs/03-library-recovery.md` and `docs/handoff/`. Those documents
were written for one person's Mac and library and are not part of this repository (the technical
audit was in 1.0.0 and was taken out in 1.1.1). The package READMEs describe every interface; this overview describes how they fit.
Words like "the owner", "his library" or "his PC" in the package documents refer to the person the
program was first built for.

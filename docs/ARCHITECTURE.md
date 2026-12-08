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
  pages signed out. `SteamRowGate` is the only code that may write into the Steam folder (two
  files, only while Steam is not running).
- **WEKit** parses Wallpaper Engine's formats and is shared by the app and the agent.

## Permissions

The only macOS permission the program asks for is system-audio recording (audio response), and
only from the user's own installed agent. Nothing uses the Accessibility API, synthetic input,
global key monitors or event taps; hot keys use `RegisterEventHotKey`, which needs no permission.

## Not supported

- Windows "application" wallpapers, the Wallpaper Engine editor, lighting plugins, mobile devices.
- Hiding desktop icons, desktop icon opacity, wallpapers per Space, writing the system desktop or
  lock-screen picture.
- Wallpaper Engine's private backend features (its server-made Discover rows, message of the day),
  Steam voting, ratings and achievements.
- Most transition effects (only a fade), nested folders, mini mode, playing in a window, a second
  interface language.

## Documents that are not published

The package READMEs, NOTES and code comments often cite `docs/02-architecture.md` (the binding
engineering contract, increment by increment), `docs/PROJECT_LOG.md`, `docs/00-owner-brief.md` and
`docs/handoff/`. Those documents were written for one person's Mac and library and are not part of
this repository. The package READMEs describe every interface; this overview describes how they fit.
Words like "the owner", "his library" or "his PC" in the package documents refer to the person the
program was first built for.

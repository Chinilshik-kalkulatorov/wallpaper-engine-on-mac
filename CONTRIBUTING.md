# Contributing

Thank you for looking at Driftglass. It is a small personal project; issues and pull requests are
welcome, and replies may take a while.

## Ground rules

- **No Wallpaper Engine or Valve files.** Never commit a Workshop item, a picture, shader, sound or
  any file taken from Wallpaper Engine or Steam, and never put a real Workshop id, Steam id, user
  name or library path into a fixture. Test data is written by hand with invented values.
- **No network in tests.** Parsers get hand-written fixtures; transports have in-memory fakes.
- **No prompts, no input events.** Tests and tools must not make macOS show a permission prompt,
  must not post synthetic mouse or keyboard events, and must not use the Accessibility API. Agents
  started by tests use hidden windows (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`) and a throw-away run-time
  folder.
- **Licences.** Code you add to an MIT package is offered under MIT. `Packages/SceneHostWM` and its
  engine patches are GPL-3.0-only. Code taken from elsewhere needs a permissive licence and a
  `PROVENANCE.md` entry; nothing from the GPL engine may enter the MIT packages.
- **No faked features.** A feature works and is tested, fails with an explicit error, or is absent.

## Building and testing

Swift 6 language mode, Swift Testing (`import Testing`), AppKit; no Xcode is needed.

```sh
tools/swift-test.sh Packages/<Package>      # one package, through the build lock
tools/verify-all.sh <report-folder>         # everything, including the bundle self-test
```

Run compilations through `tools/with-build-lock.sh` (the scripts above do) so parallel builds do not
exhaust memory. Some end-to-end tests of `Packages/WallpaperAgent` capture hidden windows with
ScreenCaptureKit; they fail with "no display" while the display sleeps or the screen is locked.
A few window-model tests use short debounce delays (0.2 s) and can fail under very heavy CPU load;
rerun them on an idle machine before reporting.
Clone into a path without symbolic links (not under `/tmp`, which is a link to `/private/tmp`):
one agent end-to-end test compares a host path literally and fails there.

## Pull requests

- One topic per pull request; describe what changed and how you verified it (commands and counts).
- Keep each package's `README.md` (interfaces) and `NOTES.md` (decisions, measurements) true.
- User-visible text is Russian and lives in the one strings table of the window app
  (`Packages/DriftglassApp/Sources/DriftglassCore/Strings.swift`).

## Reporting bugs

Use the bug report template. Include your macOS version, Mac model, how you built the app, and the
smallest steps that show the problem. Logs from `~/Library/Application Support/Driftglass` may
contain paths with your user name: replace it before attaching. Never attach Workshop items, your
library database or any file from your Steam folder.

Security problems: please open a minimal issue asking for a private contact instead of describing
the problem in public.

# Test wallpapers

Web wallpapers written for the tests of `Packages/WallpaperAgent` and for trying the agent by hand.
They are our own files, not Wallpaper Engine content.

| Folder | What it is for |
|---|---|
| `canvas-properties/` | A canvas animation driven by user properties of every type the agent can set (colour, slider, checkbox, choice with text values, choice with numbers, text). It counts animation frames and timer ticks, follows the pointer, honours `setPaused` and the announced frame rate. |
| `network-routes/` | Tries every way a page has to reach another host and reports what it saw. The target is the user property `target` (default `http://127.0.0.1:9`, where nothing listens). |
| `storage-audio/` | Counts its visits in `localStorage` and registers the audio and media listeners of Wallpaper Engine. |
| `click-probe/` | Shows where it was clicked, in plain colours a picture of the page can be checked for: a blue square of 120 where the button went down (`mousedown`), a white bar 80 below where it came up (`mouseup`), a green square of 60 where the `click` was, and a dark red panel (10 to 40 percent across, 10 to 30 percent down) that turns yellow when a click is dispatched on it. Counts are in the corner and in `window.driftglassTest` (`downs`, `ups`, `clicks`, `panelClicks`, `events`). |

Each page keeps what it observed in `window.driftglassTest`, which the tests read.

The repository's `.gitignore` ignores all of `content/` (owner content). This folder holds no owner
content and must be committed, because the tests of `Packages/WallpaperAgent` read it. Git cannot
re-include a folder whose parent folder is ignored, so the line `content/` has to become `content/*`
followed by `!content/test-items/`.

```sh
driftglassctl set content/test-items/canvas-properties --property speed=4 --property shape=square
driftglassctl set-properties dotcolor="1 0.4 0.1" caption=hello
driftglassctl status
driftglassctl set content/test-items/click-probe     # then click on the desktop
```

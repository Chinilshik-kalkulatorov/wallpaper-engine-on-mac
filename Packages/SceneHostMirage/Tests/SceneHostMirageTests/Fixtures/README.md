# Test fixtures

Small scene items written for the Driftglass tests. Nothing here comes from Wallpaper Engine: the
shaders, models and materials are our own and use Wallpaper Engine's file layout and GLSL dialect.

| Item | What it is for |
|---|---|
| `dg-synthetic` | Backdrop (red = u, green = v, blue = fract(time / 4)) and a half-transparent tile whose colour is the user property `tilecolor` and whose alpha comes from a script |
| `dg-corners` | A red tile near the top-left corner and a blue tile near the bottom-right corner: orientation and channel order |
| `dg-reload` | `dg-synthetic` with the tile's `size` bound to the user property `tilesize`: the engine reads an object's size only while it builds the scene, so this property shows only after a new load |
| `dg-partial` | `dg-synthetic` plus an object whose model is missing: a load that succeeds with one issue |
| `dg-badshader` | A tile whose fragment shader does not compile |
| `dg-storage` | A script that counts its loads in `localStorage` |
| `dg-missing` | Every object needs stock assets that are not there: a load that produces nothing |
| `dg-empty` | A scene without objects |
| `not-a-scene` | A `project.json` of type `video` |
| `dg-parallax` | Camera parallax that follows the pointer at once; the tile has parallax depth 1 |
| `dg-loop` | A script that never returns from its thirteenth call: a hung host |
| `dg-runaway` | `dg-synthetic` with the tile's `color` bound to a script that never returns and keeps allocating (a megabyte of text per turn): a host that grows without end, also while it loads, until something stops it. **Only start it through a client with a memory limit** (`SceneHostClient.Configuration.footprintLimit`): without one it took 25 GB in 28 s on this Mac before the kernel killed it |
| `dg-notmaterial` | `dg-synthetic` with the tile's model pointing at a file that is not a material: the tile is not built and the engine writes no diagnostic |
| `dg-badimage` | `dg-synthetic` with the tile's `"image"` set to the number 123 |
| `dg-video` | One image layer that samples a video texture: `materials/dg_video.tex` is a TEX container (flag 32, video) around a 64x64, 2 s, 30 fps H.264 clip made with `ffmpeg -f lavfi -i testsrc2` (generated, not from Wallpaper Engine) |
| `dg-heavy` | Not used by the tests: the measurement scene of `Packages/SceneHostKit/NOTES.md`, seven full-screen layers authored at 3840x2160 |

The items of increment 10 (HLSL constructs, particle sequences and placement, scripts, textures, keyframe animations, compose layers, puppets, a package named after its scene file, a scene of models) are not files here: `EngineIncrementTenTests.swift` (`Handmade`) writes them into a scratch folder for each test, textures and packages included, and removes them afterwards.

# Third-party code and notices

## In this repository

| Code | Where | Licence | Notes |
|---|---|---|---|
| mirage, by Max Xu | `vendor/mirage` | MIT, `vendor/mirage/LICENSE` | Upstream https://github.com/maxxu123456/mirage at `a0c3335`; changes listed in `vendor/mirage/PROVENANCE.md` and `driftglass-changes.diff` |
| bcdec, by Sergii Kudlai | `Packages/WEKit/Sources/CBCDec/include/bcdec.h` | MIT or The Unlicense, `Packages/WEKit/Sources/CBCDec/LICENSE.bcdec.txt` | Unchanged copy; `Packages/WEKit/PROVENANCE.md` |
| Driftglass scene host for WallpaperMachine | `Packages/SceneHostWM` (sources, build script, engine patches) | GPL-3.0-only, `Packages/SceneHostWM/LICENSE` | Links the GPL engine; see `Packages/SceneHostWM/PROVENANCE.md` |

## Fetched or built when the app bundle is built (not in this repository)

| Component | Licence |
|---|---|
| WallpaperMachine engine core, https://github.com/MMFoundation/WallpaperMachine, commit in `Packages/SceneHostWM/engine/PINNED_COMMIT` | GPL-3.0-only |
| Libraries vendored in that engine: FreeType, HarfBuzz, msdfgen, stb_vorbis, miniaudio, naga | FreeType used under GPL-2.0-or-later; HarfBuzz Old MIT; msdfgen MIT; stb_vorbis and miniaudio public domain or MIT-0; naga MIT or Apache-2.0 |
| Rust crates of the engine's shader translator (pinned by `Cargo.lock`) | Their own licences, mostly MIT or Apache-2.0 |
| Static libraries built by `tools/static-libs.sh` (from the archives and checksums its provenance file lists): quickjs-ng, brotli, lz4, libpng, glslang, SPIRV-Tools, SPIRV-Headers, SPIRV-Cross; headers of nlohmann-json | quickjs-ng MIT; brotli MIT; lz4 BSD-2-Clause; libpng libpng-2.0; glslang BSD-3-Clause AND GPL-3.0-or-later (its Bison-generated parser, with the Bison exception) AND MIT AND Apache-2.0; SPIRV-Tools Apache-2.0; SPIRV-Headers MIT; SPIRV-Cross Apache-2.0 AND MIT AND CC-BY-4.0 AND MIT-Khronos-old; nlohmann-json MIT |

`tools/build-app.sh` copies every one of these licence texts, the engine's `LICENSING.md` and the
provenance files into the bundle at `Contents/Resources/Licenses/`. Anyone who distributes a built
bundle must also offer the corresponding source of the GPL scene host: this repository's
`Packages/SceneHostWM`, the engine at the pinned commit, and the patches.

## Trademarks and content

"Wallpaper Engine" is a trademark of its owners and "Steam" of Valve Corporation. They are used to
say what the program is compatible with; this project is not affiliated with either. No file of
Wallpaper Engine, of Valve, or of any Workshop item is part of this repository.

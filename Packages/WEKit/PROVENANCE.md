# Provenance of Packages/WEKit

Recorded on 2026-11-18. Nothing was installed on the machine for this package.

## 1. Vendored third-party code

### bcdec (software decoder for BC1, BC2, BC3 and BC7 blocks)

| | |
|---|---|
| Origin | https://github.com/iOrange/bcdec, file `bcdec.h` |
| Version | 0.985 (as stated in the header) |
| Commit | `80859ed3b7afb1c527a2a99d70c61457bea72d0c` (committed 2026-09-02) |
| Fetched | 2026-11-18, from `raw.githubusercontent.com` at that commit |
| SHA-256 of `bcdec.h` | `134520764d96f70a27db814173616c89ad85db95fbd3328417c7a8c77e7ca189` |
| License | Dual: MIT (Copyright (c) 2022 Sergii Kudlai) or The Unlicense, at the user's choice |
| License text | `Sources/CBCDec/LICENSE.bcdec.txt` (the `LICENSE` file of the same commit) and the end of `bcdec.h` |
| Where | `Sources/CBCDec/include/bcdec.h` |
| Changes | None. The header is a byte-for-byte copy |
| Used | `bcdec_bc1`, `bcdec_bc2`, `bcdec_bc3`, `bcdec_bc7`, called from `Sources/WEKit/TEXDecode.swift` |

`Sources/CBCDec/bcdec.c` is ours. It contains two lines: `#define BCDEC_IMPLEMENTATION` and the
include of the header.

## 2. Code written in this repository

Everything else in this package was written here: the Swift sources, the tests, the fixtures and the
two scripts in `Scripts/`. No file, function or block of code was copied or translated from another
project. The layouts of the formats are facts taken from the sources below.

### Permissively licensed sources (MIT)

Porting from these with attribution would have been allowed. They were used as layout references;
where our code follows one closely, it is said here.

| Source | Commit | Files read | What was taken |
|---|---|---|---|
| RePKG, https://github.com/notscuffed/repkg, MIT, Copyright (c) 2019 notscuffed | `8005eb271f4cb5b9e375bafa912029a0d67b5eb8` (head of `master` on 2026-11-18) | Compared byte for byte with that commit: `RePKG.Application/Package/PackageReader.cs`, `RePKG.Application/Texture/TexReader.cs`, `TexHeaderReader.cs`, `TexImageContainerReader.cs`, `TexImageReader.cs`, `TexFrameInfoContainerReader.cs`, `RePKG.Core/Texture/Enums/TexFormat.cs`, `TexFlags.cs`, `FreeImageFormat.cs`. Read as audit excerpts without that comparison: `Extensions.cs`, `TexMipmapDecompressor.cs`, `TexToImageConverter.cs`, `MipmapFormat.cs`, `TexMipmapFormatGetter.cs`, `TexImageContainerVersion.cs` | The PKG field order and the offset base; the TEX header fields; the TEXB0001 to TEXB0004 level layouts; the TEXB0004 "MP4" reading with its four fields before a level (`ReadMipmapV4`); the TEXS0001 to TEXS0003 frame tables and the meaning of the six rectangle numbers; the format codes 0, 4, 6, 7, 8, 9; the FreeImage ids; flag bits 1, 2, 4, 32; R8 exported as grey. `PKGArchive.init` and `TEXImage.parseBody` follow the reading order of these files |
| mirage, https://github.com/maxxu123456/mirage, MIT, Copyright (c) 2026 Max Xu | `a0c3335a958194a2ebfbd9873eb00da6c8203a2e` (the checkout in `vendor/_checkouts/mirage`) | `Sources/WEKit/WEPackage.swift`, `WETexture.swift`, `WEProject.swift`, `SceneModel.swift`, and the opening comments of `PuppetModel.swift`, `JSON.swift`, `BlockCompression.swift` | A second reader that agrees with RePKG on PKG, TEX and the TEXB0004 value; the use of `compression_decode_buffer` with `COMPRESSION_LZ4_RAW` for raw LZ4 blocks; `workshopid` as string or number; the property fields `fraction`, `precision`, `condition`; the scene object keys; the order of the MDL sections; the fact that workshop JSON can contain comments and trailing commas |
| PaperFlow, https://github.com/NOOB-3301/LiveWallpaper, MIT, Copyright (c) 2026 NOOB-3301 | `566acdefae1fe98af4058d303c2b0f7b094ea6b2` (fetched 2026-11-18 into the session's scratch folder, not kept) | `Sources/SceneFormat/Tex.swift`, lines 1 to 260 | A third reader that agrees on the TEXB0004 "MP4" reading. `Archive.swift` was downloaded and not read |

### Copyleft sources, read for format facts only

No code from these entered the package.

| Source | License | Files (excerpts under `research/audit-scratch/`) | Facts taken |
|---|---|---|---|
| linux-wallpaperengine, https://github.com/Almamu/linux-wallpaperengine | GPL-3.0 | `TextureParser.cpp`, `Texture.h`, `PackageParser.cpp`, `Package.cpp`, `docs/.../TEXTURE_FORMAT.md` | The same TEXB0004 reading as RePKG; FreeImage ids 35 and 36; flag bits 8 and 0x80000 and their names; the names of format codes 1, 2, 10 to 15 |
| MirageWallpaper, https://github.com/laobamac/MirageWallpaper | GPL-3.0 | `TextureDecoder.cppm`, `TextureDecoder.cpp` | Its corpus counts of TEXB and TEXS versions; the "reserved, skipped" reading of the TEXB0004 value; newer files that declare raw pixels and hold a PNG or JPEG; recognising MP4 and Matroska by their first bytes |
| WallpaperMachine, https://github.com/MMFoundation/WallpaperMachine | GPL-3.0-only | `WPTexImageParser.cpp`, `WPTextureFormats.cpp`, `WPTextureFormats.hpp`, `docs/features/workshop-downloads.md`, `WallpaperImportService.swift` | The variant-record reading of the TEXB0004 value and the patch groups after a level; flag bit 6 as a volume texture with slice counts; the names of format codes 17 to 21; "bytes that are exactly the pixels of a level are pixels"; the shape of a Workshop preset's `project.json` |
| wallpaper-scene-renderer, https://github.com/catsout/wallpaper-scene-renderer | GPL-2.0 | `WPMdlParser.cpp` | The MDL section stamps (MDLV, MDLS, MDAT, MDLA) |
| open-wallpaper-engine, https://github.com/waywallen/open-wallpaper-engine | GPL-2.0-only | `SceneDocument.cpp`, `scenejson.md` | The keys that tell scene object kinds apart, and their order |

The commits of these excerpts were not recorded when the audit fetched them (2026-11-17 and
2026-11-18, from the default branches).

**A caution about WallpaperMachine.** The audit noted that its comments cite functions of the
Windows program. The facts that rest on this source alone are isolated in the code and can be
removed without touching the rest: the reading `TEXImage.TEXB4Reading.variantRecords` with
`VariantRecord` and `VariantPatch` (used only as a fallback), the slice count of volume textures,
and the names of format codes 17 to 21 in `TEXPixelFormat.namedOnly`.

### Official documentation

`docs.wallpaperengine.io` and `help.wallpaperengine.io` (excerpts under `research/audit-scratch/`):
the user property types, the `g_AudioSpectrum...` shader uniforms, `engine.registerAudioBuffers` in
SceneScript, and the shader helper `ConvertTexture0Format` that explains how RG88 and R8 are meant
to be shown.

## 3. System frameworks

Foundation, Compression (raw LZ4), ImageIO and CoreGraphics (embedded image files, PNG export),
Accelerate (vImage, conversion to straight-alpha RGBA), Darwin (`openat`, `mkdirat`, `unlinkat`,
`realpath`). Tests use the Swift Testing framework of the Command Line Tools.

## 4. Test data

There is none on disk. Every fixture is built in memory or in a temporary folder from the layouts
above, by `Tests/WEKitTests/Fixtures.swift` and by `Scripts/make-damaged-corpus.py`. No Wallpaper
Engine file, asset or Workshop item was used or is contained in this package.

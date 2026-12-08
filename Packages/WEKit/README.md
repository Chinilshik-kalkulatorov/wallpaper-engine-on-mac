# WEKit

Reads the file formats of Wallpaper Engine items on macOS: `project.json`, the `PKG` container
(`scene.pkg`, `gifscene.pkg`) and the `TEX` texture container, and gives a static summary of a scene
for compatibility triage. It ships a command-line tool, `wetool`.

**Nothing in this package has been checked against a real Wallpaper Engine file.** The development
machine holds no Wallpaper Engine content. Every layout below comes from open-source readers (see
`PROVENANCE.md`), and every test builds its input from those layouts. The first real items will show
which parts hold; the section "What to check first on real files" lists where to look.

## Contents

| Target | Kind | What it is |
|---|---|---|
| `WEKit` | library | The parsers. Foundation plus system frameworks (Compression, ImageIO, CoreGraphics, Accelerate) |
| `CBCDec` | C library | The vendored single-header block decoder `bcdec`, unmodified |
| `WEToolCore` | library | The commands of `wetool`, callable in-process (the tests use this) |
| `wetool` | executable | The command-line tool |
| `WEKitTests` | tests | 157 Swift Testing tests (261 cases with the parameterised ones) on synthetic fixtures |

## Building and testing

Builds go through the repository's build lock (one build at a time on this machine):

```
cd Packages/WEKit
../../tools/with-build-lock.sh swift build -j 2
../../tools/swift-test.sh Packages/WEKit
```

`tools/swift-test.sh` passes `-disable-cross-import-overlays`, because the Command Line Tools ship
`_Testing_Foundation.framework` without its module files, and a test file that imports both `Testing`
and `Foundation` does not compile otherwise. XCTest is not part of the Command Line Tools; the tests
use Swift Testing only.

`Scripts/fuzz-wetool.sh <work dir>` builds 610 damaged TEX and PKG files with a Python script that
writes the layouts independently of the Swift fixtures, runs every `wetool` command over them and
counts exit codes other than 0 and 1.

AddressSanitizer could not be used on this machine: the test runner refuses the sanitizer library
("Sanitizer load violates platform policy") and an instrumented `wetool` hangs at start. The memory
safety of the unsafe-pointer code and of `bcdec` therefore rests on the bounds checks of the debug
build, on the tests and on the fuzz script, not on a sanitizer run.

## wetool

```
wetool info <item folder | video file> [--json]
wetool pkg list <file.pkg> [--json]
wetool pkg extract <file.pkg> <out dir> [--overwrite] [--skip-invalid] [--allow-overlap]
wetool tex info <file.tex> [--json]
wetool tex png <file.tex> <out.png> [--image N] [--level N] [--frame N] [--full]
wetool tex payload <file.tex> <out file> [--image N] [--level N]
wetool scan <item folder | file.pkg> [--assets <assets folder>] [--json]
```

A texture inside a package is named as `<file.pkg>::<entry>`, for example
`scene.pkg::materials/background.tex`, so nothing has to be unpacked to look at it.

Exit codes: 0 success, 1 the command failed (the reason is on standard error), 64 wrong usage.

Titles, entry names and paths come from untrusted files, so the text output is guarded twice:

- Every line of text output is put together in one place, which turns a line break inside any value
  from a file (a title, an entry name, a property name or label, a preset key, a file name in a scan,
  an error message) into a space. A crafted name cannot start a line of its own, for example a
  false `note:` line.
- Before anything is printed, control characters, the line and paragraph separators U+2028 and
  U+2029, and the characters that reorder text for display (U+202A to U+202E, U+2066 to U+2069) are
  replaced by spaces. A crafted name cannot send escape sequences to the terminal or show itself in
  another order than it is stored.

`--json` output escapes the same characters as `\uXXXX`, so it is as safe to print and still carries
the exact strings.

- `tex png` writes the first level of the first image, cut to the picture size of the header when
  the texture is padded. `--full` keeps the padding, `--image` and `--level` pick another level,
  `--frame` cuts one frame out of a sprite sheet.
- `tex payload` writes a level's bytes as they are after LZ4 expansion: the MP4 of a video texture,
  the PNG of an embedded picture, or raw pixels.
- `tex info` shows the header and every table even when the first level cannot be expanded (a
  damaged LZ4 block). The `payload:` line then reads `unreadable (<reason>)`, preceded by what the
  header says the level holds when the header can tell; `--json` has the reason in `payloadError`.
  The command still exits with 0, because the container itself was read; `tex png` and
  `tex payload` fail on such a level.
- `scan --assets` names the shared `assets` folder of a Wallpaper Engine installation. With it,
  stock effects, materials and shaders that an item does not carry are read from there.

## What works

All of it is tested on synthetic input only.

- **project.json**: `type`, `file`, `title`, `description`, `preview`, `tags`, `contentrating`,
  `visibility`, `workshopid` (string or number), `dependency`, `preset`, `general.properties`,
  `general.localization`, `general.supportsaudioprocessing`. Wrong value types are skipped and noted,
  unknown keys stay available through `Project.raw`. The JSON reader accepts a byte order mark, UTF-16
  with a byte order mark, comments, trailing commas and unknown escapes, and keeps the order of keys.
- **Item kind**: `scene`, `video`, `web`, `application`, `preset`, `unknown`, with the source of the
  decision (`type`, the `dependency` field, or the extension of `file` when `type` is missing).
- **Payload resolution** (`WallpaperItem`): scene package, loose scene, video file, web page,
  application (reported, never run), preset, or missing with the reason. Paths from the project are
  used only when they stay inside the item folder; `./clip.mp4` and `~clip.mp4` are ordinary names.
  When a path is refused, the reason for the missing payload says so instead of calling the file
  absent. A bare video file is accepted as a video wallpaper.
- **Symbolic links**: a file reached through a link (a linked `.tex`, `.pkg` or `project.json`) is
  read like the file itself. A path that comes from `project.json` may be a link only when it leads
  to a place inside the item folder. A scan lists a linked loose file under the name of the link when
  it leads to a file inside the folder; linked folders are not walked.
- **User properties**: `color`, `slider`, `bool`, `combo`, `textinput`, `text`, `file`, `directory`,
  `scenetexture`, `usershortcut`, `group`, with typed defaults, range, options in their authored JSON
  type, display condition and directory mode; sorted by `order` (or `index`), ties in file order.
- **PKG**: version string, entry table, memory-mapped access, lookup without regard to case and
  separator, reading one entry as a slice of the mapping, extraction.
- **TEX**: TEXV0005 / TEXI0001, TEXB0001 to TEXB0004, every mip level of every image, LZ4 levels,
  the TEXS0001 to TEXS0003 frame table, embedded image files, embedded video files.
- **Decoding to RGBA and PNG**: RGBA8888, RG88, R8, DXT1, DXT3, DXT5, BC7, embedded PNG / JPEG / GIF /
  BMP / TIFF (through ImageIO, EXIF orientation applied), single sprite frames including frames stored
  rotated or mirrored.
- **Scene scan**: entries by kind, object kinds, shaders, effects, materials, particle files, fonts,
  sounds, scripts, user bindings, puppet and 3D model files with their MDL stamps, audio response
  evidence, a census of the textures (container versions, formats, sprites, videos, unreadable ones),
  and the references the item does not carry.

## What does not work

- **Nothing renders.** There is no scene parser beyond what the scan needs, no shader handling, no
  material model. `SceneScan` reports; it does not interpret.
- **Pixel formats that are parsed but not decoded** (decoding throws `unsupported`): RGB888 (1),
  RGB565 (2), RG1616F (10), R16F (11), RGBA1010102 (13), RGBA16161616F (14), RGB161616F (15) and the
  codes 17 to 21. The references disagree on the stride of some of them (RGB888 as 3 or 4 bytes per
  pixel), and none can be checked without a real file.
- **Embedded video** is located and can be written out; it is not decoded.
- **Texture variant patches** (the TEXB0004 variant-record reading) are listed, never applied.
- **MDL files** are not parsed. Only their section stamps are read.
- **Mobile packages** (`.mpkg`, magic `PKGM....`) are refused as not being a `PKGV` package.
- **TEXV, TEXI, TEXB or TEXS versions beyond the documented ones** are refused with `unsupported`
  rather than read as the newest known version.
- **The `.tex-json` sidecar** that one reference reads for sprite sheets is ignored.
- **Audio response through stock shaders** cannot be ruled out without `--assets`: the scan says how
  many referenced shaders it could not inspect.
- A package or texture that is **truncated while it is memory-mapped** by this process can end the
  process with a bus error. Files are assumed not to shrink while they are open.
- **Extraction onto a volume that tells upper and lower case apart** was not tried. The names that
  are refused as colliding are the ones a case-insensitive volume would merge.

## Layouts as implemented

All integers are little-endian.

### project.json

A JSON object. Only what is present is used. `type` is compared without regard to case. An item
without a usable `type` and with a `dependency` is a preset: `dependency` is the Workshop id of the
base item and `preset` maps property names to values. A property is
`{type, text, order | index, value, min, max, step, fraction, precision, options[{label, value}], condition, mode}`;
a property without `type` and `value` is a group heading. A colour value is `"r g b"` with
components from 0 to 1. Labels that start with `ui_` are tokens for `general.localization`
(`{language: {token: text}}`).

### PKG

```
int32   length of the version string (4 to 32), then the string: "PKGV0001" ... (must start with PKGV)
int32   entry count
per entry:
    int32   name length (0 to 4096), then the name: UTF-8, a relative path with / separators
    uint32  offset, counted from the first byte after the entry table
    uint32  length
payload: the files, uncompressed, no checksums
```

The version number does not change the container. An entry whose range lies outside the file is
listed with `isInsideFile == false` and cannot be read. When two entries have the same name the first
one is found by `entry(named:)`. Lookups take `\` for `/`, ignore a leading `/` and `.` components
(`./scene.json` finds `scene.json`), and fall back to a comparison without regard to case.

### TEX

Stamps are eight ASCII characters and a NUL.

```
"TEXV0005"  "TEXI0001"
int32   format            0 RGBA8888, 4 DXT5, 6 DXT3, 7 DXT1, 8 RG88, 9 R8, 12 BC7; others by name only
uint32  flags             1 no interpolation, 2 clamp UVs, 4 sprite, 8 clamp to border, 32 video,
                          64 volume, 0x80000 alpha channel priority
int32   texture width, texture height     the stored size, usually padded to powers of two
int32   image width, image height         the picture inside it (one frame, for a sprite sheet)
[int32  slice count]      only with the volume flag AND when the TEXB stamp is found 4 bytes later
uint32  unknown           kept as `unknownHeaderValue`
"TEXB0001" ... "TEXB0004"
int32   image count
int32   FreeImage format  TEXB0003 and later; -1 = raw pixels, else 0 BMP, 2 JPEG, 13 PNG, 25 GIF ...
int32   extra             TEXB0004 only; see below
per image:
    int32   level count
    per level:
        int32   width, height
        [int32  slice count]                    volume textures only
        int32   LZ4 flag (0 or 1), int32 decompressed size      TEXB0002 and later
        int32   stored size, then the bytes
"TEXS0001" ... "TEXS0003"                       only with the sprite flag
int32   frame count
int32   width, height                           TEXS0003 only: the size of one frame
per frame:
    int32   image index
    float32 frame time in seconds
    x, y, width, widthY, heightX, height        int32 in TEXS0001, float32 later
```

A frame's rectangle is an origin and two edge vectors: (`width`, `widthY`) is the frame's horizontal
edge in the sheet and (`heightX`, `height`) its vertical edge, so a frame stored turned by a quarter
has `width == 0`.

A level with the LZ4 flag is one raw LZ4 block (no frame header) that must expand to exactly the
announced size. It is expanded by the system Compression framework (`COMPRESSION_LZ4_RAW`).

**What a level holds** is decided in this order: the video flag or the TEXB0004 MP4 flag says video;
a declared FreeImage format says image file (unless the bytes start like a video); for a container
that declares raw pixels (TEXB0003 and later) whose level is not exactly the size of its pixels, the
first bytes decide (PNG, JPEG, GIF, BMP, TIFF, `ftyp` at byte 4 for MP4 / MOV, the EBML magic for
Matroska / WebM); otherwise the bytes are pixels in the header's format.

**Export conventions.** RG88 is written as grey with alpha (R, R, R, G), which is what the official
shader helper `ConvertTexture0Format` describes. R8 is written as opaque grey, as RePKG does, although
the same helper treats R8 as white with alpha; an opaque picture is the more useful preview. Alpha is
kept straight (not premultiplied) from the file to the PNG.

### The extra integer of TEXB0004: three readings

The references disagree about the integer after the FreeImage format in TEXB0004:

| Reading | References | Bytes that follow |
|---|---|---|
| "The payload is an MP4" when the value is 1 | RePKG, linux-wallpaperengine, mirage (maxxu123456), PaperFlow | Before every level: int32, int32, a NUL-terminated string, int32 (RePKG expects 1, 2, a JSON string, 1). Any other value: nothing changes. RePKG and linux-wallpaperengine do this only when the FreeImage format is -1; mirage does it for every value 1; PaperFlow was not looked at again for this point |
| Reserved, always skipped | MirageWallpaper (0 in 5126 of 5129 textures, by its own count) | Nothing changes |
| Count of texture-variant records | WallpaperMachine | After the integer: per record int32 id, int32 key, uint32 flags, a NUL-terminated JSON condition. After every level's bytes, when there are records: uint32 group count; per group uint32 patch count; per patch eight int32 (unused, id, x, y, width, height, format, byte count) and the bytes |

All three read the same bytes when the value is 0. The first and the third also meet for a
single-level texture with one record: RePKG's level count is then the record's id, its three leading
fields are the record's key, flags and condition, and its last field is the real level count. A test
shows this on one synthetic file.

What this package does:

1. The majority reading is applied first: 0 as `zero`; 1 as `mp4Flag` with the prelude, but only
   when the container declares no image format (FreeImage format -1), as `TexImageContainerReader.cs`
   and `TextureParser.cpp` do; every other case as `ignoredValue`, which reads the levels as in
   TEXB0003. The raw value is always available as `TEXImage.texb4Extra`, the reading that was used
   as `TEXImage.texb4Reading`, and whether that is the majority reading as
   `TEXImage.texb4ReadingIsMajority`.
2. Only when the value is not 0 and the majority reading does not fit the file (it fails, or leaves
   an image without levels), the variant-record reading is tried, and for the value 1 after that
   whichever of the plain layout and the prelude layout the majority reading was not. The first that
   fits is used, and `issues` says so. If none fits, the error of the majority reading is reported.
3. `TEXImage.ParseOptions.texb4` forces one reading, for experiments on real files.

For the value 1 beside a declared image format the references are therefore split: RePKG and
linux-wallpaperengine read the levels plainly, mirage reads the prelude. The first is tried first
here and the second is the last fallback, so a file of either kind is read.

One thing RePKG and linux-wallpaperengine do is not copied: they also apply the prelude layout when the container
itself declares the FreeImage format 35, which is FreeImage's id for WEBP and their internal marker
for MP4. Here a declared 35 is an image format like any other; with the value 1 the prelude layout
is still found as a fallback.

A known weakness: a real file that follows the variant-record reading with one record of id 1 and
more than one level parses under the majority reading as a single level with trailing bytes. Such a
file is reported with "bytes follow the last table" in `issues`, not as an error.

### Volume textures

One reference (WallpaperMachine) describes flag 64 as a volume texture with a slice count before the
unknown header integer and after the height of every level. The slice count is accepted only where
it puts the TEXB stamp in the right place; a file with the flag and the ordinary layout is read as an
ordinary texture and noted. A volume level decodes to its slices stacked from top to bottom.

### MDL stamps

`MDLV....` at the start of the file, and the first `MDLS....` (skeleton), `MDAT....` (attachments)
and `MDLA....` (animations) found by searching for the four letters followed by four digits.

### Scene scan

The scene description is `project.json`'s `file` when it ends in `.json`, otherwise `scene.json`,
looked up loose in the item folder first and in the package second. An object's kind is the first of
these keys that it carries with a value: `image`, `shape`, `particle`, `sound`, `light`, `text`,
`model`, `camera`; an object with none is a `group`. Every JSON file reached through `image`,
`model`, `particle`, `material`, effect `file`, `dependencies` and the `name` of a particle's
`children`, when the value ends in `.json`, is read too, each once. Counted along the way: objects with a string under `script`
(SceneScript), objects with `user` (property bindings), `shader` names, `puppet` paths, fonts, sounds
and `_rt_` render targets. The walk over a document keeps its own work list, so the depth of a file
never becomes the depth of the call stack.

Audio response is reported with its evidence: a `g_AudioSpectrum...` uniform in a shader source, a
script that calls `registerAudioBuffers`, or an `audioprocessingmode` other than 0. At most 64
findings are kept per file; a file with more is named in `issues`.

## Safety

Every read is checked against the end of the data, and malformed input ends in a `WEKitError`. The
sources contain no force unwrap, `try!`, `fatalError` or `precondition`.

| What | Limit or rule |
|---|---|
| PKG version string | 4 to 32 bytes, must start with `PKGV` |
| PKG entries | 1,000,000, and the table must fit in the file |
| PKG entry name | 4096 bytes |
| TEX level size | 1 to 16384 per side; slices 1 to 128 |
| TEX images, levels per image, frames | 65,536; 64; 1,000,000; each must fit in the remaining bytes |
| One decoded level | 256 MiB unless the caller changes `DecodeOptions.byteLimit` |
| LZ4 | the announced size is checked against the limit and against 255 times the stored size before anything is allocated |
| JSON | 32 MiB, 64 levels of nesting, 1,000,000 values per document |
| project.json | 4 MiB |
| Audio response findings in a scan | 64 per file |

The JSON limits are guesses made without a real file: the layouts the references describe nest about
ten levels deep, and a scene of a million values would be far larger than anything they mention. A
real file that exceeds one of them fails with `limit exceeded` and names the limit; the constants
are `JSONValue.maximumNestingDepth`, `maximumValueCount`, `maximumDocumentBytes`,
`Project.maximumProjectBytes` and `SceneScan.maximumJSONBytes`. They are there because the tree costs
far more memory than the text. Measured with the debug `wetool` on this machine, peak resident
memory: a scene description of 999,990 object members (9.9 MB of text) 224 MB, of as many numbers in
one array 66 MB, of one 31 MiB string 155 MB. Before the limit on the number of values, 4 MiB of
`0,0,0,...` took 129 MB and the size limits alone allowed many times that.

The parser, the JSON writer and `==` recurse once per level of nesting. In a debug build a document at
the limit of 64 levels was measured to need between 96 and 112 KiB of stack for them, against the
512 KiB of a secondary thread or a dispatch queue.

**Paths from files** (`SafePath`, used for PKG entry names and the `file` and `preview` of a
project): `\` counts as `/`; empty and `.` components are dropped (`./a//b` is `a/b`); refused are an
empty name, a leading `/` or `\`, a `..` component, a component that is only `~`, a drive letter or
colon, a control character, a component over 255 bytes, a path over 4096 bytes or deeper than 64
directories. `~clip.mp4` is an ordinary name: nothing in this package expands `~`. A component that
is only `~` stays refused because a file or folder of that name is a trap in a shell.

**Extraction** (`PKGArchive.extract`) checks the whole table before it creates anything, the
destination folder included: every name must pass the path rules above; no two names may collide; no
entry may be both a file and a directory of another; every range must lie inside the file; the
entries must not add up to more than the payload (overlapping entries would multiply it); the volume
must have room for the files plus a reserve of 512 MiB.

Two names collide when they are the same after Unicode normalisation and case folding (lower, upper
and lower case again, so `straße.txt` and `STRASSE.txt`, `ſ` and `s`, `ς` and `σ`, `ﬁ` and `fi` are
caught). That key is an approximation of what a file system does, so it is not trusted alone. The
files are first written into a fresh staging folder inside the destination
(`.wekit-extract-<random>`), each with `O_CREAT | O_EXCL | O_NOFOLLOW`. A name the volume itself
takes for one that is already there fails as a collision of two entries; it can no longer replace a
file of the same run. Only when every file is written is each one moved to its place with one
rename, and the staging folder is removed. A failure before the first rename leaves the destination
as it was, and a destination folder that the run created is removed again. If the process is
killed, a `.wekit-extract-...` folder can stay behind; it can be deleted.

Each directory is opened relative to its parent with `O_NOFOLLOW`, so a symbolic link planted in the
destination is never followed. The destination is looked at before the first file is written: a link
or a file among the directories ends the run there, and so does, without `overwrite`, a name that
already exists (the rename is exclusive as well, `RENAME_EXCL`). With
`overwrite`, the rename replaces what is there, so a symbolic or hard link is replaced, not written
through; on a volume that ignores case, a file that replaces one whose name differs only in case
keeps the old spelling of the name. A directory is never replaced by a file. `skipInvalidEntries`
writes the good entries and reports the rest, including an entry the volume found to collide.
`ExtractionReport.filesWritten` counts the files that were moved into the destination.

## What to check first on real files

1. `wetool scan` over every real item: the texture census lists container versions, formats and
   every texture that fails to parse, which is the fastest test of the TEX reader.
2. Any texture with a non-zero TEXB0004 value (`scan` counts them, `tex info` shows the reading):
   this is where the references disagree.
3. One sprite sheet, one GIF, one video texture, one embedded PNG and one of each block format
   exported with `tex png` and looked at by eye.
4. A volume texture from the shared assets (the colour-grading tables, according to one reference).
5. A Workshop preset's `project.json`, to confirm the `dependency` and `preset` keys.
6. Whether real packages contain duplicate or overlapping entries, which extraction refuses by default.

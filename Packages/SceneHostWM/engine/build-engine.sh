#!/bin/bash
# Builds the WallpaperMachine engine core for driftglass-scenehost-wm, from nothing to the static
# libraries and headers the host links:
#
#   1. the source at the pinned commit (engine/PINNED_COMMIT), fetched into
#      vendor/_checkouts/WallpaperMachine when it is not there, reset to that commit when it is;
#   2. our patches (engine/patches/*.patch, in name order);
#   3. the Rust shader crate with the project-local toolchain (vendor/_build/toolchains);
#   4. the C++ and Objective-C++ engine with Apple clang, CMake and Ninja;
#   5. installed into vendor/_build/WallpaperMachine/dist (lib/, include/, the licence, BUILD_INFO).
#
# Every compilation step takes the machine-wide build lock by itself (tools/with-build-lock.sh),
# so other builds get their turn between steps. Do NOT wrap this script in the lock.
#
# Usage: engine/build-engine.sh            build (re-uses an existing checkout after resetting it)
#        engine/build-engine.sh --check    only say whether dist/ matches the commit, the patches and
#                                          the static libraries; exit 0 when it does, 2 when dist/
#                                          was compiled against other static libraries (headers or
#                                          archives) than vendor/_build/static holds now, 1 otherwise
#                                          (missing, another commit or other patches)
#
# The checkout is third-party source and is treated as disposable: it is reset to the pinned commit
# and every untracked file in it is removed before the patches are applied.
#
# Nothing is installed. Needed and checked: Rust 1.99.1 under vendor/_build/toolchains (see
# docs/engines/wallpapermachine.md section 4 for the one command that puts it there), Homebrew
# cmake, ninja and nlohmann-json (a library of headers only), and the static libraries that
# tools/static-libs.sh makes in vendor/_build/static (increment 8). quickjs-ng, lz4, libpng and
# brotli are compiled against their headers there, and the host links their archives from there, so
# nothing of Homebrew is loaded at run time. The configure step fails when CMake finds one of the
# four anywhere else, and when any compile step of the engine names an include folder of Homebrew
# other than nlohmann-json's own keg (engine/check-include-paths.sh reads build.ninja): nlohmann-json
# is configured from its keg, whose include folder holds nothing but nlohmann/, because through
# /opt/homebrew its target put `-isystem /opt/homebrew/include` ahead of the static headers.
# dist/BUILD_INFO names those libraries (version and SHA-256 of the release, SHA-256 of each archive
# and of their headers) and the minimum system, so --check fails (status 2) once
# vendor/_build/static holds anything else.
#
# The engine is built optimised (cargo --release, CMAKE_BUILD_TYPE=Release). The intermediate build
# directories are removed at the end; what stays is dist/ (about 42 MB).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
PIN="$(tr -d '[:space:]' < "$HERE/PINNED_COMMIT")"
URL="https://github.com/MMFoundation/WallpaperMachine.git"
C="$ROOT/vendor/_checkouts/WallpaperMachine"
B="$ROOT/vendor/_build/WallpaperMachine"
T="$ROOT/vendor/_build/toolchains"
RUST_BIN="$T/rustup/toolchains/1.99.1-aarch64-apple-darwin/bin"
LOCK="$ROOT/tools/with-build-lock.sh"
LOGS="$B/logs/host-build"
STATIC="$ROOT/vendor/_build/static"
MIN_FREE_GIB=6

say() { echo "[build-engine] $*" >&2; }
die() { say "error: $*"; exit 1; }

# The static libraries the engine is compiled against and the host links (tools/static-libs.sh):
# "static <name> <version> <SHA-256 of the release>" as vendor/_build/static/provenance.tsv names
# them, "archive <file> <SHA-256>" of each archive the host links and "headers <SHA-256>" of their
# headers, both computed from the files themselves, then "target <minimum system>". Fails when one
# is not recorded or its archive is missing.
STATIC_NAMES="quickjs-ng lz4 libpng brotli"
STATIC_ARCHIVES="libqjs.a liblz4.a libpng16.a libbrotlidec.a libbrotlicommon.a"
static_lines() {
  local name line archive headers
  [ -f "$STATIC/provenance.tsv" ] && [ -f "$STATIC/min-system" ] || return 1
  for name in $STATIC_NAMES; do
    line="$(awk -F '\t' -v n="$name" '$1 == n { print "static " $1 " " $2 " " $4 }' "$STATIC/provenance.tsv")"
    [ -n "$line" ] || return 1
    echo "$line"
  done
  for archive in $STATIC_ARCHIVES; do
    [ -f "$STATIC/lib/$archive" ] || return 1
    echo "archive $archive $(shasum -a 256 "$STATIC/lib/$archive" | cut -d' ' -f1)"
  done
  # Every header of the four that the engine can include (quickjs.h, lz4*.h, png*.h and
  # libpng16/, brotli/), by name and content.
  headers="$(cd "$STATIC/include" && find . -type f \( -path './quickjs.h' -o -path './lz4*.h' -o -path './png*.h' \
      -o -path './libpng16/*' -o -path './brotli/*' \) | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done)"
  [ -n "$headers" ] || return 1
  echo "headers $(printf '%s\n' "$headers" | shasum -a 256 | cut -d' ' -f1) ($(printf '%s\n' "$headers" | wc -l | tr -d ' ') files)"
  echo "target $(cat "$STATIC/min-system")"
}
STATIC_KEYS='^(static|archive|headers|target) '


# What dist/ was built from: the commit and the patches, byte for byte, and the static libraries.
fingerprint() {
  { echo "commit $PIN"; for patch in "$HERE"/patches/*.patch; do
      echo "patch $(basename "$patch") $(shasum -a 256 "$patch" | cut -d' ' -f1)"; done
    static_lines || echo "static MISSING"; }
}

if [ "${1:-}" = "--check" ]; then
  [ "$#" -eq 1 ] || die "--check takes no further argument"
  if [ ! -f "$B/dist/BUILD_INFO" ] || [ ! -f "$B/dist/lib/libwescene-renderer.a" ] || [ ! -f "$B/dist/lib/libwm_shader.a" ]; then
    say "dist/ is missing or incomplete: run engine/build-engine.sh"
    exit 1
  fi
  if ! now="$(fingerprint)" || ! static_lines > /dev/null; then
    say "the static libraries are missing in vendor/_build/static: run tools/static-libs.sh first, then engine/build-engine.sh"
    exit 2
  fi
  if [ "$(grep -E "$STATIC_KEYS" "$B/dist/BUILD_INFO")" != "$(printf '%s\n' "$now" | grep -E "$STATIC_KEYS")" ]; then
    say "dist/ was compiled against other static libraries than vendor/_build/static holds now (versions, archives or headers differ):"
    diff <(grep -E "$STATIC_KEYS" "$B/dist/BUILD_INFO") <(printf '%s\n' "$now" | grep -E "$STATIC_KEYS") | grep -E '^[<>]' | sed 's/^</  dist:   /; s/^>/  now:    /' >&2 || true
    say "rebuild the engine: Packages/SceneHostWM/engine/build-engine.sh"
    exit 2
  fi
  if [ "$(grep -E '^(commit|patch|static|archive|headers|target) ' "$B/dist/BUILD_INFO")" = "$now" ]; then
    say "dist/ matches commit ${PIN:0:7}, the $(ls "$HERE"/patches/*.patch | wc -l | tr -d ' ') patches and the static libraries of vendor/_build/static ($(echo $STATIC_NAMES | sed 's/ /, /g'): releases, archives and headers; macOS $(cat "$STATIC/min-system"))"
    exit 0
  fi
  say "dist/ was built from another commit or other patches than these sources name (its static libraries match): run engine/build-engine.sh"
  exit 1
fi
[ "$#" -eq 0 ] || die "unknown argument: $1"

# --- 0. What must be there -----------------------------------------------------------------------
[ -x "$RUST_BIN/cargo" ] || die "no Rust toolchain at $RUST_BIN (docs/engines/wallpapermachine.md, section 4)"
[ -x "$LOCK" ] || die "no build lock at $LOCK"
for tool in cmake ninja; do [ -x "/opt/homebrew/bin/$tool" ] || die "Homebrew $tool is missing"; done
[ -d "/opt/homebrew/opt/nlohmann-json" ] || die "Homebrew nlohmann-json is missing"
# nlohmann-json (headers only) from its keg: its include folder must hold nlohmann/ and nothing
# else, so that its target's include directory can bring no other header of Homebrew along.
NLOHMANN_KEG="$(cd /opt/homebrew/opt/nlohmann-json && pwd -P)"
NLOHMANN_DIR="$NLOHMANN_KEG/share/cmake/nlohmann_json"
[ -f "$NLOHMANN_DIR/nlohmann_jsonConfig.cmake" ] || die "no nlohmann_jsonConfig.cmake in $NLOHMANN_DIR"
[ "$(ls -A "$NLOHMANN_KEG/include")" = "nlohmann" ] || die "$NLOHMANN_KEG/include holds more than nlohmann/: $(ls -A "$NLOHMANN_KEG/include" | tr '\n' ' ')"
static_lines > /dev/null || die "the static libraries are missing in vendor/_build/static: run tools/static-libs.sh first"
TARGET="$(cat "$STATIC/min-system")"
free_gib() { df -g /System/Volumes/Data | awk 'NR==2 {print $4}'; }
[ "$(free_gib)" -ge "$MIN_FREE_GIB" ] || die "only $(free_gib) GiB free, need $MIN_FREE_GIB"
mkdir -p "$LOGS"

# --- 1. Source at the pinned commit --------------------------------------------------------------
if [ ! -d "$C/.git" ]; then
  say "fetching $URL at ${PIN:0:7} (shallow)"
  mkdir -p "$C"
  git -C "$C" init -q
  git -C "$C" remote add origin "$URL"
  git -C "$C" fetch -q --depth 1 origin "$PIN"
  git -C "$C" checkout -q --detach FETCH_HEAD
else
  git -C "$C" cat-file -e "$PIN^{commit}" 2>/dev/null || git -C "$C" fetch -q --depth 1 origin "$PIN"
  say "resetting the existing checkout to ${PIN:0:7}"
  git -C "$C" checkout -q -f --detach "$PIN"
  git -C "$C" reset -q --hard "$PIN"
  git -C "$C" clean -q -fd
fi
[ "$(git -C "$C" rev-parse HEAD)" = "$PIN" ] || die "the checkout is not at $PIN"

# --- 2. Patches ----------------------------------------------------------------------------------
for patch in "$HERE"/patches/*.patch; do
  git -C "$C" apply --check "$patch" || die "$(basename "$patch") does not apply to ${PIN:0:7}"
  git -C "$C" apply "$patch"
  say "applied $(basename "$patch")"
done

# --- 3. The shader crate (Rust) ------------------------------------------------------------------
# The toolchain's own cargo and rustc, not rustup's proxies: a proxy run inside Renderer/ would
# read rust-toolchain.toml and download the rust-src component, which this build does not need.
rm -rf "$B/cargo-target" "$B/engine-build"
mkdir -p "$B/dist.new/lib"
say "building the shader crate"
( cd "$C/Renderer" && env \
    RUSTUP_HOME="$T/rustup" CARGO_HOME="$T/cargo" CARGO_TARGET_DIR="$B/cargo-target" \
    CARGO_NET_GIT_FETCH_WITH_CLI=false CARGO_TERM_COLOR=never \
    PATH="$RUST_BIN:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    "$LOCK" cargo build -p wm-shader --features ffi --release --locked -j 2 ) > "$LOGS/1-cargo.log" 2>&1 \
  || { tail -30 "$LOGS/1-cargo.log" >&2; die "the shader crate did not build (log: $LOGS/1-cargo.log)"; }
cp "$B/cargo-target/release/libwm_shader.a" "$B/dist.new/lib/"
rm -rf "$B/cargo-target"

# --- 4. The engine (CMake, Ninja, Apple clang) ---------------------------------------------------
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin
export CC=/usr/bin/clang CXX=/usr/bin/clang++
# The static libraries come first: their pkg-config files (lz4, brotli), their CMake package
# (quickjs-ng) and their headers and archives (libpng, through CMake's FindPNG) are found in
# vendor/_build/static before Homebrew's. Homebrew stays on the paths for nlohmann-json only.
export PKG_CONFIG_PATH="$STATIC/lib/pkgconfig:/opt/homebrew/lib/pkgconfig:/opt/homebrew/share/pkgconfig"
say "configuring the engine (macOS $TARGET; quickjs-ng, lz4, libpng and brotli from vendor/_build/static)"
"$LOCK" cmake -S "$C/Renderer/Engine" -B "$B/engine-build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ -DCMAKE_OBJCXX_COMPILER=/usr/bin/clang++ \
    -DCMAKE_PREFIX_PATH="$STATIC;/opt/homebrew" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$TARGET" \
    -Dargparse_DIR="$HERE/cmake-stubs/argparse" \
    -Dnlohmann_json_DIR="$NLOHMANN_DIR" \
    -DBUILD_TESTS=OFF \
    -DRUST_SHADER_FFI=ON \
    -DRUST_SHADER_STATICLIB="$B/dist.new/lib/libwm_shader.a" > "$LOGS/2-configure.log" 2>&1 \
  || { tail -30 "$LOGS/2-configure.log" >&2; die "the configure step failed (log: $LOGS/2-configure.log)"; }
# What CMake found for the four libraries must all be in vendor/_build/static.
grep -iE '^[^#/]*(qjs|quickjs|png|brotli|lz4)[^=]*=/' "$B/engine-build/CMakeCache.txt" > "$LOGS/2-configure-found.txt" || true
[ -s "$LOGS/2-configure-found.txt" ] || die "the configure step recorded no path of quickjs-ng, lz4, libpng or brotli (log: $LOGS/2-configure.log)"
if grep -v "=$STATIC" "$LOGS/2-configure-found.txt" >&2; then
  die "CMake found quickjs-ng, lz4, libpng or brotli outside vendor/_build/static (the entries above)"
fi
say "configure: $(wc -l < "$LOGS/2-configure-found.txt" | tr -d ' ') entries of quickjs-ng, lz4, libpng and brotli, all in vendor/_build/static ($LOGS/2-configure-found.txt)"
# No compile step may find a header of Homebrew ahead of (or instead of) the static ones: the only
# include folder of Homebrew allowed is nlohmann-json's keg (nlohmann/ only).
"$HERE/check-include-paths.sh" "$B/engine-build/build.ninja" "$STATIC/include" \
    "$NLOHMANN_KEG/include" "/opt/homebrew/opt/nlohmann-json/include" > "$LOGS/2-configure-includes.txt" 2>&1 \
  || { head -20 "$LOGS/2-configure-includes.txt" >&2; die "a compile step of the engine names an include folder of Homebrew (above; $LOGS/2-configure-includes.txt)"; }
say "$(tail -1 "$LOGS/2-configure-includes.txt")"

group() {
  local name=$1; shift
  say "building: $*"
  [ "$(free_gib)" -ge "$MIN_FREE_GIB" ] || die "only $(free_gib) GiB free, need $MIN_FREE_GIB"
  "$LOCK" cmake --build "$B/engine-build" --target "$@" -j 3 > "$LOGS/3-ninja-$name.log" 2>&1 \
    || { tail -40 "$LOGS/3-ninja-$name.log" >&2; die "the group \"$name\" did not build (log: $LOGS/3-ninja-$name.log)"; }
}
group thirdparty freetype harfbuzz msdfgen stb_vorbis
group small wmMedia wmSound wmMediaApple wmSurface wpUtils wpAudio wpLooper wpTimer wpRGraph
group scene wpScene wpParticle wpRenderCommon
group metal wpMetalRender
group renderer wescene-renderer

# --- 5. Install ----------------------------------------------------------------------------------
I="$B/dist.new/include/Engine"
mkdir -p "$I/Platform/Apple" "$I/Core"
find "$B/engine-build" -name '*.a' -exec cp {} "$B/dist.new/lib/" \;
cp "$C/Renderer/Engine/src/Platform/Apple/SceneWallpaperBindings.h" \
   "$C/Renderer/Engine/src/Platform/Apple/DriftglassOutput.h" \
   "$C/Renderer/Engine/src/Platform/Apple/DriftglassReport.h" "$I/Platform/Apple/"
cp "$C/Renderer/Engine/src/Core/RendererCounters.h" "$I/Core/"
cp "$C/LICENSE" "$B/dist.new/LICENSE.GPL-3.0.txt"
{ fingerprint
  echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "compiler $(/usr/bin/clang --version | head -1)"
  echo "rustc $("$RUST_BIN/rustc" --version)"
  echo "configuration cargo --release; CMAKE_BUILD_TYPE=Release; CMAKE_OSX_DEPLOYMENT_TARGET=$TARGET"
  # (No other line may start with a key of the fingerprint: commit, patch, static, archive,
  # headers, target.)
  echo "note: the static, archive and headers lines name vendor/_build/static (tools/static-libs.sh); the engine is compiled against those headers (no include folder of Homebrew but nlohmann-json's keg), the host links those archives"
} > "$B/dist.new/BUILD_INFO"
count=$(ls "$B/dist.new/lib"/*.a | wc -l | tr -d ' ')
[ "$count" -eq 19 ] || die "expected 19 static libraries, found $count"
rm -rf "$B/dist.old"
[ -d "$B/dist" ] && mv "$B/dist" "$B/dist.old"
mv "$B/dist.new" "$B/dist"
rm -rf "$B/dist.old" "$B/engine-build"
say "done: $B/dist ($count libraries, $(du -sh "$B/dist" | cut -f1)); $(free_gib) GiB free"

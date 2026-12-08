#!/bin/bash
# Builds the command-line tools that the comparison stand (tools/engine-compare.py) and
# tools/first-content.sh use, from the COMMITTED state of the repository (git archive of a commit),
# not from the working tree: the result does not depend on what is being changed at the moment.
#
#   tools/stand-build.sh [<commit>]        default: HEAD
#
# Output (git-ignored): vendor/_build/stand/bin/
#   wetool, driftglass-library, scenehost-view, driftglass-scenehost-mirage, driftglass-scenehost-wm,
#   the helpers wait-desktop and stack-capture of the live checks (tools/live),
# and BUILD_INFO with the commit. Release builds. Every compilation goes through the build lock.
# The WallpaperMachine engine libraries must exist already (Packages/SceneHostWM/engine/build-engine.sh);
# the two scene hosts load their Homebrew libraries from /opt/homebrew, as unbundled hosts do.
# The intermediate source and build folders are removed at the end.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="$(git -C "$ROOT" rev-parse "${1:-HEAD}")"
STAND="$ROOT/vendor/_build/stand"
SRC="$STAND/src"
BIN="$STAND/bin"
LOCK="$ROOT/tools/with-build-lock.sh"
say() { echo "[stand-build] $*"; }

"$ROOT/Packages/SceneHostWM/engine/build-engine.sh" --check \
  || { say "the engine libraries are missing or stale: run Packages/SceneHostWM/engine/build-engine.sh first"; exit 1; }

rm -rf "${SRC:?}"
mkdir -p "$SRC" "$BIN.new"
git -C "$ROOT" archive "$COMMIT" Packages/WEKit Packages/LibraryKit Packages/SceneHostKit \
    Packages/SceneHostMirage Packages/SceneHostWM vendor/mirage \
    tools/wait-desktop.swift Packages/WallpaperAgent/Experiments/stack-capture.swift | tar -x -C "$SRC"
# The second host finds the engine libraries by a path relative to its package; since increment 8 the
# mirage host also links the static libraries of tools/static-libs.sh by such a path.
mkdir -p "$SRC/vendor/_build"
ln -s "$ROOT/vendor/_build/WallpaperMachine" "$SRC/vendor/_build/WallpaperMachine"
[ -d "$ROOT/vendor/_build/static" ] || { say "the static libraries are missing: run tools/static-libs.sh first"; exit 1; }
ln -s "$ROOT/vendor/_build/static" "$SRC/vendor/_build/static"

build() {  # package, product
  say "building $2 (release) from $1 at ${COMMIT:0:7}"
  ( cd "$SRC/Packages/$1" && "$LOCK" swift build -c release -j 2 --product "$2" ) > "$STAND/build-$2.log" 2>&1 \
    || { tail -20 "$STAND/build-$2.log" >&2; say "FAILED: $2 (log: $STAND/build-$2.log)"; exit 1; }
  cp "$SRC/Packages/$1/.build/release/$2" "$BIN.new/"
  rm -rf "${SRC:?}/Packages/$1/.build"
}
build WEKit wetool
build LibraryKit driftglass-library
build SceneHostKit scenehost-view
build SceneHostMirage driftglass-scenehost-mirage
build SceneHostWM driftglass-scenehost-wm

# The two small helpers of the live checks (tools/live) live in the same folder.
helper() {  # source file, name
  say "building $2 (helper of the live checks)"
  "$LOCK" swiftc -O "$SRC/$1" -o "$BIN.new/$2" > "$STAND/build-$2.log" 2>&1 \
    || { tail -20 "$STAND/build-$2.log" >&2; say "FAILED: $2 (log: $STAND/build-$2.log)"; exit 1; }
}
helper tools/wait-desktop.swift wait-desktop
helper Packages/WallpaperAgent/Experiments/stack-capture.swift stack-capture

{
  echo "commit $COMMIT"
  echo "built $(date '+%Y-%m-%d %H:%M:%S')"
  echo "swift $(swift --version 2>&1 | head -1)"
  cat "$ROOT/vendor/_build/WallpaperMachine/dist/BUILD_INFO" 2>/dev/null | sed 's/^/engine: /' | head -12
} > "$BIN.new/BUILD_INFO"
rm -rf "${BIN:?}"
mv "$BIN.new" "$BIN"
rm -rf "${SRC:?}"
say "done: $BIN"
ls -la "$BIN"

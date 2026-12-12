#!/bin/bash
# Builds build/Driftglass.app with Command Line Tools only (no Xcode).
#
#   tools/with-build-lock.sh tools/build-app.sh [--selftest]
#
# On this Mac the program is seen as «Wallpaper Engine» (increment 11 contract, rule 1): that is
# CFBundleName and the two InfoPlist.strings files. The file names (Driftglass.app, Driftglass
# Audio.app), the identifiers (local.driftglass.app, local.driftglass.audio), the signing identity
# and every executable name are what they were, so the owner's permission and data are kept.
#
# What it does:
#   1. release build of the window app (Packages/DriftglassApp), of the row helper
#      driftglass-steamrow (Packages/LibraryKit, the package the app links; amendment of
#      2026-12-02) and of the subscribe helper driftglass-steamugc (Packages/LibraryKit; 1.1.0
#      contract, rule 1), all from the working tree;
#   2. release build of driftglass-agent, driftglassctl and both scene hosts,
#      driftglass-scenehost-mirage and driftglass-scenehost-wm, from a COPY of Packages/ and
#      vendor/mirage (those packages belong to colleagues: nothing is written into them). If the
#      working tree does not build, the committed state (git archive HEAD) is built instead; the
#      bundle records which. The second host links the WallpaperMachine engine core, which is
#      prebuilt in vendor/_build/WallpaperMachine/dist; only when those libraries are missing are
#      they built first, by the script of the package (Packages/SceneHostWM/engine/build-engine.sh).
#      Both scene hosts link the static libraries of tools/static-libs.sh (vendor/_build/static:
#      quickjs-ng, lz4, libpng and brotli for the second host, glslang and SPIRV-Tools for the
#      first; increment 8). They are not built here: when `tools/static-libs.sh --check` fails, the
#      build stops and says to run tools/static-libs.sh. When the prebuilt engine was compiled
#      against other static libraries than vendor/_build/static holds now (`build-engine.sh
#      --check` status 2), the build stops too and says to rebuild the engine; a dist/ of another
#      commit or other patches (status 1) is only a WARNING, said in build-info.txt;
#   3. the icon (1.1.0 contract, rule 2): on this Mac taken at build time from the owner's own
#      installed Wallpaper Engine (launcher.exe, else distribution/wallpaper64.exe, else
#      distribution/wallpaper32.exe under steamapps/common/wallpaper_engine of his Steam folder,
#      which is only read; tools/app-artwork.swift iconset-from-pe), never committed: it lives
#      only in build/_work and in build/Driftglass.app. When no usable icon is found, the icon
#      drawn by tools/app-artwork.swift, with a WARNING line. Turned into an icns with iconutil;
#      build-info.txt says which ("icon: ...");
#   4. the bundle: Info.plist (minimum system: the highest `minos` of every program it carries,
#      the second scene host included; the output names the program that set it),
#      Contents/MacOS/Driftglass, Contents/Helpers/{driftglass-agent, driftglassctl,
#      driftglass-scenehost-mirage, driftglass-scenehost-wm, driftglass-steamrow (the only
#      program that writes into the Steam folder: entry 431960 of appcache/appinfo.vdf and its
#      launcher; the agent runs it, and the window on «Перезапустить Steam» and «Удалить…»),
#      driftglass-steamugc (1.1.0: «Подписаться» / «Отписаться» in one click; the window runs it,
#      and it loads the Steam client's own libsteam_api.dylib at run time, only as the helper of
#      the application installed in /Applications and only while the client runs),
#      Driftglass Audio.app (increment 6: the application that captures the system sound, around
#      the product driftglass-audio of Packages/WallpaperAgent; tools/app-audio-helper.sh)},
#      Contents/Resources/AppIcon.icns, {ru,en}.lproj/InfoPlist.strings (the visible name),
#      library-recovery.md (a copy of docs/03-library-recovery.md) and Licenses/ (the licences of
#      what is carried along: both engines, the static libraries of tools/static-libs.sh with their
#      provenance, and the libraries the second engine vendors). No Contents/Frameworks: since
#      increment 8 no program of the bundle loads a library that is not part of macOS;
#   5. signatures with the hardened runtime, inside-out: the helpers, the audio helper application,
#      the bundle (with an explicit --identifier local.driftglass.app: the identifier of the
#      signature must not follow a name). With the local identity of this Mac when tools/signing-identity.sh print finds
#      it (through tools/signing-identity.sh codesign: the designated requirement then names the
#      certificate and stays the same across builds, so the owner's system-audio permission
#      survives updates), ad hoc otherwise, with a WARNING line. The scene hosts carry no
#      entitlement (library validation stays on: they load nothing but the system's libraries);
#      the audio helper gets com.apple.security.device.audio-input and nothing else;
#      driftglass-steamugc gets com.apple.security.cs.disable-library-validation and nothing else
#      (the Steam client's library is signed by Valve, not by this Mac; the helper checks Valve's
#      signature itself before loading it); nothing else gets an entitlement. Verified with codesign --verify --deep --strict; the names of both
#      bundles, the audio helper's Info.plist and its entitlement are checked by
#      tools/app-audio-helper.sh (names, check); and with the identity the WHOLE designated
#      requirement of every signed program is compared with the expected text
#      (`identifier "<its identifier>" and certificate leaf = H"<the certificate>"`): the system
#      keeps the owner's permission for exactly that text;
#   6. a check that every program of the bundle refers only to the system (/usr/lib, /System; no
#      @executable_path, @loader_path or @rpath library, no run path outside the system (every
#      other run path, @loader_path included, is deleted before signing), no Contents/Frameworks,
#      no dynamic library anywhere in the bundle); the build fails when one does not;
#   7. the versions: the app, the agent, driftglassctl and both Steam helpers must all print the
#      version of the bundle (1.1.1; a round build would add its round: 1.0.0-r1), and both
#      scene hosts the plain version (1.1.1) with their engine's in brackets;
#   8. every intermediate build directory (build/_work) is removed.
#
# --selftest   afterwards (a) prove each bundled scene host: render synthetic scenes with it
#              through scenehost-view while Homebrew cannot be read by the process (sandbox-exec
#              denies /opt/homebrew, DYLD_FALLBACK_LIBRARY_PATH is empty) and compare the picture
#              with the one of the host as built, pixel by pixel; a control shows that the sandbox
#              does deny a file of Homebrew; (b) try the bundled row helper on fake Steam roots in
#              a throw-away folder (tools/app-steamrow-check.sh; never the real Steam folder; since
#              1.1.1 also the lock, the keeper `watch` with a recording stand-in for /usr/bin/open
#              and the refusals of `service`, without launchd: its --launchd part is run by
#              tools/verify-all.sh) and
#              the bundled subscribe helper's version, signature and refusals
#              (tools/app-steamugc-check.sh; it never loads the Steam client's library and never
#              subscribes); (c) run the bundle's self-test into build/selftest (shows nothing),
#              and its round 1, round 2, round 3, 1.1.0 and 1.1.1 parts by themselves into
#              build/selftest-round-1, build/selftest-round-2, build/selftest-round-3,
#              build/selftest-v110 and build/selftest-v111
#
# The pictures for a non-Steam shortcut (--artwork, until 0.10.0) are gone: the owner's purchased
# row of Wallpaper Engine carries Valve's art.
#
# Environment:
#   DRIFTGLASS_AGENT_SOURCE=auto|tree|head   which agent sources to build (default auto: the
#                                            working tree, and the committed state if that fails)
#   DRIFTGLASS_WM_HOST=auto|off              off leaves the second scene host out (default auto:
#                                            it is bundled when Packages/SceneHostWM is there)
#   DRIFTGLASS_AUDIO_HELPER=auto|required|off   the audio helper application (default auto: bundled
#                                            when Packages/WallpaperAgent has the product
#                                            driftglass-audio; when it has not, the build goes on
#                                            without it and says MISSING in a line of its own and in
#                                            build-info.txt; required makes that a failure)
#   DRIFTGLASS_WE_ICON=auto|off|required     the icon of the owner's Wallpaper Engine (default auto:
#                                            taken when found, the drawn icon otherwise; off: always
#                                            the drawn icon, for any build that leaves this Mac;
#                                            required: no usable icon is a failure)
#   DRIFTGLASS_WE_DIR=<folder>               where Wallpaper Engine is looked for (default: the
#                                            owner's steamapps/common/wallpaper_engine)
#   KEEP_WORK=1                              keep build/_work (to look at a failed build)
#
# Every compilation on this Mac runs under the build lock. Started without it, the script starts
# itself again through tools/with-build-lock.sh. It installs nothing and touches nothing outside
# build/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCK="/tmp/driftglass-build.lock"

# Are we already running under the build lock (is its holder one of our ancestors)?
under_lock() {
  local holder pid
  holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
  [ -n "$holder" ] || return 1
  pid=$$
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    [ "$pid" = "$holder" ] && return 0
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
  done
  return 1
}
if ! under_lock; then
  exec "$ROOT/tools/with-build-lock.sh" "$0" "$@"
fi

RUN_SELFTEST=0
for argument in "$@"; do
  case "$argument" in
    --selftest) RUN_SELFTEST=1 ;;
    --artwork) echo "build-app: --artwork is gone: the purchased Steam row of Wallpaper Engine carries Valve's art (amendment of 2026-12-02)" >&2; exit 64 ;;
    *) echo "usage: tools/build-app.sh [--selftest]" >&2; exit 64 ;;
  esac
done

free_gib() { df -g /System/Volumes/Data | awk 'NR==2 {print $4}'; }
if [ "$(free_gib)" -lt 6 ]; then
  echo "build-app: only $(free_gib) GiB free; a build is not started below 6" >&2
  exit 69
fi

OUT="$ROOT/build"
WORK="$OUT/_work"
APP="$OUT/Driftglass.app"
AGENT_SOURCE="${DRIFTGLASS_AGENT_SOURCE:-auto}"
VERSION="$(sed -n 's/^let appVersion = "\(.*\)"$/\1/p' "$ROOT/Packages/DriftglassApp/Sources/Driftglass/Support.swift")"
[ -n "$VERSION" ] || { echo "build-app: cannot read the version from Support.swift" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo "build-app: appVersion in Support.swift is \"$VERSION\", not a plain version" >&2; exit 1; }
# A round build of 1.0.0 (increment 11 contract, "Versions") carries its round in --version and in
# the build info, and is never installed in /Applications (tools/app-install.sh refuses it there).
# CFBundleShortVersionString stays the plain version; the round stands in DriftglassBuildRound.
grep -q '^let appRound = "[a-z0-9]*"$' "$ROOT/Packages/DriftglassApp/Sources/Driftglass/Support.swift" \
  || { echo "build-app: cannot read appRound from Support.swift" >&2; exit 1; }
ROUND="$(sed -n 's/^let appRound = "\(.*\)"$/\1/p' "$ROOT/Packages/DriftglassApp/Sources/Driftglass/Support.swift")"
VERSION_TEXT="$VERSION${ROUND:+-$ROUND}"
# The name the program is seen under on this Mac (the same text the audio helper gets).
VISIBLE_NAME="$("$ROOT/tools/app-audio-helper.sh" visible-name)"
[ -n "$VISIBLE_NAME" ] || { echo "build-app: tools/app-audio-helper.sh gave no visible name" >&2; exit 1; }
BUILD_NUMBER="$(date +%Y%m%d%H%M)"

cleanup() {
  if [ "${KEEP_WORK:-0}" != "1" ]; then rm -rf "$WORK"; fi
}
trap cleanup EXIT
rm -rf "$WORK"
mkdir -p "$WORK"

step() { echo; echo "=== $* ==="; }

# The static libraries both scene hosts link (tools/static-libs.sh; increment 8). They are made
# once, and again only when asked: this script does not build them, it only refuses to go on
# without them.
STATIC="$ROOT/vendor/_build/static"
if ! "$ROOT/tools/static-libs.sh" --check > "$WORK/static-libs-check.txt" 2>&1; then
  cat "$WORK/static-libs-check.txt" >&2
  echo "build-app: the static libraries of the scene hosts are missing or incomplete: run tools/static-libs.sh first" >&2
  exit 1
fi
echo "static libraries of the scene hosts: $(tail -1 "$WORK/static-libs-check.txt") (vendor/_build/static, built for macOS $(cat "$STATIC/min-system"))"

# 1. The window app. Its intermediates go to build/_work, so the package folder stays clean.
step "window app (release)"
swift build -c release -j 2 --package-path "$ROOT/Packages/DriftglassApp" --scratch-path "$WORK/app" --product Driftglass
APP_BINARY="$WORK/app/release/Driftglass"
[ -x "$APP_BINARY" ] || { echo "build-app: the app binary is missing" >&2; exit 1; }

# The row helper (amendment of 2026-12-02): a product of Packages/LibraryKit, the package the
# window app links by path, so it is built from the same working tree as the app.
step "row helper driftglass-steamrow (release)"
grep -q '"driftglass-steamrow"' "$ROOT/Packages/LibraryKit/Package.swift" \
  || { echo "build-app: Packages/LibraryKit has no product driftglass-steamrow" >&2; exit 1; }
swift build -c release -j 2 --package-path "$ROOT/Packages/LibraryKit" --scratch-path "$WORK/lib-build" --product driftglass-steamrow
ROW_BINARY="$WORK/lib-build/release/driftglass-steamrow"
[ -x "$ROW_BINARY" ] || { echo "build-app: the binary driftglass-steamrow is missing" >&2; exit 1; }
# The subscribe helper (1.1.0 contract, rule 1), a product of the same package, with the
# entitlements file the package keeps next to its sources (checked below: one key, nothing else).
step "subscribe helper driftglass-steamugc (release)"
grep -q '"driftglass-steamugc"' "$ROOT/Packages/LibraryKit/Package.swift" \
  || { echo "build-app: Packages/LibraryKit has no product driftglass-steamugc" >&2; exit 1; }
swift build -c release -j 2 --package-path "$ROOT/Packages/LibraryKit" --scratch-path "$WORK/lib-build" --product driftglass-steamugc
UGC_BINARY="$WORK/lib-build/release/driftglass-steamugc"
[ -x "$UGC_BINARY" ] || { echo "build-app: the binary driftglass-steamugc is missing" >&2; exit 1; }
UGC_ENTITLEMENTS="$ROOT/Packages/LibraryKit/Sources/driftglass-steamugc/steamugc.entitlements"
[ -f "$UGC_ENTITLEMENTS" ] || { echo "build-app: $UGC_ENTITLEMENTS is missing" >&2; exit 1; }
UGC_KEYS="$(plutil -convert json -o - "$UGC_ENTITLEMENTS" 2>/dev/null || true)"
[ "$UGC_KEYS" = '{"com.apple.security.cs.disable-library-validation":true}' ] \
  || { echo "build-app: steamugc.entitlements must hold com.apple.security.cs.disable-library-validation = true and nothing else; it holds: ${UGC_KEYS:-(unreadable)}" >&2; exit 1; }
cp "$UGC_ENTITLEMENTS" "$WORK/steamugc.entitlements"
if ls -d "$WORK/lib-build/release"/*.bundle "$WORK/lib-build/release"/*.resources >/dev/null 2>&1; then
  echo "build-app: the build of the Steam helpers produced a resource bundle that this script does not carry:" >&2
  ls -d "$WORK/lib-build/release"/*.bundle "$WORK/lib-build/release"/*.resources >&2 2>/dev/null
  exit 1
fi

# 2. The agent and the scene host, from a copy. They are built from the same sources, because they
# speak to each other (scene-host protocol).
#
# The second scene host (Packages/SceneHostWM, GPL-3.0, a program of its own) links the static
# libraries of the WallpaperMachine engine core. Its Package.swift looks for them at
# ../../vendor/_build/WallpaperMachine/dist relative to the package, so the copy gets a link to the
# real vendor/_build beside it. The libraries are prebuilt; only when they are missing are they
# built, by the package's own script. That script takes the build lock for each of its steps, and
# this script already holds it: the copy is therefore given a lock wrapper that only runs the
# command (one build at a time still holds, because we are that build).
WM_HOST_MODE="${DRIFTGLASS_WM_HOST:-auto}"
AUDIO_MODE="${DRIFTGLASS_AUDIO_HELPER:-auto}"
case "$AUDIO_MODE" in auto|required|off) ;; *) echo "build-app: DRIFTGLASS_AUDIO_HELPER must be auto, required or off" >&2; exit 64 ;; esac
WITH_AUDIO=0
AUDIO_NOTE=""
WM_DIST="$ROOT/vendor/_build/WallpaperMachine/dist"
WM_NOTE=""
prepare_wm() {  # $1 = folder that holds a copy of Packages/; false when the second host is left out
  [ "$WM_HOST_MODE" != "off" ] || { WM_NOTE="left out: DRIFTGLASS_WM_HOST=off"; return 1; }
  [ -f "$1/Packages/SceneHostWM/Package.swift" ] || { WM_NOTE="left out: these sources hold no Packages/SceneHostWM"; return 1; }
  mkdir -p "$1/vendor" "$1/tools" "$ROOT/vendor/_checkouts"
  link_vendor_build "$1"
  [ -e "$1/vendor/_checkouts" ] || ln -s "$ROOT/vendor/_checkouts" "$1/vendor/_checkouts"
  printf '#!/bin/bash\n# Stands in for tools/with-build-lock.sh inside a copy: tools/build-app.sh holds the lock.\nexec nice -n 10 "$@"\n' \
    > "$1/tools/with-build-lock.sh"
  chmod +x "$1/tools/with-build-lock.sh"
  local engine="$1/Packages/SceneHostWM/engine/build-engine.sh"
  if [ ! -f "$WM_DIST/lib/libwescene-renderer.a" ] || [ ! -f "$WM_DIST/lib/libwm_shader.a" ]; then
    echo "the engine libraries of the second scene host are missing in vendor/_build/WallpaperMachine/dist: building them (about two minutes)"
    "$engine" || { echo "build-app: the engine of the second scene host did not build" >&2; return 2; }
    WM_NOTE="engine libraries built by this run"
  else
    local checked=0
    "$engine" --check > "$WORK/engine-check.txt" 2>&1 || checked=$?
    case "$checked" in
      0) WM_NOTE="engine libraries prebuilt, matching the pinned commit, the patches of these sources and the static libraries of vendor/_build/static" ;;
      2)
        # Compiled against other static libraries (headers or archives) than the host would link
        # now: engine objects made for one quickjs.h linked with another libqjs.a. Never bundled.
        cat "$WORK/engine-check.txt" >&2
        # The whole build stops (no fall-back to the committed sources: they would link the same
        # dist/ and the same vendor/_build/static).
        echo "build-app: vendor/_build/WallpaperMachine/dist was compiled against other static libraries than vendor/_build/static holds: rebuild the engine (Packages/SceneHostWM/engine/build-engine.sh)" >&2
        exit 1 ;;
      *)
        # Built from another commit or other patches than these sources name, against the same
        # static libraries. Not rebuilt here (colleagues may be using it): the bundle says so.
        cat "$WORK/engine-check.txt" >&2
        echo "build-app: WARNING: vendor/_build/WallpaperMachine/dist was built from another commit or other patches than these sources name (its static libraries match)" >&2
        WM_NOTE="engine libraries prebuilt from another commit or other patches than these sources name (static libraries matching)" ;;
    esac
  fi
  return 0
}
# Both host packages find their static libraries at ../../vendor/_build relative to themselves:
# the copy gets a link to the real vendor/_build beside its Packages/.
link_vendor_build() {  # $1 = folder that holds a copy of Packages/
  mkdir -p "$1/vendor" "$ROOT/vendor/_build"
  [ -e "$1/vendor/_build" ] || ln -s "$ROOT/vendor/_build" "$1/vendor/_build"
}
build_agent() {  # $1 = folder that holds Packages/ and vendor/mirage
  link_vendor_build "$1"
  swift build -c release -j 2 --package-path "$1/Packages/WallpaperAgent" --scratch-path "$WORK/agent-build" \
      --product driftglass-agent \
    && swift build -c release -j 2 --package-path "$1/Packages/WallpaperAgent" --scratch-path "$WORK/agent-build" \
      --product driftglassctl \
    && swift build -c release -j 2 --package-path "$1/Packages/SceneHostMirage" --scratch-path "$WORK/host-build" \
      --product driftglass-scenehost-mirage \
    || return 1
  # The audio helper's executable (increment 6), a product of the agent's package once the agent
  # side has added it. Whether the package declares it is read from its manifest.
  WITH_AUDIO=0
  if [ "$AUDIO_MODE" = "off" ]; then
    AUDIO_NOTE="left out: DRIFTGLASS_AUDIO_HELPER=off"
  elif grep -q '"driftglass-audio"' "$1/Packages/WallpaperAgent/Package.swift" 2>/dev/null; then
    swift build -c release -j 2 --package-path "$1/Packages/WallpaperAgent" --scratch-path "$WORK/agent-build" \
        --product driftglass-audio || return 1
    WITH_AUDIO=1
    AUDIO_NOTE="bundled"
  else
    AUDIO_NOTE="MISSING: Packages/WallpaperAgent of these sources has no product driftglass-audio"
  fi
  WITH_WM=0
  local prepared=0
  prepare_wm "$1" || prepared=$?
  [ "$prepared" = "2" ] && return 1
  if [ "$prepared" = "0" ]; then
    swift build -c release -j 2 --package-path "$1/Packages/SceneHostWM" --scratch-path "$WORK/wm-build" \
        --product driftglass-scenehost-wm || return 1
    WITH_WM=1
  fi
}
SOURCES=""
WITH_WM=0
HEAD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
AGENT_FROM=""
if [ "$AGENT_SOURCE" = "auto" ] || [ "$AGENT_SOURCE" = "tree" ]; then
  step "agent from the working tree (copy)"
  mkdir -p "$WORK/tree"
  rsync -a --exclude '.build' --exclude '.swiftpm' --exclude 'DriftglassApp' "$ROOT/Packages" "$WORK/tree/"
  mkdir -p "$WORK/tree/vendor"
  rsync -a --exclude '.build' --exclude '.swiftpm' "$ROOT/vendor/mirage" "$WORK/tree/vendor/"
  if build_agent "$WORK/tree"; then
    SOURCES="$WORK/tree"
    BUILT_FROM="Packages/WallpaperAgent Packages/WEKit Packages/SceneHostKit Packages/SceneHostMirage Packages/SceneHostWM vendor/mirage"
    if git -C "$ROOT" diff --quiet HEAD -- $BUILT_FROM 2>/dev/null \
       && [ -z "$(git -C "$ROOT" --no-optional-locks status --porcelain -- $BUILT_FROM 2>/dev/null)" ]; then
      AGENT_FROM="working tree, identical to commit $HEAD_COMMIT"
    else
      AGENT_FROM="working tree with uncommitted changes on top of commit $HEAD_COMMIT"
    fi
  else
    echo "build-app: the agent or a scene host in the working tree does not build" >&2
    [ "$AGENT_SOURCE" = "tree" ] && exit 1
    rm -rf "$WORK/agent-build" "$WORK/host-build" "$WORK/wm-build" "$WORK/tree"
  fi
fi
if [ -z "$AGENT_FROM" ]; then
  step "agent from the committed state (git archive HEAD)"
  mkdir -p "$WORK/head"
  git -C "$ROOT" archive HEAD Packages vendor/mirage | tar -x -C "$WORK/head"
  build_agent "$WORK/head"
  SOURCES="$WORK/head"
  AGENT_FROM="pristine copy of commit $HEAD_COMMIT (git archive)"
fi
AGENT_BINARY="$WORK/agent-build/release/driftglass-agent"
CTL_BINARY="$WORK/agent-build/release/driftglassctl"
HOST_BINARY="$WORK/host-build/release/driftglass-scenehost-mirage"
[ -x "$AGENT_BINARY" ] && [ -x "$CTL_BINARY" ] || { echo "build-app: the agent binaries are missing" >&2; exit 1; }
[ -x "$HOST_BINARY" ] || { echo "build-app: the scene host binary is missing" >&2; exit 1; }
# The engine keeps its own three asset files compiled in (EmbeddedEngineAssets); a resource
# bundle beside the host would mean that changed, and it would have to travel with the host.
if ls -d "$WORK/host-build/release"/*.bundle "$WORK/host-build/release"/*.resources >/dev/null 2>&1; then
  echo "build-app: the scene host build produced a resource bundle that this script does not carry:" >&2
  ls -d "$WORK/host-build/release"/*.bundle "$WORK/host-build/release"/*.resources >&2 2>/dev/null
  exit 1
fi
WM_BINARY="$WORK/wm-build/release/driftglass-scenehost-wm"
if [ "$WITH_WM" = "1" ]; then
  [ -x "$WM_BINARY" ] || { echo "build-app: the binary of the second scene host is missing" >&2; exit 1; }
  if ls -d "$WORK/wm-build/release"/*.bundle "$WORK/wm-build/release"/*.resources >/dev/null 2>&1; then
    echo "build-app: the build of the second scene host produced a resource bundle that this script does not carry:" >&2
    ls -d "$WORK/wm-build/release"/*.bundle "$WORK/wm-build/release"/*.resources >&2 2>/dev/null
    exit 1
  fi
fi
AUDIO_BINARY="$WORK/agent-build/release/driftglass-audio"
if [ "$WITH_AUDIO" = "1" ]; then
  [ -x "$AUDIO_BINARY" ] || { echo "build-app: the binary driftglass-audio is missing" >&2; exit 1; }
else
  echo "build-app: audio helper (Driftglass Audio.app): $AUDIO_NOTE" >&2
  if [ "$AUDIO_MODE" = "required" ]; then
    echo "build-app: DRIFTGLASS_AUDIO_HELPER=required and the audio helper cannot be built" >&2
    exit 1
  fi
  [ "$AUDIO_MODE" = "off" ] || echo "build-app: WARNING: the bundle is built WITHOUT the audio helper; wallpapers will not hear the system sound" >&2
fi
echo "bundled agent and scene hosts: $AGENT_FROM"
echo "second scene host (driftglass-scenehost-wm): $([ "$WITH_WM" = "1" ] && echo "bundled; $WM_NOTE" || echo "$WM_NOTE")"
echo "audio helper (Driftglass Audio.app): $AUDIO_NOTE"

# 3. The icon (1.1.0 contract, rule 2). On this Mac: the icon of the owner's own installed copy of
# Wallpaper Engine, read at build time (the files are only read; nothing of them is committed, and
# the icns lives only in build/_work and in the bundle under build/, which git ignores). Anywhere
# else, or with DRIFTGLASS_WE_ICON=off: the icon drawn by tools/app-artwork.swift.
step "icon"
swiftc -O -target arm64-apple-macos14.0 "$ROOT/tools/app-artwork.swift" -o "$WORK/app-artwork"
WE_ICON_MODE="${DRIFTGLASS_WE_ICON:-auto}"
case "$WE_ICON_MODE" in auto|off|required) ;; *) echo "build-app: DRIFTGLASS_WE_ICON must be auto, off or required" >&2; exit 64 ;; esac
WE_DIR="${DRIFTGLASS_WE_DIR:-$HOME/Library/Application Support/Steam/steamapps/common/wallpaper_engine}"
ICON_FROM="drawn by tools/app-artwork.swift"
if [ "$WE_ICON_MODE" != "off" ]; then
  for exe in "$WE_DIR/launcher.exe" "$WE_DIR/distribution/wallpaper64.exe" "$WE_DIR/distribution/wallpaper32.exe"; do
    [ -f "$exe" ] || continue
    rm -rf "$WORK/AppIcon.iconset"
    if ICON_SAID="$("$WORK/app-artwork" iconset-from-pe "$exe" "$WORK/AppIcon.iconset" 2>&1 | tail -1)"; then
      ICON_FROM="Wallpaper Engine installed on this Mac ($(basename "$exe"); $ICON_SAID)"
      break
    fi
    echo "build-app: note: $(basename "$exe"): $ICON_SAID" >&2
  done
fi
if [ "$ICON_FROM" = "drawn by tools/app-artwork.swift" ]; then
  if [ "$WE_ICON_MODE" = "required" ]; then
    echo "build-app: DRIFTGLASS_WE_ICON=required and no usable Wallpaper Engine icon was found under $WE_DIR" >&2
    exit 1
  fi
  rm -rf "$WORK/AppIcon.iconset"
  "$WORK/app-artwork" iconset "$WORK/AppIcon.iconset" >/dev/null
  if [ "$WE_ICON_MODE" = "off" ]; then
    ICON_FROM="$ICON_FROM (DRIFTGLASS_WE_ICON=off)"
  else
    echo "build-app: WARNING: the icon is the drawn one: no usable Wallpaper Engine icon under $WE_DIR" >&2
  fi
fi
[ "$(ls "$WORK/AppIcon.iconset" | wc -l | tr -d ' ')" = "10" ] || { echo "build-app: the iconset does not hold its 10 pictures" >&2; exit 1; }
iconutil -c icns "$WORK/AppIcon.iconset" -o "$WORK/AppIcon.icns"
echo "icon: $ICON_FROM; AppIcon.icns $(stat -f %z "$WORK/AppIcon.icns") bytes, 16 to 1024 px"

# 4. The bundle.
step "bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/Licenses"
# The visible name: ru.lproj and en.lproj, each with an InfoPlist.strings.
"$ROOT/tools/app-audio-helper.sh" strings "$APP"
cp "$APP_BINARY" "$APP/Contents/MacOS/Driftglass"
cp "$AGENT_BINARY" "$APP/Contents/Helpers/driftglass-agent"
cp "$CTL_BINARY" "$APP/Contents/Helpers/driftglassctl"
# The row helper lies next to the agent, which runs it from there (never a path from a request);
# the helper finds its bundle from its own place, and only inside /Applications does it touch the
# real Steam folder.
ROW_HELPER="$APP/Contents/Helpers/driftglass-steamrow"
cp "$ROW_BINARY" "$ROW_HELPER"
# The subscribe helper lies there too: the window runs <bundle>/Contents/Helpers/driftglass-steamugc
# (SteamUGCClient.helperURL), and the helper loads the Steam client's library only when it is the
# helper of an application in /Applications (SteamRowCommand.isInstalledHelper).
UGC_HELPER="$APP/Contents/Helpers/driftglass-steamugc"
cp "$UGC_BINARY" "$UGC_HELPER"
# The scene host lies next to the agent: that is where the agent looks for
# driftglass-scenehost-<engine> (docs/02-architecture.md, "Where things are found at run time").
# Since increment 8 both hosts link their libraries statically (tools/static-libs.sh) and carry
# nothing along: a host built so that it still loads a library outside the system stops the
# build here, before anything is signed.
HOST="$APP/Contents/Helpers/driftglass-scenehost-mirage"
cp "$HOST_BINARY" "$HOST"
WM_HOST="$APP/Contents/Helpers/driftglass-scenehost-wm"
if [ "$WITH_WM" = "1" ]; then cp "$WM_BINARY" "$WM_HOST"; fi
for code in "$HOST" "$WM_HOST"; do
  [ -f "$code" ] || continue
  outside="$(otool -L "$code" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/)' || true)"
  if [ -n "$outside" ]; then
    echo "build-app: $(basename "$code") loads libraries that are not the system's (a static library is missing from its link):" >&2
    echo "$outside" | sed 's/^/  /' >&2
    exit 1
  fi
  echo "$(basename "$code"): $(otool -L "$code" | tail -n +2 | wc -l | tr -d ' ') libraries, all of the system (/usr/lib, /System)"
done
# The audio helper application (increment 6): a bundle of its own inside Contents/Helpers, so that
# LaunchServices starts it as its own responsible code (docs/02-architecture.md, increment 6).
AUDIO_APP="$APP/Contents/Helpers/Driftglass Audio.app"
AUDIO_EXECUTABLE="$AUDIO_APP/Contents/MacOS/driftglass-audio"
if [ "$WITH_AUDIO" = "1" ]; then
  "$ROOT/tools/app-audio-helper.sh" assemble "$AUDIO_BINARY" "$WORK/AppIcon.icns" "$VERSION_TEXT" "$BUILD_NUMBER" "$AUDIO_APP" >/dev/null
  echo "audio helper assembled: ${AUDIO_APP#$APP/}"
fi
# Every program of the bundle: files directly in MacOS and Helpers, and the executable of the
# audio helper application.
programs() {
  local code
  for code in "$APP/Contents/MacOS"/* "$APP/Contents/Helpers"/*; do
    [ -f "$code" ] && printf '%s\n' "$code"
  done
  [ -f "$AUDIO_EXECUTABLE" ] && printf '%s\n' "$AUDIO_EXECUTABLE"
  return 0
}
# A run path that points outside the system (the Command Line Tools folder SwiftPM adds, and its
# @loader_path) is of no use at run time: every library a program loads is named by its full path
# under /usr/lib or /System (checked in step 6), and none is named through @rpath. Since increment
# 8 the bundle carries no library of its own either, so @loader_path and @executable_path go too.
while IFS= read -r code; do
  otool -l "$code" | awk '$1 == "cmd" { command = $2 } command == "LC_RPATH" && $1 == "path" { print $2 }' | while read -r entry; do
    case "$entry" in
      /usr/lib/*|/System/*) ;;
      *) install_name_tool -delete_rpath "$entry" "$code" 2>/dev/null ;;
    esac
  done
done < <(programs)
# The licences of what the bundle carries that is not ours.
cp "$ROOT/vendor/mirage/LICENSE" "$APP/Contents/Resources/Licenses/mirage-LICENSE.txt"
WM_STATIC_LICENSES=""
if [ "$WITH_WM" = "1" ]; then
  # The second host is a GPL-3.0 program: the licence of the engine it links (as the engine build
  # installed it), the licence of the host package (the same text), and the provenance record,
  # which names the engine commit, our patches and every library that is linked in.
  cp "$WM_DIST/LICENSE.GPL-3.0.txt" "$APP/Contents/Resources/Licenses/wallpapermachine-engine-LICENSE.GPL-3.0.txt"
  cp "$SOURCES/Packages/SceneHostWM/LICENSE" "$APP/Contents/Resources/Licenses/driftglass-scenehost-wm-LICENSE.GPL-3.0.txt"
  cp "$SOURCES/Packages/SceneHostWM/PROVENANCE.md" "$APP/Contents/Resources/Licenses/driftglass-scenehost-wm-PROVENANCE.md"
  # The libraries the engine links statically have their licence texts in the engine's checkout
  # (third-party source, not committed here). They are copied when the checkout is there.
  for entry in "freetype LICENSE.TXT" "freetype docs/FTL.TXT" "freetype docs/GPLv2.TXT" "harfbuzz LICENSE" "msdfgen LICENSE" \
               "stb_vorbis LICENSE" "miniaudio LICENSE" "naga LICENSE.MIT" "naga LICENSE.APACHE"; do
    part="${entry% *}"
    file="${entry#* }"
    from="$ROOT/vendor/_checkouts/WallpaperMachine/ThirdParty/$part/$file"
    if [ -f "$from" ]; then
      cp "$from" "$APP/Contents/Resources/Licenses/wallpapermachine-$part-$(basename "$file" | tr '[:upper:]' '[:lower:]' | sed 's/\.txt$//').txt"
      WM_STATIC_LICENSES="$WM_STATIC_LICENSES $part/$file"
    else
      echo "build-app: note: no licence text $part/$file in vendor/_checkouts/WallpaperMachine (the provenance record names the licence)" >&2
    fi
  done
  # The engine's own record of what it vendors (stb_image, which ships no licence file of its own,
  # is in it), and its note on where its code comes from.
  for file in ThirdParty/provenance.json LICENSING.md; do
    from="$ROOT/vendor/_checkouts/WallpaperMachine/$file"
    if [ -f "$from" ]; then
      cp "$from" "$APP/Contents/Resources/Licenses/wallpapermachine-engine-$(basename "$file")"
      WM_STATIC_LICENSES="$WM_STATIC_LICENSES $file"
    fi
  done
  # nlohmann-json is a library of headers that is compiled into the engine (Homebrew's copy).
  if [ -f /opt/homebrew/opt/nlohmann-json/LICENSE.MIT ]; then
    cp /opt/homebrew/opt/nlohmann-json/LICENSE.MIT "$APP/Contents/Resources/Licenses/nlohmann-json-LICENSE.txt"
    WM_STATIC_LICENSES="$WM_STATIC_LICENSES nlohmann-json/LICENSE.MIT"
  else
    echo "build-app: note: no licence text of nlohmann-json under /opt/homebrew/opt (MIT; compiled into the engine)" >&2
  fi
  # The Rust crates the shader translator is built from (crates.io, pinned by the engine's
  # Cargo.lock and built with --locked). The project-local cargo registry under
  # vendor/_build/toolchains holds exactly what that build fetched: the licence files of every
  # crate in it are copied, when the registry is still there.
  WM_CRATES=0
  WM_CRATES_MISSING=""
  mkdir -p "$APP/Contents/Resources/Licenses/rust-crates"
  for crate in "$ROOT"/vendor/_build/toolchains/cargo/registry/src/*/*/; do
    [ -d "$crate" ] || continue
    found=0
    for licence in "$crate"LICENSE* "$crate"LICENCE* "$crate"COPYING* "$crate"UNLICENSE* "$crate"license*; do
      [ -f "$licence" ] || continue
      cp "$licence" "$APP/Contents/Resources/Licenses/rust-crates/$(basename "$crate")-$(basename "$licence")"
      found=1
    done
    if [ "$found" = "1" ]; then WM_CRATES=$((WM_CRATES + 1)); else WM_CRATES_MISSING="$WM_CRATES_MISSING $(basename "$crate")"; fi
  done
  rmdir "$APP/Contents/Resources/Licenses/rust-crates" 2>/dev/null || true
  if [ "$WM_CRATES" -gt 0 ] || [ -n "$WM_CRATES_MISSING" ]; then
    WM_STATIC_LICENSES="$WM_STATIC_LICENSES; Rust crates of the shader translator (Licenses/rust-crates): $WM_CRATES with licence files${WM_CRATES_MISSING:+, no licence file in:$WM_CRATES_MISSING}"
  else
    echo "build-app: note: no cargo registry under vendor/_build/toolchains: the licence files of the Rust crates are not copied" >&2
  fi
fi
# The static libraries the hosts link (tools/static-libs.sh): every licence text it kept, and its
# provenance record (URL, version and SHA-256 of each archive, how each was built). Which host
# links which: glslang, SPIRV-Tools (with SPIRV-Headers) and SPIRV-Cross the first; quickjs-ng,
# lz4, libpng and brotli the second.
STATIC_LICENSES=""
for licence in "$STATIC"/licenses/*; do
  [ -f "$licence" ] || continue
  cp "$licence" "$APP/Contents/Resources/Licenses/static-$(basename "$licence")"
  STATIC_LICENSES="$STATIC_LICENSES $(basename "$licence" | sed 's/-LICENSE.*$//')"
done
[ -n "$STATIC_LICENSES" ] || { echo "build-app: vendor/_build/static/licenses holds no licence text" >&2; exit 1; }
for name in glslang spirv-tools spirv-headers spirv-cross; do
  [ -f "$APP/Contents/Resources/Licenses/static-$name-LICENSE.txt" ] || { echo "build-app: no licence text for $name (static, in driftglass-scenehost-mirage)" >&2; exit 1; }
done
if [ "$WITH_WM" = "1" ]; then
  for name in quickjs-ng lz4 libpng brotli; do
    [ -f "$APP/Contents/Resources/Licenses/static-$name-LICENSE.txt" ] || { echo "build-app: no licence text for $name (static, in driftglass-scenehost-wm)" >&2; exit 1; }
  done
fi
cp "$STATIC/PROVENANCE.md" "$APP/Contents/Resources/Licenses/static-libraries-PROVENANCE.md"
echo "licences of the static libraries:$STATIC_LICENSES (and Licenses/static-libraries-PROVENANCE.md)"
cp "$WORK/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# The recovery instructions for the owner: the "getting wallpapers" panel has a button that opens them.
# The public repository leaves that document out; without it the bundle has no guide and the
# window says so (RecoveryGuide.locate() finds none).
if [ -f "$ROOT/docs/03-library-recovery.md" ]; then
  cp "$ROOT/docs/03-library-recovery.md" "$APP/Contents/Resources/library-recovery.md"
else
  echo "build-app: docs/03-library-recovery.md is not in this checkout; the bundle carries no recovery guide"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
cat > "$APP/Contents/Resources/build-info.txt" <<INFO
Driftglass $VERSION_TEXT (build $BUILD_NUMBER)
seen on this Mac as: $VISIBLE_NAME (CFBundleName and the InfoPlist.strings of ru and en); file name and CFBundleDisplayName Driftglass, identifier local.driftglass.app$([ -n "$ROUND" ] && echo "; round build $ROUND: never installed in /Applications")
app: Packages/DriftglassApp, working tree on commit $HEAD_COMMIT
row helper, Contents/Helpers/driftglass-steamrow: Packages/LibraryKit, working tree on commit $HEAD_COMMIT
subscribe helper, Contents/Helpers/driftglass-steamugc: Packages/LibraryKit, working tree on commit $HEAD_COMMIT (entitlement com.apple.security.cs.disable-library-validation only)
icon: $ICON_FROM
agent, driftglassctl and the scene hosts: $AGENT_FROM
scene engine of driftglass-scenehost-mirage: vendor/mirage ($(sed -n 's/^.*[Cc]ommit[^0-9a-f]*\([0-9a-f]\{7,40\}\).*$/\1/p' "$ROOT/vendor/mirage/PROVENANCE.md" | head -1)), MIT
audio helper, Contents/Helpers/Driftglass Audio.app (driftglass-audio): $AUDIO_NOTE
second scene host, driftglass-scenehost-wm: $([ "$WITH_WM" = "1" ] && echo "bundled, a GPL-3.0 program of its own; WallpaperMachine engine core at $(sed -n 's/^commit //p' "$WM_DIST/BUILD_INFO" | cut -c1-7) with $(grep -c '^patch ' "$WM_DIST/BUILD_INFO") patches; $WM_NOTE" || echo "$WM_NOTE")
no Contents/Frameworks: every program of the bundle loads only libraries of the system
static libraries linked into the scene hosts (tools/static-libs.sh, macOS $(cat "$STATIC/min-system"); licences and provenance in Resources/Licenses):
$(awk -F '\t' '{ printf "  %s %s, %s\n", $1, $2, $5 }' "$STATIC/provenance.tsv")
licence texts of libraries the second engine vendors and links statically:${WM_STATIC_LICENSES:- none copied}
swift: $(swift --version 2>&1 | head -1)
INFO
# The bundle claims the highest minimum system of every program it carries: an app that starts on
# an older system whose agent, command-line client or scene host cannot run there would only say
# "no answer", or show a scene with one engine fewer than it promises. The second scene host
# counts like the others (its engine libraries are built for the system of this Mac, so today it
# is the program that sets the minimum). Read with vtool from the files of the bundle themselves.
minos_of() { vtool -show-build "$1" 2>/dev/null | awk '$1 == "minos" { print $2; exit }'; }
higher_version() {  # prints the higher of two dotted versions (the first on a tie)
  awk -v a="$1" -v b="$2" 'BEGIN {
    na = split(a, x, "."); nb = split(b, y, "."); n = (na > nb ? na : nb)
    for (i = 1; i <= n; i++) { if ((x[i] + 0) > (y[i] + 0)) { print a; exit } if ((x[i] + 0) < (y[i] + 0)) { print b; exit } }
    print a }'
}
MIN_SYSTEM=""
MIN_SETTERS=""
MIN_TABLE=""
while IFS= read -r code; do
  found="$(minos_of "$code")"
  [ -n "$found" ] || { echo "build-app: vtool reports no minimum system for $code" >&2; exit 1; }
  MIN_TABLE="$MIN_TABLE  $(basename "$code") $found"$'\n'
  if [ -z "$MIN_SYSTEM" ]; then
    MIN_SYSTEM="$found"
    MIN_SETTERS="$(basename "$code")"
  elif [ "$found" = "$MIN_SYSTEM" ]; then
    MIN_SETTERS="$MIN_SETTERS, $(basename "$code")"
  elif [ "$(higher_version "$MIN_SYSTEM" "$found")" = "$found" ]; then
    MIN_SYSTEM="$found"
    MIN_SETTERS="$(basename "$code")"
  fi
done < <(programs)
[ -n "$MIN_SYSTEM" ] || { echo "build-app: the bundle carries no program to read a minimum system from" >&2; exit 1; }
echo "minimum system of each program of the bundle (vtool, minos):"
printf '%s' "$MIN_TABLE"
echo "minimum system of the bundle: $MIN_SYSTEM, set by $MIN_SETTERS"
{
  echo "minimum system: bundle $MIN_SYSTEM, set by $MIN_SETTERS; per program:"
  printf '%s' "$MIN_TABLE"
} >> "$APP/Contents/Resources/build-info.txt"
# The static libraries inside the scene hosts were built for one system (tools/static-libs.sh
# takes the bundle's); a bundle that claims an older one than they need would be wrong.
if [ "$(higher_version "$MIN_SYSTEM" "$(cat "$STATIC/min-system")")" != "$MIN_SYSTEM" ]; then
  echo "build-app: the static libraries of the scene hosts were built for macOS $(cat "$STATIC/min-system"), the bundle claims $MIN_SYSTEM" >&2
  exit 1
fi
echo "static libraries in the scene hosts: built for macOS $(cat "$STATIC/min-system")" >> "$APP/Contents/Resources/build-info.txt"
# The usage text of the system-audio permission belongs in this Info.plist too: macOS takes
# Driftglass.app, which contains the audio helper, as the subject of the permission and refuses to
# ask when the subject lacks the text (tools/app-audio-helper.sh usage says why).
AUDIO_USAGE="$("$ROOT/tools/app-audio-helper.sh" usage)"
[ -n "$AUDIO_USAGE" ] || { echo "build-app: tools/app-audio-helper.sh gave no usage text" >&2; exit 1; }
# The names (increment 11 contract, "tools and bundle"): CFBundleName is what the menu bar and the
# permission question show; CFBundleDisplayName must equal the file name, or Finder-level names
# ignore the strings files, which carry the name to show for Russian and English.
COPYRIGHT="Личная программа для этого Mac. Не продукт авторов Wallpaper Engine."
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSAudioCaptureUsageDescription</key><string>$AUDIO_USAGE</string>
    <key>CFBundleIdentifier</key><string>local.driftglass.app</string>
    <key>CFBundleName</key><string>$VISIBLE_NAME</string>
    <key>CFBundleDisplayName</key><string>Driftglass</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>NSHumanReadableCopyright</key><string>$COPYRIGHT</string>
    <key>CFBundleExecutable</key><string>Driftglass</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleDevelopmentRegion</key><string>ru</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_SYSTEM</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST
if [ -n "$ROUND" ]; then
  plutil -insert DriftglassBuildRound -string "$ROUND" "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null
[ "$(plutil -extract NSAudioCaptureUsageDescription raw -o - "$APP/Contents/Info.plist")" = "$AUDIO_USAGE" ] \
  || { echo "build-app: the usage text of the system-audio permission did not reach the app's Info.plist" >&2; exit 1; }
case "$AUDIO_USAGE" in "$VISIBLE_NAME слушает звук"*) ;; *) echo "build-app: the usage text does not begin with «$VISIBLE_NAME слушает звук»" >&2; exit 1 ;; esac
echo "Info.plist of the app: NSAudioCaptureUsageDescription present (the subject of the system-audio permission): «$(printf '%s' "$AUDIO_USAGE" | cut -c1-40)…»"
[ "$(plutil -extract NSHumanReadableCopyright raw -o - "$APP/Contents/Info.plist")" = "$COPYRIGHT" ] \
  || { echo "build-app: NSHumanReadableCopyright did not reach the app's Info.plist" >&2; exit 1; }
[ "$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")" = "$VERSION" ] \
  || { echo "build-app: CFBundleShortVersionString is not $VERSION" >&2; exit 1; }
"$ROOT/tools/app-audio-helper.sh" names "$APP"
echo "  NSHumanReadableCopyright: $COPYRIGHT"
# Read back: no program of the bundle needs a newer system than the bundle says.
DECLARED_MIN="$(plutil -extract LSMinimumSystemVersion raw -o - "$APP/Contents/Info.plist")"
while IFS= read -r code; do
  [ "$(higher_version "$DECLARED_MIN" "$(minos_of "$code")")" = "$DECLARED_MIN" ] \
    || { echo "build-app: $(basename "$code") needs macOS $(minos_of "$code"), the bundle declares $DECLARED_MIN" >&2; exit 1; }
done < <(programs)

# 5. Sign inside-out: the helpers, the audio helper application, then the bundle. Hardened
# runtime everywhere. With the local signing identity of this Mac when it exists (the designated
# requirement then names its certificate: the same for every build, so a privacy permission given
# to the audio helper survives updates), ad hoc otherwise, said in a WARNING. Signing goes only
# through tools/signing-identity.sh codesign, which puts its keychain on the search list for the
# one call and puts the list back.
#
# The scene hosts carry no entitlement (increment 8). Until increment 7 each carried
# com.apple.security.cs.disable-library-validation, because the hardened runtime refuses a library
# that is neither Apple's nor of the program's team, and the Homebrew copies in
# Contents/Frameworks had no team ("mapping process and mapped file (non-platform) have different
# Team IDs"). Now they link those libraries statically and load only the system's, so library
# validation stays on. The audio helper carries com.apple.security.device.audio-input, which the
# hardened runtime requires for audio capture, and nothing else. The agent, driftglassctl and the
# app carry none.
step "signature"
LEAF=""
if IDENTITY_LINES="$("$ROOT/tools/signing-identity.sh" print 2>/dev/null)"; then
  LEAF="$(printf '%s\n' "$IDENTITY_LINES" | sed -n 's/^IDENTITY=//p')"
fi
if [ -n "$LEAF" ]; then
  echo "signing with the local identity of this Mac (certificate $LEAF)"
  SIGNED_WITH="local identity, certificate leaf $LEAF"
  sign() { "$ROOT/tools/signing-identity.sh" codesign "$@"; }
else
  echo "build-app: WARNING: tools/signing-identity.sh print finds no signing identity: everything is signed AD HOC; a permission the owner gives the audio helper will not survive the next build" >&2
  SIGNED_WITH="ad hoc (no local identity)"
  sign() { codesign --sign - "$@"; }
fi
echo "signature: $SIGNED_WITH" >> "$APP/Contents/Resources/build-info.txt"
if [ -n "$LEAF" ]; then
  # Written before anything is signed (the file is sealed with the bundle) and checked after.
  echo "designated requirement of the app: identifier \"local.driftglass.app\" and certificate leaf = H\"$(printf '%s' "$LEAF" | tr '[:upper:]' '[:lower:]')\"" >> "$APP/Contents/Resources/build-info.txt"
fi
"$ROOT/tools/app-audio-helper.sh" entitlements "$WORK/audio.entitlements"
[ ! -e "$APP/Contents/Frameworks" ] || { echo "build-app: the bundle has a Contents/Frameworks, which it must not have" >&2; exit 1; }
sign --force --options runtime --identifier local.driftglass.scenehost.mirage "$HOST"
if [ "$WITH_WM" = "1" ]; then
  # No entitlement either: its script engine is an interpreter (no executable memory is asked
  # for) and its shaders are compiled by Metal.
  sign --force --options runtime --identifier local.driftglass.scenehost.wm "$WM_HOST"
fi
sign --force --options runtime --identifier local.driftglass.agent "$APP/Contents/Helpers/driftglass-agent"
sign --force --options runtime --identifier local.driftglass.ctl "$APP/Contents/Helpers/driftglassctl"
sign --force --options runtime --identifier local.driftglass.steamrow "$ROW_HELPER"
# The one program besides the audio helper with an entitlement: library validation is off for it,
# because the library it loads is signed by Valve (the helper checks that signature itself, against
# Valve's team, before it loads the file).
sign --force --options runtime --identifier local.driftglass.steamugc --entitlements "$WORK/steamugc.entitlements" "$UGC_HELPER"
if [ "$WITH_AUDIO" = "1" ]; then
  # Signed as a bundle (its Info.plist is sealed with it), before the outer bundle.
  sign --force --options runtime --identifier local.driftglass.audio --entitlements "$WORK/audio.entitlements" "$AUDIO_APP"
fi
# The identifier of the outer signature is named, not derived: it is half of the designated
# requirement the owner's permission is stored for, and must not follow CFBundleName.
sign --force --options runtime --identifier local.driftglass.app "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
for code in "$APP" "$APP/Contents/Helpers/driftglass-agent" "$APP/Contents/Helpers/driftglassctl" "$ROW_HELPER" "$UGC_HELPER" "$HOST" "$WM_HOST" "$AUDIO_APP"; do
  [ -e "$code" ] || continue
  codesign -dv "$code" 2>&1 | grep -E "^(Identifier|CodeDirectory|Signature|Authority)" | tr '\n' ' '
  echo
done
# Entitlements: the audio helper has its one, driftglass-steamugc its one, every other program none
# (the scene hosts included, since increment 8). Each scene host runs under the hardened runtime
# with library validation: its code directory carries the runtime flag and no entitlement switches
# validation off.
entitlement_keys() { codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null | tr ',' '\n' | grep -c '"com\.apple' || true; }
for code in "$APP" "$APP/Contents/Helpers/driftglass-agent" "$APP/Contents/Helpers/driftglassctl" "$ROW_HELPER" "$HOST" "$WM_HOST"; do
  [ -e "$code" ] || continue
  [ "$(entitlement_keys "$code")" = "0" ] || { echo "build-app: $code carries an entitlement it must not have" >&2; exit 1; }
done
UGC_SIGNED_KEYS="$(codesign -d --entitlements - --xml "$UGC_HELPER" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)"
[ "$UGC_SIGNED_KEYS" = '{"com.apple.security.cs.disable-library-validation":true}' ] \
  || { echo "build-app: driftglass-steamugc must carry com.apple.security.cs.disable-library-validation and nothing else; it carries: ${UGC_SIGNED_KEYS:-(none)}" >&2; exit 1; }
for code in "$HOST" "$WM_HOST" "$ROW_HELPER" "$UGC_HELPER"; do
  [ -e "$code" ] || continue
  # Read whole first: grep -q would close the pipe early, and with pipefail that is a failure.
  code_directory="$(codesign -dv "$code" 2>&1 | grep '^CodeDirectory ' || true)"
  case "$code_directory" in
    *"(runtime)"*) ;;
    *) echo "build-app: $(basename "$code") is not signed with the hardened runtime ($code_directory)" >&2; exit 1 ;;
  esac
done
if [ "$WITH_WM" = "1" ]; then
  # The package's own proof, on the very file that is carried: no socket and no process-spawning
  # function among its imports.
  "$SOURCES/Packages/SceneHostWM/engine/check-imports.sh" "$WM_HOST" | grep -E "^(ok|FAIL|note: run-time)" | sed 's/^/  wm host imports: /'
  "$SOURCES/Packages/SceneHostWM/engine/check-imports.sh" "$WM_HOST" >/dev/null \
    || { echo "build-app: the second scene host imports a network or process function" >&2; exit 1; }
fi
if [ "$WITH_AUDIO" = "1" ]; then
  # The helper's Info.plist (identifier, names, LSUIElement, the usage text), its one
  # entitlement, the hardened runtime, and with the identity a designated requirement that names
  # the certificate.
  "$ROOT/tools/app-audio-helper.sh" check "$AUDIO_APP" ${LEAF:+"$LEAF"}
fi
echo "entitlements: audio helper: com.apple.security.device.audio-input only; driftglass-steamugc: com.apple.security.cs.disable-library-validation only (hardened runtime); app, agent, driftglassctl, the row helper and both scene hosts: none (hardened runtime with library validation)"
# The designated requirements. With the identity, the WHOLE text of each is compared with the
# expected one: the system stores a privacy permission for the requirement, so a build whose
# requirement reads differently (another identifier because a name changed, another certificate, a
# cdhash because it was signed ad hoc) would lose the owner's permission. The same text is what
# tools/app-install.sh compares with the installed bundle.
LEAF_LOWER="$(printf '%s' "$LEAF" | tr '[:upper:]' '[:lower:]')"
for pair in "$APP|local.driftglass.app" "$AUDIO_APP|local.driftglass.audio" \
            "$APP/Contents/Helpers/driftglass-agent|local.driftglass.agent" "$APP/Contents/Helpers/driftglassctl|local.driftglass.ctl" \
            "$ROW_HELPER|local.driftglass.steamrow" "$UGC_HELPER|local.driftglass.steamugc" \
            "$HOST|local.driftglass.scenehost.mirage" "$WM_HOST|local.driftglass.scenehost.wm"; do
  code="${pair%|*}"
  identifier="${pair#*|}"
  [ -e "$code" ] || continue
  requirement="$(codesign -d -r- "$code" 2>&1 | sed -n 's/^#* *designated => //p')"
  echo "designated requirement of ${code#$OUT/}: $requirement"
  signed_as="$(codesign -dv "$code" 2>&1 | sed -n 's/^Identifier=//p')"
  [ "$signed_as" = "$identifier" ] || { echo "build-app: $code is signed as \"$signed_as\", not \"$identifier\"" >&2; exit 1; }
  if [ -n "$LEAF" ]; then
    expected="identifier \"$identifier\" and certificate leaf = H\"$LEAF_LOWER\""
    [ "$requirement" = "$expected" ] \
      || { echo "build-app: the designated requirement of $code is not the expected text: $expected" >&2; exit 1; }
  fi
done
if [ -n "$LEAF" ]; then
  echo "every designated requirement is the expected text: identifier \"<its identifier>\" and certificate leaf = H\"$LEAF_LOWER\""
fi

# 6. Every program of the bundle refers to the system only (increment 8: no library of the
# bundle's own, no Contents/Frameworks, nothing of Homebrew).
step "references of every program (otool)"
check_references() {  # $1 = a Mach-O file of the bundle
  local file="$1" bad=0 reference entry
  for reference in $(otool -L "$file" | tail -n +2 | awk '{print $1}'); do
    case "$reference" in
      /usr/lib/*|/System/*) ;;
      *) echo "  NOT OF THE SYSTEM: ${file#$APP/} -> $reference"; bad=1 ;;
    esac
  done
  for entry in $(otool -l "$file" | awk '$1 == "cmd" { command = $2 } command == "LC_RPATH" && $1 == "path" { print $2 }'); do
    case "$entry" in
      /usr/lib/*|/System/*) ;;
      *) echo "  NOT OF THE SYSTEM: ${file#$APP/} has the run path $entry"; bad=1 ;;
    esac
  done
  return $bad
}
REFERENCES_OK=1
PROGRAM_COUNT=0
while IFS= read -r code; do
  PROGRAM_COUNT=$((PROGRAM_COUNT + 1))
  check_references "$code" || REFERENCES_OK=0
done < <(programs)
# No dynamic library anywhere in the bundle.
LIBRARIES_IN_BUNDLE="$(find "$APP" -type f \( -name '*.dylib' -o -name '*.so' \) | sed "s|^$APP/|  |")"
[ -z "$LIBRARIES_IN_BUNDLE" ] || { echo "build-app: the bundle carries dynamic libraries:"; echo "$LIBRARIES_IN_BUNDLE"; REFERENCES_OK=0; } >&2
[ ! -e "$APP/Contents/Frameworks" ] || { echo "build-app: the bundle has a Contents/Frameworks" >&2; REFERENCES_OK=0; }
[ "$REFERENCES_OK" = "1" ] || { echo "build-app: a program of the bundle refers to something that is not of the system" >&2; exit 1; }
echo "every reference of the $PROGRAM_COUNT programs is /usr/lib or /System; no run path leaves them; no library in the bundle"

# 7. The versions. The app, the agent, its control tool and both Steam helpers are built from three
# packages that each state the version; a bundle whose programs disagree is refused, unless the
# agent side was deliberately taken from the committed state (then it is a WARNING). The scene
# hosts say the plain version of the release (1.0.0 since round 3 of increment 11, 1.1.0 since
# the increment 12 contract, 1.1.1 since the increment 13 contract; their engines
# keep their own in brackets), the audio helper has no --version (it is never started by a
# build): its version is its Info.plist, checked above.
step "versions"
VERSIONS_OK=1
for pair in "Driftglass|$APP/Contents/MacOS/Driftglass" "driftglass-agent|$APP/Contents/Helpers/driftglass-agent" \
            "driftglassctl|$APP/Contents/Helpers/driftglassctl" "driftglass-steamrow|$ROW_HELPER" "driftglass-steamugc|$UGC_HELPER"; do
  name="${pair%%|*}"
  code="${pair#*|}"
  said="$("$code" --version 2>&1 | head -1)"
  echo "$said"
  if [ "$said" != "$name $VERSION_TEXT" ]; then
    case "$name:$AGENT_FROM" in
      driftglass-agent:pristine*|driftglassctl:pristine*)
        echo "build-app: WARNING: $name says \"$said\", the bundle is $VERSION_TEXT (the agent side is the committed state)" >&2 ;;
      *)
        echo "build-app: $name says \"$said\", expected \"$name $VERSION_TEXT\"" >&2
        VERSIONS_OK=0 ;;
    esac
  fi
done
# The scene hosts carry the plain version of the release they belong to (1.1.1; a round build
# does not name its round in them) and their engine's own in brackets.
for code in "$HOST" "$WM_HOST"; do
  if [ -f "$code" ]; then
    said="$("$code" --version 2>&1 | head -1)"
    echo "$said"
    case "$said" in
      "$(basename "$code") $VERSION "*) ;;
      *)
        case "$AGENT_FROM" in
          pristine*) echo "build-app: WARNING: $(basename "$code") says \"$said\", the bundle is $VERSION (the hosts are the committed state)" >&2 ;;
          *) echo "build-app: $(basename "$code") says \"$said\", expected \"$(basename "$code") $VERSION (…)\"" >&2; VERSIONS_OK=0 ;;
        esac ;;
    esac
  fi
done
if [ "$WITH_AUDIO" = "1" ]; then
  echo "Driftglass Audio.app: Info.plist $(plutil -extract CFBundleShortVersionString raw -o - "$AUDIO_APP/Contents/Info.plist")$([ -n "$ROUND" ] && echo ", round $(plutil -extract DriftglassBuildRound raw -o - "$AUDIO_APP/Contents/Info.plist" 2>/dev/null || echo MISSING)"), build $(plutil -extract CFBundleVersion raw -o - "$AUDIO_APP/Contents/Info.plist") (the helper is not started; it has no --version)"
  [ "$(plutil -extract CFBundleShortVersionString raw -o - "$AUDIO_APP/Contents/Info.plist")" = "$VERSION" ] || VERSIONS_OK=0
  if [ -n "$ROUND" ]; then
    [ "$(plutil -extract DriftglassBuildRound raw -o - "$AUDIO_APP/Contents/Info.plist" 2>/dev/null || true)" = "$ROUND" ] || VERSIONS_OK=0
  fi
fi
echo "bundle: Info.plist $(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")$([ -n "$ROUND" ] && echo ", round $(plutil -extract DriftglassBuildRound raw -o - "$APP/Contents/Info.plist" 2>/dev/null || echo MISSING)"), build $(plutil -extract CFBundleVersion raw -o - "$APP/Contents/Info.plist"); build-info.txt: $(head -1 "$APP/Contents/Resources/build-info.txt")"
[ "$VERSIONS_OK" = "1" ] || { echo "build-app: the programs of the bundle do not all say $VERSION_TEXT" >&2; exit 1; }
# Nothing above may have changed the sealed bundle.
codesign --verify --deep --strict "$APP" || { echo "build-app: the signature of the bundle no longer verifies" >&2; exit 1; }

echo
echo "built: $APP ($(du -sh "$APP" | cut -f1); $(du -sk "$APP" | cut -f1) KiB), agent: $AGENT_FROM"
echo "  of that: Contents/Helpers $(du -sk "$APP/Contents/Helpers" | cut -f1) KiB (driftglass-scenehost-mirage $(du -sk "$HOST" | cut -f1) KiB$([ -f "$WM_HOST" ] && echo ", driftglass-scenehost-wm $(du -sk "$WM_HOST" | cut -f1) KiB")), Contents/MacOS $(du -sk "$APP/Contents/MacOS" | cut -f1) KiB, Contents/Resources $(du -sk "$APP/Contents/Resources" | cut -f1) KiB; no Contents/Frameworks"

if [ "$RUN_SELFTEST" = "1" ]; then
  # (a) The bundled scene host draws the same picture as the host as it was built, while the
  # process cannot read Homebrew at all.
  step "proof of the bundled scene hosts (headless, Homebrew out of reach)"
  rm -rf "$OUT/selftest"
  PROOF="$OUT/selftest/scene-host-proof"
  mkdir -p "$PROOF"
  swift build -c release -j 2 --package-path "$SOURCES/Packages/SceneHostKit" --scratch-path "$WORK/kit-build" --product scenehost-view
  VIEW="$WORK/kit-build/release/scenehost-view"
  swiftc -O -target arm64-apple-macos14.0 "$ROOT/tools/app-compare-png.swift" -o "$WORK/app-compare-png"
  FIXTURES="$SOURCES/Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures"
  NO_HOMEBREW='(version 1)(allow default)(deny file-read* (subpath "/opt/homebrew") (subpath "/usr/local/Cellar") (subpath "/usr/local/opt"))'
  render() {  # $1 = host, $2 = fixture, $3 = picture, $4... = wrapper command
    local host="$1" fixture="$2" picture="$3"
    shift 3
    "$@" "$VIEW" --host "$host" --item "$FIXTURES/$fixture" --size 1280x800 --fps 30 --frames 5 --png "$picture" --timeout 60 \
      ${VIEW_EXTRA[@]+"${VIEW_EXTRA[@]}"} \
      > "$picture.log" 2>&1 || { echo "build-app: scenehost-view failed for $fixture with $host:" >&2; tail -5 "$picture.log" >&2; return 1; }
  }
  VIEW_EXTRA=()
  # Both scenes move with the scene clock (the backdrop's blue is fract(time / 4), 64 levels of
  # 255 per second; dg-synthetic also takes an alpha from a script). The mirage host has drawn
  # frame 5 of dg-corners identically in every run so far, so there every pixel must be the same;
  # for dg-synthetic a small difference per channel is allowed, as before. The second host draws
  # by its engine's own clock: frame 5 of two runs is never quite the same instant (measured: 2
  # levels of blue, nothing in red and green), so the small difference is allowed for both of its
  # scenes. The line of each comparison prints the largest difference per channel.
  prove_host() {  # $1 = engine, $2 = host as built, $3 = host in the bundle, $4, $5 = allowed difference for dg-corners, dg-synthetic, $6... = viewer arguments
    local engine="$1" built="$2" bundled="$3" entry fixture tolerance
    local entries=("dg-corners $4" "dg-synthetic $5")
    shift 5
    for entry in "${entries[@]}"; do
      fixture="${entry% *}"
      tolerance="${entry#* }"
      VIEW_EXTRA=("$@")
      render "$built" "$fixture" "$PROOF/$engine-$fixture-as-built.png"
      render "$bundled" "$fixture" "$PROOF/$engine-$fixture-bundled.png" sandbox-exec -p "$NO_HOMEBREW" env DYLD_FALLBACK_LIBRARY_PATH= DYLD_LIBRARY_PATH=
      "$WORK/app-compare-png" "$PROOF/$engine-$fixture-as-built.png" "$PROOF/$engine-$fixture-bundled.png" "$tolerance"
    done
    echo "the bundled scene host driftglass-scenehost-$engine drew the same pictures without Homebrew"
  }
  prove_host mirage "$HOST_BINARY" "$HOST" 0 24
  if [ "$WITH_WM" = "1" ]; then
    # A scene in which nothing changes gets one frame from this host and then only statistics;
    # the viewer waits for frame 5, so the host is told to publish every frame.
    prove_host wm "$WM_BINARY" "$WM_HOST" 24 24 --host-arg --every-frame
  else
    echo "the second scene host is not in this bundle ($WM_NOTE): nothing to prove for it"
  fi
  # The control. Until increment 7 it was the host as built, which could not start in that sandbox
  # because it loaded Homebrew's libraries; since increment 8 the hosts as built carry no Homebrew
  # library either (and start there too), so the control is the sandbox itself: a file of Homebrew
  # that exists cannot be read inside it. The hosts that drew above did so with Homebrew out of
  # reach.
  CONTROL_FILE=/opt/homebrew/bin/brew
  [ -r "$CONTROL_FILE" ] || { echo "build-app: the control needs a readable $CONTROL_FILE outside the sandbox" >&2; exit 1; }
  if sandbox-exec -p "$NO_HOMEBREW" /bin/cat "$CONTROL_FILE" > /dev/null 2> "$PROOF/sandbox-control.log" \
     || ! grep -q "Operation not permitted" "$PROOF/sandbox-control.log"; then
    echo "build-app: the control failed: the sandbox let $CONTROL_FILE be read, or failed for another reason:" >&2
    head -3 "$PROOF/sandbox-control.log" >&2
    exit 1
  fi
  echo "control: inside that sandbox $CONTROL_FILE cannot be read ($(head -1 "$PROOF/sandbox-control.log"))"
  echo "pictures in $PROOF"

  # (b) The bundled row helper as the program it is, on fake Steam roots in a throw-away folder
  # (status, patch, the patch read back byte by byte, patch again, unpatch, the refusals). Never
  # the real Steam folder: tools/app-steamrow-check.sh says how that is kept.
  step "row helper of the bundle on fake Steam roots (nothing of Steam is touched)"
  "$ROOT/tools/app-steamrow-check.sh" "$ROW_HELPER" --expect-version "$VERSION_TEXT" > "$OUT/selftest/steamrow-check.txt" 2>&1 \
    || { cat "$OUT/selftest/steamrow-check.txt" >&2; echo "build-app: the bundled row helper failed its check" >&2; exit 1; }
  grep -c '^ok ' "$OUT/selftest/steamrow-check.txt" | sed 's/$/ checks ok, 0 failed (build\/selftest\/steamrow-check.txt)/'
  tail -1 "$OUT/selftest/steamrow-check.txt"

  # (b2) The bundled subscribe helper: its version, its signature (runtime, the one entitlement,
  # the identifier) and its refusals. It is in build/, not /Applications, so it never loads the
  # Steam client's library; no subscribe or unsubscribe is ever asked.
  step "subscribe helper of the bundle: version, signature, refusals (the Steam client's library is not loaded)"
  "$ROOT/tools/app-steamugc-check.sh" "$UGC_HELPER" --expect-version "$VERSION_TEXT" > "$OUT/selftest/steamugc-check.txt" 2>&1 \
    || { cat "$OUT/selftest/steamugc-check.txt" >&2; echo "build-app: the bundled subscribe helper failed its check" >&2; exit 1; }
  grep -c '^ok ' "$OUT/selftest/steamugc-check.txt" | sed 's/$/ checks ok, 0 failed (build\/selftest\/steamugc-check.txt)/'
  tail -1 "$OUT/selftest/steamugc-check.txt"

  # (c) The self-test of the application: the whole of it, then its round 1 part by itself (the
  # skeleton and «Мастерская» against the stand-in agent, an in-memory Workshop and a fake Steam
  # tree; no agent process, no launchd job, no network).
  step "self-test of the bundle (shows nothing)"
  # The self-test checks the audio helper itself; with the local identity it also requires that
  # the designated requirements name this certificate.
  SELFTEST_STATUS=0
  DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest" || SELFTEST_STATUS=$?
  step "self-test of the bundle, the round 1 part by itself (shows nothing)"
  rm -rf "$OUT/selftest-round-1"
  mkdir -p "$OUT/selftest-round-1"
  ROUND_STATUS=0
  DRIFTGLASS_SELFTEST_ONLY=round-1 DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest-round-1" || ROUND_STATUS=$?
  # The round 2 part (increment 11, round 2: «Установлено», the playlist strip, «Настройки»,
  # «Мониторы», details and presets) by itself, against the stand-in as well.
  step "self-test of the bundle, the round 2 part by itself (shows nothing)"
  rm -rf "$OUT/selftest-round-2"
  mkdir -p "$OUT/selftest-round-2"
  ROUND2_STATUS=0
  DRIFTGLASS_SELFTEST_ONLY=round-2 DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest-round-2" || ROUND2_STATUS=$?
  # The round 3 part (increment 11, round 3: «Рекомендации», related wallpapers, updates and
  # «Сверить подписки», application rules, hot keys, profiles, -control, the wizard and the small
  # items) by itself, against the stand-in as well.
  step "self-test of the bundle, the round 3 part by itself (shows nothing)"
  rm -rf "$OUT/selftest-round-3"
  mkdir -p "$OUT/selftest-round-3"
  ROUND3_STATUS=0
  DRIFTGLASS_SELFTEST_ONLY=round-3 DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest-round-3" || ROUND3_STATUS=$?
  # The 1.1.0 part (the look, the themes, one-click «Подписаться», the fast Workshop, the sound
  # rule in «Производительность») by itself, against the stand-in and a scripted helper as well.
  step "self-test of the bundle, the 1.1.0 part by itself (shows nothing)"
  rm -rf "$OUT/selftest-v110"
  mkdir -p "$OUT/selftest-v110"
  V110_STATUS=0
  DRIFTGLASS_SELFTEST_ONLY=v110 DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest-v110" || V110_STATUS=$?
  # The 1.1.1 part (the keeper's settings and service through stand-ins, the panel of a reset row,
  # the hand-off of --steam-row-reset, «Удалить…» removing the service first) by itself, against
  # the stand-in as well: no agent process, no launchd job, nothing on screen.
  step "self-test of the bundle, the 1.1.1 part by itself (shows nothing)"
  rm -rf "$OUT/selftest-v111"
  mkdir -p "$OUT/selftest-v111"
  V111_STATUS=0
  DRIFTGLASS_SELFTEST_ONLY=v111 DRIFTGLASS_SELFTEST_CERTIFICATE="$LEAF" "$APP/Contents/MacOS/Driftglass" --selftest "$OUT/selftest-v111" || V111_STATUS=$?
  [ "$SELFTEST_STATUS" = "0" ] || { echo "build-app: the self-test of the bundle failed (exit $SELFTEST_STATUS; build/selftest/selftest-result.json)" >&2; exit 1; }
  [ "$ROUND_STATUS" = "0" ] || { echo "build-app: the round 1 part of the self-test failed (exit $ROUND_STATUS; build/selftest-round-1/selftest-result.json)" >&2; exit 1; }
  [ "$ROUND2_STATUS" = "0" ] || { echo "build-app: the round 2 part of the self-test failed (exit $ROUND2_STATUS; build/selftest-round-2/selftest-result.json)" >&2; exit 1; }
  [ "$ROUND3_STATUS" = "0" ] || { echo "build-app: the round 3 part of the self-test failed (exit $ROUND3_STATUS; build/selftest-round-3/selftest-result.json)" >&2; exit 1; }
  [ "$V110_STATUS" = "0" ] || { echo "build-app: the 1.1.0 part of the self-test failed (exit $V110_STATUS; build/selftest-v110/selftest-result.json)" >&2; exit 1; }
  [ "$V111_STATUS" = "0" ] || { echo "build-app: the 1.1.1 part of the self-test failed (exit $V111_STATUS; build/selftest-v111/selftest-result.json)" >&2; exit 1; }
fi

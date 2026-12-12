#!/bin/bash
# The coordinator's verification of a whole increment: every package rebuilt and tested through
# the build lock, the engine build checked against its patches, the bundle built with its
# self-test, and (when content/real/library exists) every real wallpaper passed through the agent
# of that bundle. One line per step, the logs in a folder.
#
#   tools/verify-all.sh [<log folder>] [--no-bundle]
#
# Default log folder: build/verify-<date-time> (git-ignored). Do NOT wrap this in the build lock:
# every step takes it by itself. Exit status 0 when every step passed.
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
L=""; BUNDLE=1
for argument in "$@"; do
  case "$argument" in
    --no-bundle) BUNDLE=0 ;;
    *) L="$argument" ;;
  esac
done
[ -n "$L" ] || L="$ROOT/build/verify-$(date '+%Y%m%d-%H%M%S')"
mkdir -p "$L" || exit 1
FAILED=""
step() { # name, command...
  local name="$1"; shift
  echo "=== $name: start $(date '+%H:%M:%S')"
  "$@" > "$L/$name.log" 2>&1
  local code=$?
  echo "=== $name: exit $code at $(date '+%H:%M:%S')"
  grep -E 'Test run with|Build complete|^error:|: error:|self-test: [0-9]|compare .* (SAME|DIFFERENT)|entitlements:|every reference|dist/ matches|does not build|bundled the committed|minimum system|row helper check:|steamugc helper check:|install keeper check:|^icon: |every designated requirement|names of Driftglass|^build-app:|^FAIL ' "$L/$name.log" | cut -c1-260 | tail -20
  [ $code -ne 0 ] && FAILED="$FAILED $name"
  return $code
}
echo "=== branch $(git branch --show-current) at $(git rev-parse --short HEAD); $(git status --short | wc -l | tr -d ' ') changed or untracked paths; free disk $(df -g /System/Volumes/Data | awk 'NR==2{print $4}') GiB; logs in $L"
step shk-test tools/swift-test.sh Packages/SceneHostKit
step shm-test tools/swift-test.sh Packages/SceneHostMirage
step wm-engine Packages/SceneHostWM/engine/build-engine.sh --check
step wm-test tools/swift-test.sh Packages/SceneHostWM
step agent-build bash -c 'cd Packages/WallpaperAgent && ../../tools/with-build-lock.sh swift build -j 2'
step agent-test tools/swift-test.sh Packages/WallpaperAgent
step wekit-test tools/swift-test.sh Packages/WEKit
step lib-test tools/swift-test.sh Packages/LibraryKit
step app-build bash -c 'cd Packages/DriftglassApp && ../../tools/with-build-lock.sh swift build -j 2'
step app-test tools/swift-test.sh Packages/DriftglassApp
if [ "$BUNDLE" = "1" ]; then
  # Since increment 6 the bundle must carry the audio helper application. Since increment 11 it
  # carries the row helper driftglass-steamrow too, which build-app.sh --selftest tries on fake
  # Steam roots (tools/app-steamrow-check.sh), and the self-test runs four times: whole, and its
  # round 1, round 2 and round 3 parts by themselves. Since 1.1.0 also the subscribe helper
  # driftglass-steamugc (tools/app-steamugc-check.sh: version, signature, refusals; it never loads
  # the Steam client's library), the icon (said in a line "icon: ...") and the 1.1.0 part of the
  # self-test by itself (five runs in all).
  step app-bundle env DRIFTGLASS_AUDIO_HELPER=required tools/with-build-lock.sh tools/build-app.sh --selftest
  # Since 1.1.1 the keeper of the Steam row: the bundled row helper's `service` against the real
  # launchd of this session with a test label and throw-away folders (build-app.sh --selftest runs
  # the same check without it), and the keeper step of tools/app-install.sh into a throw-away
  # destination with test labels. Both boot their test jobs out in every outcome; macOS may show
  # its notice about a background item for them. Never the real labels, never /Applications.
  if [ -x "$ROOT/build/Driftglass.app/Contents/Helpers/driftglass-steamrow" ]; then
    BUNDLE_VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$ROOT/build/Driftglass.app/Contents/Info.plist" 2>/dev/null)"
    BUNDLE_ROUND="$(plutil -extract DriftglassBuildRound raw -o - "$ROOT/build/Driftglass.app/Contents/Info.plist" 2>/dev/null)"
    BUNDLE_VERSION="$BUNDLE_VERSION${BUNDLE_ROUND:+-$BUNDLE_ROUND}"
    step app-keeper-launchd tools/app-steamrow-check.sh "$ROOT/build/Driftglass.app/Contents/Helpers/driftglass-steamrow" --expect-version "$BUNDLE_VERSION" --launchd
    step app-install-keeper tools/app-install-check.sh
  fi
  if [ -d "$ROOT/content/real/library/base/assets" ] && [ -x "$ROOT/build/Driftglass.app/Contents/Helpers/driftglass-agent" ]; then
    # A synthetic tone (never the owner's sound: the private agent of the pass cannot start the
    # audio helper), so that the wallpapers that react to sound show it.
    step real-pass tools/real-pass.sh --audio 'tone:95+760+3000@-12' --out "$L/real-pass"
    # The table of the pass (grep -E: the sed of macOS has no alternation in a basic expression,
    # so the line that stood here until 0.10.0 printed nothing).
    grep -E '^[A-Za-z0-9_-]+ +(scene|web|REFUSED|video|status unreadable|nothing shown)( |$)' "$L/real-pass/SUMMARY.txt" 2>/dev/null | cut -c1-220
  fi
fi
echo "=== free disk: $(df -g /System/Volumes/Data | awk 'NR==2{print $4}') GiB"
echo "=== processes of ours that are running now (the owner's installed app and its agent, if he uses them, are not ours):"
pgrep -lf 'driftglass|scenehost' | cut -c1-140 || echo "none"
launchctl list 2>/dev/null | grep -i driftglass || echo "no launchd job with driftglass in its label"
echo "=== FAILED STEPS:${FAILED:- none}"
[ -z "$FAILED" ]

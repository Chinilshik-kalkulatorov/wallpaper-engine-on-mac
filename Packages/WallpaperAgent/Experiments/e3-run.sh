#!/bin/bash
# Experiment E3: which window level shows the wallpaper behind the Finder icons and widgets and
# above the system wallpaper. Runs the agent at each candidate level for a few seconds and records
# what the window server reports. See NOTES.md for how to read the result.
#
#   Experiments/e3-run.sh <output folder> [seconds per level]
#
# Environment:
#   CONFIG=release|debug   which build to run (default: release if built, else debug)
#   STACK_CAPTURE=<path>   compiled Experiments/stack-capture.swift; adds one picture per level that
#                          contains ONLY the wallpaper-related windows (never application windows)
#
# This experiment is about where the window is seen, so it does not use the test hook
# DRIFTGLASS_TEST_HIDDEN_WINDOW that every other script and the test suites set (it would put the
# window below the system's desktop picture): run it only when the owner agrees to see it.
#
# The run is meaningful for the stacking question only while a desktop Space is showing (not a
# full-screen app); the script records which of the two was the case. It uses a throw-away run-time
# folder, so the saved wallpaper of the real agent is not touched, and it refuses to start while
# another agent is running.
set -u
PKG="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: e3-run.sh <output folder> [seconds per level]}"
HOLD="${2:-4}"
CONFIG="${CONFIG:-release}"
[ -x "$PKG/.build/$CONFIG/driftglass-agent" ] || CONFIG=debug
AGENT="$PKG/.build/$CONFIG/driftglass-agent"
CTL="$PKG/.build/$CONFIG/driftglassctl"
CLIP="$PKG/../../content/test-clips/drift-2560x1664-30fps-h264.mp4"
INDEX="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"

[ -x "$AGENT" ] || { echo "build the package first" >&2; exit 1; }
[ -f "$CLIP" ] || { echo "test clip missing: $CLIP" >&2; exit 1; }
if pgrep -x driftglass-agent >/dev/null; then echo "an agent is already running; quit it first" >&2; exit 1; fi

mkdir -p "$OUT"
# A short path: Unix socket paths are limited to about 100 bytes.
RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/dg-e3.XXXXXX")"
export DRIFTGLASS_RUNTIME_DIR="$RUNTIME"
trap '"$CTL" quit >/dev/null 2>&1; rm -rf "$RUNTIME"' EXIT

cp -p "$INDEX" "$OUT/Index.before.plist"
shasum -a 256 "$INDEX" | cut -d' ' -f1 > "$OUT/Index.before.sha256"

on_screen_ids() {  # window ids of the on-screen windows at desktop levels, plus the agent's
  sed -n '/^on-screen windows/,/^windows not on screen/p' "$1" | grep -E ' desktop[+-][0-9]+ |<== agent' \
    | sed -E 's/.* window ([0-9]+) .*/\1/'
}

for level in desktop desktop+1 below-icons; do
  echo "== level $level"
  "$AGENT" --level "$level" --no-restore > "$OUT/agent-$level.out" 2>&1 &
  for _ in $(seq 1 50); do [ -S "$RUNTIME/agent.sock" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
  "$CTL" set "$CLIP" > "$OUT/set-$level.txt" 2>&1 || echo "set failed, see $OUT/set-$level.txt"
  perl -e "select(undef,undef,undef,$HOLD)"
  # List, picture, status: in this order and without a pause, because the owner may leave the
  # desktop Space at any moment and the three must describe the same instant.
  "$CTL" windows --off-screen > "$OUT/windows-$level.txt" 2>&1
  if [ -n "${STACK_CAPTURE:-}" ] && [ -x "$STACK_CAPTURE" ]; then
    agent_window="$(grep -E '<== agent' "$OUT/windows-$level.txt" | head -1 | sed -E 's/.* window ([0-9]+) .*/\1/')"
    if sed -n '/^on-screen windows/,/^windows not on screen/p' "$OUT/windows-$level.txt" | grep -q '<== agent'; then
      # shellcheck disable=SC2046
      STACK_FILTER=windows "$STACK_CAPTURE" "$OUT/stack-$level.png" 1470 956 $(on_screen_ids "$OUT/windows-$level.txt") > "$OUT/capture-$level.txt" 2>&1
    elif [ -n "$agent_window" ]; then
      # Not on screen: the picture can only show the agent's own window, not the stack.
      "$STACK_CAPTURE" "$OUT/own-window-$level.png" 735 478 "$agent_window" > "$OUT/capture-$level.txt" 2>&1
    fi
  fi
  "$CTL" status > "$OUT/status-$level.txt" 2>&1
  "$CTL" windows > "$OUT/windows-after-$level.txt" 2>&1
  if sed -n '/^on-screen windows/,/^windows not on screen/p' "$OUT/windows-$level.txt" | grep -q ' Finder ' \
     && grep -q ' Finder ' "$OUT/windows-after-$level.txt"; then
    echo "desktop Space showing: yes (before and after the picture)" | tee "$OUT/space-$level.txt"
  else
    echo "desktop Space showing: NO at the list or right after the picture (full-screen app, or a Space change)" | tee "$OUT/space-$level.txt"
  fi
  tail -1 "$OUT/status-$level.txt"
  sed -n '/^on-screen windows/,/^windows not on screen/p' "$OUT/windows-$level.txt" | grep -E ' desktop[+-][0-9]+ |<== agent'
  "$CTL" quit > /dev/null 2>&1
  # The agent's log tells whether a Space change made it correct its window, and when it played.
  cp "$RUNTIME/agent.log" "$OUT/agent-log-$level.txt" 2>/dev/null
  rm -f "$RUNTIME/agent.log"
done

if cmp -s "$INDEX" "$OUT/Index.before.plist"; then
  echo "system wallpaper Index.plist: byte-identical before and after ($(cat "$OUT/Index.before.sha256"))" | tee "$OUT/index-compare.txt"
else
  echo "system wallpaper Index.plist: CHANGED during the run" | tee "$OUT/index-compare.txt"
fi

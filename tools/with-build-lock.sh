#!/bin/bash
# Runs one build command at a time on this machine.
#
# This Mac has 8 GB of RAM and is already swapping, so parallel compilations can exhaust memory.
# Every build (swift build, swift test, cmake --build, ninja, cargo, make) must be started through
# this wrapper. It waits for the lock, checks free disk space, runs the command at low priority and
# releases the lock when the command ends.
#
# Usage: tools/with-build-lock.sh <command> [args...]
set -uo pipefail

LOCK="/tmp/driftglass-build.lock"
MAX_WAIT_SECONDS="${BUILD_LOCK_MAX_WAIT:-3600}"
MIN_FREE_GIB="${BUILD_MIN_FREE_GIB:-5}"

if [ "$#" -eq 0 ]; then
  echo "usage: $0 <command> [args...]" >&2
  exit 64
fi

free_gib() { df -g /System/Volumes/Data | awk 'NR==2 {print $4}'; }

waited=0
while ! mkdir "$LOCK" 2>/dev/null; do
  holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
    echo "[build-lock] removing stale lock left by pid $holder" >&2
    rm -rf "$LOCK"
    continue
  fi
  if [ "$waited" -ge "$MAX_WAIT_SECONDS" ]; then
    echo "[build-lock] gave up after ${waited}s waiting for pid ${holder:-unknown}" >&2
    exit 75
  fi
  [ $((waited % 60)) -eq 0 ] && echo "[build-lock] waiting for another build (pid ${holder:-unknown}), ${waited}s so far" >&2
  perl -e 'sleep 5'
  waited=$((waited + 5))
done

echo "$$" > "$LOCK/pid"
echo "$*" > "$LOCK/command"
trap 'rm -rf "$LOCK"' EXIT INT TERM

have="$(free_gib)"
if [ "${have:-0}" -lt "$MIN_FREE_GIB" ]; then
  echo "[build-lock] refusing to build: only ${have} GiB free, need at least ${MIN_FREE_GIB}" >&2
  exit 69
fi

echo "[build-lock] acquired after ${waited}s; ${have} GiB free; running: $*" >&2
nice -n 10 "$@"
status=$?
echo "[build-lock] finished with status ${status}; $(free_gib) GiB free" >&2
exit "$status"

#!/bin/bash
# Installs build/Driftglass.app: copies it into /Applications and makes a running agent use the
# new copy.
#
#   tools/app-install.sh [--source <bundle>] [--destination <folder>] [--label <launchd label>] [--dry-run]
#
#   --source       the bundle to install (default: build/Driftglass.app of this project)
#   --destination  the folder it goes into (default: /Applications)
#   --label        the launchd job of the agent (default: local.driftglass.agent; another label is
#                  for trying this script out and must start with "local.driftglass.agent.")
#   --dry-run      say what would be done and change nothing
#
# What it does, in this order:
#   1. checks the source: bundle identifier local.driftglass.app, a valid signature
#      (codesign --verify --deep --strict), the agent inside it. A round build of 1.0.0 (its
#      Info.plist names DriftglassBuildRound: r1, r2) is refused for /Applications: round builds
#      are never installed there (increment 11 contract, "Versions"); another --destination is
#      for trying the script out;
#   2. looks at <destination>/Driftglass.app. Nothing there: fine. A bundle with OUR identifier:
#      it will be replaced. Anything else (another application, a file, a symbolic link, a folder
#      without an Info.plist): the script refuses and touches nothing.
#      A bundle that is there is replaced only by a source with the SAME designated requirement
#      (read from both with `codesign -d -r-`, compared as text): macOS keeps the owner's
#      system-audio permission for that requirement, so a source that reads differently (signed
#      ad hoc, with another certificate, or under another identifier) would lose it. Such a
#      source is refused and nothing is installed (increment 11 contract, "tools and bundle");
#   3. refuses while the window application of the bundle that is to be replaced is running;
#   4. copies the source next to the destination under a temporary name (ditto) and verifies the
#      signature of the copy;
#   5. if launchd has the agent's job loaded: unloads it (the agent ends, the wallpaper goes for
#      a moment), so no running program is replaced under its feet;
#   6. swaps: the old bundle is moved aside, the new one moved into place, the old one removed;
#   7. if the job was loaded: writes the new agent path into the job description it was loaded
#      from (and into the "start at login" copy when there is one), without a restart rule, loads
#      it again and waits until the agent answers. The agent restores its wallpaper itself.
#      Then it asks that agent what it can do: only when it lists `restart-safe` is the restart
#      rule (KeepAlive with SuccessfulExit false) written and the job loaded once more.
#
# It never uses sudo. A destination this user cannot write to is refused with the reason (an
# administrator account can write to /Applications; a standard account cannot). It starts no
# application and does not touch Steam. Exit status: 0 installed (or, with --dry-run, would be),
# 1 refused or failed (nothing half-done is left behind), 64 wrong arguments.
#
# A failure after the swap (step 7) is said in a line that starts with "FAILED", and a job that
# was loaded when the script started is loaded again before the script ends, whatever went wrong:
# the wallpaper is not left without its agent. Paths are never pasted into a command that parses
# them, so a destination with a quote or a space in its name works like any other.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUR_IDENTIFIER="local.driftglass.app"
REAL_LABEL="local.driftglass.agent"
SOURCE="$ROOT/build/Driftglass.app"
DESTINATION="/Applications"
LABEL="$REAL_LABEL"
DRY_RUN=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --source) SOURCE="${2:?--source needs a path}"; shift 2 ;;
    --destination) DESTINATION="${2:?--destination needs a folder}"; shift 2 ;;
    --label) LABEL="${2:?--label needs a label}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) echo "usage: tools/app-install.sh [--source <bundle>] [--destination <folder>] [--label <label>] [--dry-run]" >&2; exit 64 ;;
  esac
done

say() { echo "app-install: $*"; }
refuse() { echo "app-install: REFUSED: $*" >&2; exit 1; }

case "$LABEL" in
  "$REAL_LABEL") ;;
  "$REAL_LABEL".*) echo "$LABEL" | grep -Eq '^[A-Za-z0-9._-]+$' || refuse "the label \"$LABEL\" has characters a launchd label of ours never has" ;;
  *) refuse "the label must be $REAL_LABEL or start with \"$REAL_LABEL.\"; this script reloads no other job" ;;
esac
[ "$(id -u)" != "0" ] || refuse "run it as the user who owns the wallpaper, not as root"

identifier_of() {  # prints CFBundleIdentifier of a bundle, or nothing
  [ -f "$1/Contents/Info.plist" ] || return 0
  plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null || true
}
version_of() {
  [ -f "$1/Contents/Info.plist" ] || return 0
  plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist" 2>/dev/null || true
}

# 1. The source.
[ -d "$SOURCE" ] || refuse "there is no bundle at $SOURCE (build it: tools/with-build-lock.sh tools/build-app.sh)"
SOURCE="$(cd "$SOURCE" && pwd -P)"
[ "$(identifier_of "$SOURCE")" = "$OUR_IDENTIFIER" ] || refuse "$SOURCE is not Driftglass (bundle identifier \"$(identifier_of "$SOURCE")\")"
[ -x "$SOURCE/Contents/MacOS/Driftglass" ] && [ -x "$SOURCE/Contents/Helpers/driftglass-agent" ] \
  || refuse "$SOURCE lacks the application or the agent"
codesign --verify --deep --strict "$SOURCE" 2>/dev/null || refuse "the signature of $SOURCE is not valid (codesign --verify --deep --strict)"
requirement_of() {  # prints the designated requirement of a bundle as text, or nothing
  { codesign -d -r- "$1" 2>&1 || true; } | sed -n 's/^#* *designated => //p' | head -1
}
round_of() {  # prints DriftglassBuildRound of a bundle (r1, r2), or nothing for a release
  [ -f "$1/Contents/Info.plist" ] || return 0
  plutil -extract DriftglassBuildRound raw -o - "$1/Contents/Info.plist" 2>/dev/null || true
}
SOURCE_REQUIREMENT="$(requirement_of "$SOURCE")"
[ -n "$SOURCE_REQUIREMENT" ] || refuse "the designated requirement of $SOURCE cannot be read (codesign -d -r-)"
SOURCE_ROUND="$(round_of "$SOURCE")"

# 2. The destination.
[ -d "$DESTINATION" ] || refuse "the destination folder $DESTINATION does not exist"
DESTINATION="$(cd "$DESTINATION" && pwd -P)"
TARGET="$DESTINATION/Driftglass.app"
[ "$TARGET" != "$SOURCE" ] || refuse "source and destination are the same bundle"
if [ -n "$SOURCE_ROUND" ] && [ "$DESTINATION" = "/Applications" ]; then
  refuse "$SOURCE is a round build ($(version_of "$SOURCE")-$SOURCE_ROUND): round builds of 1.0.0 are never installed in /Applications. Nothing was installed"
fi
REPLACING=0
if [ -L "$TARGET" ]; then
  refuse "$TARGET is a symbolic link, not our bundle; it is left alone"
elif [ -e "$TARGET" ]; then
  [ -d "$TARGET" ] || refuse "$TARGET exists and is not an application bundle; it is left alone"
  found="$(identifier_of "$TARGET")"
  [ "$found" = "$OUR_IDENTIFIER" ] \
    || refuse "$TARGET is something else (bundle identifier \"${found:-none}\", not $OUR_IDENTIFIER); it is left alone"
  REPLACING=1
  # The same designated requirement, or nothing is installed: the owner's permission is kept for
  # the requirement of the bundle that is there. Read only; the installed bundle is not changed.
  TARGET_REQUIREMENT="$(requirement_of "$TARGET")"
  if [ -z "$TARGET_REQUIREMENT" ]; then
    refuse "the designated requirement of the installed $TARGET cannot be read (codesign -d -r-), so it cannot be compared with the source's; nothing was installed. If that bundle is damaged, move it away yourself and run this again"
  fi
  if [ "$SOURCE_REQUIREMENT" != "$TARGET_REQUIREMENT" ]; then
    echo "app-install: designated requirement of the installed bundle: $TARGET_REQUIREMENT" >&2
    echo "app-install: designated requirement of the source:           $SOURCE_REQUIREMENT" >&2
    refuse "the source's designated requirement differs from the installed one: macOS would no longer take it for the same program, and the system-audio permission the owner gave would be lost. Nothing was installed. Build with the signing identity of this Mac (tools/build-app.sh says which it used)"
  fi
fi
[ -w "$DESTINATION" ] || refuse "this user cannot write to $DESTINATION, and this script never uses sudo. Install from an administrator account, or name another folder with --destination (for example ~/Applications)"

# 3. The window application of the bundle that goes must not be running.
running_from_target() {  # prints the pid of a Driftglass process whose program is the one in $TARGET
  local program="$TARGET/Contents/MacOS/Driftglass" pid path
  for pid in $(pgrep -x Driftglass 2>/dev/null || true); do
    path="$(ps -o comm= -p "$pid" 2>/dev/null || true)"
    # The same file, however the path is spelled (device and inode).
    if [ -n "$path" ] && [ "$path" -ef "$program" ]; then echo "$pid"; return 0; fi
  done
  return 1
}
if [ "$REPLACING" = "1" ] && RUNNING_PID="$(running_from_target)"; then
  refuse "Driftglass from $TARGET is running (pid $RUNNING_PID); quit it first. The agent may keep running: it is reloaded here"
fi

# The agent's job, as launchd has it now.
DOMAIN="gui/$(id -u)"
JOB_TARGET="$DOMAIN/$LABEL"
JOB_PRINT="$(launchctl print "$JOB_TARGET" 2>/dev/null || true)"
JOB_LOADED=0
JOB_FILE=""
JOB_PROGRAM=""
JOB_RUNTIME=""
if [ -n "$JOB_PRINT" ]; then
  JOB_LOADED=1
  JOB_FILE="$(echo "$JOB_PRINT" | sed -n 's/^	path = //p' | head -1)"
  JOB_PROGRAM="$(echo "$JOB_PRINT" | awk '/^\targuments = \{/ { inside = 1; next } inside && /^\t\}/ { exit } inside { sub(/^\t\t/, ""); print; exit }')"
  JOB_RUNTIME="$(echo "$JOB_PRINT" | awk '/^\targuments = \{/ { inside = 1; next } inside && /^\t\}/ { exit } inside && take { sub(/^\t\t/, ""); print; exit } inside && /^\t\t--runtime-dir$/ { take = 1 }')"
  case "$JOB_PROGRAM" in
    */driftglass-agent) ;;
    *) refuse "the job $LABEL runs \"$JOB_PROGRAM\", which is not driftglass-agent; it is left alone. Start Driftglass once: it replaces such a job itself" ;;
  esac
  [ -f "$JOB_FILE" ] || refuse "the job $LABEL was loaded from $JOB_FILE, which no longer exists; start Driftglass after installing, it loads the job again"
fi
LOGIN_COPY="$HOME/Library/LaunchAgents/$LABEL.plist"
NEW_AGENT="$TARGET/Contents/Helpers/driftglass-agent"

say "source:      $SOURCE ($(version_of "$SOURCE")${SOURCE_ROUND:+-$SOURCE_ROUND})"
if [ "$REPLACING" = "1" ]; then
  say "requirement: the same as the installed bundle's ($SOURCE_REQUIREMENT)"
else
  say "requirement: $SOURCE_REQUIREMENT (nothing is installed to compare it with)"
fi
if [ "$REPLACING" = "1" ]; then
  say "destination: $TARGET (Driftglass $(version_of "$TARGET") is there and will be replaced)"
else
  say "destination: $TARGET (nothing is there)"
fi
if [ "$JOB_LOADED" = "1" ]; then
  say "agent job:   $LABEL is loaded from $JOB_FILE and runs $JOB_PROGRAM; it will be loaded again with $NEW_AGENT"
else
  say "agent job:   $LABEL is not loaded; nothing to reload (Driftglass starts its agent when it is opened)"
fi
if [ "$DRY_RUN" = "1" ]; then
  say "dry run: nothing was changed"
  exit 0
fi

# 4. The copy, under a temporary name in the same folder, so that the swap is a rename.
INCOMING="$DESTINATION/.Driftglass.app.installing-$$"
OUTGOING="$DESTINATION/.Driftglass.app.previous-$$"
SWAPPED=0
JOB_UNLOADED=0
cleanup() {
  # Whatever happens, no temporary bundle of ours is left in the destination folder.
  [ -d "$INCOMING" ] && rm -rf "$INCOMING"
  if [ -d "$OUTGOING" ]; then
    if [ "$SWAPPED" = "1" ]; then rm -rf "$OUTGOING"; else mv "$OUTGOING" "$TARGET" 2>/dev/null || true; fi
  fi
  # A job that was unloaded here and is not loaded now (the swap did not happen, or something
  # after it failed) is loaded again from its description as that now is.
  if [ "$JOB_UNLOADED" = "1" ] && ! launchctl print "$JOB_TARGET" >/dev/null 2>&1; then
    if launchctl bootstrap "$DOMAIN" "$JOB_FILE" 2>/dev/null; then
      if [ "$SWAPPED" = "0" ]; then
        echo "app-install: the job $LABEL is loaded again as it was" >&2
      else
        echo "app-install: the job $LABEL is loaded again from $JOB_FILE as that file now is; start Driftglass once: it corrects the job itself" >&2
      fi
    else
      echo "app-install: FAILED: the job $LABEL is not loaded and could not be loaded from $JOB_FILE; start Driftglass: it loads the job again" >&2
    fi
  fi
  return 0
}
trap cleanup EXIT
ditto "$SOURCE" "$INCOMING"
codesign --verify --deep --strict "$INCOMING" 2>/dev/null || refuse "the copy in $DESTINATION did not keep a valid signature; nothing was replaced"

wait_until_unloaded() {
  local tries=0
  while launchctl print "$JOB_TARGET" >/dev/null 2>&1; do
    tries=$((tries + 1))
    [ "$tries" -le 60 ] || return 1
    perl -e 'select(undef, undef, undef, 0.25)'
  done
}
bootstrap_job() {
  local tries=0
  until launchctl bootstrap "$DOMAIN" "$JOB_FILE" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -le 8 ] || return 1
    perl -e 'select(undef, undef, undef, 0.5)'
  done
}
ctl() {  # the client of the bundle that was just installed, against the run-time directory of the job
  if [ -n "$JOB_RUNTIME" ]; then
    DRIFTGLASS_RUNTIME_DIR="$JOB_RUNTIME" "$TARGET/Contents/Helpers/driftglassctl" "$@"
  else
    env -u DRIFTGLASS_RUNTIME_DIR "$TARGET/Contents/Helpers/driftglassctl" "$@"
  fi
}
wait_until_answering() {
  local tries=0
  until ctl --timeout 2 status >/dev/null 2>&1; do
    tries=$((tries + 1))
    [ "$tries" -le 60 ] || return 1
    perl -e 'select(undef, undef, undef, 0.25)'
  done
}
set_rule() {  # $1 = file, $2 = on|off: the job description with or without the restart rule
  /usr/libexec/PlistBuddy -c "Delete :KeepAlive" "$1" >/dev/null 2>&1 || true
  if [ "$2" = "on" ]; then
    /usr/libexec/PlistBuddy -c "Add :KeepAlive dict" -c "Add :KeepAlive:SuccessfulExit bool false" "$1" >/dev/null
  fi
}
point_at_new_agent() {  # $1 = a job description of ours; returns 1 when it could not be written
  [ "$(/usr/libexec/PlistBuddy -c "Print :Label" "$1" 2>/dev/null || true)" = "$LABEL" ] || return 0
  # The change is made in a copy and moved over the description only when it is whole, so a
  # failure leaves the description as it was. plutil takes the path as an argument of its own:
  # nothing in it is parsed (PlistBuddy's command text breaks on a quote character in the path).
  # "plutil -replace" on an array index INSERTS on this macOS (tried: the old path stayed as the
  # second argument), so the first argument is removed and the new one inserted in its place.
  local draft="$1.installing-$$" count
  cp "$1" "$draft" 2>/dev/null || return 1
  count="$(/usr/libexec/PlistBuddy -c "Print :ProgramArguments" "$draft" 2>/dev/null | wc -l | tr -d ' ')"
  if plutil -remove ProgramArguments.0 "$draft" >/dev/null 2>&1 \
     && plutil -insert ProgramArguments.0 -string "$NEW_AGENT" "$draft" >/dev/null 2>&1 \
     && set_rule "$draft" off \
     && plutil -lint "$draft" >/dev/null 2>&1 \
     && [ "$(plutil -extract ProgramArguments.0 raw -o - "$draft" 2>/dev/null)" = "$NEW_AGENT" ] \
     && [ "$(/usr/libexec/PlistBuddy -c "Print :ProgramArguments" "$draft" 2>/dev/null | wc -l | tr -d ' ')" = "$count" ] \
     && mv -f "$draft" "$1"; then
    return 0
  fi
  rm -f "$draft"
  return 1
}

# 5. The agent ends before its program is replaced.
if [ "$JOB_LOADED" = "1" ]; then
  launchctl bootout "$JOB_TARGET" 2>/dev/null || true
  wait_until_unloaded || refuse "the job $LABEL did not unload within 15 s; nothing was replaced"
  JOB_UNLOADED=1
  say "the job $LABEL is unloaded"
fi

# 6. The swap.
if [ "$REPLACING" = "1" ]; then mv "$TARGET" "$OUTGOING"; fi
if ! mv "$INCOMING" "$TARGET"; then
  [ "$REPLACING" = "1" ] && mv "$OUTGOING" "$TARGET"
  refuse "the new bundle could not be moved into place; the old one is back"
fi
SWAPPED=1
[ -d "$OUTGOING" ] && rm -rf "$OUTGOING"
say "installed: $TARGET ($(version_of "$TARGET"))"

# 7. The job again, with the agent of the new bundle.
if [ "$JOB_LOADED" = "1" ]; then
  # Every step is checked here by hand (no reliance on "set -e"): whatever fails is said, and the
  # exit trap loads the job again when it is not loaded by then.
  if ! point_at_new_agent "$JOB_FILE"; then
    say "FAILED: the path of the new agent could not be written into $JOB_FILE"
    exit 1
  fi
  if [ -f "$LOGIN_COPY" ] && [ "$LOGIN_COPY" != "$JOB_FILE" ]; then
    point_at_new_agent "$LOGIN_COPY" || say "note: the start-at-login copy $LOGIN_COPY could not be updated; Driftglass corrects it when it is opened"
  fi
  bootstrap_job || { say "FAILED: launchctl bootstrap of $JOB_FILE; start Driftglass, it loads the job again"; exit 1; }
  wait_until_answering || { say "FAILED: the job $LABEL is loaded, but the agent does not answer; see agent-launchd.log in its run-time directory"; exit 1; }
  say "the job $LABEL is loaded again and the agent answers: $(ctl --version 2>/dev/null | head -1)"
  # The restart rule only for an agent that says it is safe to restart.
  if ctl capabilities 2>/dev/null | grep -qx "restart-safe"; then
    if ! set_rule "$JOB_FILE" on; then
      say "FAILED: the restart rule could not be written into $JOB_FILE; the job runs without it"
      exit 1
    fi
    if [ -f "$LOGIN_COPY" ] && [ "$LOGIN_COPY" != "$JOB_FILE" ] && [ "$(/usr/libexec/PlistBuddy -c "Print :Label" "$LOGIN_COPY" 2>/dev/null || true)" = "$LABEL" ]; then
      set_rule "$LOGIN_COPY" on || say "note: the restart rule could not be written into $LOGIN_COPY"
    fi
    launchctl bootout "$JOB_TARGET" 2>/dev/null || true
    wait_until_unloaded || { say "FAILED: the job did not unload for the restart rule"; exit 1; }
    bootstrap_job || { say "FAILED: launchctl bootstrap with the restart rule"; exit 1; }
    wait_until_answering || { say "FAILED: the agent does not answer after the job was loaded with the restart rule"; exit 1; }
    say "the agent lists restart-safe: the job has the restart rule (launchd starts the agent again after a failure)"
  else
    say "the agent does not list restart-safe: the job has no restart rule"
  fi
  launchctl print "$JOB_TARGET" 2>/dev/null | awk '/^\targuments = \{/ { inside = 1; next } inside && /^\t\}/ { exit } inside { sub(/^\t\t/, "app-install: the job now runs "); print; exit }'
fi
say "done"

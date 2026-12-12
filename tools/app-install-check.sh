#!/bin/bash
# Tries the keeper step of tools/app-install.sh (1.1.1, increment 13 contract, rule 4) on folders
# of its own: a destination folder, a support folder, a LaunchAgents folder and a fake Steam root,
# all in a throw-away folder under $TMPDIR (with spaces in their names), the agent label
# local.driftglass.agent.test-installcheck-<pid> (never loaded) and the keeper label
# local.driftglass.steamrow.test-installcheck-<pid>. Never /Applications, never the real labels,
# never ~/Library/LaunchAgents, never the Steam folder or the application's support folder.
#
#   tools/app-install-check.sh [--source <bundle>] [--keep]
#
#   --source   the bundle to install (default: build/Driftglass.app); it must carry a
#              driftglass-steamrow with `service` (1.1.1)
#   --keep     leave the throw-away folder in place and print its path
#
# What it runs, one line each ("ok" or "FAIL"):
#   the refusals of the keeper options; --dry-run with keep on and the row installed (says
#   "will be installed", changes nothing), with keep off, with the row not installed; an install
#   into the throw-away destination (the bundle copied, the keeper installed with the new
#   bundle's helper and running on the fake Steam root under the test label); --dry-run again
#   (says "will be reloaded"); a second install over the first (the keeper reloaded: a new
#   process of the new copy); `service remove` of the test label. The test label is booted out
#   and its files deleted in every outcome; the last line says whether launchd still knows it.
#
# It bootstraps a real launchd job (the test label) in this session: macOS may show its notice
# about a background item ("driftglass-steamrow"). The keeper of that job sees the real process
# table (a running Steam client counts) and only ever reads and writes the fake Steam root; with a
# fake root it never starts a window. Exit status: 0 when every line is ok, 1 otherwise, 64 wrong
# arguments.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/build/Driftglass.app"
KEEP=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --source) SOURCE="${2:?--source needs a bundle}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    *) echo "usage: tools/app-install-check.sh [--source <bundle>] [--keep]" >&2; exit 64 ;;
  esac
done
[ -x "$SOURCE/Contents/Helpers/driftglass-steamrow" ] || { echo "app-install-check: no driftglass-steamrow in $SOURCE" >&2; exit 64; }
SOURCE="$(cd "$SOURCE" && pwd -P)"
case "$SOURCE" in /Applications/*) echo "app-install-check: the source lies in /Applications; this check never runs the installed bundle" >&2; exit 64 ;; esac

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/dg-installcheck.XXXXXX")" || exit 1
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
UID_NOW="$(id -u)"
KEEPER_LABEL="local.driftglass.steamrow.test-installcheck-$$"
AGENT_LABEL="local.driftglass.agent.test-installcheck-$$"
DEST="$SCRATCH/test applications"
SUPPORT="$SCRATCH/test support"
AGENTS="$SCRATCH/test LaunchAgents"
STEAM="$SCRATCH/test Steam"
NEW_HELPER="$DEST/Driftglass.app/Contents/Helpers/driftglass-steamrow"
mkdir -p "$DEST" "$SUPPORT" "$AGENTS" "$STEAM/steamapps/common/wallpaper_engine"

known() { launchctl print "gui/$UID_NOW/$KEEPER_LABEL" >/dev/null 2>&1; }
cleanup() {
  if known; then
    launchctl bootout "gui/$UID_NOW/$KEEPER_LABEL" >/dev/null 2>&1
    echo "app-install-check: the job $KEEPER_LABEL was still loaded at the end and was booted out" >&2
  fi
  if [ "$KEEP" = "1" ]; then
    echo "app-install-check: kept $SCRATCH"
  else
    case "$SCRATCH" in */dg-installcheck.*) rm -rf "$SCRATCH" ;; esac
  fi
}
trap cleanup EXIT

FAILED=""
check() {  # name, condition (0 = true), detail
  if [ "$2" = "0" ]; then echo "ok   $1${3:+ : $3}"; else echo "FAIL $1${3:+ : $3}"; FAILED="$FAILED; $1"; fi
}
manifest() {  # StateFlags (invented values)
  printf '"AppState"\n{\n\t"appid"\t\t"431960"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"wallpaper_engine"\n\t"buildid"\t\t"1234"\n}\n' "$1" \
    > "$STEAM/steamapps/appmanifest_431960.acf"
}
settings() { printf '%s\n' "$1" > "$SUPPORT/steamrow-settings.json"; }
installer() {  # runs tools/app-install.sh with the folders of this check; output in $OUT, status in $CODE
  OUT="$(env -u DRIFTGLASS_STEAMROW_ALLOW_REAL "$ROOT/tools/app-install.sh" --source "$SOURCE" --destination "$DEST" --label "$AGENT_LABEL" "$@" 2>&1 </dev/null)"
  CODE=$?
}
keeper_options=(--keeper-label "$KEEPER_LABEL" --keeper-support "$SUPPORT" --keeper-launch-agents "$AGENTS" --keeper-steam-root "$STEAM")
has() { printf '%s\n' "$OUT" | grep -Fq -- "$1"; }
line() { printf '%s\n' "$OUT" | grep -F -- "$1" | head -1 | cut -c1-300; }
untouched() { [ -z "$(ls -A "$DEST")" ] && [ ! -e "$SUPPORT/launchd" ] && [ -z "$(ls -A "$AGENTS")" ] && ! known; }
json_value() { printf '%s' "$1" | plutil -extract "$2" raw -o - - 2>/dev/null || true; }
# The same file however the path is spelled: launchd and the helper say /var/folders/..., where
# `pwd -P` says /private/var/folders/... (in /Applications the two spellings are one).
same() { [ -n "$1" ] && [ "$1" -ef "$2" ]; }
runs_new() { same "$(printf '%s\n' "$OUT" | grep -F -- "$1" | head -1 | sed -n 's/.*runs \(.*\)).*/\1/p')" "$NEW_HELPER"; }

# 1. The refusals of the keeper options (before anything is read).
installer --dry-run --keeper-label "$KEEPER_LABEL"
check "REFUSED: a test keeper label without its folders" "$([ "$CODE" = 1 ] && has "needs --keeper-support"; echo $?)" "exit $CODE"
installer --dry-run --keeper-support "$SUPPORT"
check "REFUSED: keeper folders with the real keeper label" "$([ "$CODE" = 1 ] && has "are for a test keeper label"; echo $?)" "exit $CODE"
installer --dry-run --keeper-label local.driftglass.other "${keeper_options[@]:2}"
check "REFUSED: a keeper label that is neither the real one nor a test label" "$([ "$CODE" = 1 ] && has "the keeper label must be"; echo $?)" "exit $CODE"

# 2. --dry-run: says which, changes nothing.
manifest 4
installer --dry-run "${keeper_options[@]}"
check "dry run, not loaded, keep on (no settings file), row installed: it will be installed with the new bundle's helper" \
  "$([ "$CODE" = 0 ] && has "keeper:      $KEEPER_LABEL is not loaded; keep is on and the row is installed: it will be installed with $NEW_HELPER (service install); steamrow-settings.json: keep true, onReset ask" && has "dry run: nothing was changed" && untouched; echo $?)" \
  "$(line 'keeper: ')"
settings '{"keep":false,"onReset":"ask"}'
installer --dry-run "${keeper_options[@]}"
check "dry run, keep off: not installed" \
  "$([ "$CODE" = 0 ] && has "is not loaded and is not installed: «Возвращать кнопку «ЗАПУСТИТЬ» в Steam» is off (steamrow-settings.json: keep false, onReset ask)" && untouched; echo $?)" "$(line 'keeper: ')"
settings '{"keep":true,"onReset":"restart"}'
manifest 2
installer --dry-run "${keeper_options[@]}"
check "dry run, the row not installed (StateFlags without bit 4): not installed" \
  "$([ "$CODE" = 0 ] && has "is not loaded and is not installed: the row of Wallpaper Engine is not installed in Steam" && untouched; echo $?)" "$(line 'keeper: ')"
manifest 4

# 3. An install into the throw-away destination: the keeper is installed with the new bundle's helper.
installer "${keeper_options[@]}"
check "install: the bundle copied, the keeper installed with the new bundle's helper" \
  "$([ "$CODE" = 0 ] && has "app-install: keeper: $KEEPER_LABEL installed (pid " && runs_new "app-install: keeper: $KEEPER_LABEL installed" && has "app-install: done" && known; echo $?)" \
  "exit $CODE; $(line 'keeper: ')"
STATUS="$(env -u DRIFTGLASS_STEAMROW_ALLOW_REAL "$NEW_HELPER" service status --json --label "$KEEPER_LABEL" --support "$SUPPORT" --launch-agents "$AGENTS" </dev/null)"
FIRST_PID="$(json_value "$STATUS" pid)"
check "install: launchd runs the keeper of the new copy on the fake root (settings read: onReset restart)" \
  "$([ "$(json_value "$STATUS" loaded)" = true ] && [ -n "$FIRST_PID" ] && same "$(json_value "$STATUS" program)" "$NEW_HELPER" \
     && [ "$(json_value "$STATUS" settings.onReset)" = restart ] && [ -f "$AGENTS/$KEEPER_LABEL.plist" ] && [ -f "$SUPPORT/launchd/$KEEPER_LABEL.plist" ]; echo $?)" \
  "pid $FIRST_PID, program $(json_value "$STATUS" program)"
for _ in $(seq 1 100); do grep -q 'keeper started' "$SUPPORT/steamrow.log" 2>/dev/null && break; perl -e 'select(undef, undef, undef, 0.1)'; done
check "install: the keeper logs in the test support folder, on the test Steam root" \
  "$(grep -Fq "watch: a test Steam folder $STEAM" "$SUPPORT/steamrow.log" 2>/dev/null && grep -q 'keeper started, version ' "$SUPPORT/steamrow.log"; echo $?)" \
  "$(grep 'keeper started' "$SUPPORT/steamrow.log" 2>/dev/null | head -1 | cut -c1-120)"

# 4. --dry-run with the keeper loaded; then a second install over the first: reloaded.
installer --dry-run "${keeper_options[@]}"
check "dry run, loaded: it will be reloaded" \
  "$([ "$CODE" = 0 ] && has "keeper:      $KEEPER_LABEL is loaded (pid $FIRST_PID, runs " && has "; it will be reloaded with $NEW_HELPER (service install --reload)" \
     && same "$(printf '%s\n' "$OUT" | grep -F 'is loaded (pid' | sed -n 's/.*, runs \(.*\)); it will be reloaded.*/\1/p')" "$NEW_HELPER" && has "will be replaced"; echo $?)" "$(line 'keeper: ')"
installer "${keeper_options[@]}"
STATUS="$(env -u DRIFTGLASS_STEAMROW_ALLOW_REAL "$NEW_HELPER" service status --json --label "$KEEPER_LABEL" --support "$SUPPORT" --launch-agents "$AGENTS" </dev/null)"
SECOND_PID="$(json_value "$STATUS" pid)"
check "install over the first: the keeper reloaded, a new process of the new copy" \
  "$([ "$CODE" = 0 ] && has "app-install: keeper: $KEEPER_LABEL reloaded (pid " && [ -n "$SECOND_PID" ] && [ "$SECOND_PID" != "$FIRST_PID" ] \
     && same "$(json_value "$STATUS" program)" "$NEW_HELPER" && runs_new "app-install: keeper: $KEEPER_LABEL reloaded" && ! kill -0 "$FIRST_PID" 2>/dev/null; echo $?)" \
  "exit $CODE; pid $FIRST_PID -> $SECOND_PID; $(line 'keeper: ')"
check "install over the first: the old keeper ended by TERM" "$(grep -q 'keeper ended: TERM' "$SUPPORT/steamrow.log" 2>/dev/null; echo $?)"

# 5. The test label removed again.
REMOVED="$(env -u DRIFTGLASS_STEAMROW_ALLOW_REAL "$NEW_HELPER" service remove --json --label "$KEEPER_LABEL" --support "$SUPPORT" --launch-agents "$AGENTS" </dev/null)"
check "service remove: booted out, both files deleted" \
  "$([ "$(json_value "$REMOVED" result)" = removed ] && ! known && [ ! -e "$AGENTS/$KEEPER_LABEL.plist" ] && [ ! -e "$SUPPORT/launchd/$KEEPER_LABEL.plist" ]; echo $?)" \
  "result $(json_value "$REMOVED" result)"
check "nothing left behind: launchctl print gui/$UID_NOW/$KEEPER_LABEL fails" "$(! known; echo $?)"

echo "install keeper check: ${FAILED:+FAILED: ${FAILED#; }}${FAILED:-ok} ($SOURCE)"
[ -z "$FAILED" ]

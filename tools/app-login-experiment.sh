#!/bin/bash
# Experiment behind the "start at login" switch: which mechanism works for an ad-hoc signed
# application on this macOS. It builds a throw-away bundle with its own bundle identifier
# (local.driftglass.experiment.login) and its own job label, tries SMAppService.agent, then a job
# description under ~/Library/LaunchAgents, and removes everything it made. It never touches the
# label of the real job (local.driftglass.agent).
#
# Usage: tools/app-login-experiment.sh <scratch dir>        (the scratch dir must exist)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH="${1:?usage: tools/app-login-experiment.sh <scratch dir>}"
APP="$SCRATCH/DriftglassLoginExperiment.app"
EXE="$APP/Contents/MacOS/LoginItemExperiment"
LABEL="local.driftglass.experiment.login.agent"
FILE_LABEL="local.driftglass.experiment.loginfile"
FILE_PLIST="$HOME/Library/LaunchAgents/$FILE_LABEL.plist"
DOMAIN="gui/$(id -u)"

cleanup() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null
  launchctl bootout "$DOMAIN/$FILE_LABEL" 2>/dev/null
  rm -f "$FILE_PLIST"
  [ -x "$EXE" ] && "$EXE" unregister >/dev/null 2>&1
  rm -rf "$APP"
}
trap cleanup EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchAgents"
"$ROOT/tools/with-build-lock.sh" swiftc -O -target arm64-apple-macos14.0 \
  "$ROOT/tools/app-experiments/LoginItemExperiment.swift" -o "$EXE" || exit 1

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.driftglass.experiment.login</string>
  <key>CFBundleName</key><string>DriftglassLoginExperiment</string>
  <key>CFBundleExecutable</key><string>LoginItemExperiment</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
cat > "$APP/Contents/Library/LaunchAgents/$LABEL.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>BundleProgram</key><string>Contents/MacOS/LoginItemExperiment</string>
  <key>ProgramArguments</key><array>
    <string>LoginItemExperiment</string><string>helper</string><string>$SCRATCH/smappservice-marker.txt</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
PLIST
codesign --force --options runtime --sign - "$APP" || exit 1
codesign --verify --deep --strict "$APP" || exit 1
codesign -dv "$APP" 2>&1 | grep -E "Signature|flags|Identifier" | sed 's/^/  /'

echo "=== A. SMAppService.agent with a job description inside the bundle ==="
rm -f "$SCRATCH/smappservice-marker.txt"
"$EXE" status
"$EXE" register; registered=$?
perl -e 'select(undef,undef,undef,1.5)'
"$EXE" status
echo "--- launchctl print $DOMAIN/$LABEL"
launchctl print "$DOMAIN/$LABEL" 2>&1 | grep -E "^\S|path =|state =|program =|pid =|Could not|managed|parent bundle" | sed 's/^/  /'
echo "--- marker written by the job:"; cat "$SCRATCH/smappservice-marker.txt" 2>/dev/null || echo "  (no marker: the job did not run)"
"$EXE" unregister
perl -e 'select(undef,undef,undef,1.5)'
"$EXE" status
echo "--- launchctl print after unregister (expected: not found)"
launchctl print "$DOMAIN/$LABEL" 2>&1 | head -2 | sed 's/^/  /'

echo "=== B. A job description under ~/Library/LaunchAgents ==="
rm -f "$SCRATCH/file-marker.txt"
cat > "$FILE_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$FILE_LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$EXE</string><string>helper</string><string>$SCRATCH/file-marker.txt</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
PLIST
plutil -lint "$FILE_PLIST"
launchctl bootstrap "$DOMAIN" "$FILE_PLIST"; echo "bootstrap status: $?"
perl -e 'select(undef,undef,undef,1.5)'
launchctl print "$DOMAIN/$FILE_LABEL" 2>&1 | grep -E "^\S|path =|state =|program =|pid =|Could not" | sed 's/^/  /'
echo "--- marker written by the job:"; cat "$SCRATCH/file-marker.txt" 2>/dev/null || echo "  (no marker: the job did not run)"
launchctl bootout "$DOMAIN/$FILE_LABEL"; echo "bootout status: $?"
rm -f "$FILE_PLIST"

echo "=== traces after the experiment (all three must report nothing) ==="
perl -e 'select(undef,undef,undef,1.0)'
launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 && echo "STILL LOADED: $LABEL"
launchctl print "$DOMAIN/$FILE_LABEL" >/dev/null 2>&1 && echo "STILL LOADED: $FILE_LABEL"
ls "$HOME/Library/LaunchAgents" | grep -i driftglass && echo "STILL A FILE under ~/Library/LaunchAgents"
echo "done"

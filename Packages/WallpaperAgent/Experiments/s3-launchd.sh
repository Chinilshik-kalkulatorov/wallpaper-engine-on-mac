#!/bin/bash
# Increment 3 check: the agent as a throw-away launchd job with a restart rule (KeepAlive with
# SuccessfulExit false), as the window app may run it later.
# 1. A scene host that ignores the end of its input and of its parent (the test host's
#    --fault ignore-eof) is still gone after the agent was killed, because launchd ends what is
#    left of the job's process group.
# 2. A kill is followed by a restart that restores; two kills in a row by a start that does not.
# 3. A second agent exits with status 0, and a requested stop is not followed by a restart.
# The job is removed at the end; nothing is written to ~/Library/LaunchAgents. About 20 s.
#
#   Packages/WallpaperAgent/Experiments/s3-launchd.sh <build dir with driftglass-agent, driftglassctl and scenehost-test>
# (the debug build directory of this package after `tools/swift-test.sh Packages/WallpaperAgent`).
set -u
BIN="$1"
R=$(mktemp -d "$TMPDIR/dgl.XXXXXX"); chmod 700 "$R"; mkdir -p "$R/assets" "$R/item"
printf '{"type":"scene","file":"scene.json","title":"launchd check"}' > "$R/item/project.json"; printf '{}' > "$R/item/scene.json"
LABEL="local.driftglass.test.restart$$"
DOMAIN="gui/$(id -u)"
cat > "$R/job.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>Label</key><string>$LABEL</string>
 <key>ProgramArguments</key><array><string>$BIN/driftglass-agent</string><string>--runtime-dir</string><string>$R</string><string>--no-status-item</string></array>
 <key>EnvironmentVariables</key><dict>
  <key>DRIFTGLASS_SCENEHOST_MIRAGE</key><string>$BIN/scenehost-test</string>
  <key>DRIFTGLASS_ASSETS</key><string>$R/assets</string>
  <key>DRIFTGLASS_TEST_IGNORE_OCCLUSION</key><string>1</string>
  <key>DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP</key><string>1</string>
  <key>DRIFTGLASS_TEST_HIDDEN_WINDOW</key><string>1</string>
  <key>DRIFTGLASS_TEST_SCENEHOST_ARGS</key><string>--fault ignore-eof</string>
 </dict>
 <key>RunAtLoad</key><true/>
 <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
 <key>ThrottleInterval</key><integer>2</integer>
 <key>LimitLoadToSessionType</key><string>Aqua</string>
 <key>ProcessType</key><string>Interactive</string>
 <key>StandardOutPath</key><string>$R/job.log</string>
 <key>StandardErrorPath</key><string>$R/job.log</string>
</dict></plist>
PLIST
export DRIFTGLASS_RUNTIME_DIR="$R"
ctl() { "$BIN/driftglassctl" "$@"; }
field() { ctl --json status 2>/dev/null | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)['state']
except Exception:
    print('none'); sys.exit()
x=d['displays'][0]; w=x.get('wallpaper'); s=(w or {}).get('renderer',{}).get('scene',{}) if w else {}
print({'agent':d['pid'],'host':s.get('hostPid',0),'wallpaper':(w or {}).get('kind'),'skipped':d.get('restoreSkipped')}['$1'])"; }
waitagent() { for i in $(seq 1 100); do P=$(field agent); [ "$P" != "none" ] && [ "$P" != "${1:-x}" ] && { echo "$P"; return; }; sleep 0.2; done; echo none; }
jobstate() { launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -E "^\s*(state|pid|last exit code|runs) =" | tr -s ' \t' ' ' | tr '\n' ';'; }

launchctl bootstrap "$DOMAIN" "$R/job.plist" || { echo "bootstrap failed"; rm -rf "$R"; exit 1; }
A1=$(waitagent); echo "started under launchd: agent $A1, parent $(ps -o ppid= -p "$A1" | tr -d ' ')"
ctl set "$R/item" > /dev/null; H1=$(field host)
echo "scene set: host $H1 (it ignores the end of its input and of its parent); process group of the agent $(ps -o pgid= -p "$A1" | tr -d ' '), of the host $(ps -o pgid= -p "$H1" | tr -d ' ')"
kill -9 "$A1"; sleep 1.5
if kill -0 "$H1" 2>/dev/null; then echo "1. host $H1 SURVIVED the kill of its agent under launchd"; kill -9 "$H1"; else echo "1. host $H1 is gone after its agent was killed with SIGKILL under launchd"; fi
A2=$(waitagent "$A1"); echo "2. restarted by launchd after the kill: agent $A2 ($(jobstate))"
sleep 1.5; echo "   it restored: wallpaper $(field wallpaper), restoreSkipped: $(field skipped)"
H2=$(field host); kill -9 "$A2"; sleep 1.5; kill -0 "$H2" 2>/dev/null && { echo "   host $H2 survived"; kill -9 "$H2"; }
A3=$(waitagent "$A2"); sleep 1.5; echo "   after the second kill in a row: agent $A3, wallpaper $(field wallpaper), restoreSkipped: $(field skipped)"
"$BIN/driftglass-agent" --runtime-dir "$R" --no-status-item > "$R/second.out" 2>&1; echo "3. a second agent exits with status $? ($(cat "$R/second.out"))"
ctl quit > /dev/null; sleep 4
echo "   after a requested stop: agent answering: $(field agent); launchd says: $(jobstate)"
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null; sleep 0.5
launchctl print "$DOMAIN/$LABEL" > /dev/null 2>&1 && echo "the job is STILL loaded" || echo "the job is removed"
tr -d ' \n' < "$R/agent-runs.json"; echo
rm -rf "$R"

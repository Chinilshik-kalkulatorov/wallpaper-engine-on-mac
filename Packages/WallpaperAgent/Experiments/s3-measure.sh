#!/bin/bash
# Increment 3 measurement: a scene wallpaper in the agent. CPU and footprint of agent and host
# while playing, paused by the owner and with the host ended, and the time from "has to be seen"
# to the first new frame after the host was ended (three times).
#
# It uses two test hooks so that the result does not depend on what is on screen: occlusion is
# ignored (the scene plays although a full-screen Space may be in front), and the lock is a
# private notification. A throw-away run-time directory; nothing is left behind. Takes about
# two and a half minutes. NOTES.md records the runs that were made.
#
#   tools/with-build-lock.sh swiftc -O Packages/WallpaperAgent/Experiments/post-notification.swift -o <scratch>/post-notification
#   Packages/WallpaperAgent/Experiments/s3-measure.sh <agent build dir> <scene host executable> <item folder> <label> <scratch>/post-notification
#
# <agent build dir> holds driftglass-agent and driftglassctl (for figures worth keeping, a release
# build of both packages; delete it afterwards). The host is used as the engine "mirage".
set -u
BIN="$1"; HOST="$2"; ITEM="$3"; LABEL="$4"; POST="$5"
R=$(mktemp -d "$TMPDIR/dgm.XXXXXX"); chmod 700 "$R"; mkdir -p "$R/assets"
SUFFIX=".dgmeasure$$"
# The window sits below the system's desktop picture: a run never shows on the owner's desktop.
export DRIFTGLASS_TEST_HIDDEN_WINDOW=1
export DRIFTGLASS_RUNTIME_DIR="$R" DRIFTGLASS_ASSETS="${DRIFTGLASS_ASSETS:-$R/assets}" DRIFTGLASS_SCENEHOST_MIRAGE="$HOST" \
       DRIFTGLASS_TEST_IGNORE_OCCLUSION=1 DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP=1 DRIFTGLASS_TEST_LOCK_SUFFIX="$SUFFIX"
desktop() { "$BIN/driftglassctl" windows | grep -c "Finder" ; }
# One line of JSON per sample. The clock is the agent's own uptime, taken in the same reply as
# the figures, so that a slow start of this script's helpers does not shorten an interval.
sample() { "$BIN/driftglassctl" --json status | python3 -c "
import json,sys
d=json.load(sys.stdin)['state']; x=d['displays'][0]; w=x['wallpaper']; r=w['renderer']; s=r['scene']
p=r['processes'][0] if r['processes'] else {'cpuSeconds':0,'footprintBytes':0}
print(json.dumps({'t':d['process']['uptimeSeconds'],'agentCpu':d['process']['cpuSeconds'],'agentMB':d['process']['footprintBytes']/1048576,
 'hostCpu':p['cpuSeconds'],'hostMB':p['footprintBytes']/1048576,'frames':s['frames'],'fps':s['fps'],'gpuMs':s['gpuMs'],
 'host':s['host'],'start':s.get('lastStartSeconds'),'skipped':s['skippedFrames'],'size':'%dx%d'%(s['width'],s['height'])}))"; }
delta() { python3 -c "
import json,sys
a=json.loads(sys.argv[1]); b=json.loads(sys.argv[2]); dt=b['t']-a['t']
print('%s: %.1f s; agent CPU %.2f %% of a core, host CPU %.2f %%; agent %.1f MB, host %.1f MB; %.2f frames/s shown, GPU %.3f ms/frame; host %s; skipped +%d' % (
 sys.argv[3], dt, (b['agentCpu']-a['agentCpu'])/dt*100, (b['hostCpu']-a['hostCpu'])/dt*100 if b['hostCpu'] else 0, b['agentMB'], b['hostMB'],
 (b['frames']-a['frames'])/dt, b['gpuMs'], b['host'], b['skipped']-a['skipped']))" "$1" "$2" "$3"; }
now() { python3 -c "import time; print(time.time())"; }
"$BIN/driftglass-agent" --no-status-item --no-restore --scene-idle 3 > "$R/agent.out" 2>&1 &
sleep 2
echo "== $LABEL: Finder desktop windows on screen at start: $(desktop) (0: the wallpaper window is not composited)"
"$BIN/driftglassctl" set "$ITEM" > /dev/null || { echo "set failed"; tail -5 "$R/agent.log"; }
sleep 4
A=$(sample); echo "frames of $(echo "$A" | python3 -c "import json,sys; print(json.load(sys.stdin)['size'])")"
sleep 30; B=$(sample); delta "$A" "$B" "playing"
"$BIN/driftglassctl" pause > /dev/null; sleep 2; A=$(sample); sleep 15; B=$(sample); delta "$A" "$B" "paused by the owner (picture kept, host kept)"
"$BIN/driftglassctl" resume > /dev/null; sleep 2
for round in 1 2 3; do
  T0=$(now)
  "$POST" "com.apple.screenIsLocked$SUFFIX" > /dev/null
  for i in $(seq 1 100); do S=$(sample); echo "$S" | grep -q '"host": "ended"' && break; sleep 0.2; done
  python3 -c "print('round $round: host ended %.1f s after the lock' % ($(now)-$T0))"
  if [ "$round" = 1 ]; then sleep 1; A=$(sample); sleep 15; B=$(sample); delta "$A" "$B" "host ended (kept picture)"; fi
  F0=$(sample | python3 -c "import json,sys; print(json.load(sys.stdin)['frames'])")
  T0=$(now)
  "$POST" "com.apple.screenIsUnlocked$SUFFIX" > /dev/null
  for i in $(seq 1 400); do S=$(sample); F=$(echo "$S" | python3 -c "import json,sys; print(json.load(sys.stdin)['frames'])"); [ "$F" -gt "$F0" ] && break; done
  python3 -c "
import json
s=json.loads('''$S''')
print('round $round: back; the renderer says %.3f s from the end of the hold to the first new frame; seen from outside (polling the status) within %.2f s' % (s['start'], $(now)-$T0))"
  sleep 3
done
grep -E "starting a scene host again|loaded .* first frame|ended \(" "$R/agent.log" | cut -c1-230
echo "== Finder desktop windows on screen at end: $(desktop)"
"$BIN/driftglassctl" quit > /dev/null
sleep 1
pgrep -lx "driftglass-agent" && echo "(an agent is running; if it is not somebody else's, this script left it)" || echo "no agent process left"
rm -rf "$R"

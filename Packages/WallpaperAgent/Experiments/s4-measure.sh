#!/bin/bash
# Increment 4 measurement: one scene on one engine through the agent. CPU and footprint of agent
# and host, GPU time per frame and the time from `set` to the first frame, at 30 frames per
# second, at 60, and with half the pixels per side (scene scale 0.5).
#
# Occlusion is ignored through the test hook, so the scene plays although a full-screen Space may
# be in front: the figures are then from a window that is not composited, and the script says at
# the start and at the end whether the Finder desktop was on screen. A throw-away run-time
# directory; nothing is left behind. About a minute and a half per run. NOTES.md records the runs
# that were made.
#
#   Packages/WallpaperAgent/Experiments/s4-measure.sh <agent build dir> <engine> <host executable> <item folder> <label> [host arguments]
#
# <agent build dir> holds driftglass-agent and driftglassctl (for figures worth keeping, release
# builds of the agent and of the host; delete them afterwards). <engine> is wm or mirage.
set -u
BIN="$1"; ENGINE="$2"; HOST="$3"; ITEM="$4"; LABEL="$5"; HOSTARGS="${6:-}"
UPPER=$(echo "$ENGINE" | tr '[:lower:]' '[:upper:]')
ASSETS_GIVEN="${DRIFTGLASS_ASSETS:-}"   # the real assets folder, when there is one; an empty folder otherwise
desktop() { "$BIN/driftglassctl" windows | grep -c "Finder" ; }
# One line of JSON per sample. The clock is the agent's own uptime, taken in the same reply as
# the figures, so that a slow start of this script's helpers does not shorten an interval.
sample() { "$BIN/driftglassctl" --json status | python3 -c "
import json,sys
d=json.load(sys.stdin)['state']; x=d['displays'][0]; w=x['wallpaper']; r=w['renderer']; s=r['scene']
p=r['processes'][0] if r['processes'] else {'cpuSeconds':0,'footprintBytes':0}
print(json.dumps({'t':d['process']['uptimeSeconds'],'agentCpu':d['process']['cpuSeconds'],'agentMB':d['process']['footprintBytes']/1048576,
 'hostCpu':p['cpuSeconds'],'hostMB':p['footprintBytes']/1048576,'frames':s['frames'],'fps':s['fps'],'gpuMs':s['gpuMs'],
 'start':s.get('lastStartSeconds'),'skipped':s['skippedFrames'],'size':'%dx%d'%(s['width'],s['height']),'cap':s['frameRate'],
 'engine':s['engine'],'still':s.get('still'),'unchanged':s.get('unchangedTicks'),'issues':len(s['issues'])}))"; }
delta() { python3 -c "
import json,sys
a=json.loads(sys.argv[1]); b=json.loads(sys.argv[2]); dt=b['t']-a['t']
print('%s: %s, frames of %s at a cap of %d; set to first frame %.2f s; over %.1f s: agent CPU %.2f %% of a core, host CPU %.2f %%; agent %.1f MB, host %.1f MB; %.2f frames/s shown, GPU %.3f ms/frame; skipped +%d; unchanged ticks +%d' % (
 sys.argv[3], b['engine'], b['size'], b['cap'], b['start'] or -1, dt, (b['agentCpu']-a['agentCpu'])/dt*100, (b['hostCpu']-a['hostCpu'])/dt*100 if b['hostCpu'] else 0,
 b['agentMB'], b['hostMB'], (b['frames']-a['frames'])/dt, b['gpuMs'], b['skipped']-a['skipped'], (b['unchanged'] or 0)-(a['unchanged'] or 0)))" "$1" "$2" "$3"; }

run() {  # run <what> <scene scale> <options for set...>
  local WHAT="$1" SCALE="$2"; shift 2
  local R; R=$(mktemp -d "$TMPDIR/dgm.XXXXXX"); chmod 700 "$R"; mkdir -p "$R/assets"
  # DRIFTGLASS_TEST_HIDDEN_WINDOW: the window sits below the system's desktop picture, so a run
  # never shows on the owner's desktop (single-window captures still see it).
  export DRIFTGLASS_TEST_HIDDEN_WINDOW=1
  export DRIFTGLASS_RUNTIME_DIR="$R" DRIFTGLASS_ASSETS="${ASSETS_GIVEN:-$R/assets}" DRIFTGLASS_TEST_IGNORE_OCCLUSION=1 DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP=1 \
         DRIFTGLASS_SCENE_SCALE="$SCALE"
  export "DRIFTGLASS_SCENEHOST_$UPPER=$HOST"
  if [ -n "$HOSTARGS" ]; then export "DRIFTGLASS_TEST_SCENEHOST_ARGS_$UPPER=$HOSTARGS"; fi
  "$BIN/driftglass-agent" --no-status-item --no-restore > "$R/agent.out" 2>&1 &
  sleep 2
  "$BIN/driftglassctl" set "$ITEM" --engine "$ENGINE" "$@" > /dev/null || { echo "set failed"; tail -5 "$R/agent.log"; }
  sleep 5
  local A B; A=$(sample); sleep 20; B=$(sample)
  delta "$A" "$B" "$LABEL, $WHAT"
  "$BIN/driftglassctl" quit > /dev/null
  sleep 1
  rm -rf "$R"
}

echo "== $LABEL on $ENGINE: Finder desktop windows on screen at start: $(DRIFTGLASS_RUNTIME_DIR=/nonexistent "$BIN/driftglassctl" windows | grep -c Finder) (0: the wallpaper window is not composited)"
run "30 fps" 1
# S4_ONLY_FIRST=1: only the run above (for a scene where the other two say nothing new).
if [ -z "${S4_ONLY_FIRST:-}" ]; then
  run "60 fps" 1 --option fps=60
  run "30 fps at scene scale 0.5" 0.5
fi
echo "== Finder desktop windows on screen at end: $(DRIFTGLASS_RUNTIME_DIR=/nonexistent "$BIN/driftglassctl" windows | grep -c Finder)"
pgrep -lx "driftglass-agent" && echo "(an agent is running; if it is not somebody else's, this script left it)" || echo "no agent process of this script left"

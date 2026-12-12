#!/bin/bash
# Every wallpaper of a library through a private agent with the hidden test window: what `set`
# answers and what the status says a few seconds later. Nothing shows on the owner's desktop,
# nothing is installed, no launchd job is made, every wallpaper stays muted and without network.
#
#   tools/real-pass.sh [--app <bundle> | --dev] [--library <root>] [--out <folder>] [--seconds N] [--engine <name>]
#                      [--audio <spec>] [--split <n>] [--layout separate|clone|span]
#
#   --app      the bundle whose agent, control tool and scene hosts are used (default: build/Driftglass.app)
#   --dev      the debug builds of the working tree instead of a bundle: the agent and driftglassctl of
#              Packages/WallpaperAgent/.build/debug, the scene hosts of Packages/SceneHostWM and
#              Packages/SceneHostMirage (.build/debug)
#   --library  the library root (default: content/real/library, the development copy of the real
#              content; never the owner's library unless you name it)
#   --out      where the report goes (default: content/reports/pass-<date-time>, git-ignored)
#   --seconds  how long each wallpaper plays before the status is read (default 8; a scene that
#              draws nothing needs about 16 for its verdict and the try with the other engine)
#   --engine   set every scene with this engine instead of the agent's own choice
#   --split    the test hook DRIFTGLASS_TEST_SPLIT_DISPLAY: the display counts as n (2 to 4) displays side by
#              side, each with its own hidden window (increment 7); every display's window is captured into
#              <name>.display-<i>.png after the wait (stack-capture: that window only, nothing else of the screen)
#   --layout   the layout the agent is given before the first wallpaper (increment 7; default: the agent's,
#              separate in a fresh run-time directory); with span one wallpaper is drawn across the parts
#   --audio    a synthetic sound for the private agent (DRIFTGLASS_TEST_AUDIO: tone:<Hz>[+<Hz>...][@<dBFS>],
#              sweep, file:<WAV>). Never system sound: the agent's run-time directory is a throw-away one,
#              so it never starts the audio helper. For each wallpaper the pass then prints whether it
#              reads sound, the peak it heard (a scene: its host's audioPeak; a web page: the agent's
#              analysis while the page listens) and whether its picture with sound differs from its
#              picture without (see AUDIO below).
#
# AUDIO: for a wallpaper that reads sound, five single-window captures of the agent's hidden window
# (stack-capture, vendor/_build/stand/bin; nothing else of the screen), each started GAP (3.5) s
# after the one before, so that every pair compared below lies the same time apart and the
# wallpaper's own motion weighs the same in each: sound-1, sound-2 (with sound), then
# `set-rules audio=off` at once, silent-1, silent-2 (without), then `set-rules audio=on` at once,
# sound-3. "changed" is the share of pixels that differ by more than 24 of 255 in any channel. The
# picture differs with sound when the change appears as the sound goes (sound-2 to silent-1) and
# again as it comes back (silent-2 to sound-3): both above 0.5 % and both more than twice the
# larger change between two captures of the same kind (sound-1 to sound-2, silent-1 to silent-2:
# what the motion alone changes in GAP seconds). Otherwise the verdict is "not shown", which says
# that this test could not tell, not that the wallpaper ignores sound. The pictures are kept in the
# report folder as <name>.sound-{1,2,3}.png and <name>.silent-{1,2}.png. (Before 2026-11-28 the
# pairs of the same kind were 1 s apart and the pair across 3.5 s, which favoured "yes" for any
# moving wallpaper.)
#
# Output: one line per wallpaper in lines.txt, the agent's whole status as <name>.status.json,
# SUMMARY.txt. The run-time directory is a throw-away folder under $TMPDIR; the web data the
# pass made is removed at the end.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Driftglass.app"; LIB="$ROOT/content/real/library"; OUT=""; WAIT=8; ENGINE=""; AUDIO=""; DEV=0; SPLIT=""; LAYOUT=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --app) APP="${2:?}"; shift 2 ;;
    --library) LIB="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --seconds) WAIT="${2:?}"; shift 2 ;;
    --engine) ENGINE="${2:?}"; shift 2 ;;
    --audio) AUDIO="${2:?}"; shift 2 ;;
    --dev) DEV=1; shift ;;
    --split) SPLIT="${2:?}"; shift 2 ;;
    --layout) LAYOUT="${2:?}"; shift 2 ;;
    *) sed -n '2,48p' "$0" >&2; exit 64 ;;
  esac
done
[ -n "$OUT" ] || OUT="$ROOT/content/reports/pass-$(date '+%Y%m%d-%H%M%S')"
# The agent reads DRIFTGLASS_ASSETS from another working folder: a relative --library made every
# scene "assets-missing" (2026-12-09). The library and the bundle are made absolute here.
[ -d "$LIB" ] && LIB="$(cd "$LIB" && pwd)"
[ -d "$APP" ] && APP="$(cd "$APP" && pwd)"
AGENT="$APP/Contents/Helpers/driftglass-agent"
CTL="$APP/Contents/Helpers/driftglassctl"
if [ "$DEV" = 1 ]; then
  AGENT="$ROOT/Packages/WallpaperAgent/.build/debug/driftglass-agent"
  CTL="$ROOT/Packages/WallpaperAgent/.build/debug/driftglassctl"
  export DRIFTGLASS_SCENEHOST_WM="$ROOT/Packages/SceneHostWM/.build/debug/driftglass-scenehost-wm"
  export DRIFTGLASS_SCENEHOST_MIRAGE="$ROOT/Packages/SceneHostMirage/.build/debug/driftglass-scenehost-mirage"
fi
[ -x "$AGENT" ] && [ -x "$CTL" ] || { echo "real-pass: no agent at $AGENT (build the bundle first: tools/build-app.sh, or the packages for --dev)" >&2; exit 1; }
STACK="$ROOT/vendor/_build/stand/bin/stack-capture"
# A Python with Pillow for comparing the pictures (the one of Homebrew 3.10, else whatever python3 has it).
PILPY=""
for candidate in /opt/homebrew/opt/python@3.10/bin/python3.10 "$(command -v python3)"; do
  [ -n "$candidate" ] && [ -x "$candidate" ] && "$candidate" -I -c "import PIL" 2>/dev/null && { PILPY="$candidate"; break; }
done
[ -d "$LIB" ] || { echo "real-pass: no library at $LIB" >&2; exit 1; }
mkdir -p "$OUT"
RT="$(mktemp -d "${TMPDIR:-/tmp}/dg-real.XXXXXX")"
export DRIFTGLASS_TEST_HIDDEN_WINDOW=1 DRIFTGLASS_TEST_IGNORE_OCCLUSION=1 DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP=1
export DRIFTGLASS_TEST_LOCK_SUFFIX="real$$" DRIFTGLASS_ASSETS="$LIB/base/assets"
# Never the owner's sound: a synthetic source, or none at all.
if [ -n "$AUDIO" ]; then export DRIFTGLASS_TEST_AUDIO="$AUDIO"; else unset DRIFTGLASS_TEST_AUDIO; fi
case "$SPLIT" in ""|2|3|4) ;; *) echo "real-pass: --split takes 2, 3 or 4" >&2; exit 64 ;; esac
case "$LAYOUT" in ""|separate|clone|span) ;; *) echo "real-pass: --layout takes separate, clone or span" >&2; exit 64 ;; esac
if [ -n "$SPLIT" ]; then export DRIFTGLASS_TEST_SPLIT_DISPLAY="$SPLIT"; else unset DRIFTGLASS_TEST_SPLIT_DISPLAY; fi
unset DRIFTGLASS_AUDIO_ALLOW_REAL
"$AGENT" --runtime-dir "$RT" --no-restore --no-status-item > "$OUT/agent.out" 2> "$OUT/agent.err" &
APID=$!
for _ in $(seq 1 50); do [ -S "$RT/agent.sock" ] && break; /bin/sleep 0.2; done
ctl() { "$CTL" --socket "$RT/agent.sock" --timeout 60 "$@"; }
# Seconds between two captures of the sound comparison, and a clock to keep that gap exact.
GAP=3.5
clock_now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
sleep_until() { perl -MTime::HiRes=time,sleep -e 'my $d = $ARGV[0] - time; sleep($d) if $d > 0' "$1"; }
capture() {   # capture <file> <window>: starts at the next multiple of GAP after the last one
  sleep_until "$NEXT"
  NEXT="$(perl -e 'printf "%.3f", $ARGV[0] + $ARGV[1]' "$(clock_now)" "$GAP")"
  "$STACK" "$1" 735 478 "$2" > /dev/null 2>&1
}
echo "agent: $("$AGENT" --version), pid $APID, library $LIB${AUDIO:+, sound $AUDIO}" > "$OUT/SUMMARY.txt"
ctl set-rules clicks=false >> "$OUT/SUMMARY.txt" 2>&1   # no click of the owner reaches a test wallpaper
ctl engines >> "$OUT/SUMMARY.txt" 2>&1
if [ -n "$LAYOUT" ]; then ctl set-layout "$LAYOUT" > /dev/null 2>&1 || echo "set-layout $LAYOUT failed" >> "$OUT/SUMMARY.txt"; fi
[ -n "$SPLIT$LAYOUT" ] && ctl layout >> "$OUT/SUMMARY.txt" 2>&1
{
  [ -d "$LIB/base/projects/defaultprojects" ] && find "$LIB/base/projects/defaultprojects" -mindepth 1 -maxdepth 1 -type d | sort
  [ -d "$LIB/items" ] && find "$LIB/items" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | sort
} > "$OUT/items.txt"
: > "$OUT/lines.txt"
while read -r folder; do
  name="$(basename "$folder")"
  if [ -n "$ENGINE" ]; then ctl set "$folder" --engine "$ENGINE" > "$OUT/$name.set.txt" 2>&1; else ctl set "$folder" > "$OUT/$name.set.txt" 2>&1; fi
  code=$?
  /bin/sleep "$WAIT"
  ctl --json status > "$OUT/$name.status.json" 2>&1
  hosts=""
  for pid in $(pgrep -P "$APID" 2>/dev/null); do
    hosts="$hosts $(basename "$(ps -o comm= -p "$pid")"):$(( $(ps -o rss= -p "$pid") / 1024 ))MB:$(ps -o %cpu= -p "$pid" | tr -d ' ')%"
  done
  echo "$name|set exit $code|$(head -1 "$OUT/$name.set.txt" | cut -c1-240)|hosts:$hosts|agent $(( $(ps -o rss= -p "$APID") / 1024 ))MB $(ps -o %cpu= -p "$APID" | tr -d ' ')%" >> "$OUT/lines.txt"
  if [ -n "$SPLIT" ] && [ -x "$STACK" ]; then
    # Each display's window by itself, in the window's own shape.
    index=0
    for pair in $(/usr/bin/python3 -I - "$OUT/$name.status.json" <<'PY'
import json, sys
try:
    state = json.load(open(sys.argv[1])); state = state.get("state") or state
    for display in sorted(state.get("displays") or [], key=lambda d: (d.get("frame") or {}).get("x", 0)):
        frame = display.get("frame") or {}
        if display.get("windowNumber"):
            print("%d:%d:%d" % (display["windowNumber"], max(1, round(frame.get("width", 490) / 2)), max(1, round(frame.get("height", 956) / 2))))
except Exception:
    pass
PY
); do
      index=$((index + 1))
      IFS=: read -r window width height <<< "$pair"
      "$STACK" "$OUT/$name.display-$index.png" "$width" "$height" "$window" > /dev/null 2>&1
    done
  fi
  if [ -n "$AUDIO" ]; then
    # Does it read sound, and which window is it? (From the status just taken.)
    read -r reads window <<< "$(/usr/bin/python3 -I - "$OUT/$name.status.json" <<'PY'
import json, sys
try:
    state = json.load(open(sys.argv[1])); state = state.get("state") or state
    display = (state.get("displays") or [{}])[0]; wallpaper = display.get("wallpaper") or {}
    scene = (wallpaper.get("renderer") or {}).get("scene") or {}
    print("yes" if wallpaper.get("readsAudio") or scene.get("readsAudio") else "no", display.get("windowNumber") or 0)
except Exception:
    print("no 0")
PY
)"
    if [ "$reads" = yes ] && [ "$window" != 0 ] && [ -x "$STACK" ]; then
      NEXT="$(clock_now)"
      capture "$OUT/$name.sound-1.png" "$window"
      capture "$OUT/$name.sound-2.png" "$window"
      ctl --json status > "$OUT/$name.status-sound.json" 2>&1
      ctl set-rules audio=off > /dev/null 2>&1
      capture "$OUT/$name.silent-1.png" "$window"
      capture "$OUT/$name.silent-2.png" "$window"
      ctl --json status > "$OUT/$name.status-silent.json" 2>&1
      ctl set-rules audio=on > /dev/null 2>&1
      capture "$OUT/$name.sound-3.png" "$window"
    fi
  fi
done < "$OUT/items.txt"
ctl stop > /dev/null 2>&1
ctl quit > /dev/null 2>&1
for _ in $(seq 1 30); do kill -0 "$APID" 2>/dev/null || break; /bin/sleep 0.2; done
kill -0 "$APID" 2>/dev/null && { kill "$APID"; echo "the agent had to be signalled" >> "$OUT/SUMMARY.txt"; }
cp "$RT/agent.log" "$OUT/agent.log" 2>/dev/null
"$AGENT" --runtime-dir "$RT" --remove-web-data >> "$OUT/SUMMARY.txt" 2>&1
# What each wallpaper came to, in one table.
/usr/bin/python3 -I - "$OUT" <<'PY' | tee -a "$OUT/SUMMARY.txt"
import json, os, sys
out = sys.argv[1]
for line in open(os.path.join(out, "items.txt")):
    name = os.path.basename(line.strip())
    if not name: continue
    first = open(os.path.join(out, name + ".set.txt")).read().split("\n")[0]
    try:
        state = json.load(open(os.path.join(out, name + ".status.json")))
        state = state.get("state") or state
        display = (state.get("displays") or [{}])[0]
        wallpaper = display.get("wallpaper") or {}
        renderer = wallpaper.get("renderer") or {}
    except Exception:
        print("%-24s status unreadable" % name); continue
    if first.startswith("error"):
        print("%-24s REFUSED  %s" % (name, first[:200])); continue
    scene, web = renderer.get("scene"), renderer.get("web")
    if scene:
        tried = "; tried: " + ", ".join("%s (%s)" % (t.get("engine"), t.get("code")) for t in scene.get("tried") or []) if scene.get("tried") else ""
        print("%-24s scene    engine %s, %s fps, %.0f MB, %s ms GPU, picture %s, issues %d%s" % (
            name, scene.get("engine"), scene.get("fps"), (scene.get("footprintBytes") or 0) / 1e6, scene.get("gpuMs"),
            scene.get("picture", "not reported"), len(scene.get("issues") or []), tried))
    elif web:
        print("%-24s web      loaded %s, asked for what is unsupported: %s" % (name, web.get("loaded"), (web.get("api") or {}).get("requestedUnsupported")))
    else:
        print("%-24s %s" % (name, wallpaper.get("kind") or "nothing shown"))
PY
# With --audio: what each wallpaper heard, in a second table.
if [ -n "$AUDIO" ]; then
  echo "" | tee -a "$OUT/SUMMARY.txt"
  echo "sound $AUDIO: name | kind | readsAudio | peak heard | picture with sound differs" | tee -a "$OUT/SUMMARY.txt"
  "${PILPY:-/usr/bin/python3}" -I - "$OUT" "${PILPY:+pillow}" <<'PY' | tee -a "$OUT/SUMMARY.txt"
import json, os, sys
out = sys.argv[1]
pillow = len(sys.argv) > 2 and sys.argv[2] == "pillow"
def state_of(path):
    try:
        state = json.load(open(path)); return state.get("state") or state
    except Exception:
        return None
def flat(path):
    from PIL import Image
    extrema = Image.open(path).convert("RGB").getextrema()
    return all(high - low <= 2 for low, high in extrema), " ".join(str((low + high) // 2) for low, high in extrema)
def changed(a, b):
    from PIL import Image
    x = Image.open(a).convert("RGB"); y = Image.open(b).convert("RGB")
    if x.size != y.size: return None
    px, py = x.tobytes(), y.tobytes(); n = len(px) // 3; count = 0
    for i in range(0, len(px), 3):
        if abs(px[i] - py[i]) > 24 or abs(px[i+1] - py[i+1]) > 24 or abs(px[i+2] - py[i+2]) > 24: count += 1
    return 100.0 * count / n
for line in open(os.path.join(out, "items.txt")):
    name = os.path.basename(line.strip())
    if not name: continue
    first = open(os.path.join(out, name + ".set.txt")).read().split("\n")[0]
    if first.startswith("error"):
        print("%s | refused | - | - | - (%s)" % (name, first[:80])); continue
    state = state_of(os.path.join(out, name + ".status.json"))
    if state is None:
        print("%s | ? | status unreadable | - | -" % name); continue
    display = (state.get("displays") or [{}])[0]; wallpaper = display.get("wallpaper") or {}
    renderer = wallpaper.get("renderer") or {}; scene = renderer.get("scene") or {}
    kind = wallpaper.get("kind") or "nothing shown"
    reads = bool(wallpaper.get("readsAudio") or scene.get("readsAudio"))
    if not reads:
        print("%s | %s | false | - | -" % (name, kind)); continue
    heard = state_of(os.path.join(out, name + ".status-sound.json")) or state
    hd = (heard.get("displays") or [{}])[0]; hw = hd.get("wallpaper") or {}; hs = (hw.get("renderer") or {}).get("scene") or {}
    audio = heard.get("audio") or {}
    if kind == "scene":
        peak = "audioPeak %.3f, %s frames handed to the engine, hears sound %s" % (hs.get("audioPeak") or 0, hs.get("audioFrames"), hs.get("hearsSound"))
    else:
        peak = "level %.3f, %s listener(s), %s deliveries" % (audio.get("level") or 0, audio.get("listeners"), audio.get("deliveries"))
    pictures = [os.path.join(out, "%s.%s.png" % (name, p)) for p in ("sound-1", "sound-2", "silent-1", "silent-2", "sound-3")]
    if not pillow or not all(os.path.exists(p) for p in pictures):
        verdict = "not compared (" + ("no Pillow" if not pillow else "no pictures: stack-capture missing or the capture failed") + ")"
    elif all(flat(p)[0] for p in pictures):
        verdict = ("not judged: every capture of the hidden window is one flat colour (%s)" % flat(pictures[0])[1]
                   + ("; WebKit does not paint this page in a window below the desktop picture" if kind == "web" else ""))
    else:
        # Every pair lies GAP seconds apart (see AUDIO at the top).
        within = max(changed(pictures[0], pictures[1]) or 0, changed(pictures[2], pictures[3]) or 0)
        goes = changed(pictures[1], pictures[2]) or 0
        comes = changed(pictures[3], pictures[4]) or 0
        differs = min(goes, comes) > 0.5 and min(goes, comes) > 2 * within
        verdict = "%s (changed %.2f %% as the sound went, %.2f %% as it came back; %.2f %% between two of the same kind, all 3.5 s apart)" % (
            "yes" if differs else "not shown", goes, comes, within)
    print("%s | %s | true | %s | %s" % (name, kind, peak, verdict))
PY
fi
# Leftovers are judged by this run's own agent and its children only: other test runs and the
# owner's installed agent are none of this script's business.
if kill -0 "$APID" 2>/dev/null || [ -n "$(pgrep -P "$APID" 2>/dev/null)" ]; then
  echo "LEFTOVER PROCESS: the agent $APID of this run or a host of it is still running" | tee -a "$OUT/SUMMARY.txt"
else
  echo "no process of this run is left" >> "$OUT/SUMMARY.txt"
fi
case "$RT" in
  */dg-real.*) rm -rf "$RT" ;;   # the throw-away run-time folder made above, and nothing else
esac
echo "report folder: $OUT"

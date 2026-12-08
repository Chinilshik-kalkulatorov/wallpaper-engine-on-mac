#!/bin/bash
# Experiment W2: the agent with web wallpapers, end to end, as a client sees it.
#
# Runs the debug build of the agent in a throw-away run-time directory, sets the test wallpapers of
# content/test-items through driftglassctl, and prints what the agent answers. A small server on
# 127.0.0.1 writes down every request that reaches it, so the network block can be seen from the
# outside. Nothing is left behind: the agent is ended, its web storage removed, the directory deleted.
#
#   cd Packages/WallpaperAgent && ../../tools/with-build-lock.sh swift build -j 2
#   Experiments/w2-run.sh [seconds to wait for a page, default 12]
#
# The agent's window is at the desktop level. While a full-screen Space is in front it is not
# composited, and everything below still works (the pages run hidden); only pictures need the desktop.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
BIN="$HERE/../.build/debug"
ITEMS="$ROOT/content/test-items"
WAIT="${1:-12}"
[ -x "$BIN/driftglass-agent" ] && [ -x "$BIN/driftglassctl" ] || { echo "build the package first (see the top of this file)"; exit 1; }

RT="$(mktemp -d "${TMPDIR:-/tmp}/dgw2.XXXXXX")"
chmod 700 "$RT"
export DRIFTGLASS_RUNTIME_DIR="$RT/rt"
# The window sits below the system's desktop picture: a run never shows on the owner's desktop.
export DRIFTGLASS_TEST_HIDDEN_WINDOW=1
mkdir -m 700 "$DRIFTGLASS_RUNTIME_DIR"
HITS="$RT/hits.log"
: > "$HITS"
AGENT_PID=""
SERVER_PID=""

ctl() { "$BIN/driftglassctl" "$@"; }
say() { printf '\n=== %s\n' "$*"; }
pause_for() { perl -e "select(undef, undef, undef, $1)"; }

start_agent() {
  "$BIN/driftglass-agent" --no-status-item "$@" &
  AGENT_PID=$!
  for _ in $(seq 1 50); do [ -S "$DRIFTGLASS_RUNTIME_DIR/agent.sock" ] && return 0; pause_for 0.1; done
  echo "the agent did not start"; return 1
}

cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  if [ -n "$AGENT_PID" ] && kill -0 "$AGENT_PID" 2>/dev/null; then ctl quit >/dev/null 2>&1 || kill "$AGENT_PID" 2>/dev/null; fi
  wait 2>/dev/null
  if "$BIN/driftglass-agent" --remove-web-data; then
    rm -rf "$RT"
    echo "cleaned up: $RT removed"
  else
    # The index of the stores is in there; without it they could not be found again.
    echo "web storage NOT removed: run DRIFTGLASS_RUNTIME_DIR=$DRIFTGLASS_RUNTIME_DIR $BIN/driftglass-agent --remove-web-data, then delete $RT"
  fi
  echo "stores of driftglass-agent left in ~/Library/WebKit: $(ls "$HOME/Library/WebKit/driftglass-agent/WebsiteDataStore" 2>/dev/null | wc -l | tr -d ' ')"
  # The folders themselves must be gone too, unless something else (another run-time directory) still has a store there.
  for folder in "$HOME/Library/WebKit/driftglass-agent" "${TMPDIR%/}/driftglass-agent"; do
    if [ -e "$folder" ]; then
      echo "LEFT BEHIND: $(echo "$folder" | sed "s|$HOME|~|") ($(find "$folder" -type f 2>/dev/null | wc -l | tr -d ' ') files in it)"
    else
      echo "gone: $(echo "$folder" | sed "s|$HOME|~|")"
    fi
  done
}
trap cleanup EXIT

# A server that answers everything and writes the request line of whatever reaches it.
PORT_FILE="$RT/port"
python3 -I - "$HITS" "$PORT_FILE" <<'PY' &
import http.server, socketserver, sys
hits, port_file = sys.argv[1], sys.argv[2]
# ThreadingHTTPServer exists only from Python 3.7 on; this works with older ones too.
class ThreadingServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self):
        with open(hits, "a") as log:
            log.write(self.requestline + "\n")
        body = b"/* hit */"
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    do_GET = do_POST = do_HEAD = answer
    def log_message(self, *args):
        pass
server = ThreadingServer(("127.0.0.1", 0), Handler)
with open(port_file, "w") as out:
    out.write(str(server.server_address[1]))
server.serve_forever()
PY
SERVER_PID=$!
for _ in $(seq 1 50); do [ -s "$PORT_FILE" ] && break; pause_for 0.1; done
[ -s "$PORT_FILE" ] || { echo "the hit server did not start; the network part would prove nothing"; exit 1; }
TARGET="http://127.0.0.1:$(cat "$PORT_FILE")"

say "start the agent (run-time directory $DRIFTGLASS_RUNTIME_DIR)"
start_agent --no-restore || exit 1

say "set canvas-properties with two overrides"
ctl set "$ITEMS/canvas-properties" --property speed=4 --property shape=square; echo "exit $?"

say "change properties while it runs"
ctl set-properties 'dotcolor=1 0.4 0.1' caption=hello quality=3 | grep -E "property|listener|error"; echo "exit ${PIPESTATUS[0]}"

say "refused values (each must fail and change nothing)"
ctl set-properties speed=99 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set-properties nosuch=1 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set-properties trails=1 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set-properties backdrop=/etc/passwd 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl status | grep -E "property (speed|trails|dotcolor|caption|quality|shape)"

say "pause and resume"
ctl pause | grep -E "state:"
ctl resume | grep -E "state:"

say "restart: the wallpaper comes back with its overrides"
ctl quit
start_agent || exit 1
pause_for 3
ctl status | grep -E "wallpaper:|state:|page:|listener:|property (speed|shape|dotcolor|caption|quality)|helper"

say "network-routes with the network off (target $TARGET), $WAIT s"
ctl set "$ITEMS/network-routes" --property "target=$TARGET" | grep -E "wallpaper:|error"
pause_for "$WAIT"
ctl status | grep -E "network:|navigations"
echo "requests that reached the server: $(wc -l < "$HITS" | tr -d ' ')"
cat "$HITS"

say "the same with --allow-network, $WAIT s"
: > "$HITS"
ctl set "$ITEMS/network-routes" --property "target=$TARGET" --allow-network | grep -E "wallpaper:|error"
pause_for "$WAIT"
ctl status | grep -E "network:|navigations"
echo "requests that reached the server: $(wc -l < "$HITS" | tr -d ' ')"
sort "$HITS" | uniq -c

say "storage-audio: the listeners it registers are listed"
ctl set "$ITEMS/storage-audio" | grep -E "wallpaper:|error"
pause_for 2
ctl status | grep -E "asked for|page:|helper"

say "what is refused, and a video that still plays"
# Since increment 3 a scene item is shown. This one has no scene file, so it is refused as that
# (code not-found), not as an unsupported kind.
ctl set "$ROOT/content/test-clips/item-scene" 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set "$ROOT/content/test-clips/item-video" --property speed=1 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set "$ROOT/content/test-clips/item-video" --allow-network 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"
ctl set "$ROOT/content/test-clips/item-video" | grep -E "wallpaper:|state:|error"
ctl set-properties speed=1 2>&1 | grep -E "^error"; echo "exit ${PIPESTATUS[0]}"

say "the full status as JSON, for the record"
ctl set "$ITEMS/canvas-properties" >/dev/null
pause_for 2
ctl --json status

say "saved state"
cat "$DRIFTGLASS_RUNTIME_DIR/agent-state.json"

say "where WebKit keeps the stores of this agent (outside the run-time directory)"
cat "$DRIFTGLASS_RUNTIME_DIR/cache/web/stores.json"
ls "$HOME/Library/WebKit/driftglass-agent/WebsiteDataStore" 2>&1 | sed "s|$HOME|~|"

say "stop and quit"
ctl stop | grep -E "wallpaper:"
ctl quit
AGENT_PID=""
pause_for 2
echo "WebKit helpers of the agent that are still running: $(pgrep -lf 'com.apple.WebKit' | wc -l | tr -d ' ') WebKit processes in all (see the log for which were the agent's)"
grep -E "web |refused|could not|failed" "$DRIFTGLASS_RUNTIME_DIR/agent.log" | tail -30

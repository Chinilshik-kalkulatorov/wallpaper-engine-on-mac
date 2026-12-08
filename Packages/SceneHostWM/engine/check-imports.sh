#!/bin/bash
# Proves that the built host imports no socket and no process-spawning function, and lists the
# dynamic libraries it loads. The engine's own CMake links the Rust shader library with
# -force_load, which drags all of Rust's standard library into the program (socket, connect, fork,
# execvp among its imports, although no code of the crate calls them). This package links it
# normally and with -dead_strip (Package.swift), and this script checks the result.
#
# Usage: engine/check-imports.sh [path to driftglass-scenehost-wm]   (default: .build/debug)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BINARY="${1:-$HERE/../.build/debug/driftglass-scenehost-wm}"
[ -f "$BINARY" ] || { echo "no binary at $BINARY" >&2; exit 2; }

# Every undefined (imported) symbol, without the leading underscore.
imports="$(nm -u "$BINARY" | sed 's/^ *//; s/^_//')"
total=$(echo "$imports" | wc -l | tr -d ' ')

# Network: BSD sockets, name resolution, CFNetwork and friends.
network='^(socket|socketpair|connect|connectx|bind|listen|accept|send|sendto|sendmsg|recv|recvfrom|recvmsg|getaddrinfo|gethostbyname|gethostbyname2|getnameinfo|setsockopt|getsockopt|getpeername|getsockname|shutdown|CFSocket.*|CFStream.*|CFHost.*|CFNetwork.*|nw_.*|SCNetwork.*)$'
# Processes: creating one, replacing this one, or running a command.
process='^(fork|vfork|forkpty|execl|execle|execlp|execv|execve|execvp|execvP|posix_spawn|posix_spawnp|posix_spawn_file_actions_.*|posix_spawnattr_.*|system|popen|NSTask.*|daemon)$'
# Loading code at run time.
loader='^(dlopen|dlopen_preflight|dlsym|NSCreateObjectFileImageFromFile|NSLinkModule)$'

bad=0
for name in network process; do
  found="$(echo "$imports" | grep -E "${!name}" || true)"
  if [ -n "$found" ]; then
    echo "FAIL: $name functions imported:"; echo "$found" | sed 's/^/  /'; bad=1
  else
    echo "ok: no $name function among the $total imported symbols"
  fi
done
found="$(echo "$imports" | grep -E "$loader" || true)"
echo "note: run-time loader imports: $(echo $found | tr '\n' ' ')"
echo "      (dlopen and dlsym come from the vendored miniaudio in libwpAudio.a, which opens CoreFoundation,"
echo "       CoreAudio and AudioToolbox by fixed absolute path when an audio context is created)"
echo "note: Objective-C classes referenced that could reach the network or start a process:"
echo "$imports" | grep -E '^OBJC_CLASS_\$_(NSURLSession|NSURLConnection|NSTask|NSXPCConnection|NSAppleScript|NSWorkspace|NSUserDefaults)$' | sed 's/^/  /' || true
echo "      (none listed above means none)"
echo "dynamic libraries:"
otool -L "$BINARY" | tail -n +2 | awk '{print "  " $1}'
exit $bad

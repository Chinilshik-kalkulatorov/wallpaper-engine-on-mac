#!/bin/bash
# Checks a built driftglass-steamugc (1.1.0 contract, rule 1) as the program it is, without ever
# letting it load the Steam client's library and without ever asking it to subscribe or
# unsubscribe: its version, its signature (hardened runtime, the identifier
# local.driftglass.steamugc, the one entitlement com.apple.security.cs.disable-library-validation)
# and its refusals: wrong command lines, and every command that would need the client.
#
#   tools/app-steamugc-check.sh <driftglass-steamugc> [--expect-version <text>]
#
# How the Steam client is kept out of it:
#   - the helper is refused for a path inside /Applications (that copy is the owner's, and it is
#     the only one that may load the client's library: SteamRowCommand.isInstalledHelper);
#   - DRIFTGLASS_STEAMUGC_ALLOW_REAL is removed from the environment of every run;
#   - only `--version`, `count`, `subscribed` and `state <invented id>` reach the helper's checks,
#     and only after its command line was read; no `subscribe` or `unsubscribe` is ever run.
#   When no steam_osx process runs, each of these ends at the helper's first check with
#   steam-not-running (exit 3); when one runs, at its interlock with not-allowed (exit 1), before
#   the library is opened. Either answer is accepted, and which one it was is said.
# Nothing is compiled, nothing is written outside a throw-away folder under $TMPDIR (removed at
# the end). Exit status 0 when every check passed, 1 otherwise, 64 wrong arguments.
set -uo pipefail
HELPER=""
EXPECT=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --expect-version) EXPECT="${2:?--expect-version needs a text}"; shift 2 ;;
    -*) echo "usage: tools/app-steamugc-check.sh <driftglass-steamugc> [--expect-version <text>]" >&2; exit 64 ;;
    *) HELPER="$1"; shift ;;
  esac
done
[ -n "$HELPER" ] && [ -x "$HELPER" ] || { echo "usage: tools/app-steamugc-check.sh <driftglass-steamugc> [--expect-version <text>]" >&2; exit 64; }
HELPER="$(cd "$(dirname "$HELPER")" && pwd -P)/$(basename "$HELPER")"
case "$HELPER" in
  /Applications/*) echo "app-steamugc-check: $HELPER is inside /Applications: that copy may load the Steam client's library and is never run here" >&2; exit 64 ;;
esac
PY=/opt/homebrew/opt/python@3.10/bin/python3.10
[ -x "$PY" ] || PY=/usr/bin/python3
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/dg-ugc.XXXXXX")"
cleanup() { rm -rf "$SCRATCH"; }
trap cleanup EXIT

env -u DRIFTGLASS_STEAMUGC_ALLOW_REAL "$PY" -I - "$HELPER" "$EXPECT" <<'PYTHON'
import json, os, subprocess, sys
HELPER, EXPECT = sys.argv[1], sys.argv[2]
KEYS = {"result", "eresult", "id", "state", "bytesDownloaded", "bytesTotal", "count", "initMs", "detail"}
failed = []
def check(name, condition, detail=""):
    if not condition: failed.append(name)
    print(("ok   " if condition else "FAIL ") + name + ((" : " + str(detail)) if detail != "" else ""), flush=True)
def run(arguments):
    environment = {k: v for k, v in os.environ.items() if k != "DRIFTGLASS_STEAMUGC_ALLOW_REAL"}
    done = subprocess.run([HELPER] + arguments, capture_output=True, text=True, env=environment, timeout=30, stdin=subprocess.DEVNULL)
    lines = [line for line in done.stdout.split("\n") if line]
    answers = []
    for line in lines:
        try: answers.append(json.loads(line))
        except ValueError: answers.append(None)
    return done.returncode, lines, answers, done.stderr
def steam_runs():
    return subprocess.run(["/usr/bin/pgrep", "-x", "steam_osx"], capture_output=True).returncode == 0

code, lines, _, err = run(["--version"])
said = lines[0] if lines else ""
check("--version", code == 0 and len(lines) == 1 and (said == "driftglass-steamugc " + EXPECT if EXPECT else said.startswith("driftglass-steamugc ")), said or err.strip())

sig = subprocess.run(["/usr/bin/codesign", "-dv", HELPER], capture_output=True, text=True).stderr
directory = next((l for l in sig.split("\n") if l.startswith("CodeDirectory ")), "")
identifier = next((l.split("=", 1)[1] for l in sig.split("\n") if l.startswith("Identifier=")), "")
check("signed as local.driftglass.steamugc with the hardened runtime", identifier == "local.driftglass.steamugc" and "(runtime)" in directory,
      "%s; %s" % (identifier, directory))
xml = subprocess.run(["/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", HELPER], capture_output=True).stdout
keys = {}
if xml:
    keys = json.loads(subprocess.run(["/usr/bin/plutil", "-convert", "json", "-o", "-", "-"], input=xml, capture_output=True).stdout or b"{}")
check("one entitlement: com.apple.security.cs.disable-library-validation", keys == {"com.apple.security.cs.disable-library-validation": True}, json.dumps(keys))
verify = subprocess.run(["/usr/bin/codesign", "--verify", "--strict", HELPER], capture_output=True, text=True)
check("the signature verifies", verify.returncode == 0, verify.stderr.strip())
linked = subprocess.run(["/usr/bin/otool", "-L", HELPER], capture_output=True, text=True).stdout.split("\n")[1:]
outside = [l.strip().split(" ")[0] for l in linked if l.strip() and not l.strip().startswith(("/usr/lib/", "/System/"))]
check("links only the system (the Steam library is opened at run time, never linked)", not outside, ", ".join(outside))

def refused_usage(arguments, name):
    code, lines, answers, err = run(arguments)
    a = answers[0] if answers else None
    check(name, code == 1 and len(lines) == 1 and isinstance(a, dict) and set(a.keys()) == KEYS and a.get("result") == "failed"
          and "usage" in str(a.get("detail")), "exit %d, %s" % (code, lines[0] if lines else err.strip()))
refused_usage([], "REFUSED: no command (usage)")
refused_usage(["frobnicate", "--json"], "REFUSED: an unknown command")
refused_usage(["state", "--json"], "REFUSED: state without an id")
refused_usage(["state", "0", "--json"], "REFUSED: the id 0")
refused_usage(["state", "12a4", "--json"], "REFUSED: an id that is not digits")
refused_usage(["state", "123456789012345678901", "--json"], "REFUSED: an id of 21 digits")
refused_usage(["count", "5", "--json"], "REFUSED: count with an id")
refused_usage(["state", "5", "--follow", "--json"], "REFUSED: --follow without an id")
refused_usage(["count", "state", "--json"], "REFUSED: two commands")

running = steam_runs()
expected = ("not-allowed", 1) if running else ("steam-not-running", 3)
print("the Steam client %s: every command that needs it must end with %s (exit %d) before the library is opened"
      % ("runs" if running else "does not run", expected[0], expected[1]), flush=True)
for arguments, name in [(["count", "--json"], "count"), (["subscribed", "--json"], "subscribed"), (["state", "123456", "--json"], "state of an invented id"),
                        (["subscribed", "123456", "654321", "--json"], "subscribed with two invented ids")]:
    code, lines, answers, err = run(arguments)
    a = answers[0] if answers else None
    check("REFUSED without the client's library: " + name,
          (code, a.get("result") if isinstance(a, dict) else None) == (expected[1], expected[0]) and len(lines) == 1 and set(a.keys()) == KEYS
          and a.get("state") is None and a.get("count") is None and a.get("initMs") is None,
          "exit %d, %s" % (code, lines[0] if lines else err.strip()))

left = subprocess.run(["/usr/bin/pgrep", "-f", HELPER], capture_output=True, text=True).stdout.split()
check("no process of the helper is left", not left, " ".join(left))
print("steamugc helper check: %d failed%s" % (len(failed), (": " + "; ".join(failed)) if failed else ""))
sys.exit(1 if failed else 0)
PYTHON

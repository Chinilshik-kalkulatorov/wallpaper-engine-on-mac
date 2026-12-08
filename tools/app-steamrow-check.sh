#!/bin/bash
# The row helper of the bundle, driftglass-steamrow (amendment of 2026-12-02 to the increment 11
# contract), tried as the program it is: on fake Steam roots that this script builds in a
# throw-away folder under $TMPDIR, with a synthetic application cache of invented apps. Never the
# real Steam folder: every call names --steam-root and --support-dir inside that folder (one call
# leaves --support-dir out on purpose, to see the refusal), DRIFTGLASS_STEAMROW_ALLOW_REAL,
# DRIFTGLASS_STEAM_ROOT and DRIFTGLASS_RUNTIME_DIR are taken out of the environment, and whether a
# Steam client runs is said by DRIFTGLASS_STEAMROW_TEST_RUNNING, not by the process table. The
# launcher the helper writes is read, never run. Nothing is compiled.
#
#   tools/app-steamrow-check.sh <driftglass-steamrow> [--expect-version <text>] [--keep]
#
#   --expect-version   `driftglass-steamrow --version` must print "driftglass-steamrow <text>"
#   --keep             leave the throw-away folder in place and print its path (to look at a failure)
#
# What it runs, one line each ("ok" or "FAIL", with what the helper answered):
#   status of an installed, unpatched row; patch; the patch read back byte by byte (entry 431960:
#   oslist, osextended, the launch entry, size and binary SHA-1 recomputed, text SHA-1 and change
#   number kept; every other entry and the string table unchanged; one backup); the launcher's
#   text; patch again (already, nothing written); status of the patched row; unpatch refused while
#   a client runs; unpatch (the bytes of before, the launcher gone); and the refusals: a client
#   running, a row that is not installed, another magic number, a key missing from the string
#   table, a wrong command line, a fake root with the application's own support folder.
#
# tools/build-app.sh --selftest runs it on the helper inside the bundle. Exit status: 0 when every
# line is ok, 1 otherwise, 64 wrong arguments.
set -uo pipefail

HELPER=""; EXPECT=""; KEEP=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --expect-version) EXPECT="${2:?--expect-version needs a text}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -*) echo "usage: tools/app-steamrow-check.sh <driftglass-steamrow> [--expect-version <text>] [--keep]" >&2; exit 64 ;;
    *) [ -z "$HELPER" ] || { echo "app-steamrow-check: one helper only" >&2; exit 64; }; HELPER="$1"; shift ;;
  esac
done
[ -n "$HELPER" ] && [ -f "$HELPER" ] && [ -x "$HELPER" ] || { echo "app-steamrow-check: no executable at \"$HELPER\"" >&2; exit 64; }
HELPER="$(cd "$(dirname "$HELPER")" && pwd -P)/$(basename "$HELPER")"
[ -x /usr/bin/python3 ] || { echo "app-steamrow-check: /usr/bin/python3 is missing" >&2; exit 1; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/dg-rowcheck.XXXXXX")" || exit 1
cleanup() {
  if [ "$KEEP" = "1" ]; then
    echo "app-steamrow-check: kept $SCRATCH"
  else
    case "$SCRATCH" in */dg-rowcheck.*) rm -rf "$SCRATCH" ;; esac
  fi
}
trap cleanup EXIT

env -u DRIFTGLASS_STEAMROW_ALLOW_REAL -u DRIFTGLASS_STEAM_ROOT -u DRIFTGLASS_RUNTIME_DIR -u DRIFTGLASS_STEAMROW_TEST_RUNNING \
  /usr/bin/python3 -I - "$HELPER" "$SCRATCH" "$EXPECT" <<'PY'
import hashlib, json, os, struct, subprocess, sys

HELPER, SCRATCH, EXPECT = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3]
REAL = os.path.realpath(os.path.expanduser("~/Library/Application Support/Steam"))
assert not SCRATCH.startswith(REAL), "the scratch folder lies inside the real Steam folder"
NAMES = {"installed", "patched", "steamRunning", "changeNumber", "launcher", "result", "detail", "backup"}
LAUNCHER = "steamapps/common/wallpaper_engine/launch-driftglass.sh"

# A synthetic application cache in format 29: invented apps, a string table, both SHA-1 fields.
STRINGS = ["appinfo", "appid", "common", "name", "type", "oslist", "osextended", "config", "installdir", "launch",
           "0", "1", "2", "3", "executable", "description", "arguments"]
def key(name, strings): return struct.pack("<I", strings.index(name))
def text(name, value, strings): return b"\x01" + key(name, strings) + value.encode() + b"\0"
def number(name, value, strings): return b"\x02" + key(name, strings) + struct.pack("<I", value)
def block(name, body, strings): return b"\x00" + key(name, strings) + body + b"\x08"
def tree(appid, title, oslist, strings):
    launch = block("0", text("executable", "invented-starter.exe", strings) + text("type", "default", strings)
                   + block("config", text("oslist", "windows", strings), strings) + text("description", "Invented starter", strings), strings) \
           + block("1", text("executable", "invented-tool.exe", strings) + text("arguments", "-invented", strings) + text("type", "option1", strings)
                   + block("config", text("oslist", "windows", strings), strings), strings)
    return block("appinfo", number("appid", appid, strings)
                 + block("common", text("name", title, strings) + text("type", "Application", strings) + text("oslist", oslist, strings), strings)
                 + block("config", text("installdir", "wallpaper_engine", strings) + block("launch", launch, strings), strings), strings)
def entry(appid, change, body):
    body += b"\x08"
    head = struct.pack("<II", 2, 1711111111) + struct.pack("<Q", 0) + bytes((7 * n + appid) % 256 for n in range(20)) \
         + struct.pack("<I", change) + hashlib.sha1(body).digest()
    return struct.pack("<II", appid, len(head) + len(body)) + head + body
def cache(strings=STRINGS, magic=0x07564429):
    body = entry(31, 11, tree(31, "Invented one", "windows,macos", strings)) \
         + entry(431960, 39000003, tree(431960, "Invented wallpaper program", "windows", strings)) \
         + entry(9042, 12, tree(9042, "Invented two", "windows", strings)) + struct.pack("<I", 0)
    table = struct.pack("<I", len(strings)) + b"".join(s.encode() + b"\0" for s in strings)
    return struct.pack("<II", magic, 1) + struct.pack("<q", 16 + len(body)) + body + table

def entries(data):
    """appid -> (whole entry bytes, text sha, change, binary sha, key-values); and what follows the list."""
    found, position = {}, 16
    table = struct.unpack_from("<q", data, 8)[0]
    while True:
        appid = struct.unpack_from("<I", data, position)[0]
        if appid == 0: break
        size = struct.unpack_from("<I", data, position + 4)[0]
        whole = data[position:position + 8 + size]
        found[appid] = (whole, whole[24:44], struct.unpack_from("<I", whole, 44)[0], whole[48:68], whole[68:])
        position += 8 + size
    return found, data[table:]
def parse(data, strings):
    """Binary key-values into nested dicts (maps), str and int."""
    def walk(position):
        out = {}
        while True:
            kind = data[position]; position += 1
            if kind == 8: return out, position
            name = strings[struct.unpack_from("<I", data, position)[0]]; position += 4
            if kind == 0:
                out[name], position = walk(position)
            elif kind == 1:
                end = data.index(b"\0", position); out[name] = data[position:end].decode(); position = end + 1
            elif kind == 2:
                out[name] = struct.unpack_from("<I", data, position)[0]; position += 4
            else:
                raise ValueError("type %d" % kind)
    return walk(0)[0]
def table_strings(tail):
    count = struct.unpack_from("<I", tail, 0)[0]
    return [s.decode() for s in tail[4:].split(b"\0")[:count]]

class Root:
    def __init__(self, name, installed=True, data=None):
        self.steam = os.path.join(SCRATCH, name, "Steam"); self.support = os.path.join(SCRATCH, name, "support")
        os.makedirs(self.steam + "/appcache"); os.makedirs(self.steam + "/steamapps/common/wallpaper_engine"); os.makedirs(self.support)
        self.path = self.steam + "/appcache/appinfo.vdf"
        open(self.path, "wb").write(cache() if data is None else data)
        if installed:
            open(self.steam + "/steamapps/appmanifest_431960.acf", "w").write(
                '"AppState"\n{\n\t"appid"\t\t"431960"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"wallpaper_engine"\n\t"buildid"\t\t"1234"\n}\n')
    def bytes(self): return open(self.path, "rb").read()
    def launcher(self): return os.path.join(self.steam, LAUNCHER)
    def backups(self):
        folder = self.support + "/steam-backup"
        return sorted(n for n in os.listdir(folder) if n.endswith(".vdf")) if os.path.isdir(folder) else []
    def files(self):
        return sorted(os.path.relpath(os.path.join(d, n), self.steam) for d, _, names in os.walk(self.steam) for n in names)

def run(arguments, running="0", extra=None):
    environment = dict(os.environ, DRIFTGLASS_STEAMROW_TEST_RUNNING=running)
    environment.update(extra or {})
    done = subprocess.run([HELPER] + arguments, capture_output=True, text=True, env=environment, timeout=120, stdin=subprocess.DEVNULL)
    return done.returncode, done.stdout, done.stderr
def row(verb, root, running="0", support=True, more=()):
    arguments = [verb, "--steam-root", root.steam] + (["--support-dir", root.support] if support else []) + list(more) + ["--json"]
    code, out, err = run(arguments, running)
    try:
        answer = json.loads(out)
    except ValueError:
        answer = {}
    one = out.endswith("\n") and len(out.strip().split("\n")) == 1 and set(answer.keys()) == NAMES
    return code, answer, one

failed = []
def check(name, condition, detail=""):
    if not condition: failed.append(name)
    print(("ok   " if condition else "FAIL ") + name + ((" : " + str(detail)) if detail != "" else ""))
def brief(code, answer):
    return "exit %d, result %s, installed %s, patched %s, steamRunning %s, launcher %s, changeNumber %s%s" % (
        code, answer.get("result"), answer.get("installed"), answer.get("patched"), answer.get("steamRunning"), answer.get("launcher"),
        answer.get("changeNumber"), (", detail: " + str(answer.get("detail"))[:160]) if answer.get("detail") else "")

if EXPECT:
    code, out, err = run(["--version"])
    check("--version", code == 0 and out == "driftglass-steamrow %s\n" % EXPECT, out.strip() or err.strip())

# 1. status, patch, patch again, status, unpatch.
a = Root("a")
original = a.bytes()
code, answer, one = row("status", a)
check("status of an installed, unpatched row", code == 0 and one and answer.get("result") == "ok" and answer.get("installed") is True
      and answer.get("patched") is False and answer.get("steamRunning") is False and answer.get("launcher") == "missing"
      and answer.get("changeNumber") == 39000003 and a.bytes() == original and not os.path.exists(a.launcher()), brief(code, answer))

code, answer, one = row("patch", a, more=["--if-needed"])
patched = a.bytes()
check("patch", code == 0 and one and answer.get("result") == "patched" and answer.get("patched") is True and answer.get("launcher") == "written"
      and answer.get("changeNumber") == 39000003 and patched != original, brief(code, answer))
backup = answer.get("backup") or ""
check("patch: the file of before is kept as one backup in the support folder",
      len(a.backups()) == 1 and backup != "" and os.path.realpath(os.path.dirname(backup)) == os.path.realpath(a.support + "/steam-backup"),
      "%s; backups: %s" % (os.path.basename(backup), ", ".join(a.backups())))
check("patch: the backup holds the bytes of before", os.path.isfile(backup) and open(backup, "rb").read() == original)
try:
    before, table_before = entries(original)
    after, table_after = entries(patched)
    strings = table_strings(table_after)
    wallpaper = parse(after[431960][4], strings)["appinfo"]
    old = parse(before[431960][4], table_strings(table_before))["appinfo"]
    launches = wallpaper["config"]["launch"]
    ours = [(n, e) for n, e in launches.items() if e.get("executable") == "launch-driftglass.sh"]
    check("patch read back: every other entry and the string table are the bytes of before",
          after[31][0] == before[31][0] and after[9042][0] == before[9042][0] and table_after == table_before and set(after) == set(before)
          and patched[:8] == original[:8], "entries %s" % sorted(after))
    check("patch read back: oslist and osextended of entry 431960", wallpaper["common"]["oslist"] == "windows,macos"
          and wallpaper["common"].get("osextended") == "macos64,macosapplesilicon" and wallpaper["common"]["name"] == old["common"]["name"],
          "oslist %s, osextended %s" % (wallpaper["common"]["oslist"], wallpaper["common"].get("osextended")))
    check("patch read back: one launch entry for macOS under the next free number, the others unchanged",
          len(ours) == 1 and ours[0][0] == "2" and ours[0][1].get("type") == "default" and ours[0][1].get("config", {}).get("oslist") == "macos"
          and ours[0][1].get("description") == "Wallpaper Engine" and launches["0"] == old["config"]["launch"]["0"] and launches["1"] == old["config"]["launch"]["1"],
          "launch %s: %s" % (ours[0][0] if ours else "?", json.dumps(ours[0][1], ensure_ascii=False) if ours else sorted(launches)))
    check("patch read back: size and binary SHA-1 recomputed, text SHA-1 and change number kept",
          after[431960][3] == hashlib.sha1(after[431960][4]).digest() and after[431960][1] == before[431960][1] and after[431960][2] == before[431960][2]
          and struct.unpack_from("<I", after[431960][0], 4)[0] == len(after[431960][0]) - 8 and len(after[431960][0]) > len(before[431960][0]),
          "entry 431960: %d bytes, were %d" % (len(after[431960][0]), len(before[431960][0])))
    check("patch read back: the string table offset follows the longer entry",
          struct.unpack_from("<q", patched, 8)[0] - struct.unpack_from("<q", original, 8)[0] == len(patched) - len(original))
except Exception as problem:  # the patched file cannot be read by this script
    check("patch read back", False, repr(problem))

launcher_text = open(a.launcher()).read() if os.path.isfile(a.launcher()) else ""
helpers = os.path.dirname(HELPER)
bundle = os.path.dirname(os.path.dirname(helpers)) if os.path.basename(helpers) == "Helpers" and os.path.basename(os.path.dirname(helpers)) == "Contents" else None
wanted = bundle if bundle and bundle.endswith(".app") else "/Applications/Driftglass.app"
check("the launcher: executable, opens the bundle that holds the helper with --show installed, and quits the window on TERM",
      launcher_text.startswith("#!/bin/sh\n") and os.access(a.launcher(), os.X_OK) and ("APP='%s'\n" % wanted) in launcher_text
      and "'/usr/bin/open' -W -a \"$APP\" --args --show installed &" in launcher_text
      and "\"$APP/Contents/MacOS/Driftglass\" --quit-window" in launcher_text and "trap closing TERM INT" in launcher_text,
      "%d bytes, names %s" % (len(launcher_text), wanted))
check("patch: nothing but appinfo.vdf and the launcher was written under the fake Steam root",
      a.files() == sorted(["appcache/appinfo.vdf", "steamapps/appmanifest_431960.acf", LAUNCHER]), ", ".join(a.files()))

code, answer, one = row("patch", a, more=["--if-needed"])
check("patch again", code == 0 and one and answer.get("result") == "already" and answer.get("patched") is True and answer.get("launcher") == "present"
      and a.bytes() == patched and len(a.backups()) == 1 and open(a.launcher()).read() == launcher_text, brief(code, answer))
code, answer, one = row("patch", a, running="1", more=["--if-needed"])
check("patch again while a client runs: still already (nothing is missing)", code == 0 and one and answer.get("result") == "already"
      and answer.get("steamRunning") is True and a.bytes() == patched, brief(code, answer))
code, answer, one = row("status", a)
check("status of the patched row", code == 0 and one and answer.get("result") == "ok" and answer.get("installed") is True and answer.get("patched") is True
      and answer.get("launcher") == "present" and a.bytes() == patched, brief(code, answer))
code, answer, one = row("unpatch", a, running="1")
check("REFUSED: unpatch while a client runs", code == 3 and one and answer.get("result") == "steam-running" and answer.get("steamRunning") is True
      and a.bytes() == patched and os.path.isfile(a.launcher()), brief(code, answer))
code, answer, one = row("unpatch", a)
check("unpatch", code == 0 and one and answer.get("result") == "unpatched" and answer.get("patched") is False and a.bytes() == original
      and not os.path.exists(a.launcher()) and answer.get("detail") is None, brief(code, answer))
code, answer, one = row("status", a)
check("status after unpatch", code == 0 and one and answer.get("result") == "ok" and answer.get("patched") is False and answer.get("launcher") == "missing", brief(code, answer))

# 2. The refusals.
b = Root("b")
code, answer, one = row("patch", b, running="1")
check("REFUSED: patch while a client runs", code == 3 and one and answer.get("result") == "steam-running" and answer.get("steamRunning") is True
      and answer.get("patched") is False and b.bytes() == original and not b.backups(), brief(code, answer))

c = Root("c", installed=False)
code, answer, one = row("patch", c)
check("REFUSED: patch of a row that is not installed", code == 4 and one and answer.get("result") == "not-installed" and answer.get("installed") is False
      and c.bytes() == original and not os.path.exists(c.launcher()) and not c.backups(), brief(code, answer))
code, answer, one = row("status", c)
check("status of a row that is not installed", one and answer.get("installed") is False and answer.get("patched") is False and c.bytes() == original, brief(code, answer))

d = Root("d", data=cache(magic=0x07564428))
other = d.bytes()
code, answer, one = row("patch", d)
check("REFUSED: another magic number (format-changed)", code == 5 and one and answer.get("result") == "format-changed" and d.bytes() == other
      and not os.path.exists(d.launcher()) and not d.backups(), brief(code, answer))

e = Root("e", data=cache(strings=[s if s != "osextended" else "osextendex" for s in STRINGS]))
other = e.bytes()
code, answer, one = row("patch", e)
check("REFUSED: a key missing from the string table (format-changed, no launcher)", code == 5 and one and answer.get("result") == "format-changed"
      and e.bytes() == other and not os.path.exists(e.launcher()) and not e.backups(), brief(code, answer))

f = Root("f")
for arguments in (["frobnicate", "--steam-root", f.steam, "--support-dir", f.support, "--json"],
                  ["--steam-root", f.steam, "--support-dir", f.support, "--json"],
                  ["patch", "unpatch", "--steam-root", f.steam, "--support-dir", f.support, "--json"],
                  ["patch", "--support-dir", f.support, "--json", "--steam-root"]):
    code, out, err = run(arguments)
    try: answer = json.loads(out)
    except ValueError: answer = {}
    shown = " ".join(word if not word.startswith("/") else "<path>" for word in arguments)
    check("REFUSED: wrong command line (%s)" % shown, code == 1 and answer.get("result") == "failed" and str(answer.get("detail", "")).startswith("usage")
          and set(answer.keys()) == NAMES and f.bytes() == original, "exit %d, %s" % (code, str(answer.get("detail"))[:70]))
check("the wrong command lines wrote nothing", f.files() == sorted(["appcache/appinfo.vdf", "steamapps/appmanifest_431960.acf"]) and not f.backups())

g = Root("g")
code, answer, one = row("patch", g, support=False)
check("REFUSED: a fake Steam root with the application's own support folder", code == 1 and one and answer.get("result") == "failed"
      and "--support-dir" in str(answer.get("detail")) and g.bytes() == original and not os.path.exists(g.launcher()), brief(code, answer))

print("row helper check: %s (%s)" % ("ok" if not failed else "FAILED: " + "; ".join(failed), HELPER))
sys.exit(0 if not failed else 1)
PY
exit $?

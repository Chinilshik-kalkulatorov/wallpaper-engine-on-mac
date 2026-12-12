#!/bin/bash
# The row helper of the bundle, driftglass-steamrow (amendment of 2026-12-02 to the increment 11
# contract; the keeper of 1.1.1, increment 13 contract), tried as the program it is: on fake Steam
# roots that this script builds in a throw-away folder under $TMPDIR, with a synthetic application
# cache of invented apps. Never the real Steam folder: every call names --steam-root and
# --support-dir inside that folder (one call leaves --support-dir out on purpose, to see the
# refusal), DRIFTGLASS_STEAMROW_ALLOW_REAL, DRIFTGLASS_STEAM_ROOT and DRIFTGLASS_RUNTIME_DIR are
# taken out of the environment, and whether a Steam client runs is said by
# DRIFTGLASS_STEAMROW_TEST_RUNNING (0, or a file of invented clients), not by the process table.
# The launcher the helper writes is read, never run. Nothing is compiled. A helper inside
# /Applications is refused: this script never runs the installed one.
#
#   tools/app-steamrow-check.sh <driftglass-steamrow> [--expect-version <text>] [--launchd] [--keep]
#
#   --expect-version   `driftglass-steamrow --version` must print "driftglass-steamrow <text>", and
#                      the keeper must log "keeper started, version <text>"
#   --launchd          also `service install|status|remove` against the real launchd of this
#                      session, with a test label (local.driftglass.steamrow.test-rowcheck-<pid>),
#                      a support folder, a LaunchAgents folder and a fake Steam root of the
#                      throw-away folder (never ~/Library/LaunchAgents, never the real label). The
#                      job is booted out and its files deleted in every outcome; the last line
#                      says whether launchd still knows the label. macOS may show its notice about
#                      a background item ("driftglass-steamrow") for it: that is why it is asked
#                      for and not run by tools/build-app.sh --selftest.
#   --keep             leave the throw-away folder in place and print its path (to look at a failure)
#
# What it runs, one line each ("ok" or "FAIL", with what the helper answered):
#   status of an installed, unpatched row; patch; the patch read back byte by byte (entry 431960:
#   oslist, osextended, the launch entry, size and binary SHA-1 recomputed, text SHA-1 and change
#   number kept; every other entry and the string table unchanged; one backup); the launcher's
#   text (since 1.1.0 also: it follows <root>/logs/content_log.txt for the «Terminating» line of
#   431960 and only reads it); patch again (already, nothing written); a launcher as 1.0.0 wrote
#   it, replaced by patch while a client runs (appinfo.vdf untouched); status of the patched row;
#   unpatch refused while
#   a client runs; unpatch (the bytes of before, the launcher gone); and the refusals: a client
#   running, a row that is not installed, another magic number, a key missing from the string
#   table, a wrong command line, a fake root with the application's own support folder.
#   1.1.1, the lock: `patch` and `unpatch` wait while another process holds
#   <support>/steam-backup/patch.lock and do their work when it is released.
#   1.1.1, the keeper (`watch`, intervals scaled by DRIFTGLASS_STEAMROW_TEST_TIME_SCALE=0.05, the
#   clients from a file, the window "told" through a recording stand-in named by
#   DRIFTGLASS_STEAMROW_TEST_OPEN, never /usr/bin/open): a reset found while a client runs and the
#   window told once for that run and change number; nothing written while the client runs; the
#   repair after the client ends; a reset written by the "client" into a running run (a changed
#   file), an unparseable file looked at again; the lock held by another process holds the
#   keeper's repair back until it is released; `keep` off ends the keeper with status 0; onReset
#   nothing; a fake root without a stand-in never starts a window; TERM ends it with status 0; a
#   second keeper on the same support folder waits; the refusals of `watch` (an unknown option, a
#   support folder inside the Steam root, a wrong time scale).
#   1.1.1, the service without launchd: the refusals of `service` (the real label from a helper
#   that is not installed, a test label without its folders, a test label with
#   ~/Library/LaunchAgents); with --launchd also install, already, --reload, status, remove.
#
# tools/build-app.sh --selftest runs it (without --launchd) on the helper inside the bundle. Exit
# status: 0 when every line is ok, 1 otherwise, 64 wrong arguments.
set -uo pipefail

HELPER=""; EXPECT=""; KEEP=0; LAUNCHD=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --expect-version) EXPECT="${2:?--expect-version needs a text}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    --launchd) LAUNCHD=1; shift ;;
    -*) echo "usage: tools/app-steamrow-check.sh <driftglass-steamrow> [--expect-version <text>] [--launchd] [--keep]" >&2; exit 64 ;;
    *) [ -z "$HELPER" ] || { echo "app-steamrow-check: one helper only" >&2; exit 64; }; HELPER="$1"; shift ;;
  esac
done
[ -n "$HELPER" ] && [ -f "$HELPER" ] && [ -x "$HELPER" ] || { echo "app-steamrow-check: no executable at \"$HELPER\"" >&2; exit 64; }
HELPER="$(cd "$(dirname "$HELPER")" && pwd -P)/$(basename "$HELPER")"
case "$HELPER" in
  /Applications/*) echo "app-steamrow-check: $HELPER lies in /Applications; this script never runs the installed helper" >&2; exit 64 ;;
esac
[ -x /usr/bin/python3 ] || { echo "app-steamrow-check: /usr/bin/python3 is missing" >&2; exit 1; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/dg-rowcheck.XXXXXX")" || exit 1
# The test label of --launchd (never the real one); the exit trap boots it out if the check could not.
TEST_LABEL="local.driftglass.steamrow.test-rowcheck-$$"
cleanup() {
  if [ "$LAUNCHD" = "1" ] && launchctl print "gui/$(id -u)/$TEST_LABEL" >/dev/null 2>&1; then
    launchctl bootout "gui/$(id -u)/$TEST_LABEL" >/dev/null 2>&1
    echo "app-steamrow-check: the job $TEST_LABEL was still loaded at the end and was booted out" >&2
  fi
  if [ "$KEEP" = "1" ]; then
    echo "app-steamrow-check: kept $SCRATCH"
  else
    case "$SCRATCH" in */dg-rowcheck.*) rm -rf "$SCRATCH" ;; esac
  fi
}
trap cleanup EXIT

env -u DRIFTGLASS_STEAMROW_ALLOW_REAL -u DRIFTGLASS_STEAM_ROOT -u DRIFTGLASS_RUNTIME_DIR -u DRIFTGLASS_STEAMROW_TEST_RUNNING \
  -u DRIFTGLASS_STEAMROW_TEST_OPEN -u DRIFTGLASS_STEAMROW_TEST_TIME_SCALE -u DRIFTGLASS_TEST_LAUNCHD \
  /usr/bin/python3 -I - "$HELPER" "$SCRATCH" "$EXPECT" "$LAUNCHD" "$TEST_LABEL" <<'PY'
import fcntl, hashlib, json, os, plistlib, signal, struct, subprocess, sys, time

HELPER, SCRATCH, EXPECT, LAUNCHD, TEST_LABEL = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3], sys.argv[4] == "1", sys.argv[5]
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
check("the launcher: executable, opens the bundle that holds the helper with --show installed, and on TERM or «ЗАКРЫТЬ» starts it with --steam-close (window closed, wallpapers stopped; 1.1.1 touch-up)",
      launcher_text.startswith("#!/bin/sh\n") and os.access(a.launcher(), os.X_OK) and ("APP='%s'\n" % wanted) in launcher_text
      and "'/usr/bin/open' -W -a \"$APP\" --args --show installed &" in launcher_text
      and "\"$APP/Contents/MacOS/Driftglass\" --steam-close" in launcher_text and "trap closing TERM INT" in launcher_text,
      "%d bytes, names %s" % (len(launcher_text), wanted))
# 1.1.1 touch-up: the keeper's attach: a fresh request in the support folder makes the launcher open
# no window and stand for the wallpapers while the agent runs.
check("the launcher (1.1.1 touch-up): a fresh keeper's request in the support folder opens no window and waits on the agent's launchd job",
      "steam-attach.request'" in launcher_text and "MODE=attach" in launcher_text
      and "while /bin/launchctl list local.driftglass.agent 2>/dev/null | /usr/bin/grep -q '\"PID\" = '; do /bin/sleep 2; done" in launcher_text
      and "pgrep" not in launcher_text,
      "attach section %s" % ("present" if "MODE=attach" in launcher_text else "MISSING"))
# Review fix: a window start leaves the launch request first (a running window app gets Steam's
# «ЗАПУСТИТЬ» as a reopen without arguments and starts stopped wallpapers on it).
check("the launcher (1.1.1 touch-up): the window start leaves steam-launch.request in the support folder before open",
      "steam-launch.request' 2>/dev/null" in launcher_text
      and launcher_text.find("steam-launch.request' 2>/dev/null") < launcher_text.find("'/usr/bin/open' -W -a \"$APP\" --args --show installed &"),
      "request line %s" % ("present" if "steam-launch.request" in launcher_text else "MISSING"))
# 1.1.0: Steam's «ЗАКРЫТЬ» sends no signal; the launcher follows the client's content_log for the
# «Terminating» line of 431960 (it only reads that file: the check below of what was written under
# the fake root stays two files, and no logs folder is made).
check("the launcher (1.1.0): follows <steam root>/logs/content_log.txt for the Terminating line of 431960, its children end by KILL",
      ("LOG='%s/logs/content_log.txt'\n" % a.steam) in launcher_text
      and "/usr/bin/tail -n 0 -F \"$LOG\"" in launcher_text
      and "*\"AppID 431960 state changed : \"*Terminating*) close_window; exit 0 ;;" in launcher_text
      and "kill -KILL \"$OPENER\"" in launcher_text and not os.path.exists(os.path.join(a.steam, "logs")),
      "LOG line %s" % ("present" if "LOG='" in launcher_text else "MISSING"))
check("patch: nothing but appinfo.vdf and the launcher was written under the fake Steam root",
      a.files() == sorted(["appcache/appinfo.vdf", "steamapps/appmanifest_431960.acf", LAUNCHER]), ", ".join(a.files()))

code, answer, one = row("patch", a, more=["--if-needed"])
check("patch again", code == 0 and one and answer.get("result") == "already" and answer.get("patched") is True and answer.get("launcher") == "present"
      and a.bytes() == patched and len(a.backups()) == 1 and open(a.launcher()).read() == launcher_text, brief(code, answer))
# The launcher 1.0.0 wrote (a TERM trap only; invented bundle path) is replaced by the 1.1.0 text,
# by a temporary file and a rename, also while a client runs; appinfo.vdf is not touched for it.
with open(a.launcher(), "w") as old_launcher:
    old_launcher.write("#!/bin/sh\n# Wallpaper Engine on this Mac: Steam starts this for app 431960.\n"
                       "# Written by driftglass-steamrow, which replaces it when its text changes. Do not edit.\n"
                       "APP='/Applications/Invented.app'\n'/usr/bin/open' -W -a \"$APP\" --args --show installed &\n"
                       "OPENER=$!\ntrap closing TERM INT\nwait \"$OPENER\"\nexit 0\n")
os.chmod(a.launcher(), 0o755)
code, answer, one = row("patch", a, running="1", more=["--if-needed"])
check("patch over the launcher of 1.0.0 while a client runs: the launcher is written again, appinfo.vdf stays",
      code == 0 and one and answer.get("result") == "already" and answer.get("launcher") == "written" and a.bytes() == patched
      and open(a.launcher()).read() == launcher_text and os.access(a.launcher(), os.X_OK) and len(a.backups()) == 1, brief(code, answer))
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


# 3. 1.1.1, the lock of rule 2: `patch` and `unpatch` wait while another process holds
# <support>/steam-backup/patch.lock (an exclusive flock taken here), and do their work once it goes.
def hold_lock(root):
    os.makedirs(root.support + "/steam-backup", exist_ok=True)
    descriptor = os.open(root.support + "/steam-backup/patch.lock", os.O_RDWR | os.O_CREAT, 0o644)
    fcntl.flock(descriptor, fcntl.LOCK_EX)
    return descriptor
def release_lock(descriptor):
    fcntl.flock(descriptor, fcntl.LOCK_UN)
    os.close(descriptor)
def started(arguments, extra=None):
    environment = dict(os.environ)
    environment.update(extra or {})
    return subprocess.Popen([HELPER] + arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment,
                            stdin=subprocess.DEVNULL, start_new_session=True)
HOLD = 2.0
for verb, before_bytes, wanted in (("patch", None, "patched"), ("unpatch", "patched", "unpatched")):
    lk = Root("lock-" + verb)
    if before_bytes == "patched":
        row("patch", lk)
    start_bytes = lk.bytes()
    held = hold_lock(lk)
    begun = time.monotonic()
    waiting = started([verb, "--steam-root", lk.steam, "--support-dir", lk.support, "--json"], {"DRIFTGLASS_STEAMROW_TEST_RUNNING": "0"})
    time.sleep(HOLD)
    still_waiting = waiting.poll() is None and lk.bytes() == start_bytes
    release_lock(held)
    try:
        out, err = waiting.communicate(timeout=60)
    except subprocess.TimeoutExpired:
        waiting.kill(); out, err = waiting.communicate()
    took = time.monotonic() - begun
    try: answer = json.loads(out)
    except ValueError: answer = {}
    check("the lock (1.1.1): %s waits while another process holds steam-backup/patch.lock, then does its work" % verb,
          still_waiting and waiting.returncode == 0 and answer.get("result") == wanted and took >= HOLD and lk.bytes() != start_bytes,
          "still waiting after %.1f s: %s; then exit %s, result %s, %.1f s in all" % (HOLD, still_waiting, waiting.returncode, answer.get("result"), took))

# 4. 1.1.1, the keeper: `driftglass-steamrow watch` on fake roots.
SCALE = "0.05"   # poll 0.1 s, one attempt in 0.5 s, a failed one again after 3 s, the look 0.25 s after a client starts
RECORDER = os.path.join(SCRATCH, "open-standin.sh")
OPENED = os.path.join(SCRATCH, "opened.txt")
with open(RECORDER, "w") as stand_in:
    stand_in.write("#!/bin/sh\n# Records what the keeper would have given /usr/bin/open; opens nothing.\nprintf '%%s\\n' \"$*\" >> '%s'\nexit 0\n" % OPENED)
os.chmod(RECORDER, 0o755)
INVENTED_BUNDLE = os.path.join(SCRATCH, "Invented Wallpaper.app")   # never exists; only recorded
def opened():
    return open(OPENED).read().splitlines() if os.path.isfile(OPENED) else []
def settings(root, text):
    with open(root.support + "/steamrow-settings.json.tmp", "w") as out:
        out.write(text + "\n")
    os.rename(root.support + "/steamrow-settings.json.tmp", root.support + "/steamrow-settings.json")
def clients(path, text):
    with open(path + ".tmp", "w") as out:
        out.write(text + "\n")
    os.rename(path + ".tmp", path)
def keeper(root, clients_file, opener=True, extra=None, more=()):
    environment = {"DRIFTGLASS_STEAMROW_TEST_RUNNING": clients_file, "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": SCALE}
    if opener: environment["DRIFTGLASS_STEAMROW_TEST_OPEN"] = RECORDER
    environment.update(extra or {})
    return started(["watch", "--steam-root", root.steam, "--support-dir", root.support, "--bundle", INVENTED_BUNDLE] + list(more), environment)
def log_lines(root):
    path = root.support + "/steamrow.log"
    return [line.split(" ", 1)[1] if " " in line else line for line in open(path).read().splitlines()] if os.path.isfile(path) else []
def wait_for(condition, seconds=20):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if condition(): return True
        time.sleep(0.05)
    return condition()
def has(root, text, count=1):
    return sum(1 for line in log_lines(root) if text in line) >= count
def ended(process, seconds=15):
    try:
        process.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        return None
    return process.returncode
def stop(process):
    if process.poll() is None:
        process.send_signal(signal.SIGTERM)
    code = ended(process)
    if code is None:
        process.kill(); process.wait()
    return code
def brief_log(root, last=6):
    return " | ".join(log_lines(root)[-last:])[:400]
keepers = []
try:
    k = Root("keeper")
    original = k.bytes()
    running = os.path.join(SCRATCH, "keeper-clients.txt")
    clients(running, "4242 1700000000")
    one = keeper(k, running); keepers.append(one)
    found = wait_for(lambda: has(k, "window told: change 39000003, onReset ask"))
    check("watch: started on a fake root with the log's first lines" + (" and version %s" % EXPECT if EXPECT else ""),
          has(k, "watch: a test Steam folder " + k.steam) and (has(k, "keeper started, version " + EXPECT) if EXPECT else has(k, "keeper started, version ")),
          brief_log(k, 3))
    check("watch: a reset found while a client runs (row installed, not patched) and the window told through the stand-in",
          found and has(k, "client started: pid 4242") and has(k, "row: installed true, patched false, change 39000003")
          and has(k, "reset found: change 39000003, client pid 4242")
          and opened() == ["-n -a %s --args --steam-row-reset" % INVENTED_BUNDLE], "%s; stand-in got %s" % (brief_log(k), opened()))
    time.sleep(1.0)
    check("watch: told once for that client run and change number; nothing written while the client runs",
          len(opened()) == 1 and k.bytes() == original and not os.path.exists(k.launcher()) and not k.backups()
          and not has(k, "patch:"), "stand-in calls %d" % len(opened()))
    clients(running, "0")
    repaired = wait_for(lambda: has(k, "patch: patched, change 39000003, launcher written"))
    code, answer, _ = row("status", k)
    check("watch: the repair after the client ends (patch, one backup, the launcher written)",
          repaired and has(k, "client ended: pid 4242") and answer.get("patched") is True and len(k.backups()) == 1
          and os.path.isfile(k.launcher()), brief_log(k, 3))
    # A new client run; the "client" writes Valve's newer record (here: the bytes of before) while it runs.
    clients(running, "4243 1700000100")
    wait_for(lambda: has(k, "client started: pid 4243") and has(k, "row: installed true, patched true, change 39000003"))
    time.sleep(0.5)
    with open(k.path + ".client", "wb") as half:
        half.write(original[:len(original) // 3])   # a file the client is still writing: it does not parse
    os.rename(k.path + ".client", k.path)
    looked_again = wait_for(lambda: has(k, "looked at again"))
    with open(k.path + ".client", "wb") as whole:
        whole.write(original)
    os.rename(k.path + ".client", k.path)
    found = wait_for(lambda: has(k, "reset found: change 39000003, client pid 4243"))
    wait_for(lambda: len(opened()) == 2 and has(k, "window told: change 39000003, onReset ask", 2), 10)
    check("watch: a file changed while the client runs is parsed again; one that does not parse is looked at again",
          looked_again and found, brief_log(k, 5))
    check("watch: the reset of the new client run tells the window a second time", len(opened()) == 2 and has(k, "window told: change 39000003, onReset ask", 2),
          "stand-in calls %d" % len(opened()))
    # The lock: another process holds patch.lock when the client ends; the keeper's repair waits.
    held = hold_lock(k)
    clients(running, "0")
    wait_for(lambda: has(k, "client ended: pid 4243"))
    time.sleep(HOLD)
    patches_before = sum(1 for line in log_lines(k) if line.startswith("patch:"))
    unchanged = k.bytes() == original
    release_lock(held)
    repaired = wait_for(lambda: sum(1 for line in log_lines(k) if line.startswith("patch:")) > patches_before)
    code, answer, _ = row("status", k)
    check("watch: the lock held by another process holds the keeper's repair back; it patches once the lock goes",
          unchanged and patches_before == 1 and repaired and has(k, "patch: patched, change 39000003", 2) and answer.get("patched") is True,
          "while held: file unchanged %s, patch lines %d; after: %s" % (unchanged, patches_before, brief_log(k, 1)))
    # keep off: the keeper ends at its next event with status 0.
    settings(k, '{"keep":false,"onReset":"ask"}')
    clients(running, "4244 1700000200")
    code = ended(one, 15)
    check("watch: keep off in steamrow-settings.json ends the keeper at its next event, status 0",
          code == 0 and has(k, "keep is off in steamrow-settings.json (at client started): the keeper ends"), "exit %s; %s" % (code, brief_log(k, 2)))

    # onReset nothing; then TERM; a second keeper on the same support folder waits.
    n = Root("nothing")
    running_n = os.path.join(SCRATCH, "nothing-clients.txt")
    clients(running_n, "5151 1700000300")
    settings(n, '{"keep":true,"onReset":"nothing"}')
    before = len(opened())
    two = keeper(n, running_n); keepers.append(two)
    found = wait_for(lambda: has(n, "window not told: onReset is nothing"))
    check("watch: onReset nothing: the reset is logged, the window is not started", found and has(n, "reset found: change 39000003, client pid 5151")
          and len(opened()) == before, brief_log(n, 2))
    three = keeper(n, running_n); keepers.append(three)
    waits = wait_for(lambda: has(n, "watch: another keeper holds steamrow-watch.lock; waiting for it to end"))
    code3 = stop(three)
    check("watch: a second keeper on the same support folder waits, and TERM ends it with status 0",
          waits and code3 == 0 and has(n, "keeper ended: TERM (it never ran)") and sum(1 for line in log_lines(n) if line.startswith("keeper started")) == 1,
          "exit %s" % code3)
    code2 = stop(two)
    check("watch: TERM ends the keeper with status 0", code2 == 0 and has(n, "keeper ended: TERM"), "exit %s; %s" % (code2, brief_log(n, 1)))

    # A fake root without the stand-in never starts a window (the real /usr/bin/open is only for the real row).
    w = Root("no-opener")
    running_w = os.path.join(SCRATCH, "no-opener-clients.txt")
    clients(running_w, "6161 1700000400")
    before = len(opened())
    four = keeper(w, running_w, opener=False); keepers.append(four)
    said = wait_for(lambda: has(w, "window could not be told: a Steam root that is not the real one starts no window"))
    code4 = stop(four)
    check("watch: a fake root without DRIFTGLASS_STEAMROW_TEST_OPEN starts no window", said and code4 == 0 and len(opened()) == before, brief_log(w, 2))

    # The refusals of `watch`: exit 1 with the helper's failure object, nothing written.
    r = Root("watch-refused")
    for name, arguments, extra in (
            ("an unknown option", ["watch", "--steam-root", r.steam, "--support-dir", r.support, "--frobnicate"], {}),
            ("a support folder inside the Steam root", ["watch", "--steam-root", r.steam, "--support-dir", r.steam + "/support"], {}),
            ("a time scale above 1", ["watch", "--steam-root", r.steam, "--support-dir", r.support], {"DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "2"})):
        code, out, err = run(arguments, running="0", extra=extra)
        try: answer = json.loads(out)
        except ValueError: answer = {}
        check("REFUSED: watch with %s (exit 1, nothing written)" % name, code == 1 and answer.get("result") == "failed" and set(answer.keys()) == NAMES
              and not os.path.exists(r.support + "/steamrow.log") and not os.path.exists(r.steam + "/support"), "exit %d, %s" % (code, str(answer.get("detail"))[:110]))
finally:
    for process in keepers:
        if process.poll() is None:
            process.kill(); process.wait()

# 5. 1.1.1, the service. Refusals first: nothing is looked at or written for them.
SERVICE_NAMES = {"action", "label", "result", "loaded", "pid", "program", "description", "descriptionPresent", "loginCopyPath", "loginCopy", "settings", "detail"}
def service(arguments):
    code, out, err = run(["service"] + arguments + ["--json"])
    try: answer = json.loads(out)
    except ValueError: answer = {}
    return code, answer, set(answer.keys()) == SERVICE_NAMES and out.endswith("\n") and len(out.strip().split("\n")) == 1
s = Root("service")
agents = os.path.join(SCRATCH, "service", "LaunchAgents")
for name, arguments, needle in (
        ("install of the real label from a helper that is not installed", ["install"], "installed and removed only by the helper inside the installed application"),
        ("remove of the real label from a helper that is not installed", ["remove"], "installed and removed only by the helper inside the installed application"),
        ("a test label without --support and --launch-agents", ["install", "--label", TEST_LABEL, "--steam-root", s.steam], "needs --support and --launch-agents"),
        ("a test label with ~/Library/LaunchAgents", ["install", "--label", TEST_LABEL, "--support", s.support, "--launch-agents",
                                                       os.path.expanduser("~/Library/LaunchAgents"), "--steam-root", s.steam], "never uses ~/Library/LaunchAgents"),
        ("a test label's install without --steam-root", ["install", "--label", TEST_LABEL, "--support", s.support, "--launch-agents", agents], "needs --steam-root"),
        ("a label that is neither", ["status", "--label", "local.driftglass.other"], "starts with local.driftglass.steamrow.test-")):
    code, answer, one = service(arguments)
    check("REFUSED: service, %s (exit 2)" % name, code == 2 and one and answer.get("result") == "refused" and answer.get("loaded") is False
          and needle in str(answer.get("detail")) and not os.path.exists(agents) and not os.path.exists(s.support + "/launchd"),
          "exit %d, %s" % (code, str(answer.get("detail"))[:120]))

if LAUNCHD:
    UID = os.getuid()
    TARGET = "gui/%d/%s" % (UID, TEST_LABEL)
    def known():
        return subprocess.run(["/bin/launchctl", "print", TARGET], capture_output=True, text=True, stdin=subprocess.DEVNULL).returncode == 0
    test = ["--label", TEST_LABEL, "--support", s.support, "--launch-agents", agents]
    description = os.path.join(s.support, "launchd", TEST_LABEL + ".plist")
    login_copy = os.path.join(agents, TEST_LABEL + ".plist")
    try:
        check("service (test label): launchd does not know the label before", not known(), TEST_LABEL)
        code, answer, one = service(["status"] + test)
        check("service status before install", code == 0 and one and answer.get("result") == "ok" and answer.get("loaded") is False
              and answer.get("descriptionPresent") is False and answer.get("settings") == {"keep": True, "onReset": "ask"}, json.dumps(answer)[:200])
        code, answer, one = service(["install"] + test + ["--steam-root", s.steam])
        first_pid = answer.get("pid")
        check("service install: installed, loaded and running the helper", code == 0 and one and answer.get("result") == "installed"
              and answer.get("loaded") is True and isinstance(first_pid, int) and answer.get("program") == HELPER and known(),
              "exit %d, result %s, pid %s, program %s" % (code, answer.get("result"), first_pid, answer.get("program")))
        job = plistlib.load(open(description, "rb")) if os.path.isfile(description) else {}
        check("service install: the description as the contract lists it, and the same bytes as the login copy in the test's LaunchAgents folder",
              os.path.isfile(login_copy) and open(login_copy, "rb").read() == open(description, "rb").read()
              and job.get("Label") == TEST_LABEL
              and job.get("ProgramArguments") == [HELPER, "watch", "--steam-root", os.path.realpath(s.steam), "--support-dir", s.support]
              and job.get("RunAtLoad") is True and job.get("KeepAlive") == {"SuccessfulExit": False} and job.get("ProcessType") == "Background"
              and job.get("LowPriorityIO") is True and job.get("LimitLoadToSessionType") == "Aqua"
              and job.get("StandardOutPath") == os.path.join(s.support, "steamrow-launchd.log") and job.get("StandardErrorPath") == job.get("StandardOutPath"),
              json.dumps(job)[:300])
        started_log = wait_for(lambda: has(s, "keeper started, version "), 15)
        check("service install: the job's keeper runs on the fake root and logs", started_log and has(s, "watch: a test Steam folder"), brief_log(s, 2))
        code, answer, one = service(["install"] + test + ["--steam-root", s.steam])
        check("service install again: already (running with this program)", code == 0 and one and answer.get("result") == "already" and answer.get("pid") == first_pid,
              "result %s, pid %s" % (answer.get("result"), answer.get("pid")))
        code, answer, one = service(["install", "--reload"] + test + ["--steam-root", s.steam])
        check("service install --reload: reloaded, a new keeper process", code == 0 and one and answer.get("result") == "reloaded"
              and isinstance(answer.get("pid"), int) and answer.get("pid") != first_pid,
              "result %s, pid %s (was %s)" % (answer.get("result"), answer.get("pid"), first_pid))
        code, answer, one = service(["status"] + test)
        check("service status: ok, loaded, its pid and program", code == 0 and one and answer.get("result") == "ok" and answer.get("loaded") is True
              and isinstance(answer.get("pid"), int) and answer.get("program") == HELPER and answer.get("descriptionPresent") is True and answer.get("loginCopy") is True,
              json.dumps(answer)[:200])
        code, answer, one = service(["remove"] + test)
        check("service remove: booted out, both files deleted, launchd no longer knows the label", code == 0 and one and answer.get("result") == "removed"
              and not known() and not os.path.exists(description) and not os.path.exists(login_copy), "result %s" % answer.get("result"))
        code, answer, one = service(["remove"] + test)
        check("service remove again: absent", code == 0 and one and answer.get("result") == "absent", "result %s" % answer.get("result"))
        check("service: the keeper ended by TERM when its job was booted out", has(s, "keeper ended: TERM"), brief_log(s, 2))
    finally:
        if known():
            subprocess.run(["/bin/launchctl", "bootout", TARGET], capture_output=True, stdin=subprocess.DEVNULL)
        for leftover in (description, login_copy):
            if os.path.isfile(leftover): os.remove(leftover)
    check("service (test label): nothing left behind: launchctl print %s fails" % TARGET, not known() and not os.path.exists(description) and not os.path.exists(login_copy))

print("row helper check: %s (%s)" % ("ok" if not failed else "FAILED: " + "; ".join(failed), HELPER))
sys.exit(0 if not failed else 1)
PY
exit $?

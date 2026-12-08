#!/bin/bash
# What to run when Wallpaper Engine content has arrived in the Steam folders: one pass that imports
# it into the library, checks every item with the formats library, and draws the scenes with both
# scene hosts of the application next to each item's own preview.
#
#   tools/first-content.sh [--library <root>] [--steam-root <folder>] [--out <folder>]
#                          [--limit N] [--engines list] [--size WxH] [--time seconds | --times a,b,c]
#                          [--no-import] [--import-arg <argument>]...
#
#   --library     the library root (default: the real one, ~/Library/Application Support/Driftglass/library,
#                 which is also what the application shows)
#   --steam-root  another folder to treat as the Steam folder (a rehearsal tree, or an external disk
#                 that SteamCMD filled); default: the Steam folder of this account, read only through
#                 the allow-list gate of LibraryKit
#   --out         where the report goes (default: content/reports/<date-time>, git-ignored)
#   --limit       draw at most this many scenes (default 40; stock scenes come first)
#   --engines     engines of tools/engine-compare.py (default mirage-host,wm-host)
#   --time        the moment of the scene that is drawn, in seconds (default 3)
#   --times       several moments, each a comparison of its own: the first into <out>/compare,
#                 the others into <out>/compare-<seconds>s. A scene is judged at 3, 20 and 60 s
#                 (docs/02-architecture.md, increment 5): what scripts and particle systems
#                 bring in later counts as much as the first frame. `--times 3,20,60` takes
#                 about a minute and a half per scene and engine.
#   --no-import   do not import; only check and draw what the library already holds
#   --import-arg  passed on to `driftglass-library steam import` (for example --quiet-seconds 1 in a rehearsal)
#
# It needs the tools of tools/stand-build.sh (vendor/_build/stand/bin, or the folder that
# DRIFTGLASS_STAND_BIN names). The scenes that are drawn are the ones the library itself lists
# as scenes, so a project without a type or with a scene file of another name is among them and
# an editor template is not. It writes only into the
# library root and the report folder: nothing in a Steam folder or in an item is changed, nothing
# is uploaded, and the pictures of the owner's wallpapers stay in the git-ignored report folder.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# DRIFTGLASS_STAND_BIN: another folder with the tools (for a working tree that is not committed
# yet: links to its debug builds next to the committed wetool and driftglass-library).
BIN="${DRIFTGLASS_STAND_BIN:-$ROOT/vendor/_build/stand/bin}"
export DRIFTGLASS_STAND_BIN="$BIN"
LIBRARY="$HOME/Library/Application Support/Driftglass/library"
STEAM_ROOT=""
OUT=""
LIMIT=40
ENGINES="mirage-host,wm-host"
SIZE="1280x720"
SECONDS_IN=3
TIMES=""
IMPORT=1
IMPORT_ARGS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --library) LIBRARY="${2:?}"; shift 2 ;;
    --steam-root) STEAM_ROOT="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --limit) LIMIT="${2:?}"; shift 2 ;;
    --engines) ENGINES="${2:?}"; shift 2 ;;
    --size) SIZE="${2:?}"; shift 2 ;;
    --time) SECONDS_IN="${2:?}"; shift 2 ;;
    --times) TIMES="${2:?}"; shift 2 ;;
    --no-import) IMPORT=0; shift ;;
    --import-arg) IMPORT_ARGS+=("${2:?}"); shift 2 ;;
    *) sed -n '2,32p' "$0" >&2; exit 64 ;;
  esac
done
[ -n "$OUT" ] || OUT="$ROOT/content/reports/$(date '+%Y%m%d-%H%M%S')"
for tool in wetool driftglass-library scenehost-view driftglass-scenehost-mirage driftglass-scenehost-wm; do
  [ -x "$BIN/$tool" ] || { echo "first-content: $BIN/$tool is missing: run tools/stand-build.sh first" >&2; exit 1; }
done
# The comparison stand needs Pillow. In the owner's interactive shell `python3` is an alias of an
# interpreter that has it; a script gets another one, so the interpreter is looked for here.
PYTHON=""
for candidate in /opt/homebrew/opt/python@3.10/bin/python3.10 /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3; do
  if [ -x "$candidate" ] && "$candidate" -I -c "import PIL" 2>/dev/null; then PYTHON="$candidate"; break; fi
done
[ -n "$PYTHON" ] || { echo "first-content: no python3 with the Pillow module was found" >&2; exit 1; }
mkdir -p "$OUT"
say() { echo "$*" | tee -a "$OUT/SUMMARY.txt"; }
lib() {
  if [ -n "$STEAM_ROOT" ]; then "$BIN/driftglass-library" --library "$LIBRARY" --steam-root "$STEAM_ROOT" "$@"
  else "$BIN/driftglass-library" --library "$LIBRARY" "$@"; fi
}

say "first-content: $(date '+%Y-%m-%d %H:%M:%S'); tools of $(head -1 "$BIN/BUILD_INFO" 2>/dev/null)"
say "library: $LIBRARY"
say "free disk: $(df -g /System/Volumes/Data | awk 'NR==2{print $4}') GiB"

# 1. What Steam has, and the import.
lib steam scan > "$OUT/1-steam-scan.txt" 2>&1; say "steam scan: exit $?"
sed 's/^/    /' "$OUT/1-steam-scan.txt" | head -40 | tee -a "$OUT/SUMMARY.txt"
if [ "$IMPORT" = "1" ]; then
  lib steam import ${IMPORT_ARGS[@]+"${IMPORT_ARGS[@]}"} > "$OUT/2-steam-import.txt" 2>&1; say "steam import: exit $? (0 done, 2 partly, 3 nothing found, 4 no space)"
  sed 's/^/    /' "$OUT/2-steam-import.txt" | head -60 | tee -a "$OUT/SUMMARY.txt"
fi
lib status > "$OUT/3-status.txt" 2>&1
lib list > "$OUT/3-list.txt" 2>&1
lib verify --quick > "$OUT/3-verify.txt" 2>&1; say "library verify (quick): exit $?"
sed 's/^/    /' "$OUT/3-status.txt" | head -30 | tee -a "$OUT/SUMMARY.txt"

# 2. Every wallpaper the library holds, from the library's own list (so an editor template under
#    base/projects/templates, which is no wallpaper, is not taken for one): stock wallpapers first,
#    then the items. library-scenes.txt holds the folders of what the library calls a scene,
#    whatever the scene file is called and whether or not project.json names a type.
ASSETS="$LIBRARY/base/assets"
: > "$OUT/items.txt"
: > "$OUT/library-scenes.txt"
lib --json list --present --limit 100000 > "$OUT/3-list.json" 2>"$OUT/3-list.err"
"$PYTHON" -I - "$OUT/3-list.json" "$LIBRARY" "$OUT/items.txt" "$OUT/library-scenes.txt" <<'PY'
import json, os, sys
listing, library, items_file, scenes_file = sys.argv[1:5]
try:
    records = json.load(open(listing))
except Exception:
    records = []
rows = []
for record in records if isinstance(records, list) else []:
    relative = record.get("relativePath")
    if not isinstance(relative, str) or not relative:
        continue
    folder = os.path.join(library, relative)
    if os.path.isfile(os.path.join(folder, "project.json")):
        rows.append((0 if record.get("origin") == "stock" else 1, folder, str(record.get("kind", ""))))
rows.sort()
with open(items_file, "w") as handle:
    handle.write("".join(folder + "\n" for _, folder, _ in rows))
with open(scenes_file, "w") as handle:
    handle.write("".join(folder + "\n" for _, folder, kind in rows if kind == "scene"))
PY
if [ ! -s "$OUT/items.txt" ]; then
  # A library that cannot be listed (an older tool): fall back to the folders themselves.
  say "the library gave no list of its items: taking the item folders as they lie"
  rm -f "$OUT/library-scenes.txt"
  if [ -d "$LIBRARY/base/projects/defaultprojects" ]; then
    find "$LIBRARY/base/projects/defaultprojects" -mindepth 1 -maxdepth 1 -type d | sort | while read -r folder; do
      [ -f "$folder/project.json" ] && echo "$folder" >> "$OUT/items.txt"
    done
  fi
  if [ -d "$LIBRARY/items" ]; then
    find "$LIBRARY/items" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | sort | while read -r folder; do
      [ -f "$folder/project.json" ] && echo "$folder" >> "$OUT/items.txt"
    done
  fi
fi
say "item folders in the library: $(wc -l < "$OUT/items.txt" | tr -d ' ') (base files: $([ -d "$ASSETS" ] && echo present || echo MISSING))"

# 3. The formats library over every item.
mkdir -p "$OUT/wekit"
"$PYTHON" -I - "$OUT" "$BIN/wetool" "$ASSETS" <<'PY' | tee -a "$OUT/SUMMARY.txt"
import json, subprocess, sys, os, collections
out, wetool, assets = sys.argv[1], sys.argv[2], sys.argv[3]
folders = [line.strip() for line in open(os.path.join(out, "items.txt")) if line.strip()]
kinds = collections.Counter()
failures, remarks, scenes = [], collections.Counter(), []
census = collections.Counter()
def run(arguments):
    try:
        done = subprocess.run([wetool] + arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=300)
        return done.returncode, done.stdout.decode("utf-8", "replace"), done.stderr.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return None, "", "timed out after 300 s"
def walk(value, path=""):
    # collects every list of strings that looks like remarks, whatever the document calls it
    if isinstance(value, dict):
        for key, inner in value.items():
            walk(inner, key)
    elif isinstance(value, list):
        if path.lower() in ("issues", "remarks", "warnings", "unresolved", "missing", "unsupported", "notes", "errors"):
            for entry in value:
                text = entry if isinstance(entry, str) else json.dumps(entry, ensure_ascii=False, sort_keys=True)
                remarks[(path.lower(), text[:160])] += 1
        else:
            for entry in value:
                walk(entry, path)
for folder in folders:
    name = os.path.basename(folder)
    status, text, errors = run(["info", folder, "--json"])
    kind = "unreadable"
    try:
        document = json.loads(text)
        kind = str(document.get("kind") or document.get("type") or (document.get("project") or {}).get("type") or "unknown").lower()
        walk(document)
    except Exception:
        pass
    if status != 0:
        failures.append(("info", name, status, (errors or text).strip().splitlines()[-1:] or [""]))
    kinds[kind] += 1
    with open(os.path.join(out, "wekit", name + ".info.json"), "w") as handle:
        handle.write(text or errors)
    if kind == "scene":
        scenes.append(folder)
        arguments = ["scan", folder, "--json"] + (["--assets", assets] if os.path.isdir(assets) else [])
        status, text, errors = run(arguments)
        with open(os.path.join(out, "wekit", name + ".scan.json"), "w") as handle:
            handle.write(text or errors)
        if status != 0:
            failures.append(("scan", name, status, (errors or text).strip().splitlines()[-1:] or [""]))
        try:
            document = json.loads(text)
            walk(document)
            for key in ("textureFormats", "formats", "containerVersions", "features", "objectKinds", "effects", "shaders"):
                value = document.get(key)
                if isinstance(value, dict):
                    for inner, count in value.items():
                        census[(key, str(inner))] += count if isinstance(count, int) else 1
                elif isinstance(value, list):
                    for inner in value:
                        census[(key, inner if isinstance(inner, str) else json.dumps(inner, sort_keys=True)[:80])] += 1
        except Exception:
            pass
# What is drawn: the scenes of the library's own list when there is one; the formats library's
# verdict otherwise. Where the two differ, it is said.
library_scenes = None
try:
    library_scenes = [line.strip() for line in open(os.path.join(out, "library-scenes.txt")) if line.strip()]
except OSError:
    pass
if library_scenes is not None:
    for folder in sorted(set(library_scenes) ^ set(scenes)):
        print("  the library and the formats library differ about %s: %s" % (os.path.basename(folder),
              "the library calls it a scene, wetool does not" if folder in library_scenes else "wetool calls it a scene, the library does not"))
    scenes = library_scenes
with open(os.path.join(out, "scenes.txt"), "w") as handle:
    handle.write("\n".join(scenes) + ("\n" if scenes else ""))
print("formats library (wetool) over %d item folders: %s" % (len(folders), ", ".join("%s %d" % pair for pair in sorted(kinds.items())) or "none"))
print("  commands that failed: %d" % len(failures))
for command, name, status, last in failures[:25]:
    print("    %s %s: exit %s: %s" % (command, name, status, last[0][:200]))
if remarks:
    print("  remarks, most frequent first (%d different):" % len(remarks))
    for (kind, text), count in remarks.most_common(25):
        print("    %4d x [%s] %s" % (count, kind, text))
if census:
    print("  census of the scenes:")
    for (key, inner), count in sorted(census.items(), key=lambda pair: (pair[0][0], -pair[1]))[:40]:
        print("    %s %s: %d" % (key, inner, count))
PY

# 4. The scenes through both hosts, next to their previews.
count="$(wc -l < "$OUT/scenes.txt" 2>/dev/null | tr -d ' ')"
[ -n "$TIMES" ] || TIMES="$SECONDS_IN"
say "scenes: ${count:-0}; drawing at most $LIMIT with $ENGINES at $SIZE, at $TIMES s into the scene"
[ "${count:-0}" -gt 0 ] || TIMES=""
if [ -n "$TIMES" ] && [ ! -d "$ASSETS" ]; then say "  the base files are missing: scenes are drawn without them (most will lack their shaders)"; mkdir -p "$OUT/no-assets/shaders"; ASSETS="$OUT/no-assets"; fi
FIRST_MOMENT=1
for MOMENT in $(echo "$TIMES" | tr ',' ' '); do
  # The first moment keeps the names of before (compare, 4-compare.txt); the others add theirs.
  if [ "$FIRST_MOMENT" = 1 ]; then COMPARE="$OUT/compare"; COMPARE_LOG="$OUT/4-compare.txt"
  else COMPARE="$OUT/compare-${MOMENT}s"; COMPARE_LOG="$OUT/4-compare-${MOMENT}s.txt"; fi
  FIRST_MOMENT=0
  # The longest wait is the moment itself plus the load: the stand's limit follows the moment.
  LIMIT_SECONDS=$(( ${MOMENT%.*} + 120 ))
  head -n "$LIMIT" "$OUT/scenes.txt" | tr '\n' '\0' | xargs -0 "$PYTHON" -I "$ROOT/tools/engine-compare.py" \
      --assets "$ASSETS" --out "$COMPARE" --engines "$ENGINES" --size "$SIZE" --time "$MOMENT" --timeout "$LIMIT_SECONDS" > "$COMPARE_LOG" 2>&1
  say "engine comparison at $MOMENT s: exit $?"
  "$PYTHON" -I - "$COMPARE/report.json" <<'PY' | tee -a "$OUT/SUMMARY.txt"
import json, sys, collections
try:
    report = json.load(open(sys.argv[1]))
except Exception as error:
    print("  no report:", error); sys.exit(0)
items = [item for item in report.get("items", []) if item.get("engines")]
per = collections.defaultdict(collections.Counter)
memory = collections.defaultdict(list)
to_preview = collections.defaultdict(list)
closest = collections.Counter()
apart = []
for item in items:
    best = None
    for engine, result in item["engines"].items():
        per[engine][result.get("flag") or "no picture"] += 1
        if result.get("peak"):
            memory[engine].append(result["peak"] / 1048576)
        distance = result.get("difference_to_preview")
        if distance is not None and result.get("flag") == "drawn":
            to_preview[engine].append(distance)
            if best is None or distance < best[0]:
                best = (distance, engine)
    if best:
        closest[best[1]] += 1
    for pair, value in (item.get("engines_disagree") or {}).items():
        apart.append((value, pair, item.get("title") or item.get("key") or "?"))
print("  scenes drawn: %d" % len(items))
for engine, flags in per.items():
    sizes = sorted(memory.get(engine, []))
    middle = ("; host memory median %.0f MB, largest %.0f MB" % (sizes[len(sizes) // 2], sizes[-1])) if sizes else ""
    distances = sorted(to_preview.get(engine, []))
    near = ("; difference to the item's own preview: median %.1f of 255, closest of the engines for %d scenes" % (distances[len(distances) // 2], closest.get(engine, 0))) if distances else ""
    print("  %s: %s%s%s" % (engine, ", ".join("%s %d" % pair for pair in flags.most_common()), middle, near))
apart.sort(reverse=True)
if apart:
    print("  where the engines differ most (mean difference of 255 levels):")
    for value, pair, name in apart[:15]:
        print("    %6.1f  %s  %s" % (value, pair, str(name)[:70]))
print("  (a preview is a picture the author chose, often not a frame of the scene: the difference to it ranks, it does not judge)")
PY
  say "  contact sheets: $(ls "$COMPARE"/sheet-*.jpg 2>/dev/null | wc -l | tr -d ' ') in $COMPARE (open index.html there)"
done
say "report folder: $OUT"

#!/usr/bin/env python3
"""Renders Wallpaper Engine scene items with every built scene engine and puts the pictures side by
side with each item's own preview image.

This is the comparison stand from docs/01-technical-audit.md section 6.3: it does not judge, it
produces the evidence (pictures, exit status, time, peak memory, each engine's own complaints) and
three cheap automatic flags (no picture, blank picture, how much two engines disagree).

Run it isolated and from outside the content folders:

    python3 -I tools/engine-compare.py --assets <assets folder> --out <new folder> \
        [--size 1280x720] [--time 2] [--fps 30] [--engines mirage,lwe,wm] \
        (--items-root <folder of item folders> | <item folder> ...)

Engines: `mirage`, `lwe` and `wm` are the engines' own command-line tools (the audits' way).
`mirage-host` and `wm-host` are the two scene hosts of the application, driven through
scenehost-view: the very programs the agent starts, so their pictures are what the owner will see.
Build them first with tools/stand-build.sh (release builds from the committed state, into
vendor/_build/stand/bin); without those, a host inside build/Driftglass.app or a build in the
package folders is used. To draw with the hosts of a working tree, set DRIFTGLASS_STAND_BIN to a
folder that holds scenehost-view, driftglass-scenehost-mirage and driftglass-scenehost-wm (links
to the debug builds in Packages/*/.build/debug will do).

Which items are scenes is decided by the rule of the formats library (`item_kind` below): every
item the library calls a scene is drawn, whatever its scene file is called and whether or not
its project.json names a type.

Rules it follows (from docs/engines/*.md):
  - mirage's wetool takes its assets root from a home-relative path, so it gets a sandbox home with
    a symbolic link to the assets folder; its caches and preferences then stay in that sandbox too.
  - the linux-wallpaperengine port mounts its working directory as an asset root, so it is started
    in an empty directory, always with --assets-dir, an item path containing '/', and a record mode
    (no window is shown).
  - the WallpaperMachine engine core gets a private TMPDIR and no cache directory.
  - a scene host gets a cache and a storage directory of its own inside the output folder and a
    private TMPDIR; the WallpaperMachine host is started with --every-frame, because a scene in
    which nothing changes otherwise publishes one frame and the wanted frame never comes.
Nothing is written into the item folders or the assets folder.
"""
import argparse
import html
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

from PIL import Image, ImageDraw, ImageStat

ROOT = Path(__file__).resolve().parent.parent
MIRAGE_WETOOL = ROOT / "vendor/_build/mirage/bin/wetool"
LWE_RENDERER = ROOT / "vendor/_build/wallpaperengine-mac-renderer/build/output/wwb-scene-renderer"
WM_PROBE = ROOT / "vendor/_build/WallpaperMachine/probe/wm-probe"


def first_existing(*candidates):
    for candidate in candidates:
        if candidate.exists():
            return candidate
    return candidates[0]


# tools/stand-build.sh builds these from the committed state; they are preferred when present.
# DRIFTGLASS_STAND_BIN names another folder with the same programs (scenehost-view and the two
# hosts): for a working tree that is not committed yet, a folder of links to its debug builds.
STAND = Path(os.environ["DRIFTGLASS_STAND_BIN"]).resolve() if os.environ.get("DRIFTGLASS_STAND_BIN") else ROOT / "vendor/_build/stand/bin"
HOST_VIEWER = first_existing(
    STAND / "scenehost-view",
    ROOT / "Packages/SceneHostKit/.build/release/scenehost-view",
    ROOT / "Packages/SceneHostKit/.build/debug/scenehost-view",
    ROOT / "Packages/SceneHostWM/.build/debug/scenehost-view",
    ROOT / "Packages/SceneHostMirage/.build/debug/scenehost-view")
MIRAGE_HOST = first_existing(
    STAND / "driftglass-scenehost-mirage",
    ROOT / "build/Driftglass.app/Contents/Helpers/driftglass-scenehost-mirage",
    ROOT / "Packages/SceneHostMirage/.build/release/driftglass-scenehost-mirage",
    ROOT / "Packages/SceneHostMirage/.build/debug/driftglass-scenehost-mirage")
WM_HOST = first_existing(
    STAND / "driftglass-scenehost-wm",
    ROOT / "build/Driftglass.app/Contents/Helpers/driftglass-scenehost-wm",
    ROOT / "Packages/SceneHostWM/.build/release/driftglass-scenehost-wm",
    ROOT / "Packages/SceneHostWM/.build/debug/driftglass-scenehost-wm")
CELL = (480, 270)


def as_wallpaper_engine_reads_it(text: str) -> str:
    """JSON as Wallpaper Engine writes it: `//` and `/* */` comments outside strings and a comma
    before a closing bracket are dropped, so that the strict reader takes the rest."""
    out, index, length, in_string = [], 0, len(text), False
    while index < length:
        char = text[index]
        if in_string:
            out.append(char)
            if char == "\\" and index + 1 < length:
                out.append(text[index + 1])
                index += 2
                continue
            if char == '"':
                in_string = False
            index += 1
            continue
        if char == '"':
            in_string = True
        elif char == "/" and text[index + 1:index + 2] == "/":
            while index < length and text[index] not in "\r\n":
                index += 1
            continue
        elif char == "/" and text[index + 1:index + 2] == "*":
            end = text.find("*/", index + 2)
            index = length if end < 0 else end + 2
            out.append(" ")
            continue
        out.append(char)
        index += 1
    return strip_trailing_commas("".join(out))


def strip_trailing_commas(text: str) -> str:
    out, in_string, escaped = [], False, False
    for index, char in enumerate(text):
        if in_string:
            out.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == '"':
            in_string = True
        if char == ",":
            rest = text[index + 1:].lstrip()
            if rest[:1] in ("]", "}"):
                continue
        out.append(char)
    return "".join(out)


def read_project(item: Path) -> dict:
    try:
        text = (item / "project.json").read_text(encoding="utf-8-sig", errors="replace")
    except OSError:
        return {}
    for candidate in (text, None):
        try:
            data = json.loads(as_wallpaper_engine_reads_it(text) if candidate is None else candidate)
            return data if isinstance(data, dict) else {}
        except ValueError:
            continue
    return {}


KIND_WORDS = ("scene", "video", "web", "application", "preset")
KIND_OF_EXTENSION = {"json": "scene", "pkg": "scene", "html": "web", "htm": "web", "exe": "application",
                     **{name: "video" for name in ("mp4", "m4v", "mov", "webm", "mkv", "avi", "wmv", "ogv", "mpg", "mpeg", "flv")}}


def names_dependency(value):
    """Whether a project's `dependency` refers to another Workshop item: text that is not blank,
    or a whole number that is not negative. A negative or fractional number names nothing, as
    Packages/WEKit (Project.identifier) and both scene hosts read the member."""
    if isinstance(value, bool):
        return False
    if isinstance(value, str):
        return bool(value.strip())
    if isinstance(value, int):
        return value >= 0
    if isinstance(value, float):
        return value == value and abs(value) != float("inf") and value >= 0 and value == int(value) and value < 9.0e15
    return False


def item_kind(item: Path, project: dict) -> str:
    """The kind of an item by the rule of the formats library (Packages/WEKit, `Project.Kind`),
    which the library and both scene hosts follow: the declared type when it is a kind word;
    otherwise a preset when the project refers to another item; otherwise what the extension of
    `file` says (`.json` and `.pkg`: a scene). So every item the library calls a scene is drawn,
    whatever its scene file is called and whether or not project.json names a type."""
    declared = project.get("type")
    word = declared.strip().lower() if isinstance(declared, str) else ""
    if word in KIND_WORDS:
        return word
    if names_dependency(project.get("dependency")):
        return "preset"
    file = project.get("file")
    if isinstance(file, str) and file.strip():
        last = file.replace("\\", "/").split("/")[-1]
        if "." in last:
            return KIND_OF_EXTENSION.get(last.rsplit(".", 1)[1].lower(), "unknown")
    return "unknown"


def timed(cmd, cwd, env, timeout):
    """Runs cmd under /usr/bin/time -l. Returns (exit status or None on timeout, seconds, peak bytes, output)."""
    start = time.monotonic()
    try:
        done = subprocess.run(["/usr/bin/time", "-l"] + [str(c) for c in cmd], cwd=str(cwd), env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        status, output = done.returncode, done.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as expired:
        status, output = None, (expired.stdout or b"").decode("utf-8", "replace") + "\n[timed out]"
    seconds = time.monotonic() - start
    peak = None
    for pattern in (r"(\d+)\s+peak memory footprint", r"(\d+)\s+maximum resident set size"):
        found = re.search(pattern, output)
        if found:
            peak = int(found.group(1))
            break
    return status, seconds, peak, output


def run_mirage(item, assets, work, size, seconds, fps, timeout):
    home = work / "mirage-home"
    link_parent = home / "Library/Application Support/Mirage"
    link_parent.mkdir(parents=True, exist_ok=True)
    link = link_parent / "assets"
    if link.is_symlink():
        link.unlink()
    link.symlink_to(assets)
    out = work / "mirage.png"
    env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": str(work)}
    frames = max(1, int(round(seconds * fps)))
    cmd = [MIRAGE_WETOOL, "render", item, out, "--time", str(seconds), "--size", f"{size[0]}x{size[1]}",
           "--frames", str(frames), "--display-res"]
    status, took, peak, output = timed(cmd, work, env, timeout)
    (work / "mirage.log").write_text(output)
    complaints = [line.strip() for line in output.splitlines()
                  if re.search(r"unresolved|error|fail|unsupported|missing|cannot", line, re.I)]
    return {"engine": "mirage", "status": status, "seconds": took, "peak": peak,
            "image": out if out.exists() else None, "complaints": complaints[:12]}


def run_lwe(item, assets, work, size, seconds, fps, timeout):
    empty = work / "lwe-cwd"
    frames_dir = work / "lwe-frames"
    for d in (empty, frames_dir):
        if d.exists():
            shutil.rmtree(d)
        d.mkdir(parents=True)
    env = {"PATH": "/usr/bin:/bin", "HOME": str(work / "lwe-home"), "TMPDIR": str(work)}
    (work / "lwe-home").mkdir(exist_ok=True)
    item_arg = str(item) if "/" in str(item) else "./" + str(item)
    cmd = [LWE_RENDERER, "--window", f"0x0x{size[0]}x{size[1]}", "--scaling", "fill", "--fps", "240",
           "--silent", "--noautomute", "--no-audio-processing", "--disable-mouse",
           "--assets-dir", assets, "--record-dir", frames_dir, "--record-fps", str(fps),
           # The option takes whole seconds only; the last recorded frame is the one that is kept.
           "--record-seconds", str(max(1, int(round(seconds)))), item_arg]
    status, took, peak, output = timed(cmd, empty, env, timeout)
    (work / "lwe.log").write_text(output)
    produced = sorted(frames_dir.glob("frame_*.png"))
    out = None
    if produced:
        out = work / "lwe.png"
        shutil.copyfile(produced[-1], out)
    shutil.rmtree(frames_dir, ignore_errors=True)
    complaints = [line.strip() for line in output.splitlines()
                  if re.search(r"error|fail|unsupported|missing|cannot|exception", line, re.I)]
    return {"engine": "lwe", "status": status, "seconds": took, "peak": peak,
            "image": out, "complaints": complaints[:12]}


def run_wm(item, assets, work, size, seconds, fps, timeout):
    """The WallpaperMachine engine core through the probe a colleague wrote (docs/engines/wallpapermachine.md):
    offscreen into an IOSurface, scaling mode 3 (fill), one frame written as PPM at the wanted time.
    The engine writes video caches into TMPDIR, so it gets a private one; no cache directory is given,
    because writing the Metal pipeline archive leaves a scratch folder in the user cache directory."""
    tmp = work / "wm-tmp"
    home = work / "wm-home"
    storage = work / "wm-storage"
    for d in (tmp, home, storage):
        d.mkdir(exist_ok=True)
    ppm = work / "wm.ppm"
    if ppm.exists():
        ppm.unlink()
    env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "TMPDIR": str(tmp) + "/"}
    cmd = [WM_PROBE, "render", item / "project.json", assets, "--size", f"{size[0]}x{size[1]}",
           "--fps", str(fps), "--seconds", str(seconds + 0.5), "--iosurface", "--scaling", "3",
           "--ppm", f"{seconds}:{ppm}", "--storage", storage]
    status, took, peak, output = timed(cmd, work, env, timeout)
    (work / "wm.log").write_text(output)
    out = None
    if ppm.exists():
        try:
            with Image.open(ppm) as picture:
                out = work / "wm.png"
                picture.convert("RGB").save(out)
        except Exception:
            out = None
        ppm.unlink()
    shutil.rmtree(tmp, ignore_errors=True)
    complaints = [line.strip() for line in output.splitlines()
                  if re.search(r"failure|failed|error|not loaded|missing|unsupported|cannot", line, re.I)
                  and "\"failure_stage\":null" not in line]
    return {"engine": "wm", "status": status, "seconds": took, "peak": peak,
            "image": out, "complaints": complaints[:12]}


def host_runner(engine, host, host_arguments):
    """A scene host of the application through scenehost-view: the frame nearest to the wanted time
    is written as PNG. The viewer's exit status says what happened: 0 ok, 2 the load failed,
    3 timed out, 4 the host ended."""
    def run(item, assets, work, size, seconds, fps, timeout):
        tmp = work / f"{engine}-tmp"
        home = work / f"{engine}-home"
        cache = work / f"{engine}-cache"
        storage = work / f"{engine}-storage"
        for d in (tmp, home, cache, storage):
            d.mkdir(exist_ok=True)
        out = work / f"{engine}.png"
        if out.exists():
            out.unlink()
        env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": str(tmp) + "/"}
        frame = max(1, int(round(seconds * fps)))
        cmd = [HOST_VIEWER, "--host", host, "--item", item, "--assets", assets,
               "--size", f"{size[0]}x{size[1]}", "--fps", str(fps), "--frames", str(frame), "--png", out,
               "--cache", cache, "--storage", storage,
               # The viewer waits for the wanted frame in real time: a later moment needs a longer wait.
               "--timeout", str(int(max(10, min(timeout - 5, max(120, seconds + 60)))))]
        for argument in host_arguments:
            cmd += ["--host-arg", argument]
        status, took, peak, output = timed(cmd, work, env, timeout)
        (work / f"{engine}.log").write_text(output)
        shutil.rmtree(tmp, ignore_errors=True)
        shutil.rmtree(cache, ignore_errors=True)
        # /usr/bin/time measured the viewer, not the host: take the host's own footprint as the
        # viewer printed it from the host's last statistics line (a reading at the end, not a peak).
        said = re.search(r"host statistics: footprint ([0-9.]+) MB", output)
        peak = int(float(said.group(1)) * 1048576) if said else None
        complaints = [line.strip() for line in output.splitlines()
                      if re.search(r"issue|unresolved|not found|error|fail|unsupported|missing|cannot|refused|timed out|ended", line, re.I)]
        return {"engine": engine, "status": status, "seconds": took, "peak": peak,
                "image": out if out.exists() else None, "complaints": complaints[:12]}
    return run


ENGINES = {"mirage": (run_mirage, MIRAGE_WETOOL), "lwe": (run_lwe, LWE_RENDERER), "wm": (run_wm, WM_PROBE),
           "mirage-host": (host_runner("mirage-host", MIRAGE_HOST, []), MIRAGE_HOST),
           "wm-host": (host_runner("wm-host", WM_HOST, ["--every-frame"]), WM_HOST)}


def load_picture(path):
    try:
        with Image.open(path) as image:
            image.seek(0)
            return image.convert("RGB")
    except Exception:
        return None


def blankness(picture):
    """Standard deviation of the luminance, 0..~128. Near zero means one flat colour."""
    small = picture.convert("L").resize((96, 54))
    return ImageStat.Stat(small).stddev[0]


def difference(a, b):
    """Mean absolute difference per channel on a small copy, 0 (same) .. 255."""
    sa = a.resize((96, 54)).convert("RGB").tobytes()
    sb = b.resize((96, 54)).convert("RGB").tobytes()
    return sum(abs(x - y) for x, y in zip(sa, sb)) / len(sa)


def cell(picture, label):
    canvas = Image.new("RGB", (CELL[0], CELL[1] + 18), (24, 24, 24))
    if picture is not None:
        copy = picture.copy()
        copy.thumbnail(CELL)
        canvas.paste(copy, ((CELL[0] - copy.width) // 2, (CELL[1] - copy.height) // 2))
    else:
        ImageDraw.Draw(canvas).text((CELL[0] // 2 - 30, CELL[1] // 2), "no picture", fill=(200, 80, 80))
    ImageDraw.Draw(canvas).text((4, CELL[1] + 3), label[:78], fill=(230, 230, 230))
    return canvas


def megabytes(value):
    return "?" if value is None else f"{value / 1048576:.0f} MB"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--assets", required=True, help="Wallpaper Engine assets folder (contains shaders/)")
    parser.add_argument("--assets-for", action="append", default=[], metavar="ENGINE=FOLDER",
                        help="different assets folder for one engine (synthetic tests)")
    parser.add_argument("--out", required=True)
    parser.add_argument("--items-root")
    parser.add_argument("--size", default="1280x720")
    parser.add_argument("--time", type=float, default=2.0)
    parser.add_argument("--fps", type=int, default=30)
    parser.add_argument("--engines", default="mirage,lwe,wm",
                        help="comma-separated: mirage, lwe, wm, mirage-host, wm-host")
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument("--limit", type=int, default=0, help="stop after this many scene items (0 = all)")
    parser.add_argument("items", nargs="*")
    args = parser.parse_args()

    size = tuple(int(n) for n in args.size.lower().split("x"))
    engines = [name for name in args.engines.split(",") if name]
    for name in engines:
        if name not in ENGINES:
            sys.exit(f"unknown engine: {name}")
        if not ENGINES[name][1].exists():
            sys.exit(f"engine {name} is not built: {ENGINES[name][1]}")
        if name.endswith("-host") and not HOST_VIEWER.exists():
            sys.exit(f"engine {name} needs scenehost-view, which is not built: {HOST_VIEWER}")
    assets = {name: Path(args.assets).resolve() for name in engines}
    for pair in args.assets_for:
        name, _, folder = pair.partition("=")
        assets[name] = Path(folder).resolve()
    for name, folder in assets.items():
        if not (folder / "shaders").is_dir():
            sys.exit(f"assets folder for {name} has no shaders/: {folder}")

    items = [Path(p).resolve() for p in args.items]
    if args.items_root:
        items += sorted(p.resolve() for p in Path(args.items_root).iterdir() if (p / "project.json").is_file())
    if not items:
        sys.exit("no items given")

    out = Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    records, rows, done = [], [], 0
    for item in items:
        project = read_project(item)
        kind = item_kind(item, project)
        key = re.sub(r"[^A-Za-z0-9._-]", "_", item.name)
        record = {"key": key, "path": str(item), "title": str(project.get("title", item.name)), "kind": kind, "engines": {}}
        if kind != "scene":
            record["skipped"] = f"kind {kind}: not a scene"
            records.append(record)
            continue
        if args.limit and done >= args.limit:
            break
        done += 1
        work = out / key
        work.mkdir(exist_ok=True)
        preview = None
        preview_name = project.get("preview")
        if isinstance(preview_name, str) and (item / preview_name).is_file():
            preview = load_picture(item / preview_name)
        if preview is not None:
            preview.save(work / "preview.jpg", quality=88)
        pictures = {}
        for name in engines:
            result = ENGINES[name][0](item, assets[name], work, size, args.time, args.fps, args.timeout)
            picture = load_picture(result["image"]) if result["image"] else None
            pictures[name] = picture
            flag = "no picture"
            if picture is not None:
                spread = blankness(picture)
                flag = "blank" if spread < 1.0 else "drawn"
                result["spread"] = round(spread, 2)
                if preview is not None:
                    result["difference_to_preview"] = round(difference(picture, preview), 1)
            result["flag"] = flag
            result["image"] = str(result["image"].relative_to(out)) if result["image"] else None
            record["engines"][name] = result
            print(f"{key:28.28} {name:7} exit {result['status']!s:5} {result['seconds']:6.1f} s "
                  f"{megabytes(result['peak']):>8}  {flag}", flush=True)
        disagree = {}
        for first in range(len(engines)):
            for second in range(first + 1, len(engines)):
                one, two = pictures.get(engines[first]), pictures.get(engines[second])
                if one is not None and two is not None:
                    disagree[f"{engines[first]}/{engines[second]}"] = round(difference(one, two), 1)
        if disagree:
            record["engines_disagree"] = disagree
        records.append(record)
        cells = [cell(preview, f"{done}. {record['title']}")]
        for name in engines:
            r = record["engines"][name]
            cells.append(cell(pictures[name], f"{name}: {r['flag']}, {r['seconds']:.1f} s, {megabytes(r['peak'])}"))
        row = Image.new("RGB", (CELL[0] * len(cells), CELL[1] + 18))
        for index, picture in enumerate(cells):
            row.paste(picture, (CELL[0] * index, 0))
        rows.append(row)

    sheets = []
    per_sheet = 4
    for start in range(0, len(rows), per_sheet):
        chunk = rows[start:start + per_sheet]
        sheet = Image.new("RGB", (chunk[0].width, sum(r.height for r in chunk)))
        y = 0
        for r in chunk:
            sheet.paste(r, (0, y))
            y += r.height
        name = f"sheet-{start // per_sheet + 1:02d}.jpg"
        sheet.save(out / name, quality=85)
        sheets.append(name)

    (out / "report.json").write_text(json.dumps({"size": size, "time": args.time, "fps": args.fps,
                                                 "engines": engines, "items": records}, indent=1, ensure_ascii=False))
    lines = ["<!doctype html><meta charset='utf-8'><title>Engine comparison</title>",
             "<style>body{font:13px -apple-system;background:#181818;color:#ddd}img{max-width:100%}"
             "td{vertical-align:top;padding:4px 10px 12px 0}code{color:#9cf}</style>",
             f"<h2>Engine comparison, {len(rows)} scenes, frame at {args.time} s, {size[0]}x{size[1]}</h2>"]
    for name in sheets:
        lines.append(f"<p><img src='{name}'></p>")
    lines.append("<table>")
    for record in records:
        notes = []
        if "skipped" in record:
            notes.append(record["skipped"])
        for name, r in record["engines"].items():
            notes.append(f"<b>{name}</b>: {r['flag']}, exit {r['status']}, {r['seconds']:.1f} s, {megabytes(r['peak'])}"
                         + ("<br><code>" + "<br>".join(html.escape(c[:160]) for c in r["complaints"][:4]) + "</code>" if r["complaints"] else ""))
        lines.append(f"<tr><td>{html.escape(record['title'])}<br><code>{html.escape(record['key'])}</code></td><td>{'<br>'.join(notes)}</td></tr>")
    lines.append("</table>")
    (out / "index.html").write_text("\n".join(lines))
    print(f"wrote {out}/index.html, report.json and {len(sheets)} contact sheet(s)")


if __name__ == "__main__":
    main()

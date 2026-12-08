#!/usr/bin/env python3
# Increment 4, second stage: what a fade between two playlist items costs, and what an idle
# playlist timer costs. Run with `python3 -I`.
#
#   python3 -I Packages/WallpaperAgent/Experiments/s5-fade-measure.py <agent build dir> <engine> <host executable> [fades|timer|all]
#
# fades: for each pair (two videos, video and scene, scene and scene, both ways) a playlist of the
#   two with a fade of 1 s; after a warm-up round, `next` is sent and the agent and its child
#   processes are sampled every 0.1 s (phys_footprint through /usr/bin/footprint, CPU through ps)
#   from the request until 2.5 s after its reply: the time until the new wallpaper was ready, the
#   most memory of agent plus hosts at one moment against the figure before, the most hosts at
#   one moment, and the CPU used in that window.
# timer: the agent's CPU time and idle wake-ups (top) over 60 s with one video set on its own,
#   and the same video as the only item of a timer playlist (one hour) and of a daily playlist.
#
# Every run has its own throw-away run-time directory and the test hooks that keep the window
# out of the owner's sight (below the desktop picture) and the wallpaper playing although the
# desktop is covered. Nothing is left behind.
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time

BIN, ENGINE, HOST = sys.argv[1], sys.argv[2], sys.argv[3]
WHAT = sys.argv[4] if len(sys.argv) > 4 else "all"
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
CLIP = os.path.join(REPO, "content/test-clips/drift-2560x1664-30fps-h264.mp4")
CLIP2 = os.path.join(REPO, "content/test-clips/small-vp9.webm")
FIXTURES = os.path.join(REPO, "Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures")
SYNTHETIC = os.path.join(FIXTURES, "dg-synthetic")
HEAVY = os.path.join(FIXTURES, "dg-heavy")


def request(runtime, obj, timeout=120):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect(os.path.join(runtime, "agent.sock"))
    s.sendall((json.dumps(obj) + "\n").encode())
    data = b""
    while not data.endswith(b"\n"):
        chunk = s.recv(1 << 20)
        if not chunk:
            break
        data += chunk
    s.close()
    return json.loads(data)


def children(pid):
    out = subprocess.run(["/usr/bin/pgrep", "-P", str(pid)], capture_output=True, text=True).stdout
    return [int(x) for x in out.split()]


def footprints(pids):
    """phys_footprint in MB of each pid that still exists."""
    if not pids:
        return {}
    args = ["/usr/bin/footprint", "-f", "bytes"]
    for pid in pids:
        args += ["-p", str(pid)]
    out = subprocess.run(args, capture_output=True, text=True).stdout
    result, current = {}, None
    for line in out.splitlines():
        line = line.strip()
        # A process's own block starts with "<name> [<pid>]: 64-bit    Footprint: ..."; the lines
        # "Shared with <name> [<pid>]:" belong to the block before.
        if "]: " in line and "Footprint:" in line and not line.startswith("Shared with"):
            text = line[line.index("[") + 1:line.index("]")]
            current = int(text) if text.isdigit() else None
        if line.startswith("phys_footprint:") and current is not None:
            result[current] = int(line.split()[1]) / 1048576
            current = None
    return result


def cpu_seconds(pids):
    if not pids:
        return {}
    out = subprocess.run(["/bin/ps", "-o", "pid=,time=", "-p", ",".join(map(str, pids))], capture_output=True, text=True).stdout
    result = {}
    for line in out.splitlines():
        pid, text = line.split()
        minutes, seconds = text.split(":")
        result[int(pid)] = int(minutes) * 60 + float(seconds)
    return result


class Agent:
    def __init__(self, extra=None):
        self.runtime = tempfile.mkdtemp(prefix="dgf.", dir=os.environ.get("TMPDIR", "/tmp"))
        os.chmod(self.runtime, 0o700)
        os.mkdir(os.path.join(self.runtime, "assets"))
        env = {k: v for k, v in os.environ.items() if not k.startswith("DRIFTGLASS_")}
        env.update({"DRIFTGLASS_RUNTIME_DIR": self.runtime, "DRIFTGLASS_TEST_HIDDEN_WINDOW": "1",
                    "DRIFTGLASS_TEST_IGNORE_OCCLUSION": "1", "DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP": "1", "DRIFTGLASS_ASSETS": os.path.join(self.runtime, "assets"),
                    "DRIFTGLASS_SCENEHOST_" + ENGINE.upper(): HOST, "DRIFTGLASS_SCENE_ENGINE": ENGINE})
        env.update(extra or {})
        self.out = open(os.path.join(self.runtime, "agent.out"), "w")
        self.process = subprocess.Popen([os.path.join(BIN, "driftglass-agent"), "--no-status-item", "--no-restore"],
                                        env=env, stdout=self.out, stderr=self.out, stdin=subprocess.DEVNULL)
        for _ in range(100):
            if os.path.exists(os.path.join(self.runtime, "agent.sock")):
                break
            time.sleep(0.1)
        time.sleep(0.5)

    def __call__(self, obj, timeout=120):
        return request(self.runtime, obj, timeout)

    def quit(self):
        try:
            self({"request": "quit"}, timeout=10)
        except Exception:
            pass
        try:
            self.process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.process.kill()
        self.out.close()
        shutil.rmtree(self.runtime, ignore_errors=True)


def fade(label, first, second):
    agent = Agent()
    try:
        items = [{"key": "a", "path": first}, {"key": "b", "path": second}]
        reply = agent({"request": "set-playlist", "playlist": {"name": label, "items": items, "transition": "fade", "transitionSeconds": 1}})
        if not reply["ok"]:
            print(f"{label}: set-playlist failed: {reply.get('error')}")
            return
        # A warm-up round (remuxed copies, shader caches), then two measured changes.
        for _ in range(2):
            agent({"request": "next"})
            time.sleep(2.5)
        for direction in ["next", "next"]:
            time.sleep(3)
            pid = agent.process.pid
            before_pids = [pid] + children(pid)
            before = footprints(before_pids)
            cpu_before = cpu_seconds(before_pids)
            peak, most_hosts, samples = sum(before.values()), len(before_pids) - 1, 0
            seen_pids = set(before_pids)
            started = time.monotonic()
            box = {}

            def send():
                box["reply"] = agent({"request": direction})
                box["at"] = time.monotonic()

            import threading
            thread = threading.Thread(target=send)
            thread.start()
            while thread.is_alive() or time.monotonic() < box.get("at", 1e18) + 2.5:
                pids = [pid] + children(pid)
                seen_pids.update(pids)
                most_hosts = max(most_hosts, len(pids) - 1)
                total = sum(footprints(pids).values())
                peak = max(peak, total)
                samples += 1
                time.sleep(0.1)
            thread.join()
            after_pids = [pid] + children(pid)
            after = footprints(after_pids)
            cpu_after = cpu_seconds(list(seen_pids))
            window = time.monotonic() - started
            used = sum(cpu_after.get(p, cpu_before.get(p, 0)) - cpu_before.get(p, 0) for p in seen_pids)
            reply = box["reply"]
            shows = reply["state"]["displays"][0]["wallpaper"]
            print(f"{label} [{direction} to {shows['kind']} {os.path.basename(shows['source'])}]: ready after "
                  f"{box['at'] - started:.2f} s; agent+hosts {sum(before.values()):.0f} MB before, at most {peak:.0f} MB during "
                  f"({peak - sum(before.values()):+.0f} MB), {sum(after.values()):.0f} MB after; at most {most_hosts} child "
                  f"process(es) at once; CPU {used:.2f} s in {window:.1f} s ({used / window * 100:.0f} % of a core); {samples} samples; "
                  f"ok={reply['ok']}")
    finally:
        agent.quit()


def top_sample(pid, seconds):
    """CPU % and idle wake-ups per second of `pid` from top, over `seconds`."""
    out = subprocess.run(["/usr/bin/top", "-l", "2", "-s", str(seconds), "-pid", str(pid), "-stats", "pid,cpu,idlew"],
                         capture_output=True, text=True).stdout
    lines = [line.split() for line in out.splitlines() if line.strip().startswith(str(pid))]
    if not lines:
        return None
    _, cpu, idlew = lines[-1][:3]
    return float(cpu), float(idlew.rstrip("+")) / seconds


def timer_cost():
    cases = [("one video on its own", None),
             ("the same video in a timer playlist (3600 s)", {"mode": "timer", "interval": 3600}),
             ("the same video in a daily playlist", {"mode": "daily", "times": ["03:00"]})]
    for label, playlist in cases:
        agent = Agent()
        try:
            if playlist is None:
                reply = agent({"request": "set", "path": CLIP})
            else:
                reply = agent({"request": "set-playlist", "playlist": dict(name="T", items=[{"key": "v", "path": CLIP}], **playlist)})
            time.sleep(5)
            before = cpu_seconds([agent.process.pid])[agent.process.pid]
            sample = top_sample(agent.process.pid, 60)
            after = cpu_seconds([agent.process.pid])[agent.process.pid]
            print(f"idle timer: {label}: ok={reply['ok']}; agent CPU {(after - before):.2f} s in about 60 s; top: "
                  f"{sample[0] if sample else '?'} % CPU, {sample[1] if sample else '?'} idle wake-ups per second")
        finally:
            agent.quit()


desktop = subprocess.run([os.path.join(BIN, "driftglassctl"), "windows"], capture_output=True, text=True,
                         env={"DRIFTGLASS_RUNTIME_DIR": "/nonexistent", "PATH": "/usr/bin:/bin"}).stdout.count("Finder")
print(f"== Finder desktop windows on screen at start: {desktop} (0: the wallpaper windows are not composited)")
if WHAT in ("fades", "all"):
    fade("two videos", CLIP, CLIP2)
    fade("video and scene", CLIP, SYNTHETIC)
    fade("scene and scene", SYNTHETIC, HEAVY)
if WHAT in ("timer", "all"):
    timer_cost()
left = subprocess.run(["/usr/bin/pgrep", "-lx", "driftglass-agent"], capture_output=True, text=True).stdout
print("no agent process of this script left" if not left else f"(an agent is running: {left.strip()})")

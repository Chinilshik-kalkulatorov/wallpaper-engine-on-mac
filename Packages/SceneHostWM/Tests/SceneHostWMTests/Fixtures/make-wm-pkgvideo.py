#!/usr/bin/env python3
"""Writes the fixture wm-pkgvideo: the scene of dg-video (mirage fixtures) as one scene.pkg in which
the clip is a plain MP4 file instead of a TEX container.

Why: this engine plays a clip that lies inside a package from a copy it writes to the temporary
directory (wallpaper-machine-video-<sha1>.mp4). The host points TMPDIR at a directory of its own
inside the client's cache directory, and the tests check that the copy lands there and nowhere else.

The clip is the 64x64, 2 s, 30 fps H.264 test pattern of dg-video (made with ffmpeg's testsrc2
generator; not Wallpaper Engine content), taken out of its TEX container: the container of that
fixture is an 87-byte header followed by the MP4 file as it is.

Package layout (Wallpaper Engine's PKGV0001, written from the format description in docs/): a
length-prefixed version string, the entry count, then per entry a length-prefixed path, the offset
of its data after the table and its length; all integers 32-bit little-endian.

Usage: python3 -I make-wm-pkgvideo.py   (run in this directory; overwrites wm-pkgvideo/)
"""
import json, os, struct, sys

here = os.path.dirname(os.path.abspath(__file__))
source = os.path.join(here, "..", "..", "..", "..", "SceneHostMirage", "Tests", "SceneHostMirageTests", "Fixtures", "dg-video")
out = os.path.join(here, "wm-pkgvideo")

tex = open(os.path.join(source, "materials", "dg_video.tex"), "rb").read()
start = tex.index(b"ftyp") - 4
clip = tex[start:]
assert struct.unpack(">I", clip[:4])[0] == 32 and clip[4:8] == b"ftyp", "the clip is not where it was"

def text(path):
    return open(os.path.join(source, path), "rb").read()

material = {"passes": [{"shader": "dg_video", "blending": "normal", "cullmode": "nocull", "depthtest": "disabled",
                        "depthwrite": "disabled", "textures": ["dg_clip"]}]}
files = [
    ("materials/dg_clip.mp4", clip),
    ("materials/dg_video.json", json.dumps(material).encode()),
    ("models/dg_video.json", text("models/dg_video.json")),
    ("scene.json", text("scene.json")),
    ("shaders/dg_video.frag", text("shaders/dg_video.frag")),
    ("shaders/dg_video.vert", text("shaders/dg_video.vert")),
]

def field(data):
    return struct.pack("<I", len(data)) + data

table = field(b"PKGV0001") + struct.pack("<I", len(files))
offset = 0
for name, data in files:
    table += field(name.encode()) + struct.pack("<II", offset, len(data))
    offset += len(data)

os.makedirs(out, exist_ok=True)
with open(os.path.join(out, "scene.pkg"), "wb") as package:
    package.write(table + b"".join(data for _, data in files))
with open(os.path.join(out, "project.json"), "w") as project:
    project.write('{\n\t"title": "Driftglass test fixture (written for the tests, not Wallpaper Engine content)",\n'
                  '\t"type": "scene",\n\t"file": "scene.json"\n}\n')
print("wrote", out, "with a clip of", len(clip), "bytes")

# Builds synthetic TEX and PKG files from the documented layouts (independently of the Swift test
# fixtures) and writes randomly damaged copies. Usage: gen.py <out dir> <count per seed file>
import os, random, struct, sys

def stamp(s): return s.encode() + b"\0"
def i32(v): return struct.pack("<i", v)
def u32(v): return struct.pack("<I", v)
def f32(v): return struct.pack("<f", v)

def tex(fmt, w, h, levels, flags=0, body=3, fif=-1, extra=0, frames=None, img=None):
    out = stamp("TEXV0005") + stamp("TEXI0001") + i32(fmt) + u32(flags) + i32(w) + i32(h)
    out += i32(img[0] if img else w) + i32(img[1] if img else h) + u32(0) + stamp("TEXB%04d" % body) + i32(1)
    if body >= 3: out += i32(fif)
    if body >= 4: out += i32(extra)
    out += i32(len(levels))
    for (lw, lh, data, lz4, declared) in levels:
        out += i32(lw) + i32(lh)
        if body >= 2: out += i32(1 if lz4 else 0) + i32(declared)
        out += i32(len(data)) + data
    if frames is not None:
        out += stamp("TEXS0003") + i32(len(frames)) + i32(4) + i32(4)
        for fr in frames:
            out += i32(fr[0]) + f32(fr[1]) + b"".join(f32(v) for v in fr[2:])
    return out

def pkg(files):
    out = i32(8) + b"PKGV0019" + i32(len(files))
    payload = b""
    for name, data in files:
        n = name.encode()
        out += i32(len(n)) + n + u32(len(payload)) + u32(len(data))
        payload += data
    return out + payload

rnd = random.Random(431960)
def noise(n): return bytes(rnd.randrange(256) for _ in range(n))
hand_lz4 = bytes([0x4F]) + b"0123" + bytes([0x04, 0x00, 0x01, 0xC0]) + b"ABCDEFGHIJKL"
seeds = {
    "rgba.tex": tex(0, 8, 8, [(8, 8, noise(256), False, 0), (4, 4, noise(64), False, 0)], img=(6, 5)),
    "dxt1.tex": tex(7, 10, 7, [(10, 7, noise(3 * 2 * 8), False, 0)]),
    "dxt3.tex": tex(6, 9, 9, [(9, 9, noise(3 * 3 * 16), False, 0)]),
    "dxt5.tex": tex(4, 16, 16, [(16, 16, noise(4 * 4 * 16), False, 0), (8, 8, noise(2 * 2 * 16), False, 0)], body=4),
    "bc7.tex": tex(12, 13, 6, [(13, 6, noise(4 * 2 * 16), False, 0)]),
    "rg88.tex": tex(8, 5, 5, [(5, 5, noise(50), False, 0)], body=2),
    "r8lz4.tex": tex(9, 6, 6, [(6, 6, hand_lz4, True, 36)]),
    "sprite.tex": tex(0, 8, 4, [(8, 4, noise(128), False, 0)], flags=4,
                      frames=[(0, 0.1, 0, 0, 4, 0, 0, 4), (0, 0.1, 4, 0, 0, 4, 4, 0), (0, 0.2, 8, 0, -4, 0, 0, 4)]),
    "old.tex": tex(0, 4, 4, [(4, 4, noise(64), False, 0)], body=1),
}
seeds["scene.pkg"] = pkg([
    ("scene.json", b'{"objects": [{"id": 1, "image": "models/a.json"}, {"id": 2, "text": {"script": "x", "value": "y"}}]}'),
    ("models/a.json", b'{"material": "materials/a.json", "puppet": "models/a.mdl"}'),
    ("materials/a.json", b'{"passes": [{"shader": "s", "textures": ["a"]}]}'),
    ("shaders/s.frag", b"uniform float g_AudioSpectrum16Left[16];"),
    ("materials/a.tex", seeds["dxt5.tex"]),
    ("materials/b.tex", seeds["sprite.tex"]),
    ("models/a.mdl", b"MDLV0023\0" + noise(64) + b"MDLS0004\0" + noise(32) + b"MDLA0005\0"),
])

out, count = sys.argv[1], int(sys.argv[2])
os.makedirs(out, exist_ok=True)
for name, data in seeds.items():
    stem, ext = name.rsplit(".", 1)
    with open(os.path.join(out, "%s-clean.%s" % (stem, ext)), "wb") as f: f.write(data)
    for k in range(count):
        b = bytearray(data)
        mode = rnd.randrange(4)
        if mode == 0 and len(b) > 8:      # cut short
            b = b[:rnd.randrange(len(b))]
        else:                             # flip a few bytes, mostly in the tables
            for _ in range(rnd.randrange(1, 6)):
                limit = min(len(b), 140) if rnd.random() < 0.7 else len(b)
                b[rnd.randrange(limit)] = rnd.randrange(256)
        with open(os.path.join(out, "%s-%03d.%s" % (stem, k, ext)), "wb") as f: f.write(bytes(b))
print("wrote", len(os.listdir(out)), "files")

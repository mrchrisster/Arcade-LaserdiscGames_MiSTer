"""Sprite engine of GP World and Astron Belt (rtl/gpworld/gpw_sprites.sv) against Daphne's draw_sprite, with the games' real graphics.

python sim/run_sega_sprites_sim.py --astron IDX0.BIN [--gp IDX0.BIN] [--work DIR]      (index 0 of the launchers, not in the repository)
"""
import argparse, random, subprocess, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
ap = argparse.ArgumentParser(); ap.add_argument("--astron"); ap.add_argument("--gp"); ap.add_argument("--work"); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True)
subprocess.run(["iverilog", "-g2012", "-o", str(tmp / "t.vvp"), str(ROOT / "sim/sega_sprites_tb.sv"), str(ROOT / "rtl/gpworld/gpw_sprites.sv")], check=True)

def rows(g, astron):
    """(bank, first word) of every picture row: the word after an end mark."""
    out = []
    for b in ((1,) if astron else range(3)):
        base = b * 0x8000; s = 1
        for a in range(1, 0x4000 if astron else 0x8000):
            w = g[base + a - 1]
            if (w == 0xFFFF) if astron else (w & 15 == 15): 
                if 4 < a - s < 60: out.append((b, s, a - s))
                s = a
    return out

def model(sp, g, astron):
    W, ofs = (256, 16) if astron else (360, -12); pic = bytearray(W * 240)
    for i in range(32 if astron else 64):
        s = sp[i * (16 if astron else 8):][:8]; top, bot = s[0], s[1]
        if not bot or bot <= top: continue
        src0, skip = s[6] | s[7] << 8, s[4] | s[5] << 8; x0 = (s[2] | (s[3] & 1) << 8) - (3 if astron else 152)
        adj = 0 if astron or i != 1 else (11 if top < 3 else 4); bank = 1 if astron else s[3] >> 1 & 7
        for r in range(bot - top):
            y = top + 1 + r - ofs - adj; src = (src0 + skip * (r + 1)) & 0xFFFF; back = src >> 15; a = src & 0x7FFF; x = x0
            if not 0 <= y < 240: continue
            for n in range(128):
                w = g[bank * 0x8000 + a]; hi, lo = w >> 8, w & 255
                if astron:
                    if w == 0xFFFF: break
                    p = [hi & 0xF0 | lo >> 4, (hi & 15) << 4 | lo & 15]
                    if back: p.reverse()
                    p = [(v, v != 0) for v in p]
                else:
                    p = [w >> 12, w >> 8 & 15, w >> 4 & 15, w & 15]
                    if back: p.reverse()
                    end = p[3] == 15; p = [(s[3] & 0xF0 | v, v not in (0, 15)) for v in p]
                for v, on in p:
                    if on and 0 <= x < W: pic[y * W + x] = v
                    x += 1
                if (not astron and end) or x >= W: break
                a = (a + (-1 if back else 1)) & 0x7FFF
    return bytes(pic)

jobs = []
for name, f in (("astron", o.astron), ("gp", o.gp)):
    if not f: continue
    ast = name == "astron"; d = Path(f).read_bytes()[0x10000:].ljust(0x40000, b"\0"); g = [0] * 0x40000
    for b in range(4):
        for a in range(0x8000): g[b * 0x8000 + a] = d[b * 0x10000 + a] | d[b * 0x10000 + 0x8000 + a] << 8
    R = rows(g, ast); hx = "\n".join("%04x" % v for v in g)
    for t in range(6):
        rnd = random.Random(t); sp = bytearray(2048); n = (32 if ast else 64) if t < 4 else 8; cover = [0] * 256
        for i in range(n):
            b, s, l = rnd.choice(R); h = rnd.randrange(4, 24); back = rnd.random() < .4; top = rnd.randrange(0, 256 - h)
            if max(cover[top:top + h]) > 5: continue                    # what the game can show in one line
            for y in range(top, top + h): cover[y] += 1
            skip = rnd.choice([0, l, 1, 0x10000 - l]); src = (s + (l - 2 if back else 0) | (0x8000 if back else 0)) - skip & 0xFFFF
            x = rnd.randrange(0, 270 if ast else 500)
            sp[i * (16 if ast else 8):i * (16 if ast else 8) + 8] = bytes([top, top + h, x & 255, x >> 8 | (0 if ast else b << 1 | rnd.randrange(16) << 4), skip & 255, skip >> 8, src & 255, src >> 8])
        w = tmp / ("%s%d" % (name, t)); w.mkdir(exist_ok=True); (w / "spr.hex").write_text("\n".join("%02x" % v for v in sp)); (w / "gfx.hex").write_text(hx)
        jobs.append((w, ast, sp, g, subprocess.Popen(["vvp", "../t.vvp", *(["+ASTRON"] if ast else [])], cwd=w, stdout=subprocess.PIPE, text=True)))
bad = 0
for w, ast, sp, g, p in jobs:
    out = p.communicate()[0]; r = (w / "out.bin").read_bytes(); m = model(sp, g, ast); W = 256 if ast else 360
    diff = [i for i in range(len(m)) if i >= len(r) or r[i] != m[i]]; bad |= bool(diff)
    print("%-8s %s: %d sprite pixels, %d wrong %s| %s" % (w.name, "FAIL" if diff else "ok", sum(v != 0 for v in m), len(diff), "first at line %d column %d " % divmod(diff[0], W) if diff else "", next((l for l in out.splitlines() if "END" in l), out[-200:])))
raise SystemExit(bad)

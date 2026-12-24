"""Interstellar's renderer (ModelSim) against a plain Python one: python sim/interstellar_ovl.py GFX.BIN PROM.BIN WORKDIR DUMP.bin...
GFX.BIN = rom9, rom8, rom7; PROM.BIN = red, green, blue; a dump is A800-B7FF, then the disc CPU's port 3 and the main port 4."""
import subprocess, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
gfx, prom, work = Path(sys.argv[1]).read_bytes(), Path(sys.argv[2]).read_bytes(), Path(sys.argv[3]).resolve(); work.mkdir(parents=True, exist_ok=True)
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=work, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-4000:])
if not (work / "lib").exists(): tool("vlib.exe", "lib")
tool("vlog.exe", "-quiet", "-work", "lib", "-sv", *[str(ROOT / f) for f in ("rtl/chip_pool_pkg.sv", "rtl/boards/interstellar/Interstellar.sv", "sim/interstellar_ovl_tb.sv")])
def pen(cell, x, y):
    a, s = cell * 8 + y, 7 - x
    return (gfx[a] >> s & 1) << 2 | (gfx[0x2000 + a] >> s & 1) << 1 | (gfx[0x4000 + a] >> s & 1)
W = (0x0E, 0x1F, 0x43, 0x8F); dac = lambda n: sum(w for i, w in enumerate(W) if n >> i & 1)
w3 = lambda n: sum(w for i, w in enumerate((0x21, 0x47, 0x97)) if n >> i & 1)
def model(d):
    v = [[0] * 256 for _ in range(256)]
    for r in range(32):
        for c in range(32):
            t, a = d[r * 32 + c], d[0x400 + r * 32 + c] & 15
            for y in range(8):
                for x in range(8): v[r * 8 + y][c * 8 + x] = a * 8 + pen(t, x, y)
    for i in range(128):
        sy, code, at, sx = d[0x800 + 4 * i:0x804 + 4 * i]
        if at == 0xFF: continue
        for y in range(16):
            for x in range(16):
                X, Y = (15 - x if at & 64 else x), (15 - y if at & 128 else y); p = pen(code * 4 + (X >> 3) + (Y >> 3) * 2, X & 7, Y & 7)
                if p and sx + x < 256: v[(240 - sy + y) & 255][sx + x] = (at & 31) * 8 + p
    hide, bg = d[0x1000] != 0, d[0x1001]; back = (w3(bg & 7), w3(bg >> 3 & 7), w3((bg >> 6) << 1)); out = []
    for l in range(240):
        for h in range(512):
            c = v[l + 8][(h * 656 - 33280) >> 10] if 51 <= h < 451 else 0
            out.append(tuple(dac(prom[g * 256 + c] & 15) for g in range(3)) if c & 7 else back if hide else (70, 70, 110))
    return out
runs = []
for n in sys.argv[4:]:
    p = work / Path(n).stem; p.mkdir(exist_ok=True); d = Path(n).read_bytes(); (p / "vram.hex").write_text(hx(d)); (p / "gfx.hex").write_text(hx(gfx + prom))
    runs.append((p, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-lib", str(work / "lib"), "-wlf", "x.wlf", "-do", "run -all; quit -f", "interstellar_ovl_tb"], cwd=p, stdout=open(p / "log.txt", "w"), stderr=subprocess.STDOUT)))
bad = 0
for p, d, r in runs:
    r.wait(); t = (p / "out.ppm").read_text().split()[4:]; px = [tuple(map(int, t[i:i + 3])) for i in range(0, len(t), 3)]; m = model(d)
    e = sum(a != b for a, b in zip(px, m)) + abs(len(px) - len(m)); bad += e
    print(p.name, "wrong pixels", e, "|", " ".join(l for l in (p / "log.txt").read_text().splitlines() if "RESULT" in l or "OVERRUN" in l or "Error" in l)[:300])
    if e: k = next(i for i, (a, b) in enumerate(zip(px, m)) if a != b); print("  first: line", k // 512, "column", k % 512, px[k], m[k])
sys.exit(bad != 0)

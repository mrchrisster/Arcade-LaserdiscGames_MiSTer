"""Esh's Aurunmilla's renderer against a separate drawing from the ROMs.
python sim/eshs_aurunmilla_ovl.py --roms DIR --vram FILE.bin [FILE.bin ...] [--work DIR]
DIR holds the tile planes and the colour PROM (found by checksum). FILE.bin: F000-F7FF, then the misc latch (port F5)."""
import argparse, subprocess, sys, tempfile, zlib
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
ap = argparse.ArgumentParser(); ap.add_argument("--roms", required=True); ap.add_argument("--vram", required=True, nargs="+"); ap.add_argument("--work"); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True)
have = {zlib.crc32(f.read_bytes()): f.read_bytes() for f in Path(o.roms).iterdir() if f.is_file() and f.stat().st_size in (512, 4096)}
A, B, C, P = (have[c] for c in (0xa04736d8, 0x9366dde7, 0xa936ef01, 0x1e9f795f)); HOLE = (70, 70, 110)
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(*a):
    r = subprocess.run([str(MS / a[0]), *a[1:]], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-4000:])
tool("vlib.exe", "work"); tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", *[str(ROOT / f) for f in ("rtl/chip_pool_pkg.sv", "rtl/boards/esh/EshsAurunmilla.sv", "sim/eshs_aurunmilla_ovl_tb.sv")])
bit = lambda x, *w: sum(k for i, k in enumerate(w) if x >> i & 1)
def color(a, hide):
    x = P[a]; return HOLE if x & 0x80 and not hide else (bit(x, 0x21, 0x47, 0x97), bit(x >> 3, 0x4A, 0x9F), bit(x >> 5, 0x4A, 0x9F))
runs = []
for i, f in enumerate(o.vram):
    d = tmp / str(i); d.mkdir(exist_ok=True); v = Path(f).read_bytes()[:2049]; (d / "gfx.hex").write_text(hx(A + B + C + P)); (d / "vram.hex").write_text(hx(v))
    runs.append((f, d, v, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-lib", str(tmp / "work"), "-wlf", "x.wlf", "-do", "run -all; quit -f", "eshs_aurunmilla_ovl_tb"], cwd=d, stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
fail = 0
for f, d, v, p in runs:
    p.wait(); msg = [l for l in (d / "log.txt").read_text().splitlines() if "RESULT" in l or "OVERRUN" in l or "** Error" in l][:3]
    m = v[2048]; hide = bool(m & 0xC); a7 = (m >> 3 & 1) << 7; want = []
    for y in range(3, 243):
        for h in range(512):
            x = (h * 41 - 2080) // 64                                         # 0.64 pixel a column, tile 0 at column 50.8
            if 0 <= x < 256:
                n = y // 8 * 32 + x // 8; at = v[1024 + n]; t = ((at & 16) << 4 | v[n]) * 8 + y % 8; s = 7 - x % 8
                q = (A[t] >> s & 1) | (B[t] >> s & 1) << 1 | (C[t] >> s & 1) << 2
                want.append(color((m >> (4 + (at >> 6)) & 1) << 8 | a7 | (at & 15) << 3 | q, hide))
            elif 7 <= h < 497: want.append(color(256 | a7, hide))
            else: want.append((0, 0, 0) if hide else HOLE)
    got = [tuple(map(int, l.split())) for l in (d / "out.ppm").read_text().splitlines()[1:]]
    bad = sum(a != b for a, b in zip(got, want)) + abs(len(got) - len(want)); fail |= bad != 0 or len(msg) != 1
    print(Path(f).name, "misc %02x" % m, "drawn", sum(w != HOLE for w in want), "different", bad, *msg)
sys.exit(fail)

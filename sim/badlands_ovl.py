"""Badlands' renderer against a separate drawing from the ROMs: python sim/badlands_ovl.py --roms DIR --vram FILE.bin [--work DIR]
FILE.bin: 2048 bytes of video RAM (4000-47FF)."""
import argparse, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
ap = argparse.ArgumentParser(); ap.add_argument("--roms", required=True); ap.add_argument("--vram", required=True); ap.add_argument("--work"); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True)
g = (Path(o.roms) / "badlands.c8").read_bytes(); p = (Path(o.roms) / "badlands.c4").read_bytes(); v = Path(o.vram).read_bytes()[:2048]
hx = lambda b: "\n".join("%02x" % x for x in b)
(tmp / "gfx.hex").write_text(hx(g + p)); (tmp / "vram.hex").write_text(hx(v))
for a in (["vlib.exe", "work"], ["vlog.exe", "-quiet", "-sv", "-suppress", "2388"] + [str(ROOT / f) for f in ("rtl/chip_pool_pkg.sv", "rtl/cpu/MC6809/mc6809is.v", "rtl/score_keeper.sv", "rtl/boards/badlands/Badlands.sv", "sim/badlands_ovl_tb.sv")],
          ["vsim.exe", "-c", "-wlf", "x.wlf", "-do", "run -all; quit -f", "badlands_ovl_tb"]):
    r = subprocess.run([str(MS / a[0]), *a[1:]], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-4000:])
print("\n".join(l for l in r.stdout.splitlines() if "RESULT" in l or "OVERRUN" in l or "Error" in l))
bit = lambda x, *w: sum(k for i, k in enumerate(w) if x >> i & 1)
pal = [(bit(x, 0x21, 0x47, 0x97), bit(x >> 3, 0x21, 0x47, 0x97), bit(x >> 6, 0x51, 0xAE)) for x in p]
want = []
for y in range(16, 256):
    for h in range(512):
        x = 21 + h * 3 // 4; b = g[v[y // 8 * 64 + x // 8] * 32 + y % 8 * 4 + x % 8 // 2]; q = b & 15 if x & 1 else b >> 4
        want.append(pal[q] if q else (70, 70, 110))
got = [tuple(map(int, l.split())) for l in (tmp / "out.ppm").read_text().splitlines()[1:]]
bad = sum(a != b for a, b in zip(got, want)); print("pixels", len(got), "drawn", sum(w != (70, 70, 110) for w in want), "different", bad)
sys.exit(bad != 0 or len(got) != len(want))

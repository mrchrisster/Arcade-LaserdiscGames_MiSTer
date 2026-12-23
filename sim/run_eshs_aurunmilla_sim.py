"""Esh's Aurunmilla's real program on rtl/boards/esh, in ModelSim.

python sim/run_eshs_aurunmilla_sim.py --roms DIR [--player z03_1001_vyw-053_v1-0.bin] [--work DIR] [--fields N] [--coin N]
DIR holds the program (is1.h8, is2.f8, or h8_is1.bin, f8_is2.bin; not in the repository). Runs side by side: attract mode
and coin + start + action with the built-in player; the same with the player's real firmware; attract mode from a save file.
Each writes log.txt, vram.bin (2050 bytes a field: video RAM, misc latch, 0) and ram.hex.
"""
import argparse, subprocess, sys, tempfile, zlib
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
FW = "rtl/ldp/ldv1000_fw/"
VHDL = ["T80_Pack", "T80_MCode", "T80_ALU", "T80_Reg", "T80", "T80s"]
STUB = ["rtl/ldp/ldp_pr7820.sv", "rtl/ldp/ldp_pr8210.sv", "rtl/ldp/ldp_ldp1450.sv"]     # not used by this board: empty shells
FWSV = [FW + f for f in ("ldv_i8255.sv", "ldv_z80ctc.sv", "ldv_mech.sv", "ldv_follow.sv", "ldv1000_fw.sv")]
SV = ["rtl/chip_pool_pkg.sv", "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldv1000.sv", "rtl/ldp/ldp_top.sv", "rtl/boards/esh/EshsAurunmilla.sv", "sim/eshs_aurunmilla_tb.sv"]
ap = argparse.ArgumentParser(); ap.add_argument("--roms", required=True); ap.add_argument("--player"); ap.add_argument("--work")
ap.add_argument("--fields", type=int, default=900); ap.add_argument("--coin", type=int, default=150); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True); R = Path(o.roms)
def rom(crc):
    for f in R.iterdir():
        if f.is_file() and f.stat().st_size == 0x2000 and zlib.crc32(f.read_bytes()) == crc: return f.read_bytes()
    sys.exit("ROM %08x is not in %s" % (crc, R))
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
# ModelSim Starter slows down sharply with design size, so the player's firmware gets its own compiled library.
def build(lib, real):
    st = ""
    for f in STUB + ([] if real else [FW + "ldv1000_fw.sv"]):
        t = (ROOT / f).read_text(encoding="utf8"); a = t.index("\nmodule"); st += t[a:t.index("\n);", a) + 3].replace("output reg", "output") + "\nendmodule\n"
    (tmp / (lib + ".sv")).write_text(st); L = ["-work", lib]
    tool("vlib.exe", lib); tool("vcom.exe", "-quiet", *L, "-93", *[str(ROOT / "rtl/cpu/T80" / (v + ".vhd")) for v in VHDL])
    tool("vlog.exe", "-quiet", *L, "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *(["+define+REAL_FW"] if real else []),
         *[str(ROOT / s) for s in SV[:3] + (FWSV if real else []) + SV[3:]], str(tmp / (lib + ".sv")))
build("model", False)
if o.player: build("real", True)
nv = bytearray(1024); nv[0x5F:0x66] = bytes([1, 1, 1, 1, 3, 0, 0]); nv[0x72:0x7E] = b"\0\0\x12\x34\x56\0" + b"TESTER"[:6]; nv[-4:] = b"ESH1"
c = [f"+COIN={o.coin}"]
want = [("attract", []), ("play", c), ("saved", ["+NV"])] + ([("play_fw", c + ["+FW=1"])] if o.player else [])
runs = []
for name, args in want:
    d = tmp / name; d.mkdir(exist_ok=True); (d / "prog.hex").write_text(hx(rom(0x114c912b) + rom(0x0e3b6e62))); (d / "nv.hex").write_text(hx(nv))
    if o.player: (d / "player.hex").write_text(hx(Path(o.player).read_bytes()))
    runs.append((name, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-lib", str(tmp / ("real" if name == "play_fw" else "model")), "-wlf", "x.wlf", "-do", "run -all; quit -f",
                 f"+FIELDS={o.fields}", *args, "eshs_aurunmilla_tb"], cwd=d, stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
for name, d, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / "log.txt").read_text().splitlines()]
    print(name, "|", next((l for l in L if l.startswith("END")), "NO END: " + " / ".join(L[-4:])))
print("logs in", tmp)

"""Road Blaster's or Bega's Battle's real program on rtl/boards/roadblaster, in ModelSim.

python sim/run_road_blaster_sim.py --roms DIR [--work DIR] [--fields N]
DIR holds 00.bin 01.bin 02.bin 03-06.bin 04-07.bin 05-08.bin (not in the repository).
--bega IDX0.BIN: index 0 of Bega's Battle's launcher instead; its 16 s wait after power-on is cut to 1 s.
Two runs at once: attract mode, and coin + start. Dumps the tile planes and palette (vramN / palN.hex).
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
FW = "rtl/ldp/ldv1000_fw/"
# The players this board does not use become empty shells: ModelSim Starter slows down sharply with design size.
STUB = ["rtl/ldp/ldp_ldv1000.sv", "rtl/ldp/ldp_pr7820.sv", "rtl/ldp/ldp_pr8210.sv", FW + "ldv1000_fw.sv"]
SV = ["rtl/chip_pool_pkg.sv", "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldp1450.sv",
      "rtl/ldp/ldp_top.sv", "rtl/cpu/cpu6502.sv", "rtl/score_keeper.sv", "rtl/boards/roadblaster/RoadBlaster.sv"] + \
     ["rtl/sound/jt49/hdl/" + f for f in ("jt49.v", "jt49_bus.v", "jt49_cen.v", "jt49_div.v", "jt49_eg.v", "jt49_exp.v", "jt49_noise.v")] + \
     ["sim/road_blaster_tb.sv"]
ap = argparse.ArgumentParser(); ap.add_argument("--roms"); ap.add_argument("--bega"); ap.add_argument("--work"); ap.add_argument("--fields", type=int, default=600)
ap.add_argument("--coin", type=int, default=240); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True); R = Path(o.roms or ".")
rd = lambda *n: b"".join((R / x).read_bytes() for x in n)
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
st = ""
for f in STUB:
    t = (ROOT / f).read_text(); a = t.index("\nmodule"); st += t[a:t.index("\n);", a) + 3].replace("output reg", "output") + "\nendmodule\n"
(tmp / "stubs.sv").write_text(st)
tool("vlib.exe", "work"); tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *[str(ROOT / s) for s in SV], str(tmp / "stubs.sv"))
runs = []
for name, args in (("attract", []), ("play", [f"+COIN={o.coin}"])):
    d = tmp / name; d.mkdir(exist_ok=True)
    if o.bega:
        b = bytearray(Path(o.bega).read_bytes()); assert b[0x402C:0x402E] == b"\xA0\x0F"; b[0x402D] = 1; args = args + ["+BEGA"]
        (d / "prog.hex").write_text(hx(b[:0x10000])); (d / "gfx.hex").write_text(hx(b[0xE000:0x1C000]))
    else:
        (d / "prog.hex").write_text(hx(rd("01.bin", "00.bin", "02.bin"))); (d / "gfx.hex").write_text(hx(rd("05-08.bin", "04-07.bin", "03-06.bin")))
    runs.append((name, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-lib", str(tmp / "work"), "-wlf", "x.wlf", "-do", "run -all; quit -f",
                 f"+FIELDS={o.fields}", *args, "road_blaster_tb"], cwd=d, stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
for name, d, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / "log.txt").read_text().splitlines()]
    print(name, "|", next((l for l in L if l.startswith("END")), "NO END: " + " / ".join(L[-4:])), "")
print("logs and pictures in", tmp)

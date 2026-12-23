"""Badlands' real program on rtl/boards/badlands, in ModelSim.

python sim/run_badlands_sim.py --roms DIR [--work DIR] [--fields N]
DIR holds badlands.a13 and badlands.a14 (not in the repository). Two runs at once: attract mode, and coin +
start + shooting, with the built-in player (sim/run_ldv_f2_sim.py --seq covers the real one). Dumps the video RAM (vN.hex) and the sound writes.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
FW = "rtl/ldp/ldv1000_fw/"
# ModelSim Starter slows down sharply with design size, so everything this board does not use is an empty shell.
STUB = ["rtl/ldp/ldp_pr7820.sv", "rtl/ldp/ldp_pr8210.sv", "rtl/ldp/ldp_ldp1450.sv", FW + "ldv1000_fw.sv"]
SV = ["rtl/chip_pool_pkg.sv", "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldv1000.sv", "rtl/ldp/ldp_top.sv", "rtl/cpu/MC6809/mc6809is.v"] + \
     ["rtl/sound/jt89/hdl/" + f for f in ("jt89.v", "jt89_mixer.v", "jt89_noise.v", "jt89_tone.v", "jt89_vol.v")] + \
     ["rtl/score_keeper.sv", "rtl/boards/badlands/Badlands.sv", "sim/badlands_tb.sv"]
ap = argparse.ArgumentParser(); ap.add_argument("--roms", required=True);
ap.add_argument("--work"); ap.add_argument("--fields", type=int, default=900); ap.add_argument("--coin", type=int, default=200); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); tmp.mkdir(parents=True, exist_ok=True); R = Path(o.roms)
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
st = ""
for f in STUB:
    t = (ROOT / f).read_text(encoding="utf8"); a = t.index("\nmodule"); st += t[a:t.index("\n);", a) + 3].replace("output reg", "output") + "\nendmodule\n"
(tmp / "stubs.sv").write_text(st)
tool("vlib.exe", "work"); tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *[str(ROOT / s) for s in SV], str(tmp / "stubs.sv"))
runs = []
for name, args in (("attract", []), ("play", [f"+COIN={o.coin}"])):
    d = tmp / name; d.mkdir(exist_ok=True)
    (d / "prog.hex").write_text(hx((R / "badlands.a13").read_bytes() + (R / "badlands.a14").read_bytes()))
    runs.append((name, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-lib", str(tmp / "work"), "-wlf", "x.wlf", "-do", "run -all; quit -f",
                 f"+FIELDS={o.fields}", *args, "badlands_tb"], cwd=d, stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
for name, d, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / "log.txt").read_text().splitlines()]
    print(name, "|", next((l for l in L if l.startswith("END")), "NO END: " + " / ".join(L[-4:])))
print("logs in", tmp)

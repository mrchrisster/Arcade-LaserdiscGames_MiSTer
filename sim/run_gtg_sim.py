"""Goal To Go's start on the Cliff Hanger board with the real program, in ModelSim (sim/gtg_tb.sv), both disc sides at once.

python sim/run_gtg_sim.py --rom PROGRAM.BIN [--work DIR] [--board OTHER_CliffHanger.sv]
PROGRAM.BIN: gtg.rm0 to gtg.rm4 as one file of 40 KB. Not in the repository.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
ap = argparse.ArgumentParser(); ap.add_argument("--rom", required=True); ap.add_argument("--work"); ap.add_argument("--board"); ap.add_argument("--sides", default="12"); o = ap.parse_args()
d = Path(o.work or tempfile.mkdtemp()); d.mkdir(parents=True, exist_ok=True)
rom = Path(o.rom).read_bytes(); assert len(rom) == 0xA000; (d / "prog.hex").write_text("\n".join("%02x" % x for x in rom))
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=d, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
tool("vlib.exe", "work"); tool("vcom.exe", "-quiet", "-93", *[str(ROOT / "rtl/cpu/T80" / (v + ".vhd")) for v in ("T80_Pack", "T80_MCode", "T80_ALU", "T80_Reg", "T80", "T80s")])
tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *[str(ROOT / s) for s in ("rtl/chip_pool_pkg.sv", "rtl/cliff/bin17_to_bcd5.sv", "rtl/cliff/tms9928a_regs.sv",
     "rtl/cliff/tms9928a_render.sv", "rtl/ldp/ldp_pr8210.sv", "rtl/ldp/ldp_transport.sv", o.board or "rtl/cliff/CliffHanger.sv", "sim/gtg_tb.sv")])
runs = [(s, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-l", f"log{s}.txt", f"-gSIDE2={int(s) - 1}", "-do", "run -all; quit -f", "gtg_tb"], cwd=d, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)) for s in o.sides]
fail = 0
for s, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / f"log{s}.txt").read_text().splitlines()]; print("== side", s)
    print("\n".join(l for l in L if l.startswith(("PASS", "FAIL", "** ")) or "disc" in l or "search" in l or "Error" in l)); fail |= not any(l.startswith("PASS") for l in L)
sys.exit(fail)

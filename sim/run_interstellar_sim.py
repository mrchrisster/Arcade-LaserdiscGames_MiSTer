"""Interstellar's real programs on rtl/boards/interstellar, in ModelSim.

python sim/run_interstellar_sim.py IDX0.BIN [--work DIR] [--fields N] [--coin N] [--real N]
An image of 1E000 bytes is Inter Stellar: Zangus, which runs on the same board.
IDX0.BIN is the ROM image the launcher builds (index 0; not in the repository). Side by side: attract mode, coin + start + play
(both fast: 2 clocks per CPU cycle, half speed, the programs' delay loops cut short), and N fields at 80 MHz through the shared memory ports.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
VHDL = ["T80_Pack", "T80_MCode", "T80_ALU", "T80_Reg", "T80", "T80s"]
STUB = ["rtl/ldp/ldp_pr7820.sv", "rtl/ldp/ldp_pr8210.sv", "rtl/ldp/ldp_ldp1450.sv", "rtl/ldp/ldv1000_fw/ldv1000_fw.sv"]     # not used by this board: empty shells
SV = ["rtl/chip_pool_pkg.sv", "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldv1000.sv", "rtl/ldp/ldp_top.sv", "rtl/boards/interstellar/Interstellar.sv", "sim/interstellar_tb.sv"]
ap = argparse.ArgumentParser(); ap.add_argument("image"); ap.add_argument("--work"); ap.add_argument("--fields", type=int, default=260)
ap.add_argument("--coin", type=int, default=150); ap.add_argument("--real", type=int, default=3); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()).resolve(); tmp.mkdir(parents=True, exist_ok=True); im = Path(o.image).read_bytes(); zangus = len(im) == 0x1E000
def short(im):
    if zangus:
        b = bytearray(im)
        for a, n in ((0x0017, 2), (0xC106, 1), (0xC10D, 1)): assert b[a] == 0x21; b[a + 1:a + 3] = bytes((n, 0))
        return bytes(b)
    return short_i(im)
def short_i(im):          # delay loops: LD HL,nnnn (counted down by ADD HL,DE) and the disc CPU's four passes at power-on
    b = bytearray(im)
    for base, at in ((0, (0x01E1, 0x43B6, 0x447A, 0x49DD)), (0xC000, (0x02C4, 0x02D2, 0x02DD, 0x0315, 0x0323, 0x032E, 0x037B, 0x0389, 0x0394, 0x03CF, 0x03DD, 0x03E8, 0x047C, 0x0549, 0x0579, 0x0585))):
        for a in at: assert b[base + a] == 0x21; b[base + a + 1:base + a + 3] = b"\x40\x00"
    assert b[0xC547:0xC549] == b"\x06\x04"; b[0xC548] = 1; return bytes(b)
hx = lambda b: "\n".join("%02x" % x for x in b)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
st = ""
for f in STUB:
    t = (ROOT / f).read_text(encoding="utf8"); a = t.index("\nmodule"); st += t[a:t.index("\n);", a) + 3].replace("output reg", "output") + "\nendmodule\n"
(tmp / "stub.sv").write_text(st)
for lib, d in (("fast", []), ("real", ["+define+REAL"])):
    tool("vlib.exe", lib); tool("vcom.exe", "-quiet", "-work", lib, "-93", *[str(ROOT / "rtl/cpu/T80" / (v + ".vhd")) for v in VHDL])
    tool("vlog.exe", "-quiet", "-work", lib, "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *d, *[str(ROOT / s) for s in SV], str(tmp / "stub.sv"))
runs = []
for name, lib, a in (("attract", "fast", [f"+FIELDS={o.fields}"]), ("play", "fast", [f"+FIELDS={o.fields}", f"+COIN={o.coin}"]), ("ports", "real", [f"+FIELDS={o.real}"])):
    d = tmp / name; d.mkdir(exist_ok=True); (d / "prog.hex").write_text(hx((im if lib == "real" else short(im))[:0xE000])); (d / "gfx.hex").write_text(hx(im[0xE000:]))
    runs.append((name, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-lib", str(tmp / lib), "-wlf", "x.wlf", "-do", "run -all; quit -f", *a, *(["+ZANGUS"] if zangus else []), "interstellar_tb"], cwd=d, stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
for name, d, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / "log.txt").read_text().splitlines()]
    print(name, "|", next((l for l in L if l.startswith("END")), "NO END: " + " / ".join(L[-4:])))
print("logs in", tmp)

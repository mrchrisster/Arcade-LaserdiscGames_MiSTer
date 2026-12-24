"""Score saving: rtl/score_keeper.sv on Road Blaster, Bega's Battle, Badlands, GP World and Cobra Command's boards, and Cliff Hanger's
battery RAM, in ModelSim (all at once).

python sim/run_score_keeper_sim.py --rb DIR --bg IDX0.BIN --bl DIR --gp IDX0.BIN --co IDX0.BIN --cl DIR [--work DIR]
--rb / --bl: the ROM directories of the other two scripts; --cl: cliff_u1.bin to cliff_u5.bin; --bg / --gp / --co: index 0 of the launcher as one file. None is in the repository.
"""
import argparse, random, subprocess, sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
ap = argparse.ArgumentParser(); [ap.add_argument("--" + x) for x in ("rb", "bg", "bl", "gp", "co", "cl", "work")]; o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()); hx = lambda b: "\n".join("%02x" % x for x in b)
M = "rtl/cpu/MCL86/"
B = {"RB": ["rtl/cpu/cpu6502.sv", "rtl/boards/roadblaster/RoadBlaster.sv"], "BG": ["rtl/cpu/cpu6502.sv", "rtl/boards/roadblaster/RoadBlaster.sv"],
     "BL": ["rtl/cpu/MC6809/mc6809is.v", "rtl/boards/badlands/Badlands.sv"],
     "GP": ["rtl/gpworld/gpw_sprites.sv", "rtl/gpworld/GPWorld.sv"],
     "CO": [M + "Core/biu_max.v", M + "Core/eu.v", M + "EU4Kx32.sv", M + "mcl88.sv", "rtl/dlair2/dl2_bus.sv", "rtl/mach3/Mach3.sv"],
     "CL": ["rtl/cliff/bin17_to_bcd5.sv", "rtl/cliff/tms9928a_regs.sv", "rtl/cliff/tms9928a_render.sv", "rtl/cliff/CliffHanger.sv"]}
def image(b):
    if b == "RB":
        r = lambda n: (Path(o.rb) / n).read_bytes(); p = r("01.bin") + r("00.bin") + r("02.bin"); return p, p[0x1784:0x1784 + 50]
    if b == "BG": p = Path(o.bg).read_bytes()[:0x10000]; return p, b"\x50\x39\x01" + p[0x4460:0x4460 + 54]
    if b == "BL":
        p = b"".join((Path(o.bl) / n).read_bytes() for n in ("badlands.a13", "badlands.a14"))
        p = p[:-2] + b"\xe0\x00"          # start after the self test (ten million clocks), where the program also restarts itself
        return p, p[0x29E7:0x29E7 + 128]
    if b == "GP":
        p = Path(o.gp).read_bytes()[:0xC000]; t = bytearray((b"\0\0\0   ") * 99); t[:42] = p[0x17E5:0x17E5 + 42]; return p, bytes(t)
    if b == "CL": return b"".join((Path(o.cl) / ("cliff_u%d.bin" % i)).read_bytes() for i in range(1, 6)), bytes(0x800)
    r = Path(o.co).read_bytes()[:0xA000]; p = bytearray(b"\x90" * 0xA000); d = r[0x5F86:0x5F86 + 50]; p[0x2100:0x2132] = d   # CPU 6000 = 0
    p[0x9FF0:0x9FF5] = bytes.fromhex("ea00800000")
    c = bytes.fromhex("fa31c08ed88ec08ed0bc0018fc be0081 bf4011 b93200 f3a4 c7063a118801 a13a11 a30012 ff060212 ebfa".replace(" ", ""))
    p[0x2000:0x2000 + len(c)] = c; return bytes(p), d
def tool(d, exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=d, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
runs = []
for b, src in B.items():
    if not getattr(o, b.lower()): continue
    d = tmp / b; d.mkdir(parents=True, exist_ok=True); p, defs = image(b); rnd = random.Random(b)
    for n, v in (("prog", p), ("defs", defs), ("file", bytes(rnd.randrange(256) for _ in defs))): (d / (n + ".hex")).write_text(hx(v))
    tool(d, "vlib.exe", "work")
    if b in ("GP", "CL"): tool(d, "vcom.exe", "-quiet", "-93", *[str(ROOT / "rtl/cpu/T80" / (v + ".vhd")) for v in ("T80_Pack", "T80_MCode", "T80_ALU", "T80_Reg", "T80", "T80s")])
    tool(d, "vlog.exe", "-quiet", "-sv", "-suppress", "2388", "+define+" + b, *[str(ROOT / s) for s in ["rtl/chip_pool_pkg.sv", *src, "rtl/score_keeper.sv", "sim/cliff_battery_tb.sv" if b == "CL" else "sim/score_keeper_tb.sv"]])
    g = ["-gMICROCODE_HEX=" + (ROOT / M / "mcl86_microcode.hex").as_posix()] if b == "CO" else []
    runs.append((b, d, subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ps", *g, "-do", "run -all; quit -f", "cliff_battery_tb" if b == "CL" else "score_keeper_tb"], cwd=d,
                 stdout=open(d / "log.txt", "w"), stderr=subprocess.STDOUT)))
fail = 0
for b, d, p in runs:
    p.wait(); L = [l.lstrip("# ") for l in (d / "log.txt").read_text().splitlines()]; print("==", b)
    print("\n".join(l for l in L if l.startswith(("ok", "FAIL", "END", "    ", "** ", "defaults")) or "Error" in l or "not " in l)); fail |= not any(l.startswith("END errors 0") for l in L)
sys.exit(fail)

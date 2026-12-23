"""M.A.C.H. 3 / Us vs Them / Cobra Command sound board (rtl/mach3/mach3_sound.sv) with its original programs, in ModelSim.

python sim/run_mach3_sound_sim.py --rom idx0.bin [--codes 1,2,1f] [--ms 1500] [--n1off] [--work DIR] [--jobs 8]
idx0.bin is the packed ROM image inside a game's .tar (rom/idx0.bin; not in the repository). One WAV per sound code.
"""
import argparse, subprocess, sys, tempfile, wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
SV = ["rtl/chip_pool_pkg.sv", "rtl/cpu/cpu6502.sv", "rtl/sound/sp0250/sp0250.sv", "rtl/sound/sp0250/sp0250_coef_rom.sv", "rtl/mach3/mach3_sound.sv"] + \
     ["rtl/sound/jt49/hdl/" + f for f in ("jt49.v", "jt49_bus.v", "jt49_cen.v", "jt49_div.v", "jt49_eg.v", "jt49_exp.v", "jt49_noise.v")] + ["sim/mach3_sound_tb.sv"]
ap = argparse.ArgumentParser(); ap.add_argument("--rom", required=True); ap.add_argument("--codes", default="1"); ap.add_argument("--ms", type=int, default=1500)
ap.add_argument("--n1off", action="store_true", help="effects CPU halted, as on the Cobra Command conversion"); ap.add_argument("--work"); ap.add_argument("--jobs", type=int, default=8); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()).resolve(); tmp.mkdir(parents=True, exist_ok=True); d = Path(o.rom).read_bytes()
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-5000:] + r.stderr)
tool("vlib.exe", "work"); tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", *[str(ROOT / s) for s in SV])
def run(c):
    w = tmp / ("c%02x" % c); w.mkdir(exist_ok=True); (w / "rom.hex").write_text("\n".join("%02x" % x for x in d[0xA000:0xC000] + d[0x1E000:0x20000]))
    r = subprocess.run([str(MS / "vsim.exe"), "-c", "-lib", str(tmp / "work"), "-wlf", "x.wlf", "-do", "run -all; quit -f", "+MS=%d" % o.ms, "+CODE=%02x" % c, *(["+N1OFF"] if o.n1off else []), "mach3_sound_tb"],
                       cwd=w, capture_output=True, text=True); raw = (w / "out.raw").read_bytes()
    with wave.open(str(tmp / ("code_%02x.wav" % c)), "wb") as f: f.setnchannels(1); f.setsampwidth(2); f.setframerate(32000); f.writeframes(raw)
    return next((l.lstrip("# ") for l in r.stdout.splitlines() if "END code" in l or "X on" in l), "NO END " + r.stdout[-900:])
with ThreadPoolExecutor(o.jobs) as p:
    for l in p.map(run, [int(c, 16) for c in o.codes.split(",")]): print(l, flush=True)
print("WAV files in", tmp)

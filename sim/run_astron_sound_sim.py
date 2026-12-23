"""Astron Belt sound board (rtl/boards/astron/astron_sound.sv) in ModelSim: one WAV per effect.

python sim/run_astron_sound_sim.py [--ref DIR with recordings ab_*.wav of a real board] [--work DIR]
With --ref the pitch and length of alarms and enemy shot are checked against the recordings.
"""
import argparse, subprocess, sys, tempfile, wave, struct
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]; MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
ap = argparse.ArgumentParser(); ap.add_argument("--ref"); ap.add_argument("--work"); o = ap.parse_args()
tmp = Path(o.work or tempfile.mkdtemp()).resolve(); tmp.mkdir(parents=True, exist_ok=True)
def tool(exe, *a):
    r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-4000:] + r.stderr)
tool("vlib.exe", "work"); tool("vlog.exe", "-quiet", "-sv", *[str(ROOT / s) for s in ("rtl/boards/astron/astron_sound.sv", "sim/astron_sound_tb.sv")])
FX = [("alarm1", 0, "40", 120), ("alarm2", 1, "40", 120), ("alarm3", 2, "40", 120), ("alarm4", 3, "40", 120), ("fire", 4, "40", 900), ("enemy", 5, "40", 320), ("ship", 15, "50", 900), ("silent", 0, "00", 100)]
def run(fx):
    n, c, pa, ms = fx; w = tmp / n; w.mkdir(exist_ok=True)
    r = subprocess.run([str(MS / "vsim.exe"), "-c", "-lib", str(tmp / "work"), "-wlf", "x.wlf", "-do", "run -all; quit -f", f"+MS={ms}", f"+CODE={c}", f"+PA={pa}", "astron_sound_tb"], cwd=w, capture_output=True, text=True)
    raw = (w / "out.raw").read_bytes()
    with wave.open(str(tmp / (n + ".wav")), "wb") as f: f.setnchannels(1); f.setsampwidth(2); f.setframerate(50000); f.writeframes(raw)
    return n, "END code" in r.stdout, r.stdout[-600:]
with ThreadPoolExecutor(8) as p: res = list(p.map(run, FX))
bad = [r for r in res if not r[1]]
for r in bad: print("FAIL", r[0], r[2])
def load(p):
    w = wave.open(str(p)); s = struct.unpack("<%dh" % w.getnframes(), w.readframes(w.getnframes())); return s, w.getframerate()
def periods(s, fs, lo, hi):       # average pitch from rising crossings of the local mean
    s = s[int(lo * fs):int(hi * fs)]; W = max(4, int(fs * 0.0021)); c = []; m = sum(s[:W])
    for i in range(W, len(s) - W):
        a = s[i - 1] - m / W; m += s[i] - s[i - W]; b = s[i] - m / W
        if a < 0 <= b: c.append(i)
    return fs * (len(c) - 1) / (c[-1] - c[0]) if len(c) > 2 else 0
def length(s, lim): k = [i for i, v in enumerate(s) if abs(v) > lim]; return (k[-1] - k[0]) if k else 0
s, fs = load(tmp / "silent.wav"); 
if any(s): bad.append("silent"); print("FAIL: sound with PA6 off")
for n, a, b in (("alarm1", 5, 40), ("alarm2", 5, 40), ("alarm3", 5, 40), ("alarm4", 5, 40)):
    s, fs = load(tmp / (n + ".wav")); f = periods(s, fs, .02 + a / 1000, .02 + b / 1000); g = {"alarm1": 528, "alarm2": 1161, "alarm3": 1708, "alarm4": 2471}[n]
    t = f"{n}: {f:.0f} Hz, parts give {g}"; ok = abs(f / g - 1) < .03
    if o.ref: q, qs = load(Path(o.ref) / f"ab_{n}.wav"); h = periods(q, qs, a / 1000, b / 1000); t += f", recording {h:.0f}"; ok &= abs(f / h - 1) < .06
    print("ok  " if ok else "FAIL", t); bad += [] if ok else [n]
s, fs = load(tmp / "enemy.wav"); L = length(s, 2600) / fs * 1000; ok = abs(L - 267) < 8; print("ok  " if ok else "FAIL", f"enemy: {L:.0f} ms, parts give 267"); bad += [] if ok else ["enemy"]
print("PASS" if not bad else "FAIL"); print("WAV files in", tmp); sys.exit(bool(bad))

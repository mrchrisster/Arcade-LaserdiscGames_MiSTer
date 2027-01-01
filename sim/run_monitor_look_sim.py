#!/usr/bin/env python3
"""Monitor look: rtl/video/monitor_look.sv on a film picture, every setting and both rasters, against the formulas.
usage: run_monitor_look_sim.py <work folder> [picture.bin ...]   (yuv 4:4:4, 720x480, 8 bit; 120 lines from the middle are used; a test card when none is given)"""
import os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
import numpy as np
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
W = sys.argv[1]; pics = sys.argv[2:]
if not pics:
    x, y = np.meshgrid(np.arange(720), np.arange(120)); rng = np.random.default_rng(1)
    Y = np.where(y < 30, 16 + x * 219 // 719, np.where(y < 60, (126 + 90 * np.sin(x * x * np.pi * .46 / 720)), np.where(y < 90, rng.integers(0, 256, x.shape), 120)))
    U = np.where(y < 90, 128, 40 + (x // 90) * 25); V = np.where(y < 90, 128, 215 - (x // 60) * 15)
    pics = [f"{W}/card.bin"]; np.stack([Y, U, V]).astype("u1").tofile(pics[0])
else:
    for i, p in enumerate(pics): pics[i] = f"{W}/" + os.path.basename(p); np.fromfile(p, "u1").reshape(3, 480, 720)[:, 180:300].tofile(pics[i])
subprocess.run(["iverilog", "-g2012", "-s", "monitor_look_tb", "-o", f"{W}/look.vvp", "rtl/video/monitor_look.sv", "sim/monitor_look_tb.sv"], check=True)
C = {1: [48, 2, 12, -4, -4, 1, 5, -3, -1], 2: [54, -1, 12, -4, -4, 1, 7, -5, -1]}

def model(img, sel, comp, rep):
    """What the module should give, in floating point; the picture sits in a black raster like the real one."""
    R = np.zeros((3, 131, 858)); R[0] = 16; R[1:] = 128; R[:, :120, :720] = img
    order = [*range(0, 131, 2), *range(1, 131, 2)] if rep else range(131)
    y, u, v = (R[i][order].ravel() for i in range(3))
    if sel not in C: return img.astype(float)
    k = np.array(C[sel][:0:-1] + C[sel]) / 64; n = np.arange(y.size); best = None
    if not comp: return put(np.convolve(y, k, "same"), u, v, order)
    def run(p0):
        p = 2 * np.pi * ((35 * n + p0) % 132) / 132; x = y + .8524 * (u - 128) * np.sin(p) + 1.2021 * (v - 128) * np.cos(p)
        bx = np.convolve(np.ones(4) / 4, np.ones(8) / 8)           # 11 taps, centred
        return put(np.convolve(x, k, "same"), 128 + np.convolve(x * 2 * np.sin(p) / .8524, bx, "same"), 128 + np.convolve(x * 2 * np.cos(p) / 1.2021, bx, "same"), order)
    return run
def put(y, u, v, order):
    o = np.zeros((3, 131, 858)); 
    for i, a in enumerate((y, u, v)): o[i][order] = a.reshape(131, 858)
    return np.clip(o[:, :120, :720], 0, 255)
def one(a):
    p, rep, sel, comp = a; o = f"{W}/{os.path.basename(p)}.{rep}{sel}{comp}.out"
    t = subprocess.run(["vvp", "-N", f"{W}/look.vvp", f"+img={p}", f"+out={o}", f"+rep={rep}", f"+sel={sel}", f"+comp={comp}"], capture_output=True, text=True).stdout
    d = np.fromfile(o, "u1")
    if d.size != 259200: return a, False, f"{d.size} bytes out"
    d = d.reshape(120, 720, 3).transpose(2, 0, 1).astype(float); g = np.zeros_like(d)
    if rep: g[:, 0::2], g[:, 1::2] = d[:, :60], d[:, 60:]
    else: g = d
    g.astype("u1").tofile(o)
    m = model(np.fromfile(p, "u1").reshape(3, 120, 720), sel, comp, rep)
    if callable(m): m = m(PH[rep])
    e = np.abs(g - m)[:, 1:]; lim = 1.01 if sel in C else 0.0
    if comp: lim = 2.5
    return a, "pos PASS" in t and e.max() <= lim, f"largest difference {e.max():.2f}, mean {e.mean():.3f}, {t.split(chr(10))[0]}"
PH = {0: 35 * 3, 1: 35 * 1}      # carrier phase at the first sample: the picture starts 4 clocks after the raster
jobs = [(p, r, s, c) for p in pics for r in (0, 1) for s, c in ((0, 0), (0, 1), (1, 0), (2, 0), (1, 1), (2, 1))]
ok = True
with ThreadPoolExecutor(4) as ex:
    for a, good, txt in ex.map(one, jobs): ok &= good; print("PASS" if good else "FAIL", os.path.basename(a[0]), "rep %d sel %d comp %d" % a[1:], txt)
print("PASS" if ok else "FAIL", "monitor look"); sys.exit(not ok)

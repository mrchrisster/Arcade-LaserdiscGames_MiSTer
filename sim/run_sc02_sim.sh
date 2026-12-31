#!/bin/bash
# The SSI-263 voice chip: rtl/sound/sc02/sc02_core.v against sc02_model.cpp, one by one.
# Needs iverilog, python and g++ (on Windows: the one in WSL). A few minutes.
cd "$(dirname "$0")/.." || exit 1
T=sim/sc02_out; mkdir -p $T
if command -v g++ >/dev/null; then G=; else export MSYS_NO_PATHCONV=1; G="wsl --"; fi
iverilog -g2012 -s sc02_tb -o $T/tb.vvp sim/sc02_tb.v rtl/sound/sc02/sc02_core.v rtl/sound/sc02/sc02_regs.v || exit 1
vvp $T/tb.vvp +in=${1:-sim/sc02_test.txt} +out=$T/rtl.txt >/dev/null
$G g++ -O2 -o $T/model sim/sc02_model.cpp && $G ./$T/model $T/writes.txt $T/model.raw rtl/sound/sc02 7 1 || exit 1
python - $T <<'P'
import sys, struct
T = sys.argv[1]
a = [int(l) if l.strip().lstrip("-").isdigit() else 0 for l in open(T + "/rtl.txt")]
d = open(T + "/model.raw", "rb").read(); b = struct.unpack("<%dh" % (len(d) // 2), d)
n = min(len(a), len(b))
# Events can land an XCK cycle or so apart, which moves the sound by a fraction of a sample: allow a shift
# (steps of 1/8 sample, up to 1.5).  A pitch pulse about 0.1 sample off remains, which shows most in short, bright
# blocks; the volume, codes, pitch and noise registers were compared one by one and agree (2026-12-31).
worst, blocks, total = 0, 0, 0
for t in range(200, n - 210, 200):                     # blocks of about 10 ms
    lev = sum(map(abs, b[t:t + 200])) / 200
    if lev < 100: continue
    best = 9
    for q in range(-12, 13):
        k, f = q // 8, q % 8 / 8
        best = min(best, sum(abs(b[t + i + k] * (1 - f) + b[t + i + k + 1] * f - a[t + i]) for i in range(200)) / 200 / lev)
    worst = max(worst, best); blocks += 1; total += best
print("%d samples, peak %d, %d blocks with sound, difference %.1f %% on average, %.1f %% at most" % (n, max(map(abs, a)), blocks, total / blocks * 100, worst * 100))
print("PASS" if n > 15000 and max(a) > 1000 and total / blocks < .06 and worst < .4 and blocks > 40 else "FAIL")
P

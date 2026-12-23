#!/usr/bin/env python3
"""Super Don Quix-ote's text layer against a pixel-exact expectation.
usage: run_sdq_ovl_sim.py <rom index 0 file: program 16K, characters 8K, colour PROM 32> [work folder]
Every cell of the 32x28 screen is filled (random characters plus the game's own lines), so a wrong row, column or prefetch shows."""
import os, random, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__)); root = os.path.dirname(here)
a = [x for x in sys.argv[1:] if not x.startswith("--")]; rom = open(a[0], "rb").read(); w = a[1] if len(a) > 1 else os.path.join(here, "sdq_ovl"); os.makedirs(w, exist_ok=True)
X0, Y0 = 5, 15
chars, prom = rom[0x4000:0x6000], rom[0x6000:0x6020]
random.seed(1); v = [random.randrange(256) for _ in range(1024)]
for r, c, s in ((1, 5, "HIGH-SCORE"), (3, 1, "1ST"), (3, 15, "2ND"), (26, 3, "LIVES"), (26, 9, "3"), (26, 19, "CREDIT"), (26, 26, "97")):
    for i, ch in enumerate(s): v[r * 32 + c + i] = ord(ch)
for n, d in (("vram", v), ("chr", chars), ("prom", prom)): open(f"{w}/{n}.hex", "w").write("\n".join("%02x" % b for b in d))
open(f"{w}/dpram_dc.v", "w").write("""module dpram_dc #(parameter widthad_a=8, width_a=8, init_file="")(input clock_a, input [widthad_a-1:0] address_a, output reg [width_a-1:0] q_a,
 input [width_a-1:0] data_a, input wren_a, input byteena_a, input clock_b, input [widthad_a-1:0] address_b, input [width_a-1:0] data_b, input wren_b, input byteena_b, output reg [width_a-1:0] q_b);
 reg [width_a-1:0] mem [0:(1<<widthad_a)-1]; always @(posedge clock_a) q_a <= mem[address_a]; endmodule\n""")
src = ["rtl/chip_pool_pkg.sv", "rtl/superdon/sdq_hiscore.sv", "rtl/superdon/SuperDon.sv", "sim/sdq_ovl_tb.sv"]
MS = os.environ.get("MODELSIM", "C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
run = lambda *c: subprocess.run([f"{MS}/{c[0]}", *c[1:]], cwd=w, capture_output=True, text=True, stdin=subprocess.DEVNULL)
if not os.path.isdir(f"{w}/work"): run("vlib", "work")
c = run("vlog", "-sv", "-quiet", "dpram_dc.v", *[os.path.join(root, s) for s in src])
if "Error" in c.stdout: sys.exit(c.stdout[-1500:])
r = run("vsim", "-c", "-voptargs=+acc", "sdq_ovl_tb", "-do", "run -all; quit -f"); print("\n".join(l for l in r.stdout.split("\n") if "RESULT" in l or "Error" in l or "X at" in l)[:800])
def pen(x, y): b = chars[v[y // 8 * 32 + x // 8] * 32 + y % 8 * 4 + x % 8 // 2]; return b & 15 if x & 1 else b >> 4
got = open(f"{w}/out.txt").read().split("\n")[:240]; bad = []
for y in range(240):
    for x in range(512):
        ty, tx = y - Y0, (x - X0) >> 1
        e = "#" if 0 <= ty < 224 and x >= X0 and pen(tx, ty) != 15 else "."
        if got[y][x] != e: bad.append((x, y))
print("pixels compared", 240 * 512, "wrong", len(bad), bad[:6]); print("PASS" if not bad else "FAIL"); sys.exit(bool(bad))

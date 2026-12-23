#!/usr/bin/env python3
"""
Overlay Pixel-Alignment Simulation (SuperDon.sv + Astron.sv through ovl_line_cdc.sv):
Verifies 0 stale-tile pixels at core_hraw % 16 == 0 and 0 wrong-color fringes at
1-pixel color/transparency transitions.
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIM_DIR = os.path.join(ROOT, "sim")
IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"


def main():
    os.chdir(ROOT)
    vvp_out = os.path.join(SIM_DIR, "ovl_align.vvp")
    srcs = [
        os.path.join(ROOT, "rtl", "chip_pool_pkg.sv"),
        os.path.join(ROOT, "rtl", "video", "ovl_line_cdc.sv"),
        os.path.join(ROOT, "rtl", "superdon", "sdq_hiscore.sv"),
        os.path.join(ROOT, "rtl", "superdon", "SuperDon.sv"),
        os.path.join(ROOT, "rtl", "boards", "astron", "Astron.sv"),
        os.path.join(ROOT, "rtl", "boards", "astron", "astron_sound.sv"),
        os.path.join(ROOT, "rtl", "mach3", "mach3_video.sv"),
        os.path.join(SIM_DIR, "ovl_align_tb.sv"),
    ]
    print("[run_ovl_align_sim] Compiling SuperDon + Astron + ovl_line_cdc TB...", flush=True)
    subprocess.run(
        [IVERILOG, "-g2012", "-D__IVERILOG__", "-s", "ovl_align_tb", "-o", vvp_out] + srcs,
        check=True,
    )
    print("[run_ovl_align_sim] Running overlay alignment verification...", flush=True)
    proc = subprocess.Popen([VVP, "-N", vvp_out], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out.append(line)
    rc = proc.wait()
    txt = "".join(out)
    if rc != 0 or "PASS:" not in txt or "FAIL:" in txt:
        sys.exit(1)


if __name__ == "__main__":
    main()

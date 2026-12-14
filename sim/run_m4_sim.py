#!/usr/bin/env python3
"""
Milestone M4 Simulation Runner:
1. Generates a real 44.1 kHz stereo Ogg Vorbis file (440 Hz L / 880 Hz R) via ffmpeg.
2. Builds the full RV32IMC VLDP + Tremor Ogg Vorbis firmware (fw/build_fw.py).
3. Compiles Hazard3 + rv32_subsys + m4_tremor_audio_tb.sv with iverilog.
4. Runs vvp and verifies real-time Tremor decode (< 907 clk_rv cyc/sample @ 40 MHz),
   stereo separation, zero underruns, zero X/Z, and mid-file ov_pcm_seek!
"""
import glob
import math
import os
import struct
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIM_DIR = os.path.join(ROOT, "sim")
IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"
FFMPEG = "ffmpeg"


def generate_test_ogg():
    ogg_path = os.path.join(SIM_DIR, "m4_test.ogg")
    hex_path = os.path.join(SIM_DIR, "m4_test_ogg.hex")

    sr = 44100
    dur = 1.0
    nsamp = int(sr * dur)
    raw = bytearray(nsamp * 4)
    for i in range(nsamp):
        t = i / sr
        l = int(22000 * math.sin(2.0 * math.pi * 440.0 * t))
        r = int(22000 * math.sin(2.0 * math.pi * 880.0 * t))
        struct.pack_into("<hh", raw, i * 4, l, r)

    cmd = [
        FFMPEG, "-y", "-hide_banner", "-loglevel", "error",
        "-f", "s16le", "-ar", str(sr), "-ac", "2", "-i", "pipe:0",
        "-c:a", "libvorbis", "-q:a", "3",
        ogg_path,
    ]
    subprocess.run(cmd, input=bytes(raw), check=True)

    data = open(ogg_path, "rb").read()
    with open(hex_path, "w", encoding="ascii") as f:
        for b in data:
            f.write(f"{b:02x}\n")

    print(f"[run_m4_sim] Generated {ogg_path} ({len(data)} bytes, 44.1 kHz stereo 440/880 Hz)", flush=True)
    return len(data)


def main():
    os.chdir(ROOT)
    ogg_len = generate_test_ogg()

    # Build M4 RV32IMC + Tremor firmware
    subprocess.run([sys.executable, os.path.join(ROOT, "fw", "build_fw.py")], check=True)

    h3_dir = os.path.join(ROOT, "rtl", "rv32", "hazard3")
    h3_srcs = [
        os.path.join(h3_dir, "hazard3_cpu_2port.v"),
        os.path.join(h3_dir, "hazard3_core.v"),
        os.path.join(h3_dir, "hazard3_frontend.v"),
        os.path.join(h3_dir, "hazard3_decode.v"),
        os.path.join(h3_dir, "hazard3_csr.v"),
        os.path.join(h3_dir, "hazard3_instr_decompress.v"),
        os.path.join(h3_dir, "hazard3_irq_ctrl.v"),
        os.path.join(h3_dir, "hazard3_pmp.v"),
        os.path.join(h3_dir, "hazard3_power_ctrl.v"),
        os.path.join(h3_dir, "hazard3_regfile_1w2r.v"),
        os.path.join(h3_dir, "hazard3_triggers.v"),
    ] + sorted(glob.glob(os.path.join(h3_dir, "arith", "*.v")))

    rv32_srcs = [
        os.path.join(ROOT, "rtl", "rv32", "rv32_ddr2_dcache.sv"),
        os.path.join(ROOT, "rtl", "rv32", "rv32_ddr2_icache.sv"),
        os.path.join(ROOT, "rtl", "rv32", "singe_overlay.sv"),
        os.path.join(ROOT, "rtl", "rv32", "rv32_sfx_fifo.sv"),
        os.path.join(ROOT, "rtl", "rv32", "rv32_audio_fifo.sv"),
        os.path.join(ROOT, "rtl", "rv32", "rv32_subsys.sv"),
    ]

    vvp_out = os.path.join(SIM_DIR, "m4_tremor_audio.vvp")
    compile_cmd = [
        IVERILOG, "-g2012",
        "-D__IVERILOG__",
        "-DSIMULATION_ONLY=1",
        "-s", "m4_tremor_audio_tb",
        "-I", h3_dir,
        "-I", os.path.join(h3_dir, "arith"),
        "-o", vvp_out,
        os.path.join(SIM_DIR, "m4_tremor_audio_tb.sv"),
    ] + h3_srcs + rv32_srcs

    print("[run_m4_sim] Compiling M4 Tremor TB with iverilog...", flush=True)
    subprocess.run(compile_cmd, check=True)

    print(f"[run_m4_sim] Running M4 Tremor Ogg Vorbis simulation (OGG_LEN={ogg_len})...", flush=True)
    proc = subprocess.Popen([VVP, "-N", vvp_out, f"+OGG_LEN={ogg_len}"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out_lines = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out_lines.append(line)
    rc = proc.wait()
    full_out = "".join(out_lines)
    if rc != 0 or "PASS: M4" not in full_out or "FAIL:" in full_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

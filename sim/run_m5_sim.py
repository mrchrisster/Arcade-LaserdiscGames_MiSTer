#!/usr/bin/env python3
"""
Milestone M5 Simulation Runner:
1. Packs a real uncompressed POSIX ustar .tar archive containing:
   - dl2.txt (Daphne framefile: 100 seg0.m2v, 200 seg1.m2v)
   - seg0.m2v & seg1.m2v (open-GOP barcode .m2v segments)
2. Compiles & runs m5_tar_framefile_tb.sv against rtl/rv32/fw_rom.hex.
"""
import glob
import io
import os
import subprocess
import sys
import tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIM_DIR = os.path.join(ROOT, "sim")
IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"


def build_test_tar():
    m2v_hex = os.path.join(SIM_DIR, "m2_test_m2v.hex")
    m2v_bytes = bytes(int(line.strip(), 16) for line in open(m2v_hex, "r", encoding="ascii") if line.strip())
    # The TB runs as Dragon's Lair II (game_mod 4), a 29.97 fps disc (Daphne lair2.cpp), and real DL2
    # segments are 29.97 fps. The shared M2 fixture says 23.976, which the firmware would rescale
    # (Daphne ldp-vldp.cpp:556) and land 20% short. Mark these segments 29.97 so M5 checks a
    # same-rate seek: frame_rate_code is the low nibble of sequence-header byte 7.
    seq = m2v_bytes.find(b"\x00\x00\x01\xb3")
    assert seq >= 0, "no sequence header in the M2 fixture"
    m2v_bytes = bytearray(m2v_bytes)
    m2v_bytes[seq + 7] = (m2v_bytes[seq + 7] & 0xF0) | 0x4
    m2v_bytes = bytes(m2v_bytes)

    tar_path = os.path.join(SIM_DIR, "m5_test.tar")
    hex_path = os.path.join(SIM_DIR, "m5_test_tar.hex")

    txt_bytes = b".\n100 seg0.m2v\n200 seg1.m2v\n"

    with tarfile.open(tar_path, "w", format=tarfile.USTAR_FORMAT) as tf:
        for name, payload in [("dl2.txt", txt_bytes), ("seg0.m2v", m2v_bytes), ("seg1.m2v", m2v_bytes)]:
            ti = tarfile.TarInfo(name=name)
            ti.size = len(payload)
            tf.addfile(ti, io.BytesIO(payload))

    tar_bytes = open(tar_path, "rb").read()
    with open(hex_path, "w", encoding="ascii") as f:
        for b in tar_bytes:
            f.write(f"{b:02x}\n")

    print(f"[run_m5_sim] Built POSIX ustar {tar_path} ({len(tar_bytes)} bytes, 3 members)", flush=True)
    return len(tar_bytes)


def main():
    os.chdir(ROOT)
    tar_len = build_test_tar()

    exclude_v = {"mem_codes.v", "fifo_size.v", "osd.v", "probe.v", "timescale.v",
                 "xilinx_fifo.v", "xilinx_fifo_sc.v",
                 "motcomp_dctcodes.v", "regfile_codes.v", "resample_codes.v", "vld_codes.v"}
    mpeg2_srcs = [s for s in sorted(glob.glob(os.path.join(ROOT, "rtl", "mpeg2", "*.v")))
                  if os.path.basename(s) not in exclude_v]
    mpeg2_srcs += [s for s in sorted(glob.glob(os.path.join(ROOT, "rtl", "mpeg2", "*.sv")))
                   if not s.endswith("sys_pll.sv")]
    mpeg2_srcs += [os.path.join(ROOT, "rtl", "video", "m2v_es_streamer.sv")]

    h3_dir = os.path.join(ROOT, "rtl", "rv32", "hazard3")
    mpeg2_srcs += [os.path.join(ROOT, "rtl", "video", "monitor_look.sv")]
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

    vvp_out = os.path.join(SIM_DIR, "m5_tar_framefile.vvp")
    compile_cmd = [
        IVERILOG, "-g2012",
        "-D__IVERILOG__",
        "-DSIMULATION_ONLY=1",
        "-s", "m5_tar_framefile_tb",
        "-I", os.path.join(ROOT, "rtl", "mpeg2", "mem_override"),
        "-I", os.path.join(ROOT, "rtl", "mpeg2"),
        "-I", h3_dir,
        "-I", os.path.join(h3_dir, "arith"),
        "-o", vvp_out,
        os.path.join(SIM_DIR, "m5_tar_framefile_tb.sv"),
    ] + mpeg2_srcs + h3_srcs + rv32_srcs

    print("[run_m5_sim] Compiling M5 POSIX .tar TB with iverilog...", flush=True)
    subprocess.run(compile_cmd, check=True)

    print(f"[run_m5_sim] Running M5 POSIX .tar multi-segment simulation (TAR_LEN={tar_len})...", flush=True)
    proc = subprocess.Popen([VVP, "-N", vvp_out, f"+TAR_LEN={tar_len}"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out_lines = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out_lines.append(line)
    rc = proc.wait()
    full_out = "".join(out_lines)
    if rc != 0 or "PASS: M5" not in full_out or "FAIL:" in full_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

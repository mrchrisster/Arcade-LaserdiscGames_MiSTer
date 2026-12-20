#!/usr/bin/env python3
"""
Milestone M9 Simulation Runner:
Builds two self-contained POSIX ustar .tar fixtures (with rom/idx1.bin, rom/dip.bin,
rom/idx0.bin, rom/idx2.bin, rom/idx5.bin) and runs m9_tar_rom_tb.sv against
rtl/rv32/fw_rom.hex to verify:
  1. Direct OSD load with multi-cycle ext_ioctl_wait stalls & LD-V1000 fw
  2. ROM-less .mra load preserving user OSD DIPs (hps_dip_valid == 1)
  3. Live OSD game switch clearing hps_dip_valid & ldv1000_fw.rom_ok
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


def write_tar_hex(tar_path, hex_path, members):
    with tarfile.open(tar_path, "w", format=tarfile.USTAR_FORMAT) as tf:
        for name, payload in members:
            ti = tarfile.TarInfo(name=name)
            ti.size = len(payload)
            tf.addfile(ti, io.BytesIO(payload))
    data = open(tar_path, "rb").read()
    with open(hex_path, "w", encoding="ascii") as f:
        for b in data:
            f.write(f"{b:02x}\n")
    return len(data)


def main():
    os.chdir(ROOT)
    # Minimal fake .m2v with sequence header + 1 I-frame picture header so tar mount succeeds quickly
    mini_m2v = (
        b"\x00\x00\x01\xb3\x2d\x01\xe0\x24\x00\x00\x01\xb8\x00\x00\x00\x00"
        b"\x00\x00\x01\x00\x00\x08\x00\x00" + b"\x00" * 40
    )

    tar1_len = write_tar_hex(
        os.path.join(SIM_DIR, "m9_tar1.tar"),
        os.path.join(SIM_DIR, "m9_tar1.hex"),
        [
            ("tq.txt", b".\n1 seg0.m2v\n"),
            ("rom/idx1.bin", bytes([0x02, 0x03])),
            ("rom/dip.bin", bytes([0x22, 0xD8])),
            ("rom/idx0.bin", bytes((i ^ 0xA5) & 0xFF for i in range(128))),
            ("rom/idx2.bin", bytes((i + 0x20) & 0xFF for i in range(64))),
            ("rom/idx5.bin", bytes((i + 0x50) & 0xFF for i in range(64))),
            ("seg0.m2v", mini_m2v),
        ],
    )
    tar2_len = write_tar_hex(
        os.path.join(SIM_DIR, "m9_tar2.tar"),
        os.path.join(SIM_DIR, "m9_tar2.hex"),
        [
            ("gpw.txt", b".\n1 seg0.m2v\n"),
            ("rom/idx1.bin", bytes([0x0A, 0x03, 0x04])),
            ("rom/dip.bin", bytes([0xFF, 0xEF])),
            ("rom/idx0.bin", bytes((i ^ 0x5A) & 0xFF for i in range(96))),
            ("seg0.m2v", mini_m2v),
        ],
    )
    print(f"[run_m9_sim] Built TAR1 ({tar1_len} B) and TAR2 ({tar2_len} B)", flush=True)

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

    vvp_out = os.path.join(SIM_DIR, "m9_tar_rom.vvp")
    compile_cmd = [
        IVERILOG, "-g2012",
        "-D__IVERILOG__",
        "-DSIMULATION_ONLY=1",
        "-s", "m9_tar_rom_tb",
        "-I", h3_dir,
        "-I", os.path.join(h3_dir, "arith"),
        "-o", vvp_out,
        os.path.join(SIM_DIR, "m9_tar_rom_tb.sv"),
    ] + h3_srcs + rv32_srcs

    print("[run_m9_sim] Compiling M9 TB with iverilog...", flush=True)
    subprocess.run(compile_cmd, check=True)

    print("[run_m9_sim] Running M9 self-contained .tar ROM injection sim...", flush=True)
    proc = subprocess.Popen(
        [VVP, "-N", vvp_out, f"+TAR1_LEN={tar1_len}", f"+TAR2_LEN={tar2_len}"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    out_lines = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out_lines.append(line)
    rc = proc.wait()
    full_out = "".join(out_lines)
    if rc != 0 or "PASS: M9" not in full_out or "FAIL:" in full_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

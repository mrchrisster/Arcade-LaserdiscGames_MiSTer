#!/usr/bin/env python3
"""
Build RV32IMC firmware (fw/: Daphne VLDP + integer Tremor Ogg Vorbis + libogg)
and generate 64 KB (16384 x 32-bit) hex image at rtl/rv32/fw_rom.hex for both
Icarus Verilog simulation and Quartus 17.0 M10K ROM.
"""
import os
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FW_DIR = os.path.join(ROOT, "fw")
OUT_HEX = os.path.join(ROOT, "rtl", "rv32", "fw_rom.hex")
OUT_ELF = os.path.join(FW_DIR, "fw.elf")
OUT_BIN = os.path.join(FW_DIR, "fw.bin")

TOOLCHAIN = r"C:\code\tools\riscv\bin"
GCC = os.path.join(TOOLCHAIN, "riscv-none-elf-gcc.exe")
OBJCOPY = os.path.join(TOOLCHAIN, "riscv-none-elf-objcopy.exe")
SIZE = os.path.join(TOOLCHAIN, "riscv-none-elf-size.exe")

ROM_WORDS = 16384  # 64 KB
ROM_BYTES = ROM_WORDS * 4


def main():
    srcs = [
        os.path.join(FW_DIR, "crt0.S"),
        os.path.join(FW_DIR, "main.c"),
        os.path.join(FW_DIR, "tar_vldp.c"),
        os.path.join(FW_DIR, "heap.c"),
        os.path.join(FW_DIR, "vorbis_player.c"),
        os.path.join(FW_DIR, "ogg", "bitwise.c"),
        os.path.join(FW_DIR, "ogg", "framing.c"),
        os.path.join(FW_DIR, "tremor", "block.c"),
        os.path.join(FW_DIR, "tremor", "codebook.c"),
        os.path.join(FW_DIR, "tremor", "floor0.c"),
        os.path.join(FW_DIR, "tremor", "floor1.c"),
        os.path.join(FW_DIR, "tremor", "info.c"),
        os.path.join(FW_DIR, "tremor", "mapping0.c"),
        os.path.join(FW_DIR, "tremor", "mdct.c"),
        os.path.join(FW_DIR, "tremor", "registry.c"),
        os.path.join(FW_DIR, "tremor", "res012.c"),
        os.path.join(FW_DIR, "tremor", "sharedbook.c"),
        os.path.join(FW_DIR, "tremor", "synthesis.c"),
        os.path.join(FW_DIR, "tremor", "vorbisfile.c"),
        os.path.join(FW_DIR, "tremor", "window.c"),
    ]
    ld_script = os.path.join(FW_DIR, "link.ld")

    # The audio decode inner loops run at -O2: at -Os the 40 MHz core decodes 44.1 kHz stereo
    # slower than real time on hardware. Everything else stays -Os to fit the 64 KB ROM.
    hot = {os.path.join(FW_DIR, *p.split("/")) for p in (
        "ogg/bitwise.c", "tremor/block.c", "tremor/codebook.c", "tremor/floor0.c", "tremor/floor1.c",
        "tremor/mapping0.c", "tremor/mdct.c", "tremor/res012.c", "tremor/synthesis.c",
        "tremor/window.c",
    )}
    cflags = [
        "-march=rv32imc",
        "-mabi=ilp32",
        "-ffreestanding",
        "-nostdlib",
        "-nostartfiles",
        "-ffunction-sections",
        "-fdata-sections",
        "-DLITTLE_ENDIAN=1",
        "-DBYTE_ORDER=1",
        "-D_LOW_ACCURACY_",
        "-I", FW_DIR,
        "-I", os.path.join(FW_DIR, "tremor"),
        "-I", os.path.join(FW_DIR, "ogg", "include"),
    ]

    print("[build_fw] Compiling RV32IMC VLDP + Tremor Ogg Vorbis firmware...")
    with tempfile.TemporaryDirectory() as objdir:
        objs = []
        for i, src in enumerate(srcs):
            obj = os.path.join(objdir, f"{i:02d}_{os.path.splitext(os.path.basename(src))[0]}.o")
            opt = "-O2" if src in hot else "-Os"
            subprocess.run([GCC] + cflags + [opt, "-c", src, "-o", obj], check=True)
            objs.append(obj)
        subprocess.run([GCC] + cflags + ["-Wl,--gc-sections", "-T", ld_script, "-o", OUT_ELF]
                       + objs + ["-lgcc"], check=True)
    subprocess.run([SIZE, OUT_ELF], check=True)
    subprocess.run([OBJCOPY, "-O", "binary", OUT_ELF, OUT_BIN], check=True)

    with open(OUT_BIN, "rb") as f:
        data = f.read()

    if len(data) > ROM_BYTES:
        print(f"ERROR: firmware binary ({len(data)} bytes) exceeds {ROM_BYTES}-byte ROM!", file=sys.stderr)
        sys.exit(1)

    padded = data + b"\x00" * (ROM_BYTES - len(data))
    os.makedirs(os.path.dirname(OUT_HEX), exist_ok=True)
    with open(OUT_HEX, "w", encoding="ascii") as f:
        for i in range(0, ROM_BYTES, 4):
            word = struct.unpack_from("<I", padded, i)[0]
            f.write(f"{word:08x}\n")

    print(f"[build_fw] Wrote {OUT_HEX} ({len(data)} bytes used / {ROM_BYTES} bytes ROM)")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Link engine.bin for the core: fw/singe/build/libsinge.a (build_engine.py) + this
folder's crt0/HAL, at 0x20480000. Writes releases/scripts/singe_engine.bin.

    python fw/singe/build_engine.py && python fw/singe/rv32/build_bin.py
"""
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
PREFIX = os.environ.get("RISCV_PREFIX", r"C:\code\tools\riscv\bin\riscv-none-elf-")
EXE = ".exe" if os.name == "nt" else ""
GCC, OBJCOPY, SIZE = (PREFIX + t + EXE for t in ("gcc", "objcopy", "size"))
LIB = os.path.join(HERE, "..", "build", "libsinge.a")
ELF = os.path.join(HERE, "..", "build", "engine.elf")
BIN = os.path.join(ROOT, "releases", "scripts", "singe_engine.bin")
FLAGS = ["-march=rv32imc", "-mabi=ilp32", "-Os", "-ffunction-sections", "-fdata-sections", "-Wall"]

def main():
    if not os.path.exists(LIB):
        sys.exit("run fw/singe/build_engine.py first")
    cmd = [GCC] + FLAGS + ["-nostartfiles", "-T", os.path.join(HERE, "link.ld"),
           "-Wl,--gc-sections", "-Wl,-Map," + ELF + ".map",
           os.path.join(HERE, "crt0.S"), os.path.join(HERE, "hal_rv32.c"),
           LIB, "-lm", "-lc", "-lgcc", "-o", ELF]
    subprocess.run(cmd, check=True)
    subprocess.run([OBJCOPY, "-O", "binary", "-j", ".text", "-j", ".data", ELF, BIN], check=True)
    subprocess.run([SIZE, ELF], check=True)
    print("[build_bin] wrote %s (%d bytes)" % (BIN, os.path.getsize(BIN)))

if __name__ == "__main__":
    main()

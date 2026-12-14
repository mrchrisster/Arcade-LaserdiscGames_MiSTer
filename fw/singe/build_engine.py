#!/usr/bin/env python3
"""
Compile the Singe engine (fw/singe/singe_engine.c) and Lua 5.1 for the core's RV32 into
fw/singe/build/libsinge.a. The ROM-side loader, crt, link script and RV32 HAL are linked
against it separately (engine.bin at 0x20480000).

    python fw/singe/build_engine.py [--dry-run]

Toolchain: riscv-none-elf-gcc with newlib (snprintf, strtod/strtof, setjmp, floor/pow/fmod).
Set RISCV_PREFIX to the tool prefix, e.g. RISCV_PREFIX=/opt/riscv/bin/riscv-none-elf-
(default: the Windows path build_fw.py uses).
"""
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
LUA = os.path.join(HERE, "..", "lua-5.1.5", "src")
OUT = os.path.join(HERE, "build")

PREFIX = os.environ.get("RISCV_PREFIX", r"C:\code\tools\riscv\bin\riscv-none-elf-")
EXE = ".exe" if os.name == "nt" else ""
GCC, AR, SIZE = PREFIX + "gcc" + EXE, PREFIX + "ar" + EXE, PREFIX + "size" + EXE

# The engine opens base, table, string and math itself and replaces io/os with stand-ins, so
# the stand-alone interpreter, compiler, linit and the io/os/package/debug libraries are left out.
SKIP = {"lua.c", "luac.c", "print.c", "linit.c", "liolib.c", "loslib.c", "loadlib.c", "ldblib.c"}

CFLAGS = [
    "-march=rv32imc", "-mabi=ilp32",
    "-Os",                                # code runs from DDR through the 8 KB I-cache: small wins
    "-ffunction-sections", "-fdata-sections",
    "-DLUA_FLOAT32",                       # Lua numbers are float (soft-float, no FPU)
    "-I", LUA, "-I", HERE,
    "-Wall", "-Wno-unused-function",
]


def main():
    dry = "--dry-run" in sys.argv
    srcs = [os.path.join(HERE, "singe_engine.c")]
    srcs += sorted(p for p in glob.glob(os.path.join(LUA, "*.c")) if os.path.basename(p) not in SKIP)
    os.makedirs(OUT, exist_ok=True)
    objs = []
    for src in srcs:
        obj = os.path.join(OUT, os.path.splitext(os.path.basename(src))[0] + ".o")
        cmd = [GCC] + CFLAGS + ["-c", src, "-o", obj]
        print(" ".join(cmd) if dry else "[build_engine] " + os.path.basename(src))
        if not dry:
            subprocess.run(cmd, check=True)
        objs.append(obj)
    lib = os.path.join(OUT, "libsinge.a")
    cmd = [AR, "rcs", lib] + objs
    if dry:
        print(" ".join(cmd))
        return
    if os.path.exists(lib):
        os.remove(lib)
    subprocess.run(cmd, check=True)
    subprocess.run([SIZE, "-t", lib], check=True)
    print("[build_engine] wrote " + lib)


if __name__ == "__main__":
    main()

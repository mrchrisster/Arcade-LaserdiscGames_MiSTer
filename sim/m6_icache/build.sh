#!/bin/sh
# Build the M6 test ROM image (m6_rom.hex) from start.S + main.c.
set -e
cd "$(dirname "$0")"
T=/c/code/tools/riscv/bin
$T/riscv-none-elf-gcc.exe -march=rv32imc -mabi=ilp32 -O2 -nostdlib -nostartfiles -ffreestanding -T link.ld start.S main.c -lgcc -o m6.elf
$T/riscv-none-elf-objcopy.exe -O binary -j .text -j .ddr1 -j .ddr2 m6.elf m6.bin
python -c "
import struct
b=open('m6.bin','rb').read(); b+=b'\0'*(-len(b)%4)
w=[struct.unpack_from('<I',b,i)[0] for i in range(0,len(b),4)]+[0]*16384
open('m6_rom.hex','w').write('\n'.join('%08x'%x for x in w[:16384])+'\n')"

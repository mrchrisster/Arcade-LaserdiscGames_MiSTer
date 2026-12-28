#!/bin/bash
# quick look with Icarus and the stand-in player: iv.sh DIR [+args], stops after LIMIT seconds (60)
cd "$(dirname "$0")/../.." || exit 1
R=$PWD; D=${1:?}; shift; mkdir -p $D; F=rtl/boards/firefox; G=rtl/boards/freedomfighter
python tools/fx/image.py roms/firefox/firefox.zip $D/fx.bin >/dev/null
iverilog -g2012 -s fx_boards_tb -o $D/a.vvp sim/fx/fx_boards_tb.sv sim/fx/ldp_mock.sv $F/*.sv $G/ff_ram.sv $G/ff_disc_sync.sv rtl/cpu/cpu6502.sv rtl/cpu/MC6809/mc6809is.v 2>&1 | grep -v sorry
cd $D && python $R/tools/fast.py -t ${LIMIT:-60} vvp a.vvp "$@" > out.txt

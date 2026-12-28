#!/bin/bash
# gfx.sh DIR DUMP...: one frame per dump in parallel, results in DIR/NAME/pix.bin
cd "$(dirname "$0")/../.." || exit 1
R=$PWD; D=${1:?}; shift; mkdir -p $D
python tools/fx/image.py roms/firefox/firefox.zip $D/fx.bin > /dev/null
iverilog -g2012 -s gfx_tb -o $D/gfx.vvp sim/fx/gfx_tb.sv rtl/boards/firefox/fx_{sync,gfx}.sv rtl/boards/freedomfighter/ff_ram.sv 2>&1 | grep -v sorry
for f in "$@"; do n=$(basename $f .bin); mkdir -p $D/$n; cp $D/fx.bin $D/$n/; cp $f $D/$n/dump.bin
  (cd $D/$n; python $R/tools/fast.py -t ${LIMIT:-300} vvp ../gfx.vvp > out.txt; echo $n $(tail -1 out.txt)) & done; wait

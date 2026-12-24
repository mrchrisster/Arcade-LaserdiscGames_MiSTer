#!/usr/bin/env bash
# CRT scale, overlay half: sim/crt_size_ovl_tb.sv, eight parts side by side. usage: run_crt_size_ovl_sim.sh <work folder>
cd "$(dirname "$0")/.."; W=${1:-sim/crt_size_ovl}; mkdir -p "$W"
for p in 0 1 2 3 4 5 6 7; do ( iverilog -g2012 -I rtl/mpeg2 -DPART=$p -s crt_size_ovl_tb -o "$W/t$p.vvp" rtl/mpeg2/syncgen.v rtl/video/ovl_line_cdc.sv sim/crt_size_ovl_tb.sv && vvp -N "$W/t$p.vvp" > "$W/t$p.log" 2>&1 ) & done; wait
cat "$W"/t?.log | grep -v readmem; if [ "$(cat "$W"/t?.log | grep -c "^PASS")" = 8 ]; then echo ALL PASS; else echo FAILED; exit 1; fi

#!/usr/bin/env bash
# CRT H/V offset: sim/crt_offset_tb.sv. usage: run_crt_offset_sim.sh <work folder>
cd "$(dirname "$0")/.."; W=${1:-sim}; mkdir -p "$W"
iverilog -g2012 -I rtl/mpeg2 -s crt_offset_tb -o "$W/crt_offset.vvp" rtl/mpeg2/syncgen.v sim/crt_offset_tb.sv && vvp -N "$W/crt_offset.vvp" | tee "$W/crt_offset.log"; grep -q "^PASS" "$W/crt_offset.log"

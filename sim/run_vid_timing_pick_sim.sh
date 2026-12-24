#!/bin/sh
# Picture timing choice: default, settings saved by older cores, MiSTer.ini (needs iverilog; ModelSim rejects sys/hps_io.sv)
cd "$(dirname "$0")" && W=${WORK:-/tmp/vid_timing_pick.vvp} && export PATH="$PATH:/c/iverilog/bin" &&
iverilog -g2012 -o "$W" -s vid_timing_pick_tb ../rtl/video/vid_timing_pick.sv ../sys/hps_io.sv vid_timing_pick_tb.sv 2>&1 | grep -i error
vvp "$W" | grep -E "ERROR|PASS|FAIL"

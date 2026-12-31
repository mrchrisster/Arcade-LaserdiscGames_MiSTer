#!/bin/sh
# Thayer's Quest "Skip Name Entry": which program bytes change, and when (needs iverilog)
cd "$(dirname "$0")" && W=${WORK:-/tmp/tq_name_skip.vvp} && export PATH="$PATH:/c/iverilog/bin" &&
iverilog -g2012 -o "$W" -s tq_name_skip_tb ../rtl/tq_name_skip.sv tq_name_skip_tb.sv && vvp "$W" | grep -v finish

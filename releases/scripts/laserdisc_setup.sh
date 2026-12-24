#!/bin/bash
# Laserdisc Games setup for the LaserdiscGames MiSTer core: run this from the MiSTer Scripts menu.
# The program itself is laserdisc_setup.py, which must be in the same folder. On a Windows or Mac
# computer run that file directly: python laserdisc_setup.py (see the README).
#
# Settings (or pass the matching option, see --help):
QUICK_BOOT=yes        # yes = Dragon's Lair and Space Ace skip their 30 s start-up wait
DELETE_SOURCE=no      # yes = delete each game folder after its .tar is packed and checked

HERE="$(cd "$(dirname "$0")" && pwd)"
if [ ! -f "$HERE/laserdisc_setup.py" ]; then
    echo "laserdisc_setup.py is missing. Copy it from the core's releases/scripts folder to $HERE"
    exit 1
fi
export LD_QUICK_BOOT="$QUICK_BOOT" LD_DELETE_SOURCE="$DELETE_SOURCE"
exec python3 -u "$HERE/laserdisc_setup.py" "$@"

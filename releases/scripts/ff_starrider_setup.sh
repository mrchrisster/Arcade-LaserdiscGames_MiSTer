#!/bin/bash
# Freedom Fighter and Star Rider setup for the MiSTer: run this from the MiSTer Scripts menu.
# The program itself is ff_starrider_setup.py, which must be in the same folder, with ff_starrider_tools next to it.
# Converting the films needs a computer: run python ff_starrider_setup.py there (see its help). Here on the MiSTer
# it packs films that are already converted (.ffd) and checks what is installed.

HERE="$(cd "$(dirname "$0")" && pwd)"
if [ ! -f "$HERE/ff_starrider_setup.py" ]; then
    echo "ff_starrider_setup.py is missing. Copy it from the core's releases/scripts folder to $HERE"
    exit 1
fi
exec python3 -u "$HERE/ff_starrider_setup.py" "$@"

#!/bin/bash
# LaserdiscCHD_Uninstall.sh — Cleanly uninstalls the LaserDisc CHD daemon, core, and CHD launchers.
# NEVER deletes your .chd video files, MAME ROMs, or the regular MPEG-2 LaserDisc core.
set -eu

CARD="${MISTER_CARD:-/media/fat}"
LINUX_DIR="$CARD/linux"
CORES_DIR="$CARD/_Arcade/cores"
MRA_DIR="$CARD/_Arcade/_Laserdisc Games"
STARTUP="$LINUX_DIR/user-startup.sh"
FEEDER="$LINUX_DIR/chd_feeder"
MARKER_BEGIN="# BEGIN LASERDISC CHD FEEDER"
MARKER_END="# END LASERDISC CHD FEEDER"

echo "=============================================="
echo "  LaserDisc Games CHD Core - Uninstaller"
echo "=============================================="
echo ""

# 1. Stop running chd_feeder daemon
killall chd_feeder 2>/dev/null || true
sleep 1
echo "[LaserdiscCHD] Stopped chd_feeder daemon."

# 2. Remove ONLY our marker block from user-startup.sh
if [ -f "$STARTUP" ]; then
    python3 - "$STARTUP" "$MARKER_BEGIN" "$MARKER_END" <<'PY'
import os, sys
startup, begin, end = sys.argv[1:4]
raw = open(startup, "rb").read().replace(b"\r\n", b"\n").decode("utf-8", "replace")
out = []
skip = False
for line in raw.splitlines(keepends=True):
    s = line.strip()
    if s == begin:
        skip = True
        continue
    if s == end:
        skip = False
        continue
    if not skip:
        out.append(line)
tmp = startup + ".tmp"
with open(tmp, "wb") as f:
    f.write("".join(out).encode("utf-8"))
os.replace(tmp, startup)
os.chmod(startup, 0o755)
PY
    echo "[LaserdiscCHD] Removed auto-start entry from $STARTUP."
fi

# 3. Remove chd_feeder binary, CHD RBF(s), and CHD MRA launchers
rm -f "$FEEDER"
rm -f "$CORES_DIR"/LaserdiscGamesCHD_*.rbf
rm -f "$MRA_DIR"/"CHD "*.mra "$MRA_DIR"/"SD CHD "*.mra
rm -f /tmp/chd_feeder.log /tmp/chd_events.log

sync
echo ""
echo "[LaserdiscCHD] Uninstall complete."
echo "  Your .chd files, MAME ROMs, and MPEG-2 core were NOT touched."
if [ -t 0 ]; then
    read -r -p "Press Enter to return to MiSTer..." || true
fi
exit 0

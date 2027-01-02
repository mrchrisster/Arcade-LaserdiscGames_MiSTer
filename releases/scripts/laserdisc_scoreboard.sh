#!/bin/bash
# Passes the score digits of Dragon's Lair and Space Ace on to a USB scoreboard
# adapter made for Hypseus Singe.  Core menu: Video > External Scoreboard > On.
#
#   laserdisc_scoreboard.sh          start it (again: stop it)
#   laserdisc_scoreboard.sh ttyUSB0  the same with a certain port
#
# A board on SNAC does not need this script.  docs/external_scoreboard.md
PIDFILE=/tmp/laserdisc_scoreboard.pid
if [ -f "$PIDFILE" ] && kill "$(cat "$PIDFILE")" 2>/dev/null; then
    rm -f "$PIDFILE"; echo "Scoreboard stopped."; exit 0
fi
PORT=${1#/dev/}
[ -n "$PORT" ] || PORT=$(ls /dev | grep -m1 '^ttyACM')
[ -n "$PORT" ] || PORT=$(ls /dev | grep -m1 '^ttyUSB')
if [ -z "$PORT" ] || [ ! -e "/dev/$PORT" ]; then echo "No USB scoreboard adapter found."; exit 1; fi
stty -F /dev/ttyS1 19200 raw -echo -crtscts || exit 1
stty -F "/dev/$PORT" 19200 raw -echo -crtscts || exit 1
python3 - "/dev/$PORT" <<'PY' >/dev/null 2>&1 &
import sys
src = open('/dev/ttyS1', 'rb', buffering=0)
dst = open(sys.argv[1], 'wb', buffering=0)
buf = b''
while True:
    buf += src.read(64) or b''
    while len(buf) >= 3:
        # A message is unit 0/1, digit 0-15, value.  Out of step: drop one byte.
        if buf[0] > 1 or buf[1] > 15 or (buf[0] == 0 and buf[2] < 0x20):
            buf = buf[1:]
            continue
        dst.write(buf[:3])
        buf = buf[3:]
PY
echo $! > "$PIDFILE"
echo "Scoreboard running on $PORT."

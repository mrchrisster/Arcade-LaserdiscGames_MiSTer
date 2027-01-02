#!/usr/bin/env bash
# build_mister_ld.sh — Build MiSTer_LD (Main_MiSTer_LD + native ldchd CHD feeder thread)
#
# Combines upstream Main_MiSTer (via tallendorf/Main_MiSTer_LD, which includes
# Star Rider / Fire Fox support) with support/ldchd/ for Arcade-LaserdiscGames CHD.
# Requires arm-none-linux-gnueabihf GCC 10.2.1 (e.g. /opt/arm-10.2/bin in PATH).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_REPO="${MAIN_MISTER_SRC:-$HERE/.build/Main_MiSTer_LD}"
BUILD_COPY="$HERE/.build/src"
OUT_BIN="$HERE/MiSTer_LD"

export PATH="/opt/arm-10.2/bin:$PATH"
command -v arm-none-linux-gnueabihf-gcc >/dev/null || {
    echo "ERROR: arm-none-linux-gnueabihf-gcc not found in PATH or /opt/arm-10.2/bin" >&2
    exit 1
}

mkdir -p "$HERE/.build"
if [ ! -d "$SRC_REPO/.git" ] && [ ! -f "$SRC_REPO/Makefile" ]; then
    echo "-- cloning Main_MiSTer_LD into $SRC_REPO"
    git clone --depth 5 https://github.com/tallendorf/Main_MiSTer_LD.git "$SRC_REPO"
fi

rm -rf "$BUILD_COPY"
cp -a "$SRC_REPO" "$BUILD_COPY"
rm -rf "$BUILD_COPY/.git" "$BUILD_COPY/bin"

echo "-- overlaying support/ldchd"
mkdir -p "$BUILD_COPY/support/ldchd"
cp "$HERE/support/ldchd/ldchd.h" "$HERE/support/ldchd/ldchd.cpp" "$BUILD_COPY/support/ldchd/"

echo "-- patching support.h and user_io.cpp"
python3 - "$BUILD_COPY" <<'PY'
import os, sys

root = sys.argv[1]

sh = os.path.join(root, "support.h")
s = open(sh, "r").read()
if "support/ldchd/ldchd.h" not in s:
    anchor = '#include "support/starrider/starrider.h"'
    assert anchor in s, "support.h anchor missing"
    s = s.replace(anchor, anchor + '\n\n// Arcade-LaserdiscGames CHD support\n#include "support/ldchd/ldchd.h"', 1)
    open(sh, "w", newline="\n").write(s)

ui = os.path.join(root, "user_io.cpp")
u = open(ui, "r").read()
if "is_ldchd();" not in u:
    a1 = "\tis_starrider();"
    assert a1 in u, "user_io.cpp init anchor missing"
    u = u.replace(a1, a1 + "\n\tis_ldchd();", 1)
if "ldchd_mount_hook(" not in u:
    a2 = "\t\t\t\tif (ret) ret = starrider_mount_hook(index, name, &sd_image[index], &writable);"
    assert a2 in u, "user_io.cpp mount hook anchor missing"
    u = u.replace(a2, a2 + "\n\t\t\t\tif (ret) ret = ldchd_mount_hook(index, name, &sd_image[index], &writable);", 1)
if "ldchd_poll();" not in u:
    a3 = "\t\tcheck_status_change();"
    assert a3 in u, "user_io.cpp poll anchor missing"
    u = u.replace(a3, a3 + "\n\t\tldchd_poll();", 1)
open(ui, "w", newline="\n").write(u)
PY

echo "-- compiling MiSTer_LD with $(arm-none-linux-gnueabihf-gcc --version | head -n 1)"
make -C "$BUILD_COPY" -j"$(nproc)"

cp "$BUILD_COPY/bin/MiSTer" "$OUT_BIN"
chmod 755 "$OUT_BIN"
echo "-- built $OUT_BIN ($(stat -c%s "$OUT_BIN") bytes)"
file "$OUT_BIN"
arm-none-linux-gnueabihf-readelf -V "$OUT_BIN" | grep -oE 'GLIBC_[0-9]+\.[0-9]+' | sort -uV | tail -n 5

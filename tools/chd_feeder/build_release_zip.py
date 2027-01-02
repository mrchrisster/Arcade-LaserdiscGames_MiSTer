#!/usr/bin/env python3
"""
Package a self-contained MiSTer release zip for Arcade-LaserdiscGames CHD Core.

Extract straight to /media/fat (MiSTer SD root):
  _Arcade/cores/LaserdiscGamesCHD_<YYYYMMDD>.rbf
  _Arcade/_Laserdisc Games/CHD <Game>.mra  (all 21 CHD launchers)
  MiSTer_LD                                (custom Main with native CHD feeder + Smart Load Disc)
  Scripts/install_mister_ld.sh             (sets main=MiSTer_LD in MiSTer.ini; cleans legacy daemon)
  Scripts/uninstall_mister_ld.sh           (clean revert to stock MiSTer, preserves CHDs/ROMs)
  Scripts/LaserdiscCHD_Diagnostics.sh      (live FPGA status, timing log & CHD discovery check)
  LASERDISC_CHD_INSTALL.txt                (plain 3-step install instructions)
"""
import argparse
import datetime
import glob
import os
import subprocess
import sys
import zipfile

INSTALL_TXT = """===================================================================
  Arcade-LaserdiscGames CHD Core for MiSTer FPGA — Quick Install
===================================================================

Plays MAME LaserDisc CHD v5 ('avhu') files directly on MiSTer:
lossless 480i/576i fields, embedded FLAC audio, and real hidden-line
VBI picture codes (AVLD) with the real Pioneer LD-V1000 firmware.

Uses native custom Main (MiSTer_LD) — no background daemon and no
user-startup.sh hooks when playing other cores.

THREE STEPS:

1. Extract this zip to the root of your MiSTer SD card (/media/fat).
   (Does NOT overwrite stock /media/fat/MiSTer or the MPEG-2 core.)

2. Put your LaserDisc .chd file(s) in ONE of these folders (searched
   in priority order — first match wins):
   - Fast NVMe / local priority:  /media/fat/games/LaserdiscLocal/
   - USB drive:                   /media/usb0/games/LaserdiscGames/
   - CHD share / folder:          /media/fat/games/LaserdiscCHD/
   - Standard folder:             /media/fat/games/LaserdiscGames/

   Put your MAME ROM zips (e.g. dlair.zip, dle21.zip, ldv1000.zip) in
   /media/fat/games/mame/ (or /media/fat/_Arcade/mame/).
   No Daphne .txt frame files are needed for CHD mode.

3. On MiSTer, open Scripts -> install_mister_ld.sh and run it once.
   - Configures main=MiSTer_LD in /media/fat/MiSTer.ini for
     [LaserdiscGames], [LaserdiscCHD], [starridr], [firefox], [firefoxa].
   - Automatically removes any legacy chd_feeder block from user-startup.sh.

Now launch any 'CHD ...' game from Arcade -> _Laserdisc Games!
You can also switch discs (or jump directly to another CHD game)
from the core OSD via 'Load Disc (.chd)'.

Troubleshooting / Uninstall:
- Run Scripts -> LaserdiscCHD_Diagnostics.sh to inspect live FPGA status,
  missed fields, SMB read timings (/tmp/ldchd.log), and discovered CHDs.
- Run Scripts -> uninstall_mister_ld.sh to revert MiSTer.ini and remove
  MiSTer_LD cleanly (never deletes your .chd files or ROMs).
"""


def add_lf_file(zf: zipfile.ZipFile, src: str, arcname: str, executable: bool = False) -> None:
    data = open(src, "rb").read().replace(b"\r\n", b"\n")
    zi = zipfile.ZipInfo(arcname)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = (0o755 if executable else 0o644) << 16
    zf.writestr(zi, data)


def add_bin_file(zf: zipfile.ZipFile, src: str, arcname: str, executable: bool = False) -> None:
    zi = zipfile.ZipInfo(arcname)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = (0o755 if executable else 0o644) << 16
    with open(src, "rb") as f:
        zf.writestr(zi, f.read())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--date", default=datetime.date.today().strftime("%Y%m%d"))
    ap.add_argument("--rbf", default="output_files/Arcade-LaserdiscGames-CHD.rbf")
    ap.add_argument("--main", default="tools/mister_main/MiSTer_LD")
    ap.add_argument("--out", default=None)
    args = ap.parse_args()

    out_zip = args.out or f"output_files/LaserdiscGamesCHD_{args.date}.zip"

    for p in (args.rbf, args.main):
        if not os.path.isfile(p):
            print(f"ERROR: missing required file: {p}", file=sys.stderr)
            return 1

    # Regenerate all CHD MRAs cleanly
    mra_tmp = "build_chd_mras"
    subprocess.run(
        [sys.executable, "tools/chd_feeder/make_chd_mras.py", "--releases", "releases", "--out", mra_tmp],
        check=True,
    )

    os.makedirs(os.path.dirname(out_zip) or ".", exist_ok=True)
    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        add_bin_file(zf, args.rbf, f"_Arcade/cores/LaserdiscGamesCHD_{args.date}.rbf")
        add_bin_file(zf, args.main, "MiSTer_LD", executable=True)
        add_lf_file(zf, "tools/mister_main/install_mister_ld.sh", "Scripts/install_mister_ld.sh", executable=True)
        add_lf_file(zf, "tools/mister_main/uninstall_mister_ld.sh", "Scripts/uninstall_mister_ld.sh", executable=True)
        add_lf_file(zf, "tools/chd_feeder/LaserdiscCHD_Diagnostics.sh", "Scripts/LaserdiscCHD_Diagnostics.sh", executable=True)
        for mra in sorted(glob.glob(os.path.join(mra_tmp, "*.mra"))):
            add_lf_file(zf, mra, f"_Arcade/_Laserdisc Games/{os.path.basename(mra)}")
        zi = zipfile.ZipInfo("LASERDISC_CHD_INSTALL.txt")
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.external_attr = 0o644 << 16
        zf.writestr(zi, INSTALL_TXT.encode("utf-8"))

    sz_mb = os.path.getsize(out_zip) / (1024.0 * 1024.0)
    print(f"Built {out_zip} ({sz_mb:.2f} MiB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

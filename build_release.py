#!/usr/bin/env python3
"""
Release build & packaging script for Arcade-LaserdiscGames_MiSTer (native .m2v + .ogg + .tar).

Usage:
  python build_release.py                # Full clean build: FW -> Quartus 17.0 -> Gate -> Package
  python build_release.py --package-only # Verify existing output_files/.rbf and package release zip
"""
import argparse
import datetime
import os
import shutil
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.abspath(__file__))
QUARTUS_SH = r"C:\intelFPGA_lite\17.0\quartus\bin64\quartus_sh.exe"
QUARTUS_CPF = r"C:\intelFPGA_lite\17.0\quartus\bin64\quartus_cpf.exe"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--package-only", action="store_true",
                    help="Skip firmware/Quartus compile and package existing verified output_files/.sof/.rbf")
    args = ap.parse_args()

    os.chdir(ROOT)
    stamp = datetime.date.today().strftime("%Y%m%d")

    if not args.package_only:
        print("[release] 1/3 Building RV32IMC firmware (VLDP + Tremor + POSIX .tar)...", flush=True)
        subprocess.run([sys.executable, os.path.join(ROOT, "fw", "build_fw.py")], check=True)

        print("[release] 2/3 Running full Quartus 17.0 compile...", flush=True)
        subprocess.run([QUARTUS_SH, "--flow", "compile", "Arcade-LaserdiscGames.qpf"], check=True)

        print("[release] 3/3 Checking two-corner TimeQuest Fmax gate & compressing .rbf...", flush=True)
        subprocess.run([sys.executable, os.path.join(ROOT, "sim", "check_quartus_gate.py")], check=True)

    sof_path = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.sof")
    rbf_path = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.rbf")
    if not os.path.exists(rbf_path):
        if os.path.exists(sof_path):
            subprocess.run([QUARTUS_CPF, "-c", "-o", "bitstream_compression=on", sof_path, rbf_path], check=True)
        else:
            print(f"ERROR: Neither {rbf_path} nor {sof_path} found!", file=sys.stderr)
            sys.exit(1)

    rel_dir = os.path.join(ROOT, "releases")
    os.makedirs(rel_dir, exist_ok=True)

    rbf_rel = os.path.join(rel_dir, f"Arcade-LaserdiscGames_{stamp}.rbf")
    shutil.copy2(rbf_path, rbf_rel)

    zip_path = os.path.join(rel_dir, f"Arcade-LaserdiscGames_m2v_ogg_{stamp}.zip")
    bundle_files = [
        (rbf_rel, f"Arcade-LaserdiscGames_{stamp}.rbf"),
        (os.path.join(ROOT, "README.MD"), "README.MD"),
        (os.path.join(ROOT, "rtl", "LICENSE-MPEG2"), "licenses/LICENSE-MPEG2"),
        (os.path.join(ROOT, "rtl", "rv32", "hazard3", "LICENSE"), "licenses/LICENSE-Hazard3"),
        (os.path.join(ROOT, "fw", "tremor", "COPYING"), "licenses/COPYING-Tremor"),
        (os.path.join(ROOT, "fw", "ogg", "COPYING"), "licenses/COPYING-libogg"),
    ]

    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for src, arc in bundle_files:
            if os.path.exists(src):
                zf.write(src, arc)
            else:
                print(f"WARNING: Missing optional bundle file: {src}", file=sys.stderr)

    print(f"[release] Packaged {rbf_rel} ({os.path.getsize(rbf_rel):,} bytes)")
    print(f"[release] Packaged {zip_path} ({os.path.getsize(zip_path):,} bytes)")


if __name__ == "__main__":
    main()

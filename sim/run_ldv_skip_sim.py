"""Check firmware player multi-jumps with Icarus Verilog, without ROMs.

Run python sim/run_ldv_skip_sim.py from the project. The full sweep uses
a reduced clock. Use --full to repeat the sweep at 80 MHz. Two alignments reproducing observed SDQ short skips
also run with the native 80 MHz counter settings.
"""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "rtl/ldp/ldv1000_fw/ldv_mech.sv",
    "rtl/ldp/ldv1000_fw/ldv_follow.sv",
    "sim/ldv_skip_tb.sv",
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true", help="Run all phases at 80 MHz")
    opts = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        fw = Path("rtl/ldp/ldv1000_fw")
        pins = Path(tmp) / "tracking.vvp"
        print("LD-V1000 tracking feedback through the Z80 bus", flush=True)
        subprocess.run(
            ["iverilog", "-g2012", "-Irtl/ldp", "-s", "ldv_tracking_tb",
             "-o", str(pins), "rtl/chip_pool_pkg.sv", fw / "ldv_i8255.sv",
             fw / "ldv_z80ctc.sv", fw / "ldv_mech.sv", fw / "ldv_follow.sv",
             fw / "ldv1000_fw.sv", "sim/ldv_tracking_tb.sv"],
            cwd=ROOT, check=True,
        )
        subprocess.run(["vvp", "-N", str(pins)], cwd=ROOT, check=True)
        still = Path(tmp) / "still.vvp"
        print("LD-V1000 still frame across seek hold", flush=True)
        subprocess.run(
            ["iverilog", "-g2012", "-Irtl/ldp", "-s", "ldv_still_tb",
             "-o", str(still), "rtl/chip_pool_pkg.sv",
             "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldv1000.sv",
             "rtl/ldp/ldp_pr7820.sv", "rtl/ldp/ldp_pr8210.sv",
             "rtl/ldp/ldp_ldp1450.sv", fw / "ldv_i8255.sv",
             fw / "ldv_z80ctc.sv", fw / "ldv_mech.sv", fw / "ldv_follow.sv",
             fw / "ldv1000_fw.sv", "rtl/ldp/ldp_top.sv", "sim/ldv_still_tb.sv"],
            cwd=ROOT, check=True,
        )
        subprocess.run(["vvp", "-N", str(still)], cwd=ROOT, check=True)
        for mhz, args in [(1, []), (80, [] if opts.full else ["+trace_only"])]:
            image = Path(tmp) / f"ldv_skip_{mhz}.vvp"
            print(f"LD-V1000 jump timing at {mhz} MHz", flush=True)
            subprocess.run(
                ["iverilog", "-g2012", "-Irtl/ldp", "-s", "ldv_skip_tb",
                 f"-Pldv_skip_tb.MHZ={mhz}", "-o", str(image), *SOURCES],
                cwd=ROOT, check=True,
            )
            subprocess.run(["vvp", "-N", str(image), *args], cwd=ROOT, check=True)


if __name__ == "__main__":
    main()

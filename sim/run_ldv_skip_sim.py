"""Check firmware player multi-jumps with Icarus Verilog, without ROMs.

Run python sim/run_ldv_skip_sim.py from the project. The full sweep uses
a reduced clock. Two alignments reproducing observed SDQ short skips
also run with the native 80 MHz counter settings.
"""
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
    with tempfile.TemporaryDirectory() as tmp:
        for mhz, args in [(1, []), (80, ["+trace_only"])]:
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

"""F2 handshake: a host working like Astron Belt against the LD-V1000's real firmware, in ModelSim.

python sim/run_ldv_f2_sim.py --player z03_1001_vyw-053_v1-0.bin [--work DIR] [--ms N]

ModelSim is needed for the VHDL T80. The ROM is not in the repository. Two runs at once: without the F2
answer (must hang at F2) and with it (must finish the search).
"""
import argparse, subprocess, sys, tempfile, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MS = Path("C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
FW = "rtl/ldp/ldv1000_fw/"
VHDL = ["T80_Pack", "T80_MCode", "T80_ALU", "T80_Reg", "T80", "T80s"]
SV = ["rtl/chip_pool_pkg.sv", "rtl/ldp/ldp_transport.sv", "rtl/ldp/ldp_ldv1000.sv", "rtl/ldp/ldp_pr7820.sv",
      "rtl/ldp/ldp_pr8210.sv", "rtl/ldp/ldp_ldp1450.sv", FW + "ldv_i8255.sv", FW + "ldv_z80ctc.sv",
      FW + "ldv_mech.sv", FW + "ldv_follow.sv", FW + "ldv1000_fw.sv", "rtl/ldp/ldp_top.sv", "sim/ldv_f2_tb.sv"]
WANT = {"0": "HANG AT F2", "1": "PASS"}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--player", required=True)
    ap.add_argument("--ms", type=int, default=9000)
    ap.add_argument("--work", help="keep the logs in this folder")
    o = ap.parse_args()
    rom = Path(o.player).read_bytes()
    if zlib.crc32(rom) != 0x31ec4687:
        sys.exit("the player ROM is not VYW-053 (CRC32 31ec4687)")
    tmp = Path(o.work or tempfile.mkdtemp())
    tmp.mkdir(parents=True, exist_ok=True)
    (tmp / "player.hex").write_text("\n".join("%02x" % x for x in rom))

    def tool(exe, *a):
        r = subprocess.run([str(MS / exe), *a], cwd=tmp, capture_output=True, text=True)
        if r.returncode:
            sys.exit(r.stdout[-6000:] + r.stderr)
    tool("vlib.exe", "work")
    tool("vcom.exe", "-quiet", "-93", *[str(ROOT / "rtl/cpu/T80" / (v + ".vhd")) for v in VHDL])
    tool("vlog.exe", "-quiet", "-sv", "-suppress", "2388", "+incdir+" + str(ROOT / "rtl/ldp"), *[str(ROOT / s) for s in SV])
    runs = {}
    for ack in WANT:
        with open(tmp / f"ack{ack}.log", "w") as log:
            runs[ack] = subprocess.Popen(
                [str(MS / "vsim.exe"), "-c", "-t", "1ns", "-wlf", f"ack{ack}.wlf", "-do", "run -all; quit -f",
                 f"+ACK={ack}", f"+MS={o.ms}", "+PLAYER=player.hex", "ldv_f2_tb"],
                cwd=tmp, stdout=log, stderr=subprocess.STDOUT)
    ok = True
    for ack, p in runs.items():
        p.wait()
        lines = [l.lstrip("# ") for l in (tmp / f"ack{ack}.log").read_text().splitlines()]
        good = WANT[ack] in lines
        ok &= good
        print(f"F2 answer {'on ' if ack == '1' else 'off'}: {'as expected' if good else 'UNEXPECTED'}")
        print("\n".join("    " + l for l in lines if l.startswith(("RESULT", "PASS", "FAIL", "HANG", "** Error", "** Fatal"))))
    print("logs in", tmp)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()

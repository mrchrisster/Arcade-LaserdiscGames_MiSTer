"""F2 handshake: a host working like Astron Belt against the LD-V1000's real firmware, in ModelSim.

python sim/run_ldv_f2_sim.py --player z03_1001_vyw-053_v1-0.bin [--work DIR] [--ms N]

ModelSim is needed for the VHDL T80. The ROM is not in the repository. Two runs at once: without the F2
answer (must hang at F2) and with it (must finish the search).
With --seq: one run of Badlands' own byte sequence instead (F2 mode, reverse skip, single steps).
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
    ap.add_argument("--seq", action="store_true")
    ap.add_argument("--spin", type=int, help="run Thayer's Quest's start with this disc spin-up time in ms, and with none")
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
    if o.spin:                                      # Thayer's Quest's start: F9, FD, FD again, F7 (shortened)
        t = "1fc f9 f9 ff ff ff ff fd fd" + " ff" * 60 + " fd fd ff 1e4 ff ff ff fb fb ff ff"
        t += " bf ff ff 0f ff ff 6f ff ff 9f ff ff 6f ff ff f7 ff ff ff 1d0 ff ff"      # search 696
        (tmp / "seq.hex").write_text(t.replace(" ", "\n"))
        P = {n: subprocess.Popen([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-wlf", f"s{n}.wlf", "-do", "run -all; quit -f", "+MS=25000",
             f"+SPIN={n}", "+PLAYER=player.hex", "+SEQ=seq.hex", "ldv_f2_tb"], cwd=tmp, stdout=open(tmp / f"spin{n}.log", "w"), stderr=subprocess.STDOUT)
             for n in (0, o.spin)}
        for n, p in P.items():
            p.wait(); print(f"---- spin-up {n} ms")
            print("\n".join(l[2:] for l in (tmp / f"spin{n}.log").read_text().splitlines() if " ms " in l or "SEQ" in l))
        return
    if o.seq:
        t = "1fc f9 f9 f9 ff cd cd ff 1fc fd fd fd 1e4 fb fb 1e5" + " ff" * 6
        t += " f2 f2 ff fd fd ff ff ff f2 f2 ff fd fd ff ff ff cd ff ff bf ff 3f ff fc ff 3f ff f4 ff"      # mode, audio off
        t += " ff bf ff 0f ff fc ff 0f ff f4 ff fb ff bf ff 3f 3f 0f af 0f f7 ff ff ff 1d0 fd ff 1e4" + " ff" * 60    # audio on, 151
        t += " fb ff bf ff 3f 8f 9f 0f 2f f7 ff ff ff 1d0 fd ff 1e4" + " ff" * 60                               # 2914
        t += " fb ff 20 ff ff 32 ff ff ff" + " f6 ff ff" * 8 + " fd ff" + " ff" * 40 + " fb ff ff ff"        # back 20, 8 steps, play
        (tmp / "seq.hex").write_text(t.replace(" ", "\n"))
        r = subprocess.run([str(MS / "vsim.exe"), "-c", "-t", "1ns", "-wlf", "seq.wlf", "-do", "run -all; quit -f", f"+MS={max(o.ms, 25000)}",
                            "+PLAYER=player.hex", "+SEQ=seq.hex", "ldv_f2_tb"], cwd=tmp, capture_output=True, text=True)
        (tmp / "seq.log").write_text(r.stdout)
        L = [l[2:] for l in r.stdout.splitlines() if " ms " in l or "SEQ" in l]
        print("\n".join(L[-90:]))
        sys.exit(0 if L and L[-1].split()[:2] == ["SEQ", "DONE"] else 1)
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

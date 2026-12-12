import os
import re
import subprocess
import sys

ROOT = r"C:\code\Arcade-LaserdiscGames_MiSTer"
QUARTUS_BIN = r"C:\intelFPGA_lite\17.0\quartus\bin64"
STA_RPT = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.sta.rpt")
FIT_SUM = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.fit.summary")
FIT_RPT = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.fit.rpt")
SOF_FILE = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.sof")
RBF_FILE = os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames.rbf")

CLOCKS = {
    "clk_dec (81 MHz)": ("emu|sys_pll|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk", 81.0, 86.0),
    "clk_mem (90 MHz)": ("emu|sys_pll|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk", 90.0, 90.0),
    "dot_clk (27 MHz)": ("emu|sys_pll|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk", 27.0, 27.0),
    "CLK_CORE (80 MHz)": ("emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk", 80.0, 80.0),
}


def parse_sta_fmax(rpt_path):
    results = {k: {} for k in CLOCKS}
    corner = None
    with open(rpt_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.startswith("; Slow 1100mV 100C Model Fmax Summary"):
                corner = "100C"
                continue
            elif line.startswith("; Slow 1100mV -40C Model Fmax Summary"):
                corner = "-40C"
                continue
            elif line.startswith("; ") and ("Summary" in line) and ("Fmax Summary" not in line):
                corner = None
                continue
            elif line.startswith("; Fast "):
                corner = None
                continue

            if corner and " MHz " in line:
                parts = [p.strip() for p in line.split(";")]
                if len(parts) >= 5:
                    # parts: ['', Fmax, Restricted Fmax, Clock Name, Note, '']
                    rfmax_str = parts[2].replace("MHz", "").strip()
                    clk_name = parts[3]
                    for label, (pat, _, _) in CLOCKS.items():
                        if pat in clk_name:
                            try:
                                results[label][corner] = float(rfmax_str)
                            except ValueError:
                                pass
    return results


def parse_fit_resources(fit_sum_path, fit_rpt_path):
    print("=== Resource Utilization Summary ===")
    with open(fit_sum_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if any(line.startswith(k) for k in (
                "Logic utilization (in ALMs)",
                "Total registers",
                "Total block memory bits",
                "Total RAM Blocks",
                "Total DSP Blocks",
                "Total PLLs",
            )):
                print("  " + line)
    if os.path.exists(fit_rpt_path):
        with open(fit_rpt_path, "r", encoding="utf-8", errors="replace") as f:
            txt = f.read()
        m = re.search(r";\s*M10K blocks\s*;\s*([0-9,\s/()%]+);", txt)
        if m:
            print(f"  M10K blocks : {m.group(1).strip()}")


def main():
    if not os.path.exists(STA_RPT) or not os.path.exists(FIT_SUM):
        print("ERROR: Missing STA or FIT report!", file=sys.stderr)
        sys.exit(2)

    parse_fit_resources(FIT_SUM, FIT_RPT)

    fmax = parse_sta_fmax(STA_RPT)
    print("\n=== Two-Corner Slow-Model Restricted Fmax ===")
    ok = True
    for label, (_, hard_min, target_min) in CLOCKS.items():
        c100 = fmax[label].get("100C")
        cm40 = fmax[label].get("-40C")
        if c100 is None or cm40 is None:
            print(f"  [FAIL] {label}: missing corner data ({fmax[label]})")
            ok = False
            continue
        worst = min(c100, cm40)
        status = "PASS" if worst >= hard_min else "FAIL"
        target_note = f"(target >= {target_min:.1f} MHz: {'MET' if worst >= target_min else 'WARN'})"
        print(f"  [{status}] {label:18s}: 100C = {c100:6.2f} MHz | -40C = {cm40:6.2f} MHz | gate >= {hard_min:.1f} MHz {target_note}")
        if worst < hard_min:
            ok = False

    if os.path.exists(SOF_FILE):
        cpf = os.path.join(QUARTUS_BIN, "quartus_cpf.exe")
        subprocess.check_call([cpf, "-c", "-o", "bitstream_compression=on", SOF_FILE, RBF_FILE])
        print(f"\n=== Compressed Bitstream ===\n  {RBF_FILE}: {os.path.getsize(RBF_FILE):,} bytes")

    if not ok:
        print("\nGATE RESULT: FAIL", file=sys.stderr)
        sys.exit(1)
    print("\nGATE RESULT: PASS")


if __name__ == "__main__":
    main()

import os
import re
import subprocess
import sys

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
ROOT = ARGS[0] if ARGS else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
QUARTUS_BIN = r"C:\intelFPGA_lite\17.0\quartus\bin64"
REV = "Arcade-LaserdiscGames-CHD" if os.path.exists(os.path.join(ROOT, "output_files", "Arcade-LaserdiscGames-CHD.sta.rpt")) else "Arcade-LaserdiscGames"
STA_RPT = os.path.join(ROOT, "output_files", f"{REV}.sta.rpt")
STA_SUM = os.path.join(ROOT, "output_files", f"{REV}.sta.summary")
FIT_SUM = os.path.join(ROOT, "output_files", f"{REV}.fit.summary")
FIT_RPT = os.path.join(ROOT, "output_files", f"{REV}.fit.rpt")
SOF_FILE = os.path.join(ROOT, "output_files", f"{REV}.sof")
RBF_FILE = os.path.join(ROOT, "output_files", f"{REV}.rbf")

CLOCKS = {
    "clk_dec (81 MHz)": ("emu|sys_pll|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk", 81.0, 86.0),
    "clk_mem (90 MHz)": ("emu|sys_pll|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk", 90.0, 90.0),
    "dot_clk (27 MHz)": ("emu|sys_pll|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk", 27.0, 27.0),
    "CLK_CORE (80 MHz)": ("emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk", 80.0, 80.0),
    "HDMI (148.5 MHz)": ("pll_hdmi|pll_hdmi_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk", 148.5, 148.5),
}
if REV == "Arcade-LaserdiscGames-CHD":
    CLOCKS.pop("clk_mem (90 MHz)", None)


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


def parse_sta_summary_slacks(sum_path):
    """Parse worst Setup and Hold slacks per clock at Slow 1100mV 100C and -40C."""
    setup = {k: {} for k in CLOCKS}
    hold_neg = []
    if not os.path.exists(sum_path):
        return setup, hold_neg
    txt = open(sum_path, "r", encoding="utf-8", errors="replace").read()
    pat = re.compile(
        r"Type\s*:\s*(Slow|Fast)\s+1100mV\s+(-40|100)C\s+Model\s+(Setup|Hold)\s+'([^']+)'\s*\nSlack\s*:\s*([-\d.]+)"
    )
    for model, temp, kind, clk, sl_s in pat.findall(txt):
        sl = float(sl_s)
        if kind == "Hold" and sl < 0.0:
            hold_neg.append((f"{model} {temp}C", clk, sl))
        if model == "Slow" and kind == "Setup":
            corner = f"{temp}C"
            for label, (cpat, _, _) in CLOCKS.items():
                if cpat in clk:
                    setup[label][corner] = sl
    return setup, hold_neg


def main():
    if not os.path.exists(STA_RPT) or not os.path.exists(FIT_SUM):
        print("ERROR: Missing STA or FIT report!", file=sys.stderr)
        sys.exit(2)

    parse_fit_resources(FIT_SUM, FIT_RPT)

    fmax = parse_sta_fmax(STA_RPT)
    setup_slacks, hold_neg = parse_sta_summary_slacks(STA_SUM)
    print("\n=== Two-Corner Slow-Model Restricted Fmax & Setup Slack ===")
    ok = True
    for label, (_, hard_min, target_min) in CLOCKS.items():
        c100 = fmax[label].get("100C")
        cm40 = fmax[label].get("-40C")
        s100 = setup_slacks[label].get("100C")
        sm40 = setup_slacks[label].get("-40C")
        if c100 is None or cm40 is None:
            print(f"  [FAIL] {label}: missing corner data ({fmax[label]})")
            ok = False
            continue
        worst = min(c100, cm40)
        slack_ok = (s100 is None or s100 >= 0.0) and (sm40 is None or sm40 >= 0.0)
        status = "PASS" if (worst >= hard_min and slack_ok) else "FAIL"
        sl_str = f" | slack 100C={s100:+.3f} -40C={sm40:+.3f}" if (s100 is not None and sm40 is not None) else ""
        target_note = f"(target >= {target_min:.1f} MHz: {'MET' if worst >= target_min else 'WARN'})"
        print(f"  [{status}] {label:18s}: 100C = {c100:6.2f} MHz | -40C = {cm40:6.2f} MHz{sl_str} | gate >= {hard_min:.1f} MHz {target_note}")
        if worst < hard_min or not slack_ok:
            ok = False

    if hold_neg:
        print("\n=== Hold Violations ===")
        for corner, clk, sl in hold_neg:
            print(f"  [FAIL] {corner} Hold '{clk}': {sl:+.3f} ns")
        ok = False

    if "--no-rbf" not in sys.argv and os.path.exists(SOF_FILE):
        cpf = os.path.join(QUARTUS_BIN, "quartus_cpf.exe")
        subprocess.check_call([cpf, "-c", "-o", "bitstream_compression=on", SOF_FILE, RBF_FILE])
        print(f"\n=== Compressed Bitstream ===\n  {RBF_FILE}: {os.path.getsize(RBF_FILE):,} bytes")

    if not ok:
        print("\nGATE RESULT: FAIL", file=sys.stderr)
        sys.exit(1)
    print("\nGATE RESULT: PASS")


if __name__ == "__main__":
    main()

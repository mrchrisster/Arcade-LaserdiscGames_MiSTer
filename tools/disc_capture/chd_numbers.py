"""Check the disc's picture numbers in a finished laserdisc CHD, as chdman read them from the hidden lines (tag AVLD).

python chd_numbers.py disc.chd [--chdman path/to/chdman] [--film]     --film: numbers follow 3:2 pulldown, 2.5 fields a picture
"""
import argparse, subprocess, sys, tempfile
from collections import Counter
from pathlib import Path

ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("chd")
ap.add_argument("--chdman", default="chdman")
ap.add_argument("--film", action="store_true")
o = ap.parse_args()
with tempfile.TemporaryDirectory() as t:
    f = Path(t) / "avld"
    subprocess.run([o.chdman, "dumpmeta", "-i", o.chd, "-t", "AVLD", "-o", str(f)], check=True, stdout=subprocess.DEVNULL)
    b = f.read_bytes()
pics, white = [], 0
for k in range(len(b) // 16):                        # 16 bytes a field: frame number, white flag, lines 16, 17, 18
    r = b[16 * k:16 * k + 16]
    white += r[3] > 0
    v = int.from_bytes(r[13:16], "big")
    if v >> 20 == 15:                                # F0xxxx to F7xxxx: CAV picture number, BCD
        h = "%x" % (v & 0x7ffff)
        pics.append((k, int(h) if h.isdigit() else -1))
if not pics:
    sys.exit("no picture numbers found")
jumps = [(k, p, q) for (_, p), (k, q) in zip(pics, pics[1:]) if q != p + 1]
have = {q for _, q in pics}
gone = [q for q in range(min(q for q in have if q >= 0), max(have)) if q not in have]
print("fields", len(b) // 16, "| numbers", len(pics), "| first", pics[0], "| last", pics[-1], "| white flags", white)
print("out of order (field, before, after):", jumps[:20], len(jumps))
print("missing:", gone[:20], len(gone))
step = 2.5 if o.film else 2
base = pics[0][1]
print("place relative to %.1f fields a picture:" % step, Counter(k - int((q - base) * step) for k, q in pics).most_common(8))
sys.exit(1 if jumps or gone else 0)

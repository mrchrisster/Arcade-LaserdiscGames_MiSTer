"""Compares two lists of sound chip writes ("cycle chip hexbyte"): same bytes in the same order, and by how much the times drift."""
import sys
def L(f, g): return [(int(a), b, c) for a, b, c in (l.split() for l in open(f)) if (b[0] == "D") == g]
bad = 0
for g, name in ((False, "music/speech"), (True, "effects")):
    a, b = L(sys.argv[1], g), L(sys.argv[2], g); n = min(len(a), len(b)); d = next((i for i in range(n) if a[i][1:] != b[i][1:]), None)
    sh = [b[i][0] - a[i][0] for i in range(n if d is None else d)]; ok = d is None and abs(len(a) - len(b)) < 40; bad |= not ok
    print("PASS" if ok else "FAIL", *sys.argv[3:], name, "writes", len(a), len(b), "first difference", d, "time difference (us)", (min(sh), max(sh)) if sh else "-")
sys.exit(bad)

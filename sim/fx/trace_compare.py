#!/usr/bin/env python3
"""Compare the instruction addresses of fx_boards_tb +trace with a MAME trace. usage: trace_compare.py SIM.tr MAME.tr
Where the two part (waiting loops, interrupts), it looks for the next stretch of 12 equal instructions."""
import re, sys


def load(path):
    return [int(m[1], 16) for m in (re.match(r'([0-9A-Fa-f]{4})(?::|$)', l) for l in open(path)) if m]


def compare(a, b, run=12, look=60000):
    i = j = same = 0
    parts, seen = [], {}
    for k in range(len(b) - run):
        seen.setdefault(tuple(b[k:k + run]), []).append(k)
    while i < len(a) and j < len(b):
        if a[i] == b[j]:
            i, j, same = i + 1, j + 1, same + 1
            continue
        hit = []
        for reach in (30, 300, 3000, look):     # the nearest meeting point first
            for d in range(min(reach, len(a) - run - i)):
                hit = [k for k in seen.get(tuple(a[i + d:i + d + run]), []) if j <= k < j + reach]
                if hit:
                    break
            if hit:
                break
        if not hit:
            parts.append((i, j, 'end', 0, a[i], b[j]))
            break
        parts.append((i, j, d, hit[0] - j, a[i], b[j]))
        i, j = i + d, hit[0]
    return same, i, parts


if __name__ == '__main__':
    a, b = load(sys.argv[1]), load(sys.argv[2])
    if a[0] == 0xE1EF:                      # MAME's trace starts one instruction later
        a = a[1:]
    same, end, parts = compare(a, b)
    print(f'{same} of {len(a)} instructions equal, {len(parts)} breaks')
    for i, j, x, y, p, q in parts[:40]:
        print(f'  at {i} / {j}: simulation {p:04X} ({x} skipped), MAME {q:04X} ({y} skipped)')

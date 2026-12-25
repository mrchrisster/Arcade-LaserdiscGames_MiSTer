#!/usr/bin/env python3
"""Decode the scene table of the Freedom Fighter PIF ROM (code at C316-C489).

usage: scenes.py [pif|pifalt]     prints: scene, runs [(first disc frame, length)...]

C680 + 2*(scene-1) holds an offset from C680. The scene is one word (start/2,
relative to the base frame, modulo 65536) followed by packed run records:
  A bit 7 = 0: one run of (A+1)*2 frames
  A bit 7 = 1: ((A>>4)&7)+1 runs of ((A&15)+1)*2 frames
  B (signed) *2 frames are skipped after each run; B = FF ends the scene.
"""
import sys
from dis6809 import load


def s8(v):
    return v - 256 if v & 128 else v


def scenes(which='pif'):
    m = load(which)
    w = lambda a: m[a] << 8 | m[a + 1]
    base = w(0xC01E)
    out = {}
    for n in range(1, 0x220):
        y = 0xC680 + w(0xC680 + 2 * (n - 1))
        if y not in m or y + 1 not in m:
            out[n] = None
            continue
        v = w(y)
        if v == 0xFFFF:
            out[n] = None
            continue
        f, y, runs = (2 * v + base) & 0xFFFF, y + 2, []
        while y + 1 in m and len(runs) < 4000:
            a, b = m[y], m[y + 1]
            y += 2
            cnt, ln = (((a >> 4) & 7) + 1, ((a & 15) + 1) * 2) if a & 128 else (1, (a + 1) * 2)
            for _ in range(cnt):
                runs.append((f, ln))
                f = (f + ln + 2 * s8(b)) & 0xFFFF
            if b == 0xFF:
                break
        out[n] = runs
    return base, out


if __name__ == '__main__':
    base, sc = scenes(sys.argv[1] if len(sys.argv) > 1 else 'pif')
    print('base', base)
    for n, r in sc.items():
        print(f'{n:03X}', 'unused' if r is None else f'{sum(l for _, l in r)} frames, {len(r)} runs: {r[:8]}')

#!/usr/bin/env python3
"""Recompute the facts ARCHITECTURE.md relies on from the ROMs and netlists.

usage: check_arch.py      exits 1 if a fact, or a CRC printed in ARCHITECTURE.md, does not hold
"""
import collections, re, sys, zlib
from pathlib import Path
from dis6809 import load
from scenes import scenes

ROOT = Path(__file__).resolve().parents[2]
bad = 0


def check(what, got, want):
    global bad
    ok = got == want
    bad += not ok
    print('ok  ' if ok else 'FAIL', what, got if ok else f'{got} != {want}')


def word(m, a):
    return m[a] << 8 | m[a + 1]


main, pif, snd = load('main'), load('pif'), load('sound')
check('main RESET/IRQ', (f'{word(main, 0xFFFE):04X}', f'{word(main, 0xFFF8):04X}'), ('E04C', 'FCDB'))
check('PIF vectors', {f'{word(pif, a):04X}' for a in range(0xFFF2, 0x10000, 2)}, {'FFC0'})
check('sound vectors', {f'{word(snd, a):04X}' for a in range(0xFFF2, 0x10000, 2)}, {'EFFF'})
check('PIF base frame', word(pif, 0xC01E), 1801)


def axis(code):  # E80C
    v = main[0xE000 + (code & 31)]
    return (v ^ 0xFF) & 0xFC if code & 32 else v


check('axis: Gray(p) reads as 4*p', [axis(p ^ p >> 1) for p in range(64)], [4 * p for p in range(64)])

roms = ROOT / 'roms'
clk = (roms / 'starrider/extracted/SRPRU114.BIN').read_bytes()
# A4 is the 6 MHz toggle, A3..A0 = Q3..Q0; start from state 4
want = '8c 88 28 aa b6 35 fd f9 59 db 87 04'
alt = []
for phase in (0, 1):
    a, s = 4, []
    for i in range(12):
        v = clk[((i + phase) & 1) << 4 | a]
        s.append(f'{v:02x}')
        a = v & 15
    alt.append(' '.join(s))
check('U114 clock loop', want in alt, True)

used = sorted((roms / 'ffr_conv/extracted').glob('*.BIN'))
used += [roms / f'starrider/extracted/SRPR{n}.BIN' for n in ('U10', 'U11', 'U74', 'U114')]
doc = ROOT / 'ARCHITECTURE.md'
text = doc.read_text(encoding='utf-8') if doc.exists() else ''
for f in used:
    b = f.read_bytes()
    crc = f'{zlib.crc32(b):08x}'
    if text:
        check(f'{f.name} {len(b)} CRC in doc', f'| {f.name} | {len(b)} | {crc} |' in text, True)
    else:
        print(f'| {f.name} | {len(b)} | {crc} |')

sc = {n: r for n, r in scenes()[1].items() if r}
runs = [r for v in sc.values() for r in v]
ln = collections.Counter(b for _, b in runs)
gaps = [abs(c - (a + b)) for v in sc.values() for (a, b), (c, _) in zip(v, v[1:]) if c != a + b]
check('scenes, runs', (len(sc), len(runs)), (532, 6982))
print('     run lengths', ln.most_common(8))
print('     jumps', len(gaps), 'median', sorted(gaps)[len(gaps) // 2], 'max', max(gaps), 'over 199:', sum(g > 199 for g in gaps))

pan = 0x144                       # game's centred value: (A2 << 1), carry in CA2
start = (1024 - 2 * pan) / 24     # us from line load to the first zoomed sample
print(f'     expander: samples from {start:.2f} us, fixed point {2 * start:.2f} us')
check('fixed point within 1 us of visible centre (31)', abs(2 * start - 31) < 1, True)
sys.exit(bad > 0)

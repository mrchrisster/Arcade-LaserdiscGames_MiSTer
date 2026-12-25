#!/usr/bin/env python3
"""Compare the bytes the sound board loaded into its FIFOs with the samples decoded here from the ROMs, and write a WAV.
usage: sound_check.py DIR      (fifo.txt and audio.txt of sound_tb)

A sample is a string of 4-bit levels; level 8 marks a run: count and level follow (runs are 4 longer than the count).
"""
import sys, wave
from array import array
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools/ff'))
from dis6809 import load

M = load('snd')
T = [M[0xF4E9 + i] for i in range(16)]


def decode(e):
    """Bytes for one pass of table entry e, as the routines at F205 and F2B7 make them."""
    y = 0xF5BB + 16 * e
    x, n = M[y] << 8 | M[y + 1], 0x10000 - (M[y + 2] << 8 | M[y + 3])
    end, low, out = x + n, False, []
    while x < end:
        if not low:
            b = M[x]
            if T[b >> 4]:
                out.append(T[b >> 4]); low = True
            else:
                out += [T[M[x + 1] >> 4]] * (4 + (b & 15)); x += 1; low = True
        else:
            b = M[x]; x += 1; low = False
            if T[b & 15]:
                out.append(T[b & 15])
            else:
                out += [T[M[x] & 15]] * (4 + (M[x] >> 4)); x += 1
    return out


if __name__ == '__main__':
    d = Path(sys.argv[1])
    ch, cmds = {'1': [], '2': []}, []
    for l in (d / 'fifo.txt').read_text().split('\n'):
        a = l.split()
        if a and a[0] == 'C':
            cmds.append((int(a[1], 16) + 1, {c: len(v) for c, v in ch.items()}))
        elif a:
            ch[a[0]].append(int(a[1], 16))
    ok = True
    for e, at in cmds:
        y = 0xF5BB + 16 * e
        one, times, nxt = decode(e), M[y + 9] + 1, M[y + 13]
        # The program looks at the length only between two loads, so a pass can end a few samples late.
        res = []
        for c in '12':
            s, pos, n = bytes(ch[c][at[c]:]), 0, 0
            while n < times and (p := s.find(bytes(one[:-20]), pos)) >= 0 and (n == 0 or p - pos < 60):
                pos, n = p + len(one) - 20, n + 1
            cont = not nxt or s.find(bytes(decode(nxt)[:200]), pos) >= 0 if n == times else False
            res.append(n == times and cont)
        print(f'  command {e - 1:02X}: {len(one)} samples x {times}, then entry {nxt:02X}: right in channels {[c for c, r in zip("12", res) if r]}')
        ok &= any(res)
    a = array('h', [int(v) for l in (d / 'audio.txt').read_text().split('\n') if l for v in l.split()])
    with wave.open(str(d / 'audio.wav'), 'wb') as f:
        f.setparams((2, 2, 48000, 0, 'NONE', '')); f.writeframes(a.tobytes())
    print('PASS samples match the ROMs' if ok and cmds else 'FAIL samples')

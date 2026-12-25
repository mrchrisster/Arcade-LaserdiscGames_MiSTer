#!/usr/bin/env python3
"""Check a converted film (.ffd).  usage: check_disc.py FILM.ffd upper|lower [SAMPLES]
  upper | lower   the lines on which the first field of a frame is shown: upper for Star Rider, lower for Freedom Fighter

1. Every slot: its number, and that both pictures lie inside it.
2. Samples: on the right lines the two fields of a still picture fit together smoothly, swapped they are jagged.
3. Samples: the clks ff_field_decoder needs for the fullest row of blocks. It must stay below 16 lines (81355 clks at 80 MHz).
Needs ffmpeg and numpy. About a minute."""
import mmap, os, struct, subprocess, sys
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from make_disc import SLOT, VIDEO

LIMIT = 81355
_dht = None


def dht():
    """The standard Huffman tables: the segment, and {class and table: [(length, symbol) by the next 16 bits]}."""
    global _dht
    if _dht is None:
        j = subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'color=s=16x16', '-frames:v', '1', '-c:v', 'mjpeg', '-huffman', 'default',
                            '-f', 'mjpeg', '-'], capture_output=True, check=True).stdout
        i = j.find(b'\xff\xc4')
        seg = j[i:i + 2 + (j[i + 2] << 8 | j[i + 3])]
        s, p, t = seg[4:], 0, {}
        while p < len(s):
            kind, count, code, look = s[p], s[p + 1:p + 17], 0, [(0, 0)] * 65536
            p += 17
            for n in range(1, 17):
                for _ in range(count[n - 1]):
                    look[code << 16 - n:code + 1 << 16 - n] = [(n, s[p])] * (1 << 16 - n)
                    p, code = p + 1, code + 1
                code <<= 1
            t[kind] = look
        _dht = seg, t
    return _dht


def field(slot, first):
    o1, n1, o0, n0 = struct.unpack('<4H', slot[8:16])
    o, n = (o1, n1) if first else (o0, n0)
    return slot[0x40:0x80] if first else slot[0x80:0xC0], slot[o * 8:(o + n) * 8]


def luma(q, data):
    j = b'\xff\xd8\xff\xdb\0\x43\0' + q + b'\xff\xc0\0\x11\x08\0\xf0\x02\xd0\x03\x01\x22\0\x02\x11\0\x03\x11\0' + dht()[0] + \
        b'\xff\xda\0\x0c\x03\x01\0\x02\x11\x03\x11\0\x3f\0' + data.replace(b'\xff', b'\xff\0') + b'\xff\xd9'
    r = subprocess.run(['ffmpeg', '-v', 'quiet', '-f', 'mjpeg', '-i', '-', '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], input=j, capture_output=True).stdout
    return np.frombuffer(r, np.uint8).reshape(240, 720).astype(float)


def slowest_row(data):
    """The decoder's two coefficient banks and its transform, block by block."""
    t, data, pos, worst = dht()[1], data + bytes(8), 0, 0
    for _ in range(15):
        ready = done = 0
        free = [0, 0]
        for b in range(270):
            c = b % 6 >= 4
            clks, k = 2, 0
            while k < 64:
                at = pos >> 3
                n, s = t[(0x10 if k else 0) + c][int.from_bytes(data[at:at + 4], 'big') >> 16 - (pos & 7) & 0xFFFF]
                assert n, 'damaged picture'
                if k and s & 15 == 0:
                    pos, clks = pos + n, clks + n + 2
                    if s != 0xF0:
                        break
                    k += 16
                else:
                    pos, clks = pos + n + (s & 15), clks + n + (s & 15) + 2
                    k += (s >> 4) + 1 if k else 1
            else:
                clks += 3
            ready = max(ready, free[b & 1]) + clks
            start = max(ready, done) + 1
            free[b & 1], done = start + 81, start + 161
        worst = max(worst, done)
    return worst


def rough(up, low):
    w = np.empty((480, 720))
    w[0::2], w[1::2] = up, low
    w = w[40:400, 40:660]
    return np.abs(2 * w[1:-1] - w[:-2] - w[2:]).mean()


def sample(job):
    path, d = job
    with open(path, 'rb') as f:
        f.seek((d + 1) * SLOT)
        s = f.read(SLOT)
    if s[:4] != b'FFDV':
        return None
    a, b = field(s, True), field(s, False)
    x, y = luma(*a), luma(*b)
    return d, rough(x, y), rough(y, x), max(slowest_row(a[1]), slowest_row(b[1])), len(a[1]) + len(b[1])


def main():
    if len(sys.argv) < 3 or sys.argv[2] not in ('upper', 'lower'):
        sys.exit(__doc__)
    path, upper, count = sys.argv[1], sys.argv[2] == 'upper', int(sys.argv[3]) if len(sys.argv) > 3 else 1000
    with open(path, 'rb') as f:
        magic, frames, slot = struct.unpack('<8sII', f.read(16))
        if magic != b'FFDISC01' or slot != SLOT or os.path.getsize(path) != (frames + 1) * SLOT:
            sys.exit(f'FAIL header or size: {frames} frames of {slot} bytes')
        m, bad, empty = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ), [], []
        for d in range(frames):
            at = (d + 1) * SLOT
            mark, num, _, o1, n1, o0, n0, _ = struct.unpack('<4sHH4HH', m[at:at + 18])
            if mark == bytes(4):
                empty.append(d)
            elif mark != b'FFDV' or num != d or o1 * 8 != VIDEO or o0 != o1 + n1 or not n1 or not n0 or (o0 + n0) * 8 > SLOT:
                bad.append(d)
    with ProcessPoolExecutor(min(16, (os.cpu_count() or 4) * 2 // 3)) as ex:
        r = [x for x in ex.map(sample, [(path, int(d)) for d in np.linspace(0, frames - 1, count)], chunksize=8) if x]
    ratio = np.array([(a / b if upper else b / a) for _, a, b, _, _ in r if min(a, b) > 1])
    right, wrong = int((ratio < .95).sum()), int((ratio > 1.05).sum())
    slow = max(r, key=lambda x: x[3])
    print(f'{frames} frames, {len(empty)} without a picture {empty[:5]}, {len(bad)} bad {bad[:5]}; pictures of a frame: {np.mean([x[4] for x in r]) / 1000:.0f} KB on average')
    print(f'lines: {right} samples right, {wrong} swapped; fullest row {slow[3]} of {LIMIT} clks (frame {slow[0]})')
    ok = not bad and right > 20 * max(wrong, 1) and slow[3] < LIMIT
    print('PASS' if ok else 'FAIL', os.path.basename(path))
    sys.exit(not ok)


if __name__ == '__main__':
    main()

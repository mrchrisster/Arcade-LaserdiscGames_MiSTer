#!/usr/bin/env python3
"""Compare the fields shown by stream_tb with an independent decoder.  usage: stream_check.py DIR FILE.ffd [FIELDS]"""
import struct, subprocess, sys
from pathlib import Path
import numpy as np

SOI = bytes.fromhex('ffd8')


def huff():                                     # the standard tables, from any JPEG that uses them
    j = subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'color=s=16x16', '-frames:v', '1', '-c:v', 'mjpeg', '-huffman', 'default', '-f', 'mjpeg', '-'],
                       capture_output=True, check=True).stdout
    i = j.find(b'\xff\xc4')
    return j[i:i + 2 + (j[i + 2] << 8 | j[i + 3])]


def reference(f, frame, first, dht):
    f.seek((frame + 1) * 0x18000)
    s = f.read(0x18000)
    magic, num, nxt, o1, n1, o0, n0, ns = struct.unpack('<4sHH4HH', s[:18])
    assert magic == b'FFDV' and num == frame
    q = s[0x40:0x80] if first else s[0x80:0xC0]
    o, n = (o1, n1) if first else (o0, n0)
    data = s[o * 8:(o + n) * 8].replace(b'\xff', b'\xff\0')
    j = SOI + b'\xff\xdb\0\x43\0' + q + b'\xff\xc0\0\x11\x08\0\xf0\x02\xd0\x03\x01\x22\0\x02\x11\0\x03\x11\0' + dht + b'\xff\xda\0\x0c\x03\x01\0\x02\x11\x03\x11\0\x3f\0' + data + b'\xff\xd9'
    raw = subprocess.run(['ffmpeg', '-v', 'quiet', '-f', 'mjpeg', '-i', '-', '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'yuvj420p', '-'], input=j, capture_output=True).stdout
    y = np.frombuffer(raw[:172800], np.uint8).reshape(240, 720).astype(float)
    c = np.frombuffer(raw[172800:], np.uint8).reshape(2, 120, 360).repeat(2, 1).repeat(2, 2).astype(float) - 128
    return np.clip(np.stack([y + 1.402 * c[1], y - .344 * c[0] - .714 * c[1], y + 1.772 * c[0]], -1), 0, 255)


def main():
    d, f, dht = Path(sys.argv[1]), open(sys.argv[2], 'rb'), huff()
    log = [l.split() for l in open(d / 'fields.txt')]
    held, bad, seen, prev = None, 0, 0, None
    for l in log:
        if l[0] != 'field' or int(l[1]) < 4:
            continue
        n, frame, first, misses = int(l[1]), int(l[3]), l[5] == '1', int(l[9])
        a = np.fromfile(d / f'shown_{n}.raw', np.uint8)
        if a.size != 518400:
            print('  field', n, 'has', a.size, 'bytes'); bad += n != int(log[-1][1]); continue
        a = a.reshape(240, 720, 3).astype(float)
        missed = prev is not None and misses > prev
        prev = misses
        near = int(l[15])                       # a neighbour stands in for a frame that is not loaded
        want = held if missed else frame + near
        if want is None:
            continue
        e = np.abs(a - reference(f, want, first, dht))
        ok = e.mean() < 1.0 and e[32 if missed else 0:].max() < 12        # after a missed field the first rows may come late
        print(f'  field {n} frame {frame}{" (not loaded, shows " + str(want) + ")" if missed or near else ""}: mean error {e.mean():.2f}, max {e.max():.0f}{"" if ok else "  WRONG"}, {l[7]} ahead')
        bad += not ok; seen += 1
        if not missed:
            held = want
    print('PASS' if not bad and seen >= (int(sys.argv[3]) if len(sys.argv) > 3 else 20) else 'FAIL', f'{seen} fields compared, {bad} wrong')


main()

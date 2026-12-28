#!/usr/bin/env python3
"""Compare gfx_tb's frames with the same video memory drawn by MAME's rules. usage: gfx_compare.py DIR NAME ...
Tiles and sprites are drawn here from the dump: 64 x 64 tiles over 32 columns of eight 16 x 16 pictures, later ones on
top, all from two palettes. By the schematics sprites sit 2 pixels further right and one field line higher than in MAME (docs/Firefox.md)."""
import sys
from PIL import Image

W, H = 512, 480


def draw(d, rom, sx):
    bank, tiles, mo, sp, tp = d[0], d[1:4097], d[4097:6145], d[6145:6913], d[7169:7937]
    pix = [0] * (W * H)
    for s in range(32):
        r = mo[bank * 512 + s * 16:][:16]
        f, x = r[0], r[2] + 256 * (r[0] >> 1 & 1)
        y = r[1] + 256 * (r[0] & 1)
        if x == 0:
            continue
        for row in range(8):
            code, top = r[15 - row] + 256 * (f >> 6 & 3), 498 - y - row * 16
            for j in range(16):
                yy = top + (15 - j if f & 16 else j)
                if not 0 <= yy < H:
                    continue
                for i in range(16):
                    a = code * 32 + j * 2 + (i >> 3)
                    v = sum((rom[0x20000 + 0x8000 * p + a] >> (7 - (i & 7)) & 1) << p for p in range(5))
                    xx = x + sx + (15 - i if f & 32 else i)
                    if v and 0 <= xx < W:
                        pix[yy * W + xx] = v | (f >> 2 & 3) << 6
    out = []
    for y in range(H):
        for x in range(W):
            c = tiles[(y >> 3) * 64 + (x >> 3)]
            b = rom[0x16000 + c * 32 + (y & 7) * 4 + (x >> 1 & 3)]
            t = b & 15 if x & 1 else b >> 4
            p, k = (tp, t) if t else (sp, pix[y * W + x])
            out.append((p[k], p[256 + k], p[512 + k] & 0xFC, p[512 + k] & 3))
    return out


def board(path):
    b, lines = open(path, 'rb').read(), {}
    for i in range(0, len(b) - 7, 8):
        lines.setdefault(b[i + 3] * 2 + b[i + 2], {})[b[i] * 256 + b[i + 1]] = tuple(b[i + 4:i + 8])
    return lines


if __name__ == '__main__':
    D, bad = sys.argv[1], 0
    rom = open(D + '/fx.bin', 'rb').read()
    for n in sys.argv[2:]:
        got = board(f'{D}/{n}/pix.bin')
        dump = open(f'{D}/{n}/dump.bin', 'rb').read()
        want = draw(dump, rom, 10)
        res = []
        for dx in range(3, 10):
            res.append((sum(got.get(y, {}).get(x + dx) != want[y * W + x] for y in range(4, 476) for x in range(64, 430)), dx))
        wrong, dx = min(res)
        im = Image.new('RGB', (W * 2, H))
        im.putdata([v for y in range(H) for v in [w[:3] for w in want[y * W:y * W + W]] + [got.get(y, {}).get(x + dx, (255, 0, 255))[:3] for x in range(W)]])
        im.save(f'{D}/{n}.png')
        print('PASS' if not wrong else 'FAIL', n, wrong, 'of', 472 * 366, 'pixels differ, shift', dx)
        bad += wrong > 0
    sys.exit(bad > 0)

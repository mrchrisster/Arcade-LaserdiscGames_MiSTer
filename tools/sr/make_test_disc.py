#!/usr/bin/env python3
"""Make a test disc for the Star Rider core: a drawn road with frame numbers and valid track codes. Not the game's film.
usage: make_test_disc.py OUT.ffd [LAST_FRAME]     (54000 frames: 2.6 GB; format in tools/ff/make_disc.py)

The last 14 lines of every field carry 24 bits each in biphase code, 2 us per bit, 1 = dark then bright. The program
(0036-01D2) wants bit 7 set in the first byte of a line, the marked bytes inverted in bit 7, and the sum of all 42 = AA."""
import io, math, struct, sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'ff'))
from make_disc import Fields, SLOT, VIDEO                       # noqa: E402

FLIP = (1, 2, 4, 5, 7, 8, 10, 11)                               # bytes whose bit 7 the program inverts


def codes(centre, width=0x20, horizon=0x30, state=0x80):
    t = [0x80 if i % 3 == 0 else 0 for i in range(42)]
    t[3], t[4] = 0x80 | centre >> 8, centre & 255
    t[5], t[6], t[7], t[8], t[10], t[11] = horizon, state | 0x80, 0, width, 0x40, 0
    t[41] = (0xAA - sum(t[:41])) & 255
    for i in FLIP:
        t[i] ^= 0x80
    return t


def draw(n):
    a = n / 90
    im = Image.new('YCbCr', (720, 240), (110, 150, 118))
    d = ImageDraw.Draw(im)
    d.rectangle((0, 90, 719, 239), fill=(70, 110, 118))
    bend = 120 * math.sin(a)
    for y in range(90, 240, 2):
        z = (y - 84) / 156
        x, w = 360 + bend * (1 - z) ** 2, 330 * z
        dark = int(6 / z + n * 0.7) & 1
        d.rectangle((x - w * 1.08, y, x + w * 1.08, y + 1), fill=(200 if dark else 90, 128, 128))
        d.rectangle((x - w, y, x + w, y + 1), fill=(52, 128, 128))
        if dark:
            d.rectangle((x - w * 0.02, y, x + w * 0.02, y + 1), fill=(215, 60, 140))
    d.text((360, 40), f'{n:05d}', fill=(235, 128, 128), font=FONT, anchor='mm')
    t = codes(256)
    d.rectangle((0, 226, 719, 239), fill=(16, 128, 128))
    for r in range(14):
        for b in range(24):
            one = t[r * 3 + b // 8] >> (7 - b % 8) & 1
            x = 40 + 27 * b + (13 if one else 0)
            d.rectangle((x, 226 + r, x + 13, 226 + r), fill=(225, 128, 128))
    f = io.BytesIO()
    q = [2] + [6 + i // 3 for i in range(1, 64)]
    im.save(f, 'JPEG', subsampling=2, qtables=[q, q], optimize=False)
    quant, scan = Fields.split(f.getvalue()[:-2])
    return n, quant, scan


FONT = ImageFont.load_default(60)


def slot(n):
    n, quant, scan = draw(n)
    words = (len(scan) + 15) // 8
    assert VIDEO + words * 8 <= SLOT, words
    head = struct.pack('<4sHH4HH', b'FFDV', n, n + 1 & 0xFFFF, VIDEO // 8, words, VIDEO // 8, words, 1602).ljust(0x40, b'\0') + quant + quant
    return (head.ljust(VIDEO, b'\0') + scan).ljust(SLOT, b'\0')


def main():
    last = int(sys.argv[2]) if len(sys.argv) > 2 else 54000
    with open(sys.argv[1], 'wb') as f, ProcessPoolExecutor(12) as ex:
        f.write(struct.pack('<8sII', b'FFDISC01', last + 1, SLOT).ljust(SLOT, b'\0'))
        for i, s in enumerate(ex.map(slot, range(last + 1), chunksize=64)):
            f.write(s)
            if i % 10000 == 0:
                print(i, flush=True)


if __name__ == '__main__':
    main()

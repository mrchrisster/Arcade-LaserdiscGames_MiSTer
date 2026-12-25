#!/usr/bin/env python3
"""Turn a screen dump of cpu_boot_tb.sv into a PNG.  usage: render.py DUMP.txt OUT.png"""
import sys
from PIL import Image

lines = open(sys.argv[1]).read().split('\n')
bank, dis = map(int, lines[0].split())
data = [int(x, 16) if 'x' not in x else 0 for x in lines[1:] if x]
pal, ram = data[:2048], data[2048:]


def rgb(pix):
    if pix == 0 and not dis & 1:
        return 90, 0, 90                      # the disc shows here
    i = 2 * (bank * 16 + pix)
    g, r, lum, b = pal[i] >> 4, pal[i] & 15, pal[i + 1] >> 4, pal[i + 1] & 15
    return tuple(c * lum * 255 // 225 for c in (r, g, b))


im = Image.new('RGB', (320, 256))
for a, v in enumerate(ram):
    x, y = a >> 8, a & 255
    im.putpixel((2 * x, y), rgb(v >> 4))
    im.putpixel((2 * x + 1, y), rgb(v & 15))
im.resize((960, 768), 0).save(sys.argv[2])

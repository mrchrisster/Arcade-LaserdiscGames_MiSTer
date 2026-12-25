#!/usr/bin/env python3
"""field_NNN.txt of boards_tb to PNG, 4:3.  usage: field_png.py OUT.png FIELD.txt [FIELD.txt ...]   (several: contact sheet, 2 across)"""
import sys
from PIL import Image


def load(f):
    head, *rows = open(f).read().split('\n')
    rows = [bytes.fromhex(r) for r in rows if r and 'x' not in r]
    w = max(map(len, rows)) // 3
    im = Image.new('RGB', (w, len(rows)))
    for y, r in enumerate(rows):
        im.paste(Image.frombytes('RGB', (len(r) // 3, 1), r), (0, y))
    print(f, im.size, head)
    return im.resize((768, 576), 0)


ims = [load(f) for f in sys.argv[2:]]
c = min(2, len(ims))
sheet = Image.new('RGB', (776 * c, 584 * -(-len(ims) // c)), 'white')
for i, im in enumerate(ims):
    sheet.paste(im, (i % c * 776, i // c * 584))
sheet.save(sys.argv[1])

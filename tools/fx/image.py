#!/usr/bin/env python3
"""Build the Firefox ROM image (index 0; layout in docs/Firefox.md). usage: image.py ROMS.zip OUT.bin
ROMS.zip: MAME's firefox.zip plus the player ROM at-6-1_a.bin, or a folder with the files."""
import sys, zipfile, zlib
from pathlib import Path

# offset, size in the image, file, CRC (MAME's), what
LAYOUT = [(0x00000, 0x4000, '136026.209', 0x9f559f1b, 'main 4000 (8B/C)'), (0x04000, 0x4000, '136026.210', 0xd769b40d, 'main 8000 (7B/C)'),
          (0x08000, 0x4000, '136026.211', 0x7293ab03, 'main C000 (6B/C)'), (0x0C000, 0x4000, '136026.201', 0xc118547a, 'table T0 (8A)'),
          (0x10000, 0x4000, '136026.205', 0xdc21677f, 'table T4 (4A)'), (0x14000, 0x2000, '136026.127', 0xc0c765ab, 'table T5 (3A)'),
          (0x16000, 0x2000, '136026.125', 0x8a32f9f1, 'tiles (6P)'), (0x18000, 0x2000, '136026.128', 0x5358d870, 'sound 8000 (4M)'),
          (0x1A000, 0x0800, 'at-6-1_a.bin', None, 'player 8049'), (0x1C000, 0x4000, '136026.214', 0x92378b78, 'sound C000 (4N)'),
          (0x20000, 0x4000, '136026.115', 0x861abc82, 'plane 0 (1C)'), (0x24000, 0x4000, '136026.119', 0x959471b1, 'plane 0 (1A)'),
          (0x28000, 0x4000, '136026.116', 0xd5282d4e, 'plane 1 (2C)'), (0x2C000, 0x4000, '136026.120', 0xe1b95923, 'plane 1 (2A)'),
          (0x30000, 0x4000, '136026.117', 0x79129084, 'plane 2 (3C)'), (0x34000, 0x4000, '136026.121', 0x494972d4, 'plane 2 (3A)'),
          (0x38000, 0x4000, '136026.118', 0x0ed4df15, 'plane 3 (4C)'), (0x3C000, 0x4000, '136026.122', 0x8e2c6616, 'plane 3 (4A)'),
          (0x40000, 0x4000, '136026.124', 0x5efe0f6c, 'plane 4 (5C)'), (0x44000, 0x4000, '136026.123', 0xdffe48b3, 'plane 4 (5A)')]
SIZE = 0x48000


def files(path):
    p = Path(path)
    if p.is_dir():
        return [f.read_bytes() for f in p.rglob('*') if f.is_file() and f.stat().st_size <= 0x4000], {f.name: f.read_bytes() for f in p.rglob('at-6-1_a.bin')}
    with zipfile.ZipFile(p) as z:
        d = {n.split('/')[-1]: z.read(n) for n in z.namelist() if not n.endswith('/')}
    return list(d.values()), d


def build(path):
    data, names = files(path)
    crc = {zlib.crc32(d): d for d in data}
    img = bytearray(b'\xff' * SIZE)
    for at, size, name, want, what in LAYOUT:
        d = crc.get(want) if want else names.get(name)
        if d is None or len(d) != size:
            sys.exit(f'missing or wrong: {name} ({what})')
        img[at:at + size] = d
    return bytes(img)


if __name__ == '__main__':
    img = build(sys.argv[1])
    Path(sys.argv[2]).write_bytes(img)
    print('PASS', len(LAYOUT), 'ROMs,', hex(len(img)), 'bytes')

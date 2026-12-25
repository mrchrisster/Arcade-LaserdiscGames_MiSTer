#!/usr/bin/env python3
"""Write "releases/Star Rider.mra" and check it; IMAGE = the ROMs in the layout of docs/StarRider.md, for pack_tar.py.  usage: make_mra.py [ROMDIR [IMAGE]]"""
import sys, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
U = lambda n, u: (f'ROM{n}U{u}.bin', 0x4000)
LAYOUT = [(None, 0x4000), ('CPU35U52.bin', 0x2000), ('SRPRU74.BIN', 0x200), (None, 0x200), ('SRPRU10.BIN', 0x400), ('SRPRU11.BIN', 0x400), ('SRPRU114.BIN', 0x20), (None, 0x13E0),
          ('PIF26U3.bin', 0x1000), (None, 0x11000), ('SND27U11.bin', 0x2000), (None, 0x4000)]
LAYOUT += [U(2 * p + 1 + h, (4 if h == 0 else 19) + p) for p in range(10) for h in (0, 1) if 2 * p + 1 + h <= 19]
LAYOUT += [('ROM25U46.bin', 0x2000), ('CPU34U45.bin', 0x2000), ('CPU30U8.bin', 0x4000), ('CPU32U26.bin', 0x4000), ('CPU31U15.bin', 0x4000), (None, 4)]


def main():
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'roms/starrider/extracted'
    files = {p.name.lower(): p for p in src.rglob('*') if p.is_file()}
    img = b""
    for name, size in LAYOUT:
        d = files[name.lower()].read_bytes() if name else b'\xff' * size
        assert len(d) == size, (name, len(d))
        img += d
    assert len(img) == 0x7C004, hex(len(img))
    (ROOT / 'releases/Star Rider.mra').write_text(f'''<misterromdescription>
    <name>Star Rider</name>
    <region>World</region>
    <homebrew>no</homebrew>
    <bootleg>no</bootleg>
    <version></version>
    <alternative></alternative>
    <platform>Williams Star Rider</platform>
    <series></series>
    <year>1984</year>
    <manufacturer>Williams</manufacturer>
    <category>LaserDisc</category>

    <setname>starrider</setname>
    <rbf>StarRider</rbf>
    <about></about>

    <resolution>15kHz</resolution>
    <rotation>horizontal</rotation>
    <flip>no</flip>

    <players>1</players>
    <joystick></joystick>
    <special_controls>handlebar</special_controls>
    <num_buttons>3</num_buttons>
    <buttons names="Turbo,Throttle,Brake,1P Start,2P Start,Coin" default="A,R,L,Start,X,Select"/>

    <!-- ROMs and disc in one file: tools/ff/pack_tar.py. -->
    <file type="s" index="0" delay="1" root="games" path="StarRider/Star Rider.tar"/>

    <!-- Index 4: saved settings and scores. -->
    <nvram index="4" size="1024"/>

    <remark>Star Rider - Pioneer PR-8210-A - 6809E x3</remark>
    <mratimestamp>20261224000000</mratimestamp>
</misterromdescription>
''', encoding='utf-8', newline='\n')
    print('PASS mra:', len(LAYOUT), 'parts,', hex(len(img)), 'bytes')
    if len(sys.argv) > 2:
        Path(sys.argv[2]).write_bytes(img)


if __name__ == '__main__':
    main()

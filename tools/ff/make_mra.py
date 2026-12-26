#!/usr/bin/env python3
"""Write "releases/Freedom Fighter.mra" and check it; IMAGE = the ROMs in the layout of ARCHITECTURE.md section 9, for pack_tar.py: build index 0 from the ROM files the way the MiSTer does.
usage: make_mra.py [ROMDIR [IMAGE]]   (with ROMDIR the result is compared with the layout in ARCHITECTURE.md section 9)"""
import re, sys, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CRC = dict(re.findall(r'\| (\S+\.(?:BIN|bin)) \| \d+ \| ([0-9a-f]{8}) \|', (ROOT / 'ARCHITECTURE.md').read_text(encoding='utf-8')))
F = lambda n: ('file', n)
FF = lambda n: ('fill', n)
LAYOUT = [F('FFCPUU08.BIN'), F('FFCPUU52.BIN'), F('SRPRU74.BIN'), FF(0x200), F('SRPRU10.BIN'), F('SRPRU11.BIN'), F('SRPRU114.BIN'), FF(0x13E0),
          F('FFPIFU03.BIN'), F('FFSNDU08.BIN'), F('FFSNDU09.BIN'), F('FFSNDU10.BIN'), F('FFSNDU11.BIN'), F('at-6-1_a.bin'), FF(0x3800),
          F('FFROMU04.BIN'), FF(0x4000)]
for a, b in ((5, 20), (6, 21), (7, 22), (8, 23), (9, 24), (10, 25), (15, 30)):
    LAYOUT += [F(f'FFROMU{a:02d}.BIN'), F(f'FFROMU{b:02d}.BIN')]
WHERE = {'FFCPUU08.BIN': 0, 'FFCPUU52.BIN': 0x4000, 'SRPRU74.BIN': 0x6000, 'SRPRU10.BIN': 0x6400, 'SRPRU11.BIN': 0x6800, 'SRPRU114.BIN': 0x6C00,
         'FFPIFU03.BIN': 0x8000, 'FFSNDU08.BIN': 0xC000, 'at-6-1_a.bin': 0x1C000, 'FFROMU04.BIN': 0x20000, 'FFROMU05.BIN': 0x28000, 'FFROMU15.BIN': 0x58000}


# The operator menu's questions in its order, with the value the game stores for each answer (tables at F151-F428).
# The ROM has no default of its own: the easiest answers are preset here. The menu takes whatever the gun points at. Slow motion is counted in ticks, 60 = 2 seconds.
MENU = [('slow motion only during active targets', {'YES': 0, 'NO': 255}, 'YES'),
        ('slow motion speed', {'.50': 2, '.66': 3, '.75': 4, '.80': 5}, '.50'),
        ('slow motion per player', {'8 SEC': 240, '6 SEC': 180, '4 SEC': 120, '2 SEC': 60, '0 SEC': 0}, '8 SEC'),
        ('target size', {'2 X': 3, '1.5 X': 2, '1.25 X': 1, 'NORMAL': 0}, '2 X'),
        ('lives', {'6': 6, '5': 5, '4': 4, '3': 3}, '6'),
        ('coins per credit', {'1': 1, '2': 2, '3': 3, '4': 4, '5': 5, '6': 6}, '1'),
        ('mode', {'ARCADE': 0, 'DEMO': 255}, 'ARCADE')]


def settings():
    """What the setup menu writes (EE00-EE67) for these answers, with an empty score list; one digit per byte, stored as A0-AF."""
    b = [values[answer] for _, values, answer in MENU] + [0, 0, 0x5F, 0x5F, 0x5F] * 9 + [0] * 10
    assert len(b) == 0x3E
    s = 0x5AA5 + sum(b)                         # checksum as at EE7A
    nib = [n for v in b + [s >> 8, s & 255] for n in (v >> 4, v & 15)] + [0] * (1024 - 128)
    return [0xA0 | n for n in nib]


def main():
    s = settings()
    rows = '\n'.join('            ' + ' '.join(f'{b:02X}' for b in s[i:i + 32]) for i in range(0, 1024, 32))
    out = ROOT / 'releases/Freedom Fighter.mra'
    out.write_text(f'''<misterromdescription>
    <name>Freedom Fighter</name>
    <region>World</region>
    <homebrew>no</homebrew>
    <bootleg>no</bootleg>
    <version></version>
    <alternative></alternative>
    <platform>Williams Star Rider</platform>
    <series></series>
    <year>1987</year>
    <manufacturer>Millennium Games Products</manufacturer>
    <category>LaserDisc</category>

    <setname>ffr</setname>
    <rbf>FreedomFighter</rbf>
    <about></about>

    <resolution>15kHz</resolution>
    <rotation>horizontal</rotation>
    <flip>no</flip>

    <players>1</players>
    <joystick></joystick>
    <special_controls>mouse</special_controls>
    <num_buttons>3</num_buttons>
    <buttons names="Fire,Slow Motion,Turbo,Coin,Coin 2" default="A,B,X,Select,Start"/>

    <!-- ROMs and disc in one file: tools/ff/pack_tar.py. -->
    <file type="s" index="0" delay="1" root="games" path="FreedomFighter/Freedom Fighter (1987).tar"/>

    <!-- Index 3: factory settings, one digit per byte: {'; '.join(f'{q} {a}' for q, _, a in MENU)}. -->
    <rom index="3">
        <part>
{rows}
        </part>
    </rom>
    <!-- Index 4: saved settings and scores. Must come after index 3. -->
    <nvram index="4" size="1024"/>

    <remark>Freedom Fighter - Philips 22VP931 - 6809E x3</remark>
    <mratimestamp>20261224000000</mratimestamp>
</misterromdescription>
''', encoding='utf-8', newline='\n')
    img = b''
    if len(sys.argv) > 1:
        files = {zlib.crc32(p.read_bytes()): p for p in Path(sys.argv[1]).rglob('*') if p.is_file() and p.stat().st_size <= 16384}
        for k, v in LAYOUT:
            if k == 'fill':
                img += b'\xff' * v
                continue
            if v in WHERE:
                assert len(img) == WHERE[v], (v, hex(len(img)))
            img += files[int(CRC[v], 16)].read_bytes()
        assert len(img) == 0x60000, hex(len(img))
        print('PASS mra:', len(LAYOUT), 'parts,', hex(len(img)), 'bytes, every file found by CRC and at its documented offset')
        if len(sys.argv) > 2:
            Path(sys.argv[2]).write_bytes(img)
    return img


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Write "releases/Firefox.mra". usage: make_mra.py   The option switches are those of the operator's manual, all off = easiest."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# bits, name, choices in the order of the switch values, values
DIPS = [('0,1', 'Coins per Credit', '1,2,3,4', '0,1,2,3'),
        ('2,3', 'Right Coin Counts', '1,4,5,6', '0,1,2,3'),
        ('4', 'Left Coin Counts', '1,2', '0,1'),
        ('5,7', 'Bonus Credits', 'None,1 per 2 Coins,1 per 3 Coins,1 per 4 Coins,1 per 5 Coins,2 per 4 Coins,Free Play', '0,1,5,2,4,3,7'),
        ('8', 'Mission Price', 'All .50,.50 and .75', '0,1'),
        ('9,10', 'Difficulty', 'Easy,Moderate,Hard,Hardest', '0,1,2,3'),
        ('11,12', 'Gas Usage', 'Easy,Moderate,Hard,Hardest', '0,1,2,3'),
        ('13,14', 'Bonus Gas', 'Easy,Moderate,Hard,Hardest', '0,1,2,3'),
        ('15', 'Pro Limit', 'Moderate,Hardest', '0,1')]


def main():
    dips = '\n'.join(f'        <dip bits="{b}" name="{n}" ids="{i}" values="{v}"/>' for b, n, i, v in DIPS)
    out = ROOT / 'releases/Firefox.mra'
    out.write_text(f'''<misterromdescription>
    <name>Firefox</name>
    <region>World</region>
    <homebrew>no</homebrew>
    <bootleg>no</bootleg>
    <version></version>
    <alternative></alternative>
    <platform>Atari Firefox</platform>
    <series></series>
    <year>1984</year>
    <manufacturer>Atari Games</manufacturer>
    <category>LaserDisc</category>

    <setname>firefox</setname>
    <rbf>Firefox</rbf>
    <about></about>

    <resolution>15kHz</resolution>
    <rotation>horizontal</rotation>
    <flip>no</flip>

    <players>1</players>
    <joystick></joystick>
    <special_controls>yoke</special_controls>
    <num_buttons>4</num_buttons>
    <buttons names="Left Fire,Right Fire,Left Thumb,Right Thumb,Coin,Coin 2,Aux Coin" default="A,B,X,Y,Select,Start,L"/>

    <switches default="00,00">
{dips}
    </switches>

    <!-- ROMs and disc in one file: tools/ff/pack_tar.py. -->
    <file type="s" index="0" delay="1" root="games" path="Firefox/Firefox (1984).tar"/>

    <!-- The board's own memory: scores and bookkeeping. -->
    <nvram index="4" size="256"/>

    <remark>Atari Firefox - Philips 22VP931 - 68B09E, 6502A</remark>
    <mratimestamp>20261226000000</mratimestamp>
</misterromdescription>
''', encoding='utf-8', newline='\n')
    print('PASS', out.name)


if __name__ == '__main__':
    main()

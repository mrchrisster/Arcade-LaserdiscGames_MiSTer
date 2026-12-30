#!/usr/bin/env python3
"""
Generate MiSTer CHD .mra launchers from releases/*.mra templates.

Replaces <rbf>LaserdiscGames</rbf> with <rbf>LaserdiscGamesCHD</rbf>,
prefixes <name> and output filename with 'CHD ' (or custom --prefix),
and omits any .tar <file type="s" .../> mount lines.
"""
import argparse
import os
import re
import sys

GAMES = [
    ("Dragon's Lair.mra", "Dragon's Lair (1983).mra", None),
    ("_alternatives/_Dragon's Lair/Dragon's Lair (Enhanced).mra", "Dragon's Lair Enhanced.mra", "dlairenh"),
    ("Space Ace.mra", "Space Ace (1983).mra", None),
    ("Super Don Quix-ote.mra", "Super Don Quix-ote (1984).mra", None),
    ("Interstellar.mra", "Interstellar (1983).mra", None),
    ("Inter Stellar - Zangus.mra", "Inter Stellar - Zangus (1984).mra", "istellar2"),
    ("Astron Belt.mra", "Astron Belt (1983).mra", None),
    ("Galaxy Ranger.mra", "Galaxy Ranger (1983).mra", None),
    ("Badlands.mra", "Badlands (1984).mra", None),
    ("Esh's Aurunmilla.mra", "Esh's Aurunmilla (1984).mra", None),
    ("Cliff Hanger.mra", "Cliff Hanger (1983).mra", None),
    ("Dragon's Lair II - Time Warp.mra", "Dragon's Lair II - Time Warp (1991).mra", None),
    ("Road Blaster.mra", "Road Blaster (1985).mra", None),
    ("Bega's Battle.mra", "Bega's Battle (1983).mra", None),
    ("Thayer's Quest.mra", "Thayer's Quest (1984).mra", None),
    ("GP World.mra", "GP World (1984).mra", None),
    ("M.A.C.H. 3.mra", "M.A.C.H. 3 (1983).mra", None),
    ("Cobra Command.mra", "Cobra Command (1984).mra", None),
    ("Us Vs Them.mra", "Us Vs Them (1984).mra", None),
]

EXTRA_MRAS = [
    (
        "Dragon's Lair Enhanced v2.1.mra",
        """<misterromdescription>
    <name>{prefix}Dragon's Lair Enhanced v2.1</name>
    <region>US</region>
    <homebrew>no</homebrew>
    <bootleg>no</bootleg>
    <version>v2.1</version>
    <series>Dragon's Lair</series>
    <year>2005</year>
    <manufacturer>Cinematronics / DLP</manufacturer>
    <category>LaserDisc</category>

    <setname same_dir="1">dle21</setname>
    <parent>dlair</parent>
    <rbf>LaserdiscGamesCHD</rbf>

    <resolution>15kHz</resolution>
    <rotation>horizontal</rotation>
    <flip>no</flip>

    <players>1</players>
    <joystick>4-way</joystick>
    <num_buttons>1</num_buttons>
    <buttons names="Sword,-,-,-,Coin,Start 1P,Start 2P,Pause" default="A,Select,Start,R,L"/>

    <switches default="23,C8">
        <dip bits="15"   name="Game Mode"          ids="Prototype (LE Disc),Standard"/>
        <dip bits="12"   name="Attract Narrator"   ids="On,Off"/>
        <dip bits="8,9"  name="Attract Sound"      ids="Always On,Every 8th,Off,Off"/>
        <dip bits="0,1"  name="Coinage"            ids="2C/1C,4C/1C,3C/1C,1C/1C"/>
        <dip bits="4"    name="Free Play"          ids="Off,On"/>
        <dip bits="5"    name="Lives"              ids="3,5"/>
        <dip bits="10"   name="Unlimited Dirks"    ids="Off,On"/>
        <dip bits="6,13" name="Pay As You Go"      ids="End When Won,Loop When Won,Continue 2/3,Continue 2x"/>
        <dip bits="3"    name="Engineering Mode"   ids="Off,On"/>
        <dip bits="7"    name="Diagnostics"        ids="Off,On"/>
        <dip bits="11"   name="LD Player"          ids="LD-PR7820,LD-V1000"/>
    </switches>

    <rom index="1">
        <part>00 01 04</part>
    </rom>

    <rom index="0" md5="none" zip="dle21.zip">
        <part crc="4f8af481" name="DLE21_U1.BIN"/>
        <part crc="5fca04c5" name="DLE21_U2.BIN"/>
        <part crc="c14f36b3" name="DLE21_U3.BIN"/>
        <part repeat="8192">FF</part>
    </rom>

    <rom index="5" md5="none" zip="ldv1000.zip">
        <part crc="31ec4687" name="z03_1001_vyw-053_v1-0.bin"/>
    </rom>

    <remark>Dragon's Lair Enhancement ROM Set v2.1 (supports Standard &amp; Prototype LE disc modes)</remark>
</misterromdescription>
""",
    ),
    (
        "Marbella Vice (1994).mra",
        """<misterromdescription>
    <name>{prefix}Marbella Vice (1994)</name>
    <setname>marbvice</setname>
    <year>1994</year>
    <manufacturer>Picmatic</manufacturer>
    <rbf>LaserdiscGamesCHD</rbf>
    <nvram index="4" size="4096"/>
    <switches default="00,00" base="16"></switches>
    <buttons names="Fire,Reload,-,Options,Coin,Start 1P,Start 2P,Pause" default="A,B,X,Y,R,Start,Select,L"/>
    <rom index="1"><part>0C 00</part></rom>
    <file type="s" index="0" delay="1" root="games" path="LaserdiscGames/Lightgun/Marbella Vice.tar"/>
</misterromdescription>
""",
    ),
]


def convert_mra(src_txt: str, prefix: str, setname_override: str | None) -> str:
    out = re.sub(r"<rbf>[^<]+</rbf>", "<rbf>LaserdiscGamesCHD</rbf>", src_txt)
    out = re.sub(r"<name>([^<]+)</name>", lambda m: f"<name>{prefix}{m.group(1)}</name>", out, count=1)
    if setname_override:
        out = re.sub(
            r'(<setname[^>]*>)[^<]+(</setname>)',
            rf'\1{setname_override}\2',
            out,
            count=1,
        )
    # Strip any .tar mount lines
    out = re.sub(r'\s*<file\s+[^>]*type="s"[^>]*/>\s*\n?', "\n", out)
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--releases", default="releases", help="Path to releases/ directory")
    ap.add_argument("--out", default="releases_chd", help="Output directory for CHD .mra files")
    ap.add_argument("--prefix", default="CHD ", help="Filename and <name> prefix (default: 'CHD ')")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    count = 0
    for rel_src, dst_name, set_ovr in GAMES:
        src_path = os.path.join(args.releases, rel_src)
        if not os.path.isfile(src_path):
            print(f"[skip] missing template: {src_path}", file=sys.stderr)
            continue
        with open(src_path, "r", encoding="utf-8") as f:
            txt = f.read()
        out_txt = convert_mra(txt, args.prefix, set_ovr)
        dst_path = os.path.join(args.out, f"{args.prefix}{dst_name}")
        with open(dst_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(out_txt)
        count += 1
    for dst_name, tmpl in EXTRA_MRAS:
        dst_path = os.path.join(args.out, f"{args.prefix}{dst_name}")
        with open(dst_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(tmpl.format(prefix=args.prefix))
        count += 1
    print(f"Generated {count} CHD .mra launchers in {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Setup for the FreedomFighter and StarRider MiSTer cores. One program for Windows, Mac, Linux and the MiSTer.

On a computer: python ff_starrider_setup.py            looks for the MiSTer's SD card or USB drive
               python ff_starrider_setup.py --sd E:\\   or name it (also a network share, or /Volumes/MiSTer_Data)
On the MiSTer: run ff_starrider_setup from the Scripts menu. It can pack a film that is already converted (.ffd),
               but not convert one: that takes ffmpeg and a real computer.

For each of the two games it
  1. finds the ROMs, by their checksums, in the .zip files of games/mame (names do not matter),
  2. finds the film and converts it to the core's disc format,
  3. packs both into one .tar (the core reads one file per game),
  4. puts the launcher into _Arcade/_Laserdisc Games.
Running it again does only what is new. To make a game again, delete its .tar.

What it looks for in games/LaserdiscGames, games/Laser, games/FreedomFighter and games/StarRider:
  Freedom Fighter   ffr.m2v and ffr.ogg (the Daphne set)
  Star Rider        starrider.chd (MAME's film; needs chdman and 28 GB of temporary space), or the .avi made from it
Needs Python 3.7 or newer and ffmpeg 5.1 or newer. chdman comes with MAME. Both may lie next to this file.
"""
import argparse, os, shutil, subprocess, sys, tempfile, zipfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ON_MISTER = os.path.isdir("/media/fat") and os.path.exists("/media/fat/MiSTer")
TOOLS = next((d for d in (os.path.join(HERE, "ff_starrider_tools"), os.path.join(HERE, "..", "..", "tools"))
              if os.path.isfile(os.path.join(d, "ff", "pack_tar.py"))), None)
GB = 1 << 30
SLOT = 0x18000          # bytes per picture in a converted film; films of older versions of the cores had half of it

# Index 0 of each core: (file name, CRC), or (None, number of fill bytes). See ARCHITECTURE.md and docs/StarRider.md.
PROMS = [("SRPRU74.BIN", 0x362ec0f9), (None, 0x200), ("SRPRU10.BIN", 0x917e35ca), ("SRPRU11.BIN", 0x917e35ca), ("SRPRU114.BIN", 0x27a6d555), (None, 0x13E0)]
FF_ROMS = [("FFCPUU08.BIN", 0x652b60e2), ("FFCPUU52.BIN", 0x8ff51efd)] + PROMS + [
    ("FFPIFU03.BIN", 0x7f0350f0), ("FFSNDU08.BIN", 0x4de2c0bc), ("FFSNDU09.BIN", 0x78afd704), ("FFSNDU10.BIN", 0xa332ccac),
    ("FFSNDU11.BIN", 0xc6f541b3), ("at-6-1_a.bin", 0xe11b3c8d), (None, 0x3800), ("FFROMU04.BIN", 0x48a89179), (None, 0x4000),
    ("FFROMU05.BIN", 0x9df6eb3e), ("FFROMU20.BIN", 0x67a50c45), ("FFROMU06.BIN", 0xd25e094e), ("FFROMU21.BIN", 0x6de09f5e),
    ("FFROMU07.BIN", 0x777150ec), ("FFROMU22.BIN", 0xea325cd0), ("FFROMU08.BIN", 0xab54d286), ("FFROMU23.BIN", 0xdd5d14fd),
    ("FFROMU09.BIN", 0xe5d281bd), ("FFROMU24.BIN", 0x8a5616b9), ("FFROMU10.BIN", 0x7140a46c), ("FFROMU25.BIN", 0x7e1d057c),
    ("FFROMU15.BIN", 0x6205dca7), ("FFROMU30.BIN", 0xe8c6e0ea)]
SR_ROMS = [(None, 0x4000), ("CPU35U52.bin", 0x9c9a50bb)] + PROMS + [
    ("PIF26U3.bin", 0x2afef78c), (None, 0x11000), ("SND27U11.bin", 0xffacb56d), (None, 0x4000),
    ("ROM1U4.bin", 0x9655db83), ("ROM2U19.bin", 0x8903afe2), ("ROM3U5.bin", 0xac1bdd83), ("ROM4U20.bin", 0x3bef2dc3),
    ("ROM5U6.bin", 0x18470b9c), ("ROM6U21.bin", 0x3d345e8b), ("ROM7U7.bin", 0xc2f624db), ("ROM8U22.bin", 0x089cc4dd),
    ("ROM9U8.bin", 0x360938be), ("ROM10U23.bin", 0x2fc10697), ("ROM11U9.bin", 0x665a4b07), ("ROM12U24.bin", 0xe117c9b3),
    ("ROM13U10.bin", 0x3e8cdea4), ("ROM14U25.bin", 0xd8260022), ("ROM15U11.bin", 0xbac9b2b4), ("ROM16U26.bin", 0x111e2f28),
    ("ROM17U12.bin", 0xeb5f96dd), ("ROM18U27.bin", 0xb87eeeee), ("ROM19U13.bin", 0x67ffe21b), ("ROM25U46.bin", 0x2812097e),
    ("CPU34U45.bin", 0x5b0b9a26), ("CPU30U8.bin", 0x934d98c0), ("CPU32U26.bin", 0xb0ed1ed4), ("CPU31U15.bin", 0x69dcb5af), (None, 4)]
SR_CHD_SHA1 = "b9441a585161f2d867ec44d21d65c7f458d7c61c"

GAMES = {
    "ff": dict(title="Freedom Fighter", core="FreedomFighter", tar="Freedom Fighter (1987).tar", ffd="FreedomFighter.ffd", roms=FF_ROMS, size=0x60000,
               frames=40284, zips="ffr_conv.zip, ffr_player.zip and starrider.zip (its PROMs are used too)", film="ffr.m2v and ffr.ogg"),
    "sr": dict(title="Star Rider", core="StarRider", tar="Star Rider.tar", ffd="StarRider.ffd", roms=SR_ROMS, size=0x7C004,
               frames=31963, zips="starrider.zip", film="starrider.chd"),
}


class Stop(Exception):
    """A game cannot be set up; the text says why."""


def say(msg=""):
    print(msg, flush=True)

def human(n):
    return "%.1f GB" % (n / GB) if n >= GB else "%.0f MB" % (n / (1 << 20))

def tool(name, given=None):
    """ffmpeg or chdman: named by option, next to this file, or in the PATH."""
    if given:
        if os.path.isfile(given):
            return os.path.abspath(given)
        raise Stop("%s is not there" % given)
    for n in (name + ".exe", name):
        p = os.path.join(HERE, n)
        if os.path.isfile(p):
            return p
    return shutil.which(name)

def room(folder, need, what):
    free = shutil.disk_usage(folder).free
    if free < need:
        raise Stop("not enough free space in %s for %s: %s needed, %s free" % (folder, what, human(need), human(free)))

def work_folder(need, given, others):
    """A temporary folder on the first drive with enough room."""
    for d in [given] if given else [tempfile.gettempdir()] + others:
        try:
            if shutil.disk_usage(d).free >= need:
                return tempfile.mkdtemp(prefix="ff_starrider-", dir=d)
        except OSError:
            pass
    raise Stop("%s of temporary space are needed to convert the film. Name a folder on a drive with room: --temp DIR" % human(need))

# ---- finding things --------------------------------------------------------------------------
def files_in(folders):
    """Every file in the folders and one level below."""
    out, seen = [], set()
    for d in folders:
        for root, dirs, names in os.walk(d):
            if os.path.relpath(root, d) != ".":
                del dirs[:]
            dirs[:] = sorted(x for x in dirs if not x.startswith("."))
            for n in sorted(names):
                p = os.path.abspath(os.path.join(root, n))
                if not n.startswith(".") and p not in seen:
                    seen.add(p)
                    out.append(p)
    return out

def find_roms(files):
    """{crc: (zip, member) or (file, None)} of every ROM the two games need."""
    need = {c for g in GAMES.values() for n, c in g["roms"] if n}
    got = {}
    for p in files:
        if p.lower().endswith(".zip"):
            try:
                with zipfile.ZipFile(p) as z:
                    for i in z.infolist():
                        if i.CRC in need:
                            got.setdefault(i.CRC, (p, i.filename))
            except (zipfile.BadZipFile, OSError):
                say("note: %s is not a readable zip" % p)
        elif p.lower().endswith(".bin") and os.path.getsize(p) <= 0x4000:
            with open(p, "rb") as f:
                c = zlib.crc32(f.read())
            if c in need:
                got.setdefault(c, (p, None))
    return got

def read_rom(where, crc):
    path, member = where
    if member is None:
        with open(path, "rb") as f:
            d = f.read()
    else:
        with zipfile.ZipFile(path) as z:
            d = z.read(member)
    if zlib.crc32(d) != crc:
        raise Stop("%s is damaged" % path)
    return d

def build_roms(g, got):
    """Index 0 and the zips it came from."""
    missing = [n for n, c in g["roms"] if n and c not in got]
    if missing:
        raise Stop("%d ROM%s not found: %s%s\n    Copy %s to games/mame." % (len(missing), " was" if len(missing) == 1 else "s were",
                   ", ".join(missing[:4]), " ..." if len(missing) > 4 else "", g["zips"]))
    img = b"".join(read_rom(got[c], c) if n else b"\xff" * c for n, c in g["roms"])
    if len(img) != g["size"]:
        raise Stop("the ROMs have an unexpected size")
    zips = {got[c][0] for n, c in g["roms"] if n and got[c][1] is not None}
    return img, sorted(zips, key=lambda p: os.path.basename(p).lower())

def ffd_frames(path):
    """The number of pictures in a converted film, 0 if it is not one or is cut off."""
    try:
        with open(path, "rb") as f:
            h = f.read(16)
        n = int.from_bytes(h[8:12], "little")
        return n if h[:8] == b"FFDISC01" and int.from_bytes(h[12:16], "little") == SLOT and os.path.getsize(path) >= (n + 1) * SLOT else 0
    except OSError:
        return 0

def find_film(key, files):
    """('ffd' | 'm2v' | 'chd' | 'avi', path), the best there is, or None."""
    g, by = GAMES[key], {}
    for p in files:
        by.setdefault(os.path.basename(p).lower(), []).append(p)
    for p in by.get(g["ffd"].lower(), []):
        if ffd_frames(p) >= g["frames"]:
            return "ffd", p
        say("    note: %s is not a complete film for this version of the core" % p)
    if key == "ff":
        for p in by.get("ffr.m2v", []):
            if os.path.isfile(p[:-4] + ".ogg"):
                return "m2v", p
            say("    note: %s has no ffr.ogg (the sound) next to it" % p)
        return None
    for p in by.get("starrider.chd", []):
        return "chd", p
    for n in sorted(by):
        if n.endswith(".avi") and "star" in n and "rider" in n:
            return "avi", by[n][0]
    return None

# ---- converting ------------------------------------------------------------------------------
def convert(key, kind, film, got, work, a):
    """The film as an .ffd in the work folder."""
    g = GAMES[key]
    if ON_MISTER:
        raise Stop("the film must be converted on a computer first. Run this program there, on the MiSTer's drive (see its help).")
    ff = tool("ffmpeg", a.ffmpeg)
    if not ff:
        raise Stop("ffmpeg is needed to convert the film. Install it (ffmpeg.org) or put it next to this program.")
    env = dict(os.environ, PATH=os.path.dirname(ff) + os.pathsep + os.environ.get("PATH", ""), PYTHONUNBUFFERED="1")
    if kind == "chd":
        with open(film, "rb") as f:
            head = f.read(124)
        if head[:8] != b"MComprHD":
            raise Stop("%s is not a CHD file" % film)
        if head[84:104].hex() != SR_CHD_SHA1:
            say("    note: this is not the film this program was tested with; the game may find wrong pictures")
        chdman = tool("chdman", a.chdman)
        if not chdman:
            raise Stop("chdman is needed to read starrider.chd. It comes with MAME; put it next to this program or use --chdman.")
        avi = os.path.join(work, "film.avi")
        say("    unpacking the film (24 GB, in %s) ..." % work)
        if subprocess.run([chdman, "extractld", "-i", film, "-o", avi], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            raise Stop("chdman could not read %s; is it complete?" % film)
        film = avi
    out = os.path.join(work, g["ffd"])
    say("    converting the film, this takes a few minutes ...")
    if key == "ff":
        pif = next(c for n, c in FF_ROMS if n == "FFPIFU03.BIN")
        with open(os.path.join(work, "FFPIFU03.BIN"), "wb") as f:
            f.write(read_rom(got[pif], pif))
        cmd = [os.path.join(TOOLS, "ff", "make_disc.py"), film, film[:-4] + ".ogg", work, out]
    else:
        cmd = [os.path.join(TOOLS, "sr", "make_disc.py"), film, out]
    if subprocess.run([sys.executable] + cmd, env=env).returncode:
        raise Stop("the film could not be converted (ffmpeg must be version 5.1 or newer)")
    n = ffd_frames(out)
    if n < g["frames"]:
        raise Stop("the film has only %d of %d pictures; is the file complete?" % (n, g["frames"]))
    if kind == "chd":
        os.remove(film)
    return out

# ---- launchers -------------------------------------------------------------------------------
def launcher(g, arcade, out_dir, dry):
    """Keep the launcher that starts this .tar, under any name; else install ours."""
    ref, old = "%s/%s" % (g["core"], g["tar"]), None
    for root, _, names in os.walk(arcade):
        for n in names:
            if n.lower().endswith(".mra"):
                p = os.path.join(root, n)
                with open(p, encoding="utf-8", errors="replace") as f:
                    t = f.read()
                if "<rbf>%s</rbf>" % g["core"] in t:
                    if ref in t:
                        if os.path.abspath(p).startswith(os.path.abspath(out_dir) + os.sep):
                            return p, "is there"
                    elif os.path.abspath(p).startswith(os.path.abspath(out_dir) + os.sep):
                        old = p
    name = g["title"] + ".mra"
    src = next((p for p in (os.path.join(HERE, name), os.path.join(HERE, "ff_starrider_tools", name), os.path.join(HERE, "..", name),
                            os.path.join(arcade, name)) if os.path.isfile(p) and ref in open(p, encoding="utf-8", errors="replace").read()), None)
    if not src:
        raise Stop("the launcher %s is missing. Copy the core's release files again." % name)
    dst = old or os.path.join(out_dir, name)
    if not dry:
        os.makedirs(out_dir, exist_ok=True)
        shutil.copyfile(src, dst)
    return dst, "updated" if old else "installed"

# ---- main ------------------------------------------------------------------------------------
def find_sd():
    """On a computer: the MiSTer's SD card or USB drive (it has an _Arcade folder), or ask for it."""
    if os.name == "nt":
        roots = ["%s:\\" % c for c in "DEFGHIJKLMNOPQRSTUVWXYZ"]
    else:
        me = os.environ.get("USER", "-")
        roots = [os.path.join(b, x) for b in ("/Volumes", "/mnt", "/media", "/media/" + me, "/run/media/" + me)
                 if os.path.isdir(b) for x in sorted(os.listdir(b))]
    hits = [r for r in roots if os.path.isdir(os.path.join(r, "_Arcade"))]
    if len(hits) == 1:
        say("MiSTer drive: " + hits[0])
        return hits[0]
    say("More than one drive has an _Arcade folder: " + ", ".join(hits) if hits else "No drive with an _Arcade folder found.")
    if not sys.stdin or not sys.stdin.isatty():
        say("Name it with --sd, for example: python ff_starrider_setup.py --sd E:\\")
        return None
    say("Type the MiSTer's drive or network folder, for example E:\\ or \\\\MiSTer\\sdcard or /Volumes/MiSTer_Data")
    try:
        p = input("> ").strip().strip('"')
    except EOFError:
        return None
    if p and os.path.isdir(os.path.join(p, "_Arcade")):
        return p
    say("There is no _Arcade folder in %s" % (p or "that"))
    return None

def setup(key, a, sd, files, got, packer):
    g = GAMES[key]
    arcade = os.path.join(sd, "_Arcade")
    folder = os.path.join(sd, "games", g["core"])
    tar = os.path.join(folder, g["tar"])
    state = "ready"
    if os.path.isfile(tar):
        try:
            packer.check(tar, g["size"])
        except (OSError, ValueError) as e:
            raise Stop("%s cannot be used: %s. Delete it and run this again." % (tar, e))
        say("    %s is already packed" % g["tar"])
    else:
        roms, zips = build_roms(g, got)
        say("    ROMs: complete, from %s" % (", ".join(os.path.basename(z) for z in zips) or "single files"))
        film = find_film(key, files)
        if not film:
            raise Stop("no film found. Put %s into games/LaserdiscGames, or name its folder with --games." % g["film"])
        kind, path = film
        say("    film: %s (%s)" % (path, human(os.path.getsize(path))))
        if a.dry_run:
            if kind != "ffd":
                if ON_MISTER:
                    raise Stop("the film must be converted on a computer first")
                for t, given in [("ffmpeg", a.ffmpeg)] + ([("chdman", a.chdman)] if kind == "chd" else []):
                    if not tool(t, given):
                        raise Stop("%s is needed to convert the film" % t)
            say("    would %s %s" % ("pack" if kind == "ffd" else "convert the film and pack", tar))
            state = "can be packed"
        else:
            os.makedirs(folder, exist_ok=True)
            room(folder, g["frames"] * SLOT + (64 << 20), g["tar"])
            work = None
            try:
                if kind != "ffd":
                    work = work_folder((28 if kind == "chd" else 5) * GB, a.temp, [os.path.dirname(path), folder])
                    path = convert(key, kind, path, got, work, a)
                say("    packing %s ..." % g["tar"])
                packer.pack(tar, roms, path, zips, lambda pct: say("    %3d%%" % pct))
            finally:
                if work:
                    shutil.rmtree(work, ignore_errors=True)
    mra, what = launcher(g, arcade, os.path.join(arcade, "_Laserdisc Games"), a.dry_run)
    say("    launcher %s: %s" % (("would be " if a.dry_run and what != "is there" else "") + what, os.path.relpath(mra, sd).replace("\\", "/")))
    cores = os.path.join(arcade, "cores")
    if not os.path.isdir(cores) or not any(n.startswith(g["core"]) and n.lower().endswith(".rbf") for n in os.listdir(cores)):
        raise Stop("the core %s_*.rbf is missing in _Arcade/cores. Copy it from the release." % g["core"])
    return state

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sd", help="the MiSTer's SD card, USB drive or network folder")
    ap.add_argument("--games", action="append", metavar="DIR", help="also look for films and ROMs in this folder (may be given more than once)")
    ap.add_argument("--only", choices=sorted(GAMES), help="ff = Freedom Fighter, sr = Star Rider")
    ap.add_argument("--temp", metavar="DIR", help="folder for temporary files (default: the first drive with enough room)")
    ap.add_argument("--ffmpeg", help="path of ffmpeg")
    ap.add_argument("--chdman", help="path of chdman")
    ap.add_argument("--dry-run", action="store_true", help="check and report only, write nothing")
    a = ap.parse_args()
    if not TOOLS:
        say("The folder ff_starrider_tools is missing. Copy it from the release, next to this program.")
        return 1
    sys.path.insert(0, os.path.join(TOOLS, "ff"))
    import pack_tar as packer
    for d in (a.games or []) + ([a.temp] if a.temp else []):
        if not os.path.isdir(d):
            say("There is no folder %s" % d)
            return 1
    sd = a.sd or ("/media/fat" if ON_MISTER else find_sd())
    if not sd:
        return 1
    if not os.path.isdir(os.path.join(sd, "_Arcade")):
        say("There is no _Arcade folder in %s" % sd)
        return 1
    say("Freedom Fighter and Star Rider setup")
    say("====================================")
    bases = [sd] + (["/media/usb%d" % i for i in range(8)] if ON_MISTER else [])
    scan = (a.games or []) + [os.path.join(b, "games", n) for b in bases for n in ("LaserdiscGames", "Laser", "FreedomFighter", "StarRider", "mame")]
    files = files_in([d for d in scan if os.path.isdir(d)])
    got = find_roms(files)
    result = {}
    for key in ([a.only] if a.only else ["ff", "sr"]):
        say()
        say(GAMES[key]["title"])
        try:
            result[key] = setup(key, a, sd, files, got, packer)
        except (Stop, OSError, ValueError, zipfile.BadZipFile) as e:
            result[key] = None
            say("    NOT READY: %s" % e)
    say()
    for key, r in result.items():
        say("%-16s %s" % (GAMES[key]["title"], r or "NOT READY, see above"))
    if "ready" in result.values() and not a.dry_run:
        say("Start the games from Arcade > _Laserdisc Games.")
    return 0 if any(result.values()) else 1


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="replace")
    code = main()
    if not ON_MISTER and len(sys.argv) == 1 and sys.stdin and sys.stdin.isatty():
        try:
            input("Press Enter to close.")              # started with a double click
        except EOFError:
            pass
    sys.exit(code)

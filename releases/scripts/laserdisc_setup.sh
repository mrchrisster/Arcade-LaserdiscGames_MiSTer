#!/bin/bash
# Laserdisc Games setup for the LaserdiscGames MiSTer core.
#
# Drop your Daphne game folders into games/LaserdiscGames on the SD card (or a USB drive),
# then run this from the MiSTer Scripts menu. For each game it finds, it
#   1. checks the video will play on the core,
#   2. packs the folder into one uncompressed .tar next to it (the core reads one file per game),
#   3. writes a ready-to-play launcher to _Arcade/_Laserdisc Games/.
# Running it again only does the games that are new or changed.
#
# Settings (or pass the matching option, see --help):
QUICK_BOOT=yes        # yes = Dragon's Lair and Space Ace skip their 30 s start-up wait
DELETE_SOURCE=no      # yes = delete each game folder after its .tar is packed and checked
#
# On a PC (Linux/macOS, Python 3) point it at the SD card instead:
#   bash laserdisc_setup.sh --sd /Volumes/MiSTer_Data

export LD_QUICK_BOOT="$QUICK_BOOT" LD_DELETE_SOURCE="$DELETE_SOURCE" LD_SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 -u -c "$(sed -n '/^#__PYTHON__$/,$p' "$0")" "$@"
exit 1

#__PYTHON__
import argparse, array, os, re, shutil, subprocess, sys, tempfile, wave, xml.etree.ElementTree as ET, zipfile, zlib

# ---- games the core can play: setname -> (title, detection patterns) -------------------------
# Patterns are matched (case-insensitive) against the folder name, the framefile name and the
# clip names. Dragon's Lair II is tested before Dragon's Lair so "dl2..." never counts as DL.
GAMES = [
    ("dlair2",   "Dragon's Lair II - Time Warp", [r"dl2", r"lair ?2", r"lair ?ii", r"time ?warp"]),
    ("dlair",    "Dragon's Lair",                [r"^dls\d", r"dl-?slates", r"lair", r"^dle\d"]),
    ("spaceace", "Space Ace",                    [r"^spa\d", r"space ?ace", r"^ace", r"^sae?\d"]),
    ("thayers",  "Thayer's Quest",               [r"thayer", r"^tq"]),
    ("cliffhgr", "Cliff Hanger",                 [r"cliff", r"^ch\d", r"^ch$"]),
    ("superdq",  "Super Don Quix-ote",           [r"superd", r"^sdq", r"quix"]),
    ("mach3",    "M.A.C.H. 3",                   [r"mach ?3", r"^m\.a\.c\.h"]),
    ("cobram3",  "Cobra Command (M.A.C.H. 3 Hardware)", [r"cobra"]),
    ("usvsthem", "Us Vs Them",                   [r"^uvt", r"us ?vs?\.? ?them"]),
    ("gpworld",  "GP World",                     [r"gp ?world", r"^gpw"]),
    ("astronp",  "Astron Belt",                  [r"astron"]),
    ("rblaster", "Road Blaster",                 [r"road[ _]?blaster"]),
    ("konblands", "Badlands",                    [r"badlands"]),
    ("esh",      "Esh's Aurunmilla",             [r"^esh", r"aurun"]),
    # Singe games (American Laser Games, RDG2010's "ALG Collection for SINGE"): Lua scripts
    # drive the video; the core runs them with its Singe engine.
    ("maddog2",  "Mad Dog II - The Lost Gold",   [r"mad ?dog ?(2|ii)"]),
    ("maddog",   "Mad Dog McCree",               [r"mad ?dog(?! ?(2|ii))"]),
    ("crimep2",  "Crime Patrol 2 - Drug Wars",   [r"drug ?wars", r"crime ?patrol ?(2|ii)"]),
    ("crimepat", "Crime Patrol",                 [r"crime ?patrol(?! ?(2|ii))"]),
    ("lastbh",   "The Last Bounty Hunter",       [r"bounty ?hunter", r"^lbh"]),
    ("spacepir", "Space Pirates",                [r"space ?pirates?"]),
    ("wsjr",     "Who Shot Johnny Rock?",        [r"johnny ?rock", r"^wsjr"]),
]
TITLES = {g[0]: g[1] for g in GAMES}
SINGE = {"maddog", "maddog2", "crimepat", "crimep2", "lastbh", "spacepir", "wsjr"}

# Files a game needs besides its video, packed into its .tar: setname -> [(member, size, crc32,
# what is lost without it)]. Taken from the game folder, else from a zip of that name in
# games/mame or the games folder (Daphne's ROM zip for the game carries it).
EXTRA = {
    "mach3": [("m3target.bin", 971776, 0xa2a9f8e5,
               "the game's target data (on the real disc it is in the audio track). Without it the "
               "attract mode plays, but after a coin the game stops at the CHECKLIST screen")],
}

# GP World's race sound effects. The cabinet's sound board is discrete analog and no recording of it
# is known; Hypseus plays its own samples instead, and the core (20261217a on) does the same with
# gpwsound.bin. The core's releases/gpworld has it ready-made (from Hypseus's samples, GPL-3); it is
# also rebuilt here from Hypseus's .wav files when they are in games/LaserdiscGames/sound (or the GP
# World game folder). Order = the core's sample numbers.
GPW_SOUNDS = ["gp_engine1.wav", "gp_engine2.wav", "gp_crash.wav", "gp_count.wav", "gp_signal.wav",
              "dl_credit.wav", "dl2_bad.wav", "gp_tires.wav", "gr_alarm4.wav", "gp_roar.wav"]
GPW_RATE = 22050

def wav_to_s8(path):
    """A PCM .wav as 8-bit signed mono at GPW_RATE (bytes), or None."""
    try:
        w = wave.open(path, "rb")
        ch, sw, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
        w.close()
    except (OSError, EOFError, wave.Error):
        return None
    if sw == 2:
        a = array.array("h"); a.frombytes(raw[:len(raw) // 2 * 2])
        if sys.byteorder == "big":
            a.byteswap()
    elif sw == 1:
        a = array.array("h", ((b - 128) << 8 for b in raw))
    else:
        return None
    if ch > 1:
        a = array.array("h", (sum(a[i:i + ch]) // ch for i in range(0, len(a) - ch + 1, ch)))
    out = bytearray()
    step, pos = rate / GPW_RATE, 0.0
    while int(pos) < len(a):
        i = int(pos)
        j = min(len(a), max(i + 1, int(pos + step)))
        v = sum(a[i:j]) // (j - i)              # average over the step (simple low-pass)
        v = (v + 128) >> 8
        out.append(max(-128, min(127, v)) & 0xFF)
        pos += step
    return bytes(out[:65535])

def gpw_sound_bin(idx, dirs):
    """-> (gpwsound.bin bytes or None, names of the .wav files not found)."""
    # games/LaserdiscGames/sound wherever the game itself is (games/Laser, a USB drive, ...)
    dirs = list(dirs) + [os.path.join(os.path.dirname(os.path.normpath(d)), "LaserdiscGames") for d in dirs]
    where = [os.path.join(d, "sound") for d in dirs] + dirs
    found = {}
    for name in GPW_SOUNDS:
        p = (idx or {}).get(name)
        if not p:
            p = next((os.path.join(d, f) for d in where if os.path.isdir(d)
                      for f in os.listdir(d) if f.lower() == name), None)
        if p:
            found[name] = wav_to_s8(p)
    if not any(found.get(n) for n in GPW_SOUNDS if n.startswith("gp_")):
        return None, GPW_SOUNDS
    hdr, data = bytearray(b"GPWS"), bytearray()
    off = 4 + 4 * len(GPW_SOUNDS)
    for name in GPW_SOUNDS:
        pcm = found.get(name) or b""
        hdr += (off // 4).to_bytes(2, "little") + len(pcm).to_bytes(2, "little")
        pcm += b"\0" * ((-len(pcm)) % 4)
        data += pcm
        off += len(pcm)
    return (bytes(hdr + data) if off <= 0x40000 else None), [n for n in GPW_SOUNDS if not found.get(n)]

def gpw_sound_bundled(dirs):
    """The ready-made gpwsound.bin from the core's releases/gpworld, used when no .wav files are found."""
    here = os.environ.get("LD_SCRIPT_DIR", ".")
    dirs = list(dirs) + [os.path.join(os.path.dirname(os.path.normpath(d)), "LaserdiscGames") for d in dirs]
    for d in [here, os.path.join(here, "gpworld"), os.path.join(os.path.dirname(here), "gpworld")] + \
             [os.path.join(d, "gpworld") for d in dirs] + dirs:
        p = os.path.join(d, "gpwsound.bin")
        try:
            with open(p, "rb") as f:
                b = f.read(0x40001)
        except OSError:
            continue
        if b[:4] == b"GPWS" and 4 + 4 * len(GPW_SOUNDS) <= len(b) <= 0x40000:
            return b
    return None

# Games that must run the LD-V1000 HLE rather than the player's real firmware, whatever the OSD
# "LD-V1000 Player" says. The launcher carries it in <rom index="1">, byte 2, bit 2 (core 20261215i on).
# GP World sends the undocumented command 0xF2 at boot and holds it until the player drops READY. The real
# firmware takes F2 as a mode in which READY never drops, so the game stopped before its coin check. (Astron
# Belt does the same; the core answers F2 for it, see docs/astron_belt_f2.md. Not yet tried with GP World.)
LDV_HLE = {"gpworld"}

def set_ldv_hle(txt):
    m = re.search(r'(<rom index="1"[^>]*>\s*<part>)([0-9A-Fa-f ]+)(</part>)', txt)
    if not m:
        return txt
    b = [int(x, 16) for x in m.group(2).split()]
    b += [0] * (3 - len(b))
    b[2] |= 0x04
    return txt[:m.start(2)] + " ".join("%02X" % x for x in b) + txt[m.end(2):]

# Quick boot: shorten the ROM's two start-up waits (both LD A,0F0h / CALL wait). The first is a
# plain delay (0 = skip). The second lets the laserdisc player get ready; 0 is too short (the
# player drops the first search digits), 30h (~2.3 s) is enough. Only applied when the launcher
# uses this exact ROM and the bytes in the user's zip are the expected 0F0h.
QUICK_BOOT = {
    "dlair":    {"crc": "f5ea3b9d", "file": "dl_f2_u1.bin", "patches": [(0x121b, 0x00), (0x1235, 0x30)]},
    "spaceace": {"crc": "427522d0", "file": "sa_a3_u1.bin", "patches": [(0x121b, 0x00), (0x123a, 0x30)]},
}

# Limits of the core (fw/tar_vldp.c, rtl/mpeg2): MPEG-2 main level, 32-bit offsets.
MAX_W, MAX_H = 720, 576
MAX_TAR = 4 * 1024**3 - 1
MAX_MEMBERS, MAX_SEGS = 1024, 512
MAX_NAME = 50          # the core keeps 56 chars of a clip name before swapping the extension
FPS = {1: "23.976", 2: "24", 3: "25", 4: "29.97", 5: "30", 6: "50", 7: "59.94", 8: "60"}

def human(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return ("%.1f %s" % (n, u)) if u != "B" else "%d B" % n
        n /= 1024.0

def say(msg=""):
    print(msg, flush=True)

# ---- framefile -------------------------------------------------------------------------------
def parse_framefile_text(text):
    out = []
    for line in text.splitlines():
        t = line.strip().split(None, 1)
        if len(t) < 2 or not re.fullmatch(r"-?\d+", t[0]):
            continue
        name = re.split(r"[\\/]", t[1].strip())[-1]
        if name.lower().endswith(".m2v"):
            out.append((int(t[0]), name))
    return out

def parse_framefile(path):
    """Daphne framefile -> [(frame, clip name)]. The first line may be a folder path."""
    try:
        with open(path, "r", errors="replace") as f:
            return parse_framefile_text(f.read(1 << 20))
    except OSError:
        return []

def index_files(folder):
    """lower-case basename -> full path, for every file under the game folder."""
    idx = {}
    for root, dirs, files in os.walk(folder):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for f in files:
            if not f.startswith("._"):
                idx.setdefault(f.lower(), os.path.join(root, f))
    return idx

def find_framefile(folder, idx):
    best = None
    for low, path in idx.items():
        if not low.endswith(".txt"):
            continue
        entries = parse_framefile(path)
        found = sum(1 for _, n in entries if n.lower() in idx)
        if found and (best is None or found > best[2]):
            best = (path, entries, found)
    return best

# ---- video check -----------------------------------------------------------------------------
def m2v_info(path):
    with open(path, "rb") as f:
        buf = f.read(65536)
    i = buf.find(b"\x00\x00\x01\xb3")
    if i < 0 or i + 8 > len(buf):
        return None
    b = buf[i + 4:i + 8]
    return ((b[0] << 4) | (b[1] >> 4), ((b[1] & 0xF) << 8) | b[2], b[3] & 0xF)

# ---- zip files -------------------------------------------------------------------------------
def zip_prepare(zpath, dest, dry):
    """Look inside a game .zip. Unpack only what the framefile needs into folder `dest`.
    -> (summary, problems). Checks the video before unpacking anything big."""
    try:
        zf = zipfile.ZipFile(zpath)
    except (OSError, zipfile.BadZipFile) as e:
        return None, ["cannot read the zip (%s)" % e]
    with zf:
        files = {}
        for i in zf.infolist():
            b = os.path.basename(i.filename)
            if i.is_dir() or not b or b.startswith("._") or "__MACOSX" in i.filename:
                continue
            files.setdefault(b.lower(), i)
        best = None
        for low, i in files.items():
            if low.endswith(".txt") and i.file_size < (1 << 20):
                entries = parse_framefile_text(zf.read(i).decode("latin-1"))
                found = sum(1 for _, n in entries if n.lower() in files)
                if found and (best is None or found > best[2]):
                    best = (i, entries, found)
        if not best:
            return None, ["no Daphne framefile (.txt) listing the video clips inside the zip"]
        ffinfo, entries, _ = best
        need, clips = [ffinfo], []
        for _, clip in entries:
            low = clip.lower()
            if low in files and low not in [c.lower() for c in clips]:
                clips.append(clip)
        for clip in clips:
            stem = clip[:-4].lower()
            for cand in (clip.lower(), stem + ".ogg", clip.lower() + ".dat", stem + ".dat"):
                if cand in files and files[cand] not in need:
                    need.append(files[cand])
        for clip in clips:                                      # video check, before any unpacking
            with zf.open(files[clip.lower()]) as f:
                head = f.read(65536)
            j = head.find(b"\x00\x00\x01\xb3")
            if j < 0 or j + 8 > len(head):
                return None, ["%s is not an MPEG video stream" % clip]
            w = (head[j + 4] << 4) | (head[j + 5] >> 4)
            h = ((head[j + 5] & 15) << 8) | head[j + 6]
            if w > MAX_W or h > MAX_H:
                return None, ["video is %dx%d (%s); the core plays up to %dx%d. Use a standard-definition "
                              "(e.g. 720x480) Daphne set, or shrink this one on a PC with convert_hd_set.py" % (w, h, clip, MAX_W, MAX_H)]
        total = sum(i.file_size for i in need)
        summary = dict(clips=len(clips), size=total)
        if dry:
            return summary, []
        free = shutil.disk_usage(os.path.dirname(dest)).free
        if free < 2 * total + (64 << 20):
            return None, ["not enough free space: unpacking needs %s, plus the same again for the packed game "
                          "(%s free). Free some space or run this on a PC" % (human(total), human(free))]
        os.makedirs(dest, exist_ok=True)
        for n, i in enumerate(need):
            tgt = os.path.join(dest, os.path.basename(i.filename))
            with zf.open(i) as src, open(tgt, "wb") as out:
                shutil.copyfileobj(src, out, 1 << 20)
        return summary, []

# ---- game detection --------------------------------------------------------------------------
def detect(folder_name, framefile, clips, singe=None):
    """singe: None = unknown, True = the folder has .singe scripts, False = it has none.
    Singe and arcade games are only matched against their own kind (Mad Dog has a "cliff" level)."""
    if folder_name.lower() in TITLES:                 # folder named after the setname wins
        return folder_name.lower()
    names = [folder_name.lower(), os.path.basename(framefile).lower()] + [c.lower() for c in clips]
    scores = {}
    for key, _, pats in GAMES:
        if singe is not None and (key in SINGE) != singe:
            continue
        s = sum(1 for n in names for p in pats if re.search(p, n))
        if s:
            scores[key] = s
    if not scores:
        return None
    if "dlair2" in scores:                            # any dl2 clip means Dragon's Lair II
        return "dlair2"
    if "maddog2" in scores:
        return "maddog2"
    if "crimep2" in scores:
        return "crimep2"
    top = sorted(scores.items(), key=lambda kv: -kv[1])
    if len(top) > 1 and top[0][1] == top[1][1]:
        return None
    return top[0][0]

# ---- Singe games ---------------------------------------------------------------------------
def singe_entry(idx, framefile):
    """The main .singe script: same name as the framefile, else the one defining onOverlayUpdate."""
    scripts = sorted(k for k in idx if k.endswith(".singe"))
    if not scripts:
        return None
    stem = os.path.splitext(os.path.basename(framefile))[0].lower()
    if stem + ".singe" in scripts:
        return stem + ".singe"
    for k in scripts:
        try:
            with open(idx[k], errors="replace") as f:
                if "function onOverlayUpdate" in f.read():
                    return k
        except OSError:
            pass
    return None

def singe_convert(folder, entry, work):
    """Run convert_singe.py (Pillow, on a PC) to turn the scripts, PNG, TTF and WAV files into the
    engine's singe/ tree under `work`. Returns (members, problem)."""
    here = os.environ.get("LD_SCRIPT_DIR", ".")
    conv = os.path.join(here, "convert_singe.py")
    engine = next((p for p in (os.path.join(here, "singe_engine.bin"),
                               os.path.join(os.path.dirname(folder), "singe_engine.bin")) if os.path.isfile(p)), None)
    if not engine:
        return None, ("Singe games need singe_engine.bin (from the core's releases) next to this script "
                      "or in the games folder")
    if not os.path.isfile(conv):
        return None, "Singe games need convert_singe.py and singe_pure.py next to this script"
    import importlib.util
    if importlib.util.find_spec("PIL") is None and not os.path.isfile(os.path.join(here, "singe_pure.py")):
        return None, "Singe games need singe_pure.py (or Python's Pillow) next to this script"
    r = subprocess.run([sys.executable, conv, folder, work, "--entry", entry],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    if r.returncode != 0:
        tail = (r.stdout.strip().splitlines() or ["no output"])[-1]
        return None, "convert_singe.py failed: " + tail
    members = []
    order = {"manifest.txt": 0, "pal.bin": 1, "spr": 2, "fnt": 3, "snd": 4, "lua": 5}
    for root, _, files in os.walk(os.path.join(work, "singe")):
        for f in files:
            full = os.path.join(root, f)
            rel = os.path.relpath(full, work).replace(os.sep, "/")
            part = rel.split("/")[1]
            members.append((order.get(part, 9), rel, full))
    members.sort()
    out = [("singe/engine.bin", os.path.getsize(engine), engine)]   # the ROM looks for this first
    return out + [(rel, os.path.getsize(full), full) for _, rel, full in members], None

# ---- tar -------------------------------------------------------------------------------------
def ustar_header(name, size, mtime):
    h = bytearray(512)
    def put(off, length, val):
        h[off:off + len(val)] = val
    put(0, 100, name.encode("ascii", "replace")[:99])
    put(100, 8, b"0000644\0")
    put(108, 8, b"0000000\0")
    put(116, 8, b"0000000\0")
    put(124, 12, ("%011o\0" % size).encode())
    put(136, 12, ("%011o\0" % int(mtime)).encode())
    put(148, 8, b"        ")
    h[156] = ord("0")
    put(257, 6, b"ustar\0")
    put(263, 2, b"00")
    put(265, 32, b"root")
    put(297, 32, b"root")
    put(148, 8, ("%06o\0 " % sum(h)).encode())
    return bytes(h)

def tar_size(members):
    return sum(512 + (s + 511) // 512 * 512 for _, s, _ in members) + 1024

def write_tar(dest, members, label):
    tmp = dest + ".part"
    total = tar_size(members)
    done, last = 0, -1
    with open(tmp, "wb") as out:
        for name, size, src in members:
            out.write(ustar_header(name, size, os.path.getmtime(src) if isinstance(src, str) else 0))
            if isinstance(src, bytes):
                out.write(src)
                done += len(src)
            else:
                with open(src, "rb") as f:
                    while True:
                        chunk = f.read(1 << 20)
                        if not chunk:
                            break
                        out.write(chunk)
                        done += len(chunk)
                        pct = done * 100 // total
                        if pct != last and pct % 5 == 0:
                            say("    %s: %3d%%  (%s of %s)" % (label, pct, human(done), human(total)))
                            last = pct
            pad = (-size) % 512
            if pad:
                out.write(b"\0" * pad)
        out.write(b"\0" * 1024)
        out.flush()
        os.fsync(out.fileno())
    if os.path.getsize(tmp) != total:
        os.remove(tmp)
        raise IOError("written size does not match")
    os.replace(tmp, dest)

def read_tar_framefile(path):
    """First .txt member of an existing .tar -> (name, entries, member names)."""
    names, entries, ff = [], [], None
    with open(path, "rb") as f:
        while True:
            h = f.read(512)
            if len(h) < 512 or h == b"\0" * 512:
                break
            name = h[:100].split(b"\0")[0].decode("latin-1")
            size = int(h[124:136].split(b"\0")[0].strip() or b"0", 8)
            names.append(os.path.basename(name).lower())
            if ff is None and name.lower().endswith(".txt"):
                data = f.read(size)
                ff = name
                tmpl = [l.strip().split(None, 1) for l in data.decode("latin-1").splitlines()]
                entries = [(int(t[0]), re.split(r"[\\/]", t[1])[-1]) for t in tmpl
                           if len(t) == 2 and re.fullmatch(r"-?\d+", t[0])]
                f.seek((-size) % 512, 1)
            else:
                f.seek((size + 511) // 512 * 512, 1)
    return ff, entries, names

def tar_append(path, name, data):
    """Add one member to the end of an existing .tar (over its end-of-archive blocks)."""
    with open(path, "r+b") as f:
        pos = 0
        while True:
            f.seek(pos)
            h = f.read(512)
            if len(h) < 512 or h == b"\0" * 512:
                break
            size = int(h[124:136].split(b"\0")[0].strip() or b"0", 8)
            pos += 512 + (size + 511) // 512 * 512
        f.seek(pos)
        f.write(ustar_header(name, len(data), 0))
        f.write(data + b"\0" * ((-len(data)) % 512) + b"\0" * 1024)
        f.truncate()
        f.flush()
        os.fsync(f.fileno())

def find_extra(setname, idx, zip_dirs):
    """-> [(member, source path or bytes or None, why)] for the game's EXTRA files."""
    out = []
    for member, size, crc, why in EXTRA.get(setname, []):
        src = None
        p = (idx or {}).get(member)
        if p and os.path.getsize(p) == size:
            src = p
        for d in ([] if src else zip_dirs):
            z = os.path.join(d, setname + ".zip")
            if not os.path.isfile(z):
                continue
            try:
                with zipfile.ZipFile(z) as zf:
                    for i in zf.infolist():
                        if os.path.basename(i.filename).lower() == member and i.file_size == size and i.CRC == crc:
                            src = zf.read(i)
                            break
            except (OSError, zipfile.BadZipFile):
                pass
            if src:
                break
        out.append((member, src, "%s (%s bytes, CRC32 %08x) was not found: %s. Copy it from Daphne's %s "
                    "ROM set into the game folder or into games/mame/%s.zip and run this again"
                    % (member, format(size, ","), crc, why, setname, setname)))
    if setname == "gpworld":
        data, _lost = gpw_sound_bin(idx, zip_dirs)
        if data is None:
            data = gpw_sound_bundled(zip_dirs)
        why = ("gpwsound.bin was not found: copy it from the core's releases/gpworld folder into "
               "games/LaserdiscGames (or next to this script) and run this again. The game plays with disc "
               "audio only until then") if data is None else None
        out.append(("gpwsound.bin", data, why))
    return out

def rom_zips_missing(template, mame_dirs):
    """ROM zips the launcher names that are in none of the games/mame folders."""
    miss = []
    for m in re.finditer(r'<rom index="0"[^>]*zip="([^"]+)"', template):
        names = m.group(1).split("|")
        if not any(os.path.isfile(os.path.join(d, n)) for d in mame_dirs for n in names):
            miss.append(" or ".join(names))
    return miss

# ---- self-contained .tar ROM flattener -------------------------------------------------------
def _find_rom_part(zip_names, part_name, part_crc, zip_dirs, idx):
    """Resolve one <part crc=... name=...> from listed zips, any zip in zip_dirs, or loose files."""
    want_crc = int(part_crc, 16) if part_crc else None
    want_low = part_name.lower() if part_name else None

    def check_zip(zpath):
        try:
            with zipfile.ZipFile(zpath) as zf:
                by_name = None
                for info in zf.infolist():
                    if info.is_dir():
                        continue
                    if want_crc is not None and info.CRC == want_crc:
                        return zf.read(info)
                    if want_low and os.path.basename(info.filename).lower() == want_low and by_name is None:
                        by_name = info
                if by_name is not None and want_crc is None:
                    return zf.read(by_name)
                if by_name is not None:
                    data = zf.read(by_name)
                    if (zlib.crc32(data) & 0xFFFFFFFF) == want_crc:
                        return data
        except (OSError, zipfile.BadZipFile):
            pass
        return None

    # 1. Listed MRA zips in zip_dirs
    for zn in zip_names:
        for d in zip_dirs:
            zp = os.path.join(d, zn)
            if os.path.isfile(zp):
                data = check_zip(zp)
                if data is not None:
                    return data

    # 2. Loose file in the game folder
    if idx:
        if want_low and want_low in idx:
            try:
                data = open(idx[want_low], "rb").read()
                if want_crc is None or (zlib.crc32(data) & 0xFFFFFFFF) == want_crc:
                    return data
            except OSError:
                pass
        if want_crc is not None:
            for p in idx.values():
                try:
                    if os.path.getsize(p) <= (4 << 20):
                        data = open(p, "rb").read()
                        if (zlib.crc32(data) & 0xFFFFFFFF) == want_crc:
                            return data
                except OSError:
                    pass

    # 3. Fallback: any .zip in zip_dirs (e.g. renamed ROM zip)
    if want_crc is not None:
        tried = set(z.lower() for z in zip_names)
        for d in zip_dirs:
            if not os.path.isdir(d):
                continue
            for fn in os.listdir(d):
                if fn.lower().endswith(".zip") and fn.lower() not in tried:
                    data = check_zip(os.path.join(d, fn))
                    if data is not None:
                        return data
    return None

def _flatten_rom_elem(rom_el, zip_dirs, idx):
    """Flatten one <rom index="..."> XML element -> (bytes or None, missing description or None)."""
    zip_attr = rom_el.attrib.get("zip", "")
    zip_names = [z.strip() for z in zip_attr.split("|") if z.strip()]
    buf = bytearray()
    for ch in rom_el:
        if ch.tag == "part":
            rep = int(ch.attrib.get("repeat", "1"), 0)
            if "name" in ch.attrib or "crc" in ch.attrib:
                pname = ch.attrib.get("name", "")
                pcrc = ch.attrib.get("crc", "")
                data = _find_rom_part(zip_names, pname, pcrc, zip_dirs, idx)
                if data is None:
                    zdesc = " or ".join(zip_names) if zip_names else "ROM zip"
                    return None, "%s (CRC %s, from %s)" % (pname or "part", pcrc or "?", zdesc)
                buf += data * rep
            else:
                tokens = (ch.text or "").split()
                if tokens:
                    buf += bytes(int(h, 16) for h in tokens) * rep
        elif ch.tag == "patch":
            off = int(ch.attrib["offset"], 0)
            raw = bytes(int(h, 16) for h in (ch.text or "").split())
            if off + len(raw) <= len(buf):
                buf[off:off + len(raw)] = raw
    return bytes(buf), None

def build_tar_roms(template_txt, setname, quick, zip_dirs, idx=None):
    """Parse an MRA template and build self-contained rom/* tar members.
    -> (members, missing_msgs, has_required, qb_status)
       members = [(member_path, size, bytes), ...]"""
    txt = template_txt
    if setname in LDV_HLE:
        txt = set_ldv_hle(txt)
    qb = "off"
    q = QUICK_BOOT.get(setname)
    if quick and q:
        part = re.search(r'<part[^>]*crc="%s"[^>]*/>' % q["crc"], txt, re.I)
        zm = re.search(r'<rom index="0"[^>]*zip="([^"|]+)', txt)
        if part and zm and rom_bytes_ok(zip_dirs, zm.group(1).split("|")[0], q["file"], q["patches"]):
            lines = "".join('\n        <patch offset="0x%04x">%02X</patch>' % p for p in q["patches"])
            last_part = list(re.finditer(r'<part[^>]*/>', txt[:txt.find("</rom>", part.start())]))[-1]
            txt = txt[:last_part.end()] + lines + txt[last_part.end():]
            qb = "on"
        else:
            qb = "off (ROM not the expected version)"
    try:
        root = ET.fromstring(txt)
    except ET.ParseError:
        return [], ["could not parse MRA template XML"], False, qb

    roms = {}
    for el in root.findall("rom"):
        ix = el.attrib.get("index")
        if ix in ("0", "1", "2", "5"):
            roms[ix] = el

    members, missing = [], []
    # rom/idx1.bin (always required to mark a self-contained .tar)
    if "1" in roms:
        idx1, _ = _flatten_rom_elem(roms["1"], zip_dirs, idx)
    else:
        idx1 = b"\x00"
    if not idx1:
        idx1 = b"\x00"
    members.append(("rom/idx1.bin", len(idx1), idx1))

    # rom/dip.bin (optional: factory default DIP switches)
    sw = root.find("switches")
    if sw is not None and sw.attrib.get("default"):
        dip_bytes = bytes(int(h.strip(), 16) for h in sw.attrib["default"].split(",") if h.strip())
        if dip_bytes:
            members.append(("rom/dip.bin", len(dip_bytes), dip_bytes))

    # rom/idx0.bin (required for all arcade boards; absent for Singe)
    has_req = True
    if "0" in roms:
        idx0, miss0 = _flatten_rom_elem(roms["0"], zip_dirs, idx)
        if idx0 is not None:
            members.append(("rom/idx0.bin", len(idx0), idx0))
        else:
            has_req = False
            missing.append("ROM %s not found in games/mame (needed to pack self-contained .tar)" % miss0)

    # rom/idx2.bin (Thayer's Quest COP421 MCU ROM)
    if "2" in roms:
        idx2, miss2 = _flatten_rom_elem(roms["2"], zip_dirs, idx)
        if idx2 is not None:
            members.append(("rom/idx2.bin", len(idx2), idx2))
        else:
            has_req = False
            missing.append("MCU ROM %s not found in games/mame" % miss2)

    # rom/idx5.bin (optional Pioneer LD-V1000 firmware; HLE fallback if missing)
    if "5" in roms:
        idx5, _ = _flatten_rom_elem(roms["5"], zip_dirs, idx)
        if idx5 is not None:
            members.append(("rom/idx5.bin", len(idx5), idx5))

    return members, missing, has_req, qb

# ---- launchers -------------------------------------------------------------------------------
def load_generated(out_dir):
    """setname -> launcher path, for the launchers already in _Arcade/_Laserdisc Games or a "_" folder in it.
    A launcher the user renamed or moved there is found by its setname and updated where it is."""
    have = {}
    if not os.path.isdir(out_dir):
        return have
    subs = sorted(d for d in os.listdir(out_dir) if d.startswith("_") and os.path.isdir(os.path.join(out_dir, d)))
    for d in [out_dir] + [os.path.join(out_dir, x) for x in subs]:
        for f in sorted(os.listdir(d)):
            if not f.lower().endswith(".mra") or f.startswith("."):
                continue
            try:
                txt = open(os.path.join(d, f), encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            m = re.search(r"<setname[^>]*>\s*([^<\s]+)\s*</setname>", txt)
            if m and "<rbf>LaserdiscGames</rbf>" in txt:
                have.setdefault(m.group(1), os.path.join(d, f))
    return have

def launcher_path(out_dir, generated, setname, title, template):
    """Where a game's launcher goes: the one it already has, else "<title> (<year>).mra"."""
    if setname in generated:
        return generated[setname]
    y = re.search(r"<year>\s*(\d{4})\s*</year>", template)
    return os.path.join(out_dir, safe_filename(title + (" (%s)" % y.group(1) if y else "")) + ".mra")

def load_templates(arcade, out_dir):
    tmpl = {}
    if not os.path.isdir(arcade):
        return tmpl
    for f in sorted(os.listdir(arcade)):
        p = os.path.join(arcade, f)
        if not f.lower().endswith(".mra") or os.path.dirname(p) == out_dir:
            continue
        try:
            txt = open(p, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        if "<rbf>LaserdiscGames</rbf>" not in txt:
            continue
        m = re.search(r"<setname[^>]*>\s*([^<\s]+)\s*</setname>", txt)
        if not m:
            continue
        # prefer the official launcher over user copies whose names start with "_"
        if m.group(1) not in tmpl or (tmpl[m.group(1)][0].startswith("_") and not f.startswith("_")):
            tmpl[m.group(1)] = (f, txt)
    return tmpl

def rom_bytes_ok(mame_dirs, zipname, member, patches):
    for d in mame_dirs:
        z = os.path.join(d, zipname)
        if not os.path.isfile(z):
            continue
        try:
            with zipfile.ZipFile(z) as zf:
                for info in zf.infolist():
                    if os.path.basename(info.filename).lower() == member:
                        data = zf.read(info)
                        return all(off < len(data) and data[off] == 0xF0 for off, _ in patches)
        except (OSError, zipfile.BadZipFile):
            pass
    return False

def make_mra(template, title, media_rel, setname, quick, mame_dirs, romless=False):
    txt = re.sub(r"[ \t]*<file\b[^>]*type=\"s\"[^>]*/>[ \t]*\r?\n?", "", template)
    txt = re.sub(r"<name>.*?</name>", "<name>%s</name>" % title.replace("&", "&amp;"), txt, count=1)
    qb = "off"
    if romless:
        # ROMs (index 0, 2, 5) are already bundled inside the .tar; strip them from the launcher
        # while keeping <switches>, <buttons>, <nvram>, <rom index="1">, and <file type="s">.
        txt = re.sub(r'[ \t]*<rom\b[^>]*index="(?:0|2|5)"[^>]*>.*?</rom>[ \t]*\r?\n?', "", txt, flags=re.S)
        txt = re.sub(r'[ \t]*<rom\b[^>]*index="(?:0|2|5)"[^>]*/>[ \t]*\r?\n?', "", txt)
    else:
        q = QUICK_BOOT.get(setname)
        if quick and q:
            part = re.search(r'<part[^>]*crc="%s"[^>]*/>' % q["crc"], txt, re.I)
            zm = re.search(r'<rom index="0"[^>]*zip="([^"|]+)', txt)
            if part and zm and rom_bytes_ok(mame_dirs, zm.group(1).split("|")[0], q["file"], q["patches"]):
                lines = "".join('\n        <patch offset="0x%04x">%02X</patch>' % p for p in q["patches"])
                note = "\n        <!-- quick boot, added by laserdisc_setup.sh: shorter start-up waits -->"
                last_part = list(re.finditer(r'<part[^>]*/>', txt[:txt.find("</rom>", part.start())]))[-1]
                txt = txt[:last_part.end()] + note + lines + txt[last_part.end():]
                qb = "on"
            else:
                qb = "off (ROM not the expected version)"
    if setname in LDV_HLE:
        txt = set_ldv_hle(txt)
    line = '    <file type="s" index="0" delay="1" root="games" path="%s"/>\n' % media_rel.replace("&", "&amp;")
    txt = txt.replace("</misterromdescription>", line + "</misterromdescription>")
    return txt, qb

def safe_filename(s):
    return re.sub(r'[<>:"/\\|?*]', "-", s).strip()

# ---- main ------------------------------------------------------------------------------------
def main():
    env_yes = lambda k: os.environ.get(k, "").lower() in ("1", "yes", "y", "true", "on")
    ap = argparse.ArgumentParser(description="Pack Daphne laserdisc folders for the LaserdiscGames MiSTer core.")
    ap.add_argument("--sd", default="/media/fat", help="MiSTer SD card root (default /media/fat)")
    ap.add_argument("--games", action="append", help="folder to scan (default: games/LaserdiscGames and games/Laser on the SD card and USB drives)")
    ap.add_argument("--no-quick-boot", action="store_true")
    ap.add_argument("--quick-boot", action="store_true")
    ap.add_argument("--delete-source", action="store_true")
    ap.add_argument("--dry-run", action="store_true", help="check and report only, write nothing")
    a = ap.parse_args()
    quick = (env_yes("LD_QUICK_BOOT") or a.quick_boot or "LD_QUICK_BOOT" not in os.environ) and not a.no_quick_boot
    delete = env_yes("LD_DELETE_SOURCE") or a.delete_source

    sd = a.sd.rstrip("/")
    games_root = os.path.join(sd, "games")
    arcade = os.path.join(sd, "_Arcade")
    out_dir = os.path.join(arcade, "_Laserdisc Games")
    bases = [sd] + (["/media/usb%d" % i for i in range(8)] if sd == "/media/fat" else [])
    scan = a.games or [os.path.join(b, "games", n) for b in bases for n in ("LaserdiscGames", "Laser")]
    scan = [d for d in scan if os.path.isdir(d)]
    mame_dirs = [os.path.join(b, "games", "mame") for b in bases]

    say("Laserdisc Games setup")
    say("=====================")
    if not scan:
        say("No games/LaserdiscGames folder found. Create it, put each Daphne game in its own")
        say("folder inside it, and run this again.")
        return 1
    templates = load_templates(arcade, out_dir)
    say("Scanning: " + ", ".join(scan))
    say("Quick boot: %s.  Delete source folders: %s.%s" % ("on" if quick else "off", "yes" if delete else "no",
                                                         "  DRY RUN, nothing is written." if a.dry_run else ""))
    say()

    zip_of, zip_dry = {}, []
    try:
        for d in scan:
            for entry in sorted(os.listdir(d)):
                if not entry.lower().endswith(".zip") or entry.startswith("."):
                    continue
                stem = entry[:-4]
                zp = os.path.join(d, entry)
                if os.path.exists(os.path.join(d, stem)) or os.path.exists(os.path.join(d, stem + ".tar")):
                    continue                  # already unpacked or packed
                say("%s  (zip)" % entry)
                summ, probs = zip_prepare(zp, os.path.join(d, stem), a.dry_run)
                if probs:
                    for pr in probs:
                        say("    SKIPPED: " + pr)
                    say()
                    continue
                say("    %d clips, %s%s" % (summ["clips"], human(summ["size"]),
                                           "; would unpack and pack it" if a.dry_run else "; unpacked"))
                if a.dry_run:
                    zip_dry.append(zp)
                    say("    (the game and launcher are worked out after unpacking)")
                    say()
                else:
                    zip_of[os.path.join(d, stem)] = zp
                    say()
        main_run(a, scan, templates, games_root, out_dir, mame_dirs, quick, delete, zip_of, zip_dry)
    finally:
        for tmp in zip_of:
            shutil.rmtree(tmp, ignore_errors=True)
    return 0

def main_run(a, scan, templates, games_root, out_dir, mame_dirs, quick, delete, zip_of, zip_dry):
    found = []      # (setname or None, label, tar path, problems, work)
    for d in scan:
        for entry in sorted(os.listdir(d)):
            p = os.path.join(d, entry)
            if entry.startswith("."):
                continue
            if os.path.isdir(p):
                idx = index_files(p)
                ff = find_framefile(p, idx)
                if not ff:
                    if any(k.endswith(".m2v") for k in idx):
                        say("%s/  ->  SKIPPED: has .m2v files but no Daphne framefile (.txt) that lists them." % entry)
                        say("    Copy the framefile for this set (from your Daphne/Hypseus framefile folder) into it.")
                        say()
                    continue
                found.append(("folder", d, p, idx, ff))
            elif entry.lower().endswith(".tar"):
                found.append(("tar", d, p, None, None))

    if not found and zip_dry:
        say("Dry run done: %d zip(s) checked, nothing written." % len(zip_dry))
        return 0
    if not found:
        say("No games found. Each game needs its own folder with its Daphne framefile (.txt)")
        say("and the .m2v/.ogg/.dat files it lists.")
        return 1

    results = []
    tars_made = set()
    temp_dirs = []
    try:
        return _main_run2(a, found, templates, games_root, out_dir, mame_dirs, quick, delete, zip_of,
                          results, tars_made, temp_dirs)
    finally:
        for t in temp_dirs:
            shutil.rmtree(t, ignore_errors=True)

def _main_run2(a, found, templates, games_root, out_dir, mame_dirs, quick, delete, zip_of,
               results, tars_made, temp_dirs):
    zip_dirs = list(mame_dirs) + sorted({f[1] for f in found})
    generated = load_generated(out_dir)
    for kind, d, p, idx, ff in found:
        if kind != "folder":
            continue
        name = os.path.basename(p)
        ffpath, entries, nfound = ff
        problems, warnings = [], []
        clips, seen = [], set()
        for frame, clip in entries:
            if clip.lower() in seen:
                continue
            seen.add(clip.lower())
            clips.append((frame, clip))
        missing = [c for _, c in clips if c.lower() not in idx]
        if missing:
            problems.append("%d clip(s) listed in %s are missing, e.g. %s"
                            % (len(missing), os.path.basename(ffpath), missing[0]))
        setname = detect(name, ffpath, [c for _, c in clips], any(k.endswith(".singe") for k in idx))
        rates = set()
        bad_size = None
        for _, clip in clips:
            src = idx.get(clip.lower())
            if not src:
                continue
            info = m2v_info(src)
            if not info:
                problems.append("%s is not an MPEG video stream" % clip)
                break
            w, h, frc = info
            rates.add(FPS.get(frc, "?"))
            if w > MAX_W or h > MAX_H:
                bad_size = (clip, w, h)
        if bad_size:
            problems.append("video is %dx%d (%s); the core plays up to %dx%d. Use a standard-definition "
                            "(e.g. 720x480) Daphne set, or shrink this one on a PC with convert_hd_set.py"
                            % (bad_size[1], bad_size[2], bad_size[0], MAX_W, MAX_H))
        if rates - {"23.976", "29.97", "24", "30"}:
            problems.append("frame rate %s is not supported (NTSC 23.976 or 29.97 only)" % "/".join(sorted(rates)))

        # members: cleaned framefile first, then each clip's .m2v, .ogg and .dat
        members, lines, n_ogg, n_dat = [], ["."], 0, 0
        short = any(len(c) > MAX_NAME for _, c in clips)
        for i, (frame, clip) in enumerate(clips):
            src = idx.get(clip.lower())
            if not src:
                continue
            stem = clip[:-4]
            tname = ("seg%03d" % i) if short else stem
            lines.append("%d\t%s.m2v" % (frame, tname))
            members.append((tname + ".m2v", os.path.getsize(src), src))
            for ext, alts in ((".ogg", [stem + ".ogg"]), (".dat", [clip + ".dat", stem + ".dat"])):
                s = next((idx[x.lower()] for x in alts if x.lower() in idx), None)
                if s:
                    members.append((tname + (".m2v.dat" if ext == ".dat" else ext), os.path.getsize(s), s))
                    if ext == ".ogg": n_ogg += 1
                    else: n_dat += 1
        ftxt = ("\n".join(lines) + "\n").encode("ascii", "replace")
        members.insert(0, (safe_filename(name).replace(" ", "_")[:40] + ".txt", len(ftxt), ftxt))
        singe_work = None
        if setname in SINGE:
            entry = singe_entry(idx, ffpath)
            if not entry:
                problems.append("no main .singe script found (a Singe game needs its .singe files)")
            elif not problems:
                singe_work = tempfile.mkdtemp(prefix=".singe-", dir=d)
                temp_dirs.append(singe_work)
                smembers, sprob = singe_convert(p, entry, singe_work)
                if sprob:
                    problems.append(sprob)
                else:
                    members[1:1] = smembers       # right after the framefile, before the clips
        need = []
        self_contained, tar_qb = False, "off"
        if setname and setname in templates:
            rom_members, rom_miss, has_req, tar_qb = build_tar_roms(templates[setname][1], setname, quick, zip_dirs, idx)
            if has_req:
                members[1:1] = rom_members        # right after the framefile
                self_contained = True
            else:
                need.extend(rom_miss)
        for member, src, why in find_extra(setname, idx, zip_dirs):
            if src is None:
                need.append(why)
            else:
                members.append((member, len(src) if isinstance(src, bytes) else os.path.getsize(src), src))
        if n_ogg < len(clips) - len(missing):
            warnings.append("%d clip(s) have no .ogg audio and play silent (normal for the title slates)" % (len(clips) - len(missing) - n_ogg))
        if len(members) > MAX_MEMBERS or len(clips) > MAX_SEGS:
            problems.append("too many clips for the core (%d files, max %d)" % (len(members), MAX_MEMBERS))
        size = tar_size(members)
        if size > MAX_TAR:
            problems.append("packed size %s is over the core's 4 GB limit" % human(size))
        if not setname:
            problems.append("could not tell which game this is. Rename the folder to one of: "
                            + ", ".join(TITLES))
        elif setname not in templates:
            problems.append("no %s launcher (.mra with setname %s) in _Arcade. Install the core's .mra files first"
                            % (TITLES[setname], setname))
        tar = os.path.join(d, name + ".tar")
        results.append(dict(kind="folder", name=name, src=p, setname=setname, tar=tar, members=members, size=size,
                            problems=problems, warnings=warnings, clips=len(clips), dat=n_dat, need=need,
                            append=[], self_contained=self_contained, tar_qb=tar_qb))
        tars_made.add(os.path.abspath(tar))

    for kind, d, p, _, _ in found:
        if kind != "tar" or os.path.abspath(p) in tars_made:
            continue
        name = os.path.splitext(os.path.basename(p))[0]
        problems = []
        try:
            ffn, entries, _names = read_tar_framefile(p)
        except (OSError, ValueError):
            ffn, entries, _names = None, [], []
        if not ffn:
            problems.append("no Daphne framefile (.txt) inside; not a laserdisc bundle")
        setname = detect(name, ffn or "", [c for _, c in entries],
                         any(n.endswith(".singe") for n in _names)) if ffn else None
        if ffn and not setname:
            problems.append("could not tell which game this is. Rename it to one of: "
                            + ", ".join(t + ".tar" for t in TITLES))
        elif setname and setname not in templates and setname not in generated:
            problems.append("no %s launcher in _Arcade. Install the core's .mra files first" % TITLES[setname])
        need, append = [], []
        self_contained, tar_qb = False, "off"
        if setname and setname in templates:
            rom_members, rom_miss, has_req, tar_qb = build_tar_roms(templates[setname][1], setname, quick, zip_dirs)
            if has_req:
                for mpath, _, mdata in rom_members:
                    if os.path.basename(mpath).lower() not in _names:
                        append.append((mpath, mdata))
                self_contained = True
            else:
                # Already self-contained from a previous run even if /games/mame was later removed?
                has_idx1 = "idx1.bin" in _names
                has_idx0 = "idx0.bin" in _names or setname in SINGE
                if has_idx1 and has_idx0:
                    self_contained = True
                else:
                    need.extend(rom_miss)
        elif setname:
            self_contained = ("idx1.bin" in _names) and ("idx0.bin" in _names or setname in SINGE)
        for member, src, why in (find_extra(setname, None, zip_dirs) if setname else []):
            if member in _names:
                continue
            if src is None:
                need.append(why)
            else:
                append.append((member, src))
        results.append(dict(kind="tar", name=name, src=None, setname=setname, tar=p, members=None,
                            size=os.path.getsize(p), problems=problems, warnings=[], clips=len(entries), dat=None,
                            need=need, append=append, self_contained=self_contained, tar_qb=tar_qb))

    # launcher names: plain title, or "Title (folder)" when one game has several sets
    per_game = {}
    for r in results:
        if r["setname"] and not r["problems"]:
            per_game.setdefault(r["setname"], []).append(r)
    for g, rs in per_game.items():
        for r in rs:
            r["title"] = TITLES[g] if len(rs) == 1 else "%s (%s)" % (TITLES[g], r["name"])

    ok, missing_all = 0, []
    for r in results:
        if r["setname"] in templates and not r.get("self_contained"):
            for z in rom_zips_missing(templates[r["setname"]][1], mame_dirs):
                r["need"].append("ROM zip %s is not in games/mame. The launcher cannot start the game without it "
                                 "(build it from your MAME set; the .mra lists the files and CRCs)" % z)
        label = r["name"] + (".tar" if r["kind"] == "tar" else "/")
        game = TITLES.get(r["setname"], "unknown game")
        say("%s  ->  %s" % (label, game))
        if r["kind"] == "folder":
            say("    %d clips, %s%s" % (r["clips"], human(r["size"]),
                                     "" if r["dat"] else ", no .dat index (the core builds one on load, slower)"))
        for w in r["warnings"]:
            say("    note: " + w)
        for m in r["need"]:
            say("    MISSING: " + m)
            missing_all.append((label, m))
        if r["problems"]:
            for pr in r["problems"]:
                say("    SKIPPED: " + pr)
            say()
            continue
        if r["kind"] == "folder":
            if os.path.isfile(r["tar"]) and os.path.getsize(r["tar"]) == r["size"]:
                say("    %s is already packed" % os.path.basename(r["tar"]))
            elif a.dry_run:
                say("    would pack %s" % os.path.basename(r["tar"]))
            else:
                free = shutil.disk_usage(os.path.dirname(r["tar"])).free
                if free < r["size"] + (64 << 20):
                    say("    SKIPPED: not enough free space (%s needed, %s free)" % (human(r["size"]), human(free)))
                    say()
                    continue
                say("    packing %s ..." % os.path.basename(r["tar"]))
                try:
                    write_tar(r["tar"], r["members"], r["name"])
                except (OSError, IOError) as e:
                    say("    FAILED: %s" % e)
                    say()
                    continue
            if delete and not a.dry_run and os.path.isfile(r["tar"]) and os.path.getsize(r["tar"]) == r["size"]:
                zp = zip_of.get(r["src"])
                if zp:
                    os.remove(zp)
                    say("    deleted the zip")
                else:
                    shutil.rmtree(r["src"])
                    say("    deleted the source folder")
        for member, data in r["append"]:
            if a.dry_run:
                say("    would add %s to %s" % (member, os.path.basename(r["tar"])))
                continue
            try:
                tar_append(r["tar"], member, data)
                say("    added %s to %s" % (member, os.path.basename(r["tar"])))
            except OSError as e:
                say("    FAILED to add %s: %s" % (member, e))
        rel = os.path.relpath(r["tar"], games_root).replace("\\", "/")
        if r["setname"] not in templates:
            # packed earlier; its launcher is in _Laserdisc Games and there is no _Arcade .mra to rebuild it from
            say("    launcher: kept the one in _Arcade/_Laserdisc Games (no %s .mra in _Arcade to rebuild it from)"
                % TITLES[r["setname"]])
            ok += 1
            say()
            continue
        tname, ttxt = templates[r["setname"]]
        romless = bool(r.get("self_contained"))
        dest = launcher_path(out_dir, generated, r["setname"], r["title"], ttxt)
        shown = os.path.relpath(dest, out_dir).replace("\\", "/")
        mra, qb = make_mra(ttxt, os.path.splitext(os.path.basename(dest))[0], rel, r["setname"], quick, mame_dirs,
                           romless=romless)
        if romless:
            qb = r.get("tar_qb", "off")
        tag = "self-contained, quick boot %s" % qb if romless else "quick boot %s" % qb
        if a.dry_run:
            say("    would write launcher: _Arcade/_Laserdisc Games/%s (%s)" % (shown, tag))
        else:
            os.makedirs(out_dir, exist_ok=True)
            old = open(dest, encoding="utf-8", errors="replace").read() if os.path.isfile(dest) else None
            if old != mra:
                with open(dest, "w", encoding="utf-8") as f:
                    f.write(mra)
            say("    launcher: _Arcade/_Laserdisc Games/%s (%s)" % (shown, tag))
            if rel.startswith(".."):
                say("    note: the game is outside %s; if it does not load, move it to games/LaserdiscGames on the SD card" % games_root)
        ok += 1
        say()

    say("Done: %d game(s) ready%s." % (ok, "" if a.dry_run else " in _Arcade/_Laserdisc Games"))
    if missing_all:
        say()
        say("Missing files (the games above still install, but need these to play fully):")
        for label, m in missing_all:
            say("  - %s: %s" % (label, re.split(r":|\. ", m)[0]))
    if ok and not delete and any(r["kind"] == "folder" and not r["problems"] and r["src"] not in zip_of for r in results):
        say("The original folders were kept. Once a game plays, you can delete its folder to free the space.")
    if zip_of and not delete:
        say("The zip files were kept; the unpacked copies were removed.")
    return 0

sys.exit(main())

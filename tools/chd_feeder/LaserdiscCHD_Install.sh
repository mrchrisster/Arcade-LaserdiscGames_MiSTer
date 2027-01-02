#!/bin/bash
# LaserdiscCHD_Install.sh — One-click installer & verifier for Arcade-LaserdiscGames CHD core
# Run from MiSTer Scripts menu or SSH. Safe to run multiple times (idempotent).
set -eu

CARD="${MISTER_CARD:-/media/fat}"
LINUX_DIR="$CARD/linux"
CORES_DIR="$CARD/_Arcade/cores"
MRA_DIR="$CARD/_Arcade/_Laserdisc Games"
SCRIPTS_DIR="$CARD/Scripts"
STARTUP="$LINUX_DIR/user-startup.sh"
FEEDER="$LINUX_DIR/chd_feeder"
MARKER_BEGIN="# BEGIN LASERDISC CHD FEEDER"
MARKER_END="# END LASERDISC CHD FEEDER"

say()  { echo "[LaserdiscCHD] $*"; }
warn() { echo "[LaserdiscCHD] WARNING: $*"; }
fail() { echo "[LaserdiscCHD] ERROR: $*" >&2; }

verify_arm_elf() {
    local hdr
    hdr=$(head -c 20 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$hdr" in
        7f454c4601*2800) return 0 ;;
        *) return 1 ;;
    esac
}

echo "=============================================="
echo "  LaserDisc Games CHD Core - Installer"
echo "=============================================="
echo ""

# 1. Stop any running daemon before upgrading binary (avoids ETXTBSY on live upgrades)
killall chd_feeder 2>/dev/null || true
sleep 1
if [ -f "$FEEDER.new" ]; then
    if ! verify_arm_elf "$FEEDER.new"; then
        fail "$FEEDER.new is not a valid 32-bit ARM binary."
        [ -t 0 ] && read -r -p "Press Enter to return to MiSTer..." || true
        exit 1
    fi
    mv -f "$FEEDER.new" "$FEEDER"
fi

# 2. Verify chd_feeder binary is present and valid 32-bit ARM ELF
if [ ! -f "$FEEDER" ]; then
    fail "$FEEDER not found."
    echo "Extract LaserdiscGamesCHD_*.zip to the root of your SD card (/media/fat) first."
    [ -t 0 ] && read -r -p "Press Enter to return to MiSTer..." || true
    exit 1
fi
if ! verify_arm_elf "$FEEDER"; then
    fail "$FEEDER is not a valid 32-bit ARM binary."
    [ -t 0 ] && read -r -p "Press Enter to return to MiSTer..." || true
    exit 1
fi
chmod +x "$FEEDER"
say "Verified chd_feeder ARM binary"

# 2. Verify CHD core RBF is installed
RBF_FOUND=$(ls -1 "$CORES_DIR"/LaserdiscGamesCHD_*.rbf 2>/dev/null | tail -n 1 || true)
if [ -z "$RBF_FOUND" ]; then
    warn "No LaserdiscGamesCHD_*.rbf found in $CORES_DIR"
else
    say "Found core: $(basename "$RBF_FOUND")"
fi

# 3. Ensure directories exist
mkdir -p "$CARD/games/LaserdiscLocal" "$CARD/_Arcade/mame" "$MRA_DIR" "$LINUX_DIR" "$SCRIPTS_DIR"

# 4. Idempotently register chd_feeder --auto in /media/fat/linux/user-startup.sh
python3 - "$STARTUP" "$MARKER_BEGIN" "$MARKER_END" "$FEEDER" <<'PY'
import os, sys

startup, begin, end, feeder = sys.argv[1:5]
block = (
    f"{begin}\n"
    f"setsid {feeder} --auto >/tmp/chd_feeder.log 2>&1 </dev/null &\n"
    f"{end}\n"
)

lines = []
if os.path.exists(startup):
    raw = open(startup, "rb").read().replace(b"\r\n", b"\n").decode("utf-8", "replace")
    skip = False
    for line in raw.splitlines(keepends=True):
        s = line.strip()
        if s == begin:
            skip = True
            continue
        if s == end:
            skip = False
            continue
        if not skip:
            lines.append(line)

if not lines:
    lines = ["#!/bin/sh\n"]
elif not lines[0].startswith("#!"):
    lines.insert(0, "#!/bin/sh\n")

out = [lines[0], block] + lines[1:]
tmp = startup + ".tmp"
with open(tmp, "wb") as f:
    f.write("".join(out).encode("utf-8"))
os.replace(tmp, startup)
os.chmod(startup, 0o755)
PY
say "Registered auto-start in $STARTUP (other services preserved)"

# 5. Full CHD header + LD-V1000 firmware CRC + per-game MAME ROM CRC verification
#    Also caches ROM zips locally to _Arcade/mame when a game's CHD is on local SD.
python3 - "$CARD" "$MRA_DIR" "1" <<'PY'
import glob, os, shutil, struct, sys, xml.etree.ElementTree as ET, zipfile

card, mra_dir, do_cache = sys.argv[1], sys.argv[2], (sys.argv[3] == "1")

CHD_DIRS = [
    ("SD",  os.path.join(card, "games/LaserdiscLocal")),
    ("USB", "/media/usb0/games/LaserdiscGames"),
    ("USB", "/media/usb1/games/LaserdiscGames"),
    ("CHD", os.path.join(card, "games/LaserdiscCHD")),
    ("CHD", os.path.join(card, "games/LaserdiscCHD/CHD_Mame")),
    ("CHD", os.path.join(card, "games/LaserdiscCHD/CHD_archive")),
    ("NET", os.path.join(card, "games/LaserdiscGames")),
    ("NET", "/tmp/cifs_mount/LaserdiscGames"),
]
MAME_DIRS = [
    os.path.join(card, "_Arcade/mame"),
    os.path.join(card, "games/mame"),
    "/media/usb0/games/mame",
    "/media/usb1/games/mame",
]

# Candidate CHD filenames per MRA setname (mirrors chd_feeder.c)
SET_CHDS = {
    "dlair":     ["dl83.chd", "Dragon's Lair (1983).chd", "dlair.chd", "Dragon's Lair.chd"],
    "dlairenh":  ["Dragon's Lair Enhanced.chd", "dlairenh.chd"],
    "dle21":     ["Dragon's Lair Enhanced.chd", "dlairenh.chd"],
    "spaceace":  ["Space Ace (1983).chd", "spaceace.chd", "sace.chd"],
    "superdq":   ["Super Don Quix-ote (1984).chd", "superdq.chd", "sdq.chd"],
    "istellar":  ["INTER STELLAR (1984).chd", "istellar.chd"],
    "istellar2": ["istellar2.chd", "zangus.chd"],
    "astronp":   ["astron.chd", "astronp.chd"],
    "galaxyrp":  ["galaxyr.chd", "galaxyrp.chd"],
    "konblands": ["badlands.chd", "konblands.chd"],
    "esh":       ["esh.chd", "esh_ver2_en.chd"],
    "cliffhgr":  ["cliffhgr.chd", "cliff.chd"],
    "dlair2":    ["dlair2.chd"],
    "rblaster":  ["rblaster.chd", "rblast.chd", "roadblst.chd"],
    "begas":     ["bega.chd", "begas.chd"],
    "thayers":   ["thayers.chd", "tq.chd"],
    "gpworld":   ["gpworld.chd"],
    "mach3":     ["mach3.chd"],
    "cobram3":   ["cobram3.chd", "cobra.chd"],
    "usvsthem":  ["usvsthem.chd"],
    "marbvice":  ["Marbella Vice (1994).chd", "marbvice.chd", "mavice.chd"],
}

def inspect_chd(path):
    try:
        with open(path, "rb") as f:
            hdr = f.read(124)
            if len(hdr) < 124 or hdr[0:8] != b"MComprHD":
                return (False, "not CHD")
            ver = struct.unpack(">I", hdr[12:16])[0]
            if ver != 5:
                return (False, f"v{ver}!=5")
            comps = [hdr[16+4*i:20+4*i] for i in range(4)]
            if b"avhu" not in comps:
                return (False, "not avhu")
            meta_off = struct.unpack(">Q", hdr[48:56])[0]
            has_avld = False
            hops = 0
            while meta_off and hops < 16:
                f.seek(meta_off)
                mh = f.read(16)
                if len(mh) < 16:
                    break
                if mh[0:4] == b"AVLD":
                    has_avld = True
                    break
                meta_off = struct.unpack(">Q", mh[8:16])[0]
                hops += 1
            return (True, "v5+AVLD" if has_avld else "v5(noAVLD)")
    except OSError:
        return (False, "unreadable")

# Index all available .chd files
chd_by_name = {}
for tag, d in CHD_DIRS:
    if not os.path.isdir(d):
        continue
    try:
        for fn in sorted(os.listdir(d)):
            if fn.lower().endswith(".chd"):
                k = fn.lower()
                if k not in chd_by_name:
                    p = os.path.join(d, fn)
                    ok, info = inspect_chd(p)
                    chd_by_name[k] = (tag, fn, p, ok, info)
    except OSError:
        pass

# Zip CRC cache
zip_cache = {}
def find_zip(zip_names):
    for zn in zip_names:
        zn = zn.strip()
        if not zn:
            continue
        for md in MAME_DIRS:
            p = os.path.join(md, zn)
            if os.path.isfile(p):
                return p
    return None

def zip_crcs(zpath):
    if zpath not in zip_cache:
        crcs = set()
        try:
            with zipfile.ZipFile(zpath) as z:
                for info in z.infolist():
                    crcs.add(f"{info.CRC:08x}")
        except Exception:
            pass
        zip_cache[zpath] = crcs
    return zip_cache[zpath]

def check_rom_elem(rom_el):
    zattr = rom_el.attrib.get("zip", "")
    znames = [z for z in zattr.split("|") if z.strip()]
    parts = [p.attrib.get("crc", "").lower() for p in rom_el.findall("part") if p.attrib.get("crc")]
    if not znames or not parts:
        return ("OK", None, len(parts), len(parts))
    # Collect CRCs across all matching zip candidates (e.g. merged + split)
    found_zips = []
    all_crcs = set()
    for zn in znames:
        p = find_zip([zn])
        if p:
            found_zips.append(p)
            all_crcs |= zip_crcs(p)
    if not found_zips:
        return ("MISS_ZIP", znames[0], 0, len(parts))
    matched = sum(1 for c in parts if c in all_crcs)
    if matched == len(parts):
        return ("OK", found_zips[0], matched, len(parts))
    return ("BAD_CRC", os.path.basename(found_zips[0]), matched, len(parts))

# Check Pioneer LD-V1000 firmware (CRC 31ec4687) explicitly
ldv_zip = find_zip(["ldv1000.zip"])
ldv_ok = False
if ldv_zip:
    ldv_ok = ("31ec4687" in zip_crcs(ldv_zip))
    if ldv_ok:
        print(f"[LaserdiscCHD] LD-V1000 firmware (ldv1000.zip): OK (CRC 31ec4687)")
    else:
        print(f"[LaserdiscCHD] WARNING: {ldv_zip} missing CRC 31ec4687 (z03_1001_vyw-053_v1-0.bin)!")
else:
    print("[LaserdiscCHD] WARNING: ldv1000.zip NOT FOUND (needed for real Pioneer LD-V1000 firmware)")

# Cache ldv1000.zip to local SD _Arcade/mame if any CHD is on SD and ldv1000.zip isn't local yet
any_sd_chd = any(v[0] == "SD" for v in chd_by_name.values())
local_mame = os.path.join(card, "_Arcade/mame")
if do_cache and any_sd_chd and ldv_zip and ldv_ok:
    dst = os.path.join(local_mame, "ldv1000.zip")
    if os.path.abspath(ldv_zip) != os.path.abspath(dst) and not os.path.isfile(dst):
        try:
            shutil.copy2(ldv_zip, dst)
            print(f"[LaserdiscCHD] Cached ldv1000.zip to local SD ({dst})")
        except OSError:
            pass

# Inspect every installed CHD*.mra / SD CHD*.mra
mras = sorted(set(
    glob.glob(os.path.join(mra_dir, "CHD *.mra")) +
    glob.glob(os.path.join(mra_dir, "SD CHD *.mra"))
))

rows = []
missing_tips = []
if not ldv_ok:
    missing_tips.append(("ldv1000.zip", "Pioneer LD-V1000 player firmware (needs z03_1001_vyw-053_v1-0.bin, CRC 31ec4687)"))
other_ok = 0
other_miss = 0
for mp in mras:
    try:
        root = ET.parse(mp).getroot()
    except Exception:
        continue
    name = (root.findtext("name") or os.path.basename(mp)).replace("SD CHD ", "").replace("CHD ", "")
    sname = (root.findtext("setname") or "").strip().lower()
    cands = SET_CHDS.get(sname, [f"{sname}.chd"])
    chd_hit = None
    for cn in cands:
        if cn.lower() in chd_by_name:
            chd_hit = chd_by_name[cn.lower()]
            break

    # Check index 0 & index 2 game ROMs, and index 5 LD-V1000 firmware
    rom_ok = True
    rom_msg = "OK"
    rom_zips_used = []
    missing_zips_for_game = []
    need_ldv = False
    for r in root.findall("rom"):
        idx = r.attrib.get("index", "")
        if idx == "5":
            need_ldv = True
            continue
        if idx in ("0", "2"):
            st, zp, m, tot = check_rom_elem(r)
            if st != "OK":
                rom_ok = False
                rom_msg = f"MISS {zp}" if st == "MISS_ZIP" else f"BAD {zp}({m}/{tot})"
                if zp:
                    missing_zips_for_game.append((zp, st, m, tot))
            elif zp:
                rom_zips_used.append(zp)

    if chd_hit:
        tag, fn, path, chd_ok, chd_info = chd_hit
        # Cache game ROM zip locally to _Arcade/mame if CHD is on SD
        if do_cache and tag == "SD" and rom_ok:
            for zp in rom_zips_used:
                dst = os.path.join(local_mame, os.path.basename(zp))
                if os.path.abspath(zp) != os.path.abspath(dst) and not os.path.isfile(dst):
                    try:
                        shutil.copy2(zp, dst)
                        print(f"[LaserdiscCHD] Cached {os.path.basename(zp)} to local SD for offline SD play")
                    except OSError:
                        pass
        fw_str = ("OK" if ldv_ok else "MISS") if need_ldv else "n/a"
        if not chd_ok:
            status = f"BAD CHD ({chd_info})"
        elif not rom_ok:
            status = rom_msg
            for zp, st, m, tot in missing_zips_for_game:
                why = f"game ROM for {name}" if st == "MISS_ZIP" else f"wrong/incomplete ROM set for {name} ({m}/{tot} CRCs matched)"
                missing_tips.append((zp, why))
        elif need_ldv and not ldv_ok:
            status = "NEED ldv1000.zip"
        else:
            status = "READY"
        rows.append((name[:22], f"{tag}:{chd_info}", "OK" if rom_ok else rom_msg[:14], fw_str, status))
    else:
        if rom_ok:
            other_ok += 1
        else:
            other_miss += 1

print("")
if rows:
    print("Game                    CHD         ROMs          FW   Status")
    print("-----------------------------------------------------------------")
    for g, c, r, fw, st in rows:
        print(f"{g:22s}  {c:10s}  {r:12s}  {fw:3s}  {st}")
else:
    print("[LaserdiscCHD] No matching .chd files found yet.")
    print(f"  Copy .chd files into:")
    print(f"    {card}/games/LaserdiscLocal/        (SD card - offline)")
    print(f"    /media/usb0/games/LaserdiscGames/   (USB drive - fastest)")
if other_ok or other_miss:
    print(f"({other_ok} other CHD launchers have valid ROMs waiting for .chd files; {other_miss} missing ROM zips)")

if missing_tips:
    print("")
    print("--- Action Needed: Missing / Invalid MAME ROM Files ---")
    seen_tip = set()
    for zp, why in missing_tips:
        if zp not in seen_tip:
            seen_tip.add(zp)
            print(f"  * {zp}  ({why})")
    print("  Put these MAME .zip files in ONE of these folders on your MiSTer:")
    print(f"    1. {card}/games/mame/     (standard MiSTer MAME ROMs folder)")
    print(f"    2. {card}/_Arcade/mame/   (local SD fallback if games/mame is on network)")
    print("  Then re-run LaserdiscCHD_Install.sh to verify.")
PY

# 6. Restart chd_feeder --auto right now (no reboot required)
killall chd_feeder 2>/dev/null || true
sleep 1
setsid "$FEEDER" --auto >/tmp/chd_feeder.log 2>&1 </dev/null &
sleep 2
if ps | grep -v grep | grep -q "$FEEDER"; then
    say "chd_feeder daemon is RUNNING (auto-switching enabled)."
else
    warn "chd_feeder did not stay running; check /tmp/chd_feeder.log"
fi

sync
echo ""
echo "=============================================="
echo "  Install complete! No reboot needed."
echo "  Launch any 'CHD ...' game from:"
echo "    Arcade -> _Laserdisc Games"
echo "=============================================="
if [ -t 0 ]; then
    read -r -p "Press Enter to return to MiSTer..." || true
fi
exit 0

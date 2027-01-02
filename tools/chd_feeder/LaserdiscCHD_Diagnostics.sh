#!/bin/bash
# LaserdiscCHD_Diagnostics.sh — Live status, ROM/firmware CRC, and CHD health check
set -u

CARD="${MISTER_CARD:-/media/fat}"
MRA_DIR="$CARD/_Arcade/_Laserdisc Games"
echo "=============================================="
echo "  LaserDisc Games CHD Core - Diagnostics"
echo "=============================================="
echo ""

echo "--- Installed Core ---"
ls -lh "$CARD/_Arcade/cores"/LaserdiscGamesCHD_*.rbf 2>/dev/null || echo "  (none found)"

echo ""
echo "--- Custom Main (MiSTer_LD) / Legacy Daemon ---"
if [ -x "$CARD/MiSTer_LD" ]; then
    echo "  MiSTer_LD binary: INSTALLED ($(ls -lh "$CARD/MiSTer_LD" | awk '{print $5}'))"
else
    echo "  MiSTer_LD binary: not installed"
fi
if grep -qi "main=MiSTer_LD" "$CARD/MiSTer.ini" 2>/dev/null; then
    echo "  MiSTer.ini: main=MiSTer_LD configured"
else
    echo "  MiSTer.ini: main=MiSTer_LD not set"
fi
if ps | grep -v grep | grep -q "MiSTer_LD"; then
    echo "  Active Main: MiSTer_LD (native feeder thread)"
elif ps | grep -v grep | grep -q chd_feeder; then
    echo "  Active Feeder: legacy chd_feeder daemon"
else
    echo "  Active Feeder: idle (starts automatically when a CHD game launches)"
fi
if grep -q "BEGIN LASERDISC CHD FEEDER" "$CARD/linux/user-startup.sh" 2>/dev/null; then
    echo "  user-startup.sh: legacy chd_feeder registered"
fi

echo ""
echo "--- Live FPGA Mailbox (0x3800_0000) ---"
python3 - <<'PY'
import mmap, os, struct
try:
    core = open("/tmp/CORENAME").read().strip() if os.path.exists("/tmp/CORENAME") else "(none)"
    print(f"  CORENAME: {core}")
    fd = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
    mm = mmap.mmap(fd, 4096, mmap.MAP_SHARED, mmap.PROT_READ, offset=0x38000000)
    tx = struct.unpack("<5Q", mm[0:40])
    rx = struct.unpack("<2Q", mm[64:80])
    mm.close(); os.close(fd)
    magic = tx[0] >> 32
    if magic == 0x43484431:
        f = tx[0] & 0xFFFFFFFF
        mod = (tx[4] >> 32) & 0xFF
        fw  = (tx[4] >> 40) & 1
        tgt = tx[4] & 0xFFFFFFFF
        dec = tx[2] >> 32
        mis = tx[2] & 0xFFFFFFFF
        av  = (tx[3] >> 32) & 0xFFFFFF
        print(f"  FPGA: ACTIVE (CHD1)  game_mod={mod}  use_fw={fw}")
        print(f"  State: live={f&1} play={(f>>1)&1} sq={(f>>2)&7} target={tgt} avld=0x{av:06x}")
        print(f"  Fields: decoded={dec}  missed={mis}")
    else:
        print(f"  FPGA: CHD core not currently loaded (magic=0x{magic:08x})")
    rmagic = rx[0] >> 32
    if rmagic == 0x484F5354:
        w = (rx[0] >> 16) & 0x7FF
        h = (rx[0] >> 6) & 0x3FF
        pal = (rx[0] >> 2) & 1
        print(f"  HOST: READY ({w}x{h} {'PAL 50Hz' if pal else 'NTSC 59.94Hz'}, {rx[1]} fields, avld={(rx[0]>>1)&1})")
    else:
        print("  HOST: not published yet")
except Exception as e:
    print(f"  (unable to read mailbox: {e})")
PY

echo ""
echo "--- CHD, ROM & LD-V1000 Firmware Check ---"
python3 - "$CARD" "$MRA_DIR" <<'PY'
import glob, os, struct, sys, xml.etree.ElementTree as ET, zipfile

card, mra_dir = sys.argv[1], sys.argv[2]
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
            if len(hdr) < 124 or hdr[0:8] != b"MComprHD": return (False, "not CHD")
            if struct.unpack(">I", hdr[12:16])[0] != 5: return (False, "not v5")
            if b"avhu" not in [hdr[16+4*i:20+4*i] for i in range(4)]: return (False, "not avhu")
            mo, avld, hops = struct.unpack(">Q", hdr[48:56])[0], False, 0
            while mo and hops < 16:
                f.seek(mo); mh = f.read(16)
                if len(mh) < 16: break
                if mh[0:4] == b"AVLD": avld = True; break
                mo = struct.unpack(">Q", mh[8:16])[0]; hops += 1
            return (True, "v5+AVLD" if avld else "v5(noAVLD)")
    except OSError:
        return (False, "err")

chds = {}
for tag, d in CHD_DIRS:
    if not os.path.isdir(d): continue
    for fn in sorted(os.listdir(d)):
        if fn.lower().endswith(".chd") and fn.lower() not in chds:
            p = os.path.join(d, fn)
            ok, info = inspect_chd(p)
            chds[fn.lower()] = (tag, fn, ok, info, os.path.getsize(p)/(1024.0**3))

zcache = {}
def find_zip(zn):
    for md in MAME_DIRS:
        p = os.path.join(md, zn)
        if os.path.isfile(p): return p
    return None

def zcrcs(p):
    if p not in zcache:
        s = set()
        try:
            with zipfile.ZipFile(p) as z:
                for i in z.infolist(): s.add(f"{i.CRC:08x}")
        except Exception: pass
        zcache[p] = s
    return zcache[p]

ldv_p = find_zip("ldv1000.zip")
ldv_ok = bool(ldv_p and "31ec4687" in zcrcs(ldv_p))
print(f"  LD-V1000 FW (ldv1000.zip): {'OK (31ec4687) @ ' + ldv_p if ldv_ok else 'MISSING/BAD'}")

missing_zips = []
if not ldv_ok:
    missing_zips.append("ldv1000.zip")

mras = sorted(set(glob.glob(os.path.join(mra_dir, "CHD *.mra")) + glob.glob(os.path.join(mra_dir, "SD CHD *.mra"))))
for mp in mras:
    try: root = ET.parse(mp).getroot()
    except Exception: continue
    sname = (root.findtext("setname") or "").strip().lower()
    hit = next((chds[c.lower()] for c in SET_CHDS.get(sname, [f"{sname}.chd"]) if c.lower() in chds), None)
    if not hit: continue
    name = (root.findtext("name") or sname).replace("SD CHD ", "").replace("CHD ", "")
    rom_ok, miss_z = True, ""
    for r in root.findall("rom"):
        if r.attrib.get("index", "") not in ("0", "2"): continue
        parts = [p.attrib.get("crc", "").lower() for p in r.findall("part") if p.attrib.get("crc")]
        znames = [z.strip() for z in r.attrib.get("zip", "").split("|") if z.strip()]
        crcs = set()
        for zn in znames:
            zp = find_zip(zn)
            if zp: crcs |= zcrcs(zp)
        if not parts or all(c in crcs for c in parts): continue
        rom_ok = False; miss_z = znames[0] if znames else "rom"
        if miss_z not in missing_zips: missing_zips.append(miss_z)
    tag, fn, ok, info, gb = hit
    print(f"  {name[:22]:22s} [{tag}] {info:8s} ({gb:4.1f}G)  ROMs:{'OK' if rom_ok else 'MISS '+miss_z}")

if missing_zips:
    print("  MISSING MAME ROMs: " + ", ".join(missing_zips))
    print(f"    Copy them to {card}/games/mame/ (or {card}/_Arcade/mame/ for offline SD)")
PY

echo ""
echo "--- Recent Feeder Log ---"
if [ -f /tmp/ldchd.log ]; then
    tail -n 10 /tmp/ldchd.log
elif [ -f /tmp/chd_feeder.log ]; then
    tail -n 10 /tmp/chd_feeder.log
else
    echo "  (no log yet)"
fi

echo ""
if [ -t 0 ]; then
    read -r -p "Press Enter to return to MiSTer..." || true
fi
exit 0

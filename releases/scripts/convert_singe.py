#!/usr/bin/env python3
"""Convert a Singe game folder's assets into the raw formats the core's Singe
engine reads from the game .tar.

Input : a Singe game folder (the one holding <game>.singe, PNG/TTF/WAV files).
Output: a staging folder containing singe/ with:
  manifest.txt          key=value lines (entry, overlay, font, sprite, sound)
  pal.bin               256 x RGB888, index 0 = transparent
  spr/<name>.spr        "SPR1" u16 w u16 h, w*h u8 palette indices
  fnt/<ttf>_<size>.fnt  "FNT1" 1-bpp glyph atlas for chars 0x20..0x7E
  snd/<name>.pcm        "PCM1" u32 rate u32 frames, s16le stereo 44.1 kHz
  lua/<name>.singe      scripts verbatim

Font sizes are taken from fontLoad("...ttf", N) calls in the scripts.
Uses Pillow when it is installed; otherwise (e.g. on the MiSTer) the pure-Python
singe_pure.py next to this script. Usage:
  python convert_singe.py <singe-game-folder> <out-folder> [--entry maddog.singe]
"""
import argparse
import os
import re
import struct
import sys
import wave

try:
    from PIL import Image, ImageFont
except ImportError:
    Image = ImageFont = None
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import singe_pure

OVERLAY = "360x240"
COLOR_RE = re.compile(r'colorForeground\s*\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)')
FONT_RE = re.compile(r'fontLoad\s*\(\s*(?:\w+\s*\.\.\s*)?"([^"]+)"\s*,\s*(\d+)\s*\)')
FIRST, LAST = 0x20, 0x7E


def listdir(d):
    """Folder entries minus macOS "._" resource-fork files, which copies from a Mac leave behind."""
    return [f for f in os.listdir(d) if not f.startswith("._")]


def base(p):
    return os.path.basename(p.replace("\\", "/"))


# ---------------------------------------------------------------- sprites
def script_colors(src, scripts):
    """Literal colorForeground(r,g,b) colours, reserved exactly in the palette."""
    cols = []
    for s in scripts:
        with open(os.path.join(src, s), encoding="latin-1") as fh:
            for r, g, b in COLOR_RE.findall(fh.read()):
                c = (min(int(r), 255), min(int(g), 255), min(int(b), 255))
                if c not in cols:
                    cols.append(c)
    return cols[:64]


def convert_sprites_pure(src, out, man, fixed):
    """convert_sprites without Pillow: same palette layout, median cut in Python."""
    pngs = sorted(f for f in listdir(src) if f.lower().endswith(".png"))
    imgs = [(f, singe_pure.read_png(os.path.join(src, f))) for f in pngs]
    counts = {}
    for _, (w, h, px) in imgs:
        for i in range(0, len(px), 4):
            if px[i + 3] >= 128:
                c = (px[i], px[i + 1], px[i + 2])
                counts[c] = counts.get(c, 0) + 1
    nq = 255 - len(fixed)
    qpal = singe_pure.median_cut(counts or {(0, 0, 0): 1}, nq)
    nearest = singe_pure.Nearest(qpal)
    qpal_flat = [v for c in qpal for v in c] + [0] * (3 * (nq - len(qpal)))
    pal = [0, 0, 0] + [v for c in fixed for v in c] + qpal_flat
    with open(os.path.join(out, "pal.bin"), "wb") as fh:
        fh.write(bytes(pal))
    base_idx = 1 + len(fixed)
    os.makedirs(os.path.join(out, "spr"), exist_ok=True)
    for f, (w, h, px) in imgs:
        data = bytes(nearest((px[i], px[i + 1], px[i + 2])) + base_idx if px[i + 3] >= 128 else 0
                     for i in range(0, len(px), 4))
        name = os.path.splitext(f)[0] + ".spr"
        with open(os.path.join(out, "spr", name), "wb") as fh:
            fh.write(b"SPR1" + struct.pack("<HH", w, h) + data)
        man.append(f"sprite={f}:{name}")


def convert_sprites(src, out, man, fixed):
    if Image is None:
        return convert_sprites_pure(src, out, man, fixed)
    pngs = sorted(f for f in listdir(src) if f.lower().endswith(".png"))
    imgs = [(f, Image.open(os.path.join(src, f)).convert("RGBA")) for f in pngs]
    # One shared palette: index 0 transparent, then the script's text colours
    # exactly, then the sprite colours quantized into what is left.
    opaque = []
    for _, im in imgs:
        opaque.extend(px[:3] for px in im.getdata() if px[3] >= 128)
    if not opaque:
        opaque = [(0, 0, 0)]
    strip = Image.new("RGB", (len(opaque), 1))
    strip.putdata(opaque)
    nq = 255 - len(fixed)
    q = strip.quantize(colors=nq, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    qpal = q.getpalette()[: nq * 3]
    qpal += [0] * (nq * 3 - len(qpal))
    fixed_flat = [v for c in fixed for v in c]
    pal = [0, 0, 0] + fixed_flat + qpal  # index 0 transparent
    with open(os.path.join(out, "pal.bin"), "wb") as fh:
        fh.write(bytes(pal))
    lut = {}
    palimg = Image.new("P", (1, 1))
    palimg.putpalette(qpal)
    base_idx = 1 + len(fixed)
    os.makedirs(os.path.join(out, "spr"), exist_ok=True)
    for f, im in imgs:
        w, h = im.size
        rgb = im.convert("RGB").quantize(palette=palimg, dither=Image.Dither.NONE)
        idx = list(rgb.getdata())
        alpha = im.getchannel("A").getdata()
        data = bytes((i + base_idx) if a >= 128 else 0 for i, a in zip(idx, alpha))
        name = os.path.splitext(f)[0] + ".spr"
        with open(os.path.join(out, "spr", name), "wb") as fh:
            fh.write(b"SPR1" + struct.pack("<HH", w, h) + data)
        man.append(f"sprite={f}:{name}")
        lut[f] = name


# ---------------------------------------------------------------- fonts
def _glyph_pil(font, ch):
    mask = font.getmask(ch, mode="1")
    w, h = mask.size
    bbox = font.getbbox(ch)  # (x0, y0, x1, y1) relative to origin at top
    xoff, yoff = (bbox[0], bbox[1]) if bbox else (0, 0)
    rows = [[1 if mask.getpixel((x, y)) else 0 for x in range(w)] for y in range(h)]
    return w, h, xoff, yoff, int(round(font.getlength(ch))), rows


def convert_font(ttf_path, size, out):
    if ImageFont is None:
        font = singe_pure.TTFont(ttf_path, size)
        ascent, descent = font.metrics()
        glyph = font.glyph
    else:
        font = ImageFont.truetype(ttf_path, size)
        ascent, descent = font.getmetrics()
        glyph = lambda ch: _glyph_pil(font, ch)
    entries, bitmap = [], bytearray()
    for c in range(FIRST, LAST + 1):
        w, h, xoff, yoff, adv, rows = glyph(chr(c))
        off = len(bitmap)
        rowbytes = (w + 7) // 8
        for bits in rows:
            row = bytearray(rowbytes)
            for x, v in enumerate(bits):
                if v:
                    row[x >> 3] |= 0x80 >> (x & 7)
            bitmap += row
        clamp = lambda v, lo, hi: max(lo, min(hi, v))
        entries.append(struct.pack("<BBbbBBHI", min(w, 255), min(h, 255),
                                   clamp(xoff, -128, 127), clamp(yoff, -128, 127),
                                   min(adv, 255), 0, 0, off))
    name = f"{os.path.splitext(base(ttf_path))[0]}_{size}.fnt"
    os.makedirs(os.path.join(out, "fnt"), exist_ok=True)
    with open(os.path.join(out, "fnt", name), "wb") as fh:
        fh.write(b"FNT1" + struct.pack("<BBH", min(ascent + descent, 255), min(ascent, 255), 0))
        fh.write(b"".join(entries))
        fh.write(bitmap)
    return name


def convert_fonts(src, out, scripts, man):
    seen = set()
    for s in scripts:
        with open(os.path.join(src, s), encoding="latin-1") as fh:
            for path, size in FONT_RE.findall(fh.read()):
                key = (base(path), int(size))
                if key in seen:
                    continue
                seen.add(key)
                ttf = os.path.join(src, key[0])
                if not os.path.isfile(ttf):
                    print(f"warning: font {key[0]} not found", file=sys.stderr)
                    continue
                name = convert_font(ttf, key[1], out)
                man.append(f"font={key[0]}:{key[1]}:{name}")


# ---------------------------------------------------------------- sounds
def to_s16_stereo_44k(path):
    with wave.open(path, "rb") as w:
        ch, sw, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    # decode to per-channel int lists
    if sw == 1:
        vals = [(b - 128) << 8 for b in raw]
    elif sw == 2:
        vals = list(struct.unpack(f"<{len(raw)//2}h", raw))
    elif sw == 3:
        vals = [int.from_bytes(raw[i:i+3], "little", signed=True) >> 8 for i in range(0, len(raw), 3)]
    elif sw == 4:
        vals = [v >> 16 for v in struct.unpack(f"<{len(raw)//4}i", raw)]
    else:
        raise ValueError(f"{path}: unsupported sample width {sw}")
    frames = [vals[i:i+ch] for i in range(0, len(vals) - ch + 1, ch)]
    lr = [(f[0], f[0]) if ch == 1 else (f[0], f[1]) for f in frames]
    if rate != 44100 and lr:  # linear resample
        step = rate / 44100.0
        outn = int(len(lr) / step)
        res = []
        for i in range(outn):
            p = i * step
            j = int(p)
            t = p - j
            a = lr[j]
            b = lr[min(j + 1, len(lr) - 1)]
            res.append((int(a[0] + (b[0] - a[0]) * t), int(a[1] + (b[1] - a[1]) * t)))
        lr = res
    return lr


def convert_sounds(src, out, man):
    wavs = sorted(f for f in listdir(src) if f.lower().endswith(".wav"))
    if not wavs:
        return
    os.makedirs(os.path.join(out, "snd"), exist_ok=True)
    for f in wavs:
        lr = to_s16_stereo_44k(os.path.join(src, f))
        name = os.path.splitext(f)[0] + ".pcm"
        with open(os.path.join(out, "snd", name), "wb") as fh:
            fh.write(b"PCM1" + struct.pack("<II", 44100, len(lr)))
            fh.write(b"".join(struct.pack("<hh", l, r) for l, r in lr))
        man.append(f"sound={f}:{name}")


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("out")
    ap.add_argument("--entry", help="entry script (default: <folder>.singe)")
    a = ap.parse_args()
    src = a.src
    scripts = sorted(f for f in listdir(src) if f.lower().endswith(".singe"))
    if not scripts:
        sys.exit("no .singe scripts found")
    entry = a.entry or (os.path.basename(os.path.normpath(src)) + ".singe")
    if entry not in scripts:
        sys.exit(f"entry script {entry} not found; pass --entry")
    out = os.path.join(a.out, "singe")
    os.makedirs(os.path.join(out, "lua"), exist_ok=True)
    man = [f"entry={entry}", f"overlay={OVERLAY}"]
    convert_sprites(src, out, man, script_colors(src, scripts))
    convert_fonts(src, out, scripts, man)
    convert_sounds(src, out, man)
    # Scripts plus the config files they read at boot (e.g. maddog.cfg)
    cfgs = sorted(f for f in listdir(src) if f.lower().endswith(".cfg"))
    for s in scripts + cfgs:
        with open(os.path.join(src, s), "rb") as fi, open(os.path.join(out, "lua", s), "wb") as fo:
            fo.write(fi.read())
    with open(os.path.join(out, "manifest.txt"), "w", newline="\n") as fh:
        fh.write("\n".join(man) + "\n")
    print(f"wrote {out}: {len(man) - 2} assets, {len(scripts)} scripts")


if __name__ == "__main__":
    main()

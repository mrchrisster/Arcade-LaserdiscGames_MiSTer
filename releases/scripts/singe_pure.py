#!/usr/bin/env python3
"""Pure-Python stand-ins for the parts of Pillow that convert_singe.py needs, so the
converter also runs on the MiSTer, whose Python has no Pillow:

  read_png(path)             -> (w, h, rgba bytes)       all PNG colour types and depths, Adam7
  median_cut(colours, n)     -> list of up to n (r, g, b)
  Nearest(palette)           -> callable colour -> palette index
  TTFont(path, size)         -> .metrics() (ascent, descent) and .glyph(ch) ->
                                (w, h, xoff, yoff, advance, rows of 0/1 lists)

The rasterizer fills TrueType outlines (quadratic curves, simple and composite glyphs) at
pixel centres with the non-zero rule, unhinted. Glyph offsets are relative to the pen x and
the TOP of the line (ascent above the baseline), the same convention as Pillow's "la" anchor.
"""
import math
import struct
import zlib


# ---------------------------------------------------------------------------------- PNG
def _paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def _unfilter(data, pos, w, h, bpp_bits, channels):
    """Undo the per-row filters of one (sub)image; returns (rows, new pos)."""
    stride = (w * bpp_bits + 7) // 8
    bpp = max(1, bpp_bits // 8)
    rows, prev = [], bytearray(stride)
    for _ in range(h):
        ft = data[pos]
        line = bytearray(data[pos + 1:pos + 1 + stride])
        pos += 1 + stride
        if ft == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 255
        elif ft == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 255
        elif ft == 3:
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 255
        elif ft == 4:
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                ul = prev[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + _paeth(left, prev[i], ul)) & 255
        rows.append(line)
        prev = line
    return rows, pos


def _samples(line, w, depth, channels):
    """Row bytes -> list of w tuples of channel values scaled to 0..255."""
    n = w * channels
    if depth == 8:
        v = list(line[:n])
    elif depth == 16:
        v = list(line[0:2 * n:2])
    else:
        per = 8 // depth
        mask = (1 << depth) - 1
        v = [(line[i // per] >> (8 - depth * (i % per + 1))) & mask for i in range(n)]
    return [tuple(v[i * channels:(i + 1) * channels]) for i in range(w)]


def read_png(path):
    with open(path, "rb") as fh:
        return _png(fh.read(), path)


def read_png_bytes(data):
    """-> (width, height, RGBA bytes)"""
    return _png(data, "picture")


def _png(d, path):
    if d[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(path + ": not a PNG")
    pos, idat, plte, trns = 8, [], None, None
    while pos < len(d):
        ln, typ = struct.unpack(">I4s", d[pos:pos + 8])
        body = d[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif typ == b"PLTE":
            plte = [tuple(body[i:i + 3]) for i in range(0, len(body), 3)]
        elif typ == b"tRNS":
            trns = body
        elif typ == b"IDAT":
            idat.append(body)
        elif typ == b"IEND":
            break
    raw = zlib.decompress(b"".join(idat))
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    bits = depth * channels
    px = [[None] * w for _ in range(h)]
    passes = ([(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2),
               (0, 1, 1, 2)] if interlace else [(0, 0, 1, 1)])
    rpos = 0
    for x0, y0, dx, dy in passes:
        pw, ph = (w - x0 + dx - 1) // dx, (h - y0 + dy - 1) // dy
        if pw <= 0 or ph <= 0:
            continue
        rows, rpos = _unfilter(raw, rpos, pw, ph, bits, channels)
        for j, line in enumerate(rows):
            y = y0 + j * dy
            for i, s in enumerate(_samples(line, pw, depth, channels)):
                px[y][x0 + i * dx] = s
    scale = 255 // ((1 << depth) - 1) if depth < 8 and ctype != 3 else 1
    tkey = None
    if trns is not None and ctype in (0, 2):
        vals = struct.unpack(">%dH" % (len(trns) // 2), trns)
        tkey = tuple((v >> 8 if depth == 16 else v) * scale for v in vals)
    out = bytearray()
    for row in px:
        for s in row:
            if ctype == 3:
                i = s[0]
                r, g, b = plte[i] if i < len(plte) else (0, 0, 0)
                a = trns[i] if trns is not None and i < len(trns) else 255
            elif ctype in (0, 4):
                r = g = b = s[0] * scale
                a = s[1] if ctype == 4 else (0 if tkey == (r,) else 255)
            else:
                r, g, b = s[0], s[1], s[2]
                a = s[3] if ctype == 6 else (0 if tkey == (r, g, b) else 255)
            out += bytes((r, g, b, a))
    return w, h, bytes(out)


# --------------------------------------------------------------------------- palette
def median_cut(counts, n):
    """counts: {(r, g, b): pixels}. Returns up to n colours (count-weighted box means)."""
    cols = list(counts.items())
    if len(cols) <= n:
        return [c for c, _ in sorted(cols, key=lambda kv: -kv[1])]
    boxes = [cols]
    while len(boxes) < n:
        best, bi, bc = -1, -1, 0
        for i, bx in enumerate(boxes):
            if len(bx) < 2:
                continue
            for ch in range(3):
                vs = [c[ch] for c, _ in bx]
                rng = max(vs) - min(vs)
                if rng > best:
                    best, bi, bc = rng, i, ch
        if bi < 0:
            break
        bx = sorted(boxes.pop(bi), key=lambda kv: kv[0][bc])
        total, acc, cut = sum(k for _, k in bx), 0, 1
        for j, (_, k) in enumerate(bx):
            acc += k
            if acc * 2 >= total:
                cut = min(max(j + 1, 1), len(bx) - 1)
                break
        boxes += [bx[:cut], bx[cut:]]
    pal = []
    for bx in boxes:
        t = sum(k for _, k in bx)
        pal.append(tuple(int(round(sum(c[ch] * k for c, k in bx) / t)) for ch in range(3)))
    return pal


class Nearest:
    def __init__(self, palette):
        self.pal = palette
        self.cache = {}

    def __call__(self, c):
        i = self.cache.get(c)
        if i is None:
            r, g, b = c
            i = min(range(len(self.pal)), key=lambda k: (self.pal[k][0] - r) ** 2 +
                    (self.pal[k][1] - g) ** 2 + (self.pal[k][2] - b) ** 2)
            self.cache[c] = i
        return i


# --------------------------------------------------------------------------- TrueType
class TTFont:
    THRESH = 0.35       # fraction of a pixel that must be covered to set it
    def __init__(self, path, size):
        with open(path, "rb") as fh:
            self.d = d = fh.read()
        n = struct.unpack(">H", d[4:6])[0]
        self.t = {d[12 + 16 * i:16 + 16 * i].decode("latin-1"):
                  struct.unpack(">II", d[20 + 16 * i:28 + 16 * i]) for i in range(n)}
        upem = struct.unpack(">H", self._tab("head")[18:20])[0]
        self.loc_long = struct.unpack(">h", self._tab("head")[50:52])[0]
        hh = self._tab("hhea")
        asc, desc = struct.unpack(">hh", hh[4:8])
        if asc == 0 and desc == 0 and "OS/2" in self.t:        # FreeType's fallback
            asc, desc = struct.unpack(">hh", self._tab("OS/2")[68:72])
        self.nhm = struct.unpack(">H", hh[34:36])[0]
        self.s = size / upem
        self.ascent = math.ceil(asc * self.s)
        self.descent = -math.floor(desc * self.s)
        self.numg = struct.unpack(">H", self._tab("maxp")[4:6])[0]
        self.cmap = self._read_cmap()

    def _tab(self, tag):
        off, ln = self.t[tag]
        return self.d[off:off + ln]

    def metrics(self):
        return self.ascent, self.descent

    def _read_cmap(self):
        c = self._tab("cmap")
        n = struct.unpack(">H", c[2:4])[0]
        subs = [struct.unpack(">HHI", c[4 + 8 * i:12 + 8 * i]) for i in range(n)]
        subs.sort(key=lambda s: (s[0], s[1]) != (3, 1))       # prefer Windows Unicode BMP
        for _, _, off in subs:
            fmt = struct.unpack(">H", c[off:off + 2])[0]
            if fmt == 4:
                segx2 = struct.unpack(">H", c[off + 6:off + 8])[0]
                seg = segx2 // 2
                ends = struct.unpack(">%dH" % seg, c[off + 14:off + 14 + segx2])
                p = off + 16 + segx2
                starts = struct.unpack(">%dH" % seg, c[p:p + segx2])
                deltas = struct.unpack(">%dh" % seg, c[p + segx2:p + 2 * segx2])
                ro_pos = p + 2 * segx2
                ros = struct.unpack(">%dH" % seg, c[ro_pos:ro_pos + segx2])
                m = {}
                for k in range(seg):
                    for ch in range(max(starts[k], 0x20), min(ends[k], 0x7E) + 1):
                        if ros[k] == 0:
                            g = (ch + deltas[k]) & 0xFFFF
                        else:
                            a = ro_pos + 2 * k + ros[k] + 2 * (ch - starts[k])
                            g = struct.unpack(">H", c[a:a + 2])[0]
                            g = (g + deltas[k]) & 0xFFFF if g else 0
                        m[ch] = g
                return m
            if fmt == 0:
                return {ch: c[off + 6 + ch] for ch in range(0x20, 0x7F)}
        return {}

    def _advance(self, g):
        hm = self._tab("hmtx")
        i = min(g, self.nhm - 1)
        return struct.unpack(">H", hm[4 * i:4 * i + 2])[0]

    def _glyph_data(self, g):
        loca = self._tab("loca")
        if self.loc_long:
            a, b = struct.unpack(">II", loca[4 * g:4 * g + 8])
        else:
            a, b = (v * 2 for v in struct.unpack(">HH", loca[2 * g:2 * g + 4]))
        off = self.t["glyf"][0]
        return self.d[off + a:off + b]

    def _contours(self, g, depth=0):
        """List of contours, each a list of (x, y, on_curve) in font units."""
        gd = self._glyph_data(g)
        if len(gd) < 10 or depth > 8:
            return []
        nc = struct.unpack(">h", gd[:2])[0]
        if nc >= 0:
            ends = struct.unpack(">%dH" % nc, gd[10:10 + 2 * nc])
            npts = ends[-1] + 1 if nc else 0
            p = 10 + 2 * nc
            p += 2 + struct.unpack(">H", gd[p:p + 2])[0]         # skip instructions
            flags = []
            while len(flags) < npts:
                f = gd[p]
                p += 1
                flags.append(f)
                if f & 8:
                    flags += [f] * gd[p]
                    p += 1
            flags = flags[:npts]
            coords = []
            for short, same in ((2, 16), (4, 32)):
                v, vals = 0, []
                for f in flags:
                    if f & short:
                        dv = gd[p]
                        p += 1
                        v += dv if f & same else -dv
                    elif not f & same:
                        v += struct.unpack(">h", gd[p:p + 2])[0]
                        p += 2
                    vals.append(v)
                coords.append(vals)
            pts = [(coords[0][i], coords[1][i], flags[i] & 1) for i in range(npts)]
            out, s = [], 0
            for e in ends:
                out.append(pts[s:e + 1])
                s = e + 1
            return out
        out, p = [], 10                                         # composite glyph
        while True:
            fl, sub = struct.unpack(">HH", gd[p:p + 4])
            p += 4
            if fl & 1:
                a1, a2 = struct.unpack(">hh", gd[p:p + 4])
                p += 4
            else:
                a1, a2 = struct.unpack(">bb", gd[p:p + 2])
                p += 2
            xx, xy, yx, yy = 1.0, 0.0, 0.0, 1.0
            if fl & 8:
                xx = yy = struct.unpack(">h", gd[p:p + 2])[0] / 16384.0
                p += 2
            elif fl & 0x40:
                xx, yy = (v / 16384.0 for v in struct.unpack(">hh", gd[p:p + 4]))
                p += 4
            elif fl & 0x80:
                xx, xy, yx, yy = (v / 16384.0 for v in struct.unpack(">hhhh", gd[p:p + 8]))
                p += 8
            dx, dy = (a1, a2) if fl & 2 else (0, 0)            # point matching: ignored
            for con in self._contours(sub, depth + 1):
                out.append([(x * xx + y * yx + dx, x * xy + y * yy + dy, on) for x, y, on in con])
            if not fl & 0x20:
                break
        return out

    def _edges(self, contours):
        """Flatten quadratic contours into line segments in pixel space (y down from the top)."""
        s, asc = self.s, self.ascent
        segs = []
        for con in contours:
            if not con:
                continue
            pts = [(x * s, asc - y * s, on) for x, y, on in con]
            # make the contour start on an on-curve point
            k = next((i for i, p in enumerate(pts) if p[2]), None)
            if k is None:
                a, b = pts[0], pts[1 % len(pts)]
                pts.insert(0, ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, 1))
                k = 0
            pts = pts[k:] + pts[:k]
            pts.append(pts[0])
            cur, ctrl = pts[0][:2], None
            for x, y, on in pts[1:]:
                if on:
                    if ctrl is None:
                        segs.append((cur, (x, y)))
                    else:
                        segs += self._quad(cur, ctrl, (x, y))
                        ctrl = None
                    cur = (x, y)
                else:
                    if ctrl is not None:
                        mid = ((ctrl[0] + x) / 2, (ctrl[1] + y) / 2)
                        segs += self._quad(cur, ctrl, mid)
                        cur = mid
                    ctrl = (x, y)
        return segs

    @staticmethod
    def _quad(p0, p1, p2):
        n = max(2, min(16, int(math.hypot(p2[0] - p0[0], p2[1] - p0[1]) / 2) + 2))
        out, prev = [], p0
        for i in range(1, n + 1):
            t = i / n
            u = 1 - t
            q = (u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0],
                 u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1])
            out.append((prev, q))
            prev = q
        return out

    def glyph(self, ch):
        g = self.cmap.get(ord(ch), 0)
        adv = int(round(self._advance(g) * self.s))
        segs = self._edges(self._contours(g))
        if not segs:
            return 0, 0, 0, 0, adv, []
        ys = [v for a, b in segs for v in (a[1], b[1])]
        y0, y1 = int(math.floor(min(ys))), int(math.ceil(max(ys)))
        # 4x4 supersampling; a pixel is ink when at least THRESH of it is covered. Thin strokes
        # of small sizes would vanish with a single centre sample (FreeType's mono renderer
        # keeps them with hinting and drop-out control, which this does not have).
        SS = 4
        ink = {}
        for py in range(y0, y1 + 1):
            cov = {}
            for sub in range(SS):
                cy = py + (sub + 0.5) / SS
                xs = []
                for (ax, ay), (bx, by) in segs:
                    if (ay <= cy < by) or (by <= cy < ay):
                        xs.append((ax + (cy - ay) * (bx - ax) / (by - ay), 1 if by > ay else -1))
                xs.sort()
                wind = 0
                for x, d in xs:
                    before = wind
                    wind += d
                    if before == 0 and wind != 0:
                        start = x
                    elif before != 0 and wind == 0:
                        a0, a1 = int(math.ceil(start * SS - 0.5)), int(math.ceil(x * SS - 0.5))
                        for sx in range(a0, a1):
                            px = sx // SS
                            cov[px] = cov.get(px, 0) + 1
            row = {px for px, n in cov.items() if n >= self.THRESH * SS * SS}
            if row:
                ink[py] = row
        if not ink:
            return 0, 0, 0, 0, adv, []
        top, bot = min(ink), max(ink)
        left = min(min(r) for r in ink.values())
        right = max(max(r) for r in ink.values())
        w, h = right - left + 1, bot - top + 1
        rows = [[1 if (left + x) in ink.get(top + y, ()) else 0 for x in range(w)] for y in range(h)]
        return w, h, left, top, adv, rows

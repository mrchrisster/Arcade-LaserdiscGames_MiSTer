#!/usr/bin/env python3
"""The Firefox film as chdman extractld writes it: raw 720x524 YUY2 pictures and 48 kHz sound in one AVI.
usage: film.py FILM.avi [STEP]   prints the Philips codes of every STEP-th picture and checks the frame numbers"""
import struct, sys

W, H = 720, 524


class Film:
    """Positions of all pictures and sound pieces, without an AVI index."""
    def __init__(self, path):
        self.f = f = open(path, 'rb')
        f.seek(0, 2)
        end = f.tell()
        self.pic, self.snd, pos = [], [], 0
        while pos + 12 <= end:                          # RIFF AVI, then RIFF AVIX pieces
            f.seek(pos)
            tag, size, kind = struct.unpack('<4sI4s', f.read(12))
            if tag != b'RIFF':
                break
            p, stop = pos + 12, min(end, pos + 8 + size) if size else end
            while p + 12 <= stop:
                f.seek(p)
                t, n, k = struct.unpack('<4sI4s', f.read(12))
                if t == b'LIST' and k == b'movi':
                    q, last = p + 12, min(stop, p + 8 + n) if n else stop
                    while q + 8 <= last:
                        f.seek(q)
                        c, m = struct.unpack('<4sI', f.read(8))
                        if c[2:] in (b'db', b'dc') and q + 8 + m <= end:
                            self.pic.append(q + 8)
                        elif c[2:] == b'wb' and q + 8 + m <= end:
                            self.snd.append((q + 8, m))
                        q += 8 + m + (m & 1)
                p += 8 + n + (n & 1)
            pos = stop + (stop & 1)

    def rows(self, n, first, count):
        self.f.seek(self.pic[n] + first * W * 2)
        return self.f.read(count * W * 2)

    def codes(self, n):
        """Codes of lines 17 and 18: upper field, lower field."""
        b = self.rows(n, 34, 4)
        return [code(b[y * W * 2:(y + 1) * W * 2:2]) for y in (0, 2, 1, 3)]

    def sound(self):
        out = bytearray()
        for p, m in self.snd:
            self.f.seek(p)
            out += self.f.read(m)
        return bytes(out)


def code(line):
    """24 biphase bits of 2 us = 27 pixels; a one rises in the middle."""
    hi = [v > 128 for v in line]
    t = [i for i in range(1, W) if hi[i] != hi[i - 1]]
    if len(t) < 24:
        return None
    x, bits = t[0], [hi[t[0]]]
    while len(bits) < 24:
        c = [e for e in t if 20 <= e - x <= 34]
        if not c:
            return None
        x = min(c, key=lambda e: abs(e - x - 27))
        bits.append(hi[x])
    return int(''.join('01'[b] for b in bits), 2)


def number(c):
    """Frame number of a code Fxxxxx, else None."""
    if c is None or c >> 20 != 15:
        return None
    d = '%05X' % (c & 0x7FFFF)
    return int(d) if d.isdigit() else None


if __name__ == '__main__':
    film = Film(sys.argv[1])
    print(len(film.pic), 'pictures,', len(film.snd), 'sound pieces,', sum(m for _, m in film.snd) // 4, 'samples')
    offs, step = {}, int(sys.argv[2]) if len(sys.argv) > 2 else 500
    for n in range(0, len(film.pic), step):
        c = film.codes(n)
        up, lo = number(c[0]) or number(c[1]), number(c[2]) or number(c[3])
        key = ('upper', up - n) if up is not None else ('lower', lo - n) if lo is not None else ('none', 0)
        offs.setdefault(key, []).append(n)
    for k, v in offs.items():
        print(k, len(v), 'times, first', v[0], 'last', v[-1], ['%06X' % x if x is not None else None for x in film.codes(v[0])])

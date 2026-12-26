#!/usr/bin/env python3
"""Convert the Freedom Fighter video for the MiSTer core.

usage: make_disc.py ffr.m2v ffr.ogg ROMS OUT.ffd [--frames FIRST LAST]
  ROMS   the ROM zip (ffr_conv.zip) or a folder with FFPIFU03.BIN: its scene table tells the core what to read ahead

Needs Python 3.7+ and ffmpeg 5.1 or newer. The whole disc takes a few minutes and about 4 GB.

File: slots of 96 KB. Slot 0 is a header; disc frame D is slot D + 1. All numbers are little endian.
  slot 0   "FFDISC01", u32 number of frames, u32 slot size
  00  u32 "FFDV", u16 frame, u16 frame that usually follows
  08  u16 start and u16 length of the first field, then of the second (in 8-byte words)
  10  u16 number of sound samples
  40  quantiser table of the first field (64 bytes, zigzag order), 80 of the second
  C0  sound: 48 kHz, 16 bit, left and right
  1A00 the two fields: JPEG entropy data, 720x240, 4:2:0, standard Huffman tables, no byte stuffing
The first field is the lower one of picture D + 15 of ffr.m2v, the second the upper one of picture D + 16.
"""
import argparse, os, struct, subprocess, sys, threading, time, zipfile

SLOT, AUDIO, VIDEO, OFFSET = 0x18000, 0xC0, 0x1A00, 15
ROOM = (SLOT - VIDEO) // 8
QUALITY = (1, 2, 3, 4, 5, 7, 10, 16, 28)


def pif_rom(path):
    """The PIF ROM in CPU order (its data lines are swapped on the board)."""
    if os.path.isdir(path):
        raw = open(os.path.join(path, 'FFPIFU03.BIN'), 'rb').read()
    else:
        with zipfile.ZipFile(path) as z:
            raw = z.read(next(n for n in z.namelist() if os.path.basename(n).upper() == 'FFPIFU03.BIN'))
    src = (7, 6, 0, 4, 3, 2, 1, 5)                      # CPU bit b comes from ROM bit src[b]
    table = bytes(sum(((v >> s) & 1) << b for b, s in enumerate(src)) for v in range(256))
    return raw.translate(table)


def followers(rom):
    """For every disc frame the one the game shows next, from the scene table at C680."""
    word = lambda a: rom[a - 0xC000] << 8 | rom[a - 0xBFFF]
    base, scenes = word(0xC01E), []
    for n in range(0x21F):
        y = 0xC680 + word(0xC680 + 2 * n)
        if not 0xC000 <= y < 0xFFF0 or word(y) == 0xFFFF:
            continue
        f, y, runs = (2 * word(y) + base) & 0xFFFF, y + 2, []
        while y < 0xFFFE:
            a, b = rom[y - 0xC000], rom[y - 0xBFFF]
            y += 2
            count, length = (((a >> 4) & 7) + 1, ((a & 15) + 1) * 2) if a & 128 else (1, (a + 1) * 2)
            for _ in range(count):
                runs.append((f, length))
                f = (f + length + 2 * (b - 256 if b & 128 else b)) & 0xFFFF
            if b == 0xFF:
                break
        scenes.append(runs)
    nxt = {}
    for i, runs in enumerate(scenes):
        starts = [f for f, _ in runs[1:]] + [scenes[i + 1][0][0] if i + 1 < len(scenes) else 0]
        for (f, length), after in zip(runs, starts):
            for k in range(length):
                nxt.setdefault(f + k, f + k + 1 if k < length - 1 else after)
    return nxt, len(scenes)


class Fields:
    """All fields of the video as JPEG at one quality, in display order: 2n = upper field of picture n, 2n+1 = lower."""
    def __init__(self, video, q, vf='setfield=tff,separatefields'):
        self.p = subprocess.Popen(['ffmpeg', '-v', 'error', '-i', video, '-an', '-vf', vf, '-c:v', 'mjpeg', '-huffman', 'default',
                                   '-pix_fmt', 'yuvj420p', '-qmin', '1', '-q:v', str(q), '-fps_mode', 'passthrough', '-f', 'mjpeg', '-'], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.buf, self.pos = b'', 0

    def __next__(self):
        while True:
            end = self.buf.find(b'\xff\xd9', self.pos)
            if end >= 0:
                j, self.pos = self.buf[self.pos:end], end + 2
                return self.split(j)
            more = self.p.stdout.read(1 << 20)
            if not more:
                raise StopIteration
            self.buf, self.pos = self.buf[self.pos:] + more, 0

    @staticmethod
    def split(j):
        i, quant = 2, []
        while True:
            kind, n = j[i + 1], j[i + 2] << 8 | j[i + 3]
            seg = j[i + 4:i + 2 + n]
            i += 2 + n
            if kind == 0xDB:
                quant += [seg[k + 1:k + 65] for k in range(0, len(seg), 65)]
            elif kind == 0xC0 and (seg[1:5] != b'\0\xf0\x02\xd0' or seg[6:15:3] != b'\x01\x02\x03' or seg[7] != 0x22):
                sys.exit('unexpected picture format: the video must be 720x480')
            elif kind == 0xDD:
                sys.exit('unexpected restart markers')
            elif kind == 0xDA:
                break
        if any(q != quant[0] for q in quant):
            sys.exit('unexpected second quantiser table')
        return quant[0], j[i:].replace(b'\xff\0', b'\xff')


def main():
    ap = argparse.ArgumentParser(description='Convert the Freedom Fighter video for the MiSTer core.')
    ap.add_argument('video'); ap.add_argument('sound'); ap.add_argument('roms'); ap.add_argument('out')
    ap.add_argument('--frames', nargs=2, type=int, metavar=('FIRST', 'LAST'), help='only these disc frames (for tests; the file keeps its layout)')
    a = ap.parse_args()
    nxt, count = followers(pif_rom(a.roms))
    if count < 500:
        sys.exit('the scene table was not found: wrong FFPIFU03.BIN')
    print(f'{count} scenes in the game')
    pcm = subprocess.run(['ffmpeg', '-v', 'error', '-i', a.sound, '-f', 's16le', '-ar', '48000', '-ac', '2', '-'], stdout=subprocess.PIPE, check=True).stdout
    src = [Fields(a.video, q) for q in QUALITY]
    first, last = a.frames or (0, 65000)
    used, worst, t, frames, lower = {}, 0, time.time(), 0, None
    with open(a.out, 'wb') as f:
        f.write(b'\0' * SLOT)
        pic = 0
        while True:
            got = [None] * len(src)                     # one picture (two fields) at every quality

            def read(i):
                try:
                    got[i] = (next(src[i]), next(src[i]))
                except StopIteration:
                    pass
            ts = [threading.Thread(target=read, args=(i,)) for i in range(len(src))]
            [x.start() for x in ts]; [x.join() for x in ts]
            if None in got:
                break
            d = pic - OFFSET - 1                        # this picture's upper field ends disc frame d
            if d > last:
                break
            if lower and d >= first:
                for i, q in enumerate(QUALITY):
                    (q1, s1), (q0, s0) = lower[i], got[i][0]
                    n1, n0 = (len(s1) + 15) // 8, (len(s0) + 15) // 8
                    if n1 + n0 <= ROOM:
                        break
                else:
                    sys.exit(f'frame {d} does not fit')
                used[q] = used.get(q, 0) + 1
                worst = max(worst, n1 + n0)
                at = round((d + OFFSET + 0.5) * 1001 / 30000 * 48000)
                snd = pcm[at * 4:(at + 1602) * 4]
                slot = struct.pack('<4sHH4HH', b'FFDV', d, nxt.get(d, d + 1) & 0xFFFF, VIDEO // 8, n1, VIDEO // 8 + n1, n0, len(snd) // 4)
                slot = slot.ljust(0x40, b'\0') + q1 + q0
                slot = (slot + snd).ljust(VIDEO, b'\0') + s1.ljust(n1 * 8, b'\0') + s0.ljust(n0 * 8, b'\0')
                f.seek((d + 1) * SLOT)
                f.write(slot.ljust(SLOT, b'\0'))
                frames = d + 1
            lower = [g[1] for g in got]
            pic += 1
            if pic % 1000 == 0:
                print(f'  picture {pic}, {pic / (time.time() - t):.0f} per second', flush=True)
        f.seek(0)
        f.write(struct.pack('<8sII', b'FFDISC01', frames, SLOT))
    for s in src:
        s.p.kill()
    if not frames:
        sys.exit('no pictures: is ffmpeg installed and the video file right?')
    print(f'{frames} frames, quality levels used {used}, fullest slot {worst * 100 // ROOM}%, {time.time() - t:.0f} s')


if __name__ == '__main__':
    main()

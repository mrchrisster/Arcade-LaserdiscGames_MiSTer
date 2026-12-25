#!/usr/bin/env python3
"""Convert the Star Rider film for the MiSTer core.

usage: make_disc.py FILM.avi OUT.ffd [--frames FIRST LAST] [--offset N]
  FILM.avi  the capture, 760x488 interlaced. From a CHD: chdman extractld -i starrider.chd -o FILM.avi (24 GB)

Needs Python 3.7+ and ffmpeg 5.1 or newer. File format: tools/ff/make_disc.py. Disc frame D is picture D - OFFSET of the film.

Geometry, measured on the track code strip: a bit of 2 us is 29.3 film pixels, the first one starts at pixel 17.6, and the
strip fills field lines 228-241. The core has 27 pixels per bit and wants the strip on lines 226-239.
So 755 film pixels become 696, and the picture moves up two lines. The code reader starts at the first bit, wherever it is.
The first field is the upper one. The file does not say so, and ffmpeg would take the lower one first: hence setfield.
Left edge 17: puts the middle of the film where NTSC has it. Then the rear-view mirror is centred between the game's
panels, and they cover the text beside it.
"""
import argparse, struct, subprocess, sys, threading, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'ff'))
from make_disc import Fields, ROOM, SLOT, VIDEO     # noqa: E402

VF = 'setfield=tff,separatefields,crop=755:240:0:2,scale=696:240:flags=lanczos,pad=720:240:17:0:black'
OFFSET = 1
QUALITY = (2, 3, 4, 5, 7, 10, 16, 28)       # level 1 rarely fits, and its fullest rows take the decoder too long


def main():
    ap = argparse.ArgumentParser(description='Convert the Star Rider film for the MiSTer core.')
    ap.add_argument('film'); ap.add_argument('out')
    ap.add_argument('--frames', nargs=2, type=int, metavar=('FIRST', 'LAST'), help='only these disc frames (for tests; the file keeps its layout)')
    ap.add_argument('--offset', type=int, default=OFFSET)
    a = ap.parse_args()
    first, last = a.frames or (0, 65000)
    pcm = subprocess.run(['ffmpeg', '-v', 'error', '-i', a.film, '-vn', '-f', 's16le', '-ar', '48000', '-ac', '2', '-'], stdout=subprocess.PIPE, check=True).stdout
    skip = max(0, first - a.offset)
    vf = VF if not skip else f'trim=start_frame={skip},' + VF
    src = [Fields(a.film, q, vf) for q in QUALITY]
    used, bad, good, worst, t, frames, pic = {}, [], None, 0, time.time(), 0, skip
    with open(a.out, 'wb') as f:
        f.write(b'\0' * SLOT)
        while pic + a.offset <= last:
            got = [None] * len(src)

            def read(i):
                try:
                    got[i] = (next(src[i]), next(src[i]))
                except StopIteration:
                    pass
            ts = [threading.Thread(target=read, args=(i,)) for i in range(len(src))]
            [x.start() for x in ts]; [x.join() for x in ts]
            if None in got:
                break
            d = pic + a.offset
            for i, q in enumerate(QUALITY):
                (q1, s1), (q0, s0) = got[i]             # upper field first
                n1, n0 = (len(s1) + 15) // 8, (len(s0) + 15) // 8
                if n1 + n0 <= ROOM:
                    break
            else:                                       # a corrupt picture of the capture: show the one before
                q1, s1, q0, s0, n1, n0 = good
                bad.append(d)
            good = q1, s1, q0, s0, n1, n0
            used[q] = used.get(q, 0) + 1
            worst = max(worst, n1 + n0)
            at = round(pic * 1001 / 30000 * 48000)
            snd = pcm[at * 4:(at + 1602) * 4].ljust(1602 * 4, b'\0')
            slot = struct.pack('<4sHH4HH', b'FFDV', d, d + 1 & 0xFFFF, VIDEO // 8, n1, VIDEO // 8 + n1, n0, 1602).ljust(0x40, b'\0') + q1 + q0
            slot = (slot + snd).ljust(VIDEO, b'\0') + s1.ljust(n1 * 8, b'\0') + s0.ljust(n0 * 8, b'\0')
            f.seek((d + 1) * SLOT)
            f.write(slot.ljust(SLOT, b'\0'))
            frames, pic = d + 1, pic + 1
            if pic % 1000 == 0:
                print(f'  picture {pic}, {(pic - skip) / (time.time() - t):.0f} per second', flush=True)
        f.seek(0)
        f.write(struct.pack('<8sII', b'FFDISC01', frames, SLOT))
    for s in src:
        s.p.kill()
    if not frames:
        sys.exit('no pictures: is ffmpeg installed and the film right?')
    if bad:
        print('corrupt pictures replaced by the one before:', *bad)
    print(f'{frames} frames, quality levels used {used}, fullest slot {worst * 100 // ROOM}%, {time.time() - t:.0f} s')


if __name__ == '__main__':
    main()

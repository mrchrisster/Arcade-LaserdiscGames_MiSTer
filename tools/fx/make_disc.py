#!/usr/bin/env python3
"""Convert the Firefox film for the MiSTer core.

usage: make_disc.py FILM.avi OUT.ffd [--frames FIRST LAST]
  FILM.avi  from the CHD: chdman extractld -i firefox.chd -o FILM.avi (40 GB)

Needs Python 3.7+ and ffmpeg 5.1 or newer. File format: tools/ff/make_disc.py.

By the Philips codes in the capture (tools/fx/film.py) the first field of disc frame D is the lower one of picture D and
the second the upper one of picture D + 1. The picture starts in row 21 of a field, where the core has it too.

The game's scenes lie on the disc in turns: four side by side in pieces of 30 frames, or five in pieces of 20. At the end
of a piece the game jumps to the next one of the same scene. follow() gives these jumps to the core's read-ahead; they
were recorded in MAME over eight long random games and nowhere contradicted (docs/Firefox.md).
"""
import argparse, struct, sys, threading, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'ff'))
from make_disc import Fields, ROOM, SLOT, VIDEO     # noqa: E402
from film import Film                               # noqa: E402

VF = 'setfield=tff,separatefields,crop=720:240:0:21'
QUALITY = (2, 3, 4, 5, 7, 10, 16, 28)


def follow(d):
    if 5400 < d <= 11940 and d % 30 == 0 or 22440 < d <= 23040 and d % 120 == 0:
        return d + 91
    if 4500 < d <= 5265 and d % 15 == 0:
        return d + 106 if d < 5265 else 5401
    if 19140 < d <= 22300 and d % 20 == 0:
        return d + 81
    return d + 1


def main():
    ap = argparse.ArgumentParser(description='Convert the Firefox film for the MiSTer core.')
    ap.add_argument('film'); ap.add_argument('out')
    ap.add_argument('--frames', nargs=2, type=int, metavar=('FIRST', 'LAST'), help='only these disc frames (for tests; the file keeps its layout)')
    a = ap.parse_args()
    first, last = a.frames or (1, 65000)
    pcm = Film(a.film).sound()
    src = [Fields(a.film, q, VF if first < 2 else f'trim=start_frame={first},' + VF) for q in QUALITY]
    used, worst, total, t, frames, lower, pic = {}, 0, 0, time.time(), 0, None, first if first > 1 else 0
    with open(a.out, 'wb') as f:
        f.write(b'\0' * SLOT)
        while pic - 1 <= last:
            got = [None] * len(src)                     # one picture (upper field, lower field) at every quality

            def read(i):
                try:
                    got[i] = (next(src[i]), next(src[i]))
                except StopIteration:
                    pass
            ts = [threading.Thread(target=read, args=(i,)) for i in range(len(src))]
            [x.start() for x in ts]; [x.join() for x in ts]
            if None in got:
                break
            d = pic - 1                                 # this picture's upper field ends disc frame d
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
                total += n1 + n0
                at = round((d + 0.5) * 1001 / 30000 * 48000)
                snd = pcm[at * 4:(at + 1602) * 4]
                slot = struct.pack('<4sHH4HH', b'FFDV', d, follow(d), VIDEO // 8, n1, VIDEO // 8 + n1, n0, len(snd) // 4).ljust(0x40, b'\0') + q1 + q0
                slot = (slot + snd).ljust(VIDEO, b'\0') + s1.ljust(n1 * 8, b'\0') + s0.ljust(n0 * 8, b'\0')
                f.seek((d + 1) * SLOT)
                f.write(slot.ljust(SLOT, b'\0'))
                frames = d + 1
            lower = [g[1] for g in got]
            pic += 1
            if pic % 1000 == 0:
                print(f'  picture {pic}, {(pic - first) / (time.time() - t):.0f} per second, {total * 8 // max(1, sum(used.values()))} bytes a frame', flush=True)
        f.seek(0)
        f.write(struct.pack('<8sII', b'FFDISC01', frames, SLOT))
    for s in src:
        s.p.kill()
    if not frames:
        sys.exit('no pictures: is ffmpeg installed and the film right?')
    print(f'{frames} frames, quality levels used {used}, fullest slot {worst * 100 // ROOM}%, {time.time() - t:.0f} s')


if __name__ == '__main__':
    main()

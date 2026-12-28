#!/usr/bin/env python3
"""Read the link log strip of a Firefox debug build (macro FX_LINK_LOG) from the scaler's picture buffer. Runs on the MiSTer.

usage: link_log.py SECONDS > log.txt
One line per field: field number, disc frame, disc field, moving, lock, player reset, the game's command bytes and the disc
line of the first one, the player's message bytes and the line of the first one."""
import mmap, os, sys, time

fd = os.open('/dev/mem', os.O_RDONLY)
m = mmap.mmap(fd, 0x1800000, mmap.MAP_SHARED, mmap.PROT_READ, offset=0x20000000)
end, seen = time.time() + float(sys.argv[1]), {}
out, last = [], None
while time.time() < end:
    for buf in (0, 0x800000, 0x1000000):
        h = m[buf:buf + 16]
        head, w, ht, step = h[2] << 8 | h[3], h[6] << 8 | h[7], h[8] << 8 | h[9], h[10] << 8 | h[11]
        if h[0] != 1 or w < 750 or ht < 400:
            continue
        for y in (460, 461):                                # one line of each field
            a = buf + head + y * step
            row = m[a:a + 750 * 3]
            bits = [row[(6 * i + 3) * 3] > 128 for i in range(125)]
            v = 0
            for b in bits:
                v = v << 1 | b
            if seen.get((buf, y)) != v:
                seen[(buf, y)] = v
                out.append((time.time(), v))
    time.sleep(0.004)
print(f'# {len(out)} raw', file=sys.stderr)
done = {}
for t, v in out:
    n = v >> 117
    if n in done and t - done[n] < 2:
        continue
    done[n] = t
    f = lambda at, k: v >> at & (1 << k) - 1
    cmd = f'{f(60, 24):06x}'
    print(f'{t:.3f} n{n:3d} fr{f(100, 17):6d} df{f(99, 1)} mv{f(98, 1)} lk{f(97, 1)} rs{f(96, 1)} | {f(93, 3)}x {cmd} @{f(84, 9):3d} | {f(57, 3)}x {f(0, 48):012x} @{f(48, 9):3d}')

#!/usr/bin/env python3
"""Build the stream for video_jump_tb: keyframes from the disc in jump order.

usage: jump_stream.py "Freedom Fighter/ffr.m2v" [--q 3] [--end 0|1] [--size WxH] [--n pictures] [--name jump]
Reads pieces of 16 real pictures, stamps each picture's number as a bar
code, encodes them as keyframes and splices them in an order full of jumps.
--end 1 puts an end-of-sequence code after every picture.
"""
import argparse, os, re, subprocess
ORDER = [0, 1, 2, 7, 8, 3, 12, 13, 4, 5, 15, 6]   # jumps +5, -5, +9, -9, +10, -9
ap = argparse.ArgumentParser()
ap.add_argument('src'); ap.add_argument('--q', default='3'); ap.add_argument('--end', type=int, default=1)
ap.add_argument('--at', type=float, default=.60)
ap.add_argument('--size', default='176x48'); ap.add_argument('--n', type=int, default=9)
ap.add_argument("--first", type=int, default=0); ap.add_argument('--name', default='jump')
ap.add_argument('--out', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build'))
a = ap.parse_args(); out = a.out
W, H = map(int, a.size.split('x')); ORDER = ORDER[a.first:a.first + a.n]
os.makedirs(out, exist_ok=True)
with open(a.src, 'rb') as f:
    f.seek(int(os.path.getsize(a.src) * a.at)); d = f.read(6_000_000)
d = d[d.find(b'\0\0\1\xb3'):]
ff = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-nostdin'][:-1]
# second field of picture n with first field of n+1 (BLOCKERS B-14), then a piece of it
raw = subprocess.run(ff + ['-f', 'mpegvideo', '-i', 'pipe:0', '-vf',
    f"setfield=tff,separatefields,select='gte(n\\,1)',weave=first_field=bottom,select='not(mod(n\\,5))',crop={W}:{H}:184:208,format=yuv420p",
    '-fps_mode', 'passthrough', '-frames:v', '16', '-f', 'rawvideo', 'pipe:1'], input=d, stdout=subprocess.PIPE).stdout
sz = W * H * 3 // 2
assert len(raw) == 16 * sz, len(raw)
b = bytearray(raw)
for n in range(16):
    row = b''.join(bytes([220 if n >> (3 - i) & 1 else 20]) * (W // 4) for i in range(4))
    for y in list(range(8)) + list(range(H - 8, H)):
        b[n * sz + y * W:n * sz + (y + 1) * W] = row
    for pl in (0, 1):
        o = n * sz + W * H + pl * (W * H // 4)
        for y in list(range(4)) + list(range(H // 2 - 4, H // 2)):
            b[o + y * W // 2:o + (y + 1) * W // 2] = bytes([128]) * (W // 2)
es = subprocess.run(ff + ['-f', 'rawvideo', '-pix_fmt', 'yuv420p', '-s', f'{W}x{H}', '-r', '30000/1001', '-i', 'pipe:0',
    '-c:v', 'mpeg2video', '-g', '1', '-bf', '0', '-qscale:v', a.q, '-flags', '+ildct+ilme', '-intra_vlc', '1', '-dc', '10',
    '-threads', '1', '-f', 'mpeg2video', 'pipe:1'], input=bytes(b), stdout=subprocess.PIPE).stdout
st = [m.start() for m in re.finditer(b'\0\0\1\xb3', es)] + [len(es)]
pics = [es[x:y] for x, y in zip(st, st[1:])]
assert len(pics) == 16, len(pics)
END = b'\0\0\1\xb7' + bytes(20)
s, tab = b'', [len(ORDER)]
for n in ORDER:
    p = pics[n].removesuffix(b'\0\0\1\xb7') + (END if a.end else b'')
    tab += [len(s), len(s) + len(p), n]; s += p
if not a.end: s += END; tab[-2] = len(s)
open(os.path.join(out, a.name + '_es.hex'), 'w').write('\n'.join(f'{x:02x}' for x in s) + '\n')
open(os.path.join(out, a.name + '_tab.hex'), 'w').write('\n'.join(f'{x:x}' for x in tab) + '\n')
print(f'{len(ORDER)} pictures, {len(s)} bytes, {len(s) * 8 / len(ORDER) / (W * H / 256):.0f} bits per macroblock')

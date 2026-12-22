"""Repair the damaged picture groups in Badlands' Daphne video: python repair.py badlands-pc.m2v out.m2v
The published file has 20 broken groups of pictures (0.8 % of the video), which show as stray blocks. Each is decoded
with ffmpeg's error concealment, or taken from a clean copy of the same scene elsewhere on the disc, encoded again and
put back. Every other byte stays as it was, and so does the number of pictures. Index the result with make_dat.py."""
import re, subprocess, sys, zlib
src, dst = sys.argv[1:3]; W, H = 640, 480
d = open(src, "rb").read()
if len(d) != 683422357 or zlib.crc32(d) != 0x54A32285: sys.exit("not the badlands-pc.m2v this was made for")
# first picture of the group -> how far away the same scene is on the disc (0: conceal)
BAD = {4598: 15612, 4614: 15612, 8882: 0, 15834: 0, 17058: 0, 17341: 0, 18784: -5676, 18802: -5676, 18820: 7857,
       21766: -8568, 22250: 0, 25513: 0, 29299: 0, 31251: -1540, 33987: -12365, 37431: 0, 40289: -4342, 41456: 0, 41492: 0, 41546: 0}
gops, n = [], 0
for m in re.finditer(rb"\x00\x00\x01([\x00\xb8])", d):
    if m[1] == b"\xb8": gops.append((n, m.start()))
    else: n += 1
gops.append((n, len(d))); at = {g[0]: i for i, g in enumerate(gops)}
zz = [0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63]
mat = [0] * 64
for i, z in enumerate(zz): mat[z] = d[12 + i]                    # the stream's own non-intra matrix, 8x8 order
want = sorted({f + o for a, o in BAD.items() for f in range(a, gops[at[a] + 1][0])})
sel = "+".join("eq(n\\,%d)" % f for f in want)
raw = subprocess.run(["ffmpeg", "-v", "quiet", "-i", src, "-vf", "select='%s'" % sel, "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"], stdout=subprocess.PIPE).stdout
S = W * H * 3 // 2; assert len(raw) == S * len(want); pic = {f: raw[i * S:i * S + S] for i, f in enumerate(want)}
out, pos = [], 0
for a, o in sorted(BAD.items()):
    i = at[a]; e = gops[i + 1][0]; s0, s1 = gops[i][1], gops[i + 1][1]
    r = subprocess.run(["ffmpeg", "-v", "error", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-s", "%dx%d" % (W, H), "-r", "30000/1001", "-i", "-", "-c:v", "mpeg2video",
                        "-q:v", "2", "-g", "40", "-bf", "2", "-sc_threshold", "1000000000", "-flags", "+cgop", "-inter_matrix", ",".join(map(str, mat)), "-f", "mpeg2video", "-"],
                       input=b"".join(pic[f + o] for f in range(a, e)), stdout=subprocess.PIPE, check=True).stdout
    g = r.index(b"\x00\x00\x01\xb8"); p = r.index(b"\x00\x00\x01\x00", g); r = r[p:]
    if r.endswith(b"\x00\x00\x01\xb7"): r = r[:-4]
    assert r.count(b"\x00\x00\x01\x00") == e - a and b"\x00\x00\x01\xb3" not in r and b"\x00\x00\x01\xb8" not in r
    hdr = bytearray(d[s0:s0 + 8]); hdr[7] |= 0x40                 # own time code, closed group
    out += [d[pos:s0], bytes(hdr), r]; pos = s1
    print("%5d-%5d %s %d -> %d bytes" % (a, e - 1, "copy" if o else "conceal", s1 - s0, len(r) + 8))
open(dst, "wb").write(b"".join(out) + d[pos:])

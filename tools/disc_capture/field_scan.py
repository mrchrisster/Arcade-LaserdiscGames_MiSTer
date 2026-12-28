"""Find damaged fields in a disc transfer of film material (3:2 pulldown).

python field_scan.py disc.avi [--sheet found.png] [--top 40]

disc.avi is the uncompressed 720x524 YUY2 file for chdman, or one unpacked with "chdman extractld".
Every film picture lasts at least two fields, so a good field looks like the field before or the field after it. A field that
looks like neither is damaged (noise, lost colour), or is a real single-field picture at a cut: look at each one.
Not found: damage that covers all fields of one film picture. Not usable for video material (every field different).
Needs numpy, ffmpeg and, for the sheet, Pillow. About a minute for 40,000 frames.
"""
import argparse, os, subprocess, sys
from multiprocessing import Pool
import numpy as np

W, H, N = 720, 524, 720 * 524 * 2
TOP = 44                                  # first frame row of the visible picture


def features(b):
    """per field: colour, detail and brightness in 30 bands of 8 lines x 8 columns"""
    a = np.frombuffer(b, "u1").reshape(H, W * 2)[TOP:]
    y, u, v = a[:, 0::2].astype("f4"), a[:, 1::4].astype("f4") - 128, a[:, 3::4].astype("f4") - 128
    f = lambda m: m.reshape(30, 8, 8, -1).mean((1, 3))
    r = []
    for z in (0, 1):
        s = y[z::2]
        r.append(np.stack([f(u[z::2]), f(v[z::2]), f(np.abs(np.diff(s, axis=0, prepend=s[:1]))),
                           f(np.abs(np.diff(s, axis=1, prepend=s[:, :1]))), f(s)]))
    return np.stack(r)


def read(avi, first, count, *fmt):
    return subprocess.Popen(["ffmpeg", "-v", "error", "-ss", "%.4f" % max(0, first * 1001 / 30000 - .01), "-i", avi, "-map", "0:v",
                             "-frames:v", str(count), "-f", "rawvideo", "-pix_fmt", *(fmt or ("yuyv422",)), "-"],
                            stdout=subprocess.PIPE, bufsize=N * 4)


def part(job):
    avi, a, b = job
    p = read(avi, a, b - a)
    r = [features(x) for x in iter(lambda: p.stdout.read(N), b"")]
    if len(r) != b - a:
        raise SystemExit("read %d of %d frames from %d" % (len(r), b - a, a))
    return np.stack(r)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("avi")
    ap.add_argument("--top", type=int, default=40)
    ap.add_argument("--sheet")
    ap.add_argument("--jobs", type=int, default=4)
    o = ap.parse_args()
    n = int(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "stream=nb_frames", "-of", "csv=p=0", o.avi],
                           capture_output=True, text=True, check=True).stdout.strip().strip(","))
    with Pool(o.jobs) as pool:
        x = np.concatenate(pool.map(part, [(o.avi, n * i // o.jobs, n * (i + 1) // o.jobs) for i in range(o.jobs)]))
    s = x.reshape(n * 2, 5, 30, 8)
    d = np.abs(s[1:] - s[:-1]) * np.array([1, 1, .5, .5, .4])[None, :, None, None]
    m = np.sort(d.max(1), 2)[:, :, 3]                  # per band: the middle column of the strongest difference
    score = np.minimum(m[:-1].max(1), m[1:].max(1))    # the neighbour that fits better
    band = np.minimum(m[:-1], m[1:]).argmax(1)
    found = []
    for k in np.argsort(-score):
        if all(abs(k + 1 - f) >= 4 for f, *_ in found):
            found.append((int(k + 1), float(score[k]), int(band[k])))
        if len(found) >= o.top:
            break
    print("%d fields; score: median %.1f, 99.9 %% under %.1f" % (n * 2, np.median(score), np.percentile(score, 99.9)))
    for f, v, b in found:
        print("frame %d field %d  score %.1f  around line %d of the field" % (f // 2, f % 2, v, TOP // 2 + b * 8))
    if o.sheet:
        from PIL import Image, ImageDraw
        w, h, c = 320, 214, 6
        im = Image.new("RGB", (w * c, (h + 12) * -(-len(found) // c)))
        t = ImageDraw.Draw(im)
        for i, (f, v, b) in enumerate(found):
            a = np.frombuffer(read(o.avi, f // 2, 1, "rgb24").communicate()[0], "u1").reshape(H, W, 3)[TOP + f % 2::2]
            at = i % c * w, i // c * (h + 12)
            im.paste(Image.fromarray(a).resize((w, h)), (at[0], at[1] + 12))
            t.text((at[0] + 2, at[1]), "%d.%d  %.1f" % (f // 2, f % 2, v), fill="yellow")
        im.save(o.sheet)


if __name__ == "__main__":
    main()

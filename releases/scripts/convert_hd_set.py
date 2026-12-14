#!/usr/bin/env python3
"""
convert_hd_set.py -- shrink an HD Daphne game set to 720x480 so the LaserdiscGames core can play it.

The core decodes MPEG-2 up to 720x576 (see the README). Many "HD" Daphne sets are 1440x1080 or
1920x1080, which it cannot decode in real time. This runs on a PC: it re-encodes every .m2v clip
in a Daphne set folder to 720x480 MPEG-2 (Main Profile @ Main Level), keeping each clip's frame
rate and exact frame count so the set's framefile still matches, writes a fresh .dat index for
each converted clip, and copies everything else (framefile, .ogg audio, ...) unchanged.

Clips that are already 720x576 or smaller are copied as they are.

Needs Python 3.8+ and ffmpeg/ffprobe on the PATH (https://ffmpeg.org).

Usage:
  python convert_hd_set.py "Dragon's Lair HD" "Dragon's Lair SD"
  python convert_hd_set.py IN_FOLDER OUT_FOLDER [--bitrate 6M] [--jobs 2] [--size 720x480]

Then copy OUT_FOLDER to games/LaserdiscGames on the MiSTer and run laserdisc_setup.sh as usual.
"""
import argparse
import concurrent.futures
import json
import os
import shutil
import struct
import subprocess
import sys

MAX_W, MAX_H = 720, 576          # the core's decoder limit (MPEG-2 MP@ML)
VBV_BITS = 1835008               # MP@ML VBV buffer size (ISO 13818-2 Table 8-13)

PIC_START = b"\x00\x00\x01\x00"
EXT_START = b"\x00\x00\x01\xb5"


def run(cmd):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise RuntimeError("%s failed:\n%s" % (cmd[0], p.stderr.decode("utf-8", "replace")[-2000:]))
    return p.stdout


def probe(path):
    out = run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
               "stream=codec_name,width,height,r_frame_rate,display_aspect_ratio,field_order",
               "-of", "json", path])
    s = json.loads(out)["streams"][0]
    return s


def scan_pictures(data):
    """Index an MPEG-2 elementary stream like the core's firmware scanner (fw/main.c
    run_mpegscan_at): one entry per picture, the picture start code's byte offset for
    I-pictures and 0xFFFFFFFF for P/B. Also reports whether any picture is field-coded."""
    entries = []
    fields = False
    i = data.find(b"\x00\x00\x01")
    n = len(data)
    while 0 <= i < n - 5:
        code = data[i + 3]
        if code == 0x00:                                   # picture_start_code
            pct = (data[i + 5] >> 3) & 7                   # picture_coding_type
            entries.append(i if pct == 1 else 0xFFFFFFFF)
        elif code == 0xB5 and (data[i + 4] >> 4) == 8:     # picture_coding_extension
            if (data[i + 6] & 3) in (1, 2):                # picture_structure: top/bottom field
                fields = True
        i = data.find(b"\x00\x00\x01", i + 3)
    return entries, fields


def frame_count(data):
    entries, fields = scan_pictures(data)
    return (len(entries) // 2 if fields else len(entries)), fields


def write_dat(path, m2v_bytes):
    """Daphne .dat index as the core reads it (fw/main.c load_dat_index_at): 8-byte header
    (version 2, finished 1, uses_fields, header length 8, .m2v length LE), then one uint32 LE
    per picture."""
    entries, fields = scan_pictures(m2v_bytes)
    with open(path, "wb") as f:
        f.write(struct.pack("<BBBBI", 2, 1, 1 if fields else 0, 8, len(m2v_bytes)))
        f.write(struct.pack("<%dI" % len(entries), *entries))
    return len(entries)


def find_dat(folder, clip):
    stem = clip[:-4] if clip.lower().endswith(".m2v") else clip
    for cand in (clip + ".dat", stem + ".dat"):
        p = os.path.join(folder, cand)
        if os.path.isfile(p):
            return cand
    return None


def convert_clip(src, dst, info, size, bitrate, maxrate):
    w, h = size
    vf = []
    if info.get("field_order") not in (None, "progressive", "unknown"):
        vf.append("yadif=mode=0:parity=auto:deint=1")     # one frame out per frame in
    vf.append("scale=%d:%d:flags=lanczos" % (w, h))
    dar = info.get("display_aspect_ratio") or ""
    if dar in ("", "0:1", "N/A"):
        dar = "%d:%d" % (info["width"], info["height"])
    cmd = ["ffmpeg", "-v", "error", "-y", "-i", src, "-map", "0:v:0", "-an",
           "-vf", ",".join(vf), "-aspect", dar,
           "-fps_mode", "passthrough",                 # one picture out per picture in
           "-c:v", "mpeg2video", "-profile:v", "4", "-level:v", "8", "-pix_fmt", "yuv420p",
           "-b:v", bitrate, "-maxrate", maxrate, "-bufsize", str(VBV_BITS),
           "-g", "15", "-bf", "2", "-sc_threshold", "1000000000",
           # Match the header style of the 720x480 lair_HD clips proven on the core: interlaced-
           # flagged frame pictures (top field first), 10-bit DC, non-linear quantiser, alternate
           # scan, intra VLC table. Closed GOPs make every GOP seekable on its own.
           "-flags", "+cgop+ildct", "-top", "1", "-dc", "10", "-non_linear_quant", "1", "-qmax", "28",
           "-alternate_scan", "1", "-intra_vlc", "1",
           "-f", "mpeg2video", dst]
    run(cmd)


def process_clip(in_dir, out_dir, clip, size, bitrate, maxrate):
    src = os.path.join(in_dir, clip)
    dst = os.path.join(out_dir, clip)
    info = probe(src)
    if info.get("codec_name") != "mpeg2video":
        raise RuntimeError("%s is %s, not MPEG-2 video" % (clip, info.get("codec_name")))
    if info["width"] <= MAX_W and info["height"] <= MAX_H:
        return clip, "kept %dx%d" % (info["width"], info["height"]), False
    with open(src, "rb") as f:
        frames_in, _ = frame_count(f.read())
    tmp = dst + ".part"
    try:
        convert_clip(src, tmp, info, size, bitrate, maxrate)
    except Exception:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise
    with open(tmp, "rb") as f:
        out_bytes = f.read()
    frames_out, _ = frame_count(out_bytes)
    if frames_out != frames_in:
        os.remove(tmp)
        raise RuntimeError("%s: %d frames in, %d out; the framefile would no longer match"
                           % (clip, frames_in, frames_out))
    os.replace(tmp, dst)
    dat_name = find_dat(in_dir, clip) or ((clip[:-4] if clip.lower().endswith(".m2v") else clip) + ".dat")
    write_dat(os.path.join(out_dir, dat_name), out_bytes)
    return clip, "%dx%d -> %dx%d, %d frames, new %s" % (
        info["width"], info["height"], size[0], size[1], frames_out, dat_name), True


def main():
    ap = argparse.ArgumentParser(description="Shrink an HD Daphne set to 720x480 for the LaserdiscGames core.")
    ap.add_argument("input", help="Daphne game folder (framefile .txt, .m2v, .ogg, .dat)")
    ap.add_argument("output", help="new folder to write (must not exist, or be empty)")
    ap.add_argument("--size", default="720x480", help="output size, at most 720x576 (default 720x480)")
    ap.add_argument("--bitrate", default="6M", help="average video bitrate (default 6M)")
    ap.add_argument("--maxrate", default="8M", help="peak video bitrate (default 8M)")
    ap.add_argument("--jobs", type=int, default=2, help="clips to encode at once (default 2)")
    a = ap.parse_args()

    for tool in ("ffmpeg", "ffprobe"):
        if not shutil.which(tool):
            sys.exit("%s not found on the PATH; install ffmpeg from https://ffmpeg.org" % tool)
    try:
        size = tuple(int(x) for x in a.size.lower().split("x"))
        assert len(size) == 2 and 0 < size[0] <= MAX_W and 0 < size[1] <= MAX_H
        assert size[0] % 16 == 0 and size[1] % 16 == 0
    except (ValueError, AssertionError):
        sys.exit("--size must be WxH, multiples of 16, at most %dx%d" % (MAX_W, MAX_H))
    if not os.path.isdir(a.input):
        sys.exit("no such folder: %s" % a.input)
    if os.path.exists(a.output) and os.listdir(a.output):
        sys.exit("output folder is not empty: %s" % a.output)
    os.makedirs(a.output, exist_ok=True)

    names = sorted(os.listdir(a.input))
    clips = [n for n in names if n.lower().endswith(".m2v") and os.path.isfile(os.path.join(a.input, n))]
    if not clips:
        sys.exit("no .m2v clips in %s" % a.input)

    print("Converting %d clips from %s ..." % (len(clips), a.input), flush=True)
    converted, failed, new_dats = 0, [], set()
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, a.jobs)) as ex:
        futs = {ex.submit(process_clip, a.input, a.output, c, size, a.bitrate, a.maxrate): c for c in clips}
        for i, fut in enumerate(concurrent.futures.as_completed(futs), 1):
            clip = futs[fut]
            try:
                _, msg, did = fut.result()
                if did:
                    converted += 1
                    new_dats.add(find_dat(a.output, clip))
                print("  [%d/%d] %s: %s" % (i, len(clips), clip, msg), flush=True)
            except Exception as e:  # report every failing clip, keep going
                failed.append(clip)
                print("  [%d/%d] %s: FAILED: %s" % (i, len(clips), clip, e), flush=True)

    # Everything else (framefile, audio, unconverted clips' .dat, extras) is copied unchanged.
    copied = 0
    for n in names:
        src = os.path.join(a.input, n)
        if not os.path.isfile(src) or n in clips or n in new_dats:
            continue
        shutil.copy2(src, os.path.join(a.output, n))
        copied += 1
    for c in clips:
        if not os.path.exists(os.path.join(a.output, c)):
            shutil.copy2(os.path.join(a.input, c), os.path.join(a.output, c))

    print("Done: %d clips converted, %d kept as they were, %d other files copied."
          % (converted, len(clips) - converted - len(failed), copied))
    if failed:
        print("%d clips FAILED and were copied unconverted: %s" % (len(failed), ", ".join(failed)))
        sys.exit(1)


if __name__ == "__main__":
    main()

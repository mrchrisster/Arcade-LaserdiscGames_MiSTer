#!/usr/bin/env python3
"""Build the Daphne .dat picture index for an .m2v, so the core does not have to scan it.

Without a .dat next to an .m2v (or inside the game's .tar), the core's firmware indexes the
clip itself, byte by byte on the 40 MHz soft CPU. That is fine for small clips but takes many
minutes for a large one (Us vs Them's 579 MB clip did not finish in 6.5 minutes).

Usage:  python3 make_dat.py clip.m2v [more.m2v ...]
Writes clip.dat beside each clip (same stem), in the format the core reads
(fw/main.c load_dat_index_at): 8-byte header (version 2, finished 1, uses_fields,
header length 8, .m2v length LE), then one uint32 LE per picture: the picture start
code's byte offset for I-pictures, 0xFFFFFFFF for P/B. Streams the file, so memory
use stays small. Put the .dat in the .tar next to the .m2v (tar_vldp.c looks for
<clip>.m2v.dat, then <clip>.dat).
"""
import os
import struct
import sys

CHUNK = 16 << 20


def scan(path):
    entries = []
    fields = False
    tail = b""          # last bytes of the previous chunk, so codes across a boundary are seen
    base = 0            # file offset of tail[0]
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        while True:
            chunk = f.read(CHUNK)
            data = tail + chunk
            last = not chunk
            # Codes need up to 7 bytes after 00 00 01; leave those for the next round.
            limit = len(data) if last else len(data) - 8
            i = data.find(b"\x00\x00\x01")
            while 0 <= i < limit:
                if i + 6 >= len(data):
                    break
                code = data[i + 3]
                if code == 0x00:                                   # picture_start_code
                    pct = (data[i + 5] >> 3) & 7
                    entries.append(base + i if pct == 1 else 0xFFFFFFFF)
                elif code == 0xB5 and (data[i + 4] >> 4) == 8:     # picture_coding_extension
                    if (data[i + 6] & 3) in (1, 2):                # top/bottom field picture
                        fields = True
                i = data.find(b"\x00\x00\x01", i + 3)
            if last:
                break
            keep = max(limit, 0)
            tail = data[keep:]
            base += keep
            done = base * 100 // size if size else 100
            print("\r  %s: %d%%, %d pictures" % (os.path.basename(path), done, len(entries)),
                  end="", flush=True)
    print()
    return entries, fields, size


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    for path in sys.argv[1:]:
        entries, fields, size = scan(path)
        if size > 0xFFFFFFFF:
            print("  %s: over 4 GB, the .dat format cannot index it" % path)
            return 1
        out = os.path.splitext(path)[0] + ".dat"
        with open(out, "wb") as f:
            f.write(struct.pack("<BBBBI", 2, 1, 1 if fields else 0, 8, size))
            f.write(struct.pack("<%dI" % len(entries), *entries))
        print("  wrote %s: %d pictures%s" % (out, len(entries), " (field-coded)" if fields else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())

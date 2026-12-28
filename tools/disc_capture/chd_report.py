"""Add a text report to a finished CHD (version 5) as metadata, tag RPRT. Pictures, sound and checksums stay as they are.

python chd_report.py disc.chd report.txt        read it again with: chdman dumpmeta -i disc.chd -t RPRT -o report.txt
"""
import os, struct, sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
text = open(sys.argv[2], "rb").read() + b"\0"
with open(sys.argv[1], "r+b") as f:
    head = f.read(124)
    if head[:8] != b"MComprHD" or struct.unpack(">I", head[12:16])[0] != 5:
        sys.exit("not a CHD of version 5")
    at, last = struct.unpack(">Q", head[48:56])[0], 0
    while at:                                        # to the end of the metadata list
        f.seek(at)
        tag, _, nxt = struct.unpack(">4sIQ", f.read(16))
        if tag == b"RPRT":
            sys.exit("there is a report already")
        last, at = at, nxt
    f.seek(0, 2)
    end = f.tell()
    f.write(struct.pack(">4sIQ", b"RPRT", len(text), 0) + text)   # flags 0: not part of the checksum
    f.flush()
    os.fsync(f.fileno())
    f.seek(last + 8 if last else 48)
    f.write(struct.pack(">Q", end))
print("report added,", len(text), "bytes")

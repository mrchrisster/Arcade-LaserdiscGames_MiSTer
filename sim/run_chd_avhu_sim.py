#!/usr/bin/env python3
"""Gate 3 simulation runner for rtl/chd/avhu_video_dec.sv.

Generates bit-exact test vectors from:
  - F:\\Claude\\sdq_tmp\\chd\\t1.chd (fields 0, 104, 105; 720x262)
  - D:\\laserdisc_downloads\\istellar2\\istellar2.chd (field 1000; 720x240)
  - D:\\laserdisc_downloads\\starrider\\starrider.chd (field 1000; 760x244)
  - Synthetic awkward 16-bit max-depth canonical Huffman tree + RLE-271
  - Raw uncompressed YUY2 field
  - Damaged streams (bad header, corrupt tree RLE, 50% truncated field)
Then compiles and runs sim/chd_avhu_tb.sv with Icarus Verilog.
"""

import os
import struct
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import chd_ref_dec as dec


def extract_video_payload(chd_path: str, hunk_idx: int) -> tuple[int, int, bytes, bytes]:
    with dec.CHDFile(chd_path) as chd:
        _, raw = chd.read_hunk_raw(hunk_idx)
    metalen, chans, samps, width, height, treesz = struct.unpack(">BBHHHH", raw[:10])
    ch_lens = struct.unpack(f">{chans}H", raw[10 : 10 + 2 * chans])
    pos = 10 + 2 * chans + metalen + sum(ch_lens)
    vid_in = raw[pos:]
    vid_exp = bytes(dec.decode_avhu_video(vid_in, width, height))
    return width, height, vid_in, vid_exp


def encode_tree_rle(lengths: list[int]) -> bytes:
    """Encode 272 5-bit code lengths into MAME import_tree_rle format (byte-aligned)."""
    bits = []
    def put5(v: int):
        for i in range(4, -1, -1):
            bits.append((v >> i) & 1)
    i = 0
    n = len(lengths)
    while i < n:
        v = lengths[i]
        # Count run
        j = i + 1
        while j < n and lengths[j] == v and (j - i) < 34:
            j += 1
        run = j - i
        if run >= 3 and v != 1:
            put5(1)
            put5(v)
            put5(run - 3)
            i = j
        else:
            if v == 1:
                put5(1)
                put5(1)
            else:
                put5(v)
            i += 1
    while len(bits) & 7:
        bits.append(0)
    out = bytearray()
    for k in range(0, len(bits), 8):
        b = 0
        for j in range(8):
            b = (b << 1) | bits[k + j]
        out.append(b)
    return bytes(out)


def build_awkward_16bit_vector(w: int = 64, h: int = 16) -> tuple[bytes, bytes]:
    """Build a valid compressed avhu field with a 16-bit max-depth tree (lengths 1..16) and RLE-271."""
    # Lengths: 1 symbol of len 1, 1 of len 2, ..., 1 of len 15, 2 of len 16 -> sum 2^(16-l) = 65536!
    lengths = [0] * 272
    syms = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 256, 270, 271]
    lens = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 16]
    for s, l in zip(syms, lens):
        lengths[s] = l

    # Compute exact longest-first canonical codes for encoding
    codes = {}
    cur = 0
    for bl in range(16, 0, -1):
        step = 1 << (16 - bl)
        for s in range(272):
            if lengths[s] == bl:
                codes[s] = (cur >> (16 - bl), bl)
                cur += step
    assert cur == 65536

    tree_bytes = encode_tree_rle(lengths)
    payload = bytearray([0x80])
    payload += tree_bytes  # Y
    payload += tree_bytes  # Cb
    payload += tree_bytes  # Cr

    # Encode 16 rows x 64 pixels using all code lengths including 16-bit (270, 271) and 15-bit (256)
    bits = []
    def emit_sym(s: int):
        c, bl = codes[s]
        for i in range(bl - 1, -1, -1):
            bits.append((c >> i) & 1)

    for y in range(h):
        if y % 3 == 0:
            # Test 16-bit symbol 271 (end-of-row) right at x=0 for Y, Cb, Cr!
            emit_sym(271)  # Y0 -> rest of row
            emit_sym(271)  # Cb -> rest of row
            emit_sym(271)  # Cr -> rest of row
        elif y % 3 == 1:
            # Mix of deltas 1..13 + 15-bit RLE-8 (256) + 16-bit RLE-1024 (270)
            emit_sym(1 + (y % 13))  # Y0
            emit_sym(256)           # Cb RLE 8
            emit_sym(256)           # Y1 RLE 8
            emit_sym(271)           # Cr end of row
            # Remaining pixels in row: emit deltas for Y/Cb until end
            # Let's just use symbol 271 whenever RLE expires:
            # hx=0: Y0=delta, Cb=256(rem 7), Y1=256(rem 7), Cr=271(rem 31)
            # hx=1..3: Y0/Y1 covered by yr (6 used, rem 1), Cb covered (3 used, rem 4)
            # hx=4: Y0 covered (rem 0), Cb covered (rem 3), Y1 needs sym -> 271!
            emit_sym(271)
            # hx=5..7: Cb covered (rem 0)
            # hx=8: Cb needs sym -> 270 (1024, covers rest of row)!
            emit_sym(270)
        else:
            # Every pixel a delta (no RLE), exercising lengths 1..14
            for hx in range(w // 2):
                emit_sym((hx + y) % 14)       # Y0
                emit_sym((hx + y + 3) % 14)   # Cb
                emit_sym((hx + y + 7) % 14)   # Y1
                emit_sym((hx + y + 11) % 14)  # Cr

    while len(bits) & 7:
        bits.append(0)
    for k in range(0, len(bits), 8):
        b = 0
        for j in range(8):
            b = (b << 1) | bits[k + j]
        payload.append(b)

    vid_in = bytes(payload)
    vid_exp = bytes(dec.decode_avhu_video(vid_in, w, h))
    return vid_in, vid_exp


IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"


def main() -> int:
    vec_dir = os.path.join(REPO, "sim", "chd_avhu_vec")
    os.makedirs(vec_dir, exist_ok=True)

    need_gen = not all(
        os.path.exists(os.path.join(vec_dir, fn))
        for fn in ("t1_0.in", "t1_104.in", "t1_105.in", "is_1000.in", "sr_1000.in", "awk.in", "raw.in", "badhdr.in", "badtree.in", "trunc.in")
    )
    if need_gen:
        print("Generating Gate 3 test vectors...")
        _, _, t1_0_in, t1_0_exp = extract_video_payload(r"F:\Claude\sdq_tmp\chd\t1.chd", 0)
        _, _, t1_104_in, t1_104_exp = extract_video_payload(r"F:\Claude\sdq_tmp\chd\t1.chd", 104)
        _, _, t1_105_in, t1_105_exp = extract_video_payload(r"F:\Claude\sdq_tmp\chd\t1.chd", 105)
        _, _, is_1000_in, is_1000_exp = extract_video_payload(r"D:\laserdisc_downloads\istellar2\istellar2.chd", 1000)
        _, _, sr_1000_in, sr_1000_exp = extract_video_payload(r"D:\laserdisc_downloads\starrider\starrider.chd", 1000)
        awk_in, awk_exp = build_awkward_16bit_vector(64, 16)
        raw_in = bytes((i * 37 + 13) & 0xFF for i in range(64 * 16 * 2))
        raw_exp = raw_in

        # Damaged streams
        badhdr_in = bytes([0x00]) + t1_0_in[1:256]
        badtree_in = bytes([0x80]) + bytes([0xFF, 0x07, 0xE3, 0x1F] * 64)
        trunc_in = t1_0_in[: len(t1_0_in) // 2]

        files = {
            "t1_0.in": t1_0_in, "t1_0.exp": t1_0_exp,
            "t1_104.in": t1_104_in, "t1_104.exp": t1_104_exp,
            "t1_105.in": t1_105_in, "t1_105.exp": t1_105_exp,
            "is_1000.in": is_1000_in, "is_1000.exp": is_1000_exp,
            "sr_1000.in": sr_1000_in, "sr_1000.exp": sr_1000_exp,
            "awk.in": awk_in, "awk.exp": awk_exp,
            "raw.in": raw_in, "raw.exp": raw_exp,
            "badhdr.in": badhdr_in,
            "badtree.in": badtree_in,
            "trunc.in": trunc_in,
        }
        for name, data in files.items():
            with open(os.path.join(vec_dir, name), "wb") as f:
                f.write(data)
    else:
        print("Using cached Gate 3 test vectors in", vec_dir)

    def flen(fn: str) -> int:
        return os.path.getsize(os.path.join(vec_dir, fn))

    sim_out = os.path.join(vec_dir, "chd_avhu_tb.vvp")
    cmd_comp = [
        IVERILOG, "-g2012", "-Wall", "-o", sim_out,
        os.path.join(REPO, "rtl", "chd", "avhu_video_dec.sv"),
        os.path.join(REPO, "sim", "chd_avhu_tb.sv"),
    ]
    print("Compiling:", " ".join(cmd_comp))
    subprocess.run(cmd_comp, check=True)

    cmd_run = [
        VVP, sim_out,
        f"+VEC_DIR={vec_dir.replace(os.sep, '/')}",
        f"+VLEN_T1_0={flen('t1_0.in')}",
        f"+VLEN_T1_104={flen('t1_104.in')}",
        f"+VLEN_T1_105={flen('t1_105.in')}",
        f"+VLEN_IS_1000={flen('is_1000.in')}",
        f"+VLEN_SR_1000={flen('sr_1000.in')}",
        f"+VLEN_AWK={flen('awk.in')}",
        f"+VLEN_RAW={flen('raw.in')}",
        f"+VLEN_TRUNC={flen('trunc.in')}",
        f"+VLEN_BADHDR={flen('badhdr.in')}",
        f"+VLEN_BADTREE={flen('badtree.in')}",
    ]
    print("Running simulation...")
    subprocess.run(cmd_run, check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

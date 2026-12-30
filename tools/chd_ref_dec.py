#!/usr/bin/env python3
"""
Gate 1 Reference Decoder for MAME CHD v5 LaserDisc (codec 'avhu').

Implements from scratch (zero external dependencies):
  - CHD v5 header, metadata ('AVAV', 'AVLD'), and compressed hunk map (with CRC16 check)
  - 'avhu' lossless YUY2 video decoder (3x 272-symbol 16-bit canonical Huffman + RLE + delta)
  - Raw FLAC frame decoder (CONSTANT, VERBATIM, FIXED 0..4, LPC 1..32, Rice/Rice2)
  - Bit-exact verification against reference .yuyv / .pcm / .avld files
  - Whole-disc field-size and 1s / 5s / 30s sliding-window burst-rate analysis
"""

import argparse
import struct
import sys
import time


# =============================================================================
# Bitstream reader (MSB-first)
# =============================================================================
class BitReader:
    __slots__ = ("data", "end", "byte_pos", "buf", "bits")

    def __init__(self, data: bytes, pos: int = 0, end: int | None = None):
        self.data = data
        self.end = len(data) if end is None else end
        self.byte_pos = pos
        self.buf = 0
        self.bits = 0

    def _refill(self, n: int) -> None:
        data = self.data
        end = self.end
        pos = self.byte_pos
        buf = self.buf
        bits = self.bits
        while bits < n:
            b = data[pos] if pos < end else 0
            pos += 1
            buf = (buf << 8) | b
            bits += 8
        self.byte_pos = pos
        self.buf = buf
        self.bits = bits

    def read(self, n: int) -> int:
        if n == 0:
            return 0
        if self.bits < n:
            self._refill(n)
        self.bits -= n
        return (self.buf >> self.bits) & ((1 << n) - 1)

    def read_signed(self, n: int) -> int:
        v = self.read(n)
        if v & (1 << (n - 1)):
            v -= 1 << n
        return v

    def peek(self, n: int) -> int:
        if self.bits < n:
            self._refill(n)
        return (self.buf >> (self.bits - n)) & ((1 << n) - 1)

    def remove(self, n: int) -> None:
        self.bits -= n

    def flush(self) -> None:
        self.bits -= self.bits & 7

    def read_unary_zero(self) -> int:
        """Count 0 bits before the next 1 bit (FLAC Rice unary)."""
        q = 0
        while True:
            if self.bits == 0:
                self._refill(8)
            self.bits -= 1
            if (self.buf >> self.bits) & 1:
                return q
            q += 1


# =============================================================================
# MAME canonical Huffman decoder (longest-first code assignment)
# =============================================================================
class HuffDecoder:
    __slots__ = ("numcodes", "maxbits", "lengths", "lookup")

    def __init__(self, numcodes: int, maxbits: int):
        self.numcodes = numcodes
        self.maxbits = maxbits
        self.lengths = [0] * numcodes
        self.lookup: list[int] = []

    def import_tree_rle(self, br: BitReader, byte_align: bool = True) -> None:
        numbits = 5 if self.maxbits >= 16 else 4
        lengths = self.lengths
        numcodes = self.numcodes
        curnode = 0
        while curnode < numcodes:
            nb = br.read(numbits)
            if nb != 1:
                lengths[curnode] = nb
                curnode += 1
            else:
                nb = br.read(numbits)
                if nb == 1:
                    lengths[curnode] = 1
                    curnode += 1
                else:
                    rc = br.read(numbits) + 3
                    for _ in range(rc):
                        lengths[curnode] = nb
                        curnode += 1
        if byte_align:
            br.flush()
        self._build()

    def _build(self) -> None:
        maxbits = self.maxbits
        tbl = [0] * (1 << maxbits)
        lengths = self.lengths
        numcodes = self.numcodes
        curstart = 0
        for bl in range(maxbits, 0, -1):
            step = 1 << (maxbits - bl)
            for sym in range(numcodes):
                if lengths[sym] == bl:
                    entry = (sym << 5) | bl
                    tbl[curstart : curstart + step] = [entry] * step
                    curstart += step
        if curstart != (1 << maxbits) and curstart != 0:
            raise ValueError(f"Invalid canonical Huffman tree (filled {curstart}/{1 << maxbits})")
        self.lookup = tbl

    def decode_one(self, br: BitReader) -> int:
        p = br.peek(self.maxbits)
        e = self.lookup[p]
        br.remove(e & 31)
        return e >> 5


# =============================================================================
# CRC-16 CCITT (poly 0x1021, init 0xFFFF) for CHD v5 map verification
# =============================================================================
_CRC16_TBL = []
for _i in range(256):
    _c = _i << 8
    for _ in range(8):
        _c = ((_c << 1) ^ 0x1021) & 0xFFFF if (_c & 0x8000) else (_c << 1) & 0xFFFF
    _CRC16_TBL.append(_c)


def crc16_ccitt(data: bytes | bytearray) -> int:
    crc = 0xFFFF
    tbl = _CRC16_TBL
    for b in data:
        crc = ((crc << 8) ^ tbl[((crc >> 8) ^ b) & 0xFF]) & 0xFFFF
    return crc


# =============================================================================
# CHD v5 reader
# =============================================================================
class CHDFile:
    def __init__(self, path: str):
        self.path = path
        self.f = open(path, "rb")
        hdr = self.f.read(124)
        tag, hlen, ver = struct.unpack(">8sII", hdr[:16])
        if tag != b"MComprHD" or ver != 5 or hlen != 124:
            raise ValueError(f"Unsupported CHD header: tag={tag!r} ver={ver} hlen={hlen}")
        self.codecs = struct.unpack(">4s4s4s4s", hdr[16:32])
        (
            self.logical_bytes,
            self.map_offset,
            self.meta_offset,
            self.hunk_bytes,
            self.unit_bytes,
        ) = struct.unpack(">QQQII", hdr[32:64])
        self.total_hunks = (self.logical_bytes + self.hunk_bytes - 1) // self.hunk_bytes
        self.metadata = self._read_metadata()
        self.hunk_map = self._read_v5_map()

    def close(self) -> None:
        self.f.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def _read_metadata(self) -> dict[bytes, bytes]:
        out: dict[bytes, bytes] = {}
        mo = self.meta_offset
        while mo:
            self.f.seek(mo)
            mhdr = self.f.read(16)
            mtag, mflags_len, mnext = struct.unpack(">4sIQ", mhdr)
            mbytes = mflags_len & 0xFFFFFF
            out[mtag] = self.f.read(mbytes)
            mo = mnext
        return out

    def _read_v5_map(self) -> list[tuple[int, int, int, int]]:
        self.f.seek(self.map_offset)
        mhdr = self.f.read(16)
        mlen = struct.unpack(">I", mhdr[0:4])[0]
        first_off = int.from_bytes(mhdr[4:10], "big")
        map_crc = struct.unpack(">H", mhdr[10:12])[0]
        lbits, hbits, pbits = mhdr[12], mhdr[13], mhdr[14]
        mdata = self.f.read(mlen)

        br = BitReader(mdata)
        hd = HuffDecoder(16, 8)
        hd.import_tree_rle(br, byte_align=False)

        nhunks = self.total_hunks
        comps = [0] * nhunks
        repcount = 0
        lastcomp = 0
        for i in range(nhunks):
            if repcount > 0:
                comps[i] = lastcomp
                repcount -= 1
            else:
                val = hd.decode_one(br)
                if val == 7:  # COMPRESSION_RLE_SMALL
                    comps[i] = lastcomp
                    repcount = 2 + hd.decode_one(br)
                elif val == 8:  # COMPRESSION_RLE_LARGE
                    comps[i] = lastcomp
                    repcount = 2 + 16 + (hd.decode_one(br) << 4)
                    repcount += hd.decode_one(br)
                else:
                    comps[i] = lastcomp = val

        curoff = first_off
        last_self = 0
        entries: list[tuple[int, int, int, int]] = []
        raw_map = bytearray(nhunks * 12)
        hunk_bytes = self.hunk_bytes
        for i in range(nhunks):
            c = comps[i]
            if c in (0, 1, 2, 3):
                clen = br.read(lbits)
                off = curoff
                curoff += clen
                crc = br.read(16)
            elif c == 4:  # COMPRESSION_NONE
                clen = hunk_bytes
                off = curoff
                curoff += clen
                crc = br.read(16)
            elif c == 5:  # COMPRESSION_SELF
                off = br.read(hbits)
                last_self = off
                clen = 0
                crc = 0
            elif c == 9:  # COMPRESSION_SELF_0
                c = 5
                off = last_self
                clen = 0
                crc = 0
            elif c == 10:  # COMPRESSION_SELF_1
                c = 5
                last_self += 1
                off = last_self
                clen = 0
                crc = 0
            else:
                raise ValueError(f"Unsupported CHD v5 map comp type {c} at hunk {i}")
            entries.append((c, off, clen, crc))
            base = i * 12
            raw_map[base] = c
            raw_map[base + 1 : base + 4] = clen.to_bytes(3, "big")
            raw_map[base + 4 : base + 10] = off.to_bytes(6, "big")
            raw_map[base + 10 : base + 12] = crc.to_bytes(2, "big")

        calc_crc = crc16_ccitt(raw_map)
        if calc_crc != map_crc:
            raise ValueError(f"CHD v5 map CRC mismatch: expected 0x{map_crc:04x}, got 0x{calc_crc:04x}")
        return entries

    def read_hunk_raw(self, idx: int) -> tuple[int, bytes]:
        c, off, clen, _ = self.hunk_map[idx]
        while c == 5:  # COMPRESSION_SELF
            c, off, clen, _ = self.hunk_map[off]
        self.f.seek(off)
        return c, self.f.read(clen)


# =============================================================================
# Standalone FLAC frame decoder (mono 16-bit, as embedded in 'avhu')
# =============================================================================
def _read_utf8_uint(br: BitReader) -> int:
    b0 = br.read(8)
    if (b0 & 0x80) == 0:
        return b0
    if (b0 & 0xE0) == 0xC0:
        return ((b0 & 0x1F) << 6) | (br.read(8) & 0x3F)
    if (b0 & 0xF0) == 0xE0:
        return ((b0 & 0x0F) << 12) | ((br.read(8) & 0x3F) << 6) | (br.read(8) & 0x3F)
    if (b0 & 0xF8) == 0xF0:
        return (
            ((b0 & 0x07) << 18)
            | ((br.read(8) & 0x3F) << 12)
            | ((br.read(8) & 0x3F) << 6)
            | (br.read(8) & 0x3F)
        )
    if (b0 & 0xFC) == 0xF8:
        v = b0 & 0x03
        for _ in range(4):
            v = (v << 6) | (br.read(8) & 0x3F)
        return v
    if (b0 & 0xFE) == 0xFC:
        v = b0 & 0x01
        for _ in range(5):
            v = (v << 6) | (br.read(8) & 0x3F)
        return v
    raise ValueError(f"Bad FLAC UTF-8 lead byte 0x{b0:02x}")


def _decode_flac_residual(br: BitReader, blocksize: int, order: int) -> list[int]:
    method = br.read(2)
    if method not in (0, 1):
        raise ValueError(f"Unsupported FLAC residual coding method {method}")
    param_bits = 4 if method == 0 else 5
    esc_val = (1 << param_bits) - 1
    porder = br.read(4)
    nparts = 1 << porder
    part_samples = blocksize >> porder
    res: list[int] = []
    for p in range(nparts):
        nsamp = part_samples - order if p == 0 else part_samples
        rice_p = br.read(param_bits)
        if rice_p == esc_val:
            bps = br.read(5)
            for _ in range(nsamp):
                res.append(br.read_signed(bps) if bps else 0)
        else:
            for _ in range(nsamp):
                q = br.read_unary_zero()
                r = br.read(rice_p) if rice_p else 0
                u = (q << rice_p) | r
                res.append((u >> 1) ^ -(u & 1))
    return res


def decode_flac_mono_frame(data: bytes, expected_samples: int) -> list[int]:
    br = BitReader(data)
    sync = br.read(14)
    if sync != 0x3FFE:
        raise ValueError(f"Bad FLAC sync 0x{sync:04x}")
    _res0 = br.read(1)
    _bstrat = br.read(1)
    bs_code = br.read(4)
    sr_code = br.read(4)
    ch_assign = br.read(4)
    ss_code = br.read(3)
    _res1 = br.read(1)
    if ch_assign != 0:
        raise ValueError(f"Expected mono FLAC frame in avhu, got ch_assign={ch_assign}")

    _frame_or_sample = _read_utf8_uint(br)

    if bs_code == 1:
        blocksize = 192
    elif 2 <= bs_code <= 5:
        blocksize = 576 << (bs_code - 2)
    elif bs_code == 6:
        blocksize = br.read(8) + 1
    elif bs_code == 7:
        blocksize = br.read(16) + 1
    elif 8 <= bs_code <= 15:
        blocksize = 256 << (bs_code - 8)
    else:
        raise ValueError(f"Invalid FLAC blocksize code {bs_code}")

    if sr_code == 12:
        br.read(8)
    elif sr_code in (13, 14):
        br.read(16)

    _crc8 = br.read(8)

    bps_map = {1: 8, 2: 12, 4: 16, 5: 20, 6: 24}
    bps = bps_map.get(ss_code, 16)

    # Subframe header
    if br.read(1) != 0:
        raise ValueError("Invalid FLAC subframe zero bit")
    sf_type = br.read(6)
    wasted = 0
    if br.read(1):
        wasted = br.read_unary_zero() + 1
    eff_bps = bps - wasted

    if sf_type == 0:  # CONSTANT
        val = br.read_signed(eff_bps)
        samples = [val] * blocksize
    elif sf_type == 1:  # VERBATIM
        samples = [br.read_signed(eff_bps) for _ in range(blocksize)]
    elif 8 <= sf_type <= 12:  # FIXED (order 0..4)
        order = sf_type - 8
        samples = [br.read_signed(eff_bps) for _ in range(order)]
        res = _decode_flac_residual(br, blocksize, order)
        if order == 0:
            samples.extend(res)
        elif order == 1:
            for r in res:
                samples.append(r + samples[-1])
        elif order == 2:
            for r in res:
                samples.append(r + 2 * samples[-1] - samples[-2])
        elif order == 3:
            for r in res:
                samples.append(r + 3 * samples[-1] - 3 * samples[-2] + samples[-3])
        elif order == 4:
            for r in res:
                samples.append(r + 4 * samples[-1] - 6 * samples[-2] + 4 * samples[-3] - samples[-4])
    elif 32 <= sf_type <= 63:  # LPC (order 1..32)
        order = (sf_type - 32) + 1
        samples = [br.read_signed(eff_bps) for _ in range(order)]
        qlp_prec = br.read(4) + 1
        qlp_shift = br.read_signed(5)
        coeffs = [br.read_signed(qlp_prec) for _ in range(order)]
        res = _decode_flac_residual(br, blocksize, order)
        for r in res:
            acc = 0
            n = len(samples)
            for j in range(order):
                acc += coeffs[j] * samples[n - 1 - j]
            samples.append(r + (acc >> qlp_shift))
    else:
        raise ValueError(f"Unsupported FLAC subframe type {sf_type}")

    if wasted:
        samples = [s << wasted for s in samples]
    if len(samples) != expected_samples:
        raise ValueError(f"FLAC sample count mismatch: got {len(samples)}, expected {expected_samples}")
    return samples


# =============================================================================
# 'avhu' hunk decoder (audio + video)
# =============================================================================
_RLE_TABLE = (8, 9, 10, 11, 12, 13, 14, 15, 16, 32, 64, 128, 256, 512, 1024, 0)


def decode_avhu_video(vid: bytes, width: int, height: int) -> bytearray:
    if len(vid) == width * height * 2:
        return bytearray(vid)
    flags = vid[0]
    if (flags & 0x80) == 0:
        raise ValueError(f"Unsupported avhu video flags 0x{flags:02x}")

    br = BitReader(vid, 1)
    yh = HuffDecoder(272, 16)
    yh.import_tree_rle(br, byte_align=True)
    cbh = HuffDecoder(272, 16)
    cbh.import_tree_rle(br, byte_align=True)
    crh = HuffDecoder(272, 16)
    crh.import_tree_rle(br, byte_align=True)

    y_lut = yh.lookup
    cb_lut = cbh.lookup
    cr_lut = crh.lookup
    rle_tbl = _RLE_TABLE
    out = bytearray(width * height * 2)
    half_w = width >> 1

    # Inline bitreader locals for fast Python decoding
    data = br.data
    end = br.end
    pos = br.byte_pos
    buf = br.buf
    bits = br.bits

    py = 0
    pcb = 0
    pcr = 0
    out_idx = 0
    for _y in range(height):
        yr = 0
        cbr = 0
        crr = 0
        for hx in range(half_w):
            # Y0
            if yr > 0:
                yr -= 1
            else:
                while bits < 16:
                    buf = (buf << 8) | (data[pos] if pos < end else 0)
                    pos += 1
                    bits += 8
                e = y_lut[(buf >> (bits - 16)) & 0xFFFF]
                bits -= e & 31
                d = e >> 5
                if d < 256:
                    py = (py + d) & 0xFF
                elif d == 271:
                    yr = width - (hx << 1) - 1
                else:
                    yr = rle_tbl[d - 256] - 1
            out[out_idx] = py

            # Cb
            if cbr > 0:
                cbr -= 1
            else:
                while bits < 16:
                    buf = (buf << 8) | (data[pos] if pos < end else 0)
                    pos += 1
                    bits += 8
                e = cb_lut[(buf >> (bits - 16)) & 0xFFFF]
                bits -= e & 31
                d = e >> 5
                if d < 256:
                    pcb = (pcb + d) & 0xFF
                elif d == 271:
                    cbr = half_w - hx - 1
                else:
                    cbr = rle_tbl[d - 256] - 1
            out[out_idx + 1] = pcb

            # Y1
            if yr > 0:
                yr -= 1
            else:
                while bits < 16:
                    buf = (buf << 8) | (data[pos] if pos < end else 0)
                    pos += 1
                    bits += 8
                e = y_lut[(buf >> (bits - 16)) & 0xFFFF]
                bits -= e & 31
                d = e >> 5
                if d < 256:
                    py = (py + d) & 0xFF
                elif d == 271:
                    yr = width - (hx << 1) - 2
                else:
                    yr = rle_tbl[d - 256] - 1
            out[out_idx + 2] = py

            # Cr
            if crr > 0:
                crr -= 1
            else:
                while bits < 16:
                    buf = (buf << 8) | (data[pos] if pos < end else 0)
                    pos += 1
                    bits += 8
                e = cr_lut[(buf >> (bits - 16)) & 0xFFFF]
                bits -= e & 31
                d = e >> 5
                if d < 256:
                    pcr = (pcr + d) & 0xFF
                elif d == 271:
                    crr = half_w - hx - 1
                else:
                    crr = rle_tbl[d - 256] - 1
            out[out_idx + 3] = pcr
            out_idx += 4

    return out


def decode_avhu_hunk(raw: bytes) -> tuple[int, int, int, bytearray, list[list[int]]]:
    metalen, chans, samps, width, height, treesz = struct.unpack(">BBHHHH", raw[:10])
    ch_lens = struct.unpack(f">{chans}H", raw[10 : 10 + 2 * chans])
    pos = 10 + 2 * chans + metalen

    audio_channels: list[list[int]] = []
    if treesz == 0xFFFF:
        for clen in ch_lens:
            ch_bytes = raw[pos : pos + clen]
            pos += clen
            audio_channels.append(decode_flac_mono_frame(ch_bytes, samps))
    elif treesz == 0x0000:
        for clen in ch_lens:
            ch_bytes = raw[pos : pos + clen]
            pos += clen
            audio_channels.append(list(struct.unpack(f">{samps}h", ch_bytes)))
    else:
        raise ValueError(f"Unsupported avhu audio treesz=0x{treesz:04x}")

    video = decode_avhu_video(raw[pos:], width, height)
    return width, height, samps, video, audio_channels


# =============================================================================
# Sliding-window bandwidth statistics
# =============================================================================
def analyze_chd_stats(chd: CHDFile) -> None:
    fps = 60000.0 / 1001.0  # 59.94005994 fields/s
    lens = [e[2] for e in chd.hunk_map]
    n = len(lens)
    total = sum(lens)
    avg_b = total / n
    min_b = min(lens)
    max_b = max(lens)
    max_i = lens.index(max_b)

    avav = chd.metadata.get(b"AVAV", b"").decode("ascii", errors="replace").strip("\x00")
    print(f"=== {chd.path} ===")
    print(f"  AVAV   : {avav}")
    print(f"  Fields : {n:,} ({n / fps / 60.0:.2f} min @ 59.94 fields/s), file data = {total / (1024*1024):.1f} MB")
    print(f"  Field  : avg = {avg_b / 1024:.1f} KB ({avg_b * fps / 1e6:.2f} MB/s) | min = {min_b / 1024:.1f} KB | max = {max_b / 1024:.1f} KB (field #{max_i}, {max_b * fps / 1e6:.2f} MB/s)")

    # Prefix sums for exact O(N) sliding-window worst stretches
    pref = [0] * (n + 1)
    acc = 0
    for i, v in enumerate(lens):
        acc += v
        pref[i + 1] = acc

    for secs, win in ((1, 60), (5, 300), (30, 1800)):
        if n < win:
            win = n
        best_sum = 0
        best_pos = 0
        for i in range(n - win + 1):
            s = pref[i + win] - pref[i]
            if s > best_sum:
                best_sum = s
                best_pos = i
        dur = win / fps
        mbps = best_sum / dur / 1e6
        avg_win_kb = (best_sum / win) / 1024.0
        print(f"  Worst {secs:2d}s ({win:4d} fields) : {mbps:5.2f} MB/s (avg {avg_win_kb:5.1f} KB/field) at field #{best_pos:,}")

    # Percentiles
    sl = sorted(lens)
    p95 = sl[int(0.95 * (n - 1))]
    p99 = sl[int(0.99 * (n - 1))]
    print(f"  Percentiles : p95 = {p95 / 1024:.1f} KB ({p95 * fps / 1e6:.2f} MB/s) | p99 = {p99 / 1024:.1f} KB ({p99 * fps / 1e6:.2f} MB/s)")


# =============================================================================
# Bit-exact verification against reference .yuyv, .pcm, .avld
# =============================================================================
def verify_trial(chd_path: str, yuyv_path: str, pcm_path: str, avld_path: str | None) -> None:
    t0 = time.perf_counter()
    with CHDFile(chd_path) as chd:
        analyze_chd_stats(chd)

        if avld_path:
            ref_avld = open(avld_path, "rb").read()
            got_avld = chd.metadata.get(b"AVLD", b"")
            if got_avld != ref_avld:
                raise AssertionError(f"AVLD mismatch: got {len(got_avld)} B vs ref {len(ref_avld)} B")
            print(f"  [PASS] AVLD metadata bit-exact ({len(got_avld)} bytes)")

        fy = open(yuyv_path, "rb")
        fp = open(pcm_path, "rb")
        total_vid_bytes = 0
        total_pcm_bytes = 0
        for hidx in range(0, chd.total_hunks, 2):
            _, raw0 = chd.read_hunk_raw(hidx)
            _, raw1 = chd.read_hunk_raw(hidx + 1)
            w, h, s0, v0, a0 = decode_avhu_hunk(raw0)
            w1, h1, s1, v1, a1 = decode_avhu_hunk(raw1)
            assert (w, h) == (w1, h1)

            # Interleave field 0 (even rows) and field 1 (odd rows) into 720x524 frame
            stride = w * 2
            ref_frame = fy.read(stride * h * 2)
            for r in range(h):
                if v0[r * stride : (r + 1) * stride] != ref_frame[(2 * r) * stride : (2 * r + 1) * stride]:
                    raise AssertionError(f"Video mismatch at field {hidx} row {r}")
                if v1[r * stride : (r + 1) * stride] != ref_frame[(2 * r + 1) * stride : (2 * r + 2) * stride]:
                    raise AssertionError(f"Video mismatch at field {hidx + 1} row {r}")
            total_vid_bytes += len(ref_frame)

            # Interleave stereo PCM (s16le) for field 0 then field 1
            for fnum, (samps, a) in ((hidx, (s0, a0)), (hidx + 1, (s1, a1))):
                got_pcm = bytearray(samps * 4)
                lch, rch = a[0], a[1]
                for i in range(samps):
                    struct.pack_into("<hh", got_pcm, i * 4, lch[i], rch[i])
                ref_pcm = fp.read(samps * 4)
                cmp_len = len(ref_pcm)
                if cmp_len == 0 or got_pcm[:cmp_len] != ref_pcm:
                    raise AssertionError(f"PCM mismatch at field {fnum}")
                total_pcm_bytes += cmp_len

        # Ensure EOF reached on both reference files
        assert fy.read(1) == b"", "Extra unread bytes in reference .yuyv!"
        assert fp.read(1) == b"", "Extra unread bytes in reference .pcm!"
        fy.close()
        fp.close()

    dt = time.perf_counter() - t0
    print(f"  [PASS] Video bit-exact across ALL {chd.total_hunks} fields ({total_vid_bytes:,} bytes = 0 diffs)!")
    print(f"  [PASS] Audio bit-exact across ALL {chd.total_hunks} fields ({total_pcm_bytes:,} bytes = 0 diffs)!")
    print(f"  [TIME] Decoded & verified {chd.total_hunks} fields in {dt:.2f}s ({chd.total_hunks / dt:.1f} fields/s in pure Python)")


def main() -> None:
    ap = argparse.ArgumentParser(description="Gate 1 CHD v5 avhu reference decoder")
    ap.add_argument("chd", nargs="+", help="CHD file(s) to analyze or verify")
    ap.add_argument("--yuyv", help="Reference .yuyv file for bit-exact video check")
    ap.add_argument("--pcm", help="Reference .pcm file for bit-exact audio check")
    ap.add_argument("--avld", help="Reference .avld file for bit-exact metadata check")
    args = ap.parse_args()

    if args.yuyv and args.pcm:
        verify_trial(args.chd[0], args.yuyv, args.pcm, args.avld)
    else:
        for p in args.chd:
            with CHDFile(p) as chd:
                analyze_chd_stats(chd)


if __name__ == "__main__":
    main()

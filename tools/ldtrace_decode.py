#!/usr/bin/env python3
"""Decode the RV32 firmware's laserdisc seek trace (fw/main.c, TRACE_BASE).

On the MiSTer, with the core running, dump the trace (header + 2048 x 32-byte records = 64 KB + 32):

    python3 -c "import mmap,os;f=os.open('/dev/mem',os.O_RDONLY|os.O_SYNC);m=mmap.mmap(f,0x11000,mmap.MAP_SHARED,mmap.PROT_READ,offset=0x31F00000);open('/tmp/ldtrace.bin','wb').write(m[:])"

(Physical 0x31F00000 = RV32 0x20F00000. dd on /dev/mem fails with "Bad address".)

Copy /tmp/ldtrace.bin to the PC and run:

    python tools/ldtrace_decode.py ldtrace.bin [--disc-fps 23.976]

Each line: seq, time (s since the first record shown), event, details.
"""
import argparse
import struct
import sys

MTIME_HZ = 40_000_000
TYPES = {1: "MOUNT", 2: "SEEK", 3: "PLAY", 4: "JUMP", 5: "AOPEN", 6: "ASTAT", 7: "SINGE", 8: "SQUELCH", 9: "LDOP", 10: "HOST", 11: "SEEKDBG", 12: "AVLOCK", 13: "SEEKWAIT"}


def ld_stat(v):
    frame = v & 0x1FFFF
    flags = []
    if v & (1 << 17): flags.append("seekpend")
    if v & (1 << 18): flags.append("playing")
    if v & (1 << 19): flags.append("cpupause")
    if v & (1 << 20): flags.append("seekhold")
    return f"frame {frame}" + (" [" + ",".join(flags) + "]" if flags else "")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("--last", type=int, default=0, help="show only the last N records")
    args = ap.parse_args()

    data = open(args.dump, "rb").read()
    magic, written, ring, rwords = struct.unpack_from("<4I", data, 0)
    if magic != 0x5254444C:
        sys.exit(f"no trace header (magic {magic:#010x}); is the new core running and the dump offset right?")
    rec_bytes = rwords * 4
    first = max(0, written - ring)
    if args.last:
        first = max(first, written - args.last)
    underruns = struct.unpack_from("<I", data, 16)[0]
    print(f"{written} records written, ring {ring}; showing {first}..{written - 1}; "
          f"audio FIFO underruns while playing: {underruns}")

    t0 = None
    prev_t = None
    prev_astat_t = None   # start of the current audio profile window (PLAY edge or last ASTAT)
    for seq in range(first, written):
        off = 32 + (seq % ring) * rec_bytes
        w = struct.unpack_from(f"<{rwords}I", data, off)
        typ, s = w[0] >> 24, w[0] & 0xFFFFFF
        if s != (seq & 0xFFFFFF):
            print(f"#{seq}: record overwritten while dumping, skipped")
            continue
        t = w[1]
        if t0 is None:
            t0 = t
        el = ((t - t0) & 0xFFFFFFFF) / MTIME_HZ
        dt = "" if prev_t is None else f" (+{((t - prev_t) & 0xFFFFFFFF) / MTIME_HZ * 1000:.0f} ms)"
        prev_t = t
        name = TYPES.get(typ, f"T{typ}")
        a, b, c, d, e, f = w[2:8]
        if typ == 1:
            seg = f" tar seg {e & 0xFFFF}" if (e >> 24) == 0x7A else ""
            disc = "29.97" if f >> 31 else "23.976"
            mpeg = f"{(f & 0xFFFF) / 1000:g}" if f & 0xFFFF else "unknown"
            det = (f"pics {a}, leader {b}, fields {(c >> 1) & 1}, dat {'yes' if c & 1 else 'NO (scanned)'}, "
                   f"m2v {d} bytes, disc {disc} fps, m2v {mpeg} fps{seg}, index {c >> 16} ms")
        elif typ == 2 and c == 0xFFFFFFFE:
            det = f"-> {a}  (was {ld_stat(b)})  CONTINUED: 0..2 frames past the stop in the same clip, no re-seek"
        elif typ == 2:
            pre_ms = (e & 0x7FFFFFFF) * 1000 / MTIME_HZ
            tot_ms = (f & 0x7FFFFFFF) * 1000 / MTIME_HZ
            det = (f"-> {a}  (was {ld_stat(b)})  pos {c:#x}  skip {d >> 8} I#{d & 0xFF}  "
                   f"preroll {pre_ms:.0f} ms{' TIMEOUT' if e >> 31 else ''}  total {tot_ms:.0f} ms"
                   f"{'  VRDY deferred (newer seek pending)' if f >> 31 else ''}")
        elif typ == 9:
            opn = {0: "NOP", 1: "SEARCH", 2: "PLAY", 3: "PLAY_SPD", 4: "STOP", 5: "PARK", 6: "AUTOSTOP", 7: "STEP_FWD",
                   8: "STEP_REV", 9: "SCAN_FWD", 10: "SCAN_REV", 11: "AUDIO1", 12: "AUDIO2", 13: "SKIP"}.get(a, str(a))
            det = f"transport {opn} arg {b}  at frame {c}{'  (+%d more since last)' % (e - 1) if e > 1 else ''}"
        elif typ == 12:
            det = f"audio re-locked at frame {a}: it was {b} samples ({b / 44.1:.0f} ms) behind the disc, underruns so far {c}"
        elif typ in (11, 13):
            names = ['vbuf_rst', 'sync_rst', 'rld_af', 'mvec_af', 'flush', 'vbw_full', 'vbr_full', 'vbr_empty',
                     'vld_err', 'getbits_valid', 'wait_state', 'vld_en', 'motcomp_busy', 'bwd_addr_empty',
                     'fwd_addr_empty', 'recon_rd_empty', 'recon_idle', 'stale_out', 'drained', 'ack_wait',
                     'armed', 'out_valid', 'out_fresh', 'pic_fresh']
            bits = lambda v: ' '.join(n for i, n in enumerate(names) if v >> (8 + i) & 1) + f' cnt={v & 0x3F}'
            mst = lambda v: f'STAT {v:#06x} (done={v & 1} act={v >> 1 & 1} busy={v >> 2 & 1} dma={v >> 3 & 1} live={v >> 4 & 1} pcnt={v >> 8 & 0x3F})'
            if typ == 13:
                result = "landed without reset" if d & 1 else "retry needed"
                det = (f'frame {a} at 300 ms: {mst(b)} | {bits(c)}  ->  '
                       f'{result} at {f * 1000 / MTIME_HZ:.1f} ms: {mst(d)} | {bits(e)}')
            else:
                det = (f'preroll TIMEOUT at frame {a}: {mst(b)} | {bits(c)}  ->  after reset retry ({f * 1000 / MTIME_HZ:.0f} ms): '
                       f'{mst(d)} | {bits(e)}')
        elif typ == 10:
            det = f"game -> player byte {a:#04x}  at frame {b}{'  (+%d more since last)' % (c - 1) if c > 1 else ''}"
        elif typ == 8:
            nm = lambda v: ("VIDEO-off " if v & 4 else "") + ("audio=%s" % {0: "both", 1: "ch1 only", 2: "ch2 only", 3: "MUTED"}[v & 3])
            det = f"SQUELCH LD-V1000 firmware: {nm(a)}  (was {nm(b)})  {ld_stat(c)}"
        elif typ == 3:
            det = f"{'start' if a & (1 << 18) else 'stop '}  {ld_stat(a)}  underruns so far {c}"
            prev_astat_t = t
        elif typ == 4:
            det = f"{a} -> {b}  ({ld_stat(c)})"
        elif typ == 5:
            det = (f".ogg open {a} ms  {'ok' if b else 'FAILED'}  {'fresh' if d else 'switch'}  "
                   f"setup reused {c} times so far  tar seg {e}")
            if f:
                det += f"  {f >> 12} Hz {(f >> 10) & 3}ch {f & 1023} kbps"
        elif typ == 6:
            win = (t - prev_astat_t) & 0xFFFFFFFF if prev_astat_t is not None else 0
            frames = e >> 16
            ms = lambda x: x / (MTIME_HZ / 1000)
            pct = (lambda x: f"{100 * x / win:.0f}%") if win else (lambda x: "?")
            det = (f"audio {frames} frames ({frames / 44.1:.0f} ms of sound) in {ms(win):.0f} ms  "
                   f"decode {ms(b):.0f} ms ({pct(b)})  SD wait {ms(c):.0f} ms over {d >> 16} reads "
                   f"(max {d & 0xFFFF} ms)  push {ms(a):.0f} ms  longest decode {(f >> 16) & 0xFF} ms  "
                   f"lowest FIFO {e & 0xFFFF}  underruns {f & 0xFFFF}"
                   f"{f'  decode errors {(f >> 24) & 15}' if (f >> 24) & 15 else ''}"
                   f"{f'  EOF hits {f >> 28}' if f >> 28 else ''}")
            prev_astat_t = t
        else:
            det = " ".join(f"{x:#x}" for x in (a, b, c, d, e, f))
        print(f"#{seq:<6} {el:9.3f}s{dt:>12}  {name:<5} {det}")


if __name__ == "__main__":
    main()

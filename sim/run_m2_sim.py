import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FFMPEG = r"C:\ProgramData\chocolatey\bin\ffmpeg.exe"
FFPROBE = r"C:\ProgramData\chocolatey\bin\ffprobe.exe"
IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"


def make_barcode_frame(w, h, frame_id):
    """Encode 4-bit frame_id (0..15) as 4 vertical 64px bars: 1=Yellow(255,255,0), 0=Blue(0,0,255)."""
    bar_w = w // 4
    yellow = bytes([255, 255, 0])
    blue = bytes([0, 0, 255])
    row = b"".join((yellow if ((frame_id >> (3 - b)) & 1) else blue) * bar_w for b in range(4))
    return row * h


def daphne_mpegscan_and_header(data):
    """Exact port of Daphne VLDP mpegscan.c + vldp_cache_sequence_header()."""
    frame_pos = []
    pic_types_coded = []
    seq_hdr_end = None

    i = 0
    n = len(data)
    while i <= n - 4:
        if data[i] == 0x00 and data[i + 1] == 0x00 and data[i + 2] == 0x01:
            code = data[i + 3]
            if code == 0xB8 and seq_hdr_end is None:
                seq_hdr_end = i
            elif code == 0x00 and i + 5 < n:
                if seq_hdr_end is None:
                    seq_hdr_end = i
                # Picture coding type = bits [5:3] of byte i+5 (after 10-bit temporal_reference)
                ptype = (data[i + 5] >> 3) & 0x07
                pic_types_coded.append(ptype)
                if ptype == 1:  # I-frame
                    frame_pos.append(i)
                else:
                    frame_pos.append(0xFFFFFFFF)
        i += 1

    assert seq_hdr_end is not None and 0 < seq_hdr_end <= 256, f"Bad seq_hdr_end={seq_hdr_end}"
    return data[:seq_hdr_end], frame_pos, pic_types_coded


def daphne_resolve_search(frame_pos, req_frame):
    """Exact port of Daphne vldp_internal.c:958-994 open-GOP search resolver."""
    actual = req_frame
    proposed = frame_pos[actual]
    frames_to_skip = 0
    skipped_i = 0

    while True:
        while proposed == 0xFFFFFFFF and actual > 0:
            frames_to_skip += 1
            actual -= 1
            proposed = frame_pos[actual]
        skipped_i += 1
        # Open-GOP safeguard: if < 3 frames from first I-frame, step back one more GOP!
        if skipped_i < 2 and frames_to_skip < 3 and actual > 0:
            proposed = 0xFFFFFFFF
        else:
            break

    assert proposed != 0xFFFFFFFF, f"Failed to resolve I-frame for req_frame={req_frame}"
    return proposed, frames_to_skip, skipped_i


def generate_m2_fixtures():
    m2v_path = os.path.join(ROOT, "sim", "m2_test.m2v")
    m2v_hex = os.path.join(ROOT, "sim", "m2_test_m2v.hex")
    hdr_hex = os.path.join(ROOT, "sim", "m2_seq_hdr.hex")
    vec_hex = os.path.join(ROOT, "sim", "m2_seek_vecs.hex")

    w, h, num_frames = 256, 32, 16
    raw_rgb = b"".join(make_barcode_frame(w, h, f) for f in range(num_frames))

    # Encode 16-frame multi-GOP OPEN-GOP MPEG-2 stream (-g 6 -bf 2, no +cgop!)
    cmd = [
        FFMPEG, "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo",
        "-pix_fmt", "rgb24",
        "-s", f"{w}x{h}",
        "-r", "24000/1001",
        "-i", "pipe:0",
        "-c:v", "mpeg2video",
        "-pix_fmt", "yuv420p",
        "-g", "6",
        "-bf", "2",
        "-b_strategy", "0",
        "-sc_threshold", "1000000000",
        "-q:v", "2",
        "-f", "mpeg2video",
        m2v_path,
    ]
    subprocess.run(cmd, input=raw_rgb, check=True)

    probe = subprocess.check_output(
        [FFPROBE, "-hide_banner", "-loglevel", "error", "-show_entries", "frame=pict_type", "-of", "csv=p=0", m2v_path],
        text=True,
    ).strip().splitlines()
    disp_types = [t.strip().rstrip(",") for t in probe if t.strip()]
    print(f"[run_m2_sim] ffprobe display-order frames ({len(disp_types)}): {disp_types}", flush=True)
    assert len(disp_types) == num_frames, f"Expected {num_frames} frames, got {len(disp_types)}"

    data = open(m2v_path, "rb").read()
    seq_hdr, frame_pos, coded_types = daphne_mpegscan_and_header(data)
    type_names = [{1: "I", 2: "P", 3: "B"}.get(t, "?") for t in coded_types]
    print(f"[run_m2_sim] mpegscan coded-order frames ({len(frame_pos)}): {type_names}", flush=True)
    print(f"[run_m2_sim] Sequence header cached: {len(seq_hdr)} bytes; I-frame offsets: {[(idx, hex(p)) for idx, p in enumerate(frame_pos) if p != 0xFFFFFFFF]}", flush=True)
    assert len(frame_pos) == num_frames

    # Verify GOP 1 is genuinely an OPEN GOP (coded I followed immediately by leading B-frames)
    i_indices = [idx for idx, p in enumerate(frame_pos) if p != 0xFFFFFFFF]
    assert len(i_indices) >= 3, f"Expected >= 3 GOPs, got I-frames at {i_indices}"
    gop1_i = i_indices[1]
    assert coded_types[gop1_i + 1] == 3, f"Expected open-GOP leading B-frame after I at coded idx {gop1_i}, got {type_names}"

    # 6 comprehensive seek test vectors:
    #   0: Frame 3  — P-frame in GOP 0
    #   1: Frame 5  — Open-GOP leading B-frame (naive skip < 3 -> steps back to GOP 0!)
    #   2: Frame 7  — Closed B-frame in Open GOP 1 (skip >= 3 -> jumps to mid-sector GOP 1 I-frame + replays Sequence Header!)
    #   3: Frame 13 — Closed B-frame in Open GOP 2 (LBA=2 + sub-sector byte_off + Sequence Header replay!)
    #   4: Frame 6  — Open-GOP I-frame (naive skip = 2 < 3 -> steps back to GOP 0!)
    #   5: Frame 0  — First I-frame (preroll_cnt_in = 0 boundary test!)
    targets = [3, 5, 7, 13, 6, 0]
    vecs = []
    for tgt in targets:
        pos, skip, sk_i = daphne_resolve_search(frame_pos, tgt)
        print(f"[run_m2_sim]   target={tgt:2d} (disp={disp_types[tgt]}): proposed_pos=0x{pos:04x} (LBA={pos >> 9}, off={pos & 511}), skip={skip}, skipped_I={sk_i}", flush=True)
        vecs.extend([tgt, pos, skip])

    # Sanity-check that seek #1/#3 triggered open-GOP step-back (skipped_I == 2) and seek #2 jumped mid-file (pos > 0)!
    assert vecs[2 * 3 + 1] > 0, "Seek #2 must jump to mid-file GOP 1 offset > 0!"
    assert daphne_resolve_search(frame_pos, 5)[2] == 2, "Frame 5 must exercise open-GOP step-back (skipped_I == 2)!"

    with open(m2v_hex, "w") as f:
        for b in data:
            f.write(f"{b:02x}\n")
    with open(hdr_hex, "w") as f:
        for b in seq_hdr:
            f.write(f"{b:02x}\n")
    with open(vec_hex, "w") as f:
        for w32 in vecs:
            f.write(f"{w32:08x}\n")

    return len(data), len(seq_hdr)


def main():
    os.chdir(ROOT)
    m2v_len, hdr_len = generate_m2_fixtures()

    rtl_files = [
        "rtl/mpeg2/framestore.v",
        "rtl/mpeg2/framestore_request.v",
        "rtl/mpeg2/framestore_response.v",
        "rtl/mpeg2/fwft.v",
        "rtl/mpeg2/getbits.v",
        "rtl/mpeg2/idct.v",
        "rtl/mpeg2/iquant.v",
        "rtl/mpeg2/mem_addr.v",
        "rtl/mpeg2/mixer.v",
        "rtl/mpeg2/motcomp.v",
        "rtl/mpeg2/motcomp_addrgen.v",
        "rtl/mpeg2/motcomp_dcttype.v",
        "rtl/mpeg2/motcomp_motvec.v",
        "rtl/mpeg2/motcomp_picbuf.v",
        "rtl/mpeg2/motcomp_recon.v",
        "rtl/mpeg2/mpeg2video.v",
        "rtl/mpeg2/pixel_queue.v",
        "rtl/mpeg2/read_write.v",
        "rtl/mpeg2/regfile.v",
        "rtl/mpeg2/resample.v",
        "rtl/mpeg2/resample_addrgen.v",
        "rtl/mpeg2/resample_bilinear.v",
        "rtl/mpeg2/resample_dta.v",
        "rtl/mpeg2/reset.v",
        "rtl/mpeg2/rld.v",
        "rtl/mpeg2/syncgen.v",
        "rtl/mpeg2/syncgen_intf.v",
        "rtl/mpeg2/synchronizer.v",
        "rtl/mpeg2/vbuf.v",
        "rtl/mpeg2/vld.v",
        "rtl/mpeg2/watchdog.v",
        "rtl/mpeg2/wrappers.v",
        "rtl/mpeg2/xfifo_sc.v",
        "rtl/mpeg2/xilinx_fifo_dc.v",
        "rtl/mpeg2/xilinx_fifo.v",
        "rtl/mpeg2/xilinx_fifo_sc.v",
        "rtl/mpeg2/xilinx_fifo144.v",
        "rtl/mpeg2/xilinx_fifo216.v",
        "rtl/mpeg2/yuv2rgb.v",
        "rtl/video/monitor_look.sv",
        "rtl/mpeg2/vidfeed_cdc.sv",
        "rtl/mpeg2/disp_vscale.sv",
        "rtl/mpeg2/disp_hstretch.sv",
        "rtl/mpeg2/ref_dta_gate.sv",
        "rtl/mpeg2/mem_req_prefetch.sv",
        "rtl/mpeg2/mem_shim_burst.sv",
        "rtl/video/m2v_es_streamer.sv",
        "sim/m2_preroll_seek_tb.sv",
    ]

    vvp_out = os.path.join(ROOT, "sim", "m2_tb.vvp")
    compile_cmd = [
        IVERILOG,
        "-g2012",
        "-D__IVERILOG__",
        "-I", "rtl/mpeg2/mem_override",
        "-I", "rtl/mpeg2",
        "-s", "m2_preroll_seek_tb",
        "-o", vvp_out,
    ] + rtl_files

    print("[run_m2_sim] Compiling with iverilog...", flush=True)
    subprocess.check_call(compile_cmd)

    print("[run_m2_sim] Running M2 preroll seek simulation...", flush=True)
    proc = subprocess.Popen(
        [VVP, "-N", vvp_out, f"+M2V_SIZE={m2v_len}", f"+HDR_SIZE={hdr_len}"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    out_lines = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out_lines.append(line)
    rc = proc.wait()
    full_out = "".join(out_lines)
    if rc != 0 or "PASS: M2 Seek Flush, Sequence Header Replay & Preroll Skip verified" not in full_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

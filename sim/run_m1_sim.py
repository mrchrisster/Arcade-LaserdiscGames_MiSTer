import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FFMPEG = r"C:\ProgramData\chocolatey\bin\ffmpeg.exe"
IVERILOG = r"C:\iverilog\bin\iverilog.exe"
VVP = r"C:\iverilog\bin\vvp.exe"


def generate_test_m2v():
    m2v_path = os.path.join(ROOT, "sim", "m1_test.m2v")
    hex_path = os.path.join(ROOT, "sim", "m1_test_m2v.hex")
    ffprobe = FFMPEG.replace("ffmpeg.exe", "ffprobe.exe")

    # Pipe 4 exact 512x32 RGB24 frames at 24000/1001 (23.976 fps = MPEG code 1)
    # Presentation order:
    #   Frame 0 (I): Blue   (0,   0, 255)
    #   Frame 1 (B): Green  (0, 255,   0)
    #   Frame 2 (B): Yellow (255, 255, 0)
    #   Frame 3 (P): Cyan   (0, 255, 255)
    w, h = 512, 32
    colors = [
        bytes([0, 0, 255]),
        bytes([0, 255, 0]),
        bytes([255, 255, 0]),
        bytes([0, 255, 255]),
    ]
    raw_rgb = b"".join(c * (w * h) for c in colors)

    cmd = [
        FFMPEG, "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo",
        "-pix_fmt", "rgb24",
        "-s", f"{w}x{h}",
        "-r", "24000/1001",
        "-i", "pipe:0",
        "-c:v", "mpeg2video",
        "-pix_fmt", "yuv420p",
        "-g", "12",
        "-bf", "2",
        "-b_strategy", "0",
        "-sc_threshold", "1000000000",
        "-q:v", "2",
        "-f", "mpeg2video",
        m2v_path,
    ]
    subprocess.run(cmd, input=raw_rgb, check=True)
    probe = subprocess.check_output(
        [ffprobe, "-hide_banner", "-loglevel", "error", "-show_entries", "frame=pict_type", "-of", "csv=p=0", m2v_path],
        text=True,
    ).strip().splitlines()
    types = [t.strip().rstrip(",") for t in probe if t.strip()]
    print(f"[run_m1_sim] ffprobe verified {len(types)} frames in {m2v_path}: {types}", flush=True)
    assert len(types) == 4 and "B" in types and "P" in types and "I" in types, f"Unexpected frame types: {types}"

    data = open(m2v_path, "rb").read()
    if not data.endswith(b"\x00\x00\x01\xb7"):
        data += b"\x00\x00\x01\xb7"
    data += b"\x00" * 16
    with open(hex_path, "w") as f:
        for b in data:
            f.write(f"{b:02x}\n")
    print(f"[run_m1_sim] Generated {m2v_path} ({len(data)} bytes with SEQ_END pad)", flush=True)
    return len(data)


def main():
    os.chdir(ROOT)
    size = generate_test_m2v()

    mpeg2_v_files = [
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
        "rtl/video/ovl_line_cdc.sv",
        "rtl/video/led_band.v",
        "sim/m1_mpeg2_bringup_tb.sv",
    ]

    vvp_out = os.path.join(ROOT, "sim", "m1_tb.vvp")
    compile_cmd = [
        IVERILOG,
        "-g2012",
        "-D__IVERILOG__",
        "-I", "rtl/mpeg2/mem_override",
        "-I", "rtl/mpeg2",
        "-s", "m1_mpeg2_bringup_tb",
        "-o", vvp_out,
    ] + mpeg2_v_files

    print("[run_m1_sim] Compiling with iverilog...")
    subprocess.check_call(compile_cmd)

    print("[run_m1_sim] Running simulation...", flush=True)
    proc = subprocess.Popen([VVP, "-N", vvp_out, f"+M2V_SIZE={size}"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out_lines = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out_lines.append(line)
    rc = proc.wait()
    full_out = "".join(out_lines)
    if rc != 0 or "PASS: M1 MPEG-2 video bring-up verified" not in full_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

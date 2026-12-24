#!/usr/bin/env python3
"""CRT scale, end to end: a 512x480 MPEG-2 checkerboard through the core's display chain (FULL=1: the whole decoder, hours) and the same checkerboard drawn by
a model board through ovl_line_cdc.sv. For every size on 480i and 240p: the film must fill exactly its box with black around
it, the overlay must lie on the film, and in MARK mode every one of the 240 overlay rows must reach the screen.
usage: run_crt_size_sim.py [work folder] [k ...]      k = 0 2 .. 14 (default 0 2 6 10 14); needs Icarus, ffmpeg, numpy (SIM=modelsim: far slower on this design)"""
import os, re, subprocess, sys
import numpy as np
from concurrent.futures import ThreadPoolExecutor
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(ROOT)
W = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(ROOT, "sim", "crt_size"); os.makedirs(W, exist_ok=True)
KS = [int(x) for x in sys.argv[2:]] or [0, 2, 6, 10, 14]
# film: 32x32 squares, 200 and 90 (never black, so the border shows)
y, x = np.mgrid[0:480, 0:512]; img = np.where((x // 32 + y // 32) & 1, 200, 90).astype(np.uint8)
subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "gray", "-s", "512x480", "-r", "30000/1001", "-i", "pipe:0", "-c:v", "mpeg2video",
                "-pix_fmt", "yuv420p", "-g", "1", "-q:v", "2", "-f", "mpeg2video", f"{W}/t.m2v"], input=img.tobytes() * 3, check=True)
d = open(f"{W}/t.m2v", "rb").read() + b"\0\0\1\xb7" + b"\0" * 16
open(f"{W}/t.hex", "w").write("\n".join("%02x" % b for b in d))
# bench: the decoder hookup of m1_mpeg2_bringup_tb.sv with a full raster
s = open("sim/m1_mpeg2_bringup_tb.sv", encoding="utf8").read()
def sub(a, b):
    global s
    assert a in s, a
    s = s.replace(a, b)
s = s[:s.index("    // Overlay CDC + Dragon's Lair")]
sub("module m1_mpeg2_bringup_tb;", "module crt_size_tb;\n    integer kk = 0;  integer p240 = 0;  integer mark = 0;  wire [3:0] shrink = kk[3:0];")
sub("        .disp_hfill_en          (hfill_en),\n        .disp_vscale_mode       (2'd0),\n        .disp_shrink            (4'd0),", "        .disp_hfill_en          (1'b1),\n        .disp_vscale_mode       (p240 ? 2'd3 : 2'd0),\n        .disp_shrink            (shrink),\n        .dbg_seek               (),")
s += '''
    wire [15:0] hraw, sy;  wire [23:0] orgb;  wire oop, inpic;  reg bop;  reg [23:0] brgb;
    always @(posedge clk_core) begin                                   // the model board, one register like the real ones
        brgb <= {16'd0, sy[7:0]};
        bop  <= (hraw < 512) & (mark ? (hraw[8:1] == sy[7:0]) : (hraw[5] ^ sy[4]));
    end
    ovl_line_cdc u_ovl (.clk_core(clk_core), .rst_core(rst_core), .core_hraw(hraw), .core_sx(), .core_sy(sy), .core_sy_nx(), .core_vrel(), .core_y192(), .core_y_in(),
        .core_crt_240p(), .core_ce_pix(), .core_vblank(), .core_ovl_rgb(brgb), .core_ovl_opaque(bop), .dot_clk(dot_clk), .dot_rst_n(rst_n),
        .dot_h_pos(mpeg_hp_al), .dot_v_pos(mpeg_vp_al), .dot_h_blank(mpeg_hb_al), .dot_v_blank(mpeg_vb_al), .dot_pixrep(1'b1), .dot_interlaced(p240 == 0),
        .dot_p240(p240 != 0), .dot_act_w(12'd720), .dot_act_h(p240 ? 12'd240 : 12'd480), .dot_flip(1'b0), .dot_shrink(shrink), .dot_in_pic(inpic),
        .dot_x_512(), .dot_y_vid(), .dot_ovl_rgb(orgb), .dot_ovl_opaque(oop));
    task wreg(input [3:0] a, input [31:0] v); begin @(posedge clk_dec); reg_addr <= a; reg_dta_in <= v; reg_wr_en <= 1; @(posedge clk_dec); reg_wr_en <= 0; end endtask
    integer f, fields = 0, live = 0;  reg vq = 0;  reg [8*200:1] outn;
    always @(posedge dot_clk) begin
        vq <= mpeg_vb_al;
        if (mpeg_vb_al & ~vq & mpeg_live) begin
            fields = fields + 1;
            $display("field %0d at %0d us", fields, $time / 1000);  if (fields == 4) begin $fclose(f); $display("RESULT done"); $finish; end
        end
        // two whole fields once the picture is steady; one line per pixel: v h film overlay row
        if (fields >= 2 && mpeg_pixel_en && ~mpeg_vb_al && ~mpeg_hb_al && mpeg_hp_al[0]) $fwrite(f, "%0d %0d %0d %0d %0d\\n", mpeg_vp_al, mpeg_hp_al >> 1, mpeg_g, oop, orgb[7:0]);
    end
    initial begin
        if ($value$plusargs("K=%d", kk)) ;  if ($value$plusargs("P240=%d", p240)) ;  if ($value$plusargs("MARK=%d", mark)) ;  if ($value$plusargs("OUT=%s", outn)) ;
        if ($value$plusargs("M2V_SIZE=%d", m2v_file_size)) ;
        $readmemh("t.hex", sd_img);  f = $fopen(outn, "w");
        repeat (16) @(posedge clk_core);  rst_core <= 0;  rst_n <= 1;  wait (mpeg_sync_rst === 1'b1);  repeat (12) @(posedge clk_dec);
        wreg(4'h1, {4'b0, 12'd720, 4'b0, 12'd857});  wreg(4'h2, {4'b0, 12'd735, 4'b0, 12'd797});
        wreg(4'h3, p240 ? {4'b0, 12'd240, 4'b0, 12'd261} : {4'b0, 12'd480, 4'b0, 12'd261});  wreg(4'h4, {4'b0, 12'd244, 4'b0, 12'd247});
        wreg(4'h5, p240 ? {4'b0, 12'd0, 13'b0, 3'b010} : {4'b0, 12'd429, 13'b0, 3'b011});
        wreg(4'hb, {21'b0, p240 != 0, 5'd0, 1'b1, 3'd0, 1'b0});
        @(posedge clk_core);  img_size <= m2v_file_size;  img_mounted <= 1;  @(posedge clk_core);  img_mounted <= 0;
        #200000000 $display("TIMEOUT fields=%0d live=%0d", fields, mpeg_live);  $finish;
    end
endmodule
'''
s = s.replace("parameter integer MAX_M2V_BYTES = 262144;", "parameter integer MAX_M2V_BYTES = 1048576;")
# the raster restarts with part of a line still queued: the first fields are black or partial, so measure fields 5 and 6
sub("if (fields == 4)", "if (fields == 7)"); sub("if (fields >= 2 &&", "if (fields >= 5 &&")
if not os.environ.get("FULL"): sub("    always #5.556  clk_mem  = ~clk_mem;\n", "")     # no memory to run: see below
open(f"{W}/tb.sv", "w", encoding="utf8").write(s)
m1 = open("sim/run_m1_sim.py", encoding="utf8").read(); src = [f for f in re.findall(r'"(rtl/[^"]+\.s?v)"', m1) if "led_band" not in f]
if "rtl/mpeg2/disp_vscale.sv" not in src: src.append("rtl/mpeg2/disp_vscale.sv")
# The decoder alone takes hours here and is not what the CRT scale touches. Unless FULL=1, mpeg2video is replaced by a module
# with the same ports whose display chain (scaler, stretch, queue, raster, mixer, RGB) is cut verbatim out of mpeg2video.v and
# is fed the checkerboard as resample_bilinear would deliver it: macroblock bursts, frame-top codes, almost_full at burst start.
if not os.environ.get("FULL"):
    v = open("rtl/mpeg2/mpeg2video.v", encoding="utf8").read()
    head = v[v.index("module mpeg2video #("):]; head = head[:head.index("\n  );") + 5] if "\n  );" in head[:9000] else head[:re.search(r"\n\s*\);", head).end()]
    slab = v[v.index("  reg   [3:0] shr_s1, shr_s2, shr_k;"):v.index("  /* Register file */")]
    assert "pixel_queue pixel_queue" in slab and "mixer mixer" in slab and "disp_vscale disp_vscale" in slab and "yuv2rgb yuv2rgb" in slab
    stub = "`include \"timescale.v\"\n" + head + '''
  wire hard_rst, sync_rst, disp_rst, dot_rst, dot_disp_rst, pixel_wr_en, pixel_wr_almost_full, pixel_wr_en_hs, pixel_wr_almost_full_hs, pixel_wr_full, pixel_wr_overflow;
  reg [15:0] rs = 0;  always @(posedge clk) rs <= rst ? {rs[14:0], 1'b1} : 16'd0;
  reg [7:0] drs = 0;  always @(posedge dot_clk) drs <= {drs[6:0], rs[15]};
  // modeline registers (regfile.v), then the raster restarts with them
  reg [11:0] horizontal_resolution = 720, horizontal_length = 857, horizontal_sync_start = 735, horizontal_sync_end = 797, vertical_resolution = 480, vertical_length = 261;
  reg [11:0] vertical_sync_start = 244, vertical_sync_end = 247, horizontal_halfline = 429;  reg clip_display_size = 0, pixel_repetition = 1, interlaced = 1;  reg [7:0] sgr = 0;
  always @(posedge clk) begin
    sgr <= {sgr[6:0], 1'b1};
    if (reg_wr_en) begin sgr <= 0;  case (reg_addr)
      4'h1: {horizontal_resolution, horizontal_length} <= {reg_dta_in[27:16], reg_dta_in[11:0]};
      4'h2: {horizontal_sync_start, horizontal_sync_end} <= {reg_dta_in[27:16], reg_dta_in[11:0]};
      4'h3: {vertical_resolution, vertical_length} <= {reg_dta_in[27:16], reg_dta_in[11:0]};
      4'h4: {vertical_sync_start, vertical_sync_end} <= {reg_dta_in[27:16], reg_dta_in[11:0]};
      4'h5: {horizontal_halfline, clip_display_size, pixel_repetition, interlaced} <= {reg_dta_in[27:16], reg_dta_in[2:0]};
      default: ; endcase end
  end
  wire syncgen_rst = sgr[7] & rs[15];
  assign hard_rst = rs[15];  assign sync_rst = rs[15];  assign disp_rst = rs[15];  assign dot_rst = drs[7];  assign dot_disp_rst = drs[7];
  assign sync_rst_out = rs[15];  assign video_live = rs[15];  assign busy = 1'b0;  assign error = 1'b0;
  wire [13:0] horizontal_size = 512, vertical_size = 480, display_horizontal_size = 0, display_vertical_size = 0;  wire [7:0] mb_width = 32;
  wire dot_interlaced = interlaced, dot_pixel_repetition = pixel_repetition;  wire [7:0] dot_matrix_coefficients = 8'd5;
  wire [7:0] y_resample, u_resample, v_resample, osd_resample, y_hs, u_hs, v_hs, osd_hs, y_pqueue, u_pqueue, v_pqueue, osd_pqueue, y_mixer, u_mixer, v_mixer, osd_mixer;
  wire [2:0] position_resample, position_hs, position_pqueue;  wire pixel_rd_en_pqueue, pixel_rd_empty_pqueue, pixel_rd_valid_pqueue, pixel_rd_underflow_pqueue;
  wire pixel_en_gen, h_sync_gen, v_sync_gen, h_blank_gen, v_blank_gen, h_sync_mixer, v_sync_mixer, pixel_en_mixer, dot_frame_top_par_err;
  // the model of resample_bilinear: 240 lines a scan, 480i one field after the other, 240p every second line of the frame
  reg [9:0] mx = 0;  reg [8:0] ml = 0;  reg fld = 0, run = 0, we = 0;  reg [7:0] my = 0;  reg [2:0] mp = 0;
  wire [8:0] fl = {ml[7:0], 1'b0} | (interlaced & fld);  wire [4:0] blen_end = 5'd15;
  always @(posedge clk) begin
    we <= 0;
    if (~syncgen_rst) begin mx <= 0; ml <= 0; fld <= 0; run <= 0; end
    else if (~run) run <= ~pixel_wr_almost_full_rs;
    else begin
      we <= 1;  my <= (mx[5] ^ fl[5]) ? 8'd189 : 8'd93;         // 200 and 90 after yuv2rgb
      mp <= mx == 0 ? (ml == 0 ? {2'd0, interlaced & fld} : (ml == 1 && ~interlaced) ? 3'd1 : 3'd2) : mx == 511 ? 3'd4 : 3'd3;
      if (mx[3:0] == 15) run <= 0;
      if (mx == 511) begin mx <= 0;  if (ml == 239) begin ml <= 0; fld <= ~fld; end else ml <= ml + 1; end else mx <= mx + 1;
    end
  end
  assign y_rs = my;  assign u_rs = 8'd128;  assign v_rs = 8'd128;  assign position_rs = mp;  assign pixel_wr_en_rs = we;
''' + slab + "\nendmodule\n"
    open(f"{W}/mpeg2video_display.v", "w", encoding="utf8").write(stub)
    src = [f"{W}/mpeg2video_display.v" if f == "rtl/mpeg2/mpeg2video.v" else f for f in src]
MS = os.environ.get("MODELSIM", "C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem")
def ms(*c): return subprocess.run([f"{MS}/{c[0]}", *c[1:]], cwd=W, capture_output=True, text=True, stdin=subprocess.DEVNULL)
ICA = os.environ.get("SIM", "icarus") == "icarus"; IV = os.environ.get("ICARUS", "C:/iverilog/bin")
if ICA: subprocess.run([f"{IV}/iverilog", "-g2012", "-D__IVERILOG__", "-I", "rtl/mpeg2/mem_override", "-I", "rtl/mpeg2", "-s", "crt_size_tb", "-o", f"{W}/tb.vvp", *src, f"{W}/tb.sv"], check=True)
elif not os.path.isdir(f"{W}/work"): ms("vlib", "work")
if not ICA:
  c = ms("vlog", "-quiet", "-sv", "-suppress", "2388,2583,13314", "+define+__IVERILOG__", f"+incdir+{ROOT}/rtl/mpeg2/mem_override", f"+incdir+{ROOT}/rtl/mpeg2", *[os.path.join(ROOT, f) for f in src], "tb.sv")
  if "** Error" in c.stdout: sys.exit(c.stdout[-2500:])
def one(a):
    k, p, m = a; o = f"o_{k}_{p}_{m}.txt"
    if ICA: r = subprocess.run([f"{IV}/vvp", "-N", "tb.vvp", f"+K={k}", f"+P240={p}", f"+MARK={m}", f"+OUT={o}", f"+M2V_SIZE={len(d)}"], cwd=W, capture_output=True, text=True)
    else: r = ms("vsim", "-c", "-l", f"log_{k}_{p}_{m}.txt", "-t", "1ps", "-wlf", f"x_{k}_{p}_{m}.wlf", "-do", "run -all; quit -f", "crt_size_tb", f"+K={k}", f"+P240={p}", f"+MARK={m}", f"+OUT={o}", f"+M2V_SIZE={len(d)}")
    n = f"{'240p' if p else '480i'} k={k:2d} {'mark ' if m else 'align'}"
    if "RESULT done" not in r.stdout: return False, n + " no picture: " + r.stdout[-200:]
    t = np.loadtxt(f"{W}/{o}", dtype=np.int32, converters=lambda v: int(v) if v.isdigit() else -1, encoding="ascii"); H = 240 if p else 480; g = np.zeros((H, 720), int); op = g.copy(); row = g.copy()
    ok = (t[:, 0] < H) & (t[:, 1] < 720); t = t[ok]; g[t[:, 0], t[:, 1]] = t[:, 2]; op[t[:, 0], t[:, 1]] = t[:, 3]; row[t[:, 0], t[:, 1]] = t[:, 4]
    top = (k if p else 2 * k); x0 = 3 * k; box = np.zeros_like(g, bool); box[top:H - top, x0:720 - x0] = True
    if m:
        seen = set(row[op == 1]); return len(seen) == 240 and not op[~box].any(), n + f" overlay rows on screen {len(seen)}/240"
    ys, xs = np.nonzero(g > 45); b = (xs.min(), xs.max() + 1, ys.min(), ys.max() + 1); want = (x0, 720 - x0, top, H - top)
    # overlay against film: compare away from the scaler's own blended edges
    f = g > 145; edge = np.zeros_like(box)
    for dy, dx in ((0, 1), (0, 2), (1, 0), (2, 0)):
        e = f != np.roll(f, (dy, dx), (0, 1)); edge |= e | np.roll(e, (-dy, -dx), (0, 1))
    bad = ((op == 1) != f) & box & ~edge
    good = b == want and not bad.any() and not op[~box].any() and (g[box] > 45).all()
    return good, n + f" film box x {b[0]}..{b[1]} y {b[2]}..{b[3]} (want {want[0]}..{want[1]} {want[2]}..{want[3]}), overlay off by >2: {bad.sum()} px, outside: {op[~box].sum()}, holes {(g[box] <= 45).sum()}"
jobs = [(k, p, 0) for p in (0, 1) for k in KS] + [(k, p, 1) for p in (0, 1) for k in KS if k]
bad = 0
with ThreadPoolExecutor(int(os.environ.get("JOBS", "8"))) as ex:
    for ok, msg in ex.map(one, jobs): print("PASS" if ok else "FAIL", msg, flush=True); bad += not ok
print("ALL PASS" if not bad else f"{bad} FAILED"); sys.exit(bool(bad))

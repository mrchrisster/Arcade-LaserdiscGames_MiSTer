"""M8: LD variable-speed playback (GP World's LD-V1000 A0-A7) through the real decoder.

Builds a 64-frame barcode stream with GP World's structure (closed GOPs of 16, two B
pictures between references), lands on frame 0 with the M2 seek path, then plays it
through a speed schedule while a transport model advances adv_cnt at the disc rate.
The testbench (generated from sim/m2_preroll_seek_tb.sv) reads the displayed frame
off the barcode at every raster and checks that the picture follows the frame count
at 1x, 2x, 3x, 1/2x and 5x, with no corruption or stalls.

Run: python -u sim/run_m8_sim.py
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_m2_sim as m2  # noqa: E402

ROOT = m2.ROOT
NUM_FRAMES = 96   # the run ends near frame 70: keep a later I in the stream
H = 128   # tall enough that the display's 8 KB read-ahead is a fraction of a frame, as at 720x480


def barcode8(w, h, fid):
    """8 vertical 32px bars, MSB left: 1 = yellow, 0 = blue (full frame number, no wrap)."""
    yellow, blue = bytes([255, 255, 0]), bytes([0, 0, 255])
    row = b"".join((yellow if (fid >> (7 - b)) & 1 else blue) * (w // 8) for b in range(8))
    return row * h


def make_stream():
    m2v_path = os.path.join(ROOT, "sim", "m8_test.m2v")
    w, h = 256, H
    raw = b"".join(barcode8(w, h, f) for f in range(NUM_FRAMES))
    cmd = [m2.FFMPEG, "-y", "-hide_banner", "-loglevel", "error",
           "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}", "-r", "30000/1001",
           "-i", "pipe:0", "-c:v", "mpeg2video", "-pix_fmt", "yuv420p",
           "-g", "16", "-bf", "2", "-b_strategy", "0", "-flags", "+cgop",
           "-sc_threshold", "1000000000", "-q:v", "2", "-f", "mpeg2video", m2v_path]
    subprocess.run(cmd, input=raw, check=True)
    data = open(m2v_path, "rb").read()
    seq_hdr, frame_pos, coded = m2.daphne_mpegscan_and_header(data)
    names = "".join({1: "I", 2: "P", 3: "B"}.get(t, "?") for t in coded)
    print(f"[run_m8_sim] {len(coded)} pictures, coded order {names}", flush=True)
    assert len(coded) == NUM_FRAMES
    with open(os.path.join(ROOT, "sim", "m8_test_m2v.hex"), "w") as f:
        f.writelines(f"{b:02x}\n" for b in data)
    with open(os.path.join(ROOT, "sim", "m8_seq_hdr.hex"), "w") as f:
        f.writelines(f"{b:02x}\n" for b in seq_hdr)
    with open(os.path.join(ROOT, "sim", "m8_seek_vecs.hex"), "w") as f:
        f.writelines(f"{w32:08x}\n" for w32 in (0, 0, 0))   # land on frame 0, no preroll
    return len(data), len(seq_hdr)


MAIN_SEQ = r'''
    // ------------------------------------------------------------------------
    // M8: transport model + per-raster displayed-frame log
    // ------------------------------------------------------------------------
    localparam integer FRAME_CYC = 2702700 >> 4;   // 29.97 fps disc frame, CAD_SIM_SHIFT 4 (longer than a raster)
    reg  [4:0] spd_q4  = 5'd4;
    reg  [7:0] adv_cnt = 8'd0;
    reg        play_on = 1'b0;
    integer    adv_total = 0, tp_cyc = 0, tp_acc = 0;
    always @(posedge clk_dec) begin
        if (play_on) begin
            if (tp_cyc >= FRAME_CYC - 1) begin
                tp_cyc = 0;
                tp_acc = tp_acc + spd_q4;
                adv_cnt <= adv_cnt + (tp_acc >> 2);
                adv_total = adv_total + (tp_acc >> 2);
                tp_acc = tp_acc & 3;
            end else tp_cyc = tp_cyc + 1;
        end
    end

    integer r_ones [0:7];
    integer r_zeros[0:7];
    integer r_bad = 0, shown = 0, last_code = -1, disp_frame = 0, rasters = 0, max_lag = 0, lag;
    integer max_step = 0, step, k;
    reg [31:0] bad_rgb = 0;
    reg     logging = 0;
    reg     vs_q8   = 0;
    always @(posedge dot_clk) begin
        vs_q8 <= (mpeg_vs === 1'b1);
        if (logging && (mpeg_vs === 1'b1) && !vs_q8) begin : raster_done
            integer code, okb, tot;
            code = 0; okb = 1;
            tot = r_bad;
            for (k = 0; k < 8; k = k + 1) tot = tot + r_ones[k] + r_zeros[k];
            for (k = 0; k < 8; k = k + 1)
                if (tot != 0 && (r_bad != 0 || ((r_ones[k] > 0) == (r_zeros[k] > 0))))
                    $display("[M8-TEAR] t=%0t raster %0d bar %0d ones %0d zeros %0d bad %0d first_bad_rgb=%h",
                             $time, rasters + 1, k, r_ones[k], r_zeros[k], r_bad, bad_rgb);
            for (k = 0; k < 8; k = k + 1) begin
                if ((r_ones[k] > 0) == (r_zeros[k] > 0)) okb = 0;
                code = code | ((r_ones[k] > r_zeros[k]) ? (1 << k) : 0);
                r_ones[k] = 0; r_zeros[k] = 0;
            end
            if (tot == 0) okb = 1;   // a partial raster (logging began mid-frame): nothing sampled
            rasters = rasters + 1;
            $display("[M8-RAST] t=%0t raster %0d code=%0d slot=%0d adv=%0d", $time, rasters, code,
                     u_dec.resample.resample_addrgen.output_frame_sav, adv_total);
            if (!okb || r_bad != 0) begin
                $display("FAIL [M8]: torn or corrupt raster %0d (bad px %0d) owed=%0d", rasters, r_bad, u_dec.spd_owed);
                $finish(1);
            end
            r_bad = 0;
            if (code != last_code) begin
                step = code - last_code;
                if (last_code >= 0) disp_frame = disp_frame + step;
                if (last_code >= 0 && step > max_step) max_step = step;
                last_code = code;
                lag = adv_total - disp_frame;
                if (lag > max_lag) max_lag = lag;
                $display("[M8-TB] t=%0t speed_q4=%0d adv=%0d shown=%0d (+%0d) lag=%0d pickups=%0d",
                         $time, spd_q4, adv_total, disp_frame, step, lag, mpeg_pickups);
            end
        end
        if (logging && (mpeg_pixel_en === 1'b1) && (mpeg_vp_al >= 12'd6) && (mpeg_vp_al <= 12'd25)) begin
            for (k = 0; k < 8; k = k + 1)
                if ((mpeg_hp_al >= 8 + 32*(7-k)) && (mpeg_hp_al <= 23 + 32*(7-k))) begin
                    if (is_yellow_px)    r_ones[k]  = r_ones[k] + 1;
                    else if (is_blue_px) r_zeros[k] = r_zeros[k] + 1;
                    else begin           if (r_bad == 0) bad_rgb = {mpeg_r, mpeg_g, mpeg_b, mpeg_vp_al[7:0]}; r_bad = r_bad + 1; end
                end
        end
    end

    // probes: the governor's B drops and the owed count
    integer n_hdr_b = 0, n_drop = 0, n_ack = 0;
    always @(posedge clk_dec) begin
        if (u_dec.vld.clk_en && (u_dec.vld.state == u_dec.vld.STATE_PICTURE_HEADER)) begin
            n_hdr_b = n_hdr_b + 1;
            $display("[M8-HDR] t=%0t type=%0d drop_now=%b gop_req=%b arm=%b owed=%0d dec=%0d adv=%0d active=%b",
                     $time, u_dec.vld.getbits[13:11], u_dec.vld.drop_now_comb, u_dec.spd_gop_req,
                     u_dec.vld.gop_skip_arm, u_dec.spd_owed, u_dec.spd_dec, adv_total, u_dec.spd_active);
        end
        if (u_dec.spd_drop_ack) begin n_ack = n_ack + 1; $display("[M8-PROBE] t=%0t drop ack", $time); end
        if (u_dec.motcomp.motcomp_addrgen.picbuf.clk_en &&
            (u_dec.motcomp.motcomp_addrgen.picbuf.state == 4'd1))   // STATE_UPDATE
            $display("[M8-SLOT] t=%0t UPDATE type=%0d cur->%0d fwd=%0d bwd=%0d aux=%0d paux=%0d out=%0d ov=%b disp=%0d",
                     $time, u_dec.motcomp.motcomp_addrgen.picbuf.vld_picture_coding_type,
                     u_dec.motcomp.motcomp_addrgen.picbuf.current_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.forward_reference_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.backward_reference_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.aux_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.prev_aux_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.output_frame,
                     u_dec.motcomp.motcomp_addrgen.picbuf.output_frame_valid,
                     u_dec.resample.resample_addrgen.output_frame_sav);
        if (u_dec.gov_pickup_tick)
            $display("[M8-SLOT] t=%0t PICKUP slot=%0d", $time, u_dec.resample.resample_addrgen.output_frame);
    end

    task run_speed(input [4:0] q4, input integer ticks);
        begin
            spd_q4 <= q4;
            $display("[M8-TB] --- speed q4=%0d for %0d disc ticks ---", q4, ticks);
            repeat (ticks * FRAME_CYC) @(posedge clk_dec);
            if (mpeg_err === 1'b1) begin
                $display("FAIL [M8]: decoder error at speed q4=%0d", q4);
                $finish(1);
            end
        end
    endtask

    integer i, s;
    initial begin
        for (i = 0; i < MAX_M2V_BYTES; i = i + 1) sd_img[i] = 8'h00;
        for (i = 0; i < 256; i = i + 1)           seq_hdr_bytes[i] = 8'h00;
        for (i = 0; i < DDR_WORDS; i = i + 1)     ddr_mem[i] = {8{8'd128}};
        for (k = 0; k < 8; k = k + 1) begin r_ones[k] = 0; r_zeros[k] = 0; end
        if (!$value$plusargs("M2V_SIZE=%d", m2v_size)) m2v_size = 16384;
        if (!$value$plusargs("HDR_SIZE=%d", seq_hdr_size)) seq_hdr_size = 64;
        $readmemh("sim/m8_test_m2v.hex", sd_img);
        $readmemh("sim/m8_seq_hdr.hex",  seq_hdr_bytes);
        $readmemh("sim/m8_seek_vecs.hex", seek_vecs);

        repeat (16) @(posedge clk_core);
        rst_core <= 1'b0;
        rst_n    <= 1'b1;
        wait (mpeg_sync_rst === 1'b1);
        repeat (10) @(posedge clk_dec);
        program_progressive_256x32();
        @(posedge clk_core); img_size <= m2v_size; img_mounted <= 1'b1;
        @(posedge clk_core); img_mounted <= 1'b0;
        hdr_len <= seq_hdr_size[8:0];
        for (i = 0; i < seq_hdr_size; i = i + 1) begin
            @(posedge clk_core); hdr_wr <= 1'b1; hdr_addr <= i[7:0]; hdr_wdata <= seq_hdr_bytes[i];
        end
        @(posedge clk_core); hdr_wr <= 1'b0;

        // Land on frame 0 and hold it (the task ends by releasing pause for a moment).
        execute_and_verify_seek(0, 0, 0, 0);
        dec_pause <= 1'b1;
        repeat (2000) @(posedge clk_dec);

        // PLAY: the disc starts moving; frame 0 is on screen and counts as shown.
        last_code = 0; disp_frame = 0; adv_total = 0; tp_cyc = 0; tp_acc = 0;
        logging = 1;
        dec_pause <= 1'b0;
        play_on   <= 1'b1;
        run_speed(5'd4,  3);    // 1x
        run_speed(5'd8,  6);    // 2x
        run_speed(5'd12, 5);    // 3x
        run_speed(5'd2,  4);    // 1/2x
        run_speed(5'd20, 8);    // 5x: long enough for the GOP skip
        run_speed(5'd4,  8);    // back to 1x: catches up
        play_on <= 1'b0;
        repeat (3 * FRAME_CYC) @(posedge clk_dec);

        $display("[M8-TB] end: adv=%0d shown=%0d max_lag=%0d max_step=%0d rasters=%0d xz=%0d",
                 adv_total, disp_frame, max_lag, max_step, rasters, xz_errors);
        if (xz_errors != 0)               begin $display("FAIL [M8]: X/Z on the output"); $finish(1); end
        if (adv_total - disp_frame > 2)   begin $display("FAIL [M8]: picture %0d frames behind the disc", adv_total - disp_frame); $finish(1); end
        if (disp_frame > adv_total)       begin $display("FAIL [M8]: picture ran ahead of the disc"); $finish(1); end
        if (max_step < 4)                 begin $display("FAIL [M8]: never skipped at 5x (max step %0d)", max_step); $finish(1); end
        $display("PASS: M8 variable-speed playback follows the disc at 1x, 2x, 3x, 1/2x and 5x");
        $fflush();
        $finish(0);
    end

endmodule
'''


def make_tb():
    src = open(os.path.join(ROOT, "sim", "m2_preroll_seek_tb.sv"), encoding="utf-8").read()
    src = src.replace("module m2_preroll_seek_tb;", "module m8_speed_tb;", 1)
    src = src.replace("localparam integer NUM_SEEKS = 6;", "localparam integer NUM_SEEKS = 1;", 1)
    src = src.replace("mpeg2video #(.CAD_SIM_SHIFT(6)) u_dec", "mpeg2video #(.CAD_SIM_SHIFT(4)) u_dec", 1)
    # 256xH active in a 320x(H+12) progressive raster
    src = src.replace("write_dec_reg(4'h3, {4'b0, 12'd32,  4'b0, 12'd43});",
                      f"write_dec_reg(4'h3, {{4'b0, 12'd{H},  4'b0, 12'd{H + 11}}});", 1)
    src = src.replace("write_dec_reg(4'h4, {4'b0, 12'd35,  4'b0, 12'd38});",
                      f"write_dec_reg(4'h4, {{4'b0, 12'd{H + 3},  4'b0, 12'd{H + 6}}});", 1)
    src = re.sub(r"\.spd_q4\s*\(5'd4\),", ".spd_q4                 (spd_q4),", src, count=1)
    src = re.sub(r"\.adv_cnt\s*\(8'd0\),", ".adv_cnt                (adv_cnt),", src, count=1)
    cut = src.index("    // ------------------------------------------------------------------------\n    // Main test sequence")
    src = src[:cut] + MAIN_SEQ
    # the transport regs must exist before the decoder instance uses them
    decl = "    reg  [4:0] spd_q4  = 5'd4;\n    reg  [7:0] adv_cnt = 8'd0;\n"
    src = src.replace(decl, "", 1)
    src = src.replace("    reg        dec_pause      = 1'b0;\n",
                      "    reg        dec_pause      = 1'b0;\n" + decl, 1)
    out = os.path.join(ROOT, "sim", "m8_speed_tb.sv")
    open(out, "w", encoding="utf-8", newline="\n").write(src)
    return out


def main():
    os.chdir(ROOT)
    m2v_len, hdr_len = make_stream()
    tb = make_tb()
    src = open(os.path.join(ROOT, "sim", "run_m2_sim.py"), encoding="utf-8").read()
    rtl = [f for f in re.findall(r'"(rtl/[^"]+)"', src) if f.endswith((".v", ".sv"))]
    vvp = os.path.join(ROOT, "sim", "m8_tb.vvp")
    subprocess.check_call([m2.IVERILOG, "-g2012", "-D__IVERILOG__", "-I", "rtl/mpeg2/mem_override",
                           "-I", "rtl/mpeg2", "-s", "m8_speed_tb", "-o", vvp] + rtl + [tb])
    proc = subprocess.Popen([m2.VVP, "-N", vvp, f"+M2V_SIZE={m2v_len}", f"+HDR_SIZE={hdr_len}"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out = []
    for line in proc.stdout:
        print(line, end="", flush=True)
        out.append(line)
    rc = proc.wait()
    if rc != 0 or "PASS: M8" not in "".join(out):
        sys.exit(1)


if __name__ == "__main__":
    main()

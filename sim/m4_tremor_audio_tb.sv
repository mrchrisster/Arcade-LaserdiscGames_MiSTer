`timescale 1ns/1ps

// =============================================================================
// m4_tremor_audio_tb.sv — End-to-End M4 Tremor Ogg Vorbis Audio & Seek TB
// =============================================================================
// Runs the REAL compiled RV32IMC + Tremor (libvorbisidec) + libogg firmware
// on Hazard3 @ 40 MHz inside rv32_subsys with DDR3 ram2 + 44.1 kHz PCM FIFO.
// Verifies:
//   1. ov_open_callbacks() parses SC1 .ogg headers & unpacks codebooks into ram2
//   2. Frame 0 seek + AUDIO_PCM_FIFO prime (>= 3072 samples) + real-time budget
//      (< 907 clk_rv cycles/sample @ 40 MHz for 44.1 kHz stereo)
//   3. Live 44.1 kHz stereo playback: true stereo separation (440 Hz L / 880 Hz R),
//      zero underruns, zero X/Z
//   4. Mid-file seek (Frame 10 -> ~18,393 samples): ov_pcm_seek + flush + re-prime
// =============================================================================

module m4_tremor_audio_tb;

    reg clk_core = 1'b0;
    reg clk_rv   = 1'b0;

    always #6.250 clk_core = ~clk_core; // 80 MHz
    always @(posedge clk_core) clk_rv <= ~clk_rv; // 40 MHz exact /2

    reg rst_n = 1'b0;
    wire rst_core = ~rst_n;

    // -------------------------------------------------------------------------
    // Behavioral hps_io VDNUM=3 SD Card Model (SC1 = m4_test_ogg.hex)
    // -------------------------------------------------------------------------
    localparam integer MAX_OGG_BYTES = 262144;
    reg [7:0] ogg_rom [0:MAX_OGG_BYTES-1];
    integer   ogg_len = 0;

    reg  [2:0] img_mounted = 3'b000;
    reg [63:0] img_size    = 64'd0;
    wire [31:0] sd_lba_0, sd_lba_1, sd_lba_2;
    wire  [5:0] sd_blk_cnt_0, sd_blk_cnt_1, sd_blk_cnt_2;
    wire  [2:0] sd_rd;
    reg   [2:0] sd_ack       = 3'b000;
    reg   [8:0] sd_buff_addr = 9'd0;
    reg   [7:0] sd_buff_dout = 8'd0;
    reg         sd_buff_wr   = 1'b0;

    reg  [1:0] sd_st       = 2'd0;
    reg  [1:0] sd_cur_slot = 2'd0;
    reg [31:0] sd_cur_lba  = 32'd0;
    reg  [5:0] sd_sec_rem  = 6'd0;
    reg  [9:0] sd_byte_idx = 10'd0;

    always @(posedge clk_core) begin
        sd_buff_wr <= 1'b0;
        if (rst_core) begin
            sd_st       <= 2'd0;
            sd_ack      <= 3'b000;
            sd_byte_idx <= 10'd0;
        end else begin
            case (sd_st)
                2'd0: begin
                    sd_ack <= 3'b000;
                    if (sd_rd[1]) begin
                        sd_cur_slot <= 2'd1;
                        sd_cur_lba  <= sd_lba_1;
                        sd_sec_rem  <= sd_blk_cnt_1;
                        sd_byte_idx <= 10'd0;
                        sd_ack      <= 3'b010;
                        sd_st       <= 2'd1;
                    end else if (sd_rd[0]) begin
                        sd_cur_slot <= 2'd0;
                        sd_cur_lba  <= sd_lba_0;
                        sd_sec_rem  <= sd_blk_cnt_0;
                        sd_byte_idx <= 10'd0;
                        sd_ack      <= 3'b001;
                        sd_st       <= 2'd1;
                    end
                end
                2'd1: begin
                    if (sd_byte_idx < 10'd512) begin
                        sd_buff_addr <= sd_byte_idx[8:0];
                        if (sd_cur_slot == 2'd1 && ((sd_cur_lba * 512) + sd_byte_idx) < ogg_len)
                            sd_buff_dout <= ogg_rom[(sd_cur_lba * 512) + sd_byte_idx];
                        else
                            sd_buff_dout <= 8'h00;
                        sd_buff_wr  <= 1'b1;
                        sd_byte_idx <= sd_byte_idx + 10'd1;
                    end else begin
                        if (sd_sec_rem != 6'd0) begin
                            sd_sec_rem  <= sd_sec_rem - 6'd1;
                            sd_cur_lba  <= sd_cur_lba + 32'd1;
                            sd_byte_idx <= 10'd0;
                        end else begin
                            sd_ack <= 3'b000;
                            sd_st  <= 2'd2;
                        end
                    end
                end
                2'd2: sd_st <= 2'd0;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Behavioral DDR3 ram2 (40 MHz, 4 MB window for Tremor heap + sector cache)
    // -------------------------------------------------------------------------
    reg [63:0] ram2_mem [0:524287];
    wire        ddr2_clk;
    wire [28:0] ddr2_addr;
    wire  [7:0] ddr2_burstcnt;
    wire        ddr2_rd, ddr2_we;
    wire [63:0] ddr2_din;
    wire  [7:0] ddr2_be;
    reg  [63:0] ddr2_dout       = 64'd0;
    reg         ddr2_dout_ready = 1'b0;
    reg   [7:0] rd2_rem         = 8'd0;
    reg  [28:0] rd2_addr        = 29'd0;
    // +DDR_RLAT=n: cycles from a read request to its first beat; +DDR_WBUSY=n: busy cycles
    // after each write. Both 0 by default (ideal memory). Real DDR3 under MPEG-2 load is far
    // slower than ideal, so use these to judge real-time decode margin.
    integer     ddr_rlat = 0, ddr_wbusy = 0;
    integer     rlat_cnt = 0, wb_cnt = 0;
    initial begin
        if (!$value$plusargs("DDR_RLAT=%d", ddr_rlat))  ddr_rlat  = 0;
        if (!$value$plusargs("DDR_WBUSY=%d", ddr_wbusy)) ddr_wbusy = 0;
    end
    wire        ddr2_busy       = (rd2_rem != 8'd0) || (rlat_cnt != 0) || (wb_cnt != 0);

    integer b2;
    always @(posedge ddr2_clk) begin
        ddr2_dout_ready <= 1'b0;
        if (rst_core) begin
            rd2_rem <= 8'd0;
        end else begin
            if (wb_cnt != 0) wb_cnt <= wb_cnt - 1;
            if (ddr2_we && !ddr2_busy) begin
                for (b2 = 0; b2 < 8; b2 = b2 + 1)
                    if (ddr2_be[b2]) ram2_mem[ddr2_addr[18:0]][b2*8 +: 8] <= ddr2_din[b2*8 +: 8];
                wb_cnt <= ddr_wbusy;
            end
            if (rlat_cnt > 1) begin
                rlat_cnt <= rlat_cnt - 1;
            end else if (rlat_cnt == 1) begin
                rlat_cnt        <= 0;
                ddr2_dout       <= ram2_mem[rd2_addr[18:0]];
                ddr2_dout_ready <= 1'b1;
                rd2_addr        <= rd2_addr + 29'd1;
                rd2_rem         <= rd2_rem - 8'd1;
            end else if (rd2_rem != 8'd0) begin
                ddr2_dout       <= ram2_mem[rd2_addr[18:0]];
                ddr2_dout_ready <= 1'b1;
                rd2_addr        <= rd2_addr + 29'd1;
                rd2_rem         <= rd2_rem - 8'd1;
            end else if (ddr2_rd && ddr_rlat > 0 && wb_cnt == 0) begin
                rlat_cnt <= ddr_rlat;
                rd2_rem  <= ddr2_burstcnt;
                rd2_addr <= ddr2_addr;
            end else if (ddr2_rd && wb_cnt == 0) begin
                ddr2_dout       <= ram2_mem[ddr2_addr[18:0]];
                ddr2_dout_ready <= 1'b1;
                if (ddr2_burstcnt > 8'd1) begin
                    rd2_rem  <= ddr2_burstcnt - 8'd1;
                    rd2_addr <= ddr2_addr + 29'd1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // DUT: rv32_subsys
    // -------------------------------------------------------------------------
    reg  [16:0] ld_curr_frame = 17'd0;
    reg  [16:0] ld_seek_target = 17'd0;
    reg         fb_seek_edge  = 1'b0;
    reg         fb_seek_hold  = 1'b1;
    reg         ld_playing    = 1'b0;
    wire        video_ready;
    wire        aud_primed;
    wire signed [15:0] pcm_l, pcm_r;
    wire [31:0] dbg_scratch;

    rv32_subsys #(
        .FW_HEX      ("rtl/rv32/fw_rom.hex"),
        .CORE_CLK_HZ (80_000_000)
    ) u_rv32 (
        .clk_core                 (clk_core),
        .clk_rv                   (clk_rv),
        .reset                    (rst_core),
        .clk_dec                  (clk_rv),
        .mpeg_rst_n               (rst_n),

        .DDRAM2_CLK               (ddr2_clk),
        .DDRAM2_ADDR              (ddr2_addr),
        .DDRAM2_BURSTCNT          (ddr2_burstcnt),
        .DDRAM2_RD                (ddr2_rd),
        .DDRAM2_WE                (ddr2_we),
        .DDRAM2_DIN               (ddr2_din),
        .DDRAM2_BE                (ddr2_be),
        .DDRAM2_DOUT              (ddr2_dout),
        .DDRAM2_DOUT_READY        (ddr2_dout_ready),
        .DDRAM2_BUSY              (ddr2_busy),

        .img_mounted              (img_mounted),
        .img_size                 (img_size),
        .sd_lba_0                 (sd_lba_0),
        .sd_lba_1                 (sd_lba_1),
        .sd_lba_2                 (sd_lba_2),
        .sd_blk_cnt_0             (sd_blk_cnt_0),
        .sd_blk_cnt_1             (sd_blk_cnt_1),
        .sd_blk_cnt_2             (sd_blk_cnt_2),
        .sd_rd                    (sd_rd),
        .sd_ack                   (sd_ack),
        .sd_buff_addr             (sd_buff_addr),
        .sd_buff_dout             (sd_buff_dout),
        .sd_buff_wr               (sd_buff_wr),

        .dma_sd_ack               (),
        .dma_sd_buff_wr           (),
        .dma_sd_lba               (32'd0),
        .dma_sd_blk_cnt           (6'd0),
        .dma_sd_rd                (1'b0),

        .hdr_wr                   (),
        .hdr_addr                 (),
        .hdr_wdata                (),
        .hdr_len                  (),
        .dma_start                (),
        .dma_stop                 (),
        .dma_lba                  (),
        .dma_byte_off             (),
        .dma_max_bytes            (),
        .dma_inject_hdr           (),
        .dma_append_seq_end       (),
        .cdc_flush                (),
        .fw_auto_linear           (),
        .dma_busy                 (1'b0),
        .dma_eof                  (1'b0),

        .mpeg_soft_flush_dec      (),
        .mpeg_vbuf_flush_dec      (),
        .mpeg_preroll_load_dec    (),
        .mpeg_preroll_cnt_dec     (),
        .mpeg_fw_pause_dec        (),
        .mpeg_disp_quiesce_dec    (),
        .mpeg_disp_keep_dec       (),
        .mpeg_disp_quiesced_dec   (1'b1),
        .mpeg_preroll_done_dec    (1'b1),
        .mpeg_preroll_active_dec  (1'b0),
        .mpeg_busy_dec            (1'b0),
        .mpeg_video_live_dec      (1'b1),
        .mpeg_dbg_preroll_cnt_dec (6'd0),

        .ld_curr_frame            (ld_curr_frame),
        .ld_seek_target           (ld_seek_target),
        .ld_leader_ovr            (17'd0),   // no MRA override: firmware defaults
        .fb_seek_edge             (fb_seek_edge),
        .ld_playing               (ld_playing),
        .pause_cpu                (1'b0),
        .fb_seek_hold             (fb_seek_hold),
        .game_mod                 (8'd0), .ld_squelch(3'b000), .ld_dbg_op(32'd0), .ld_dbg_host(32'd0),
        .ch_en                    (2'b11),

        .video_ready              (video_ready),
        .disc_2997                (),
        .disc_leader              (),
        .aud_primed               (aud_primed),
        .pcm_l                    (pcm_l),
        .pcm_r                    (pcm_r),
        .dbg_scratch              (dbg_scratch),
        .rv_ioctl_download        (),
        .rv_ioctl_index           (),
        .rv_ioctl_addr            (),
        .rv_ioctl_dout            (),
        .rv_ioctl_wr              (),
        .ext_ioctl_wait           (1'b0),
        .hps_dip_valid            (1'b0),
        .mra_prog                 (1'b0),
        .hps_ioctl_download       (1'b0),
        .rv_self_rst              ()
    );

    // -------------------------------------------------------------------------
    // Monitor Stereo PCM Output at 44.1 kHz
    // -------------------------------------------------------------------------
    always @(dbg_scratch) begin
        if (rst_n) begin
            $display("[M4-DBG] t=%0t dbg_scratch=%08h aud_lvl=%0d", $time, dbg_scratch, u_rv32.u_audio_fifo.level);
            $fflush;
        end
    end

    integer fi, wait_i, fail_cnt = 0;
    integer samp_cnt = 0;
    integer zc_l = 0, zc_r = 0;
    integer peak_l = 0, peak_r = 0;
    integer xz_err = 0;
    reg signed [15:0] prev_l = 0, prev_r = 0;
    integer abs_l, abs_r;
    real    cyc_per_sample;

    initial begin
        for (fi = 0; fi < MAX_OGG_BYTES; fi = fi + 1) ogg_rom[fi] = 8'h00;
        $readmemh("sim/m4_test_ogg.hex", ogg_rom);
        if (!$value$plusargs("OGG_LEN=%d", ogg_len)) ogg_len = 16384;

        rst_n = 1'b0;
        repeat (40) @(posedge clk_core);
        rst_n = 1'b1;

        // 1. Wait for RV32IMC boot
        wait_i = 0;
        while (dbg_scratch !== 32'h11110001 && wait_i < 20000) begin
            @(posedge clk_core);
            wait_i = wait_i + 1;
        end
        if (dbg_scratch !== 32'h11110001) begin
            $display("FAIL: RV32IMC did not boot! dbg_scratch=%08h", dbg_scratch);
            $finish;
        end
        $display("[M4-TB] RV32IMC booted cleanly in %0d clk_core cycles!", wait_i);
        $fflush;

        // 2. Mount SC1 (.ogg)
        @(posedge clk_core);
        img_size       <= ogg_len;
        img_mounted[1] <= 1'b1;
        @(posedge clk_core);
        img_mounted[1] <= 1'b0;

        // Wait for Tremor ov_open_callbacks() + one-time codebook init to complete
        wait_i = 0;
        while (dbg_scratch !== 32'h5B000001 && dbg_scratch !== 32'h5B0000EE && wait_i < 16000000) begin
            @(posedge clk_core);
            wait_i = wait_i + 1;
        end
        if (dbg_scratch !== 32'h5B000001) begin
            $display("FAIL: Tremor ov_open_callbacks failed or timed out! dbg_scratch=%08h after %0d cycles",
                     dbg_scratch, wait_i);
            $finish;
        end
        $display("[M4-TB] Tremor ov_open_callbacks() succeeded in %0d clk_rv cycles (%.2f ms)!",
                 wait_i / 2, (wait_i / 2.0) / 40000.0);
        $fflush;

        // 3. Seek to Frame 0 & measure prime time (3072 stereo samples)
        @(posedge clk_core);
        ld_seek_target <= 17'd0;   // ldp_transport: target is valid with search_cmd_o
        fb_seek_edge  <= 1'b1;
        fb_seek_hold  <= 1'b1;
        @(posedge clk_core);
        fb_seek_edge  <= 1'b0;
        ld_curr_frame <= 17'd0;   // ...and curr_frame lands one clock LATER (as in hardware)
        #1;

        wait_i = 0;
        while (video_ready !== 1'b1 && wait_i < 8000000) begin
            @(posedge clk_core);
            wait_i = wait_i + 1;
        end
        if (video_ready !== 1'b1 || aud_primed !== 1'b1) begin
            $display("FAIL: Frame 0 seek/prime failed! video_ready=%b aud_primed=%b level=%0d",
                     video_ready, aud_primed, u_rv32.u_audio_fifo.level);
            $finish;
        end
        cyc_per_sample = (wait_i / 2.0) / u_rv32.u_audio_fifo.level;
        $display("[M4-TB] Frame 0 seek+prime: %0d samples in %0d clk_rv cycles (%.1f clk_rv cyc/sample; budget=907.0 => %.1f%% CPU)!",
                 u_rv32.u_audio_fifo.level, wait_i / 2, cyc_per_sample, (cyc_per_sample / 907.0) * 100.0);
        $fflush;
        if (cyc_per_sample >= 907.0) begin
            $display("FAIL: Tremor decode exceeded 40 MHz real-time budget (%.1f >= 907.0 cyc/sample)!", cyc_per_sample);
            fail_cnt = fail_cnt + 1;
        end

        // 4. Release fb_seek_hold & stream 400 live 44.1 kHz stereo samples (~9.1 ms)
        @(posedge clk_core);
        fb_seek_hold <= 1'b0;
        ld_playing   <= 1'b1;

        samp_cnt = 0;
        while (samp_cnt < 400) begin
            @(posedge clk_core);
            if (u_rv32.u_audio_fifo.rd_valid_q) begin
                #1;
                if ((^pcm_l === 1'bx) || (^pcm_r === 1'bx)) begin
                    xz_err = xz_err + 1;
                end else begin
                    abs_l = (pcm_l < 0) ? -pcm_l : pcm_l;
                    abs_r = (pcm_r < 0) ? -pcm_r : pcm_r;
                    if (abs_l > peak_l) peak_l = abs_l;
                    if (abs_r > peak_r) peak_r = abs_r;
                    if (samp_cnt > 10) begin
                        if (prev_l <= 0 && pcm_l > 0) zc_l = zc_l + 1;
                        if (prev_r <= 0 && pcm_r > 0) zc_r = zc_r + 1;
                    end
                    prev_l = pcm_l;
                    prev_r = pcm_r;
                end
                samp_cnt = samp_cnt + 1;
            end
        end

        $display("[M4-TB] Live 44.1 kHz playback (400 samples): peak_l=%0d peak_r=%0d zc_l=%0d zc_r=%0d underrun=%b xz=%0d",
                 peak_l, peak_r, zc_l, zc_r, u_rv32.u_audio_fifo.underrun, xz_err);

        if (peak_l < 8000 || peak_r < 8000) begin
            $display("FAIL: Decoded PCM amplitude too low! peak_l=%0d peak_r=%0d", peak_l, peak_r);
            fail_cnt = fail_cnt + 1;
        end
        if (zc_l < 2 || zc_r < (zc_l + 2)) begin
            $display("FAIL: Stereo frequency separation check failed! zc_l=%0d (440 Hz) zc_r=%0d (880 Hz)", zc_l, zc_r);
            fail_cnt = fail_cnt + 1;
        end
        if (u_rv32.u_audio_fifo.underrun !== 1'b0 || xz_err != 0) begin
            $display("FAIL: Audio underrun=%b or X/Z=%0d!", u_rv32.u_audio_fifo.underrun, xz_err);
            fail_cnt = fail_cnt + 1;
        end

        // 5. Mid-file seek to Frame 10 (~0.417 s = sample 18,393)
        @(posedge clk_core);
        ld_seek_target <= 17'd10;   // ldp_transport: target is valid with search_cmd_o
        fb_seek_edge  <= 1'b1;
        fb_seek_hold  <= 1'b1;
        @(posedge clk_core);
        fb_seek_edge  <= 1'b0;
        ld_curr_frame <= 17'd10;   // ...and curr_frame lands one clock LATER (as in hardware)
        #1;

        wait_i = 0;
        while (video_ready !== 1'b1 && wait_i < 8000000) begin
            @(posedge clk_core);
            wait_i = wait_i + 1;
        end
        if (video_ready !== 1'b1 || aud_primed !== 1'b1) begin
            $display("FAIL: Mid-file Frame 10 seek/prime failed! video_ready=%b aud_primed=%b level=%0d",
                     video_ready, aud_primed, u_rv32.u_audio_fifo.level);
            fail_cnt = fail_cnt + 1;
        end else begin
            $display("[M4-TB] Mid-file Frame 10 ov_pcm_seek + prime succeeded in %0d clk_rv cycles (level=%0d, underrun=%b)!",
                     wait_i / 2, u_rv32.u_audio_fifo.level, u_rv32.u_audio_fifo.underrun);
        end

        if (fail_cnt == 0) begin
            $display("PASS: M4 Tremor Ogg Vorbis real-time stereo decode, 44.1 kHz PCM FIFO, and mid-file seek verified with 0 underruns and 0 X/Z!");
        end else begin
            $display("FAIL: M4 simulation had %0d failure(s).", fail_cnt);
        end
        $finish;
    end

endmodule

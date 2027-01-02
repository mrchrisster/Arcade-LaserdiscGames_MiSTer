`timescale 1ns/1ps

// =============================================================================
// m5_tar_framefile_tb.sv — End-to-End M5 POSIX .tar + Daphne .txt Framefile TB
// =============================================================================
// Mounts an uncompressed POSIX ustar .tar archive on SC0 containing:
//   - dl2.txt ("100 seg0.m2v\n200 seg1.m2v\n")
//   - seg0.m2v (16-frame open-GOP barcode stream)
//   - seg1.m2v (16-frame open-GOP barcode stream at second tar offset)
// Verifies RV32IMC detects ustar, parses dl2.txt, resolves multi-segment seeks
// across tar members (103 -> seg0 frame 3, 205 -> seg1 frame 5 open-GOP), and
// renders exact barcodes with 0 corruption and 0 X/Z.
// =============================================================================

module m5_tar_framefile_tb;

    reg clk_core = 1'b0;
    reg clk_rv   = 1'b0;
    reg clk_dec  = 1'b0;
    reg clk_mem  = 1'b0;
    reg dot_clk  = 1'b0;

    always #6.250  clk_core = ~clk_core;
    always @(posedge clk_core) clk_rv <= ~clk_rv;
    always #6.173  clk_dec  = ~clk_dec;
    always #5.556  clk_mem  = ~clk_mem;
    always #18.519 dot_clk  = ~dot_clk;

    reg rst_n = 1'b0;
    wire rst_core = ~rst_n;

    // -------------------------------------------------------------------------
    // Behavioral hps_io VDNUM=3 SD Card Model (SC0 = m5_test_tar.hex)
    // -------------------------------------------------------------------------
    localparam integer MAX_TAR_BYTES = 262144;
    reg [7:0] tar_rom [0:MAX_TAR_BYTES-1];
    integer   tar_len = 0;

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
                    if (sd_rd[0]) begin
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
                        if (((sd_cur_lba * 512) + sd_byte_idx) < tar_len)
                            sd_buff_dout <= tar_rom[(sd_cur_lba * 512) + sd_byte_idx];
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
    // Behavioral DDR3 ram1 (90 MHz, EXCLUSIVE to mem_shim_burst / mpeg2video)
    // -------------------------------------------------------------------------
    reg [63:0] ram1_mem [0:1048575];
    wire [28:0] ddr1_addr;
    wire  [7:0] ddr1_burstcnt;
    wire        ddr1_rd, ddr1_we;
    wire [63:0] ddr1_din;
    wire  [7:0] ddr1_be;
    reg  [63:0] ddr1_dout       = 64'd0;
    reg         ddr1_dout_ready = 1'b0;

    reg  [28:0] rq1_addr [0:3];
    reg   [7:0] rq1_cnt  [0:3];
    reg   [1:0] rq1_wr = 2'd0, rq1_rd = 2'd0;
    reg   [2:0] rq1_used = 3'd0;
    wire        ddr1_busy = (rq1_used == 3'd4);
    reg   [7:0] rd1_rem = 8'd0;
    reg  [28:0] rd1_addr = 29'd0;

    integer b1;
    reg rq1_push, rq1_pop;
    always @(posedge clk_mem) begin
        ddr1_dout_ready <= 1'b0;
        if (!rst_n) begin
            rd1_rem <= 8'd0; rq1_wr <= 2'd0; rq1_rd <= 2'd0; rq1_used <= 3'd0;
        end else begin
            if (ddr1_we && !ddr1_busy) begin
                for (b1 = 0; b1 < 8; b1 = b1 + 1)
                    if (ddr1_be[b1]) ram1_mem[ddr1_addr[19:0]][b1*8 +: 8] <= ddr1_din[b1*8 +: 8];
            end
            rq1_push = ddr1_rd && !ddr1_busy;
            rq1_pop  = 1'b0;
            if (rd1_rem != 8'd0) begin
                ddr1_dout       <= ram1_mem[rd1_addr[19:0]];
                ddr1_dout_ready <= 1'b1;
                rd1_addr        <= rd1_addr + 29'd1;
                rd1_rem         <= rd1_rem - 8'd1;
            end else if (rq1_used != 3'd0) begin
                rq1_pop          = 1'b1;
                ddr1_dout       <= ram1_mem[rq1_addr[rq1_rd][19:0]];
                ddr1_dout_ready <= 1'b1;
                if (rq1_cnt[rq1_rd] > 8'd1) begin
                    rd1_rem  <= rq1_cnt[rq1_rd] - 8'd1;
                    rd1_addr <= rq1_addr[rq1_rd] + 29'd1;
                end
                rq1_rd <= rq1_rd + 2'd1;
            end else if (rq1_push) begin
                rq1_push         = 1'b0;
                ddr1_dout       <= ram1_mem[ddr1_addr[19:0]];
                ddr1_dout_ready <= 1'b1;
                if (ddr1_burstcnt > 8'd1) begin
                    rd1_rem  <= ddr1_burstcnt - 8'd1;
                    rd1_addr <= ddr1_addr + 29'd1;
                end
            end
            if (rq1_push) begin
                rq1_addr[rq1_wr] <= ddr1_addr;
                rq1_cnt[rq1_wr]  <= ddr1_burstcnt;
                rq1_wr           <= rq1_wr + 2'd1;
            end
            rq1_used <= rq1_used + (rq1_push ? 3'd1 : 3'd0) - (rq1_pop ? 3'd1 : 3'd0);
        end
    end

    // -------------------------------------------------------------------------
    // Behavioral DDR3 ram2 (40 MHz, 4 MB window for RV32IMC + tar directory)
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
    wire        ddr2_busy       = (rd2_rem != 8'd0);

    integer b2;
    always @(posedge ddr2_clk) begin
        ddr2_dout_ready <= 1'b0;
        if (rst_core) begin
            rd2_rem <= 8'd0;
        end else begin
            if (ddr2_we && !ddr2_busy) begin
                for (b2 = 0; b2 < 8; b2 = b2 + 1)
                    if (ddr2_be[b2]) ram2_mem[ddr2_addr[18:0]][b2*8 +: 8] <= ddr2_din[b2*8 +: 8];
            end
            if (rd2_rem != 8'd0) begin
                ddr2_dout       <= ram2_mem[rd2_addr[18:0]];
                ddr2_dout_ready <= 1'b1;
                rd2_addr        <= rd2_addr + 29'd1;
                rd2_rem         <= rd2_rem - 8'd1;
            end else if (ddr2_rd) begin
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
    // DUT: rv32_subsys + m2v_es_streamer + vidfeed_cdc + mpeg2video + mem_shim_burst
    // -------------------------------------------------------------------------
    wire        dma_sd_ack, dma_sd_buff_wr, dma_sd_rd;
    wire [31:0] dma_sd_lba;
    wire  [5:0] dma_sd_blk_cnt;

    wire        hdr_wr;
    wire  [7:0] hdr_addr, hdr_wdata;
    wire  [8:0] hdr_len;
    wire        dma_start, dma_stop, dma_inject_hdr, dma_append_seq_end;
    wire [31:0] dma_lba, dma_max_bytes;
    wire  [8:0] dma_byte_off;
    wire        cdc_flush, fw_auto_linear;
    wire        dma_busy, dma_eof;

    wire        mpeg_soft_flush_dec, mpeg_vbuf_flush_dec, mpeg_preroll_load_dec, mpeg_fw_pause_dec;

    wire        mpeg_disp_quiesce_dec, mpeg_disp_keep_dec, mpeg_disp_quiesced_dec;
    wire  [5:0] mpeg_preroll_cnt_dec;
    wire        mpeg_preroll_done_dec, mpeg_preroll_active_dec, mpeg_busy_dec, mpeg_video_live_dec;
    wire  [5:0] mpeg_dbg_preroll_cnt_dec;

    reg  [16:0] ld_curr_frame = 17'd0;
    reg  [16:0] ld_seek_target = 17'd0;
    reg         fb_seek_edge  = 1'b0;
    reg         fb_seek_hold  = 1'b0;
    wire        video_ready;
    wire [31:0] dbg_scratch;

    rv32_subsys #(
        .FW_HEX      ("rtl/rv32/fw_rom.hex"),
        .CORE_CLK_HZ (80_000_000)
    ) u_rv32 (
        .clk_core                 (clk_core),
        .clk_rv                   (clk_rv),
        .reset                    (rst_core),
        .clk_dec                  (clk_dec),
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
        .dma_sd_ack               (dma_sd_ack),
        .dma_sd_buff_wr           (dma_sd_buff_wr),
        .dma_sd_lba               (dma_sd_lba),
        .dma_sd_blk_cnt           (dma_sd_blk_cnt),
        .dma_sd_rd                (dma_sd_rd),
        .hdr_wr                   (hdr_wr),
        .hdr_addr                 (hdr_addr),
        .hdr_wdata                (hdr_wdata),
        .hdr_len                  (hdr_len),
        .dma_start                (dma_start),
        .dma_stop                 (dma_stop),
        .dma_lba                  (dma_lba),
        .dma_byte_off             (dma_byte_off),
        .dma_max_bytes            (dma_max_bytes),
        .dma_inject_hdr           (dma_inject_hdr),
        .dma_append_seq_end       (dma_append_seq_end),
        .cdc_flush                (cdc_flush),
        .fw_auto_linear           (fw_auto_linear),
        .dma_busy                 (dma_busy),
        .dma_eof                  (dma_eof),
        .mpeg_soft_flush_dec      (mpeg_soft_flush_dec),
        .mpeg_vbuf_flush_dec      (mpeg_vbuf_flush_dec),
        .mpeg_preroll_load_dec    (mpeg_preroll_load_dec),
        .mpeg_preroll_cnt_dec     (mpeg_preroll_cnt_dec),
        .mpeg_fw_pause_dec        (mpeg_fw_pause_dec),
        .mpeg_disp_quiesce_dec    (mpeg_disp_quiesce_dec),
        .mpeg_disp_keep_dec       (mpeg_disp_keep_dec),
        .mpeg_disp_quiesced_dec   (mpeg_disp_quiesced_dec),
        .mpeg_preroll_done_dec    (mpeg_preroll_done_dec),
        .mpeg_preroll_active_dec  (mpeg_preroll_active_dec),
        .mpeg_busy_dec            (mpeg_busy_dec),
        .mpeg_video_live_dec      (mpeg_video_live_dec),
        .mpeg_dbg_preroll_cnt_dec (mpeg_dbg_preroll_cnt_dec),
        .ld_curr_frame            (ld_curr_frame),
        .ld_seek_target           (ld_seek_target),
        .ld_leader_ovr            (17'd0),   // no MRA override: firmware defaults
        .fb_seek_edge             (fb_seek_edge),
        .ld_playing               (1'b1),
        .pause_cpu                (1'b0),
        .fb_seek_hold             (fb_seek_hold),
        .game_mod                 (8'd4), .ld_squelch(3'b000), .ld_dbg_op(32'd0), .ld_dbg_host(32'd0), // Dragon's Lair II
        .ch_en                    (2'b11),
        .video_ready              (video_ready),
        .disc_2997                (),
        .disc_leader              (),
        .aud_primed               (),
        .pcm_l                    (),
        .pcm_r                    (),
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

    wire [7:0] es_wr_data;
    wire       es_wr_valid, es_wr_ready;

    m2v_es_streamer u_streamer (
        .clk                (clk_core),
        .reset              (rst_core),
        .auto_linear        (fw_auto_linear),
        .img_mounted        (img_mounted[0]),
        .img_size           (img_size),
        .sd_lba             (dma_sd_lba),
        .sd_blk_cnt         (dma_sd_blk_cnt),
        .sd_rd              (dma_sd_rd),
        .sd_ack             (dma_sd_ack),
        .sd_buff_addr       (sd_buff_addr),
        .sd_buff_dout       (sd_buff_dout),
        .sd_buff_wr         (dma_sd_buff_wr),
        .hdr_wr             (hdr_wr),
        .hdr_addr           (hdr_addr),
        .hdr_wdata          (hdr_wdata),
        .hdr_len            (hdr_len),
        .dma_start          (dma_start),
        .dma_stop           (dma_stop),
        .dma_lba            (dma_lba),
        .dma_byte_off       (dma_byte_off),
        .dma_max_bytes      (dma_max_bytes),
        .dma_inject_hdr     (dma_inject_hdr),
        .dma_append_seq_end (dma_append_seq_end),
        .es_data            (es_wr_data),
        .es_valid           (es_wr_valid),
        .es_ready           (es_wr_ready),
        .busy               (dma_busy),
        .eof_reached        (dma_eof),
        .bytes_sent         ()
    );

    wire [7:0] dec_stream_data;
    wire       dec_stream_valid;

    vidfeed_cdc u_cdc (
        .rst_n    (rst_n && !cdc_flush),
        .wr_clk   (clk_core),
        .wr_data  (es_wr_data),
        .wr_valid (es_wr_valid),
        .wr_ready (es_wr_ready),
        .rd_clk   (clk_dec),
        .rd_data  (dec_stream_data),
        .rd_valid (dec_stream_valid),
        .rd_ready (~mpeg_busy_dec)
    );

    reg hold_d1, hold_d2;
    always @(posedge clk_dec or negedge rst_n) begin
        if (!rst_n) begin hold_d1 <= 1'b0; hold_d2 <= 1'b0; end
        else begin hold_d1 <= fb_seek_hold; hold_d2 <= hold_d1; end
    end

    reg  [3:0] reg_addr   = 4'd0;
    reg        reg_wr_en  = 1'b0;
    reg [31:0] reg_dta_in = 32'd0;

    wire  [1:0] mpeg_mem_cmd;
    wire [21:0] mpeg_mem_addr;
    wire [63:0] mpeg_mem_dta;
    wire        mpeg_mem_en, mpeg_mem_valid;
    wire [63:0] shim_mem_dta;
    wire        shim_mem_en, shim_mem_almost_full;

    wire  [7:0] mpeg_r, mpeg_g, mpeg_b;
    wire        mpeg_pixel_en;
    wire [11:0] mpeg_h_pos_al, mpeg_v_pos_al;
    wire        mpeg_hb_al, mpeg_vb_al;

    mpeg2video u_mpeg2 (
        .mon_sel(3'd0), .clk                    (clk_dec),
        .mem_clk                (clk_mem),
        .dot_clk                (dot_clk),
        .dot_ce                 (1'b1),
        .rst                    (rst_n),
        .stream_data            (dec_stream_data),
        .stream_valid           (dec_stream_valid),
        .busy                   (mpeg_busy_dec),
        .reg_addr               (reg_addr),
        .reg_wr_en              (reg_wr_en),
        .reg_dta_in             (reg_dta_in),
        .reg_rd_en              (1'b0),
        .reg_dta_out            (),
        .pause                  (hold_d2 || mpeg_fw_pause_dec),
        .step_req               (1'b0),
        .freeze_wd              (1'b0),
        .vbuf_flush             (mpeg_vbuf_flush_dec),
        .soft_flush             (mpeg_soft_flush_dec),
        .disp_quiesce           (mpeg_disp_quiesce_dec),
        .disp_keep              (mpeg_disp_keep_dec),
        .disp_quiesced          (mpeg_disp_quiesced_dec),
        .preroll_load           (mpeg_preroll_load_dec),
        .spd_q4                 (5'd4),
        .adv_cnt                (8'd0),
        .preroll_cnt_in         (mpeg_preroll_cnt_dec),
        .preroll_active         (mpeg_preroll_active_dec),
        .preroll_done           (mpeg_preroll_done_dec),
        .dbg_preroll_cnt        (mpeg_dbg_preroll_cnt_dec),
        .disp_hfill_en          (1'b0),
        .disp_vscale_mode       (2'd0),
        .disp_shrink            (4'd0),
        .error                  (),
        .interrupt              (),
        .watchdog_rst           (),
        .sync_rst_out           (),
        .horizontal_size_out    (),
        .vertical_size_out      (),
        .aspect_ratio_out       (),
        .frame_rate_code_out    (),
        .video_live             (mpeg_video_live_dec),
        .dbg_vbuf_fill          (),
        .dbg_pickups            (),
        .r                      (mpeg_r),
        .g                      (mpeg_g),
        .b                      (mpeg_b),
        .y                      (),
        .u                      (),
        .v                      (),
        .pixel_en               (mpeg_pixel_en),
        .h_sync                 (),
        .v_sync                 (),
        .c_sync                 (),
        .h_pos                  (),
        .v_pos                  (),
        .h_pos_aligned          (mpeg_h_pos_al),
        .v_pos_aligned          (mpeg_v_pos_al),
        .h_blank_aligned        (mpeg_hb_al),
        .v_blank_aligned        (mpeg_vb_al),
        .mem_req_rd_cmd         (mpeg_mem_cmd),
        .mem_req_rd_addr        (mpeg_mem_addr),
        .mem_req_rd_dta         (mpeg_mem_dta),
        .mem_req_rd_en          (mpeg_mem_en),
        .mem_req_rd_valid       (mpeg_mem_valid),
        .mem_res_wr_dta         (shim_mem_dta),
        .mem_res_wr_en          (shim_mem_en),
        .mem_res_wr_almost_full (shim_mem_almost_full)
    );

    mem_shim_burst #(.ADDR_ERR(22'h0BFFFF), .NSETS(64)) u_shim (
        .clk                    (clk_mem),
        .rst_n                  (rst_n),
        .hard_rst_n             (rst_n),
        .cwf_en                 (1'b1),
        .dual_en                (1'b1),
        .mem_req_rd_cmd         (mpeg_mem_cmd),
        .mem_req_rd_addr        (mpeg_mem_addr),
        .mem_req_rd_dta         (mpeg_mem_dta),
        .mem_req_rd_en          (mpeg_mem_en),
        .mem_req_rd_valid       (mpeg_mem_valid),
        .mem_res_wr_dta         (shim_mem_dta),
        .mem_res_wr_en          (shim_mem_en),
        .mem_res_wr_almost_full (shim_mem_almost_full),
        .ddr3_addr              (ddr1_addr),
        .ddr3_burstcnt          (ddr1_burstcnt),
        .ddr3_read              (ddr1_rd),
        .ddr3_write             (ddr1_we),
        .ddr3_writedata         (ddr1_din),
        .ddr3_byteenable        (ddr1_be),
        .ddr3_readdata          (ddr1_dout),
        .ddr3_readdatavalid     (ddr1_dout_ready),
        .ddr3_waitrequest       (ddr1_busy),
        .debug_state            (),
        .debug_saved_cmd        (),
        .debug_sdram_busy       (),
        .debug_sdram_ack        (),
        .debug_rd_count         (),
        .debug_wr_count         (),
        .debug_rsp_count        (),
        .debug_read_pend_cycles (),
        .debug_cache_missrate   ()
    );

    // -------------------------------------------------------------------------
    // Pixel Barcode Capture & 4-State Scorer
    // -------------------------------------------------------------------------
    reg         cap_enable = 1'b0, cap_done = 1'b0, cap_started = 1'b0, prev_vb = 1'b1;
    integer     bar_y_cnt [0:3], bar_b_cnt [0:3], bar_bad [0:3];
    integer     xz_errors = 0;

    always @(posedge dot_clk) begin
        prev_vb <= mpeg_vb_al;
        if (!cap_enable) begin
            cap_started <= 1'b0; cap_done <= 1'b0;
        end else begin
            if (prev_vb && !mpeg_vb_al && !cap_started) begin
                cap_started  <= 1'b1;
                bar_y_cnt[0] <= 0; bar_b_cnt[0] <= 0; bar_bad[0] <= 0;
                bar_y_cnt[1] <= 0; bar_b_cnt[1] <= 0; bar_bad[1] <= 0;
                bar_y_cnt[2] <= 0; bar_b_cnt[2] <= 0; bar_bad[2] <= 0;
                bar_y_cnt[3] <= 0; bar_b_cnt[3] <= 0; bar_bad[3] <= 0;
            end else if (!prev_vb && mpeg_vb_al && cap_started) begin
                cap_done <= 1'b1;
            end
            if (cap_started && !cap_done && mpeg_pixel_en) begin
                if ((^mpeg_r === 1'bx) || (^mpeg_g === 1'bx) || (^mpeg_b === 1'bx))
                    xz_errors <= xz_errors + 1;
                else if (mpeg_v_pos_al >= 12'd8 && mpeg_v_pos_al < 12'd24) begin
                    if (mpeg_h_pos_al >= 12'd16 && mpeg_h_pos_al < 12'd48) begin
                        if (mpeg_r > 8'd160 && mpeg_g > 8'd160 && mpeg_b < 8'd90) bar_y_cnt[0] <= bar_y_cnt[0] + 1;
                        else if (mpeg_b > 8'd160 && mpeg_r < 8'd90 && mpeg_g < 8'd90) bar_b_cnt[0] <= bar_b_cnt[0] + 1;
                        else bar_bad[0] <= bar_bad[0] + 1;
                    end else if (mpeg_h_pos_al >= 12'd80 && mpeg_h_pos_al < 12'd112) begin
                        if (mpeg_r > 8'd160 && mpeg_g > 8'd160 && mpeg_b < 8'd90) bar_y_cnt[1] <= bar_y_cnt[1] + 1;
                        else if (mpeg_b > 8'd160 && mpeg_r < 8'd90 && mpeg_g < 8'd90) bar_b_cnt[1] <= bar_b_cnt[1] + 1;
                        else bar_bad[1] <= bar_bad[1] + 1;
                    end else if (mpeg_h_pos_al >= 12'd144 && mpeg_h_pos_al < 12'd176) begin
                        if (mpeg_r > 8'd160 && mpeg_g > 8'd160 && mpeg_b < 8'd90) bar_y_cnt[2] <= bar_y_cnt[2] + 1;
                        else if (mpeg_b > 8'd160 && mpeg_r < 8'd90 && mpeg_g < 8'd90) bar_b_cnt[2] <= bar_b_cnt[2] + 1;
                        else bar_bad[2] <= bar_bad[2] + 1;
                    end else if (mpeg_h_pos_al >= 12'd208 && mpeg_h_pos_al < 12'd240) begin
                        if (mpeg_r > 8'd160 && mpeg_g > 8'd160 && mpeg_b < 8'd90) bar_y_cnt[3] <= bar_y_cnt[3] + 1;
                        else if (mpeg_b > 8'd160 && mpeg_r < 8'd90 && mpeg_g < 8'd90) bar_b_cnt[3] <= bar_b_cnt[3] + 1;
                        else bar_bad[3] <= bar_bad[3] + 1;
                    end
                end
            end
        end
    end

    task write_mpeg_reg(input [3:0] addr, input [31:0] data);
        begin
            @(posedge clk_dec);
            reg_addr <= addr; reg_dta_in <= data; reg_wr_en <= 1'b1;
            @(posedge clk_dec);
            reg_wr_en <= 1'b0;
        end
    endtask

    integer fail_cnt = 0;

    task run_tar_seek(input integer id, input [16:0] disc_frame, input [3:0] exp_local, input [5:0] exp_skip);
        integer wait_cyc, bi, corrupt_px;
        reg [3:0] got_code;
        begin
            $display("[M5-TB] === TAR Seek #%0d: disc_frame=%0d (exp local=4'b%04b, skip=%0d) ===",
                     id, disc_frame, exp_local, exp_skip);
            $fflush;

            @(posedge clk_core);
            ld_seek_target <= disc_frame;   // ldp_transport: target is valid with search_cmd_o
            fb_seek_edge  <= 1'b1;
            fb_seek_hold  <= 1'b1;
            @(posedge clk_core);
            fb_seek_edge  <= 1'b0;
            ld_curr_frame <= disc_frame;   // ...and curr_frame lands one clock LATER (as in hardware)
            #1;

            wait_cyc = 0;
            while (video_ready !== 1'b1 && wait_cyc < 1000000) begin
                @(posedge clk_core);
                wait_cyc = wait_cyc + 1;
            end
            if (video_ready !== 1'b1) begin
                $display("FAIL: M5 TAR Seek #%0d TIMEOUT! dbg_scratch=%08h", id, dbg_scratch);
                fail_cnt = fail_cnt + 1;
                $finish;
            end
            repeat (20) @(posedge clk_core);
            $display("[M5-TB] Seek #%0d video_ready in %0d clk_core cycles! dbg_scratch=%08h",
                     id, wait_cyc, dbg_scratch);
            $fflush;

            // A seek no longer resets the display, and on this tiny raster its pixel FIFOs hold
            // most of a frame: the first frame out after video_ready is still the picture held
            // through the seek. Let that frame (two field captures) go by, as m3_rv32_seek_tb does.
            repeat (2) begin
                cap_enable <= 1'b1;
                wait_cyc = 0;
                while (!cap_done && wait_cyc < 200000) begin @(posedge dot_clk); wait_cyc = wait_cyc + 1; end
                cap_enable <= 1'b0;
                @(posedge dot_clk);
            end
            cap_enable <= 1'b1;
            wait_cyc = 0;
            while (!cap_done && wait_cyc < 200000) begin
                @(posedge dot_clk);
                wait_cyc = wait_cyc + 1;
            end
            cap_enable <= 1'b0;
            @(posedge dot_clk);

            corrupt_px = 0;
            for (bi = 0; bi < 4; bi = bi + 1) begin
                corrupt_px = corrupt_px + bar_bad[bi];
                if (bar_y_cnt[bi] > 400 && bar_b_cnt[bi] == 0)      got_code[3 - bi] = 1'b1;
                else if (bar_b_cnt[bi] > 400 && bar_y_cnt[bi] == 0) got_code[3 - bi] = 1'b0;
                else begin got_code[3 - bi] = 1'bx; corrupt_px = corrupt_px + 1000; end
            end
            $display("[M5-TB] Seek #%0d landed barcode=4'b%04b (exp 4'b%04b), corrupt_px=%0d",
                     id, got_code, exp_local, corrupt_px);
            $fflush;
            if (got_code !== exp_local || corrupt_px != 0) begin
                $display("FAIL: M5 TAR Seek #%0d barcode mismatch or corruption!", id);
                fail_cnt = fail_cnt + 1;
            end

            @(posedge clk_core);
            fb_seek_hold <= 1'b0;
            repeat (100) @(posedge clk_core);
        end
    endtask

    integer fi, wait_i;
    initial begin
        for (fi = 0; fi < MAX_TAR_BYTES; fi = fi + 1) tar_rom[fi] = 8'h00;
        $readmemh("sim/m5_test_tar.hex", tar_rom);
        if (!$value$plusargs("TAR_LEN=%d", tar_len)) tar_len = 8192;

        rst_n = 1'b0;
        repeat (40) @(posedge clk_core);
        rst_n = 1'b1;
        repeat (40) @(posedge clk_dec);

        write_mpeg_reg(4'h1, {4'b0, 12'd256, 4'b0, 12'd319});
        write_mpeg_reg(4'h2, {4'b0, 12'd264, 4'b0, 12'd288});
        write_mpeg_reg(4'h3, {4'b0, 12'd32,  4'b0, 12'd41});
        write_mpeg_reg(4'h4, {4'b0, 12'd34,  4'b0, 12'd37});
        write_mpeg_reg(4'h5, 32'h00000000);
        write_mpeg_reg(4'hb, {21'd0, 1'b1, 5'd0, 1'b1, 3'd0, 1'b0});

        wait_i = 0;
        while (dbg_scratch !== 32'h11110001 && wait_i < 20000) begin
            @(posedge clk_core); wait_i = wait_i + 1;
        end
        $display("[M5-TB] RV32IMC booted in %0d cycles!", wait_i);
        $fflush;

        @(posedge clk_core);
        img_size       <= tar_len;
        img_mounted[0] <= 1'b1;
        @(posedge clk_core);
        img_mounted[0] <= 1'b0;

        wait_i = 0;
        while ((dbg_scratch & 32'hFF000000) !== 32'h5C000000 && wait_i < 600000) begin
            @(posedge clk_core); wait_i = wait_i + 1;
        end
        if (dbg_scratch !== 32'h5C020010) begin
            $display("FAIL: POSIX .tar + dl2.txt mount failed! dbg_scratch=%08h (exp 5C020010)", dbg_scratch);
            $finish;
        end
        $display("[M5-TB] POSIX .tar + dl2.txt mounted cleanly (2 segments, 16 pics in seg0) in %0d cycles!", wait_i);
        $fflush;

        // Seek #0: disc_frame 103 -> seg0.m2v local frame 3 (P-frame, skip=3)
        run_tar_seek(0, 17'd103, 4'b0011, 6'd3);

        // Seek #1: disc_frame 205 -> switches to seg1.m2v, local frame 5 (open-GOP B-frame step-back, skip=5)
        run_tar_seek(1, 17'd205, 4'b0101, 6'd5);

        if (xz_errors != 0) begin
            $display("FAIL: Observed %0d X/Z pixel errors!", xz_errors);
            fail_cnt = fail_cnt + 1;
        end

        if (fail_cnt == 0) begin
            $display("PASS: M5 POSIX .tar + Daphne .txt multi-segment switching & open-GOP seek verified with 0 corruption and 0 X/Z!");
        end else begin
            $display("FAIL: M5 simulation had %0d failure(s).", fail_cnt);
        end
        $finish;
    end

endmodule

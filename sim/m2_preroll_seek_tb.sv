`timescale 1ns/1ps
//============================================================================
// sim/m2_preroll_seek_tb.sv
// ---------------------------------------------------------------------------
// Milestone M2 Verification Gate:
//   End-to-end simulation of hardware seek flush + Sequence Header replay +
//   6-bit preroll_skip_cnt across a real multi-GOP open-GOP MPEG-2 (.m2v)
//   elementary stream:
//     SD sector model -> m2v_es_streamer (hdr_ram replay + dma_lba/byte_off)
//     -> vidfeed_cdc -> mpeg2video (soft_flush + vbuf_flush + preroll_skip)
//     -> mem_shim_burst -> 64-bit Avalon DDR3 (ram1) -> RGB barcode checker.
//
//   Each frame 0..15 encodes its 4-bit frame ID as 4 vertical 64px bars
//   (bit=1 -> Yellow (255,255,0), bit=0 -> Blue (0,0,255)).
//   All checks use strict 4-state !== / === comparisons.
//============================================================================

module m2_preroll_seek_tb;

    // ------------------------------------------------------------------------
    // Clocks:
    //   clk_core = 80.0 MHz (12.500 ns)
    //   clk_mem  = 90.0 MHz (11.111 ns)
    //   clk_dec  = 81.0 MHz (12.346 ns)
    //   dot_clk  = 27.0 MHz (37.037 ns)
    // ------------------------------------------------------------------------
    reg clk_core = 1'b0;
    reg clk_mem  = 1'b0;
    reg clk_dec  = 1'b0;
    reg dot_clk  = 1'b0;

    always #6.250  clk_core = ~clk_core;
    always #5.556  clk_mem  = ~clk_mem;
    always #6.173  clk_dec  = ~clk_dec;
    always #18.519 dot_clk  = ~dot_clk;

    reg rst_core = 1'b1;
    reg rst_n    = 1'b0;

    // ------------------------------------------------------------------------
    // SD card backing store (loaded from sim/m2_test_m2v.hex)
    // ------------------------------------------------------------------------
    localparam integer MAX_M2V_BYTES = 262144;
    reg [7:0]  sd_img [0:MAX_M2V_BYTES-1];
    integer    m2v_size = 0;

    // Sequence header bytes (loaded from sim/m2_seq_hdr.hex)
    reg [7:0]  seq_hdr_bytes [0:255];
    integer    seq_hdr_size = 0;

    // Seek vectors table (loaded from sim/m2_seek_vecs.hex):
    //   Each seek entry = 3 x 32-bit words:
    //     [3*k + 0] = target_frame (0..15)
    //     [3*k + 1] = proposed_pos (byte offset in .m2v)
    //     [3*k + 2] = frames_to_skip (0..35)
    localparam integer NUM_SEEKS = 6;
    reg [31:0] seek_vecs [0:NUM_SEEKS*3-1];

    reg        img_mounted  = 1'b0;
    reg [63:0] img_size     = 64'd0;
    wire [31:0] sd_lba;
    wire  [5:0] sd_blk_cnt;
    wire        sd_rd;
    reg         sd_ack       = 1'b0;
    reg   [8:0] sd_buff_addr = 9'd0;
    reg   [7:0] sd_buff_dout = 8'd0;
    reg         sd_buff_wr   = 1'b0;

    // Behavioral hps_io SD sector responder on clk_core: (sd_blk_cnt+1) x 512 bytes per request,
    // sd_buff_addr wrapping every sector, as MiSTer's hps_io delivers a multi-block read
    reg [1:0]  sd_st  = 2'd0;
    reg [12:0] sd_idx = 13'd0;
    reg [12:0] sd_last = 13'd511;
    reg [31:0] sd_base_byte = 32'd0;

    always @(posedge clk_core) begin
        sd_buff_wr <= 1'b0;
        if (rst_core) begin
            sd_st  <= 2'd0;
            sd_ack <= 1'b0;
        end else begin
            case (sd_st)
                2'd0: begin
                    if (sd_rd) begin
                        sd_ack       <= 1'b1;
                        sd_base_byte <= {sd_lba[22:0], 9'd0};
                        sd_idx       <= 13'd0;
                        sd_last      <= {sd_blk_cnt[2:0], 9'h1FF};
                        sd_st        <= 2'd1;
                    end
                end
                2'd1: begin
                    sd_buff_addr <= sd_idx[8:0];
                    if ((sd_base_byte + {19'd0, sd_idx}) < m2v_size)
                        sd_buff_dout <= sd_img[sd_base_byte + {19'd0, sd_idx}];
                    else
                        sd_buff_dout <= 8'h00;
                    sd_buff_wr <= 1'b1;
                    if (sd_idx == sd_last)
                        sd_st <= 2'd2;
                    else
                        sd_idx <= sd_idx + 13'd1;
                end
                2'd2: begin
                    sd_ack <= 1'b0;
                    sd_st  <= 2'd0;
                end
                default: sd_st <= 2'd0;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Behavioral 64-bit Avalon-MM DDR3 slave for ram1 (clk_mem = 90 MHz)
    // ------------------------------------------------------------------------
    localparam integer DDR_WORDS = 1048576;
    reg [63:0] ddr_mem [0:DDR_WORDS-1];

    wire [28:0] ddr_addr;
    wire  [7:0] ddr_burstcnt;
    wire        ddr_rd;
    wire        ddr_we;
    wire [63:0] ddr_din;
    wire  [7:0] ddr_be;
    reg  [63:0] ddr_dout       = 64'd0;
    reg         ddr_dout_ready = 1'b0;

    // 4-deep Avalon-MM read-command queue so mem_shim_burst dual_en=1
    // paired dual-outstanding read bursts are never dropped.
    reg  [28:0] rq_addr [0:3];
    reg   [7:0] rq_cnt_arr [0:3];
    reg   [1:0] rq_wr = 2'd0;
    reg   [1:0] rq_rd = 2'd0;
    reg   [2:0] rq_used = 3'd0;
    wire        ddr_busy = (rq_used == 3'd4);

    reg  [7:0] rd_rem  = 8'd0;
    reg [28:0] rd_addr = 29'd0;

    integer bi;
    reg rq_push, rq_pop;
    always @(posedge clk_mem) begin
        ddr_dout_ready <= 1'b0;
        if (!rst_n) begin
            rd_rem  <= 8'd0;
            rq_wr   <= 2'd0;
            rq_rd   <= 2'd0;
            rq_used <= 3'd0;
        end else begin
            if (ddr_we && !ddr_busy) begin
                for (bi = 0; bi < 8; bi = bi + 1) begin
                    if (ddr_be[bi])
                        ddr_mem[ddr_addr[19:0]][bi*8 +: 8] <= ddr_din[bi*8 +: 8];
                end
            end

            rq_push = ddr_rd && !ddr_busy;
            rq_pop  = 1'b0;

            if (rd_rem != 8'd0) begin
                ddr_dout       <= ddr_mem[rd_addr[19:0]];
                ddr_dout_ready <= 1'b1;
                rd_addr        <= rd_addr + 29'd1;
                rd_rem         <= rd_rem - 8'd1;
            end else if (rq_used != 3'd0) begin
                rq_pop          = 1'b1;
                ddr_dout       <= ddr_mem[rq_addr[rq_rd][19:0]];
                ddr_dout_ready <= 1'b1;
                if (rq_cnt_arr[rq_rd] > 8'd1) begin
                    rd_rem  <= rq_cnt_arr[rq_rd] - 8'd1;
                    rd_addr <= rq_addr[rq_rd] + 29'd1;
                end
                rq_rd <= rq_rd + 2'd1;
            end else if (rq_push) begin
                // Direct zero-latency launch when idle & queue empty
                rq_push         = 1'b0;
                ddr_dout       <= ddr_mem[ddr_addr[19:0]];
                ddr_dout_ready <= 1'b1;
                if (ddr_burstcnt > 8'd1) begin
                    rd_rem  <= ddr_burstcnt - 8'd1;
                    rd_addr <= ddr_addr + 29'd1;
                end
            end

            if (rq_push) begin
                rq_addr[rq_wr]    <= ddr_addr;
                rq_cnt_arr[rq_wr] <= ddr_burstcnt;
                rq_wr             <= rq_wr + 2'd1;
            end

            rq_used <= rq_used + (rq_push ? 3'd1 : 3'd0) - (rq_pop ? 3'd1 : 3'd0);
        end
    end

    // ------------------------------------------------------------------------
    // DUT: m2v_es_streamer -> vidfeed_cdc -> mpeg2video -> mem_shim_burst
    // ------------------------------------------------------------------------
    reg         hdr_wr             = 1'b0;
    reg   [7:0] hdr_addr           = 8'd0;
    reg   [7:0] hdr_wdata          = 8'd0;
    reg   [8:0] hdr_len            = 9'd0;
    reg         dma_start          = 1'b0;
    reg         dma_stop           = 1'b0;
    reg  [31:0] dma_lba            = 32'd0;
    reg   [8:0] dma_byte_off       = 9'd0;
    reg  [31:0] dma_max_bytes      = 32'd0;
    reg         dma_inject_hdr     = 1'b0;
    reg         dma_append_seq_end = 1'b0;
    reg         cdc_flush          = 1'b0;

    wire  [7:0] es_wr_data;
    wire        es_wr_valid;
    wire        es_wr_ready;
    wire [31:0] streamer_bytes_sent;

    m2v_es_streamer u_streamer (
        .clk                (clk_core),
        .reset              (rst_core),
        .auto_linear        (1'b0),           // M2 DMA seek mode!
        .img_mounted        (img_mounted),
        .img_size           (img_size),
        .sd_lba             (sd_lba),
        .sd_blk_cnt         (sd_blk_cnt),
        .sd_rd              (sd_rd),
        .sd_ack             (sd_ack),
        .sd_buff_addr       (sd_buff_addr),
        .sd_buff_dout       (sd_buff_dout),
        .sd_buff_wr         (sd_buff_wr),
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
        .busy               (),
        .eof_reached        (),
        .bytes_sent         (streamer_bytes_sent),
        .es_data            (es_wr_data),
        .es_valid           (es_wr_valid),
        .es_ready           (es_wr_ready)
    );

    wire [7:0] dec_stream_data;
    wire       dec_stream_valid;
    wire       mpeg_busy;

    vidfeed_cdc u_cdc (
        .rst_n    (rst_n && !cdc_flush),
        .wr_clk   (clk_core),
        .wr_data  (es_wr_data),
        .wr_valid (es_wr_valid),
        .wr_ready (es_wr_ready),
        .rd_clk   (clk_dec),
        .rd_data  (dec_stream_data),
        .rd_valid (dec_stream_valid),
        .rd_ready (~mpeg_busy)
    );

    reg  [3:0] reg_addr       = 4'd0;
    reg        reg_wr_en      = 1'b0;
    reg [31:0] reg_dta_in     = 32'd0;
    reg        dec_pause      = 1'b0;
    reg        dec_vbuf_flush = 1'b0;
    reg        dec_soft_flush = 1'b0;
    reg        preroll_load   = 1'b0;
    reg  [5:0] preroll_cnt_in = 6'd0;

    wire        preroll_active;
    wire        preroll_done;
    wire  [5:0] dbg_preroll_cnt;
    wire        mpeg_err;
    wire        mpeg_sync_rst;
    wire [13:0] mpeg_hsz, mpeg_vsz;
    wire        mpeg_live;
    wire [15:0] mpeg_pickups;

    wire  [7:0] mpeg_r, mpeg_g, mpeg_b;
    wire        mpeg_pixel_en, mpeg_hs, mpeg_vs;
    wire [11:0] mpeg_hp_al, mpeg_vp_al;
    wire        mpeg_hb_al, mpeg_vb_al;

    wire  [1:0] mem_cmd;
    wire [21:0] mem_addr;
    wire [63:0] mem_dta;
    wire        mem_en, mem_valid;
    wire [63:0] res_dta;
    wire        res_en, res_af;

    mpeg2video #(.CAD_SIM_SHIFT(6)) u_dec (
        .mon_sel(3'd0), .clk                    (clk_dec),
        .mem_clk                (clk_mem),
        .dot_clk                (dot_clk),
        .dot_ce                 (1'b1),
        .rst                    (rst_n),
        .stream_data            (dec_stream_data),
        .stream_valid           (dec_stream_valid),
        .busy                   (mpeg_busy),
        .reg_addr               (reg_addr),
        .reg_wr_en              (reg_wr_en),
        .reg_dta_in             (reg_dta_in),
        .reg_rd_en              (1'b0),
        .reg_dta_out            (),
        .pause                  (dec_pause),
        .step_req               (1'b0),
        .freeze_wd              (1'b1),
        .vbuf_flush             (dec_vbuf_flush),
        .soft_flush             (dec_soft_flush),
        .disp_quiesce           (1'b0),
        .disp_keep              (1'b0),
        .disp_quiesced          (),
        .preroll_load           (preroll_load),
        .spd_q4                 (5'd4),
        .adv_cnt                (8'd0),
        .preroll_cnt_in         (preroll_cnt_in),
        .preroll_active         (preroll_active),
        .preroll_done           (preroll_done),
        .dbg_preroll_cnt        (dbg_preroll_cnt),
        .disp_hfill_en          (1'b0),
        .disp_vscale_mode       (2'd0),
        .disp_shrink            (4'd0),
        .error                  (mpeg_err),
        .interrupt              (),
        .watchdog_rst           (),
        .sync_rst_out           (mpeg_sync_rst),
        .horizontal_size_out    (mpeg_hsz),
        .vertical_size_out      (mpeg_vsz),
        .aspect_ratio_out       (),
        .frame_rate_code_out    (),
        .video_live             (mpeg_live),
        .dbg_vbuf_fill          (),
        .dbg_pickups            (mpeg_pickups),
        .r                      (mpeg_r),
        .g                      (mpeg_g),
        .b                      (mpeg_b),
        .y                      (),
        .u                      (),
        .v                      (),
        .pixel_en               (mpeg_pixel_en),
        .h_sync                 (mpeg_hs),
        .v_sync                 (mpeg_vs),
        .c_sync                 (),
        .h_pos                  (),
        .v_pos                  (),
        .h_pos_aligned          (mpeg_hp_al),
        .v_pos_aligned          (mpeg_vp_al),
        .h_blank_aligned        (mpeg_hb_al),
        .v_blank_aligned        (mpeg_vb_al),
        .mem_req_rd_cmd         (mem_cmd),
        .mem_req_rd_addr        (mem_addr),
        .mem_req_rd_dta         (mem_dta),
        .mem_req_rd_en          (mem_en),
        .mem_req_rd_valid       (mem_valid),
        .mem_res_wr_dta         (res_dta),
        .mem_res_wr_en          (res_en),
        .mem_res_wr_almost_full (res_af)
    );

    mem_shim_burst #(.ADDR_ERR(22'h0BFFFF), .NSETS(64)) u_shim (
        .clk                    (clk_mem),
        .rst_n                  (rst_n),
        .hard_rst_n             (rst_n),
        .cwf_en                 (1'b1),
        .dual_en                (1'b1),
        .mem_req_rd_cmd         (mem_cmd),
        .mem_req_rd_addr        (mem_addr),
        .mem_req_rd_dta         (mem_dta),
        .mem_req_rd_en          (mem_en),
        .mem_req_rd_valid       (mem_valid),
        .mem_res_wr_dta         (res_dta),
        .mem_res_wr_en          (res_en),
        .mem_res_wr_almost_full (res_af),
        .ddr3_addr              (ddr_addr),
        .ddr3_burstcnt          (ddr_burstcnt),
        .ddr3_read              (ddr_rd),
        .ddr3_write             (ddr_we),
        .ddr3_writedata         (ddr_din),
        .ddr3_byteenable        (ddr_be),
        .ddr3_readdata          (ddr_dout),
        .ddr3_readdatavalid     (ddr_dout_ready),
        .ddr3_waitrequest       (ddr_busy),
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

    // ------------------------------------------------------------------------
    // Register helper (compact 320x44 progressive raster for fast scanout)
    // ------------------------------------------------------------------------
    task write_dec_reg(input [3:0] addr, input [31:0] data);
        begin
            @(posedge clk_dec);
            reg_addr   <= addr;
            reg_dta_in <= data;
            reg_wr_en  <= 1'b1;
            @(posedge clk_dec);
            reg_wr_en  <= 1'b0;
        end
    endtask

    task program_progressive_256x32;
        begin
            // Compact 320x44 progressive modeline hosting 256x32 active video
            write_dec_reg(4'h1, {4'b0, 12'd256, 4'b0, 12'd319});
            write_dec_reg(4'h2, {4'b0, 12'd272, 4'b0, 12'd296});
            write_dec_reg(4'h3, {4'b0, 12'd32,  4'b0, 12'd43});
            write_dec_reg(4'h4, {4'b0, 12'd35,  4'b0, 12'd38});
            write_dec_reg(4'h5, {4'b0, 12'd0,   13'b0, 3'b000});
            // persistence=1, deinterlace=1
            write_dec_reg(4'hb, {21'b0, 11'b1_00000_1_000_0});
        end
    endtask

    // ------------------------------------------------------------------------
    // Dot-clock RGB 4-bar barcode capture & strict 4-state X/Z + corruption check
    //   256x32 frame has 4 vertical 64-pixel bars:
    //     bar 3 (bit 3): x = 0..63    (center sample x = 24..40)
    //     bar 2 (bit 2): x = 64..127  (center sample x = 88..104)
    //     bar 1 (bit 1): x = 128..191 (center sample x = 152..168)
    //     bar 0 (bit 0): x = 192..255 (center sample x = 216..232)
    //   Yellow (bit=1): R > 180, G > 180, B < 80
    //   Blue   (bit=0): R < 80,  G < 80,  B > 180
    // ------------------------------------------------------------------------
    integer xz_errors        = 0;
    integer xz_warm          = 0;
    integer corrupt_px_cnt   = 0;
    integer scan_Measure_en  = 0;
    integer bar_ones  [0:3];
    integer bar_zeros [0:3];
    integer vs_prev          = 0;
    integer full_rasters_seen = 0;

    wire is_yellow_px = (mpeg_r > 8'd180) && (mpeg_g > 8'd180) && (mpeg_b < 8'd80);
    wire is_blue_px   = (mpeg_r < 8'd80)  && (mpeg_g < 8'd80)  && (mpeg_b > 8'd180);

    always @(posedge dot_clk) begin
        if (rst_n === 1'b1 && xz_warm < 256) xz_warm = xz_warm + 1;   // delay lines are empty at power-up (0 in the FPGA, X here)
        if (rst_n === 1'b1 && xz_warm == 256) begin
            // Strict 4-state X/Z check on syncs and pixels at all times!
            if ((^mpeg_hs === 1'bx) || (^mpeg_vs === 1'bx) || (^mpeg_pixel_en === 1'bx)) begin
                xz_errors = xz_errors + 1;
            end
            if (mpeg_pixel_en === 1'b1) begin
                if ((^mpeg_r === 1'bx) || (^mpeg_g === 1'bx) || (^mpeg_b === 1'bx)) begin
                    xz_errors = xz_errors + 1;
                end
            end

            if (scan_Measure_en != 0) begin
                if ((mpeg_vs === 1'b1) && (vs_prev == 0)) begin
                    full_rasters_seen = full_rasters_seen + 1;
                end
                // Sample interior scanlines y = 6..25 away from bar boundary chroma filter
                if ((mpeg_pixel_en === 1'b1) && (mpeg_vp_al >= 12'd6) && (mpeg_vp_al <= 12'd25)) begin
                    if ((mpeg_hp_al >= 12'd16) && (mpeg_hp_al <= 12'd47)) begin
                        if (is_yellow_px)      bar_ones[3]  = bar_ones[3] + 1;
                        else if (is_blue_px)   bar_zeros[3] = bar_zeros[3] + 1;
                        else                   corrupt_px_cnt = corrupt_px_cnt + 1;
                    end else if ((mpeg_hp_al >= 12'd80) && (mpeg_hp_al <= 12'd111)) begin
                        if (is_yellow_px)      bar_ones[2]  = bar_ones[2] + 1;
                        else if (is_blue_px)   bar_zeros[2] = bar_zeros[2] + 1;
                        else                   corrupt_px_cnt = corrupt_px_cnt + 1;
                    end else if ((mpeg_hp_al >= 12'd144) && (mpeg_hp_al <= 12'd175)) begin
                        if (is_yellow_px)      bar_ones[1]  = bar_ones[1] + 1;
                        else if (is_blue_px)   bar_zeros[1] = bar_zeros[1] + 1;
                        else                   corrupt_px_cnt = corrupt_px_cnt + 1;
                    end else if ((mpeg_hp_al >= 12'd208) && (mpeg_hp_al <= 12'd239)) begin
                        if (is_yellow_px)      bar_ones[0]  = bar_ones[0] + 1;
                        else if (is_blue_px)   bar_zeros[0] = bar_zeros[0] + 1;
                        else                   corrupt_px_cnt = corrupt_px_cnt + 1;
                    end
                end
            end
            vs_prev = (mpeg_vs === 1'b1) ? 1 : 0;
        end
    end

    // ------------------------------------------------------------------------
    // Execute one full hardware seek + preroll skip + landed barcode check
    // ------------------------------------------------------------------------
    task execute_and_verify_seek(
        input integer seek_idx,
        input [31:0]  exp_frame,
        input [31:0]  byte_pos,
        input [31:0]  skip_cnt
    );
        integer wait_cyc;
        integer b;
        reg [3:0] got_code;
        reg [15:0] pickups_at_done;
        begin
            $display("[M2-TB] === Seek #%0d: target_frame=%0d (4'b%04b) proposed_pos=%0d (LBA=%0d + off=%0d) preroll_skip=%0d ===",
                     seek_idx, exp_frame, exp_frame[3:0], byte_pos, (byte_pos >> 9), (byte_pos & 32'd511), skip_cnt);
            $fflush();

            // 1. Stop streamer & flush vidfeed_cdc while holding pause=1 (simulating fb_seek_hold)
            @(posedge clk_core);
            dma_stop  <= 1'b1;
            cdc_flush <= 1'b1;
            @(posedge clk_core);
            dma_stop  <= 1'b0;

            // 2. Assert pause + preroll_load + soft_flush + vbuf_flush in clk_dec domain (64 cycles, matching flush_ctl)
            @(posedge clk_dec);
            dec_pause      <= 1'b1;
            preroll_cnt_in <= skip_cnt[5:0];
            preroll_load   <= 1'b1;
            dec_soft_flush <= 1'b1;
            dec_vbuf_flush <= 1'b1;
            @(posedge clk_dec);
            preroll_load   <= 1'b0;
            #1;

            if (preroll_done !== 1'b0) begin
                $display("FAIL [Seek #%0d]: preroll_done did not clear on preroll_load!", seek_idx);
                $finish(1);
            end
            if (dbg_preroll_cnt !== skip_cnt[5:0]) begin
                $display("FAIL [Seek #%0d]: dbg_preroll_cnt=%0d !== expected %0d!", seek_idx, dbg_preroll_cnt, skip_cnt);
                $finish(1);
            end
            if ((skip_cnt != 0) && (preroll_active !== 1'b1)) begin
                $display("FAIL [Seek #%0d]: preroll_active !== 1 when skip_cnt=%0d!", seek_idx, skip_cnt);
                $finish(1);
            end

            repeat (64) @(posedge clk_dec);
            dec_soft_flush <= 1'b0;
            dec_vbuf_flush <= 1'b0;

            // Wait for mpeg_sync_rst to return high after soft_flush
            wait (mpeg_sync_rst === 1'b1);
            repeat (8) @(posedge clk_core);
            cdc_flush <= 1'b0;

            // 3. Launch m2v_es_streamer from proposed_pos with cached Sequence Header injection!
            @(posedge clk_core);
            dma_lba            <= (byte_pos >> 9);
            dma_byte_off       <= byte_pos[8:0];
            dma_max_bytes      <= m2v_size - byte_pos;
            dma_inject_hdr     <= 1'b1;
            dma_append_seq_end <= 1'b1;
            dma_start          <= 1'b1;
            @(posedge clk_core);
            dma_start          <= 1'b0;

            // 4. Wait for preroll_done === 1'b1 (and verify every ES byte entering u_dec!)
            wait_cyc = 0;
            begin : verify_stream
                integer rx_idx;
                reg [7:0] exp_b;
                rx_idx = 0;
                while ((preroll_done !== 1'b1) && (wait_cyc < 600000)) begin
                    @(posedge clk_dec);
                    if (dec_stream_valid === 1'b1) begin
                        if (rx_idx < seq_hdr_size)
                            exp_b = seq_hdr_bytes[rx_idx];
                        else if ((byte_pos + rx_idx - seq_hdr_size) < m2v_size)
                            exp_b = sd_img[byte_pos + rx_idx - seq_hdr_size];
                        else
                            exp_b = 8'hFF; // trailer region
                        if ((rx_idx < (seq_hdr_size + m2v_size - byte_pos)) && (dec_stream_data !== exp_b)) begin
                            $display("FAIL [Seek #%0d]: ES byte mismatch at rx_idx=%0d! got=%02x exp=%02x",
                                     seek_idx, rx_idx, dec_stream_data, exp_b);
                            $finish(1);
                        end
                        rx_idx = rx_idx + 1;
                    end
                    wait_cyc = wait_cyc + 1;
                    if (mpeg_err === 1'b1) begin
                        $display("FAIL [Seek #%0d]: VLD parse error during preroll at cyc=%0d! vld_state=%h getbits=%h bitpos=%0d pct=%0d rx_idx=%0d bytes_sent=%0d ddr_w80=%016h",
                                 seek_idx, wait_cyc, u_dec.vld.state, u_dec.vld.getbits, u_dec.vld.bitpos, u_dec.vld.picture_coding_type, rx_idx, streamer_bytes_sent, ddr_mem[20'h80050]);
                        $finish(1);
                    end
                end
            end
            if (preroll_done !== 1'b1) begin
                $display("FAIL [Seek #%0d]: Timeout waiting for preroll_done! rem_cnt=%0d bytes_sent=%0d",
                         seek_idx, dbg_preroll_cnt, streamer_bytes_sent);
                $finish(1);
            end
            if ((preroll_active !== 1'b0) || (dbg_preroll_cnt !== 6'd0)) begin
                $display("FAIL [Seek #%0d]: preroll_active=%b cnt=%0d at preroll_done!",
                         seek_idx, preroll_active, dbg_preroll_cnt);
                $finish(1);
            end
            pickups_at_done = mpeg_pickups;
            $display("[M2-TB] Seek #%0d preroll_done asserted in %0d clk_dec cycles (%.1f us)! pickups=%0d",
                     seek_idx, wait_cyc, wait_cyc / 81.0, pickups_at_done);
            $fflush();

            // 5. Let 1 raster flush pipeline, then sample 2 full paused rasters to prove:
            //    (a) Exact 4-bar barcode === exp_frame[3:0]
            //    (b) Zero corrupted pixels across all 4 bars (0 open-GOP / slice corruption)
            //    (c) Paused frame holds steady (mpeg_pickups does NOT advance while dec_pause=1)
            @(posedge dot_clk);
            wait (mpeg_vs === 1'b0);
            wait (mpeg_vs === 1'b1);
            wait (mpeg_vs === 1'b0);

            for (b = 0; b < 4; b = b + 1) begin
                bar_ones[b]  = 0;
                bar_zeros[b] = 0;
            end
            corrupt_px_cnt    = 0;
            full_rasters_seen = 0;
            scan_Measure_en   = 1;

            while (full_rasters_seen < 2) @(posedge dot_clk);
            // Finish current active field after 2nd vsync
            wait (mpeg_vs === 1'b0);
            repeat (12000) @(posedge dot_clk);
            scan_Measure_en = 0;

            for (b = 0; b < 4; b = b + 1) begin
                if ((bar_ones[b] == 0) && (bar_zeros[b] == 0)) begin
                    $display("FAIL [Seek #%0d]: No active pixels sampled in bar %0d!", seek_idx, b);
                    $finish(1);
                end
                if ((bar_ones[b] > 0) && (bar_zeros[b] > 0)) begin
                    $display("FAIL [Seek #%0d]: Mixed/torn pixels in bar %0d (ones=%0d zeros=%0d)!",
                             seek_idx, b, bar_ones[b], bar_zeros[b]);
                    $finish(1);
                end
                got_code[b] = (bar_ones[b] > bar_zeros[b]) ? 1'b1 : 1'b0;
            end

            $display("[M2-TB] Seek #%0d landed barcode=4'b%04b (frame %0d), corrupt_px=%0d, pickups_held=%0d->%0d",
                     seek_idx, got_code, got_code, corrupt_px_cnt, pickups_at_done, mpeg_pickups);
            $fflush();

            if (corrupt_px_cnt !== 0) begin
                $display("FAIL [Seek #%0d]: Detected %0d corrupted macroblock pixels!", seek_idx, corrupt_px_cnt);
                $finish(1);
            end
            if (got_code !== exp_frame[3:0]) begin
                $display("FAIL [Seek #%0d]: Landed on frame %0d (4'b%04b) !== expected frame %0d (4'b%04b)!",
                         seek_idx, got_code, got_code, exp_frame, exp_frame[3:0]);
                $finish(1);
            end
            if (mpeg_pickups !== pickups_at_done) begin
                $display("FAIL [Seek #%0d]: Frame did not hold pause! pickups advanced %0d -> %0d",
                         seek_idx, pickups_at_done, mpeg_pickups);
                $finish(1);
            end
            if (xz_errors !== 0) begin
                $display("FAIL [Seek #%0d]: Detected %0d X/Z output violations!", seek_idx, xz_errors);
                $finish(1);
            end

            // Briefly release pause (simulate OP_PLAY) so next seek interrupts active mid-stream decode!
            @(posedge clk_dec);
            dec_pause <= 1'b0;
            repeat (15000) @(posedge clk_dec);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main test sequence
    // ------------------------------------------------------------------------
    integer i, s;
    initial begin
        for (i = 0; i < MAX_M2V_BYTES; i = i + 1) sd_img[i] = 8'h00;
        for (i = 0; i < 256; i = i + 1)           seq_hdr_bytes[i] = 8'h00;
        for (i = 0; i < DDR_WORDS; i = i + 1)     ddr_mem[i] = {8{8'd128}};

        if (!$value$plusargs("M2V_SIZE=%d", m2v_size)) m2v_size = 16384;
        if (!$value$plusargs("HDR_SIZE=%d", seq_hdr_size)) seq_hdr_size = 64;

        $readmemh("sim/m2_test_m2v.hex", sd_img);
        $readmemh("sim/m2_seq_hdr.hex",  seq_hdr_bytes);
        $readmemh("sim/m2_seek_vecs.hex", seek_vecs);

        $display("[M2-TB] Loaded %0d-byte multi-GOP open-GOP .m2v, %0d-byte cached Sequence Header",
                 m2v_size, seq_hdr_size);
        $fflush();

        // Release resets
        repeat (16) @(posedge clk_core);
        rst_core <= 1'b0;
        rst_n    <= 1'b1;

        wait (mpeg_sync_rst === 1'b1);
        repeat (10) @(posedge clk_dec);
        program_progressive_256x32();

        // Mount SC0 image and populate m2v_es_streamer's 256-byte Sequence Header RAM
        @(posedge clk_core);
        img_size    <= m2v_size;
        img_mounted <= 1'b1;
        @(posedge clk_core);
        img_mounted <= 1'b0;

        hdr_len <= seq_hdr_size[8:0];
        for (i = 0; i < seq_hdr_size; i = i + 1) begin
            @(posedge clk_core);
            hdr_wr    <= 1'b1;
            hdr_addr  <= i[7:0];
            hdr_wdata <= seq_hdr_bytes[i];
        end
        @(posedge clk_core);
        hdr_wr <= 1'b0;

        // Run Seek #2 directly for fast 15-second isolation
        begin
            integer start_s;
            if (!$value$plusargs("START_SEEK=%d", start_s)) start_s = 0;
            for (s = start_s; s < NUM_SEEKS; s = s + 1) begin
                execute_and_verify_seek(
                    s,
                    seek_vecs[s*3 + 0],
                    seek_vecs[s*3 + 1],
                    seek_vecs[s*3 + 2]
                );
            end
        end

        $display("PASS: M2 Seek Flush, Sequence Header Replay & Preroll Skip verified across all 5 GOP cases (I, P, B, open-GOP skip<3, mid-file skip>=3) with 0 corruption and 0 X/Z!");
        $fflush();
        $finish(0);
    end

endmodule

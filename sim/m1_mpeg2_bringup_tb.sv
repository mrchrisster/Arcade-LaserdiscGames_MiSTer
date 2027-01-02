`timescale 1ns / 1ps

//============================================================================
// sim/m1_mpeg2_bringup_tb.sv
// ---------------------------------------------------------------------------
// Milestone M1 Verification Testbench:
//   behavioral hps_io SD (SC0 .m2v) -> m2v_es_streamer (80 MHz) ->
//   vidfeed_cdc (80->81 MHz) -> stripped mpeg2video (81/90/27 MHz) ->
//   mem_shim_burst (90 MHz) -> behavioral 64-bit Avalon DDR3 (ram1) +
//   ovl_line_cdc + led_band (27 MHz).
//
// Strictly uses 4-state !== / === comparisons so X/Z never pass vacuously.
//============================================================================

module m1_mpeg2_bringup_tb;

    // Asynchronous clocks matching real PLL frequencies:
    //   clk_core = 80.000 MHz (12.500 ns)
    //   clk_dec  = 81.000 MHz (12.346 ns)
    //   clk_mem  = 90.000 MHz (11.111 ns)
    //   dot_clk  = 27.000 MHz (37.037 ns)
    reg clk_core = 1'b0;
    reg clk_dec  = 1'b0;
    reg clk_mem  = 1'b0;
    reg dot_clk  = 1'b0;

    always #6.250  clk_core = ~clk_core;
    always #6.173  clk_dec  = ~clk_dec;
    always #5.556  clk_mem  = ~clk_mem;
    always #18.518 dot_clk  = ~dot_clk;

    reg rst_core = 1'b1;
    reg rst_n    = 1'b0;

    // ------------------------------------------------------------------------
    // Behavioral SD Card Image (loaded via $readmemh from ffmpeg .m2v)
    // ------------------------------------------------------------------------
    parameter integer MAX_M2V_BYTES = 262144;
    reg [7:0]  sd_img [0:MAX_M2V_BYTES-1];
    integer    m2v_file_size = 0;

    reg        img_mounted = 1'b0;
    reg [63:0] img_size    = 64'd0;
    wire [31:0] sd_lba;
    wire  [5:0] sd_blk_cnt;
    wire        sd_rd;
    reg         sd_ack       = 1'b0;
    reg   [8:0] sd_buff_addr = 9'd0;
    reg   [7:0] sd_buff_dout = 8'd0;
    reg         sd_buff_wr   = 1'b0;

    reg  [1:0] sd_state = 2'd0;
    reg  [9:0] sd_byte_idx = 10'd0;
    reg [31:0] sd_base_byte = 32'd0;

    always @(posedge clk_core) begin
        sd_buff_wr <= 1'b0;
        if (rst_core) begin
            sd_state <= 2'd0;
            sd_ack   <= 1'b0;
        end else begin
            case (sd_state)
                2'd0: begin
                    if (sd_rd) begin
                        sd_ack       <= 1'b1;
                        sd_base_byte <= {sd_lba[22:0], 9'd0};
                        sd_byte_idx  <= 10'd0;
                        sd_state     <= 2'd1;
                    end
                end
                2'd1: begin
                    sd_buff_addr <= sd_byte_idx[8:0];
                    if ((sd_base_byte + {22'd0, sd_byte_idx}) < m2v_file_size)
                        sd_buff_dout <= sd_img[sd_base_byte + {22'd0, sd_byte_idx}];
                    else
                        sd_buff_dout <= 8'h00;
                    sd_buff_wr <= 1'b1;
                    if (sd_byte_idx == 10'd511)
                        sd_state <= 2'd2;
                    else
                        sd_byte_idx <= sd_byte_idx + 10'd1;
                end
                2'd2: begin
                    sd_ack   <= 1'b0;
                    sd_state <= 2'd0;
                end
                default: sd_state <= 2'd0;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Behavioral 64-bit Avalon-MM DDR3 (ram1 @ 90 MHz, 8 MB backed window)
    // ------------------------------------------------------------------------
    // mem_shim_burst emits ddr3_addr = {7'b0011000, word_addr[21:0]}; low 20 bits = 8 MB (1M x 64b)
    localparam integer DDR_WORDS = 1048576;
    reg [63:0] ddr_mem [0:DDR_WORDS-1];

    wire [28:0] ddr_addr;
    wire  [7:0] ddr_burstcnt;
    wire        ddr_read;
    wire        ddr_write;
    wire [63:0] ddr_writedata;
    wire  [7:0] ddr_byteenable;
    reg  [63:0] ddr_readdata      = 64'd0;
    reg         ddr_readdatavalid = 1'b0;
    wire        ddr_waitrequest   = 1'b0;

    // 2-slot burst read queue to support mem_shim_burst dual_en=1 (two overlapping bursts)
    reg [28:0] rd_q_addr [0:3];
    reg  [7:0] rd_q_cnt  [0:3];
    reg  [2:0] rd_q_lat  [0:3];
    reg  [1:0] rq_wr = 2'd0;
    reg  [1:0] rq_rd = 2'd0;
    reg  [2:0] rq_n  = 3'd0;

    integer init_i;
    initial begin
        for (init_i = 0; init_i < DDR_WORDS; init_i = init_i + 1)
            ddr_mem[init_i] = 64'h8080_8080_8080_8080;
    end

    wire accept_rd = ddr_read && !ddr_waitrequest;
    wire finish_rd = (rq_n != 3'd0) && (rd_q_lat[rq_rd] == 3'd0) && (rd_q_cnt[rq_rd] == 8'd1);

    always @(posedge clk_mem) begin
        ddr_readdatavalid <= 1'b0;
        if (!rst_n) begin
            rq_wr <= 2'd0;
            rq_rd <= 2'd0;
            rq_n  <= 3'd0;
        end else begin
            if (ddr_write && !ddr_waitrequest) begin
                ddr_mem[ddr_addr[19:0]] <= ddr_writedata;
            end
            if (accept_rd) begin
                rd_q_addr[rq_wr] <= ddr_addr;
                rd_q_cnt[rq_wr]  <= ddr_burstcnt;
                rd_q_lat[rq_wr]  <= 3'd3; // realistic f2sdram initial latency
                rq_wr            <= rq_wr + 2'd1;
            end
            if (rq_n != 3'd0) begin
                if (rd_q_lat[rq_rd] != 3'd0) begin
                    rd_q_lat[rq_rd] <= rd_q_lat[rq_rd] - 3'd1;
                end else begin
                    ddr_readdata      <= ddr_mem[rd_q_addr[rq_rd][19:0]];
                    ddr_readdatavalid <= 1'b1;
                    rd_q_addr[rq_rd]  <= rd_q_addr[rq_rd] + 29'd1;
                    if (rd_q_cnt[rq_rd] == 8'd1)
                        rq_rd <= rq_rd + 2'd1;
                    else
                        rd_q_cnt[rq_rd] <= rd_q_cnt[rq_rd] - 8'd1;
                end
            end
            case ({accept_rd, finish_rd})
                2'b10: rq_n <= rq_n + 3'd1;
                2'b01: rq_n <= rq_n - 3'd1;
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // DUT Pipeline: m2v_es_streamer -> vidfeed_cdc -> mpeg2video -> mem_shim_burst
    // ------------------------------------------------------------------------
    wire [7:0] es_wr_data;
    wire       es_wr_valid;
    wire       es_wr_ready;

    m2v_es_streamer u_strm (
        .clk                (clk_core),
        .reset              (rst_core),
        .auto_linear        (1'b1),
        .img_mounted        (img_mounted),
        .img_size           (img_size),
        .sd_lba             (sd_lba),
        .sd_blk_cnt         (sd_blk_cnt),
        .sd_rd              (sd_rd),
        .sd_ack             (sd_ack),
        .sd_buff_addr       (sd_buff_addr),
        .sd_buff_dout       (sd_buff_dout),
        .sd_buff_wr         (sd_buff_wr),
        .hdr_wr             (1'b0),
        .hdr_addr           (8'd0),
        .hdr_wdata          (8'd0),
        .hdr_len            (9'd0),
        .dma_start          (1'b0),
        .dma_stop           (1'b0),
        .dma_lba            (32'd0),
        .dma_byte_off       (9'd0),
        .dma_max_bytes      (32'd0),
        .dma_inject_hdr     (1'b0),
        .dma_append_seq_end (1'b0),
        .busy               (),
        .eof_reached        (),
        .bytes_sent         (),
        .es_data            (es_wr_data),
        .es_valid           (es_wr_valid),
        .es_ready           (es_wr_ready)
    );

    wire [7:0] dec_stream_data;
    wire       dec_stream_valid;
    wire       mpeg_busy;

    vidfeed_cdc u_cdc (
        .rst_n    (rst_n),
        .wr_clk   (clk_core),
        .wr_data  (es_wr_data),
        .wr_valid (es_wr_valid),
        .wr_ready (es_wr_ready),
        .rd_clk   (clk_dec),
        .rd_data  (dec_stream_data),
        .rd_valid (dec_stream_valid),
        .rd_ready (~mpeg_busy)
    );

    // Modeline write interface controlled by TB to test BOTH Progressive & 15 kHz Interlaced CRT
    reg  [3:0] reg_addr   = 4'd0;
    reg        reg_wr_en  = 1'b0;
    reg [31:0] reg_dta_in = 32'd0;
    reg        hfill_en   = 1'b0;
    reg        il_mode    = 1'b0;

    wire        mpeg_err;
    wire        mpeg_sync_rst;
    wire [13:0] mpeg_hsz, mpeg_vsz;
    wire  [3:0] mpeg_frc;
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
        .pause                  (1'b0),
        .step_req               (1'b0),
        .freeze_wd              (1'b0),
        .vbuf_flush             (1'b0),
        .soft_flush             (1'b0),
        .disp_quiesce           (1'b0),
        .disp_keep              (1'b0),
        .disp_quiesced          (),
        .preroll_load           (1'b0),
        .spd_q4                 (5'd4),
        .adv_cnt                (8'd0),
        .preroll_cnt_in         (6'd0),
        .preroll_active         (),
        .preroll_done           (),
        .dbg_preroll_cnt        (),
        .disp_hfill_en          (hfill_en),
        .disp_vscale_mode       (2'd0),
        .disp_shrink            (4'd0),
        .error                  (mpeg_err),
        .interrupt              (),
        .watchdog_rst           (),
        .sync_rst_out           (mpeg_sync_rst),
        .horizontal_size_out    (mpeg_hsz),
        .vertical_size_out      (mpeg_vsz),
        .aspect_ratio_out       (),
        .frame_rate_code_out    (mpeg_frc),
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
        .ddr3_read              (ddr_read),
        .ddr3_write             (ddr_write),
        .ddr3_writedata         (ddr_writedata),
        .ddr3_byteenable        (ddr_byteenable),
        .ddr3_readdata          (ddr_readdata),
        .ddr3_readdatavalid     (ddr_readdatavalid),
        .ddr3_waitrequest       (ddr_waitrequest),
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

    // Overlay CDC + Dragon's Lair 7-segment LED band
    wire [15:0] dot_x_512, dot_y_vid;
    wire [23:0] dot_ovl_rgb;
    wire        dot_ovl_opaque;

    ovl_line_cdc u_ovl (
        .clk_core        (clk_core),
        .rst_core        (rst_core),
        .core_hraw       (),
        .core_sx         (),
        .core_sy         (),
        .core_sy_nx      (),
        .core_vrel       (),
        .core_crt_240p   (),
        .core_ce_pix     (),
        .core_vblank     (),
        .core_ovl_rgb    (24'd0),
        .core_ovl_opaque (1'b0),
        .dot_clk         (dot_clk),
        .dot_rst_n       (rst_n),
        .dot_h_pos       (mpeg_hp_al),
        .dot_v_pos       (mpeg_vp_al),
        .dot_h_blank     (mpeg_hb_al),
        .dot_v_blank     (mpeg_vb_al),
        .dot_pixrep      (il_mode),
        .dot_interlaced  (il_mode),
        .dot_p240        (1'b0),
        .dot_act_w       (hfill_en ? 12'd720 : 12'd512),
        .dot_act_h       (12'd32),
        .dot_flip        (1'b0),
        .dot_shrink      (4'd0),
        .dot_in_pic      (),
        .dot_x_512       (dot_x_512),
        .dot_y_vid       (dot_y_vid),
        .dot_ovl_rgb     (dot_ovl_rgb),
        .dot_ovl_opaque  (dot_ovl_opaque)
    );

    wire led_lit;
    led_band #(.X_START(16'd58), .SCALE_LOG2(2'd1), .X_START_SKILL(16'd22)) u_led (
        .hc         (dot_x_512),
        .vc         (dot_y_vid),
        .crt_240p   (1'b0),
        .led_digits (64'h0205_0000_0035_8888), // non-blank digits: P1 8888, lives 5/3, credits 20
        .skill_en   (1'b0),
        .skill      (2'd0),
        .tq_mode    (1'b0),
        .seg_lit    (led_lit)
    );

    wire [7:0] comp_r = ~mpeg_pixel_en ? 8'h00 : led_lit ? 8'hFF : mpeg_r;
    wire [7:0] comp_g = ~mpeg_pixel_en ? 8'h00 : led_lit ? 8'h00 : mpeg_g;
    wire [7:0] comp_b = ~mpeg_pixel_en ? 8'h00 : led_lit ? 8'h00 : mpeg_b;

    task write_reg(input [3:0] addr, input [31:0] data);
        begin
            @(posedge clk_dec);
            reg_addr   <= addr;
            reg_dta_in <= data;
            reg_wr_en  <= 1'b1;
            @(posedge clk_dec);
            reg_wr_en  <= 1'b0;
        end
    endtask

    // Program fast 64-line progressive or interlaced modeline so multiple frames scan quickly
    task program_modeline(input is_interlaced);
        begin
            // Wait until mpeg_sync_rst has been high for 8 cycles
            repeat (12) @(posedge clk_dec);
            if (is_interlaced) begin
                write_reg(4'h1, {4'b0, 12'd720, 4'b0, 12'd857});              // HOR: 720 / 858 (doubled to 1440/1716 by pixrep)
                write_reg(4'h2, {4'b0, 12'd735, 4'b0, 12'd797});              // HOR_SYNC
                write_reg(4'h3, {4'b0, 12'd32,  4'b0, 12'd24});               // VER: 32 active (16/field), 25 lines/field
                write_reg(4'h4, {4'b0, 12'd18,  4'b0, 12'd20});               // VER_SYNC
                write_reg(4'h5, {4'b0, 12'd429, 13'b0, 3'b011});              // VID_MODE: pixrep=1, il=1, halfline=429
                write_reg(4'hb, {21'b0, 1'b0, 5'd0, 1'b1, 3'd0, 1'b0});       // TRICK: deinterlace=0, persistence=1
            end else begin
                write_reg(4'h1, {4'b0, 12'd512, 4'b0, 12'd575});              // HOR: 512 / 576 fast line
                write_reg(4'h2, {4'b0, 12'd524, 4'b0, 12'd556});              // HOR_SYNC
                write_reg(4'h3, {4'b0, 12'd32,  4'b0, 12'd39});               // VER: 32 active, 40 lines/frame
                write_reg(4'h4, {4'b0, 12'd34,  4'b0, 12'd36});               // VER_SYNC
                write_reg(4'h5, {4'b0, 12'd0,   13'b0, 3'b000});              // VID_MODE: progressive
                write_reg(4'hb, {21'b0, 1'b1, 5'd0, 1'b1, 3'd0, 1'b0});       // TRICK: deinterlace=1, persistence=1
            end
        end
    endtask

    // Per-frame pixel sampling & strict 4-state X/Z verification
    integer active_dots_this_line = 0;
    integer max_active_dots_line  = 0;
    integer led_red_pixels        = 0;
    integer seen_blue   = 0;
    integer seen_green  = 0;
    integer seen_yellow = 0;
    integer seen_cyan   = 0;
    integer seen_even_field = 0;
    integer seen_odd_field  = 0;
    integer xz_errors   = 0;

    always @(posedge dot_clk) begin
        if (mpeg_live === 1'b1) begin
            // Strict 4-state check: NO X/Z permitted on any output wire
            if ((^comp_r === 1'bx) || (^comp_g === 1'bx) || (^comp_b === 1'bx) ||
                (mpeg_pixel_en === 1'bx) || (mpeg_hs === 1'bx) || (mpeg_vs === 1'bx)) begin
                xz_errors = xz_errors + 1;
                if (xz_errors <= 5)
                    $display("ERROR: X/Z on video outputs at t=%0t", $time);
            end

            if (mpeg_pixel_en === 1'b1) begin
                active_dots_this_line = active_dots_this_line + 1;
                if (led_lit === 1'b1) begin
                    if ((comp_r === 8'hFF) && (comp_g === 8'h00) && (comp_b === 8'h00))
                        led_red_pixels = led_red_pixels + 1;
                end

                // Sample row y=22..28 (below LED band rows 2..15) and x in middle
                if ((mpeg_vp_al >= 12'd22) && (mpeg_vp_al <= 12'd28) && (dot_x_512 == 16'd256)) begin
                    if ((mpeg_r < 8'd50)  && (mpeg_g < 8'd50)  && (mpeg_b > 8'd180)) seen_blue   = seen_blue + 1;
                    if ((mpeg_r < 8'd50)  && (mpeg_g > 8'd180) && (mpeg_b < 8'd50))  seen_green  = seen_green + 1;
                    if ((mpeg_r > 8'd180) && (mpeg_g > 8'd180) && (mpeg_b < 8'd60))  seen_yellow = seen_yellow + 1;
                    if ((mpeg_r < 8'd60)  && (mpeg_g > 8'd180) && (mpeg_b > 8'd180)) seen_cyan   = seen_cyan + 1;
                end

                if (il_mode === 1'b1) begin
                    if (mpeg_vp_al[0] === 1'b0) seen_even_field = seen_even_field + 1;
                    if (mpeg_vp_al[0] === 1'b1) seen_odd_field  = seen_odd_field + 1;
                end
            end else begin
                if (active_dots_this_line > max_active_dots_line)
                    max_active_dots_line = active_dots_this_line;
                active_dots_this_line = 0;
            end
        end
    end

    integer fd, rc;
    initial begin
        // Load hex bytes + byte count written by run_m1_sim.py
        if (!$value$plusargs("M2V_SIZE=%d", m2v_file_size)) begin
            $display("FATAL: +M2V_SIZE=<bytes> required");
            $finish;
        end
        $readmemh("sim/m1_test_m2v.hex", sd_img);
        $display("[M1-TB] Loaded %0d-byte .m2v test stream", m2v_file_size);
        $fflush();

        // Release resets
        repeat (16) @(posedge clk_core);
        rst_core <= 1'b0;
        rst_n    <= 1'b1;

        wait (mpeg_sync_rst === 1'b1);
        $display("[M1-TB] mpeg_sync_rst released at t=%0t", $time);
        $fflush();
        program_modeline(1'b0); // Phase A: Progressive 512-wide DE window

        // Mount SC0 .m2v image
        @(posedge clk_core);
        img_size    <= m2v_file_size;
        img_mounted <= 1'b1;
        @(posedge clk_core);
        img_mounted <= 1'b0;

        $display("[M1-TB] Waiting for mpeg_live...");
        $fflush();
        wait (mpeg_live === 1'b1);
        $display("[M1-TB] mpeg_live asserted at t=%0t! hsz=%0d vsz=%0d frc=%0d",
                 $time, mpeg_hsz, mpeg_vsz, mpeg_frc);
        $fflush();

        if ((mpeg_hsz !== 14'd512) || (mpeg_vsz !== 14'd32)) begin
            $display("FAIL: Expected 512x32 sequence header, got %0dx%0d", mpeg_hsz, mpeg_vsz);
            $finish;
        end

        // Wait until all 4 I/B/P content frames (plus loop start) have been picked up and scanned
        wait (mpeg_pickups >= 16'd5);
        repeat (40 * 576) @(posedge dot_clk); // let frame 4 finish scanning

        $display("[M1-TB] Phase A (Progressive 512w) complete: pickups=%0d max_dots=%0d led_red=%0d B=%0d G=%0d Y=%0d C=%0d err=%b",
                 mpeg_pickups, max_active_dots_line, led_red_pixels,
                 seen_blue, seen_green, seen_yellow, seen_cyan, mpeg_err);

        if (max_active_dots_line !== 512) begin
            $display("FAIL: Expected 512 active dots/line in progressive mode, got %0d", max_active_dots_line);
            $finish;
        end
        if ((seen_blue == 0) || (seen_green == 0) || (seen_yellow == 0) || (seen_cyan == 0)) begin
            $display("FAIL: Missing decoded I/B/P frame color(s)! B=%0d G=%0d Y=%0d C=%0d",
                     seen_blue, seen_green, seen_yellow, seen_cyan);
            $finish;
        end
        if (led_red_pixels < 100) begin
            $display("FAIL: led_band overlay did not light expected red 7-seg pixels (%0d)", led_red_pixels);
            $finish;
        end

        // Phase B: Switch to 15 kHz Interlaced CRT mode with 512->720 horizontal stretch (1440 pixrep dots/line)
        $display("[M1-TB] Switching to Phase B: 15 kHz CRT Interlaced + 512->720 disp_hfill_en...");
        max_active_dots_line = 0;
        led_red_pixels       = 0;
        seen_even_field      = 0;
        seen_odd_field       = 0;
        @(posedge clk_dec);
        il_mode  <= 1'b1;
        hfill_en <= 1'b1;
        program_modeline(1'b1);

        repeat (5 * 26 * 1716) @(posedge dot_clk); // scan 5 interlaced fields

        $display("[M1-TB] Phase B (15 kHz CRT Interlaced 720w pixrep) complete: max_dots=%0d even_fld=%0d odd_fld=%0d led_red=%0d xz=%0d err=%b",
                 max_active_dots_line, seen_even_field, seen_odd_field, led_red_pixels, xz_errors, mpeg_err);

        if (max_active_dots_line !== 1440) begin
            $display("FAIL: Expected 1440 pixrep active dots/line (720 stretched x 2), got %0d", max_active_dots_line);
            $finish;
        end
        if ((seen_even_field == 0) || (seen_odd_field == 0)) begin
            $display("FAIL: Interlaced fields did not alternate even/odd v_pos[0] (even=%0d odd=%0d)",
                     seen_even_field, seen_odd_field);
            $finish;
        end
        if (led_red_pixels < 100) begin
            $display("FAIL: led_band overlay missing on 15 kHz CRT stretched raster (%0d)", led_red_pixels);
            $finish;
        end
        if ((xz_errors !== 0) || (mpeg_err !== 1'b0)) begin
            $display("FAIL: xz_errors=%0d mpeg_err=%b", xz_errors, mpeg_err);
            $finish;
        end

        $display("PASS: M1 MPEG-2 video bring-up verified (I/P/B decode, ram1 burst cache, progressive + 15kHz CRT stretch, led_band overlay, 0 X/Z)!");
        $finish;
    end

    // Periodic heartbeat + Watchdog timeout
    initial begin
        forever begin
            #500_000; // every 500 us sim time
            $display("[M1-TB] heartbeat t=%0t us: bytes_sent=%0d hsz=%0d vsz=%0d live=%b pickups=%0d err=%b ddr_wr=%0d ddr_rd=%0d",
                     $time/1000, u_strm.bytes_sent, mpeg_hsz, mpeg_vsz, mpeg_live, mpeg_pickups, mpeg_err,
                     u_shim.debug_wr_count, u_shim.debug_rd_count);
            $fflush();
        end
    end

    initial begin
        #100_000_000; // 100 ms sim ceiling
        $display("FATAL TIMEOUT at 100 ms (pickups=%0d live=%b)", mpeg_pickups, mpeg_live);
        $fflush();
        $finish;
    end

endmodule

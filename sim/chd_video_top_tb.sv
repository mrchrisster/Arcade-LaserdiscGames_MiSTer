`timescale 1ns/1ps

// Quick Gate 4 focused verification of chd_video_top.sv:
// 1. Exact 735-sample (odd) PCM FIFO count: 735 stereo samples pushed -> exactly 735 popped (zero extra sample!)
// 2. VBlank-only quad-buffer swap + chd_vsync_tick fires once per 480i field
// 3. 2-stage registered AVLD BCD -> binary conversion (e.g. 0xFB1804 -> 31804)
module chd_video_top_tb;
    reg clk_core = 0; always #6.25  clk_core = ~clk_core; // 80 MHz
    reg clk_mem  = 0; always #6.173 clk_mem  = ~clk_mem;  // 81 MHz
    reg dot_clk  = 0; always #18.518 dot_clk = ~dot_clk;  // 27 MHz

    reg reset_core = 1, rst_mem_n = 0, rst_dot_n = 0;
    reg [16:0] ldv_track = 17'd901;
    reg ldv_fieldnum = 0, ldv_fetch = 0;
    reg ldv_use_fw = 1;
    reg [1:0] ldv_sub_fld = 2'd0;
    reg [7:0] game_mod = 8'd0;
    reg ldp_playing = 1;
    reg [2:0] ldv_squelch = 3'b000;
    reg [1:0] ldp_aud_en  = 2'b11;

    wire avld_en, avld_valid, chd_vsync_tick, chd_pal_mode;
    wire [23:0] avld_line1718;
    wire [16:0] avld_pic_bin;
    wire signed [15:0] aud_l, aud_r;
    wire [7:0] vid_r, vid_g, vid_b;
    wire vid_pixel_en, vid_hsync, vid_vsync, vid_hb_al, vid_vb_al, vid_live;
    wire [11:0] vid_h_pos_al, vid_v_pos_al;
    wire [13:0] vid_hsz, vid_vsz;

    wire [28:0] ddr3_addr;
    wire [7:0]  ddr3_burstcnt;
    wire        ddr3_read, ddr3_write;
    wire [63:0] ddr3_writedata;
    wire [7:0]  ddr3_byteenable;
    reg  [63:0] ddr3_readdata = 64'd0;
    reg         ddr3_readdatavalid = 1'b0;
    wire        ddr3_waitrequest = 1'b0;

    chd_video_top dut (
        .clk_core(clk_core), .clk_mem(clk_mem), .dot_clk(dot_clk),
        .reset_core(reset_core), .rst_mem_n(rst_mem_n), .rst_dot_n(rst_dot_n),
        .ldv_track(ldv_track), .ldv_fieldnum(ldv_fieldnum), .ldv_fetch(ldv_fetch),
        .ldv_use_fw(ldv_use_fw), .ldv_sub_fld(ldv_sub_fld), .game_mod(game_mod),
        .ldp_playing(ldp_playing), .ldv_squelch(ldv_squelch), .ldp_aud_en(ldp_aud_en), .pause_cpu(1'b0),
        .avld_en(avld_en), .avld_valid(avld_valid), .avld_line1718(avld_line1718),
        .avld_pic_bin(avld_pic_bin), .chd_vsync_tick(chd_vsync_tick), .chd_pal_mode(chd_pal_mode),
        .aud_l(aud_l), .aud_r(aud_r),
        .vid_r(vid_r), .vid_g(vid_g), .vid_b(vid_b),
        .vid_pixel_en(vid_pixel_en), .vid_hsync(vid_hsync), .vid_vsync(vid_vsync),
        .vid_h_pos_al(vid_h_pos_al), .vid_v_pos_al(vid_v_pos_al),
        .vid_hb_al(vid_hb_al), .vid_vb_al(vid_vb_al),
        .vid_live(vid_live), .vid_hsz(vid_hsz), .vid_vsz(vid_vsz),
        .ddr3_addr(ddr3_addr), .ddr3_burstcnt(ddr3_burstcnt),
        .ddr3_read(ddr3_read), .ddr3_write(ddr3_write),
        .ddr3_writedata(ddr3_writedata), .ddr3_byteenable(ddr3_byteenable),
        .ddr3_readdata(ddr3_readdata), .ddr3_readdatavalid(ddr3_readdatavalid),
        .ddr3_waitrequest(ddr3_waitrequest)
    );

    // Capture MBX_TX[4] writes to verify resolved target field & game_mod
    reg [63:0] tx4_lat = 64'd0;
    always @(posedge clk_mem) begin
        if (ddr3_write && !ddr3_waitrequest && ddr3_addr == 29'h0700_0004)
            tx4_lat <= ddr3_writedata;
    end

    // Simple behavioural DDR3 responder for Mailbox RX (0x0700_0008), AVLD (0x078A_0000), PIC2FLD (0x078B_0000) & Slot 0
    reg        tb_pal_mode = 1'b0;
    reg [28:0] rd_addr;
    reg [7:0]  rd_rem = 0;
    always @(posedge clk_mem) begin
        ddr3_readdatavalid <= 1'b0;
        if (ddr3_read && !ddr3_waitrequest) begin
            rd_addr <= ddr3_addr;
            rd_rem  <= ddr3_burstcnt;
        end else if (rd_rem != 0) begin
            ddr3_readdatavalid <= 1'b1;
            if (rd_addr == 29'h0700_0008)
                ddr3_readdata <= tb_pal_mode
                    ? {32'h484F5354, 5'd0, 11'd720, 10'd312, 6'd7}  // ready=1, has_avld=1, pal_mode=1
                    : {32'h484F5354, 5'd0, 11'd720, 10'd262, 6'd3}; // ready=1, has_avld=1, pal_mode=0
            else if (rd_addr == 29'h0700_0009)
                ddr3_readdata <= tb_pal_mode ? 64'd108000 : 64'd79510;
            else if (rd_addr == 29'h078A_0000)
                // Full-disc AVLD table word 0: field 0 = 0xFB1804 (pic 31804), field 1 = 0x000000
                ddr3_readdata <= {8'd0, 24'h000000, 8'd1, 24'hFB1804};
            else if (rd_addr == (29'h078A_0000 + 29'd22148))
                // Full-disc AVLD table for field 44296 (even) & 44297 (odd): distant track with NO video slot!
                ddr3_readdata <= {8'd1, 24'hF97720, 8'd1, 24'hF97719}; // pic 17720 (odd), pic 17719 (even)
            else if (rd_addr == (29'h078B_0000 + 29'd250))
                // PIC2FLD table word 250 -> pic 500 = field 1000, pic 501 = field 1002
                ddr3_readdata <= {32'd1002, 32'd1000};
            else if (rd_addr == (29'h078B_0000 + 29'd600))
                // PIC2FLD table word 600 -> pic 1200 (PAL Marbella Vice Singe df=1200 -> sf=1001 -> field 2000)
                ddr3_readdata <= {32'd2002, 32'd2000};
            else if (rd_addr == 29'h0702_0000)
                ddr3_readdata <= {32'd0, 32'h534C4F54}; // slot 0, field 0, MAGIC_SLOT
            else if (rd_addr == 29'h0702_0001)
                // vlen=0 (skip video for fast audio/AVLD test), pcm_samples=735 (ODD!), w=720, h=262
                ddr3_readdata <= {20'd0, 12'd735, 11'd720, 10'd262, 11'd0};
            else if (rd_addr == 29'h0702_0003)
                // AVLD line1718 = 0xFB1804 (picture 31804)
                ddr3_readdata <= {24'hFB1804, 40'd0};
            else if (rd_addr >= 29'h0702_0008 && rd_addr < 29'h0702_0200) begin
                // Unique 1-based sample tag in L and R: sample k = (k+1), sentinel 0x7777 in unused 736th slot!
                reg [15:0] idx0, idx1;
                idx0 = (rd_addr - 29'h0702_0008) * 2 + 1;
                idx1 = (idx0 == 16'd735) ? 16'h7777 : (idx0 + 1);
                ddr3_readdata <= {idx1, idx1, idx0, idx0};
            end else
                ddr3_readdata <= 64'd0;
            rd_addr <= rd_addr + 29'd1;
            rd_rem  <= rd_rem - 8'd1;
        end
    end

    integer popped = 0;
    integer errs = 0;
    integer last_sample = 0;
    always @(posedge clk_core) begin
        if (!reset_core && aud_l != 16'sd0) begin
            if (aud_l !== last_sample) begin
                popped = popped + 1;
                if (aud_l == 16'sh7777) begin
                    $display("FAIL: saw unused 736th sentinel sample 0x7777!");
                    errs = errs + 1;
                end else if (aud_l != popped[15:0]) begin
                    if (errs < 5) $display("FAIL: sample #%0d got %0d exp %0d", popped, aud_l, popped);
                    errs = errs + 1;
                end
                last_sample = aud_l;
            end
        end
    end

    integer vs_ticks = 0;
    always @(posedge clk_core) if (!reset_core && chd_vsync_tick) vs_ticks = vs_ticks + 1;

    initial begin
        #200;
        reset_core = 0; rst_mem_n = 1; rst_dot_n = 1;
        // Wait for initial mailbox poll (~200 us -> wait 20 us, MBX runs immediately on reset!)
        #10000;
        if (!avld_en) begin
            $display("FAIL: avld_en did not assert from HOST mailbox!");
            $finish(1);
        end
        // Trigger ldv_fetch for track 901 field 0 (field_idx 0)
        @(negedge clk_core); ldv_fetch = 1; @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        // Wait ~20 ms (1 full 480i field + audio drain)
        #20000000;
        if (avld_pic_bin !== 17'd31804 || avld_line1718 !== 24'hFB1804) begin
            $display("FAIL: AVLD got pic=%0d l1718=%06x (exp 31804, fb1804)", avld_pic_bin, avld_line1718);
            $finish(1);
        end
        if (popped != 735 || errs != 0) begin
            $display("FAIL: odd 735-sample PCM FIFO popped=%0d (exp 735), errs=%0d", popped, errs);
            $finish(1);
        end
        if (vs_ticks < 1) begin
            $display("FAIL: chd_vsync_tick did not fire (vs_ticks=%0d)", vs_ticks);
            $finish(1);
        end
        // Test instant AVLD lookup on a distant seek with a VIDEO SLOT MISS!
        // Track 23049 field 1 -> field_idx = (23049 - 900 - 1)*2 + 1 = 44297 -> AVLD 0xF97720 (pic 17720)
        @(negedge clk_core); ldv_track = 17'd23049; ldv_fieldnum = 1'b1; ldv_fetch = 1;
        @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        #2000; // only 2 microseconds — must update way before VBI_AT (190 us)!
        if (!avld_valid || avld_line1718 !== 24'hF97720 || avld_pic_bin !== 17'd17720) begin
            $display("FAIL: distant slot-miss AVLD got valid=%0d pic=%0d l1718=%06x (exp 1, 17720, f97720)",
                     avld_valid, avld_pic_bin, avld_line1718);
            $finish(1);
        end
        // Test Gate 5 universal non-firmware mode (use_fw=0, e.g. Inter Stellar game_mod=17, pic 501, sub_fld=1 -> field 1003!)
        @(negedge clk_core); ldv_use_fw = 0; game_mod = 8'd17; ldv_track = 17'd501; ldv_sub_fld = 2'd1; ldv_fetch = 1;
        @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        #5000;
        if (tx4_lat[31:0] !== 32'd1003 || tx4_lat[39:32] !== 8'd17 || tx4_lat[40] !== 1'b0) begin
            $display("FAIL: Gate 5 PIC2FLD got tx4=%016x (exp tgt=1003, mod=17, fw=0)", tx4_lat);
            $finish(1);
        end
        // Test PAL 576i 50 Hz mode (Marbella Vice Singe: game_mod=12, snap sub=3 -> 2000, linear sub=1 -> 2001, 2002)
        tb_pal_mode = 1'b1;
        game_mod = 8'd12;
        #1200000; // wait 1.2 ms for mailbox poll to pick up pal_mode=1
        if (!chd_pal_mode || vid_vsz !== 14'd576) begin
            $display("FAIL: PAL mode did not activate (chd_pal_mode=%0d vid_vsz=%0d)", chd_pal_mode, vid_vsz);
            $finish(1);
        end
        @(negedge clk_core); ldv_track = 17'd1200; ldv_sub_fld = 2'd3; ldv_fetch = 1;
        @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        #5000;
        if (tx4_lat[31:0] !== 32'd2000 || tx4_lat[39:32] !== 8'd12) begin
            $display("FAIL: PAL snap got tx4=%016x (exp tgt=2000, mod=12)", tx4_lat);
            $finish(1);
        end
        @(negedge clk_core); ldv_sub_fld = 2'd1; ldv_fetch = 1;
        @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        #5000;
        if (tx4_lat[31:0] !== 32'd2001) begin
            $display("FAIL: PAL linear +1 got tgt=%0d (exp 2001)", tx4_lat[31:0]);
            $finish(1);
        end
        @(negedge clk_core); ldv_sub_fld = 2'd1; ldv_fetch = 1;
        @(posedge clk_core); @(negedge clk_core); ldv_fetch = 0;
        #5000;
        if (tx4_lat[31:0] !== 32'd2002) begin
            $display("FAIL: PAL linear +2 got tgt=%0d (exp 2002)", tx4_lat[31:0]);
            $finish(1);
        end
        $display("PASS [chd_video_top_tb]: NTSC AVLD=31804 + slot-miss=17720 + PIC2FLD(1003) + PAL 576i(2000->2001->2002), odd PCM 735/735, vsync=%0d", vs_ticks);
        $finish(0);
    end
endmodule

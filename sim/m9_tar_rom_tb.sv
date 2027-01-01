`timescale 1ns/1ps

// =============================================================================
// m9_tar_rom_tb.sv — Self-Contained .tar ROM/DIP Injection Verification TB
// =============================================================================
// Tests three full mount scenarios through real Hazard3 RV32IMC + fw_rom.hex:
//   1. Direct OSD load (hps_dip_valid=0): TAR1 with idx1, dip, idx0 (with
//      multi-cycle ext_ioctl_wait stalls), idx2, idx5 -> verifies board_reset,
//      exact byte/addr order, dip_sw load, and ldv1000_fw rom_ok=1.
//   2. ROM-less .mra launch (hps_dip_valid=1, same game_mod): HPS writes custom
//      DIPs, remounts TAR1 -> verifies user DIPs are preserved.
//   3. Live OSD game switch: mounts TAR2 with different game_mod, different
//      DIPs, different idx0, and NO idx5 -> verifies hps_dip_valid clears,
//      new DIPs load, new idx0 loads, and ldv1000_fw rom_ok clears to 0.
// =============================================================================

module m9_tar_rom_tb;

    reg clk_core = 1'b0;
    reg clk_rv   = 1'b0;
    reg clk_dec  = 1'b0;

    always #6.250 clk_core = ~clk_core;       // 80 MHz
    always @(posedge clk_core) clk_rv <= ~clk_rv; // 40 MHz
    always #6.173 clk_dec  = ~clk_dec;        // 81 MHz

    reg rst_n = 1'b0;
    wire por_rst = ~rst_n;

    // -------------------------------------------------------------------------
    // Behavioral hps_io SD Card Model (2 swappable TAR images in sim memory)
    // -------------------------------------------------------------------------
    localparam integer MAX_TAR_BYTES = 131072;
    reg [7:0] tar1_rom [0:MAX_TAR_BYTES-1];
    reg [7:0] tar2_rom [0:MAX_TAR_BYTES-1];
    integer   tar1_len = 0;
    integer   tar2_len = 0;
    reg       use_tar2 = 1'b0;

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
    reg [31:0] sd_cur_lba  = 32'd0;
    reg  [5:0] sd_sec_rem  = 6'd0;
    reg  [9:0] sd_byte_idx = 10'd0;

    always @(posedge clk_core) begin
        sd_buff_wr <= 1'b0;
        if (por_rst) begin
            sd_st       <= 2'd0;
            sd_ack      <= 3'b000;
            sd_byte_idx <= 10'd0;
        end else begin
            case (sd_st)
                2'd0: begin
                    sd_ack <= 3'b000;
                    if (sd_rd[0]) begin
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
                        if (!use_tar2) begin
                            if (((sd_cur_lba * 512) + sd_byte_idx) < tar1_len)
                                sd_buff_dout <= tar1_rom[(sd_cur_lba * 512) + sd_byte_idx];
                            else
                                sd_buff_dout <= 8'h00;
                        end else begin
                            if (((sd_cur_lba * 512) + sd_byte_idx) < tar2_len)
                                sd_buff_dout <= tar2_rom[(sd_cur_lba * 512) + sd_byte_idx];
                            else
                                sd_buff_dout <= 8'h00;
                        end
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
    // Behavioral DDR3 ram2 (40 MHz)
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
        if (por_rst) begin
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
    // Top-level ioctl_* mux, reset split, game_mod, dip_sw, hps_dip_valid,
    // ldv1000_fw rom_ok tracker, and simulated multi-cycle ext_ioctl_wait
    // -------------------------------------------------------------------------
    reg         hps_ioctl_download = 1'b0;
    reg   [7:0] hps_ioctl_index    = 8'd0;
    reg  [24:0] hps_ioctl_addr     = 25'd0;
    reg   [7:0] hps_ioctl_dout     = 8'd0;
    reg         hps_ioctl_wr       = 1'b0;

    wire        rv_ioctl_download;
    wire  [7:0] rv_ioctl_index;
    wire [24:0] rv_ioctl_addr;
    wire  [7:0] rv_ioctl_dout;
    wire        rv_ioctl_wr;
    wire        rv_self_rst;

    wire        rv_ioctl_sel   = rv_ioctl_download & ~hps_ioctl_download;
    wire        ioctl_download = hps_ioctl_download | rv_ioctl_download;
    wire  [7:0] ioctl_index    = rv_ioctl_sel ? rv_ioctl_index : hps_ioctl_index;
    wire [24:0] ioctl_addr     = rv_ioctl_sel ? rv_ioctl_addr  : hps_ioctl_addr;
    wire  [7:0] ioctl_dout     = rv_ioctl_sel ? rv_ioctl_dout  : hps_ioctl_dout;
    wire        ioctl_wr       = rv_ioctl_sel ? rv_ioctl_wr    : hps_ioctl_wr;

    wire        rv32_reset     = por_rst | hps_ioctl_download | rv_self_rst;
    wire        board_reset    = rv32_reset | rv_ioctl_download;

    // Simulated slow target (like gpw_spr_mem / dl2_sdram): asserts ext_ioctl_wait
    // 1 clk_core cycle AFTER ioctl_wr == 1 on index 0, for 10 clk_core cycles!
    reg [3:0] wait_cnt = 4'd0;
    wire      ext_ioctl_wait = (wait_cnt != 4'd0);
    always @(posedge clk_core) begin
        if (por_rst) wait_cnt <= 4'd0;
        else if (ioctl_wr && (ioctl_index == 8'd0)) wait_cnt <= 4'd10;
        else if (wait_cnt != 4'd0) wait_cnt <= wait_cnt - 4'd1;
    end

    // Mirror of Arcade-LaserdiscGames.sv game_mod, dip_sw, hps_dip_valid
    reg [7:0] game_mod = 8'd0;
    reg [3:0] post_seek_frames_r = 4'd0;
    reg [1:0] ld_player_r = 2'd0;
    reg       ldv_hle_mra = 1'b0;
    reg [7:0] dip_sw [0:7];
    reg       hps_dip_valid = 1'b0;
    reg       mra_prog      = 1'b0;

    integer di;
    initial begin
        for (di = 0; di < 8; di = di + 1) dip_sw[di] = 8'h00;
    end

    // Capture memories for idx0, idx2, idx5 + write counters
    reg [7:0] cap_idx0 [0:255];
    reg [7:0] cap_idx2 [0:255];
    reg [7:0] cap_idx5 [0:255];
    integer   cnt_idx0 = 0, cnt_idx1 = 0, cnt_idx2 = 0, cnt_idx5 = 0, cnt_dip = 0;
    integer   wr_while_not_reset = 0;
    integer   wr_while_wait = 0;

    // Mirror of ldv1000_fw.sv:121-131 rom_ok state machine
    wire rom_dl = ioctl_download && (ioctl_index == 8'd5);
    wire rom_we = rom_dl && ioctl_wr;
    reg  rom_ok = 1'b0, rom_got = 1'b0, rom_dl_q = 1'b0;

    always @(posedge clk_core) begin
        rom_dl_q <= rom_dl;
        if (rom_dl && !rom_dl_q) begin rom_ok <= 1'b0; rom_got <= 1'b0; end
        if (rom_we) rom_got <= 1'b1;
        if (!rom_dl && rom_dl_q && rom_got) rom_ok <= 1'b1;

        if (ioctl_wr) begin
            if (!board_reset) wr_while_not_reset <= wr_while_not_reset + 1;
            if (ext_ioctl_wait && (ioctl_index == 8'd0)) wr_while_wait <= wr_while_wait + 1;

            if (ioctl_index == 8'd1) begin
                cnt_idx1 <= cnt_idx1 + 1;
                if (ioctl_addr == 25'd0) begin
                    game_mod    <= ioctl_dout;
                    ld_player_r <= 2'd0;
                    ldv_hle_mra <= 1'b0;
                end
                if (ioctl_addr == 25'd1) post_seek_frames_r <= ioctl_dout[3:0];
                if (ioctl_addr == 25'd0) mra_prog <= 1'b0;
                if (ioctl_addr == 25'd2) mra_prog <= ioctl_dout[3] & ~rv_ioctl_sel;
                if (ioctl_addr == 25'd2) begin
                    ld_player_r <= ioctl_dout[1:0];
                    ldv_hle_mra <= ioctl_dout[2];
                end
            end
            if (ioctl_index == 8'd254 && !ioctl_addr[24:3]) begin
                cnt_dip <= cnt_dip + 1;
                dip_sw[ioctl_addr[2:0]] <= ioctl_dout;
            end
            if (ioctl_index == 8'd0 && ioctl_addr < 25'd256) begin
                cnt_idx0 <= cnt_idx0 + 1;
                cap_idx0[ioctl_addr[7:0]] <= ioctl_dout;
            end
            if (ioctl_index == 8'd2 && ioctl_addr < 25'd256) begin
                cnt_idx2 <= cnt_idx2 + 1;
                cap_idx2[ioctl_addr[7:0]] <= ioctl_dout;
            end
            if (ioctl_index == 8'd5 && ioctl_addr < 25'd256) begin
                cnt_idx5 <= cnt_idx5 + 1;
                cap_idx5[ioctl_addr[7:0]] <= ioctl_dout;
            end
        end

        if (hps_ioctl_wr && (hps_ioctl_index == 8'd254))
            hps_dip_valid <= 1'b1;
        else if (rv_ioctl_sel && rv_ioctl_wr && (rv_ioctl_index == 8'd1) && (rv_ioctl_addr == 25'd0) && (rv_ioctl_dout != game_mod))
            hps_dip_valid <= 1'b0;
    end

    // -------------------------------------------------------------------------
    // DUT: rv32_subsys
    // -------------------------------------------------------------------------
    wire [31:0] dbg_scratch;

    rv32_subsys #(
        .FW_HEX      ("rtl/rv32/fw_rom.hex"),
        .CORE_CLK_HZ (80_000_000)
    ) u_rv32 (
        .clk_core                 (clk_core),
        .clk_rv                   (clk_rv),
        .reset                    (rv32_reset),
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
        .mpeg_preroll_done_dec    (1'b0),
        .mpeg_preroll_active_dec  (1'b0),
        .mpeg_busy_dec            (1'b0),
        .mpeg_video_live_dec      (1'b0),
        .mpeg_dbg_preroll_cnt_dec (6'd0),
        .mpeg_dbg_seek_dec        (32'd0),
        .ld_curr_frame            (17'd0),
        .ld_seek_target           (17'd0),
        .ld_leader_ovr            (17'd0),
        .fb_seek_edge             (1'b0),
        .ld_playing               (1'b0),
        .pause_cpu                (1'b0),
        .fb_seek_hold             (1'b0),
        .game_mod                 (game_mod),
        .nv_ioctl_download        (1'b0),
        .nv_ioctl_upload          (1'b0),
        .nv_ioctl_index           (8'd0),
        .nv_ioctl_addr            (25'd0),
        .nv_ioctl_dout            (8'd0),
        .nv_ioctl_wr              (1'b0),
        .nv_ioctl_din             (),
        .nv_upload_req            (),
        .ovl_hraw                 (10'd0),
        .ovl_ce_pix               (1'b0),
        .ovl_sy                   (8'd0),
        .ovl_sy_nx                (8'd0),
        .singe_ovl_rgb            (),
        .singe_ovl_opaque         (),
        .singe_pos                (32'd0),
        .singe_btn                (32'd0),
        .singe_ana                (32'd0),
        .ld_squelch               (3'd0),
        .ld_dbg_op                (32'd0),
        .ld_dbg_host              (32'd0),
        .clip_end                 (),
        .tgt_we                   (),
        .tgt_waddr                (),
        .tgt_wdata                (),
        .tgt_start_tgl            (),
        .tgt_bank                 (),
        .ldx_act                  (),
        .ldx_op                   (),
        .ldx_arg                  (),
        .ch_en                    (2'b11),
        .video_ready              (),
        .disc_2997                (),
        .disc_leader              (),
        .aud_primed               (),
        .pcm_l                    (),
        .pcm_r                    (),
        .dbg_scratch              (dbg_scratch),
        .rv_ioctl_download        (rv_ioctl_download),
        .rv_ioctl_index           (rv_ioctl_index),
        .rv_ioctl_addr            (rv_ioctl_addr),
        .rv_ioctl_dout            (rv_ioctl_dout),
        .rv_ioctl_wr              (rv_ioctl_wr),
        .ext_ioctl_wait           (ext_ioctl_wait),
        .hps_dip_valid            (hps_dip_valid),
        .mra_prog                 (mra_prog),
        .hps_ioctl_download       (hps_ioctl_download),
        .rv_self_rst              (rv_self_rst)
    );

    integer fail_cnt = 0;
    integer wait_i, k;

    task wait_mount_done;
        begin
            wait_i = 0;
            while (((dbg_scratch & 32'hFF000000) !== 32'h5C000000 || rv_ioctl_download !== 1'b0) && wait_i < 600000) begin
                @(posedge clk_core);
                wait_i = wait_i + 1;
            end
            if ((dbg_scratch & 32'hFF000000) !== 32'h5C000000 || rv_ioctl_download !== 1'b0) begin
                $display("FAIL: mount timeout! dbg_scratch=%08h rv_ioctl_download=%b", dbg_scratch, rv_ioctl_download);
                $finish;
            end
            repeat (20) @(posedge clk_core);
        end
    endtask

    initial begin
        if (!$value$plusargs("TAR1_LEN=%d", tar1_len)) tar1_len = 0;
        if (!$value$plusargs("TAR2_LEN=%d", tar2_len)) tar2_len = 0;
        $readmemh("sim/m9_tar1.hex", tar1_rom);
        $readmemh("sim/m9_tar2.hex", tar2_rom);

        repeat (16) @(posedge clk_core);
        rst_n = 1'b1;

        wait_i = 0;
        while (dbg_scratch !== 32'h11110001 && wait_i < 20000) begin
            @(posedge clk_core); wait_i = wait_i + 1;
        end
        if (dbg_scratch !== 32'h11110001) begin
            $display("FAIL: RV32IMC did not boot! dbg_scratch=%08h", dbg_scratch);
            $finish;
        end
        $display("[M9-TB] RV32IMC booted in %0d cycles!", wait_i);

        // =====================================================================
        // TEST 1: Direct OSD load of TAR1 (hps_dip_valid == 0)
        // =====================================================================
        use_tar2 = 1'b0;
        @(posedge clk_core);
        img_size <= tar1_len;
        img_mounted <= 3'b001;
        @(posedge clk_core);
        img_mounted <= 3'b000;

        wait_mount_done();
        $display("[M9-TB] Test 1 done in %0d cyc: mod=%02h ps=%0d dip=%02h,%02h cnts(1=%0d,dip=%0d,0=%0d,2=%0d,5=%0d) rom_ok=%b",
                 wait_i, game_mod, post_seek_frames_r, dip_sw[0], dip_sw[1],
                 cnt_idx1, cnt_dip, cnt_idx0, cnt_idx2, cnt_idx5, rom_ok);

        if (game_mod !== 8'h02)          begin $display("FAIL: T1 game_mod=%02h exp 02", game_mod); fail_cnt = fail_cnt + 1; end
        if (post_seek_frames_r !== 4'd3) begin $display("FAIL: T1 post_seek=%0d exp 3", post_seek_frames_r); fail_cnt = fail_cnt + 1; end
        if (dip_sw[0] !== 8'h22 || dip_sw[1] !== 8'hD8) begin $display("FAIL: T1 dip=%02h,%02h exp 22,D8", dip_sw[0], dip_sw[1]); fail_cnt = fail_cnt + 1; end
        if (cnt_idx0 !== 128)            begin $display("FAIL: T1 cnt_idx0=%0d exp 128", cnt_idx0); fail_cnt = fail_cnt + 1; end
        if (cnt_idx2 !== 64)             begin $display("FAIL: T1 cnt_idx2=%0d exp 64", cnt_idx2); fail_cnt = fail_cnt + 1; end
        if (cnt_idx5 !== 64)             begin $display("FAIL: T1 cnt_idx5=%0d exp 64", cnt_idx5); fail_cnt = fail_cnt + 1; end
        if (rom_ok !== 1'b1)             begin $display("FAIL: T1 rom_ok=%b exp 1", rom_ok); fail_cnt = fail_cnt + 1; end
        if (wr_while_not_reset !== 0)    begin $display("FAIL: T1 wr_while_not_reset=%0d", wr_while_not_reset); fail_cnt = fail_cnt + 1; end
        if (wr_while_wait !== 0)         begin $display("FAIL: T1 wr_while_wait=%0d (raced ext_ioctl_wait!)", wr_while_wait); fail_cnt = fail_cnt + 1; end
        for (k = 0; k < 128; k = k + 1)
            if (cap_idx0[k] !== ((k ^ 8'hA5) & 8'hFF)) begin
                $display("FAIL: T1 idx0[%0d]=%02h exp %02h", k, cap_idx0[k], (k ^ 8'hA5) & 8'hFF);
                fail_cnt = fail_cnt + 1;
            end
        for (k = 0; k < 64; k = k + 1)
            if (cap_idx2[k] !== ((k + 8'h20) & 8'hFF)) begin
                $display("FAIL: T1 idx2[%0d]=%02h exp %02h", k, cap_idx2[k], (k + 8'h20) & 8'hFF);
                fail_cnt = fail_cnt + 1;
            end
        for (k = 0; k < 64; k = k + 1)
            if (cap_idx5[k] !== ((k + 8'h50) & 8'hFF)) begin
                $display("FAIL: T1 idx5[%0d]=%02h exp %02h", k, cap_idx5[k], (k + 8'h50) & 8'hFF);
                fail_cnt = fail_cnt + 1;
            end

        // =====================================================================
        // TEST 2: HPS writes custom DIPs (same game_mod=02), remount TAR1
        // =====================================================================
        @(posedge clk_core);
        hps_ioctl_download <= 1'b1;
        hps_ioctl_index    <= 8'd254;
        hps_ioctl_addr     <= 25'd0;
        hps_ioctl_dout     <= 8'hAA;
        hps_ioctl_wr       <= 1'b1;
        @(posedge clk_core);
        hps_ioctl_addr     <= 25'd1;
        hps_ioctl_dout     <= 8'h55;
        hps_ioctl_wr       <= 1'b1;
        @(posedge clk_core);
        hps_ioctl_wr       <= 1'b0;
        repeat (4) @(posedge clk_core);
        hps_ioctl_download <= 1'b0;

        // Wait for RV32 to reboot (hps_ioctl_download pulsed rv32_reset -> sd_mount_evt <= sd_mounted!)
        repeat (4) @(posedge clk_core);
        cnt_dip = 0; cnt_idx0 = 0;
        wait_mount_done();
        $display("[M9-TB] Test 2 done in %0d cyc: hps_dip_valid=%b dip=%02h,%02h cnt_dip=%0d cnt_idx0=%0d",
                 wait_i, hps_dip_valid, dip_sw[0], dip_sw[1], cnt_dip, cnt_idx0);
        if (hps_dip_valid !== 1'b1)                      begin $display("FAIL: T2 hps_dip_valid=%b exp 1", hps_dip_valid); fail_cnt = fail_cnt + 1; end
        if (dip_sw[0] !== 8'hAA || dip_sw[1] !== 8'h55)  begin $display("FAIL: T2 dip=%02h,%02h exp AA,55", dip_sw[0], dip_sw[1]); fail_cnt = fail_cnt + 1; end
        if (cnt_dip !== 0)                               begin $display("FAIL: T2 RV32 overwrote HPS DIPs! cnt_dip=%0d", cnt_dip); fail_cnt = fail_cnt + 1; end
        if (cnt_idx0 !== 128)                            begin $display("FAIL: T2 cnt_idx0=%0d exp 128", cnt_idx0); fail_cnt = fail_cnt + 1; end

        // =====================================================================
        // TEST 2b: a launcher with its own program (index 1 = 02 05 08), remount TAR1
        // =====================================================================
        @(posedge clk_core);
        hps_ioctl_download <= 1'b1; hps_ioctl_index <= 8'd1;
        hps_ioctl_addr <= 25'd0; hps_ioctl_dout <= 8'h02; hps_ioctl_wr <= 1'b1;
        @(posedge clk_core); hps_ioctl_addr <= 25'd1; hps_ioctl_dout <= 8'h05;
        @(posedge clk_core); hps_ioctl_addr <= 25'd2; hps_ioctl_dout <= 8'h08;
        @(posedge clk_core); hps_ioctl_wr <= 1'b0;
        repeat (4) @(posedge clk_core);
        hps_ioctl_download <= 1'b0;
        repeat (4) @(posedge clk_core);
        cnt_idx0 = 0; cnt_idx1 = 0; cnt_idx2 = 0; cnt_idx5 = 0; cnt_dip = 0;
        wait_mount_done();
        $display("[M9-TB] Test 2b done in %0d cyc: mra_prog=%b ps=%0d cnts(1=%0d,dip=%0d,0=%0d,2=%0d,5=%0d)",
                 wait_i, mra_prog, post_seek_frames_r, cnt_idx1, cnt_dip, cnt_idx0, cnt_idx2, cnt_idx5);
        if (mra_prog !== 1'b1)           begin $display("FAIL: T2b mra_prog=%b exp 1", mra_prog); fail_cnt = fail_cnt + 1; end
        if (post_seek_frames_r !== 4'd5) begin $display("FAIL: T2b launcher's index 1 overwritten"); fail_cnt = fail_cnt + 1; end
        if (cnt_idx0 + cnt_idx1 + cnt_idx2 + cnt_idx5 + cnt_dip !== 0) begin $display("FAIL: T2b the .tar's ROMs were streamed"); fail_cnt = fail_cnt + 1; end

        // =====================================================================
        // TEST 3: Live OSD switch to TAR2 (game_mod=0A, new DIPs, NO idx5)
        // =====================================================================
        cnt_idx0 = 0; cnt_idx1 = 0; cnt_idx2 = 0; cnt_idx5 = 0; cnt_dip = 0;
        use_tar2 = 1'b1;
        @(posedge clk_core);
        img_size    <= tar2_len;
        img_mounted <= 3'b001;
        @(posedge clk_core);
        img_mounted <= 3'b000;

        // Wait a few cycles so RV32 clears old scratch (or wait for game_mod == 0A and rv_ioctl_download == 0)
        wait_i = 0;
        while ((game_mod !== 8'h0A || rv_ioctl_download !== 1'b0) && wait_i < 600000) begin
            @(posedge clk_core);
            wait_i = wait_i + 1;
        end
        repeat (40) @(posedge clk_core);
        $display("[M9-TB] Test 3 done in %0d cyc: mod=%02h hle=%b hps_dip_valid=%b dip=%02h,%02h cnt_idx0=%0d cnt_idx5=%0d rom_ok=%b",
                 wait_i, game_mod, ldv_hle_mra, hps_dip_valid, dip_sw[0], dip_sw[1], cnt_idx0, cnt_idx5, rom_ok);

        if (game_mod !== 8'h0A)                          begin $display("FAIL: T3 game_mod=%02h exp 0A", game_mod); fail_cnt = fail_cnt + 1; end
        if (ldv_hle_mra !== 1'b1)                        begin $display("FAIL: T3 ldv_hle_mra=%b exp 1", ldv_hle_mra); fail_cnt = fail_cnt + 1; end
        if (mra_prog !== 1'b0)                           begin $display("FAIL: T3 mra_prog=%b exp 0", mra_prog); fail_cnt = fail_cnt + 1; end
        if (hps_dip_valid !== 1'b0)                      begin $display("FAIL: T3 hps_dip_valid=%b exp 0", hps_dip_valid); fail_cnt = fail_cnt + 1; end
        if (dip_sw[0] !== 8'hFF || dip_sw[1] !== 8'hEF)  begin $display("FAIL: T3 dip=%02h,%02h exp FF,EF", dip_sw[0], dip_sw[1]); fail_cnt = fail_cnt + 1; end
        if (cnt_idx0 !== 96)                             begin $display("FAIL: T3 cnt_idx0=%0d exp 96", cnt_idx0); fail_cnt = fail_cnt + 1; end
        if (cnt_idx5 !== 0)                              begin $display("FAIL: T3 cnt_idx5=%0d exp 0", cnt_idx5); fail_cnt = fail_cnt + 1; end
        if (rom_ok !== 1'b0)                             begin $display("FAIL: T3 rom_ok=%b exp 0 (stale LD-V1000 fw not cleared!)", rom_ok); fail_cnt = fail_cnt + 1; end
        if (wr_while_not_reset !== 0)                    begin $display("FAIL: T3 wr_while_not_reset=%0d", wr_while_not_reset); fail_cnt = fail_cnt + 1; end
        if (wr_while_wait !== 0)                         begin $display("FAIL: T3 wr_while_wait=%0d", wr_while_wait); fail_cnt = fail_cnt + 1; end
        for (k = 0; k < 96; k = k + 1)
            if (cap_idx0[k] !== ((k ^ 8'h5A) & 8'hFF)) begin
                $display("FAIL: T3 idx0[%0d]=%02h exp %02h", k, cap_idx0[k], (k ^ 8'h5A) & 8'hFF);
                fail_cnt = fail_cnt + 1;
            end

        if (fail_cnt == 0)
            $display("PASS: M9 self-contained .tar ROM/DIP injection verified (4/4 scenarios)!");
        else
            $display("FAIL: M9 finished with %0d errors!", fail_cnt);
        $finish;
    end

endmodule

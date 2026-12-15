`timescale 1ns/1ps
// M7: Singe overlay plane through rv32_subsys. The testbench plays the part of
// rtl/video/ovl_line_cdc.sv's CLK_CORE sweep (same timing: 3 clocks per hraw step, pixel
// captured on the 4th) and checks every captured pixel against the DDR model's contents
// and the palette, while the CPU runs code from DDR.
module m7_overlay_tb;
    reg clk_core = 0, clk_rv = 0, clk_dec = 0;
    always #6.25 clk_core = ~clk_core;          // 80 MHz
    always @(posedge clk_core) clk_rv <= ~clk_rv; // exact /2
    always #6.17 clk_dec = ~clk_dec;
    reg reset = 1;

    wire        ddr2_clk;
    wire [28:0] ddr2_addr;
    wire  [7:0] ddr2_burstcnt;
    wire        ddr2_rd, ddr2_we;
    wire [63:0] ddr2_din;
    wire  [7:0] ddr2_be;
    reg  [63:0] ddr2_dout = 0;
    reg         ddr2_dout_ready = 0;

    reg [63:0] mem [0:(1<<21)-1];
    integer LAT = 20;
    reg [31:0] lfsr = 32'h1;
    always @(posedge ddr2_clk) lfsr <= {lfsr[30:0], lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
    wire rnd_busy = (lfsr[2:0] == 3'd0);
    reg        rd_act = 0;
    reg [28:0] rd_addr;
    reg  [7:0] rd_rem;
    integer    rd_wait;
    wire ddr2_busy = rd_act || rnd_busy;
    integer b;
    always @(posedge ddr2_clk) begin
        ddr2_dout_ready <= 0;
        if (!ddr2_busy && ddr2_we)
            for (b = 0; b < 8; b = b + 1)
                if (ddr2_be[b]) mem[ddr2_addr[20:0]][b*8 +: 8] <= ddr2_din[b*8 +: 8];
        if (!ddr2_busy && ddr2_rd) begin
            rd_act <= 1; rd_addr <= ddr2_addr; rd_rem <= ddr2_burstcnt; rd_wait <= LAT;
        end
        if (rd_act) begin
            if (rd_wait > 0) rd_wait <= rd_wait - 1;
            else begin
                ddr2_dout <= mem[rd_addr[20:0]];
                ddr2_dout_ready <= 1;
                rd_addr <= rd_addr + 1;
                rd_rem <= rd_rem - 1;
                if (rd_rem == 1) rd_act <= 0;
            end
        end
    end

    // ---- the ovl_line_cdc CLK_CORE sweep, reproduced ----
    reg  [9:0] hraw = 10'd635;
    reg        ce_pix = 0, sweep_run = 0, wr_en = 0;
    reg  [1:0] ce_div = 0;
    reg  [8:0] wr_x = 0;
    reg  [7:0] sy = 0, sy_nx = 0;
    reg        kick = 0;
    wire [23:0] o_rgb;
    wire        o_opaque;
    reg [24:0] cap [0:511];
    always @(posedge clk_core) begin
        ce_pix <= 0; wr_en <= 0;
        if (wr_en) cap[wr_x] <= {o_opaque, o_rgb};
        if (kick) begin
            hraw <= 0; ce_div <= 0; sweep_run <= 1; ce_pix <= 1;
        end else if (sweep_run) begin
            if (ce_div == 2) begin
                ce_div <= 0;
                if (hraw < 512) begin wr_en <= 1; wr_x <= hraw[8:0]; end
                if (hraw == 635) sweep_run <= 0;
                else begin hraw <= hraw + 1; ce_pix <= 1; end
            end else ce_div <= ce_div + 1;
        end
    end

    reg nv_dl = 0, nv_ul = 0, nv_wr = 0; reg [24:0] nv_addr = 0; reg [7:0] nv_dout = 0; wire [7:0] nv_din;
    integer nvi; reg [31:0] nv_word; integer nv_errs = 0;
    wire [31:0] dbg_scratch;
    rv32_subsys #(.FW_HEX("sim/m7_overlay/m7_rom.hex"), .CORE_CLK_HZ(80_000_000)) u_rv32 (
        .clk_core(clk_core), .clk_rv(clk_rv), .reset(reset), .clk_dec(clk_dec), .mpeg_rst_n(~reset),
        .DDRAM2_CLK(ddr2_clk), .DDRAM2_ADDR(ddr2_addr), .DDRAM2_BURSTCNT(ddr2_burstcnt),
        .DDRAM2_RD(ddr2_rd), .DDRAM2_WE(ddr2_we), .DDRAM2_DIN(ddr2_din), .DDRAM2_BE(ddr2_be),
        .DDRAM2_DOUT(ddr2_dout), .DDRAM2_DOUT_READY(ddr2_dout_ready), .DDRAM2_BUSY(ddr2_busy),
        .img_mounted(3'b0), .img_size(64'd0), .sd_lba_0(), .sd_lba_1(), .sd_lba_2(),
        .sd_blk_cnt_0(), .sd_blk_cnt_1(), .sd_blk_cnt_2(), .sd_rd(), .sd_ack(3'b0),
        .sd_buff_addr(9'd0), .sd_buff_dout(8'd0), .sd_buff_wr(1'b0),
        .dma_sd_ack(), .dma_sd_buff_wr(), .dma_sd_lba(32'd0), .dma_sd_blk_cnt(6'd0), .dma_sd_rd(1'b0),
        .hdr_wr(), .hdr_addr(), .hdr_wdata(), .hdr_len(), .dma_start(), .dma_stop(), .dma_lba(),
        .dma_byte_off(), .dma_max_bytes(), .dma_inject_hdr(), .dma_append_seq_end(), .cdc_flush(),
        .fw_auto_linear(), .dma_busy(1'b0), .dma_eof(1'b0),
        .mpeg_soft_flush_dec(), .mpeg_vbuf_flush_dec(), .mpeg_preroll_load_dec(), .mpeg_preroll_cnt_dec(),
        .mpeg_fw_pause_dec(), .mpeg_preroll_done_dec(1'b0), .mpeg_preroll_active_dec(1'b0),
        .mpeg_busy_dec(1'b0), .mpeg_video_live_dec(1'b0), .mpeg_dbg_preroll_cnt_dec(6'd0),
        .ld_curr_frame(17'd0), .ld_seek_target(17'd0), .ld_leader_ovr(17'd0), .fb_seek_edge(1'b0),
        .ld_playing(1'b0), .pause_cpu(1'b0), .fb_seek_hold(1'b0), .game_mod(8'd12), .ld_squelch(3'b000), .ld_dbg_op(32'd0), .ld_dbg_host(32'd0), .ch_en(2'b11),
        .clip_end(), .singe_pos(32'd0), .singe_btn(32'd0), .singe_ana(32'd0),
        .nv_ioctl_download(nv_dl), .nv_ioctl_upload(nv_ul), .nv_ioctl_index(8'd4), .nv_ioctl_addr(nv_addr),
        .nv_ioctl_dout(nv_dout), .nv_ioctl_wr(nv_wr), .nv_ioctl_din(nv_din), .nv_upload_req(),
        .ovl_hraw(hraw), .ovl_ce_pix(ce_pix), .ovl_sy(sy), .ovl_sy_nx(sy_nx),
        .singe_ovl_rgb(o_rgb), .singe_ovl_opaque(o_opaque),
        .ldx_act(), .ldx_op(), .ldx_arg(),
        .video_ready(), .disc_2997(), .disc_leader(), .aud_primed(), .pcm_l(), .pcm_r(),
        .dbg_scratch(dbg_scratch));

    // Which buffer each line was fetched from (the select is latched when line 0 is fetched)
    reg line_sel [0:255];
    always @(posedge clk_rv)
        if (u_rv32.u_singe_ovl.f_state == 2'd2) line_sel[u_rv32.u_singe_ovl.f_line] <= u_rv32.u_singe_ovl.shown;

    function [7:0] ddr_pix(input sel, input [7:0] y, input [8:0] x);
        reg [31:0] ba; reg [63:0] q;
        begin
            ba = (sel ? 32'hFA0000 : 32'hF80000) + y * 360 + x;
            q = mem[ba[23:3]];
            ddr_pix = q[ba[2:0]*8 +: 8];
        end
    endfunction

    integer errs = 0, checked [0:1], nontrans = 0, i, n, fr, fetches = 0;
    reg [7:0] list [0:11];
    reg [7:0] p; reg [24:0] exp;
    always @(posedge clk_rv) if (u_rv32.ov_fill_done) fetches <= fetches + 1;

    task sweep(input [7:0] y, input [7:0] ynx, input check);
        begin
            sy = y; sy_nx = ynx;
            @(posedge clk_core); kick <= 1; @(posedge clk_core); kick <= 0;
            repeat (1999) @(posedge clk_core);
            if (check) begin
                for (i = 0; i < 512; i = i + 1) begin
                    p = ddr_pix(line_sel[y], y, (i * 45) >> 6);
                    exp = (p == 0) ? 25'd0 : {1'b1, (p * 24'h010203) & 24'hFFFFFF};
                    if (p != 0) nontrans = nontrans + 1;
                    if ((cap[i][24] !== exp[24]) || (exp[24] && cap[i][23:0] !== exp[23:0])) begin
                        errs = errs + 1;
                        if (errs <= 10)
                            $display("[M7] MISMATCH line %0d x512=%0d: got %h exp %h (sel %0d) t=%0t", y, i, cap[i], exp, line_sel[y], $time);
                    end
                end
                checked[line_sel[y]] = checked[line_sel[y]] + 1;
            end
        end
    endtask

    initial begin
        checked[0] = 0; checked[1] = 0;
        for (n = 0; n < 12; n = n + 1) list[n] = (n < 8) ? n : 92 + n;
        if (!$value$plusargs("LAT=%d", LAT)) LAT = 20;
        // MiSTer Main loading the .nvm through ioctl index 4 (bytes 0x10..0x1F)
        nv_dl = 1;
        for (nvi = 0; nvi < 16; nvi = nvi + 1) begin
            @(posedge clk_core); nv_addr <= nvi; nv_dout <= 8'h10 + nvi; nv_wr <= 1;
            @(posedge clk_core); nv_wr <= 0;
        end
        @(posedge clk_core); nv_dl = 0;
        #200 reset = 0;
        wait (dbg_scratch == 32'hA1100000);
        fr = 0;
        while (dbg_scratch[31:16] != 16'h600D && dbg_scratch[31:16] != 16'hBAD1 && dbg_scratch[31:16] != 16'hBAD3) begin
            // "vblank": the first line is requested a few times, then the visible lines.
            // Even frames sweep each line once (480i / 240p), odd frames twice (480p).
            sweep(8'd0, 8'd1, 0); sweep(8'd0, 8'd1, 0); sweep(8'd0, 8'd1, 0);
            for (n = 0; n < 12; n = n + 1) begin
                if (fr[0]) sweep(list[n], list[n], 1);
                sweep(list[n], (n == 11) ? 8'd0 : list[n + 1], 1);
            end
            fr = fr + 1;
        end
        // MiSTer Main reading the save back (upload): bytes 4..7 and 4092..4095
        nv_ul = 1;
        for (nvi = 0; nvi < 8; nvi = nvi + 1) begin
            @(posedge clk_core); nv_addr <= (nvi < 4) ? 4 + nvi : 4092 + nvi - 4;
            @(posedge clk_core); @(posedge clk_core); @(posedge clk_core);
            nv_word = (nvi < 4) ? 32'hCAFEF00D : 32'h55AA55AA;
            if (nv_din !== nv_word[(nvi % 4) * 8 +: 8]) begin
                nv_errs = nv_errs + 1;
                $display("[M7] NVRAM upload byte %0d: got %h exp %h", nv_addr, nv_din, nv_word[(nvi % 4) * 8 +: 8]);
            end
        end
        nv_ul = 0;
        $display("[M7] NVRAM: load via ioctl, CPU read/write, upload read-back: %0d errors", nv_errs);
        if (nv_errs) errs = errs + 1;
        $display("[M7] LAT=%0d dbg=%08h frames=%0d fetches=%0d checked A=%0d B=%0d opaque pixels=%0d errors=%0d",
                 LAT, dbg_scratch, fr, fetches, checked[0], checked[1], nontrans, errs);
        if (dbg_scratch[31:16] == 16'h600D && errs == 0 && checked[0] > 20 && checked[1] > 20 && nontrans > 1000)
            $display("PASS: M7 Singe overlay lines match DDR through fetch, palette and flip");
        else $display("FAIL: M7");
        $finish;
    end
    initial begin #2_000_000_000; $display("FAIL: M7 timeout dbg=%08h errs=%0d", dbg_scratch, errs); $finish; end
endmodule

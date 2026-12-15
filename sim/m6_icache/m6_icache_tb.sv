`timescale 1ns/1ps
// M6: Hazard3 executes code from DDR3 ram2 through rv32_ddr2_icache.
// DDR model: read latency +LAT=<cycles> (default 20), pseudo-random busy stalls.
module m6_icache_tb;
    reg clk_rv = 0, clk_core = 0, clk_dec = 0;
    always #12.5 clk_rv = ~clk_rv;     // 40 MHz
    always #6.25 clk_core = ~clk_core; // 80 MHz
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

    reg [63:0] mem [0:(1<<19)-1];
    integer LAT = 20;
    reg [31:0] lfsr = 32'h1;
    always @(posedge ddr2_clk) lfsr <= {lfsr[30:0], lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
    wire rnd_busy = (lfsr[2:0] == 3'd0);

    // One outstanding read burst at a time; the port is busy while it runs.
    reg        rd_act = 0;
    reg [28:0] rd_addr;
    reg  [7:0] rd_rem;
    integer    rd_wait;
    wire ddr2_busy = rd_act || rnd_busy;
    integer b;
    always @(posedge ddr2_clk) begin
        ddr2_dout_ready <= 0;
        if (!ddr2_busy && ddr2_we) begin
            for (b = 0; b < 8; b = b + 1)
                if (ddr2_be[b]) mem[ddr2_addr[18:0]][b*8 +: 8] <= ddr2_din[b*8 +: 8];
        end
        if (!ddr2_busy && ddr2_rd) begin
            rd_act <= 1; rd_addr <= ddr2_addr; rd_rem <= ddr2_burstcnt; rd_wait <= LAT;
        end
        if (rd_act) begin
            if (rd_wait > 0) rd_wait <= rd_wait - 1;
            else begin
                ddr2_dout <= mem[rd_addr[18:0]];
                ddr2_dout_ready <= 1;
                rd_addr <= rd_addr + 1;
                rd_rem <= rd_rem - 1;
                if (rd_rem == 1) rd_act <= 0;
            end
        end
    end

    wire [31:0] dbg_scratch;
    rv32_subsys #(.FW_HEX("sim/m6_icache/m6_rom.hex"), .CORE_CLK_HZ(80_000_000)) u_rv32 (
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
        .ld_playing(1'b0), .pause_cpu(1'b0), .fb_seek_hold(1'b0), .game_mod(8'd0), .ld_squelch(3'b000), .ld_dbg_op(32'd0), .ld_dbg_host(32'd0), .ch_en(2'b11),
        .video_ready(), .disc_2997(), .disc_leader(), .aud_primed(), .pcm_l(), .pcm_r(),
        .dbg_scratch(dbg_scratch));

    integer errs = 0;
    wire [23:0] ia = u_rv32.u_icache.d_addr;
    wire [63:0] iw = mem[ia[21:3]];
    always @(posedge clk_rv) if (u_rv32.iph_ddr && u_rv32.i_hready && errs < 10) begin
        if (u_rv32.i_hrdata !== (ia[2] ? iw[63:32] : iw[31:0])) begin
            errs = errs + 1;
            $display("[M6] fetch mismatch @%06h got %08h exp %08h st=%0d t=%0t", ia, u_rv32.i_hrdata,
                     ia[2] ? iw[63:32] : iw[31:0], u_rv32.u_icache.state, $time);
        end
    end
    integer cyc = 0, ifills = 0;
    always @(posedge clk_rv) begin
        cyc <= cyc + 1;
        if (u_rv32.ic_fill_done) begin ifills <= ifills + 1;
            if (ifills < 40 || ifills % 20 == 0) $display("[M6] ifill #%0d line %06h t=%0t", ifills, {u_rv32.ic_fill_addr,5'd0}, $time); end
    end
    initial begin
        if (!$value$plusargs("LAT=%d", LAT)) LAT = 20;
        #200 reset = 0;
        wait (dbg_scratch[31:16] == 16'h600D || dbg_scratch[31:16] == 16'hBAD1 || dbg_scratch[31:16] == 16'hBAD2);
        $display("[M6] LAT=%0d dbg=%08h cycles=%0d icache_fills=%0d", LAT, dbg_scratch, cyc, ifills);
        if (dbg_scratch[31:16] == 16'h600D) $display("PASS: M6 code runs from DDR3 through the I-cache");
        else $display("FAIL: M6");
        $finish;
    end
    initial begin #400_000_000; $display("FAIL: M6 timeout dbg=%08h pc=%08h", dbg_scratch, u_rv32.i_haddr); $finish; end
endmodule

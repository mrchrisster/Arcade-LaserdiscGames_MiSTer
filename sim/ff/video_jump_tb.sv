`timescale 1ns/1ps
// video_jump_tb.sv -- can the base core's MPEG-2 decoder follow a jump on every picture?
//
// Every picture is a keyframe, cut from the real disc (W x H), with its number as a 4-bit bar
// code in the top and bottom 8 rows. Pictures arrive in jump order as one spliced stream: no flush,
// no reset, no seek. With +late=1 a picture's first byte is only sent when the previous picture
// has been picked up for display, so the time from first byte to "ready" is the decode latency.
// Decoder and memory shim instances are those of sim/m2_preroll_seek_tb.sv.
`ifndef W
 `define W 176
 `define H 48
`endif
module video_jump_tb;
    localparam W = `W, H = `H, BAR = W/4;
    reg clk_core=0, clk_mem=0, clk_dec=0, dot_clk=0;
    always #6.250  clk_core = ~clk_core;
    always #5.556  clk_mem  = ~clk_mem;
    always #6.173  clk_dec  = ~clk_dec;
    always #18.519 dot_clk  = ~dot_clk;
    reg rst_n = 0;

    // --- DDR3 model with a fixed read latency (clk_mem cycles) -----------------
    integer lat = 40;
    localparam integer DDR_WORDS = 1048576;
    reg [63:0] ddr_mem [0:DDR_WORDS-1];
    wire [28:0] ddr_addr; wire [7:0] ddr_burstcnt, ddr_be; wire ddr_rd, ddr_we; wire [63:0] ddr_din;
    reg [63:0] ddr_dout = 0; reg ddr_dout_ready = 0;
    reg [28:0] qa [0:7]; reg [7:0] qc [0:7]; integer qt [0:7];
    integer qw=0, qr=0, now=0, beat=0, bi;
    wire ddr_busy = (qw - qr) >= 4;
    always @(posedge clk_mem) begin
        now = now + 1;
        ddr_dout_ready <= 0;
        if (rst_n) begin
            if (ddr_we && !ddr_busy)
                for (bi=0; bi<8; bi=bi+1) if (ddr_be[bi]) ddr_mem[ddr_addr[19:0]][bi*8 +: 8] <= ddr_din[bi*8 +: 8];
            if (qr < qw && now >= qt[qr&7]) begin
                ddr_dout <= ddr_mem[(qa[qr&7] + beat) & 20'hFFFFF];
                ddr_dout_ready <= 1;
                beat = beat + 1;
                if (beat >= qc[qr&7]) begin beat = 0; qr = qr + 1; end
            end
            if (ddr_rd && !ddr_busy) begin
                qa[qw&7] = ddr_addr; qc[qw&7] = ddr_burstcnt; qt[qw&7] = now + lat; qw = qw + 1;
            end
        end
    end

    // --- spliced elementary stream ----------------------------------------------
    reg [7:0]  es [0:2097151];
    reg [31:0] tab [0:255];          // n, then per picture: start, end, expected id
    integer tmax=40000, n, k=0, p=0, late=0, bytegap=1, gap=0;
    reg [7:0] wr_data = 0; reg wr_valid = 0; wire wr_ready;
    reg go = 0;
    real t_first [0:63], t_last [0:63], t_ready [0:63], t_pick [0:63];
    integer nready=0, npick=0;
    always @(posedge clk_core) begin
        if (wr_valid && wr_ready) wr_valid <= 0;
        if (gap > 0) gap = gap - 1;
        if (go && k < n && (!wr_valid || wr_ready) && gap == 0 && (!late || k == 0 || npick >= k)) begin
            if (p == tab[1+3*k]) t_first[k] = $realtime;
            wr_data <= es[p]; wr_valid <= 1; gap = bytegap - 1;
            p = p + 1;
            if (p == tab[2+3*k]) begin t_last[k] = $realtime; k = k + 1; end
        end
    end

    wire [7:0] dec_stream_data; wire dec_stream_valid, mpeg_busy;
    vidfeed_cdc u_cdc (.rst_n(rst_n), .wr_clk(clk_core), .wr_data(wr_data), .wr_valid(wr_valid),
        .wr_ready(wr_ready), .rd_clk(clk_dec), .rd_data(dec_stream_data), .rd_valid(dec_stream_valid),
        .rd_ready(~mpeg_busy));

    reg [3:0] reg_addr=0; reg reg_wr_en=0; reg [31:0] reg_dta_in=0;
    reg dec_pause=0, dec_vbuf_flush=0, dec_soft_flush=0, preroll_load=0; reg [5:0] preroll_cnt_in=0;
    wire preroll_active, preroll_done, mpeg_err, mpeg_sync_rst, mpeg_live; wire [5:0] dbg_preroll_cnt;
    wire [13:0] mpeg_hsz, mpeg_vsz; wire [15:0] mpeg_pickups; wire [7:0] mpeg_r, mpeg_g, mpeg_b;
    wire mpeg_pixel_en, mpeg_hs, mpeg_vs, mpeg_hb_al, mpeg_vb_al; wire [11:0] mpeg_hp_al, mpeg_vp_al;
    wire [1:0] mem_cmd; wire [21:0] mem_addr; wire [63:0] mem_dta, res_dta; wire mem_en, mem_valid, res_en, res_af;

    mpeg2video #(.CAD_SIM_SHIFT(7)) u_dec (
        .clk                    (clk_dec),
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


    // --- timing taps --------------------------------------------------------------
    reg ov_q=0; reg [15:0] pk_q=0; integer errs=0, bad=0;
    always @(posedge clk_dec) begin
        if (mpeg_err === 1) errs = errs + 1;
        ov_q <= (u_dec.output_frame_valid === 1);
        if (rst_n && u_dec.output_frame_valid === 1 && !ov_q) begin
            t_ready[nready] = $realtime; nready = nready + 1;
            $display("%8.1f us  ready %0d (sent %0d)", $realtime/1000, nready, k); $fflush;
        end
        pk_q <= mpeg_pickups;
        if (rst_n && mpeg_pickups !== pk_q && mpeg_pickups !== 16'bx && mpeg_pickups != 0) begin
            t_pick[npick] = $realtime; npick = npick + 1;
            $display("%8.1f us  picked %0d", $realtime/1000, npick); $fflush;
        end
    end

    // --- what the screen shows: bar code in the top and bottom rows ----------------------
    reg [3:0] top, bot; reg vs_q=0; integer nshown=0, last=-1, rasters=0; integer shown [0:255];
    always @(posedge dot_clk) if (rst_n) begin
        if (mpeg_pixel_en === 1) begin
            if (mpeg_vp_al == 3)  if (mpeg_hp_al % BAR == BAR/2) top[3 - mpeg_hp_al/BAR] = mpeg_g > 128;
            if (mpeg_vp_al == H-4) if (mpeg_hp_al % BAR == BAR/2) bot[3 - mpeg_hp_al/BAR] = mpeg_g > 128;
        end
        vs_q <= mpeg_vs;
        if (mpeg_vs === 1 && !vs_q) begin
            rasters = rasters + 1;
            if (npick > 0 && rasters > 1) begin
                if (top !== bot) begin bad = bad + 1; $display("TORN raster %0d: top %0d bottom %0d", rasters, top, bot); end
                else if (top !== last) begin shown[nshown] = top; nshown = nshown + 1; last = top; $display("%8.1f us  screen shows %0d", $realtime/1000, top); end
            end
        end
    end

    task wreg(input [3:0] a, input [31:0] d);
        begin @(posedge clk_dec); reg_addr<=a; reg_dta_in<=d; reg_wr_en<=1; @(posedge clk_dec); reg_wr_en<=0; end
    endtask
    string name; integer i, j; real a, worst;
    initial begin
        for (i=0;i<DDR_WORDS;i=i+1) ddr_mem[i] = {8{8'd128}};
        fork forever begin #500_000; $display("t=%0d us, sent %0d, byte %0d, busy %b, vld state %h", $rtoi($realtime/1000), k, p, mpeg_busy, u_dec.vld.state); $fflush; end join_none
        if (!$value$plusargs("late=%d", late)) late = 0;
        if (!$value$plusargs("tmax=%d", tmax)) tmax = 40000;
        if (!$value$plusargs("lat=%d", lat)) lat = 40;
        if (!$value$plusargs("bytegap=%d", bytegap)) bytegap = 1;
        if (!$value$plusargs("name=%s", name)) name = "jump";
        $readmemh({name, "_es.hex"}, es);
        $readmemh({name, "_tab.hex"}, tab);
        n = tab[0];
        repeat (32) @(posedge clk_core); rst_n <= 1;
        wait (mpeg_sync_rst === 1); repeat (10) @(posedge clk_dec);
        wreg(1, (W<<16) | (W+43));       wreg(2, ((W+8)<<16) | (W+24));
        wreg(3, (H<<16) | (H+7));        wreg(4, ((H+2)<<16) | (H+4));
        wreg(5, 32'd0); wreg(4'hb, {21'b0, 11'b1_00000_1_000_0});
        go = 1;
        fork : run
            begin wait (npick >= n - (late ? 0 : 1)); i = rasters; wait (rasters >= i + 4); disable run; end
            begin #(tmax*1000.0); $display("TIMEOUT: sent %0d ready %0d shown %0d of %0d", k, npick, nshown, n); bad = bad + 1; disable run; end
        join
        worst = 0;
        for (i=0;i<npick && i<n;i=i+1) begin
            a = (t_ready[i]-t_first[i])/1000; if (i>0 && a>worst) worst = a;
            $display("pic %2d id %2d bytes %6d  first byte %8.1f  last %8.1f  ready %8.1f  picked %8.1f us  (first->ready %6.1f)", i, tab[3+3*i],
                tab[2+3*i]-tab[1+3*i], t_first[i]/1000, t_last[i]/1000, t_ready[i]/1000, t_pick[i]/1000, a);
        end
        for (i=0;i<nshown;i=i+1) if (shown[i] != tab[3+3*i]) begin bad = bad + 1; $display("shown[%0d]=%0d, expected %0d", i, shown[i], tab[3+3*i]); end
        if (nshown < n-1) bad = bad + 1;
        if (errs) $display("decoder errors: %0d", errs);
        if (bad==0 && errs==0) $display("PASS video_jump: %0d pictures in jump order, worst first byte to ready %0.1f us", nshown, worst);
        else $display("FAIL video_jump: bad=%0d errs=%0d shown=%0d", bad, errs, nshown);
        $finish;
    end
endmodule

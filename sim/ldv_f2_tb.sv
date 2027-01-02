// The LD-V1000's own firmware (real ROM, not in the repository; see run_ldv_f2_sim.py) against a host
// that exchanges bytes exactly as Astron Belt's NMI does (0FAD-0FD6): hold a byte until READY (b7)
// drops, then write FF, then wait for READY before the next byte. Sends FD, waits for PLAY (E4), then
// CD, F2 and a search for frame 328, the bytes the game sends at its first F2 (hardware trace).
//   +ACK=0|1  ldv_f2_ack       +MS=n  simulated time limit
//   +SPIN=ms  disc spin-up time
//   +SEQ=file  instead: one host byte per field with no handshake (Badlands); 1xx = send FF until the status is xx
`timescale 1ns/1ps
module dpram_dc #(parameter init_file=" ", parameter widthad_a=8, parameter width_a=8,
                  parameter outdata_reg_a="UNREGISTERED", parameter outdata_reg_b="UNREGISTERED") (
    input  [widthad_a-1:0] address_a, address_b, input clock_a, clock_b,
    input  [width_a-1:0] data_a, data_b, input wren_a, wren_b,
    output reg [width_a-1:0] q_a, q_b);
    reg [width_a-1:0] mem [0:(1<<widthad_a)-1];
    integer i; initial for (i=0;i<(1<<widthad_a);i=i+1) mem[i] = 0;
    always @(posedge clock_a) begin q_a <= mem[address_a]; if (wren_a) mem[address_a] <= data_a; end
    always @(posedge clock_b) begin q_b <= mem[address_b]; if (wren_b) mem[address_b] <= data_b; end
endmodule

module ldv_f2_tb;
    import chip_pool_pkg::*;
    localparam HZ = 5_000_000;
    reg clk = 0;  always #100 clk = ~clk;
    reg reset_n = 0, ack;
    integer ms = 0, ms_end;
    reg [7:0] player [0:8191];
    string fl;
    reg dl = 0, dlw = 0; reg [24:0] dla = 0; reg [7:0] dld = 0;

    // ---- host: Astron.sv's exchange + the game's NMI ----
    reg  [7:0] script [0:8];
    initial begin
        script[0] = 8'hFD; script[1] = 8'hCD; script[2] = 8'hF2; script[3] = 8'h3F; script[4] = 8'h3F;
        script[5] = 8'h4F; script[6] = 8'h8F; script[7] = 8'h9F; script[8] = 8'hF7;
    end
    wire [7:0] status; wire cstb;
    reg  [7:0] latch = 8'hFF, st = 0;
    reg        cq = 1, cmd_stb = 0, held = 0;
    reg  [5:0] x = 0;
    integer    n = 0, polls = 0, worst = 0, worst_n = 0;
    wire       go = (n == 0) ? (st == 8'hFC) : (n == 1) ? (st == 8'hE4) : 1'b1;
    reg  [8:0] seq [0:1023];  reg use_seq = 0;  integer sn = 0, wt = 0;  reg [16:0] fl_q = 0;
    always @(posedge clk) begin
        cmd_stb <= 0;
        if (reset_n && use_seq) begin
            cq <= cstb;
            if (cq & ~cstb) begin
                cmd_stb <= 1; st <= status; x <= 6'd63;
                if (status !== st) $display("%6d ms      status %02x  disc %0d", ms, status, frame);
            end else if (x != 0) begin                                   // the NMI writes the next byte ~30 us after the strobe
                x <= x - 1;
                if (x == 1) begin
                    wt <= 0;
                    if (sn < 1023 && seq[sn] === 9'hx) begin latch <= 8'hFF; n <= 99; end
                    else if (seq[sn][8]) begin latch <= 8'hFF; wt <= wt + 1; if (st == seq[sn][7:0]) begin sn <= sn + 1; $display("%6d ms  -- got %02x, step %0d", ms, st, sn); end end
                    else begin latch <= seq[sn]; sn <= sn + 1; if (seq[sn] != 9'h0FF) $display("%6d ms  host %02x  disc %0d", ms, seq[sn][7:0], frame); end
                end
            end
        end else if (reset_n) begin
            cq <= cstb;
            if (cq & ~cstb) begin cmd_stb <= 1; x <= 6'd5; end          // 1 us, as Astron's 40 clocks less a little
            else if (x != 0) begin
                x <= x - 1;
                if (x == 1) begin
                    if (status !== st) $display("%6d ms      status %02x", ms, status);
                    st <= status;
                    if (held) begin
                        polls <= polls + 1;
                        if (polls + 1 > worst) begin worst <= polls + 1; worst_n <= n; end
                        if (!status[7]) begin latch <= 8'hFF; held <= 0; n <= n + 1; end
                    end else if (status[7] && n <= 8 && go) begin
                        $display("%6d ms  host %02x", ms, script[n]);
                        latch <= script[n]; held <= 1; polls <= 0;
                    end
                end
            end
        end
    end

    z80_i_t pi; z80_o_t po; wire prst; wire [16:0] frame; wire playing, srch; wire [16:0] tgt;
    wire [31:0] dop; reg [7:0] opn = 0; integer hit = 0;
    ldp_top #(.CLK_HZ(HZ), .LDV_FILM_PHASE(4'd2), .LDV_VSYNC_GATE(1'b1), .LDV_LIVE_CMD(1'b1),
              .LDV_SEEK_FAST(10'd340)) ldp (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset_n), .player_sel(4'd0), .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0),
        .pr8210_555(1'b0), .cmd_stb(cmd_stb), .cmd_byte(latch), .blip(1'b0),
        .status(status), .status_strobe(), .command_strobe(cstb), .ready_n(), .frame_valid(), .tx_valid(), .tx_byte(),
        .tx_pop(1'b0), .search_cmd_o(srch), .seek_target_o(tgt), .play_end_o(), .curr_frame(frame),
        .playing(playing), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd3), .stop_tail_frames(4'd0),
        .clip_end_frame(17'd0), .disc_2997(1'b1), .park_frame(17'd151), .status_rd(1'b0),
        .disc_moving(), .spd_q4(), .adv_cnt(), .audio_en(), .dbg_seek_frame(), .dbg_end_frame(), .dbg_flags(),
        .txt_we(), .txt_line(), .txt_col(), .txt_glyph(), .txt_on(), .txt_x(), .txt_y(), .ldv_squelch(sq),
        .ldv_fw_en(1'b1), .cmd_oe(!use_seq || !cstb), .ldv_f2_ack(ack && !use_seq), .ldv_spin_ms(spin), .ldv_f2_mode(1'b0), .ldv_fw(), .dbg_op(dop), .dbg_host(),
        .ioctl_download(dl), .ioctl_index(8'd5), .ioctl_addr(dla), .ioctl_dout(dld), .ioctl_wr(dlw),
        .z80_i(pi), .z80_o(po), .z80_rst_n(prst));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zp (.RESET_n(prst & reset_n), .CLK(clk), .CEN(pi.ce), .WAIT_n(1'b1),
        .INT_n(pi.int_n), .NMI_n(pi.nmi_n), .BUSRQ_n(1'b1), .M1_n(po.m1_n), .MREQ_n(po.mreq_n), .IORQ_n(po.iorq_n),
        .RD_n(po.rd_n), .WR_n(po.wr_n), .RFSH_n(po.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(po.a), .DI(pi.di), .DO(po.dout));
    always @(posedge clk) if (reset_n && dop[31:24] !== opn) begin
        opn <= dop[31:24];
        $display("%6d ms          transport op %0d arg %0d", ms, dop[20:17], dop[16:0]);
        if (dop[20:17] == 4'd1 && dop[16:0] == 17'd328) hit <= 1;       // OP_SEARCH 328
    end

    integer spin = 0; wire [2:0] sq; reg [2:0] sq_q = 0;
    always @(posedge clk) if (reset_n && sq !== sq_q) begin sq_q <= sq; $display("%6d ms          squelch video %b audio %b", ms, sq[2], sq[1:0]); end
    integer i, stop = 0;
    initial begin
        if (!$value$plusargs("ACK=%b", ack)) ack = 1;
        if (!$value$plusargs("MS=%d", ms_end)) ms_end = 9000;
        void'($value$plusargs("PLAYER=%s", fl)); $readmemh(fl, player);
        if ($value$plusargs("SEQ=%s", fl)) begin use_seq = 1; $readmemh(fl, seq); end
        void'($value$plusargs("SPIN=%d", spin));
        repeat (20) @(posedge clk);
        dl = 1;
        for (i = 0; i < 8192; i = i + 1) begin
            @(negedge clk); dla = i; dld = player[i]; dlw = 1; @(negedge clk); dlw = 0;
        end
        @(negedge clk); dl = 0; repeat (20) @(posedge clk); reset_n = 1;
        for (ms = 0; ms < ms_end && !stop; ms = ms + 1) begin
            repeat (HZ / 1000) @(posedge clk);
            if (n > 8 && st == 8'hD0) stop = 1;                          // search finished
            if (use_seq && n == 99) stop = 1;
            if (held && polls > 120) stop = 1;                           // two seconds without an answer
        end
        if (use_seq) begin $display("SEQ %s at %0d ms, step %0d, disc %0d", n == 99 ? "DONE" : "STUCK", ms, sn, frame); $finish; end
        $display("RESULT ack=%0d at %0d ms: %0d of 9 bytes taken, longest hold %0d fields (byte %0d), search 328 %s, status %02x",
                 ack, ms, n, worst, worst_n, hit ? "issued" : "not issued", st);
        if (n > 8 && hit && st == 8'hD0) $display("PASS");
        else if (n == 2 && held && polls > 120) $display("HANG AT F2");
        else $display("FAIL");
        $finish;
    end
endmodule

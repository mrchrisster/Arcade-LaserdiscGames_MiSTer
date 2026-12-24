// Goal To Go on the Cliff Hanger board with the real program, CPU core and PR-8210 player: the disc comes up to speed, the
// side is recognised, the title film is searched and played. The self test is skipped (12 s). See sim/run_gtg_sim.py.
`timescale 1ns/1ps
module gtg_tb;
    import chip_pool_pkg::*;
    parameter HZ = 8_000_000, SIDE2 = 0;
    reg clk = 0;  always #62.5 clk = ~clk;
    reg reset = 0;  reg [7:0] prog [0:65535], m [0:16383], v [0:16383];
    wire [15:0] ra;  reg [7:0] rq;  always @(posedge clk) rq <= prog[ra];
    ram_i_t ri, vi;  ram_o_t ro, vo;  ldp_i_t li;  ldp_o_t lo;  z80w_i_t zi;  z80w_o_t zo;
    always @(posedge clk) begin ro.a_q <= m[ri.a_addr]; if (ri.a_we) m[ri.a_addr] <= ri.a_din; ro.b_q <= m[ri.b_addr];
                                vo.a_q <= v[vi.a_addr]; if (vi.a_we) v[vi.a_addr] <= vi.a_din; vo.b_q <= v[vi.b_addr]; end
    CliffHanger #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .p1(8'd0), .cab(4'd0), .dsw(40'hFF1FFFFFFF), .sound_l(), .sound_r(), .rom_addr(ra), .rom_data(rq),
        .ioctl_addr(25'd0), .ioctl_data(8'd0), .ioctl_wr(1'b0), .ioctl_index(8'd0), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd3),
        .disc_2997(1'b1), .is_gtg(1'b1), .disc_side2(SIDE2 != 0), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .dbg_led(),
        .ovl_hpos(16'd600), .ovl_vpos(16'd0), .ovl_hraw(16'd600), .ovl_y192(16'd0), .ovl_y_in(1'b1), .ovl_ce_pix(1'b0), .ovl_color(), .ovl_opaque(),
        .nv_download(1'b0), .nv_wr(1'b0), .nv_addr(11'd0), .nv_din(8'd0), .nv_q(), .nv_request(),
        .z80w_0_i(zi), .z80w_0_o(zo), .ldp_0_i(li), .ldp_0_o(lo), .ram0_i(ri), .ram0_o(ro), .ram1_i(vi), .ram1_o(vo));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zg (.RESET_n(reset), .CLK(clk), .CEN(zi.ce), .WAIT_n(zi.wait_n),
        .INT_n(zi.int_n), .NMI_n(zi.nmi_n), .BUSRQ_n(1'b1), .M1_n(zo.m1_n), .MREQ_n(zo.mreq_n), .IORQ_n(zo.iorq_n),
        .RD_n(zo.rd_n), .WR_n(zo.wr_n), .RFSH_n(zo.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(zo.a), .DI(zi.di), .DO(zo.dout));
    wire act;  wire [3:0] op;  wire [16:0] arg;  wire [2:0] mode;  wire fv, sc, pl;  wire [16:0] cf;
    ldp_pr8210 #(.CLK_HZ(HZ)) pr (.clk(clk), .reset_n(reset), .pause(1'b0), .sel(1'b1), .alt_bit(1'b0), .blip(li.blip), .word_in_stb(1'b0), .word_in(8'd0),
        .cmd_action(act), .cmd_op(op), .cmd_arg(arg), .mode(mode), .frame_valid(fv), .dbg_word());
    ldp_transport #(.CLK_HZ(HZ)) tr (.clk(clk), .reset_n(reset), .pause(1'b0), .disc_hold(1'b0), .cmd_action(act), .cmd_op(op), .cmd_arg(arg), .mode(mode),
        .post_seek_frames(4'd3), .disc_2997(1'b1), .park_frame(17'd0), .curr_frame(cf), .playing(pl), .search_cmd_o(sc), .stop_tail_frames('0), .clip_end_frame('0));
    always_comb begin lo = '0; lo.frame_valid = fv; lo.curr_frame = cf; lo.playing = pl; lo.search_cmd = sc; end
    real t;  integer nsearch = 0, pb = 0;  reg [7:0] sq = 0;  reg wq = 1, srch = 0, ok = 0;
    always @(posedge clk) if (reset) begin
        t = $realtime / 1.0e9;  wq <= m['h126][1];  sq <= m['h1F0];
        if (act) $display("%7.2f  player: op %0d arg %0d, disc at %0d", t, op, arg, cf);
        if (sc) begin srch = 1; $display("%7.2f  search landed on %0d", t, arg); end
        if (sq != m['h1F0]) $display("%7.2f  disc side %0d recognised", t, m['h1F0]);
        if (!m['h126][1] && wq) begin pb = pb + 1; if (pb == 1) $display("%7.2f  picture number accepted, disc at %0d", t, cf); end
    end
    initial begin
        $readmemh("prog.hex", prog); for (int i = 0; i < 16384; i++) begin m[i] = 0; v[i] = 0; end
        // $000B: straight to $0635 (end of the self test), then to $012B (start)
        prog['h00B] = 8'hC3; prog['h00C] = 8'hBD; prog['h00D] = 8'h05;  prog['h5C4] = 8'hC3; prog['h5C5] = 8'h2B; prog['h5C6] = 8'h01;
        repeat (20) @(posedge clk); reset = 1;
        repeat (110) begin repeat (HZ / 10) @(posedge clk); if (srch && mode == 3'd2 && cf > 17'd8) begin ok = 1; break; end end
        if (ok && m['h1F0] == (SIDE2 ? 2 : 1) && cf < 17'd200) $display("PASS title film playing at %0d", cf); else $display("FAIL side %0d mode %0d disc at %0d wait %0d", m['h1F0], mode, cf, m['h126][1]);
        $finish;
    end
endmodule

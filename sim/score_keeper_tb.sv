// rtl/score_keeper.sv on each board that uses it (`define RB, BG, BL, GP or CO), with the real program (Cobra Command: a short
// 8088 program that starts the way the real one does). The player only says yes. See sim/run_score_keeper_sim.py.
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
`ifdef GP
module gpw_sound #(parameter CLK_HZ=0)(input clk, reset_n, da01_wr, dac_wr, ign_clr, gear_evt, input [7:0] wr_data, input gear_low,
    output rd_req, output [17:1] rd_addr, input rd_valid, input [15:0] rd_data, output signed [15:0] sound); assign sound = 0; assign rd_req = 0; endmodule
`endif
`ifdef BG
`define RB
`endif
module score_keeper_tb;
    import chip_pool_pkg::*;
`ifdef BG
    localparam HZ = 12_000_000, N = 57, W = 'h233, XA = -1;
`elsif RB
    localparam HZ = 12_000_000, N = 50, W = 'h270, XA = 'hB2;
`elsif BL
    localparam HZ = 14_318_184, N = 128, W = 'h120, XA = -1;
`elsif GP
    localparam HZ = 20_000_000, N = 594, W = 'h1800, XA = -1;
`else
    localparam HZ = 80_000_000, N = 50, W = 'h140, XA = 'h13A;
`endif
`ifdef BG
    localparam BEGA = 1'b1;
    wire [7:0] ID = dut.u_scores.ID2;
`else
    localparam BEGA = 1'b0;
    wire [7:0] ID = dut.u_scores.ID;
`endif
    reg clk = 0;  always #10 clk = ~clk;
    reg reset = 0, nvd = 0, nvw = 0;  reg [11:0] nva = 0;  reg [7:0] nvi = 0;  wire [7:0] nvq;  wire req;
    reg [7:0] prog [0:65535], file [0:1023], defs [0:1023], m [0:16383];
    wire [15:0] ra;  reg [7:0] rq;  always @(posedge clk) rq <= prog[ra];
    ram_i_t ri;  ram_o_t ro;                 // the RAM with the table
    always @(posedge clk) begin ro.a_q <= m[ri.a_addr]; if (ri.a_we) m[ri.a_addr] <= ri.a_din; ro.b_q <= m[ri.b_addr]; end
    ram_i_t oi [0:3];  ram_o_t oo [0:3];     // the others
    reg [7:0] o0 [0:16383], o1 [0:16383], o2 [0:16383], o3 [0:16383];
    always @(posedge clk) begin
        oo[0].a_q <= o0[oi[0].a_addr]; oo[0].b_q <= o0[oi[0].b_addr]; if (oi[0].a_we) o0[oi[0].a_addr] <= oi[0].a_din;
        oo[1].a_q <= o1[oi[1].a_addr]; oo[1].b_q <= o1[oi[1].b_addr]; if (oi[1].a_we) o1[oi[1].a_addr] <= oi[1].a_din;
        oo[2].a_q <= o2[oi[2].a_addr]; oo[2].b_q <= o2[oi[2].b_addr]; if (oi[2].a_we) o2[oi[2].a_addr] <= oi[2].a_din;
        oo[3].a_q <= o3[oi[3].a_addr]; oo[3].b_q <= o3[oi[3].b_addr]; if (oi[3].a_we) o3[oi[3].a_addr] <= oi[3].a_din;
    end
    ldp_i_t li;  ldp_o_t lo;  reg stb = 1, vb = 0;
    reg txv = 0;
    always_comb begin lo = '0; lo.status = 8'hFC; lo.status_strobe = stb; lo.command_strobe = 1'b1; lo.tx_valid = txv; lo.tx_byte = 8'h0A; end
    always @(posedge clk) if (!reset || li.tx_pop) txv <= 0; else if (li.cmd_stb) txv <= 1;         // the LDP-1000 says 0A to every byte
    localparam FIELD = HZ / 60 / 6;                                                                  // short fields, for speed
    always begin repeat (FIELD - 400) @(posedge clk); stb = 0; vb = 1; repeat (400) @(posedge clk); stb = 1; vb = 0; end
`ifdef RB
    chip_pool_pkg::m6502_i_t c0i, c1i;  chip_pool_pkg::m6502_o_t c0o, c1o;    // both processors are in the core's chip pool
    cpu6502 u_main (.clk(clk), .reset_n(c0i.reset_n), .ce(c0i.ce), .irq_n(c0i.irq_n), .nmi_n(c0i.nmi_n), .di(c0i.di), .a(c0o.a), .dout(c0o.dout), .we(c0o.we), .sync(), .dbg());
    cpu6502 u_snd  (.clk(clk), .reset_n(c1i.reset_n), .ce(c1i.ce), .irq_n(c1i.irq_n), .nmi_n(c1i.nmi_n), .di(c1i.di), .a(c1o.a), .dout(c1o.dout), .we(c1o.we), .sync(), .dbg());
    RoadBlaster #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .bega(BEGA), .p1(7'd0), .cab(4'd0), .dsw(16'hFFFF), .sound_l(), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(), .gfx_data(8'd0), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1),
        .disc_leader(17'd0), .vblank(vb), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(16'd600), .ovl_vpos(16'd0),
        .ovl_vnext(16'd0), .ovl_rgb(), .ovl_opaque(), .dbg_led(), .ldp_0_i(li), .ldp_0_o(lo), .cpu_0_i(c0i), .cpu_0_o(c0o), .cpu_1_i(c1i), .cpu_1_o(c1o), .ay_0_i(), .ay_0_o('0), .jt49_0_i(), .jt49_0_o('0),
        .nv_download(nvd), .nv_wr(nvw), .nv_addr(nva[9:0]), .nv_din(nvi), .nv_q(nvq), .nv_request(req),
        .ram0_i(ri), .ram0_o(ro), .ram1_i(oi[0]), .ram1_o(oo[0]), .ram2_i(oi[1]), .ram2_o(oo[1]));
    wire [15:0] pc = dut.ma;
`elsif BL
    Badlands #(.CLK_HZ(HZ), .P_ADDR(7'd1), .P_DATA(7'd4)) dut (.reset(reset), .clk_sys(clk), .ctl(6'd0), .dsw(16'h7EFF), .sound_l(), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(), .gfx_data(8'd0), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1),
        .disc_leader(17'd0), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(16'd600), .ovl_vpos(16'd0),
        .ovl_vnext(16'd0), .ovl_rgb(), .ovl_opaque(), .dbg_led(), .ldp_0_i(li), .ldp_0_o(lo), .sn76489_0_i(), .sn76489_0_o('1),
        .nv_download(nvd), .nv_wr(nvw), .nv_addr(nva[9:0]), .nv_din(nvi), .nv_q(nvq), .nv_request(req),
        .ram0_i(oi[0]), .ram0_o(oo[0]), .ram1_i(ri), .ram1_o(ro));
    always @(posedge clk) if (dut.u_cpu.pc == 16'hFBB9 && dut.u_cpu.y > 16'd100 && dut.e_fall === 1'b0) dut.u_cpu.y = 16'd100;   // shorter self test
    wire [15:0] pc = dut.a;
`elsif GP
    z80w_i_t zi;  z80w_o_t zo;
    GPWorld #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .p1(8'd0), .cab(4'd0), .service(1'b0), .dsw(16'hFFFF), .ana_l(16'd0), .ana_r(16'd0),
        .steer_sens(2'd0), .sound_l(), .sound_r(), .rom_addr(ra), .rom_data(rq), .chr_rom_a(), .chr_rom_q(8'd0), .spr_eng_A(11'd0), .spr_x(), .spr_vofs(), .spx(8'd0),
        .snd_rd_req(), .snd_rd_addr(), .snd_rd_valid(1'b0), .snd_rd_data(16'd0), .pause(1'b0),
        .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(),
        .ld_playing_o(), .ovl_hraw(16'd600), .ovl_vpos(16'd0), .ovl_ce_pix(1'b0), .ovl_rgb(), .ovl_opaque(), .dbg_led(),
        .nv_download(nvd), .nv_wr(nvw), .nv_addr(nva[9:0]), .nv_din(nvi), .nv_q(nvq), .nv_request(req),
        .z80w_0_i(zi), .z80w_0_o(zo), .ldp_0_i(li), .ldp_0_o(lo), .ram0_i(ri), .ram0_o(ro), .ram1_i(oi[0]), .ram1_o(oo[0]),
        .ram2_i(oi[1]), .ram2_o(oo[1]), .ram3_i(oi[2]), .ram3_o(oo[2]), .ram4_i(oi[3]), .ram4_o(oo[3]));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zg (.RESET_n(reset), .CLK(clk), .CEN(zi.ce), .WAIT_n(zi.wait_n),
        .INT_n(zi.int_n), .NMI_n(zi.nmi_n), .BUSRQ_n(1'b1), .M1_n(zo.m1_n), .MREQ_n(zo.mreq_n), .IORQ_n(zo.iorq_n),
        .RD_n(zo.rd_n), .WR_n(zo.wr_n), .RFSH_n(zo.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(zo.a), .DI(zi.di), .DO(zo.dout));
    wire [15:0] pc = zo.a;
`else
    reg pause = 0;
    chip_pool_pkg::mcl88_i_t ci;  chip_pool_pkg::mcl88_o_t co;
    mcl88 cpu (.core_clk(clk), .fast(1'b0), .i(ci), .o(co));
    Mach3 #(.CLK_HZ(HZ)) dut (.pause(pause), .core_clk(clk), .reset_n(reset), .in1(8'h11), .in4(8'd0), .dsw(8'd0), .track_h(8'hFF), .track_v(8'hFF),
        .ioctl_addr(25'd0), .ioctl_data(8'd0), .ioctl_wr(1'b0), .ioctl_index(8'd0), .rom_addr(ra), .rom_data(rq), .ld_blip(), .ld_cmd_stb(),
        .ld_cmd_byte(), .ld_frame(17'd0), .ld_video_active(1'b1), .ld_overlay_en(), .bg_priority(), .spritebank(), .video_en(), .tgt_addr(),
        .tgt_data(8'd0), .tgt_start(1'b0), .tgt_bank(1'b0), .snd_data(), .snd_stb(), .vram_rd_a(12'd0), .vram_rd_d(), .chram_rd_a(12'd0),
        .chram_rd_d(), .spram_rd_a(8'd0), .spram_rd_d(), .pal_we(), .pal_wa(), .pal_wd(), .vblank(1'b0), .dbg_addr(), .dbg_type(), .dbg_halt(),
        .is_cobra(1'b1), .nv_download(nvd), .nv_wr(nvw), .nv_addr(nva), .nv_din(nvi), .nv_q(nvq), .nv_request(req),
        .mcl88_0_i(ci), .mcl88_0_o(co), .ram0_i(ri), .ram0_o(ro), .ram1_i(oi[0]), .ram1_o(oo[0]), .ram2_i(oi[1]), .ram2_o(oo[1]),
        .ram3_i(oi[2]), .ram3_o(oo[2]));
    wire [15:0] pc = dut.a;
`endif
    defparam dut.u_scores.QUIET = 28'd3000;

    integer i, bad, errs = 0, nreq = 0, moved, holds = 0, hmax = 0, hc = 0;  reg [15:0] pcq;  reg [7:0] s, x;  reg hq = 0;
    always @(posedge clk) begin
        if (req) nreq = nreq + 1;  if (pc != pcq) moved = moved + 1;  pcq <= pc;
        hq <= dut.sk_hold;  if (dut.sk_hold) hc = hc + 1; else begin if (hc > hmax) hmax = hc; hc = 0; end  if (dut.sk_hold & ~hq) holds = holds + 1;
    end
    task check(input ok, input [40*8:1] what); begin if (!ok) errs = errs + 1; $display("%s %0s", ok ? "ok  " : "FAIL", what); end endtask
    task load(input integer flip); begin
        s = 0; nvd = 1; @(posedge clk);
        for (i = 0; i < N + 4; i = i + 1) begin
            x = (i < N) ? file[i] : (i == N) ? "H" : (i == N+1) ? "S" : (i == N+2) ? ID : s;  if (i < N) s = s + x;
            if (i == flip) x = x ^ 8'h10;
            @(posedge clk); nva <= i; nvi <= x; nvw <= 1; @(posedge clk); nvw <= 0;
        end @(posedge clk); nvd = 0; end endtask
    task boot; begin
        repeat (30) @(posedge clk); holds = 0; reset = 1; i = 0;
        while (holds == 0 && i < 4_000_000) begin @(posedge clk); i = i + 1; end
        if (holds == 0) begin $display("FAIL never got to the defaults, pc %04h", pc); $finish; end
        while (dut.sk_hold) @(posedge clk);
        $display("     defaults written after %0d clocks", i); end endtask
    task table_is(input integer which, input [40*8:1] what); begin
        bad = 0; for (i = 0; i < N; i = i + 1) if (m[W+i] !== (which ? defs[i] : file[i])) begin if (bad < 4) $display("     %0d: %02h not %02h", i, m[W+i], which ? defs[i] : file[i]); bad = bad + 1; end
        if (XA >= 0) if ({m[XA+1], m[XA]} !== (which ? {defs[8], defs[9]} : {file[8], file[9]})) begin $display("     best %02h%02h", m[XA+1], m[XA]); bad = bad + 1; end
        check(bad == 0, what); end endtask
    task runs(input [40*8:1] what); begin moved = 0; repeat (20000) @(posedge clk); check(moved > 200, what); end endtask
    initial begin
        $readmemh("prog.hex", prog); $readmemh("file.hex", file); $readmemh("defs.hex", defs);
        for (i = 0; i < 16384; i = i + 1) begin m[i] = 8'h5A; o0[i] = 0; o1[i] = 0; o2[i] = 0; o3[i] = 0; end
        boot;            table_is(1, "no file: the program's own table");           runs("program goes on");
        check(nreq == 0, "nothing to save yet");
        reset = 0; load(-1); boot; table_is(0, "saved file is in the table");       runs("program goes on");
        for (i = 0; i < N; i = i + 1) begin file[i] = file[i] + 8'd3; m[W+i] = file[i]; end        // a new score
        if (XA >= 0) begin m[XA] = file[9]; m[XA+1] = file[8]; end
        nreq = 0; force dut.sk_touch = 1'b1; @(posedge clk); @(posedge clk); release dut.sk_touch;
        i = 0; while (nreq == 0 && i < 400000) begin @(posedge clk); i = i + 1; end
        check(nreq == 1, "save asked for once");                                    runs("program goes on");
        s = 0; bad = 0;                                                             // what MiSTer reads back
        for (i = 0; i < N + 4; i = i + 1) begin nva = i; repeat (3) @(posedge clk); x = (i < N) ? file[i] : (i == N) ? "H" : (i == N+1) ? "S" : (i == N+2) ? ID : s;
            if (nvq !== x) bad = bad + 1; if (i < N) s = s + x; end
        check(bad == 0, "file read back");
        reset = 0; boot; table_is(0, "new score survives a reset");
        reset = 0; load(5); boot; table_is(1, "damaged file is ignored");           runs("program goes on");
`ifdef CO
        begin : pausing                                                             // the program counts at 1202: no step lost or done twice
            integer n, steps, skips, inp; reg [7:0] last; steps = 0; skips = 0; inp = 0; last = m['h202];
            fork : w
                forever begin @(posedge clk); if (ri.a_we && ri.a_addr == 'h202) begin
                    if (ri.a_din !== last + 8'd1) skips = skips + 1; last = ri.a_din; steps = steps + 1; if (pause) inp = inp + 1; end end
                begin for (n = 0; n < 400; n = n + 1) begin repeat ($urandom_range(1, 900)) @(posedge clk); pause <= 1; repeat ($urandom_range(1, 900)) @(posedge clk); pause <= 0; end
                      disable w; end
            join
            check(steps > 150 && skips == 0, "400 pauses: the count goes on without a gap"); $display("     %0d steps", steps);
            pause <= 1; repeat (200) @(posedge clk); moved = 0; repeat (20000) @(posedge clk); check(moved == 0, "stands still while paused");
            pause <= 0; runs("program goes on");
        end
`endif
        $display("END errors %0d, longest hold %0d clocks", errs, hmax); $finish;
    end
endmodule

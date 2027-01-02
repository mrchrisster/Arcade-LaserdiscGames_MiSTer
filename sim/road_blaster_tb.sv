// Road Blaster on its real program, with the shared laserdisc player. The clock is slowed to 12 MHz so
// seconds of game time finish; the renderer needs 80 MHz per line, so it is checked on frozen pictures.
`timescale 1ns/1ns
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
module road_blaster_tb;
    localparam HZ = 12_000_000;
    reg bega = 0;  initial bega = $test$plusargs("BEGA");
    reg clk = 0;  always #42 clk = ~clk;
    reg reset = 0, pause = 0, vblank = 0;
    reg [6:0] p1 = 0;  reg [3:0] cab = 0;
    reg [15:0] hraw = 600, vpos = 0, vnext = 0;
    wire [23:0] rgb;  wire op;
    wire [15:0] ra, ga;  reg [7:0] rq, gq;
    reg [7:0] prog [0:65535], gfx [0:65535];
    always @(posedge clk) begin rq <= prog[ra]; gq <= gfx[ga]; end
    chip_pool_pkg::ldp_i_t li; chip_pool_pkg::ldp_o_t lo; chip_pool_pkg::ay_i_t ai; chip_pool_pkg::ay_o_t ao;
    chip_pool_pkg::jt49_i_t ji; chip_pool_pkg::jt49_o_t jo; chip_pool_pkg::ram_i_t r0i, r1i, r2i; chip_pool_pkg::ram_o_t r0o, r1o, r2o;
    chip_pool_pkg::z80_i_t zi;
    reg [7:0] m0 [0:16383], m1 [0:4095], m2 [0:2047];
    always @(posedge clk) begin
        r0o.a_q <= m0[r0i.a_addr]; if (r0i.a_we) m0[r0i.a_addr] <= r0i.a_din;
        r1o.a_q <= m1[r1i.a_addr[11:0]]; if (r1i.a_we) m1[r1i.a_addr[11:0]] <= r1i.a_din;  r1o.b_q <= m1[r1i.b_addr[11:0]];
        r2o.a_q <= m2[r2i.a_addr[10:0]]; if (r2i.a_we) m2[r2i.a_addr[10:0]] <= r2i.a_din;
    end
    chip_pool_pkg::m6502_i_t c0i, c1i;  chip_pool_pkg::m6502_o_t c0o, c1o;    // both processors are in the core's chip pool
    cpu6502 u_main (.clk(clk), .reset_n(c0i.reset_n), .ce(c0i.ce), .irq_n(c0i.irq_n), .nmi_n(c0i.nmi_n), .di(c0i.di), .a(c0o.a), .dout(c0o.dout), .we(c0o.we), .sync(), .dbg());
    cpu6502 u_snd  (.clk(clk), .reset_n(c1i.reset_n), .ce(c1i.ce), .irq_n(c1i.irq_n), .nmi_n(c1i.nmi_n), .di(c1i.di), .a(c1o.a), .dout(c1o.dout), .we(c1o.we), .sync(), .dbg());
    RoadBlaster #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .bega(bega), .p1(p1), .cab(cab), .dsw(16'hFFFF), .sound_l(), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(ga), .gfx_data(gq), .pause(pause), .disc_hold(1'b0), .post_seek_frames(4'd0),
        .disc_2997(1'b1), .disc_leader(17'd0), .vblank(vblank), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(),
        .ovl_hraw(hraw), .ovl_vpos(vpos), .ovl_vnext(vnext), .ovl_rgb(rgb), .ovl_opaque(op), .dbg_led(),
        .ldp_0_i(li), .ldp_0_o(lo), .cpu_0_i(c0i), .cpu_0_o(c0o), .cpu_1_i(c1i), .cpu_1_o(c1o), .ay_0_i(ai), .ay_0_o(ao), .jt49_0_i(ji), .jt49_0_o(jo),
        .nv_download(1'b0), .nv_wr(1'b0), .nv_addr(10'd0), .nv_din(8'd0), .nv_q(), .nv_request(), .ram0_i(r0i), .ram0_o(r0o), .ram1_i(r1i), .ram1_o(r1o), .ram2_i(r2i), .ram2_o(r2o));
    ldp_top #(.CLK_HZ(HZ)) ldp (.avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset), .player_sel(li.player_sel), .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0),
        .pr8210_555(1'b0), .cmd_stb(li.cmd_stb), .cmd_byte(li.cmd_byte), .blip(1'b0), .tx_valid(lo.tx_valid), .tx_byte(lo.tx_byte),
        .tx_pop(li.tx_pop), .search_cmd_o(lo.search_cmd), .play_end_o(lo.play_end), .curr_frame(lo.curr_frame), .pause(pause),
        .disc_hold(1'b0), .playing(lo.playing), .post_seek_frames(4'd0), .stop_tail_frames(4'd0), .clip_end_frame(17'd0),
        .disc_2997(1'b1), .park_frame(17'd0), .status_rd(1'b0), .ldv_fw_en(1'b0), .cmd_oe(1'b1), .ldv_f2_ack(1'b0),
        .ioctl_download(1'b0), .ioctl_index(8'd0), .ioctl_addr(25'd0), .ioctl_dout(8'd0), .ioctl_wr(1'b0), .z80_i(zi), .z80_o('0));
    jt49_bus #(.COMP(3'b010)) ay1 (.rst_n(reset), .clk(clk), .clk_en(ai.ce), .bdir(ai.bdir), .bc1(ai.bc1), .din(ai.din), .sel(1'b1),
        .dout(), .sound(), .A(ao.a), .B(ao.b), .C(ao.c), .sample(), .IOA_in(8'hFF), .IOA_out(), .IOB_in(8'hFF), .IOB_out());
    jt49 #(.COMP(3'b010)) ay2 (.rst_n(ji.rst_n), .clk(clk), .clk_en(ji.ce), .addr(ji.addr), .cs_n(ji.cs_n), .wr_n(ji.wr_n), .din(ji.din),
        .sel(1'b1), .dout(), .sound(), .sample(), .A(jo.a), .B(jo.b), .C(jo.c), .IOA_in(8'hFF), .IOA_out(), .IOB_in(8'hFF), .IOB_out());

    integer trc = 0, ntr = 0;  initial if ($value$plusargs("TRACE=%d", trc));
    always @(posedge clk) if (ntr < trc && dut.ce_m && reset) begin ntr = ntr + 1;
        $display("T %04h %02h %s sync%b", dut.ma, dut.mwe ? dut.mdo : dut.mdi, dut.mwe ? "W" : "R", u_main.sync); if (ntr == trc) $finish; end
    integer fld = 0, i, f, x, l, shots = 0, ends = 1200, coin = 0, ncmd = 0, nay = 0;
    // 59.94 Hz, 20 of 262.5 lines blank. The rendering inputs stay parked while the game runs.
    always begin vblank = 1; repeat (HZ/1000*1271/1000) @(posedge clk); vblank = 0; repeat (HZ/1000*15412/1000) @(posedge clk); fld = fld + 1; end
    always @(posedge clk) begin
        if (li.cmd_stb) begin ncmd = ncmd + 1; if (ncmd < 400) $display("fld %0d LD<- %02h (disc %0d)", fld, li.cmd_byte, lo.curr_frame); end
        if (li.tx_pop && ncmd < 400)  $display("fld %0d LD-> %02h", fld, lo.tx_byte);
        if (dut.m_wr && dut.ma == 16'h1004) $display("fld %0d SND %02h", fld, dut.mdo);
        if (dut.m_wr && dut.m_io && dut.ma[2:0] == 3 ) $display("fld %0d VCTL %02h", fld, dut.mdo);
        if (dut.ay2_w || ai.bdir) nay = nay + 1;
        if (dut.m_wr && dut.ma[15:13] == 3'b001 && !dut.ma[11]) begin if (shots < 1) $display("low mirror write %04h", dut.ma); end
    end
    reg [7:0] palc [0:63];
    always @(posedge clk) if (dut.m_wr && dut.m_pal) palc[dut.ma[5:0]] <= dut.mdo;
    task shot; begin      // tile planes and palette; sim/road_blaster_ovl_tb.sv draws them with the real renderer
        $writememh($sformatf("vram%0d.hex", shots), m1); $writememh($sformatf("pal%0d.hex", shots), palc);
        $display("fld %0d SHOT %0d (AY writes %0d, disc %0d)", fld, shots, nay, lo.curr_frame); shots = shots + 1;
    end endtask
    initial begin
        $readmemh("prog.hex", prog); $readmemh("gfx.hex", gfx);
        for (i = 0; i < 16384; i = i + 1) m0[i] = 8'h5A; for (i = 0; i < 4096; i = i + 1) m1[i] = 0; for (i = 0; i < 2048; i = i + 1) m2[i] = 0; for (i = 0; i < 64; i = i + 1) palc[i] = 0;
        if ($value$plusargs("FIELDS=%d", ends)); if ($value$plusargs("COIN=%d", coin));
        repeat (50) @(posedge clk); reset = 1;
        if (coin != 0) begin
            if (bega) fork forever begin repeat (8) begin @(fld); p1[6] = ~p1[6]; end p1[3:2] = {p1[2], ~p1[2]}; end join_none   // fire, walk left and right
            wait (fld >= coin); shot; cab[2] = 1; wait (fld >= coin + 12); cab[2] = 0; wait (fld >= coin + 60); shot;
            cab[0] = 1; wait (fld >= coin + 72); cab[0] = 0; wait (fld >= coin + 240); shot;
        end else for (i = 1; i <= 4; i = i + 1) begin wait (fld >= ends * i / 5); shot; end
        wait (fld >= ends); shot; $display("END fld %0d pc %04h snd pc %04h AY writes %0d", fld, u_main.pc, u_snd.pc, nay); $finish;
    end
endmodule

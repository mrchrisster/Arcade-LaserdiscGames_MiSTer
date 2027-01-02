// Interstellar's three programs on rtl/boards/interstellar with the built-in LD-V1000. FAST (default): 2 clocks per CPU cycle, CPUs at half speed,
// each CPU sees its own ROM and RAM directly. `define REAL: 80 MHz, through the board's shared ports.
// Video RAM (A800-B7FF, hide, background) goes to vram.bin once per field.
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
module interstellar_tb;
    import chip_pool_pkg::*;
`ifdef REAL
    localparam HZ = 80_000_000;
`else
    localparam HZ = 3_072_000;
`endif
    reg clk = 0;  always #81 clk = ~clk;
    reg reset = 0;  reg [5:0] in0 = 0;  reg [4:0] cab = 0;  reg [15:0] dsw = 16'h0001;
    wire [15:0] ra, ga;  reg [7:0] rq, gq;  reg [7:0] prog [0:65535], gfx [0:65535];
    wire [14:0] ta;  reg [7:0] tr;  reg zangus = 0;
    always @(posedge clk) begin rq <= prog[ra]; gq <= gfx[ga]; tr <= gfx[{1'b1, ta}]; end
`ifdef REAL
    wire [7:0] tq = tr;
`else
    wire [7:0] tq = gfx[{1'b1, ta}];
`endif
    z80w_i_t mi; z80w_o_t mo; z80_i_t di, si; z80_o_t d_o, so; ldp_i_t li; ldp_o_t lo; sn76489_i_t n0, n1;
    ram_i_t r0i, r1i, r2i, r3i, r4i; ram_o_t r0o, r1o;
    reg [7:0] m0 [0:8191], m1 [0:4095];
    always @(posedge clk) begin
        r0o.a_q <= m0[r0i.a_addr[12:0]]; if (r0i.a_we) m0[r0i.a_addr[12:0]] <= r0i.a_din;  r0o.b_q <= m0[r0i.b_addr[12:0]];
        r1o.a_q <= m1[r1i.a_addr[11:0]];  r1o.b_q <= 0;
`ifdef REAL
        if (r1i.a_we) m1[r1i.a_addr[11:0]] <= r1i.a_din;
`else
        if (dut.s_cs & ~so.wr_n)  m1[{1'b0, so.a[10:0]}]  <= so.dout;
        if (dut.d_cs & ~d_o.wr_n) m1[{1'b1, d_o.a[10:0]}] <= d_o.dout;
`endif
    end
    wire signed [15:0] snd;
    Interstellar #(.CLK_HZ(HZ), .CPU_HZ(HZ == 80_000_000 ? 3_072_000 : HZ / 2), .CPU_HZ_ZANGUS(HZ == 80_000_000 ? 4_000_000 : HZ / 2), .SN_HZ(HZ == 80_000_000 ? 3_072_000 : HZ / 2)) dut (.reset(reset), .clk_sys(clk), .in0(in0), .cab(cab), .dsw(dsw), .sound_l(snd), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(ga), .gfx_data(gq), .zangus(zangus), .tbl_addr(ta), .tbl_data(tq), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(16'd600), .ovl_vpos(16'd0), .ovl_vnext(16'd0),
        .ovl_rgb(), .ovl_opaque(), .dbg_led(), .z80m_i(mi), .z80m_o(mo), .z80d_i(di), .z80d_o(d_o), .z80s_i(si), .z80s_o(so),
        .sn0_i(n0), .sn1_i(n1), .sn0_o('0), .sn1_o('0), .ldp_0_i(li), .ldp_0_o(lo), .ram0_i(r0i), .ram0_o(r0o), .ram1_i(r1i), .ram1_o(r1o),
        .ram2_i(r2i), .ram2_o('0), .ram3_i(r3i), .ram3_o('0), .ram4_i(r4i), .ram4_o('0));
`ifndef REAL
    initial begin
        force dut.m_rom = prog[mo.a];  force dut.s_rom = prog[{3'b101, so.a[12:0]}];  force dut.d_rom = prog[{3'b110, d_o.a[12:0]}];
        force dut.s_ram = m1[{1'b0, so.a[10:0]}];  force dut.d_ram = m1[{1'b1, d_o.a[10:0]}];
    end
`endif
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zm (.RESET_n(reset), .CLK(clk), .CEN(mi.ce), .WAIT_n(mi.wait_n), .INT_n(mi.int_n), .NMI_n(mi.nmi_n), .BUSRQ_n(1'b1),
        .M1_n(mo.m1_n), .MREQ_n(mo.mreq_n), .IORQ_n(mo.iorq_n), .RD_n(mo.rd_n), .WR_n(mo.wr_n), .RFSH_n(mo.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(mo.a), .DI(mi.di), .DO(mo.dout));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zd (.RESET_n(reset), .CLK(clk), .CEN(di.ce), .WAIT_n(1'b1), .INT_n(di.int_n), .NMI_n(di.nmi_n), .BUSRQ_n(1'b1),
        .M1_n(d_o.m1_n), .MREQ_n(d_o.mreq_n), .IORQ_n(d_o.iorq_n), .RD_n(d_o.rd_n), .WR_n(d_o.wr_n), .RFSH_n(d_o.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(d_o.a), .DI(di.di), .DO(d_o.dout));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zs (.RESET_n(reset), .CLK(clk), .CEN(si.ce), .WAIT_n(1'b1), .INT_n(si.int_n), .NMI_n(si.nmi_n), .BUSRQ_n(1'b1),
        .M1_n(so.m1_n), .MREQ_n(so.mreq_n), .IORQ_n(so.iorq_n), .RD_n(so.rd_n), .WR_n(so.wr_n), .RFSH_n(so.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(so.a), .DI(si.di), .DO(so.dout));
    wire [16:0] tgt;
    ldp_top #(.CLK_HZ(HZ), .LDV_ROM_INDEX(8'd5), .LDV_FILM_PHASE(4'd2), .LDV_VSYNC_GATE(1'b1), .LDV_LIVE_CMD(1'b1), .LDV_SEEK_FAST(10'd340)) ldp (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset), .player_sel(li.player_sel), .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0),
        .pr8210_555(1'b0), .cmd_stb(li.cmd_stb), .cmd_byte(li.cmd_byte), .blip(1'b0),
        .status(lo.status), .status_strobe(lo.status_strobe), .command_strobe(lo.command_strobe), .ready_n(), .frame_valid(), .tx_valid(), .tx_byte(),
        .tx_pop(1'b0), .search_cmd_o(lo.search_cmd), .seek_target_o(tgt), .play_end_o(lo.play_end), .curr_frame(lo.curr_frame),
        .playing(lo.playing), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .stop_tail_frames(4'd0),
        .clip_end_frame(17'd0), .disc_2997(1'b1), .park_frame(17'd0), .status_rd(li.status_rd),
        .disc_moving(), .spd_q4(), .adv_cnt(), .audio_en(), .dbg_seek_frame(), .dbg_end_frame(), .dbg_flags(),
        .txt_we(), .txt_line(), .txt_col(), .txt_glyph(), .txt_on(), .txt_x(), .txt_y(), .ldv_squelch(),
        .ldv_fw_en(1'b0), .cmd_oe(li.cmd_oe), .ldv_f2_ack(1'b0), .ldv_f2_mode(1'b0), .ldv_fw(lo.ldv_fw), .dbg_op(), .dbg_host(),
        .ioctl_download(1'b0), .ioctl_index(8'd5), .ioctl_addr(25'd0), .ioctl_dout(8'd0), .ioctl_wr(1'b0),
        .z80_i(), .z80_o('0), .z80_rst_n());

    integer fld = 0, i, ends = 600, coin = 0, vf, sf, bad = 0;
    reg sq = 1, pq = 0, w0 = 1, w1 = 1, hq = 1;  reg [7:0] lamp = 0, sl = 0, bq = 0;
    always @(posedge clk) if (reset) begin
        sq <= lo.status_strobe; pq <= lo.playing; w0 <= n0.wr_n; w1 <= n1.wr_n; hq <= dut.hide; lamp <= dut.lamps; sl <= dut.snd_lat; bq <= dut.bg;
        if (sq & ~lo.status_strobe) begin fld <= fld + 1;
            for (i = 2048; i < 6144; i = i + 4) $fwrite(vf, "%c%c%c%c", m0[i], m0[i+1], m0[i+2], m0[i+3]);
            $fwrite(vf, "%c%c", {7'd0, dut.hide}, dut.bg);
            if (fld % 100 == 0) $display("fld %0d disc %0d status %02h main %04h disc CPU %04h sound %04h", fld, lo.curr_frame, lo.status, mo.a, d_o.a, so.a);
        end
        if (lo.search_cmd) $display("fld %0d SEARCH %0d", fld, tgt);
        if (pq != lo.playing) $display("fld %0d %s at %0d", fld, lo.playing ? "PLAY" : "STOP", lo.curr_frame);
        if (hq != dut.hide) $display("fld %0d disc %s", fld, dut.hide ? "hidden" : "shown");
        if (bq != dut.bg) $display("fld %0d background %02h", fld, dut.bg);
        if (lamp != dut.lamps) $display("fld %0d port 2 %02h", fld, dut.lamps);
        if (sl != dut.snd_lat) $display("fld %0d sound command %02h", fld, dut.snd_lat);
        if (w0 & ~n0.wr_n) $fwrite(sf, "%0d 1 %02h\n", fld, n0.din);
        if (w1 & ~n1.wr_n) $fwrite(sf, "%0d 2 %02h\n", fld, n1.din);
    end
    task press(input integer b, input integer n); integer t; begin
        t = fld; if (b < 8) cab[b] = 1; else in0[b-8] = 1; wait (fld >= t + n); cab = 0; in0 = 0; wait (fld >= t + n + 4); end endtask
    initial begin
        zangus = $test$plusargs("ZANGUS"); $readmemh("prog.hex", prog); $readmemh("gfx.hex", gfx); vf = $fopen("vram.bin", "wb"); sf = $fopen("sn.txt", "w");
        for (i = 0; i < 8192; i = i + 1) m0[i] = 8'hA5;  for (i = 0; i < 4096; i = i + 1) m1[i] = 8'h5A;
        void'($value$plusargs("FIELDS=%d", ends)); void'($value$plusargs("COIN=%d", coin));
        repeat (20) @(posedge clk); reset = 1;
        if (coin != 0) fork begin
            wait (fld >= coin); press(0, 6); wait (fld >= coin + 90); press(2, 20);
            forever begin press(12, 3); press(8, 6); press(12, 3); press(9, 6); end
        end join_none
        wait (fld >= ends);
        $fclose(vf); $fclose(sf); $display("END fld %0d disc %0d", fld, lo.curr_frame); $finish;
    end
endmodule

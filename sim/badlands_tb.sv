// Badlands' real program on rtl/boards/badlands with the built-in LD-V1000. The clock is slowed to 8 per CPU cycle so
// seconds of game time finish; the player's real firmware gets the same bytes in sim/ldv_f2_tb.sv (+SEQ=).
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
module badlands_tb;
    import chip_pool_pkg::*;
    localparam HZ = 14_318_184;
    reg clk = 0;  always #35 clk = ~clk;
    reg reset = 0;  reg [5:0] ctl = 0;
    wire [15:0] ra, ga;  reg [7:0] rq;
    reg [7:0] prog [0:16383];
    always @(posedge clk) rq <= prog[ra[13:0]];
    ldp_i_t li; ldp_o_t lo; sn76489_i_t si; sn76489_o_t so; ram_i_t r0i, r1i; ram_o_t r0o, r1o;
    reg [7:0] m0 [0:2047], m1 [0:16383];
    always @(posedge clk) begin
        r0o.a_q <= m0[r0i.a_addr[10:0]]; if (r0i.a_we) m0[r0i.a_addr[10:0]] <= r0i.a_din;
        r1o.a_q <= m1[r1i.a_addr];  if (r1i.a_we) m1[r1i.a_addr]  <= r1i.a_din;
    end
    wire signed [15:0] sl;
    Badlands #(.CLK_HZ(HZ), .P_ADDR(7'd1), .P_DATA(7'd4)) dut (.reset(reset), .clk_sys(clk), .ctl(ctl), .dsw(16'h7EFF), .sound_l(sl), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(ga), .gfx_data(8'd0), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0),
        .disc_2997(1'b1), .disc_leader(17'd151), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(),
        .ovl_hraw(16'd600), .ovl_vpos(16'd0), .ovl_vnext(16'd0), .ovl_rgb(), .ovl_opaque(), .dbg_led(),
        .ldp_0_i(li), .ldp_0_o(lo), .sn76489_0_i(si), .sn76489_0_o(so), .nv_download(1'b0), .nv_wr(1'b0), .nv_addr(10'd0), .nv_din(8'd0), .nv_q(), .nv_request(), .ram0_i(r0i), .ram0_o(r0o), .ram1_i(r1i), .ram1_o(r1o));
    jt89 u_sn (.rst(si.rst), .clk(clk), .clk_en(si.ce), .wr_n(si.wr_n), .cs_n(si.cs_n), .din(si.din), .sound(so.sound), .ready(so.ready));
    z80_i_t pi; z80_o_t po; wire prst;
    ldp_top #(.CLK_HZ(HZ), .LDV_ROM_INDEX(8'd5), .LDV_FILM_PHASE(4'd2), .LDV_VSYNC_GATE(1'b1), .LDV_LIVE_CMD(1'b1), .LDV_SEEK_FAST(10'd340)) ldp (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset), .player_sel(li.player_sel), .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0),
        .pr8210_555(1'b0), .cmd_stb(li.cmd_stb), .cmd_byte(li.cmd_byte), .blip(1'b0),
        .status(lo.status), .status_strobe(lo.status_strobe), .command_strobe(lo.command_strobe), .ready_n(), .frame_valid(), .tx_valid(), .tx_byte(),
        .tx_pop(1'b0), .search_cmd_o(lo.search_cmd), .seek_target_o(), .play_end_o(lo.play_end), .curr_frame(lo.curr_frame),
        .playing(lo.playing), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .stop_tail_frames(4'd0),
        .clip_end_frame(17'd0), .disc_2997(1'b1), .park_frame(17'd151), .status_rd(li.status_rd),
        .disc_moving(), .spd_q4(), .adv_cnt(), .audio_en(), .dbg_seek_frame(), .dbg_end_frame(), .dbg_flags(),
        .txt_we(), .txt_line(), .txt_col(), .txt_glyph(), .txt_on(), .txt_x(), .txt_y(), .ldv_squelch(),
        .ldv_fw_en(1'b0), .cmd_oe(li.cmd_oe), .ldv_f2_ack(1'b0), .ldv_f2_mode(1'b1), .ldv_fw(lo.ldv_fw), .dbg_op(), .dbg_host(),
        .ioctl_download(1'b0), .ioctl_index(8'd0), .ioctl_addr(25'd0), .ioctl_dout(8'd0), .ioctl_wr(1'b0),
        .z80_i(pi), .z80_o(po), .z80_rst_n(prst));
assign po = '0;

    integer fld = 0, i, ends = 1200, coin = 0, shots = 0, sf, nfirq = 0, peak = 0;
    reg [7:0] lc = 8'hFF, ls = 0, lq = 0;  reg cq = 1, sq = 1, pq = 0;
    always @(posedge clk) begin
        cq <= lo.command_strobe; sq <= lo.status_strobe; pq <= lo.playing;
        if (sq & ~lo.status_strobe) begin fld <= fld + 1; if (fld % 100 == 0) $display("fld %0d disc %0d status %02h pc %04h firq/100fld %0d peak %0d", fld, lo.curr_frame, lo.status, dut.a, nfirq, peak); if (fld % 100 == 0) begin nfirq <= 0; peak <= 0; end end
        if (cq & ~lo.command_strobe && li.cmd_byte != lc) begin lc <= li.cmd_byte; if (li.cmd_byte != 8'hFF) $display("fld %0d CMD %02h (disc %0d, status %02h)", fld, li.cmd_byte, lo.curr_frame, lo.status); end
        if (lo.search_cmd) $display("fld %0d SEEK, disc %0d", fld, lo.curr_frame);
        if (pq != lo.playing) $display("fld %0d %s at %0d", fld, lo.playing ? "PLAYING" : "STOPPED", lo.curr_frame);
        if (dut.q259 != lq) begin if ((dut.q259 ^ lq) & 8'h2F) $display("fld %0d OUT %02h", fld, dut.q259); lq <= dut.q259; end
        if (!si.wr_n) $fdisplay(sf, "%0d %02h", fld, si.din);
        if (dut.v[4] & ~dut.v16_q) nfirq <= nfirq + 1;
        if (sl > peak) peak <= sl;
    end
    // the self test ends in a 2 s delay loop (FBAE): shorten it
    always @(posedge clk) if (dut.u_cpu.pc == 16'hFBB9 && dut.u_cpu.y > 16'd100 && dut.e_fall === 1'b0) dut.u_cpu.y = 16'd100;
    task shot; begin $writememh($sformatf("v%0d.hex", shots), m0); $display("fld %0d SHOT %0d", fld, shots); shots = shots + 1; end endtask
    initial begin
        $readmemh("prog.hex", prog); sf = $fopen("sn.txt", "w");
        for (i = 0; i < 2048; i = i + 1) m0[i] = 8'hA5; for (i = 0; i < 16384; i = i + 1) m1[i] = 8'h5A;
        if ($value$plusargs("FIELDS=%d", ends)); if ($value$plusargs("COIN=%d", coin));
        repeat (40) @(posedge clk); reset = 1;
        if (coin != 0) begin
            wait (fld >= coin); shot; ctl[0] = 1; wait (fld >= coin + 6); ctl[0] = 0; wait (fld >= coin + 60); shot;
            ctl[4] = 1; wait (fld >= coin + 66); ctl[4] = 0; wait (fld >= coin + 200);
            forever begin if (fld >= ends) begin shot; $display("END fld %0d disc %0d", fld, lo.curr_frame); $finish; end
                ctl[5] = 1; repeat (HZ/15) @(posedge clk); ctl[5] = 0; repeat (HZ/2) @(posedge clk); end
        end
        wait (fld >= ends); shot; $display("END fld %0d disc %0d", fld, lo.curr_frame); $finish;
    end
endmodule

// Esh's Aurunmilla's real program on rtl/boards/esh, with the built-in LD-V1000 or (`define REAL_FW, +FW=1) its real
// firmware. The clock is 2 per CPU cycle so that seconds of game time finish. Video RAM goes to vram.bin once per field.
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
module eshs_aurunmilla_tb;
    import chip_pool_pkg::*;
    localparam HZ = 6_144_000;
    reg clk = 0;  always #81 clk = ~clk;
    reg reset = 0;  reg [4:0] in0 = 0;  reg [5:0] in1 = 0;  reg org = 0;
    wire [15:0] ra;  reg [7:0] rq;  reg [7:0] prog [0:16383], player [0:8191], nvf [0:1023];
    always @(posedge clk) rq <= prog[ra[13:0]];
    ldp_i_t li; ldp_o_t lo; z80w_i_t zi; z80w_o_t zo; ram_i_t r0i, r1i; ram_o_t r0o, r1o;
    reg [7:0] m0 [0:2047], m1 [0:2047];
    always @(posedge clk) begin
        r0o.a_q <= m0[r0i.a_addr[10:0]]; if (r0i.a_we) m0[r0i.a_addr[10:0]] <= r0i.a_din;  r0o.b_q <= m0[r0i.b_addr[10:0]];
        r1o.a_q <= m1[r1i.a_addr[10:0]]; if (r1i.a_we) m1[r1i.a_addr[10:0]] <= r1i.a_din;  r1o.b_q <= m1[r1i.b_addr[10:0]];
    end
    reg nvd = 0, nvw = 0, dl = 0, dlw = 0;  reg [24:0] dla = 0;  reg [7:0] dld = 0;  wire req;  wire signed [15:0] snd;
    EshsAurunmilla #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .in0(in0), .in1(in1), .stage7_org(org), .sound_l(snd), .sound_r(),
        .rom_addr(ra), .rom_data(rq), .gfx_addr(), .gfx_data(8'd0), .nv_download(nvd), .nv_wr(nvw), .nv_addr(dla[9:0]), .nv_din(dld), .nv_q(), .nv_request(req),
        .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(16'd600), .ovl_vpos(16'd0), .ovl_vnext(16'd0),
        .ovl_rgb(), .ovl_opaque(), .dbg_led(), .z80w_0_i(zi), .z80w_0_o(zo), .ldp_0_i(li), .ldp_0_o(lo),
        .ram0_i(r0i), .ram0_o(r0o), .ram1_i(r1i), .ram1_o(r1o));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zg (.RESET_n(reset), .CLK(clk), .CEN(zi.ce), .WAIT_n(zi.wait_n),
        .INT_n(zi.int_n), .NMI_n(zi.nmi_n), .BUSRQ_n(1'b1), .M1_n(zo.m1_n), .MREQ_n(zo.mreq_n), .IORQ_n(zo.iorq_n),
        .RD_n(zo.rd_n), .WR_n(zo.wr_n), .RFSH_n(zo.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(zo.a), .DI(zi.di), .DO(zo.dout));
    z80_i_t pi; z80_o_t po; wire prst; reg fw = 0; wire [31:0] dop; reg [7:0] opn = 0; wire [16:0] tgt;
    ldp_top #(.CLK_HZ(HZ), .LDV_ROM_INDEX(8'd5), .LDV_FILM_PHASE(4'd2), .LDV_VSYNC_GATE(1'b1), .LDV_LIVE_CMD(1'b1), .LDV_SEEK_FAST(10'd340)) ldp (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset), .player_sel(li.player_sel), .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0),
        .pr8210_555(1'b0), .cmd_stb(li.cmd_stb), .cmd_byte(li.cmd_byte), .blip(1'b0),
        .status(lo.status), .status_strobe(lo.status_strobe), .command_strobe(lo.command_strobe), .ready_n(), .frame_valid(), .tx_valid(), .tx_byte(),
        .tx_pop(1'b0), .search_cmd_o(lo.search_cmd), .seek_target_o(tgt), .play_end_o(lo.play_end), .curr_frame(lo.curr_frame),
        .playing(lo.playing), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0), .stop_tail_frames(4'd0),
        .clip_end_frame(17'd0), .disc_2997(1'b1), .park_frame(17'd0), .status_rd(li.status_rd),
        .disc_moving(), .spd_q4(), .adv_cnt(), .audio_en(), .dbg_seek_frame(), .dbg_end_frame(), .dbg_flags(),
        .txt_we(), .txt_line(), .txt_col(), .txt_glyph(), .txt_on(), .txt_x(), .txt_y(), .ldv_squelch(),
        .ldv_fw_en(fw), .cmd_oe(li.cmd_oe), .ldv_f2_ack(1'b0), .ldv_f2_mode(1'b0), .ldv_fw(lo.ldv_fw), .dbg_op(dop), .dbg_host(),
        .ioctl_download(dl), .ioctl_index(8'd5), .ioctl_addr(dla), .ioctl_dout(dld), .ioctl_wr(dlw),
        .z80_i(pi), .z80_o(po), .z80_rst_n(prst));
`ifdef REAL_FW
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zp (.RESET_n(prst & reset), .CLK(clk), .CEN(pi.ce & fw), .WAIT_n(1'b1),
        .INT_n(pi.int_n), .NMI_n(pi.nmi_n), .BUSRQ_n(1'b1), .M1_n(po.m1_n), .MREQ_n(po.mreq_n), .IORQ_n(po.iorq_n),
        .RD_n(po.rd_n), .WR_n(po.wr_n), .RFSH_n(po.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(po.a), .DI(pi.di), .DO(po.dout));
`else
    assign po = '0;
`endif

    integer fld = 0, i, ends = 1200, coin = 0, vf, nint = 0, wmax = 0, wc = 0;
    reg [7:0] lc = 8'hFF, mq = 0;  reg cq = 1, sq = 1, pq = 0;
    always @(posedge clk) if (reset) begin
        cq <= lo.command_strobe; sq <= lo.status_strobe; pq <= lo.playing;
        if (sq & ~lo.status_strobe) begin fld <= fld + 1;
            for (i = 0; i < 2048; i = i + 4) $fwrite(vf, "%c%c%c%c", m1[i], m1[i+1], m1[i+2], m1[i+3]);
            $fwrite(vf, "%c%c", dut.misc, 8'd0);
            if (fld % 300 == 0) $display("fld %0d disc %0d status %02h pc %04h INTs %0d longest wait %0d", fld, lo.curr_frame, lo.status, zo.a, nint, wmax);
        end
        if (cq & ~lo.command_strobe && li.cmd_byte != lc) begin lc <= li.cmd_byte;
            if (li.cmd_byte != 8'hFF) $display("fld %0d CMD %02h (disc %0d, status %02h)", fld, li.cmd_byte, lo.curr_frame, lo.status); end
        if (lo.search_cmd) $display("fld %0d SEEK %0d, disc %0d", fld, tgt, lo.curr_frame);
        if (pq != lo.playing) $display("fld %0d %s at %0d", fld, lo.playing ? "PLAYING" : "STOPPED", lo.curr_frame);
        if ((dut.misc ^ mq) & 8'h0F) $display("fld %0d MISC %02h", fld, dut.misc);  mq <= dut.misc;
        if (req) $display("fld %0d SAVE REQUEST", fld);
        if (!zo.m1_n && !zo.iorq_n && zi.ce) nint <= nint + 1;
        if (!zi.wait_n) begin wc <= wc + zi.ce; if (wc > wmax) wmax <= wc; end else wc <= 0;
    end
    task press(input integer b, input integer n); integer t; begin
        t = fld; if (b < 8) in0[b] = 1; else in1[b-8] = 1; wait (fld >= t + n); in0 = 0; in1 = 0; wait (fld >= t + n + 40); end endtask
    initial begin
        $readmemh("prog.hex", prog); vf = $fopen("vram.bin", "wb");
        for (i = 0; i < 2048; i = i + 1) begin m0[i] = 8'hA5; m1[i] = 8'h5A; end
        void'($value$plusargs("FIELDS=%d", ends)); void'($value$plusargs("COIN=%d", coin)); void'($value$plusargs("FW=%b", fw));
        repeat (20) @(posedge clk);
        if (fw) begin $readmemh("player.hex", player); dl = 1;
            for (i = 0; i < 8192; i = i + 1) begin @(negedge clk); dla = i; dld = player[i]; dlw = 1; @(negedge clk); dlw = 0; end
            @(negedge clk); dl = 0; end
        if ($test$plusargs("NV")) begin $readmemh("nv.hex", nvf); nvd = 1;
            for (i = 0; i < 1024; i = i + 1) begin @(negedge clk); dla = i; dld = nvf[i]; nvw = 1; @(negedge clk); nvw = 0; end
            @(negedge clk); nvd = 0; end
        repeat (40) @(posedge clk); reset = 1;
        if (coin != 0) fork begin
            wait (fld >= coin); press(0, 6); press(2, 6);
            forever press(12, 6);
        end join_none
        wait (fld >= ends);
        $writememh("ram.hex", m0); $fclose(vf); $display("END fld %0d disc %0d INTs %0d longest wait %0d", fld, lo.curr_frame, nint, wmax); $finish;
    end
endmodule

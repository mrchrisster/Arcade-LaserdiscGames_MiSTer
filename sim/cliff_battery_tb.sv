// Cliff Hanger's battery RAM (E000-E7FF) and its save file, with the real program. The player is silent. See sim/run_score_keeper_sim.py.
`timescale 1ns/1ps
module cliff_battery_tb;
    import chip_pool_pkg::*;
    localparam HZ = 8_000_000;
    reg clk = 0;  always #62 clk = ~clk;
    reg reset = 0, nvd = 0, nvw = 0;  reg [10:0] nva = 0;  reg [7:0] nvi = 0;  wire [7:0] nvq;  wire req;
    reg [7:0] prog [0:65535], m [0:16383], v [0:16383], file [0:2047];
    wire [15:0] ra;  reg [7:0] rq;  always @(posedge clk) rq <= prog[ra];
    ram_i_t ri, vi;  ram_o_t ro, vo;  ldp_i_t li;  z80w_i_t zi;  z80w_o_t zo;
    always @(posedge clk) begin ro.a_q <= m[ri.a_addr]; if (ri.a_we) m[ri.a_addr] <= ri.a_din; ro.b_q <= m[ri.b_addr];
                                vo.a_q <= v[vi.a_addr]; if (vi.a_we) v[vi.a_addr] <= vi.a_din; vo.b_q <= v[vi.b_addr]; end
    CliffHanger #(.CLK_HZ(HZ)) dut (.reset(reset), .clk_sys(clk), .p1(8'd0), .cab(4'd0), .dsw(40'd0), .sound_l(), .sound_r(), .rom_addr(ra), .rom_data(rq),
        .ioctl_addr(25'd0), .ioctl_data(8'd0), .ioctl_wr(1'b0), .ioctl_index(8'd0), .pause(1'b0), .disc_hold(1'b0), .post_seek_frames(4'd0),
        .disc_2997(1'b1), .is_gtg(1'b0), .disc_side2(1'b0), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .dbg_led(),
        .ovl_hpos(16'd600), .ovl_vpos(16'd0), .ovl_hraw(16'd600), .ovl_y192(16'd0), .ovl_y_in(1'b1), .ovl_ce_pix(1'b0), .ovl_color(), .ovl_opaque(),
        .nv_download(nvd), .nv_wr(nvw), .nv_addr(nva), .nv_din(nvi), .nv_q(nvq), .nv_request(req),
        .z80w_0_i(zi), .z80w_0_o(zo), .ldp_0_i(li), .ldp_0_o('0), .ram0_i(ri), .ram0_o(ro), .ram1_i(vi), .ram1_o(vo));
    T80s #(.Mode(0), .T2Write(1), .IOWait(1)) zg (.RESET_n(reset), .CLK(clk), .CEN(zi.ce), .WAIT_n(zi.wait_n),
        .INT_n(zi.int_n), .NMI_n(zi.nmi_n), .BUSRQ_n(1'b1), .M1_n(zo.m1_n), .MREQ_n(zo.mreq_n), .IORQ_n(zo.iorq_n),
        .RD_n(zo.rd_n), .WR_n(zo.wr_n), .RFSH_n(zo.rfsh_n), .HALT_n(), .BUSAK_n(), .OUT0(1'b0), .A(zo.a), .DI(zi.di), .DO(zo.dout));
    integer i, k, bad, errs = 0, nreq = 0, nwr = 0, pcs = 0;  reg [15:0] aq;
    always @(posedge clk) begin if (req) nreq = nreq + 1; if (dut.nv_w && !dut.nv_w_q && ri.a_addr < 14'h50) nwr = nwr + 1; if (zo.a != aq) pcs = pcs + 1; aq <= zo.a; end
    task check(input ok, input [48*8:1] what); begin if (!ok) errs = errs + 1; $display("%s %0s", ok ? "ok  " : "FAIL", what); end endtask
    initial begin
        $readmemh("prog.hex", prog); for (i = 0; i < 16384; i = i + 1) begin m[i] = 0; v[i] = 0; end
        repeat (20) @(posedge clk); reset = 1; repeat (HZ * 2) @(posedge clk);
        $display("     empty battery: %0d writes to the table, %0d save requests; first entry %02h %02h %02h %02h %02h %02h %02h %02h", nwr, nreq, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7]);
        // take the program's own RAM as the file, with another name and score on top
        for (i = 0; i < 2048; i = i + 1) file[i] = m[i];
        for (k = 0; k < 10; k = k + 1) for (i = 0; i < 8; i = i + 1) file[k*8+i] = m['h50+k*8+i];
        file[3] = file[3] ^ 8'h01;
        reset = 0; nvd = 1; for (i = 0; i < 2048; i = i + 1) begin @(posedge clk); nva <= i; nvi <= file[i]; nvw <= 1; @(posedge clk); nvw <= 0; end
        @(posedge clk); nvd = 0; bad = 0; for (i = 0; i < 2048; i = i + 1) if (m[i] !== file[i]) bad = bad + 1; check(bad == 0, "file is in the battery RAM");
        nwr = 0; nreq = 0; pcs = 0; repeat (30) @(posedge clk); reset = 1; repeat (HZ * 2) @(posedge clk);
        bad = 0; for (i = 0; i < 80; i = i + 1) if (m[i] !== file[i]) bad = bad + 1; check(bad == 0, "the program keeps the saved all-time table"); check(pcs > 100000, "program runs");
        $display("     start with a file: %0d writes to the table, %0d save requests", nwr, nreq);
        bad = 0; for (i = 0; i < 2048; i = i + 1) begin nva = i; repeat (3) @(posedge clk); if (i < 'hB0 && nvq !== m[i]) bad = bad + 1; end check(bad == 0, "file read back");
        $display("END errors %0d", errs); $finish;
    end
endmodule

// Esh's Aurunmilla's renderer at 80 MHz raster speed on a dumped picture (vram.hex: tiles, attributes, misc latch;
// gfx.hex: planes + colour PROM) -> out.ppm, 512x240, holes 70,70,110: sim/eshs_aurunmilla_ovl.py compares.
`timescale 1ns/1ns
module eshs_aurunmilla_ovl_tb;
    reg clk = 0;  always #6 clk = ~clk;
    reg reset = 0;  reg [15:0] hraw = 0, vpos = 300, vnext = 300;
    wire [23:0] rgb;  wire op;  wire [15:0] ga;  reg [7:0] gq;
    reg [7:0] gfx [0:12799], v [0:2048];
    chip_pool_pkg::ram_i_t r1i;  chip_pool_pkg::ram_o_t r1o;
    always @(posedge clk) begin gq <= gfx[ga[13:0]]; r1o.b_q <= v[r1i.b_addr[10:0]]; r1o.a_q <= 0; end
    EshsAurunmilla dut (.reset(reset), .clk_sys(clk), .in0(5'd0), .in1(6'd0), .stage7_org(1'b0), .sound_l(), .sound_r(), .rom_addr(), .rom_data(8'd0),
        .gfx_addr(ga), .gfx_data(gq), .nv_download(1'b0), .nv_wr(1'b0), .nv_addr(10'd0), .nv_din(8'd0), .nv_q(), .nv_request(),
        .pause(1'b1), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(hraw), .ovl_vpos(vpos), .ovl_vnext(vnext),
        .ovl_rgb(rgb), .ovl_opaque(op), .dbg_led(), .z80w_0_i(), .z80w_0_o('1), .ldp_0_i(), .ldp_0_o('1), .ram0_i(), .ram0_o('0), .ram1_i(r1i), .ram1_o(r1o));
    integer f, l, x, t = 0, worst = 0;
    always @(posedge clk) if (dut.rs != 0) t <= t + 1; else begin if (t > worst) worst <= t; t <= 0; end
    initial begin
        $readmemh("gfx.hex", gfx); $readmemh("vram.hex", v);
        f = $fopen("out.ppm", "w"); $fdisplay(f, "P3 512 240 255"); repeat (20) @(posedge clk); reset = 1;
        force dut.misc = v[2048]; repeat (6000) @(posedge clk);
        vnext = 0; repeat (2540) @(posedge clk);
        for (l = 0; l < 240; l = l + 1) begin       // half a 15 kHz line, the 480p worst case: 4 clocks a pixel, then blanking
            if (dut.rs != 0) $display("RENDER OVERRUN line %0d", l);
            vpos = l; vnext = l + 1;
            for (x = 0; x < 512; x = x + 1) begin hraw = x; repeat (4) @(posedge clk);
                $fdisplay(f, "%0d %0d %0d", op ? rgb[23:16] : 8'd70, op ? rgb[15:8] : 8'd70, op ? rgb[7:0] : 8'd110); end
            hraw = 600; repeat (500) @(posedge clk);
        end
        $display("RESULT worst line %0d clocks", worst); $fclose(f); $finish;
    end
endmodule

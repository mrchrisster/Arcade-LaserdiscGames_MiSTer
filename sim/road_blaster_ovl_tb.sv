// Road Blaster's renderer at 80 MHz raster speed on a dumped picture (vram.hex, pal.hex, gfx.hex) -> out.ppm.
// Holes are drawn as 90,90,130 like the C++ model, so the two files can be compared byte for byte.
`timescale 1ns/1ns
module road_blaster_ovl_tb;
    reg clk = 0;  always #6 clk = ~clk;
    reg reset = 0;  reg [15:0] hraw = 0, vpos = 300, vnext = 300;
    wire [23:0] rgb;  wire op;  wire [15:0] ga;  reg [7:0] gq;
    reg [7:0] gfx [0:65535], m1 [0:4095];
    chip_pool_pkg::ram_i_t r1i;  chip_pool_pkg::ram_o_t r1o;
    always @(posedge clk) begin gq <= gfx[ga]; r1o.b_q <= m1[r1i.b_addr[11:0]]; r1o.a_q <= 0; end
    RoadBlaster dut (.reset(reset), .clk_sys(clk), .bega($test$plusargs("BEGA") != 0), .p1(7'd0), .cab(4'd0), .dsw(16'hFFFF), .sound_l(), .sound_r(), .rom_addr(), .rom_data(8'hEA),
        .gfx_addr(ga), .gfx_data(gq), .pause(1'b1), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .vblank(1'b0), .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(hraw), .ovl_vpos(vpos), .ovl_vnext(vnext),
        .ovl_rgb(rgb), .ovl_opaque(op), .dbg_led(), .ldp_0_i(), .ldp_0_o('0), .ay_0_i(), .ay_0_o('0), .jt49_0_i(), .jt49_0_o('0),
        .ram0_i(), .ram0_o('0), .ram1_i(r1i), .ram1_o(r1o), .ram2_i(), .ram2_o('0));
    integer f, l, x, t = 0, worst = 0;
    always @(posedge clk) if (dut.rs != 0) t <= t + 1; else begin if (t > worst) worst <= t; t <= 0; end
    initial begin
        $readmemh("gfx.hex", gfx); $readmemh("vram.hex", m1); $readmemh("pal.hex", dut.pal);
        f = $fopen("out.ppm", "w"); $fdisplay(f, "P3 256 240 255"); repeat (20) @(posedge clk); reset = 1; repeat (4000) @(posedge clk);
        vnext = 0;
        for (l = 0; l < 240; l = l + 1) begin       // a 5080-clock line: 256 x 16 picture, the rest blanking
            repeat (l == 0 ? 5080 : 984) @(posedge clk);
            if (dut.rs != 0) $display("RENDER OVERRUN line %0d", l);
            vpos = l; vnext = l + 1;
            for (x = 0; x < 256; x = x + 1) begin hraw = x * 2; repeat (8) @(posedge clk); hraw = x * 2 + 1; repeat (8) @(posedge clk);
                $fdisplay(f, "%0d %0d %0d", op ? rgb[23:16] : 8'd90, op ? rgb[15:8] : 8'd90, op ? rgb[7:0] : 8'd130); end
        end
        $display("RESULT worst line %0d clocks", worst); $fclose(f); $finish;
    end
endmodule

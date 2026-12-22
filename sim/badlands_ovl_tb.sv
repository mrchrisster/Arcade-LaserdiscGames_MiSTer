// Badlands' renderer at 80 MHz raster speed on a dumped picture (vram.hex, gfx.hex = tiles + colour PROM) -> out.ppm,
// 512x240, holes 70,70,110: sim/badlands_ovl.py draws the same picture from the ROMs and compares.
`timescale 1ns/1ns
module badlands_ovl_tb;
    reg clk = 0;  always #6 clk = ~clk;
    reg reset = 0;  reg [15:0] hraw = 0, vpos = 300, vnext = 300;
    wire [23:0] rgb;  wire op;  wire [15:0] ga;  reg [7:0] gq;
    reg [7:0] gfx [0:8223], m0 [0:2047];
    chip_pool_pkg::ram_i_t r0i;  chip_pool_pkg::ram_o_t r0o;
    always @(posedge clk) begin gq <= gfx[ga[13:0]]; r0o.b_q <= m0[r0i.b_addr[10:0]]; r0o.a_q <= 0; end
    Badlands dut (.reset(reset), .clk_sys(clk), .ctl(6'd0), .dsw(16'hFFFF), .sound_l(), .sound_r(), .rom_addr(), .rom_data(8'h12),
        .gfx_addr(ga), .gfx_data(gq), .pause(1'b1), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(hraw), .ovl_vpos(vpos), .ovl_vnext(vnext),
        .ovl_rgb(rgb), .ovl_opaque(op), .dbg_led(), .ldp_0_i(), .ldp_0_o('0), .sn76489_0_i(), .sn76489_0_o('0),
        .ram0_i(r0i), .ram0_o(r0o), .ram1_i(), .ram1_o('0));
    integer f, l, x, t = 0, worst = 0;
    always @(posedge clk) if (dut.rs != 2) t <= t + 1; else begin if (t > worst) worst <= t; t <= 0; end
    initial begin
        $readmemh("gfx.hex", gfx); $readmemh("vram.hex", m0);
        f = $fopen("out.ppm", "w"); $fdisplay(f, "P3 512 240 255"); repeat (20) @(posedge clk); reset = 1; repeat (6000) @(posedge clk);
        vnext = 0; repeat (2540) @(posedge clk);
        for (l = 0; l < 240; l = l + 1) begin       // half a 15 kHz line, the 480p worst case: 4 clocks a pixel, then blanking
            if (dut.rs != 2) $display("RENDER OVERRUN line %0d", l);
            vpos = l; vnext = l + 1;
            for (x = 0; x < 512; x = x + 1) begin hraw = x; repeat (4) @(posedge clk);
                $fdisplay(f, "%0d %0d %0d", op ? rgb[23:16] : 8'd70, op ? rgb[15:8] : 8'd70, op ? rgb[7:0] : 8'd110); end
            hraw = 600; repeat (500) @(posedge clk);
        end
        $display("RESULT worst line %0d clocks", worst); $fclose(f); $finish;
    end
endmodule

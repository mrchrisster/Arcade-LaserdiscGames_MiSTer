// Interstellar's renderer at raster speed on dumped pictures (vram.hex: tiles, colours, sprites, hide, background; gfx.hex:
// planes + colour PROMs) -> out.ppm, 512x240, holes 70,70,110: sim/interstellar_ovl.py compares it with a second renderer.
`timescale 1ns/1ns
module interstellar_ovl_tb;
    import chip_pool_pkg::*;
    reg clk = 0;  always #6 clk = ~clk;
    reg reset = 0;  reg [15:0] hraw = 0, vpos = 300, vnext = 300;
    wire [23:0] rgb;  wire op;  wire [15:0] ga;  reg [7:0] gq;
    reg [7:0] gfx [0:25343], v [0:4097], m0 [0:8191], m2 [0:511], m3 [0:255], m4 [0:255];
    ram_i_t r0i, r2i, r3i, r4i;  ram_o_t r0o, r2o, r3o, r4o;
    always @(posedge clk) begin
        gq <= gfx[ga[14:0]];
        r0o.a_q <= 0; r0o.b_q <= m0[r0i.b_addr[12:0]];
        r2o.b_q <= m2[r2i.b_addr[8:0]]; if (r2i.a_we) m2[r2i.a_addr[8:0]] <= r2i.a_din;
        r3o.b_q <= m3[r3i.b_addr[7:0]]; if (r3i.a_we) m3[r3i.a_addr[7:0]] <= r3i.a_din;
        r4o.b_q <= m4[r4i.b_addr[7:0]]; if (r4i.a_we) m4[r4i.a_addr[7:0]] <= r4i.a_din;
    end
    Interstellar dut (.reset(reset), .clk_sys(clk), .in0(6'd0), .cab(5'd0), .dsw(16'd0), .sound_l(), .sound_r(), .rom_addr(), .rom_data(8'd0),
        .gfx_addr(ga), .gfx_data(gq), .pause(1'b1), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ld_search_cmd_o(), .ld_play_end_o(), .ld_frame_o(), .ld_playing_o(), .ovl_hraw(hraw), .ovl_vpos(vpos), .ovl_vnext(vnext),
        .ovl_rgb(rgb), .ovl_opaque(op), .dbg_led(), .z80m_i(), .z80m_o('1), .z80d_i(), .z80d_o('1), .z80s_i(), .z80s_o('1),
        .sn0_i(), .sn1_i(), .sn0_o('0), .sn1_o('0), .ldp_0_i(), .ldp_0_o('1), .ram0_i(r0i), .ram0_o(r0o), .ram1_i(), .ram1_o('0),
        .ram2_i(r2i), .ram2_o(r2o), .ram3_i(r3i), .ram3_o(r3o), .ram4_i(r4i), .ram4_o(r4o));
    integer f, l, x, i, t = 0, worst = 0;
    always @(posedge clk) if (dut.run) begin if (dut.rs != 4) t <= t + 1; else begin if (t > worst) worst <= t; t <= 0; end end
    initial begin
        $readmemh("gfx.hex", gfx); $readmemh("vram.hex", v);
        for (i = 0; i < 8192; i = i + 1) m0[i] = (i >= 2048 && i < 6144) ? v[i-2048] : 0;
        f = $fopen("out.ppm", "w"); $fdisplay(f, "P3 512 240 255"); repeat (20) @(posedge clk); reset = 1;
        force dut.hide = |v[4096]; force dut.bg = v[4097]; repeat (9000) @(posedge clk);
        vnext = 0; repeat (5080) @(posedge clk);
        for (l = 0; l < 240; l = l + 1) begin       // a 15 kHz line at the 480p pixel rate, 4 clocks a pixel
            if (dut.rs != 4) $display("RENDER OVERRUN line %0d", l);
            vpos = l; vnext = l + 1;
            for (x = 0; x < 512; x = x + 1) begin hraw = x; repeat (4) @(posedge clk);
                $fdisplay(f, "%0d %0d %0d", op ? rgb[23:16] : 8'd70, op ? rgb[15:8] : 8'd70, op ? rgb[7:0] : 8'd110); end
            hraw = 600; repeat (3032) @(posedge clk);
        end
        $display("RESULT worst line %0d clocks", worst); $fclose(f); $finish;
    end
endmodule

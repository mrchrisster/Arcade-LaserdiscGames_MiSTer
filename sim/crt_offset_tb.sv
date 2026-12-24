// CRT H/V offset (Arcade-LaserdiscGames.sv, ml_hs / ml_vs): every value in 480i and 240p through the real sync generator.
// Neither sync may touch the picture, 480i must keep 262.5 lines between vertical syncs, 240p 262. sim/run_crt_offset_sim.sh
`timescale 1ns/1ps
module crt_offset_tb;
    reg dot = 0, rst = 0;  always #18.5185 dot = ~dot;  reg p240;
    integer ho, vo, hs, vs, cyc = 0, lastv, dv, bad = 0, n, sh, sv, hw;  reg vq, chk = 0;  wire hb, vb, h, v;
    sync_gen sg (.clk(dot), .clk_en(1'b1), .rst(rst), .horizontal_size(14'd1440), .vertical_size(p240 ? 14'd240 : 14'd480), .display_horizontal_size(14'd0), .display_vertical_size(14'd0),
        .horizontal_resolution(12'd1440), .horizontal_sync_start({hs[10:0], 1'b1}), .horizontal_sync_end({hs[10:0] + 11'd62, 1'b1}), .horizontal_length(12'd1715),
        .vertical_resolution(p240 ? 12'd240 : 12'd480), .vertical_sync_start(vs[11:0]), .vertical_sync_end(vs[11:0] + 12'd3), .horizontal_halfline(p240 ? 12'd0 : 12'd858), .vertical_length(12'd261),
        .interlaced(~p240), .clip_display_size(1'b0), .h_pos(), .v_pos(), .pixel_en(), .h_sync(h), .v_sync(v), .c_sync(), .h_blank(hb), .v_blank(vb));
    always @(posedge dot) begin
        cyc = cyc + 1;  vq <= v;
        if (chk) begin
            if (h & ~hb) sh = sh + 1;  if (v & ~vb) sv = sv + 1;
            if (v & ~vq) begin dv = cyc - lastv; if (lastv != 0 && dv != (p240 ? 262 * 1716 : 525 * 858)) bad = bad + 1; lastv = cyc; n = n + 1; end
        end
    end
    integer a, fails = 0;
    initial begin
        for (a = 0; a < 2; a = a + 1) for (ho = -8; ho < 8; ho = ho + 5) for (vo = -8; vo < 4; vo = vo + 1) if (vo == 3 || vo == -8 || ho == 2) begin
            p240 = a;  hs = 735 - 2 * ho;  vs = 244 - vo;  chk = 0;  rst = 0;  repeat (9) @(posedge dot);  rst = 1;
            @(posedge v);  @(posedge v);  repeat (99) @(posedge dot);  bad = 0;  sh = 0;  sv = 0;  n = 0;  lastv = 0;  chk = 1;  repeat (4) @(posedge v);  repeat (9) @(posedge dot);
            if (bad || sh || sv || n != 4) begin fails = fails + 1; $display("FAIL %s H %0d V %0d: spacing %0d, hsync in picture %0d, vsync in picture %0d, syncs %0d", a ? "240p" : "480i", ho, vo, bad, sh, sv, n); end
        end
        if (fails) $display("FAIL %0d", fails); else $display("PASS");  $finish;
    end
endmodule

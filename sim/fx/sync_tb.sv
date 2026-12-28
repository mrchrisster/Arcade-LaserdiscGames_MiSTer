// Timing with the disc's sync: line and field lengths, lock, and which field lies higher on the screen.
`timescale 1ns/1ps
module sync_tb;
    logic clk = 0, reset = 1; always #13.888 clk = ~clk;                // 36 MHz as in FAST mode
    logic [8:0] acc = 0; logic ce4 = 0; always @(posedge clk) begin ce4 <= acc >= 53; acc <= acc >= 53 ? acc - 53 : acc + 35; end
    wire hd, df, fs, ls, da; wire [8:0] ln; wire lhs, lvs, lfr;
    ff_disc_sync #(.CLKS_PER_US(36)) sync (.clk, .reset, .hsync(hd), .vsync(), .field(df), .field_start(fs), .line_start(ls), .line(ln), .active(da), .px(), .py());
    fx_sepsync #(.CLKS_PER_US(36)) sep (.clk, .reset, .csync(hd), .line(ln), .disc_field(df), .hsync(lhs), .vsync(lvs), .frame(lfr));
    wire ce2r, ce2f, v1, vbl, lhaf, lock, irq_n, gh, gvs, ce_e, ce_q, ce_a; wire [8:0] h; wire [8:1] gv; wire [9:0] x4;
    fx_sync t (.clk, .reset, .ce4, .lock_n(1'b0), .dsk_hsync(lhs), .dsk_vsync(lvs), .dsk_field(lfr), .ce2r, .ce2f, .h, .v1, .gv, .vblank(vbl), .lhaf, .lock, .irq_n, .grf_h(gh), .grf_v(gvs), .x4, .ce_e, .ce_q, .ce_a);
    real tv = 0, th = 0, tl = 0, pos [0:1], dp [0:1], hpos = 0, dh = 0; logic vq = 0, hq = 0, bq = 1, daq = 0, first = 1; integer nf = 0, bad = 0, cyc = 0, dfa [0:1]; logic [8:0] lq = 0;
    localparam real LINE = 63555.6;
    always @(posedge clk) begin
        vq <= gvs; hq <= gh; bq <= vbl; daq <= da; lq <= ln;
        if (ce_e) cyc = cyc + 1;
        if (gvs && !vq) tv = $realtime;
        if (gh && !hq) begin if (nf > 4 && ($realtime - th < LINE - 60 || $realtime - th > LINE + 60)) begin bad = bad + 1; $display("line of %0f ns in line %0d", $realtime - th, ln); end th = $realtime; if (nf > 4 && cyc != 113) begin bad = bad + 1; $display("%0d CPU cycles in a line", cyc); end cyc = 0; end
        if (vbl) first = 1; else if (gh && !hq && first) begin first = 0; pos[v1] = ($realtime - tv) / LINE - gv; end
        if (da && !daq && ln == 21) begin dp[df] = ($realtime - tv) / LINE; dfa[df] = v1; end
        if (vbl && !bq) begin nf = nf + 1; $display("field %0d lock %b 1V %0d disc field %0d: first line %0.3f after vsync, disc's line 21 %0.3f", nf, lock, v1, df, pos[v1], dp[df]); $fflush;
            if (nf == 10) begin
                if (bad != 0) $display("FAIL %0d", bad); else if (!lock) $display("FAIL not locked");
                else if (pos[1] - pos[0] < 0.45 || pos[1] - pos[0] > 0.55) $display("FAIL graphics fields: 1V=1 must lie half a line lower: %0.3f", pos[1] - pos[0]);
                else $display("PASS sync, disc field 1 lies %0.3f lines below field 0, 1V in disc field 1 is %0d", dp[1] - dp[0], dfa[1]);
                $finish; end end
    end
    initial begin #2000 reset = 0; end
endmodule

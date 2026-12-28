`timescale 1ns/1ps
// Where MiSTer's OSD starts in each line, counted from the horizontal sync at the output: a CRT shows a swing as a wavy menu.
// W, X0 = the active line in 14.318 MHz clocks as in fx_boards.sv, PH = phase of that clock. sys_osd.v is sys/osd.v with start values (run.py).
module fx_osd_tb; parameter int W = 756, X0 = 136, PH = 0;
    logic clk = 0, reset = 1; always #6.25 clk = ~clk;
    logic [8:0] acc = 0; logic ce4 = 0, ce_pix = 0; always @(posedge clk) begin ce4 <= ~reset & acc >= 289; if (reset) acc <= PH; else acc <= acc >= 289 ? acc - 289 : acc + 63; ce_pix <= ce4; end
    wire hd, df; wire [8:0] ln; wire lhs, lvs, lfr, v1, lock, gh, gvs, oh, ov, vbl; wire [9:0] x4;
    ff_disc_sync #(.CLKS_PER_US(80)) sync (.clk, .reset, .hsync(hd), .vsync(), .field(df), .field_start(), .line_start(), .line(ln), .active(), .px(), .py());
    fx_sepsync #(.CLKS_PER_US(80)) sep (.clk, .reset, .csync(hd), .line(ln), .disc_field(df), .hsync(lhs), .vsync(lvs), .frame(lfr));
    fx_sync t (.clk, .reset, .ce4, .lock_n(1'b0), .dsk_hsync(lhs), .dsk_vsync(lvs), .dsk_field(lfr), .ce2r(), .ce2f(), .h(), .v1, .gv(), .vblank(vbl), .lhaf(), .lock, .irq_n(), .grf_h(gh), .grf_v(gvs), .x4, .ce_e(), .ce_q(), .ce_a());
    logic hb = 1, vb = 1, hs = 0, vs = 0, v_hs = 0, v_vs = 0, v_hb = 1, v_vb = 1, v_ce = 0, de = 0, ohs = 0, ovs = 0;
    always @(posedge clk) begin
        if (ce4) begin hb <= ~(x4 >= X0 && x4 < X0 + W); vb <= vbl; hs <= gh; vs <= gvs; end
        v_ce <= ce_pix;
        if (ce_pix) begin v_hs <= oh; v_vs <= ov; v_hb <= hb; if (v_hb & ~hb) v_vb <= vb; end
        if (v_ce) begin de <= ~v_hb & ~v_vb; ohs <= v_hs; ovs <= v_vs; end
    end
    fx_crt_sync cs (.clk, .ce(ce_pix), .hs_in(hs), .vs_in(vs), .hs_out(oh), .vs_out(ov));
    wire de_o, vs_o, hs_o;
    osd o (.clk_sys(clk), .io_osd(1'b0), .io_strobe(1'b0), .io_din(16'd0), .clk_video(clk), .din(24'd0), .de_in(de), .vs_in(ovs), .hs_in(ohs), .dout(), .de_out(de_o), .vs_out(vs_o), .hs_out(hs_o), .osd_status());
    initial force o.osd_enable = 1'b1;
    integer c = 0, h = 0, n = 0, f = 0, last = 0, mn = 99999, mx = 0, d, i, hist [0:8191]; logic q = 0, oq = 0, vq = 0; string s = "";
    initial for (i = 0; i < 8192; i = i + 1) hist[i] = 0;
    always @(posedge clk) begin c <= c + 1; q <= hs_o; oq <= o.osd_mux_n; vq <= vs_o;
        if (hs_o & ~q) h = c;
        if (vs_o & ~vq) begin f = f + 1; if (f == 9) begin
            $write("active %0d: OSD starts %0d to %0d clk after the sync, swing %0.0f ns, spread:", W, mn, mx, (mx - mn) * 12.5);
            for (i = mn; i <= mx; i = i + 1) if (hist[i]) $write(" %0d:%0d", i, hist[i]); $display("; first lines%s", s); $display("%s fx_osd", mx - mn <= 1 && mx > 0 ? "PASS" : "FAIL"); $finish; end end
        if (o.osd_mux_n & ~oq & f >= 6) begin d = c - h; hist[d] = hist[d] + 1; n = n + 1; if (d < mn) mn = d; if (d > mx) mx = d; if (n < 20) s = {s, $sformatf(" %0d", d)}; end
    end
    initial begin #2000 reset = 0; end
endmodule

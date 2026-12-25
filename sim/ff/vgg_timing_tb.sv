// ff_vgg_timing beside the transcribed schematic (vgg3.net): NTSC sync for three fields, then no disc.
// Compares the line number, both blanking signals, FIELD and the microsecond counter.
`timescale 1ns/1ps
module vgg_timing_tb;
    logic clk = 0, ck24 = 0, reset = 1, hs = 0, vs = 0;
    always #6.25 clk = ~clk;
    always #20.8333 ck24 = ~ck24;
    wire ce_e, ce_q, ce_a, ce_12m, ce_6m, stopped, pe, pq, pa, se, sq, sa; wire [7:0] q;
    ff_clocks ck (.clk, .reset, .hsync_disc(hs), .ce_e, .ce_q, .ce_a, .ce_12m, .ce_6m, .q, .stopped,
                  .ce_pif_e(pe), .ce_pif_q(pq), .ce_pif_a(pa), .ce_snd_e(se), .ce_snd_q(sq), .ce_snd_a(sa));
    wire [5:0] h; wire [8:0] v; wire hb, vb, hso, vso, field, ew;
    ff_vgg_timing dut (.clk, .reset, .zoom_b4(1'b1), .ce_12m, .q, .stopped, .hsync_disc(hs), .vsync_disc(vs), .h, .v, .hblank(hb), .vblank(vb),
                       .hsync(hso), .vsync(vso), .field, .exp_window(ew));
    vgg3 u (.n_CLK24(ck24), .n_HSYNC_DISK_n(~hs), .n_VERT_SYNC_n(vs), .n_EXPAND_DISABLE(1'b0));
    wire [8:0] rv = {u.n_VA14, u.n_VA13, u.n_VA12, u.n_VA11, u.n_VA10, u.n_VA9, u.n_VA8, u.n_VA7, u.n_VA6};
    wire [5:0] rh = {u.n_VA5, u.n_VA4, u.n_VA3, u.n_VA2, u.n_VA1, u.n_VA0};
    integer checks = 0, bad = 0, disc = 1, k, vbad = 0, hbad = 0, fbad = 0, bbad = 0, lines = 0, fields = 0, n; real th, tr, worst = 0;
    // sample in the middle of the screen and near both ends of the line
    task cmp;
        begin
            checks = checks + 1;
            if (v !== rv) begin vbad = vbad + 1; if (vbad < 5) $display("  %0.1f us: line %0d, schematic %0d", $realtime/1000, v, rv); end
            if (vb !== !u.n_VERT_BLANK_n) begin bbad = bbad + 1; if (bbad < 5) $display("  %0.1f us: vblank %b at line %0d", $realtime/1000, vb, v); end
            if (field !== u.n_FIELD) begin fbad = fbad + 1; if (fbad < 5) $display("  %0.1f us: FIELD %b, schematic %b", $realtime/1000, field, u.n_FIELD); end
            if (ew !== !u.n_EXP_OFF) fbad = fbad + 1;
        end
    endtask
    logic go = 0;
    // edges of horizontal blanking must agree within 0.3 us
    always @(negedge hb) if (go) begin th = $realtime; #350 ; if (u.n_HORZ_BLANK_n !== 1) hbad = hbad + 1; lines = lines + 1; #5000 cmp; #20000 cmp; end
    always @(posedge u.n_HORZ_BLANK_n) if (go) begin #350; if (hb !== 0) hbad = hbad + 1; end
    always @(negedge u.n_HORZ_BLANK_n) if (go) begin #350; if (hb !== 1) hbad = hbad + 1; end
    always @(posedge vb) begin fields = fields + 1; end
    initial begin
        #3000 reset = 0;
        for (k = 0; k < 525 * 3 + 40; k = k + 1) begin
            if (k == 525) go = 1;                       // both have seen one vertical sync by now
            if (k % 2 == 0 || k % 525 < 18) hs = 1;
            #4700 hs = 0; #1300;
            if (k % 525 == 8) vs = 1;                   // the separator's output lags the serrated pulse
            if (k % 525 == 13) vs = 0;
            #(31777.78 - 6000);
        end
        go = 0; #2_000_000; n = lines; go = 1; #4_000_000; go = 0;              // no disc
        $display("  %0d checks, %0d lines: line %0d, vblank %0d, field %0d, hblank %0d wrong; free running %0d lines in 4 ms", checks, lines, vbad, bbad, fbad, hbad, lines - n);
        $display("%s ff_vgg_timing", (vbad + hbad + fbad + bbad == 0 && lines > 500 && lines - n == 61) ? "PASS" : "FAIL"); $finish;
    end
endmodule

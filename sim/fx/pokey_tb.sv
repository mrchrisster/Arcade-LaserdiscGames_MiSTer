// POKEY: tone periods with every clock, volume-only mode, joined timers, noise period, pots.
`timescale 1ns/1ps
module pokey_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk; logic we = 0; logic [3:0] a = 0; logic [7:0] d = 0; wire [7:0] q; wire [5:0] s; integer bad = 0, t0, t1, n;
    pokey dut (.clk, .reset, .ce(1'b1), .cs(1'b1), .we, .a, .din(d), .q, .snd(s));
    task wr(input [3:0] x, input [7:0] v); @(negedge clk); we = 1; a = x; d = v; @(negedge clk); we = 0; a = 4'hF; endtask
    integer t = 0; always @(posedge clk) t = t + 1;
    // clocks for eight half waves
    task period(input integer want, input string m); begin
        repeat (2) begin @(posedge clk); while (s == 0) @(posedge clk); while (s != 0) @(posedge clk); end t0 = t; repeat (4) begin @(posedge clk); while (s == 0) @(posedge clk); while (s != 0) @(posedge clk); end t1 = t;
        if (t1 - t0 != want) begin bad = bad + 1; $display("FAIL %s: %0d clocks, not %0d", m, t1 - t0, want); end end endtask
    initial begin repeat (4) @(negedge clk); reset = 0; wr(15, 3);
        for (int k = 0; k < 8; k++) wr(k, 0); wr(8, 0);
        wr(0, 9); wr(1, 8'hAF); period(8 * 28 * 10, "64 kHz, AUDF 9"); wr(8, 1); period(8 * 114 * 10, "15 kHz, AUDF 9"); wr(8, 8'h40); period(8 * 13, "1.79 MHz, AUDF 9"); wr(1, 0);
        wr(6, 4); wr(7, 8'hA8); wr(8, 0); period(8 * 28 * 5, "channel 4"); wr(7, 0);
        wr(0, 8'h34); wr(2, 1); wr(3, 8'hA5); wr(8, 8'h50); wr(9, 0); period(8 * (16'h134 + 7), "joined 1 + 2 at 1.79 MHz"); wr(3, 0);
        wr(1, 8'h1F); wr(3, 8'h1F); wr(5, 8'h1F); wr(7, 8'h1F); repeat (4) @(negedge clk); if (s != 60) begin bad = bad + 1; $display("FAIL volume only: %0d", s); end
        wr(8, 0); a = 10; repeat (200) @(negedge clk); n = 0; begin : poly logic [7:0] f [0:63]; logic same; for (int k = 0; k < 64; k++) begin f[k] = q; @(negedge clk); end
            wr(8, 8'h80); a = 10; repeat (20) @(negedge clk); for (int k = 0; k < 64; k++) begin f[k] = q; @(negedge clk); end repeat (511 - 64) @(negedge clk); same = 1; for (int k = 0; k < 64; k++) begin if (f[k] != q) same = 0; @(negedge clk); end
            if (!same) begin bad = bad + 1; $display("FAIL short noise does not repeat after 511"); end end
        wr(11, 0); a = 8; #1 if (q == 0) begin bad = bad + 1; $display("FAIL pot scan not running"); end repeat (114 * 231) @(negedge clk); if (q != 0) begin bad = bad + 1; $display("FAIL pot scan does not end"); end a = 0; #1 if (q != 228) begin bad = bad + 1; $display("FAIL pot %0d", q); end
        if (bad == 0) $display("PASS pokey"); $finish; end
endmodule

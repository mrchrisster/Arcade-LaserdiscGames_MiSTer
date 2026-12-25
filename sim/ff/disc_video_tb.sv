// ff_disc_sync with the VGG counters and the expander. The disc picture is a ramp: colour = pixel / 4.
// Checks lines, fields and picture position, and the expander's formula:
// output at time t after the sync's end shows the input of time (1024 - 2 * pan) / 24 + t / 2 us, one line earlier.
// Blue changes with every film pixel: the zoom must keep nearly all of them (24 MHz sampling, 1024 points a line).
`timescale 1ns/1ps
module disc_video_tb;
    parameter bit FAST = 0;
    logic clk = 0, reset = 1; generate if (FAST) always #41.667 clk = ~clk; else always #6.25 clk = ~clk; endgenerate
    wire hs, vs, fld, fs, ls, act; wire [8:0] line; wire [9:0] px; wire [7:0] py;
    ff_disc_sync #(.CLKS_PER_US(FAST ? 12 : 80)) dut (.clk, .reset, .hsync(hs), .vsync(vs), .field(fld), .field_start(fs), .line_start(ls), .line, .active(act), .px, .py);
    logic hq = 0, load = 0, ex = 0; logic [8:0] pan = 9'h144, used = 9'h144; wire [23:0] rgb; always @(posedge clk) begin hq <= hs; load <= hq & ~hs; end
    wire [7:0] ramp = act ? 8'(px / 4) : 8'd0;
    ff_expander #(.FAST(FAST)) e (.clk, .reset, .line_load(load), .expand(ex), .pan, .disc_rgb({ramp, 8'(py), {8{act & px[0]}}}), .rgb);
    integer bad = 0, n = 0, lines = 0, i, tests = 0; realtime t0 = 0, tl = 0, tf = 0, t; real want, us;
    always @(posedge ls) lines = lines + 1;
    always @(posedge fs) begin
        if (tf > 0 && ($realtime - tf < 16683300 - 200 || $realtime - tf > 16683350 + 200)) begin bad = bad + 1; $display("  field takes %0.3f us", ($realtime - tf) / 1000); end
        tf = $realtime; n = n + 1;
    end
    always @(negedge act) if (n > 0) begin tests = tests + 1; if (px != 719 || ($realtime - tl) < 53200 || ($realtime - tl) > 53460) begin bad = bad + 1; if (bad < 5) $display("  active %0.2f us, px %0d", ($realtime - tl) / 1000, px); end end
    always @(posedge act) tl = $realtime;
    task line_check;       // at the start of a line's visible part, away from edges
        begin
            @(posedge load); t0 = $realtime;
            for (i = 0; i < 50; i = i + 1) begin
                #1000; us = ($realtime - t0) / 1000;
                if (us > 6) begin
                    t = ex ? (1024.0 - 2.0 * used) / 24 + us / 2 : us;     // us after the sync's end
                    want = (t - 4.7) * 13.5 / 4; tests = tests + 1;
                    if (want > 4 && want < 175 && (rgb[23:16] < want - 9 || rgb[23:16] > want + 5)) begin bad = bad + 1; if (bad < 12) $display("  pan %0d t %0.1f: %0d, want %0.1f", pan, us, rgb[23:16], want); end
                end
            end
            if (ex && rgb[15:8] !== {5'((py - 8'd1) >> 3), 3'((py - 8'd1) >> 5)}) begin bad = bad + 1; $display("  line %0d: %0d", py, rgb[15:8]); end
        end
    endtask
    integer steps; logic bq = 0; always @(posedge clk) begin bq <= rgb[7]; if (load) steps <= 0; else if (bq != rgb[7]) steps <= steps + 1; end
    task detail_check;     // from the picture's left edge or the window's start to the end of the line
        begin
            @(posedge load); #50000; i = (50.0 / 2) * 13.5; tests = tests + 1;
            $display("  zoomed line: %0d of about %0d film pixels kept", steps, i);
            if (!FAST && steps < i * 0.95) bad = bad + 1;
        end
    endtask
    initial begin
        #1000 reset = 0; wait (n == 2);
        wait (line == 60); line_check; line_check; ex = 1; repeat (3) @(posedge load); line_check; line_check; detail_check;
        ex = 0; pan = 9'd200; used = pan; @(posedge load); #30000 ex = 1; repeat (3) @(posedge load); line_check; pan = 9'd300; line_check;  // a new pan waits for the next field
        pan = 9'd400; used = pan; ex = 0; @(posedge load); #30000 ex = 1; repeat (3) @(posedge load); line_check;
        wait (n == 4); $display("%s ff_disc_sync, ff_expander: %0d checks, %0d wrong", bad ? "FAIL" : "PASS", tests, bad); $finish;
    end
endmodule

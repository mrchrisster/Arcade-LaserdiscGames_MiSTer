// A stand-in for the race program and the PIF: the jump is shown DELAY turns after it was computed. The rule ff_disc_stream
// uses (one frame per full step of phase + step) must then name the frames ten turns ahead.
`timescale 1ns/1ps
module sr_ahead_tb;
    logic clk = 0, reset = 1, we = 0, tick = 0; always #6.25 clk = ~clk;
    logic [15:0] a = 0, fc = 100; logic [7:0] d = 0; wire [10:0] step; wire [7:0] phase;
    sr_ahead dut (.clk, .reset, .bus_we(we), .bus_a(a), .bus_do(d), .tick, .forecast(fc), .step, .phase);
    integer bad = 0, good = 0, total_bad = 0, n, k, delay, sp, wob, t, pos, acc, st, at, sum; integer q [0:7]; integer guess [0:63];
    task wr(input logic [15:0] aa, input logic [7:0] dd); begin @(negedge clk) a = aa; d = dd; we = 1; @(negedge clk) we = 0; repeat (5) @(negedge clk); end endtask
    initial begin
        for (delay = 0; delay < 4; delay = delay + 1) for (sp = 0; sp < 5; sp = sp + 1) for (wob = 0; wob < 2; wob = wob + 1) begin
            reset = 1; repeat (4) @(negedge clk); reset = 0; acc = 37 * sp; fc = 100; good = 0; bad = 0;
            for (k = 0; k < 8; k = k + 1) q[k] = 0;
            for (t = 0; t < 400; t = t + 1) begin
                st = (sp == 0) ? 'h110 : (sp == 1) ? 'h1C0 : (sp == 2) ? 'h2A3 : (sp == 3) ? 'h399 : 'h400;
                if (wob) st = st - (t % 5);                 // the game's speed is never quite steady
                acc = acc + st; n = acc / 256; acc = acc % 256;
                wr(16'hA137, 8'(st >> 8)); wr(16'hA138, 8'(st)); wr(16'hA131, 8'h55); wr(16'hA132, 8'(acc));
                for (k = 7; k > 0; k = k - 1) q[k] = q[k-1]; q[0] = n;
                fc = fc + 16'(q[delay]);
                @(negedge clk) tick = 1; @(negedge clk) tick = 0; repeat (40) @(negedge clk);
                if (t > 60) begin if (guess[t % 64] == fc) good = good + 1; else bad = bad + 1; end
                at = fc; sum = phase;
                for (k = 0; k < 10; k = k + 1) begin sum = sum + step; at = at + sum / 256; sum = sum % 256; end
                guess[(t + 10) % 64] = at;
            end
            $display("  %s delay %0d speed %0d%s: %0d right, %0d wrong ten turns ahead", (wob ? bad < good / 5 : bad == 0) ? "ok  " : "WRONG", delay, sp, wob ? " unsteady" : "", good, bad);
            if (!(wob ? bad < good / 5 : bad == 0)) total_bad = total_bad + 1;
        end
        $display("%s sr_ahead: %0d wrong", total_bad ? "FAIL" : "PASS", total_bad); $finish;
    end
endmodule

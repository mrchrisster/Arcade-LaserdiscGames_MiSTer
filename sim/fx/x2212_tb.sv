// X2212 pair: recall at power-up, RAM, store, recall, save-file port.
`timescale 1ns/1ps
module x2212_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    logic [7:0] a = 0, din = 0, na = 0, nd = 0; wire [7:0] q, nq; logic we = 0, rc = 0, st = 0, nw = 0; wire stored; integer bad = 0, ns = 0;
    x2212 dut (.clk, .reset, .a, .we, .din, .q, .recall(rc), .store(st), .nv_addr(na), .nv_we(nw), .nv_din(nd), .nv_q(nq), .stored);
    always @(posedge clk) if (stored) ns = ns + 1;
    task wr(input [7:0] x, input [7:0] d); @(negedge clk); a = x; din = d; we = 1; @(negedge clk); we = 0; endtask
    task rd(input [7:0] x, input [7:0] d, input string t); @(negedge clk); a = x; repeat (3) @(negedge clk); if (q !== d) begin bad = bad + 1; $display("FAIL %s: %02x is %02x, not %02x", t, x, q, d); end endtask
    task nrd(input [7:0] x, input [7:0] d, input string t); @(negedge clk); na = x; repeat (3) @(negedge clk); if (nq !== d) begin bad = bad + 1; $display("FAIL %s: %02x is %02x, not %02x", t, x, nq, d); end endtask
    initial begin
        for (int k = 0; k < 256; k++) begin @(negedge clk); na = k; nd = 8'(k * 7 + 3); nw = 1; end @(negedge clk); nw = 0; repeat (3) @(negedge clk); reset = 0; repeat (300) @(negedge clk);
        for (int k = 0; k < 256; k++) rd(k, 8'(k * 7 + 3), "power-up recall");
        for (int k = 0; k < 256; k++) wr(k, 8'(k ^ 8'h5A)); for (int k = 0; k < 256; k++) rd(k, 8'(k ^ 8'h5A), "RAM");
        for (int k = 0; k < 256; k = k + 5) nrd(k, 8'(k * 7 + 3), "EEPROM untouched by RAM writes");
        rc = 1; repeat (300) @(negedge clk); for (int k = 0; k < 256; k++) rd(k, 8'(k * 7 + 3), "recall"); repeat (300) @(negedge clk);
        wr(8'h10, 8'hEE); rc = 0; repeat (300) @(negedge clk); rd(8'h10, 8'hEE, "no recall on the falling edge");
        for (int k = 0; k < 256; k++) wr(k, 8'(200 - k)); st = 1; repeat (300) @(negedge clk); st = 0; repeat (20) @(negedge clk);
        for (int k = 0; k < 256; k++) nrd(k, 8'(200 - k), "store");
        for (int k = 0; k < 256; k++) rd(k, 8'(200 - k), "RAM after store");
        if (ns != 1) begin bad = bad + 1; $display("FAIL stored came %0d times", ns); end
        if (bad == 0) $display("PASS x2212"); $finish;
    end
endmodule

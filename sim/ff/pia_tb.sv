// Unit test for pia6821: direction, data, flags, interrupts and every C2 mode, on both ports.
`timescale 1ns/1ps
module pia_tb;
    logic clk = 0, reset = 1, ce = 0, cs = 0, rnw = 1; logic [1:0] rs = 0; logic [7:0] din = 0, dout;
    logic [7:0] pa_i = 8'hA5, pb_i = 8'h3C; wire [7:0] pa_o, pa_oe, pb_o, pb_oe;
    logic c1 = 0, c2 = 0; wire ca2_o, ca2_oe, cb2_o, cb2_oe, irqa_n, irqb_n;
    integer bad = 0, n = 0; logic [7:0] r; logic B;
    always #5 clk = ~clk;
    pia6821 dut (.clk, .reset, .ce, .cs, .rnw, .rs, .din, .dout, .pa_i, .pa_o, .pa_oe, .ca1(c1), .ca2_i(c2), .ca2_o, .ca2_oe,
                 .pb_i, .pb_o, .pb_oe, .cb1(c1), .cb2_i(c2), .cb2_o, .cb2_oe, .irqa_n, .irqb_n);
    wire c2o = B ? cb2_o : ca2_o, irq_n = B ? irqb_n : irqa_n;
    task cyc(input logic s, rw, r0, input [7:0] d);
        @(negedge clk); cs = s; rnw = rw; rs = {B, r0}; din = d;
        @(negedge clk); ce = 1; #1 r = dout; @(negedge clk); ce = 0; cs = 0; @(negedge clk);
    endtask
    task ck(input string what, input [7:0] got, want);
        n = n + 1; if (got !== want) begin bad = bad + 1; $display("FAIL port %s %s: %02x, want %02x", B ? "B" : "A", what, got, want); end
    endtask
    task set(input l1, l2); @(negedge clk); c1 = l1; c2 = l2; repeat (3) @(negedge clk); endtask
    integer p, k; logic [7:0] ext;
    initial begin
        B = 0; repeat (4) @(negedge clk); reset = 0;
        for (p = 0; p < 2; p = p + 1) begin
            B = p[0]; ext = p ? 8'h3C : 8'hA5;
            set(0, 0);
            cyc(1, 0, 0, 8'hF0); cyc(1, 1, 0, 0); ck("DDR", r, 8'hF0);
            cyc(1, 0, 1, 8'h04); cyc(1, 0, 0, 8'h96); cyc(1, 1, 0, 0); ck("pins", r, 8'h90 | ext & 8'h0F);
            ck("latch", B ? pb_o : pa_o, 8'h96); ck("oe", B ? pb_oe : pa_oe, 8'hF0);
            // C1: all four edge and enable settings
            for (k = 0; k < 4; k = k + 1) begin
                cyc(1, 0, 1, 8'h04 | k[7:0]); set(k[1] ? 0 : 1, 0); cyc(1, 1, 0, 0);
                cyc(1, 1, 1, 0); ck("C1 idle", r, 8'h04 | k[7:0]);
                set(k[1] ? 1 : 0, 0); cyc(1, 1, 1, 0); ck("C1 flag", r, 8'h84 | k[7:0]); ck("C1 irq", {7'd0, irq_n}, {7'd0, ~k[0]});
                cyc(1, 1, 0, 0); cyc(1, 1, 1, 0); ck("C1 cleared", r, 8'h04 | k[7:0]);
                set(k[1] ? 0 : 1, 0); cyc(1, 1, 1, 0); ck("C1 wrong edge", r, 8'h04 | k[7:0]);
            end
            // C2 as input
            for (k = 0; k < 4; k = k + 1) begin
                cyc(1, 0, 1, 8'h04 | k[7:0] << 3); set(0, k[1] ? 0 : 1); cyc(1, 1, 0, 0);
                set(0, k[1] ? 1 : 0); cyc(1, 1, 1, 0); ck("C2 flag", r, 8'h44 | k[7:0] << 3); ck("C2 irq", {7'd0, irq_n}, {7'd0, ~k[0]});
                cyc(1, 1, 0, 0); ck("C2 irq off", {7'd0, irq_n}, 1);
            end
            // C2 as output
            cyc(1, 0, 1, 8'h34); ck("level 0", {7'd0, c2o}, 0); cyc(1, 0, 1, 8'h3C); ck("level 1", {7'd0, c2o}, 1);
            cyc(1, 0, 1, 8'h26); set(0, 0); cyc(1, 1, 0, 0); set(1, 0);          // handshake, C1 rising
            set(0, 0); ck("handshake idle", {7'd0, c2o}, 1);
            cyc(1, B, 0, 8'h11); ck("handshake: other direction", {7'd0, c2o}, 1);
            cyc(1, ~B, 0, 8'h22); ck("handshake low", {7'd0, c2o}, 0);
            repeat (3) cyc(0, 1, 0, 0); ck("handshake holds", {7'd0, c2o}, 0);
            set(1, 0); ck("handshake ends", {7'd0, c2o}, 1); set(0, 0);
            cyc(1, 0, 1, 8'h2C); cyc(1, ~B, 0, 8'h33); ck("pulse low", {7'd0, c2o}, 0);
            cyc(0, 1, 0, 0); ck("pulse ends", {7'd0, c2o}, 1);
            cyc(1, 0, 1, 8'h00); set(0, 0);
        end
        $display("%s pia6821: %0d checks, %0d wrong", bad ? "FAIL" : "PASS", n, bad); $finish;
    end
endmodule

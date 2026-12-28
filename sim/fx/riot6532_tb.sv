// 6532: RAM, ports, timer with all four prescalers and its interrupt, PA7 edge.
`timescale 1ns/1ps
module riot6532_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk; logic [2:0] c = 0; logic ce = 0; always @(posedge clk) begin c <= c + 1; ce <= c == 6; end
    logic cs = 0, we = 0, rs = 0; logic [6:0] a = 0; logic [7:0] din = 0, pai = 8'h7F, pbi = 8'hC3; wire [7:0] q, pao, pae, pbo, pbe; wire irq; integer bad = 0, n; logic [7:0] v;
    riot6532 dut (.clk, .reset, .ce, .cs, .we, .rs_n(rs), .a, .din, .q, .pa_i(pai), .pb_i(pbi), .pa_o(pao), .pa_oe(pae), .pb_o(pbo), .pb_oe(pbe), .irq_n(irq));
    task cyc(input r, input w, input [6:0] x, input [7:0] d); begin cs = 1; rs = r; we = w; a = x; din = d; edgece; v = q; #1 cs = 0; we = 0; end endtask
    task chk(input [7:0] g, input [7:0] e, input string t); if (g !== e) begin bad = bad + 1; $display("FAIL %s: %02x, not %02x", t, g, e); end endtask
    task edgece; begin @(posedge clk); while (!ce) @(posedge clk); end endtask
    integer pre [0:3];
    initial begin pre[0] = 1; pre[1] = 8; pre[2] = 64; pre[3] = 1024;
        repeat (20) @(posedge clk); #1 reset = 0; edgece; #1;
        for (int k = 0; k < 128; k++) cyc(0, 1, k, k * 3 + 1); for (int k = 0; k < 128; k++) begin cyc(0, 0, k, 0); chk(v, 8'(k * 3 + 1), "RAM"); end
        cyc(1, 1, 7'h01, 8'h0F); cyc(1, 1, 7'h00, 8'hA5); cyc(1, 0, 7'h00, 0); chk(v, 8'h75, "port A mixes pins and latch"); cyc(1, 0, 7'h01, 0); chk(v, 8'h0F, "DDRA");
        cyc(1, 1, 7'h03, 8'hF0); cyc(1, 1, 7'h02, 8'h5A); cyc(1, 0, 7'h02, 0); chk(v, 8'h53, "port B");
        for (int p = 0; p < 4; p++) begin
            cyc(1, 1, {3'b001, 2'b11, 2'(p)}, 8'd5); n = 0;               // timer with interrupt
            while (irq && n < 8000) begin edgece; #1 n = n + 1; end
            if (n < 5 * pre[p] || n > 5 * pre[p] + 2) begin bad = bad + 1; $display("FAIL prescaler %0d: interrupt after %0d cycles", pre[p], n); end
            cyc(1, 0, 7'h05, 0); chk(v & 8'h80, 8'h80, "timer flag"); chk({7'd0, irq}, 0, "flag read keeps the interrupt");
            cyc(1, 0, 7'h0C, 0); if (v < 8'hF8) begin bad = bad + 1; $display("FAIL timer goes on by ones after the end: %02x", v); end
            chk({7'd0, irq}, 1, "timer read ends the interrupt"); end
        cyc(1, 1, 7'h14, 8'd3); repeat (20) edgece; chk({7'd0, irq}, 1, "timer without interrupt");
        cyc(1, 1, 7'h07, 0); cyc(1, 0, 7'h05, 0); pai = 8'hFF; repeat (3) edgece; #1 chk({7'd0, irq}, 0, "PA7 rising"); cyc(1, 0, 7'h05, 0); chk(v & 8'h40, 8'h40, "PA7 flag"); #1 chk({7'd0, irq}, 1, "PA7 flag cleared by reading");
        pai = 8'h7F; repeat (3) edgece; #1 chk({7'd0, irq}, 1, "no interrupt on the other edge");
        if (bad == 0) $display("PASS riot6532"); $finish;
    end
endmodule

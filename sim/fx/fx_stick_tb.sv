// The yoke: centre, stick, D-pad with return, mouse, swapped pitch.
`timescale 1ns/1ps
module fx_stick_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk; logic [24:0] m = 0; logic [15:0] st = 0; logic [3:0] pad = 0; logic inv = 0; wire [7:0] p, r; wire [1:0] b; integer bad = 0;
    fx_stick #(.CLK_HZ(6000)) dut (.clk, .reset, .ps2_mouse(m), .stick(st), .pad, .speed(2'd0), .inv_y(inv), .pitch(p), .roll(r), .mouse_btn(b));
    task chk(input [7:0] y, input [7:0] x, input string t); if (p !== y || r !== x) begin bad = bad + 1; $display("FAIL %s: pitch %02x roll %02x, not %02x %02x", t, p, r, y, x); end endtask
    task go; repeat (4000) @(negedge clk); endtask
    initial begin repeat (4) @(negedge clk); reset = 0; go; chk(8'h80, 8'h80, "centre");
        st = {8'h7F, 8'h81}; go; chk(8'hFF, 8'h01, "stick down left"); st = {8'h80, 8'h7F}; go; chk(8'h00, 8'hFF, "stick up right"); inv = 1; go; chk(8'hFF, 8'hFF, "swapped"); inv = 0;
        st = {8'd5, 8'hFA}; go; if (p < 8'h7E || p > 8'h86 || r < 8'h78 || r > 8'h81) begin bad = bad + 1; $display("FAIL near the centre: %02x %02x", p, r); end st = 0; go; chk(8'h80, 8'h80, "stick back");
        pad = 4'b1001; go; chk(8'h00, 8'hFF, "pad up right"); pad = 4'b0110; go; chk(8'hFF, 8'h00, "pad down left"); pad = 0; go; chk(8'h80, 8'h80, "springs");
        m = {1'b1, 8'd20, 8'd50, 8'h01}; go; chk(8'h80 - 8'd10, 8'h80 + 8'd25, "mouse up right and stays"); if (b != 1) begin bad = bad + 1; $display("FAIL button"); end
        m = {1'b0, 8'd0, 8'd0, 8'h00}; go; chk(8'h76, 8'h99, "mouse button only"); st = {8'h00, 8'h40}; go; chk(8'h80, 8'hC0, "stick takes over");
        if (bad == 0) $display("PASS fx_stick"); $finish; end
endmodule

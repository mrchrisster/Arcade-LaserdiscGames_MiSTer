// Stands in for the 22VP931 where the test is not about the player: plays on, sends the frame code each field like the real program.
module ldp_22vp931 #(parameter int CLKS_PER_US = 80, XTAL_DIV = 1, HALF_SLOW = 60, HALF_FAST = 10, FIRST_FRAME = 1000)
(
    input logic clk, reset, ce_11m, dl_we, input logic [10:0] dl_addr, input logic [7:0] dl_data, input logic field_start, code_field, line_start, input logic [8:0] line,
    input logic [7:0] wdata, input logic wr, rd, output logic [7:0] rdata, output logic dav, dak, output logic [16:0] frame, output logic moving, output logic [2:0] unmute
);
    assign moving = 0; assign unmute = 3'd7; assign dak = 1;
    logic [2:0] n; logic [23:0] c; integer d;
    always @(posedge clk) if (reset) begin frame <= FIRST_FRAME; dav <= 0; n <= 6; rdata <= 0; end else begin
        if (field_start && code_field) frame <= frame + 1;
        if (line_start && line == 20) begin d = frame; c = {code_field ? 4'hF : 4'hA, 4'(8 + d / 10000), 4'(d / 1000 % 10), 4'(d / 100 % 10), 4'(d / 10 % 10), 4'(d % 10)}; n <= 0; end
        if (rd) dav <= 0;
        else if (!dav && n < 6 && line_start && line > 20) begin dav <= 1; n <= n + 1; rdata <= n == 0 ? c[23:16] : n == 1 ? c[15:8] : n == 2 ? c[7:0] : 8'h00; end
    end
endmodule

//============================================================================
// fx_stick.sv - the flight yoke's two pots from an analog stick, a D-pad or a mouse.
//
// 80h = centre, 00h = up and left, FFh = down and right. The yoke has springs: with
// the D-pad it moves out while held (0.35 s to the end) and returns when let go. A
// mouse moves it and it stays. The device that moved last has the yoke.
//============================================================================
module fx_stick
#(
    parameter int CLK_HZ = 80_000_000
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic [24:0] ps2_mouse,          // [24] toggles per packet, [23:16] dY up, [15:8] dX, [5:4] signs
    input  logic [15:0] stick,              // Y [15:8], X [7:0], -128..127, down and right positive
    input  logic  [3:0] pad,                // up, down, left, right
    input  logic  [1:0] speed,              // mouse: 0 normal, 1 slow, 2 fast
    input  logic        inv_y,
    output logic  [7:0] pitch, roll,
    output logic  [1:0] mouse_btn           // right, left
);
    logic [9:0] x, y;                       // two bits after the point
    logic       mq, use_mouse;
    logic [31:0] div;
    localparam int STEP = CLK_HZ / 1500;
    wire        t = (div == 32'(STEP - 1));

    function automatic logic [9:0] add(input logic [9:0] p, input logic signed [11:0] d);
        logic signed [12:0] s;
        s = $signed({3'b000, p}) + 13'(d);
        return (s < 0) ? 10'd0 : (s > 13'sd1023) ? 10'd1023 : s[9:0];
    endfunction
    function automatic logic signed [11:0] scale(input logic signed [8:0] d, input logic [1:0] sp);
        return (sp == 2'd1) ? 12'(d) : (sp == 2'd2) ? 12'(d) <<< 2 : 12'(d) <<< 1;
    endfunction
    // towards the end while held, else back to where the analog stick stands
    function automatic logic [9:0] spring(input logic [9:0] p, input logic neg, input logic pos, input logic signed [7:0] s);
        logic [9:0] rest;
        rest = {~s[7], s[6:0], 2'b00};
        if (neg & ~pos) return (p < 10'd2) ? 10'd0 : p - 10'd2;
        if (pos & ~neg) return (p > 10'd1021) ? 10'd1023 : p + 10'd2;
        if (s > 8'sd8 || s < -8'sd8) return rest;
        return (p > rest + 10'd3) ? p - 10'd4 : (p + 10'd3 < rest) ? p + 10'd4 : rest;
    endfunction

    wire signed [8:0] dx = {ps2_mouse[4], ps2_mouse[15:8]};
    wire signed [8:0] dy = {ps2_mouse[5], ps2_mouse[23:16]};
    always_ff @(posedge clk) begin
        mq  <= ps2_mouse[24];
        div <= t ? 32'd0 : div + 32'd1;
        if (reset) begin
            x <= 10'd512;  y <= 10'd512;  use_mouse <= 1'b0;  div <= 32'd0;
        end else if (mq != ps2_mouse[24]) begin
            if (ps2_mouse[23:8] != 16'd0) begin
                use_mouse <= 1'b1;
                x <= add(x, scale(dx, speed));
                y <= add(y, -scale(dy, speed));
            end
        end else if (pad != 4'd0 || $signed(stick[7:0]) > 8'sd30 || $signed(stick[7:0]) < -8'sd30 || $signed(stick[15:8]) > 8'sd30 || $signed(stick[15:8]) < -8'sd30)
            use_mouse <= 1'b0;
        if (~reset & t & ~use_mouse) begin
            x <= spring(x, pad[1], pad[0], stick[7:0]);
            y <= spring(y, pad[3], pad[2], stick[15:8]);
        end
        roll      <= x[9:2];
        pitch     <= y[9:2] ^ {8{inv_y}};
        mouse_btn <= ps2_mouse[1:0];
    end
endmodule

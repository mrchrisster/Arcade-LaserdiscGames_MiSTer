//============================================================================
// ff_gun.sv - the gun's position from a mouse, an analog stick or a D-pad.
//
// The cabinet gives each axis as a 6-bit Gray code, 0 = left and top. The device
// that moved last has the sight.
//============================================================================
module ff_gun
#(
    parameter int CLK_HZ = 80_000_000
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic [24:0] ps2_mouse,          // [24] toggles per packet, [23:16] dY up, [15:8] dX, [5:4] signs
    input  logic [15:0] stick,              // Y [15:8], X [7:0], -128..127, 0 = centre
    input  logic  [3:0] pad,                // up, down, left, right
    input  logic  [1:0] speed,              // mouse: 0 normal, 1 slow, 2 fast, 3 fastest
    input  logic        inv_x, inv_y,
    output logic  [5:0] code_x, code_y,
    output logic        mouse_fire, mouse_alt
);
    // position with 6 fraction bits: 0..4095
    logic [11:0] x, y;
    logic        mq;
    logic [15:0] stick_q;
    logic [18:0] div;
    localparam int PAD_DIV = CLK_HZ / 1500;     // one step of 1/64 position: across the screen in 1.4 s

    function automatic logic [11:0] move(input logic [11:0] p, input logic signed [13:0] d);
        logic signed [14:0] s;
        s = $signed({3'b000, p}) + 15'(d);
        return (s < 0) ? 12'd0 : (s > 15'sd4095) ? 12'd4095 : s[11:0];
    endfunction
    function automatic logic signed [13:0] scale(input logic signed [8:0] d, input logic [1:0] sp);
        case (sp)
            2'd0:    return 14'(d) <<< 2;       // 1024 counts across the screen
            2'd1:    return 14'(d) <<< 1;
            2'd2:    return (14'(d) <<< 2) + (14'(d) <<< 1);
            default: return 14'(d) <<< 3;
        endcase
    endfunction
    // -127..127 to 0..4095, with the last 10% of the way at the edge
    function automatic logic [11:0] absolute(input logic signed [7:0] s);
        logic signed [14:0] p;
        p = 15'sd2048 + (15'(s) <<< 4) + (15'(s) <<< 1);
        return (p < 0) ? 12'd0 : (p > 15'sd4095) ? 12'd4095 : p[11:0];
    endfunction
    function automatic logic far(input logic signed [7:0] a, input logic signed [7:0] b);
        logic signed [8:0] d;
        d = 9'(a) - 9'(b);
        return (d > 9'sd3) || (d < -9'sd3);
    endfunction

    wire signed [8:0] dx = {ps2_mouse[4], ps2_mouse[15:8]};
    wire signed [8:0] dy = {ps2_mouse[5], ps2_mouse[23:16]};
    logic use_stick;
    always_ff @(posedge clk) begin
        mq <= ps2_mouse[24];
        if (reset) begin
            x <= 12'd2048;  y <= 12'd2048;  div <= 19'd0;  use_stick <= 1'b0;  stick_q <= stick;
        end else begin
            div <= (div == 19'(PAD_DIV - 1)) ? 19'd0 : div + 19'd1;
            if (far(stick[7:0], stick_q[7:0]) || far(stick[15:8], stick_q[15:8])) begin
                stick_q <= stick;  use_stick <= 1'b1;
            end
            if (mq != ps2_mouse[24]) begin
                if (ps2_mouse[23:8] != 16'd0) use_stick <= 1'b0;
                x <= move(x, scale(dx, speed));
                y <= move(y, -scale(dy, speed));
            end else if (pad != 4'd0) begin
                use_stick <= 1'b0;
                if (div == 19'd0) begin
                    x <= move(x, pad[0] ? 14'sd2 : pad[1] ? -14'sd2 : 14'sd0);
                    y <= move(y, pad[2] ? 14'sd2 : pad[3] ? -14'sd2 : 14'sd0);
                end
            end else if (use_stick) begin
                x <= absolute(stick[7:0]);
                y <= absolute(stick[15:8]);
            end
        end
    end

    wire [5:0] px = x[11:6] ^ {6{inv_x}};
    wire [5:0] py = y[11:6] ^ {6{inv_y}};
    always_ff @(posedge clk) begin
        code_x     <= px ^ (px >> 1);
        code_y     <= py ^ (py >> 1);
        mouse_fire <= ps2_mouse[0];
        mouse_alt  <= ps2_mouse[1];
    end
endmodule

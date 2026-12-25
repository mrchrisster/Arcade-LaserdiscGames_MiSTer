//============================================================================
// sr_controls.sv - handlebar, throttle and brake from an analog stick, a mouse,
// a pad or keys.
//
// The handlebar gives a 6-bit Gray code, 0 = full left. The throttle gives four bits
// of Gray code, 0 = closed. The brake's two lines are 11 = off, 00 = full.
// Checked against the program's tables at 09BD, 1E35 and 1E2D.
//============================================================================
module sr_controls
#(
    parameter int CLK_HZ = 80_000_000
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic [24:0] ps2_mouse,
    input  logic [15:0] stick,              // Y [15:8], X [7:0], up is negative
    input  logic        left, right, gas, brake,
    input  logic  [1:0] speed,              // mouse: 0 normal, 1 slow, 2 fast, 3 fastest
    output logic  [5:0] steer_code,
    output logic  [3:0] gas_code,
    output logic  [1:0] brake_code
);
    logic [11:0] x;                         // position with 6 fraction bits, 2048 = straight on
    logic  [9:0] g, b;                      // 0..1023
    logic        mq, use_mouse;
    logic [17:0] div;
    localparam int TICK = CLK_HZ / 1000;
    wire         tick = (div == 18'(TICK - 1));
    wire signed [8:0]  dx = {ps2_mouse[4], ps2_mouse[15:8]};
    wire signed [7:0]  sx = stick[7:0], sy = stick[15:8];
    wire         stick_x = (sx > 8'sd10) || (sx < -8'sd10);
    wire         stick_y = (sy > 8'sd20) || (sy < -8'sd20);

    function automatic logic [11:0] clamp(input logic signed [14:0] s);
        return (s < 0) ? 12'd0 : (s > 15'sd4095) ? 12'd4095 : s[11:0];
    endfunction
    function automatic logic signed [14:0] scale(input logic signed [8:0] d, input logic [1:0] sp);
        case (sp)
            2'd0:    return 15'(d) <<< 2;
            2'd1:    return 15'(d) <<< 1;
            2'd2:    return (15'(d) <<< 2) + (15'(d) <<< 1);
            default: return 15'(d) <<< 3;
        endcase
    endfunction
    logic [11:0] push;
    logic  [9:0] g_max;
    always_ff @(posedge clk) begin
        push  <= 12'((-(12'(sy)) - 12'sd20) * 12'sd11);                              // stick up opens the throttle
        g_max <= (sy >= -8'sd20) ? 10'd0 : (push > 12'd1023) ? 10'd1023 : push[9:0];
    end
    wire       gas_i = gas | (use_mouse & ps2_mouse[0]);
    wire       brk_i = brake | (use_mouse & ps2_mouse[2]) | (sy > 8'sd60);

    always_ff @(posedge clk) begin
        mq  <= ps2_mouse[24];
        div <= tick ? 18'd0 : div + 18'd1;
        if (reset) begin
            x <= 12'd2048;  g <= 10'd0;  b <= 10'd0;  div <= 18'd0;  use_mouse <= 1'b0;
        end else begin
            if (mq != ps2_mouse[24]) begin
                use_mouse <= 1'b1;
                x <= clamp($signed({3'd0, x}) + scale(dx, speed));
            end else if (left | right) begin                                            // full lock in 0.3 s
                use_mouse <= 1'b0;
                if (tick) x <= clamp($signed({3'd0, x}) + (left ? -15'sd7 : 15'sd7));
            end else if (stick_x) begin
                use_mouse <= 1'b0;
                x <= clamp(15'sd2048 + (15'(sx) <<< 4) + (15'(sx) <<< 1));
            end else if (!use_mouse && tick)                                            // let go: back to the middle
                x <= (x > 12'd2058) ? x - 12'd10 : (x < 12'd2038) ? x + 12'd10 : 12'd2048;

            if (tick) begin                 // the grip turns fully in a quarter of a second
                if (gas_i)            g <= (g > 10'd1019) ? 10'd1023 : g + 10'd4;
                else if (11'(g) > 11'(g_max) + 11'd4 || (g != 10'd0 && g_max == 10'd0)) g <= (g < 10'd8) ? 10'd0 : g - 10'd8;
                else if (g < g_max)   g <= (g_max - g > 10'd8) ? g + 10'd8 : g_max;
                if (brk_i)            b <= (b > 10'd1015) ? 10'd1023 : b + 10'd8;
                else                  b <= (b < 10'd16) ? 10'd0 : b - 10'd16;
            end
        end
    end
    always_ff @(posedge clk) begin
        steer_code <= x[11:6] ^ (x[11:6] >> 1);
        gas_code   <= g[9:6] ^ (g[9:6] >> 1);
        brake_code <= (b < 10'd256) ? 2'b11 : (b < 10'd768) ? 2'b10 : 2'b00;
    end
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = &{1'b0, stick_y, ps2_mouse[23:16], ps2_mouse[7:5], ps2_mouse[3], ps2_mouse[1]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

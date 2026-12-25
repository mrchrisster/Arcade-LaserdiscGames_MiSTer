//============================================================================
// sr_status.sv - 16 hexadecimal digits in the picture, for tests.
//============================================================================
module sr_status
(
    input  logic        clk,
    input  logic        ce,
    input  logic  [9:0] x,              // from the left edge
    input  logic  [8:0] y,
    input  logic [63:0] value,
    output logic        area, dot
);
    // 3 x 5 dots, top row in the high bits
    function automatic logic [14:0] font(input logic [3:0] d);
        case (d)
            4'h0: font = 15'b111_101_101_101_111;  4'h1: font = 15'b010_110_010_010_111;  4'h2: font = 15'b111_001_111_100_111;
            4'h3: font = 15'b111_001_011_001_111;  4'h4: font = 15'b101_101_111_001_001;  4'h5: font = 15'b111_100_111_001_111;
            4'h6: font = 15'b111_100_111_101_111;  4'h7: font = 15'b111_001_010_010_010;  4'h8: font = 15'b111_101_111_101_111;
            4'h9: font = 15'b111_101_111_001_111;  4'hA: font = 15'b010_101_111_101_101;  4'hB: font = 15'b110_101_110_101_110;
            4'hC: font = 15'b111_100_100_100_111;  4'hD: font = 15'b110_101_101_101_110;  4'hE: font = 15'b111_100_110_100_111;
            default: font = 15'b111_100_110_100_100;
        endcase
    endfunction
    // a digit is 16 wide (dots of 4) and 5 rows of 2 lines high, from 64,20
    wire  [9:0] xx = x - 10'd64;
    wire  [8:0] yy = y - 9'd20;
    logic [14:0] f;
    logic  [1:0] cx;
    logic  [2:0] cy;
    logic        in1;
    logic [63:0] v;
    always_ff @(posedge clk) begin
        if (y == 9'd0) v <= value;
        if (ce) begin
            f   <= font(4'(v >> {~xx[7:4], 2'b00}));
            cx  <= xx[3:2];  cy <= yy[3:1];
            in1 <= (xx < 10'd256) && (yy < 9'd12);
            area <= in1;
            dot  <= in1 && (cx != 2'd3) && (cy < 3'd5) && f[4'd14 - 4'(cy) * 4'd3 - 4'(cx)];
        end
    end
endmodule

//============================================================================
// ff_disc_sync.sv - NTSC sync as the laserdisc player sends it, and the position
// in the picture. 525 lines interlaced, half line = 31.7778 us.
//
// Lines count from the field's vertical blanking; field 0 is the first (upper) field.
//============================================================================
module ff_disc_sync
#(
    parameter int CLKS_PER_US = 80              // 80, or 12 for simulation
)
(
    input  logic       clk,
    input  logic       reset,
    output logic       hsync,
    output logic       vsync,
    output logic       field,
    output logic       field_start,             // one clk
    output logic       line_start,              // one clk
    output logic [8:0] line,                    // 0-262
    output logic       active,                  // disc picture
    output logic [9:0] px,                      // 0-719
    output logic [7:0] py                       // 0-239
);
    // 31.7778 us = 286 / 9 us
    localparam int HALF   = CLKS_PER_US * 286 / 9;
    localparam int REST   = CLKS_PER_US * 286 % 9;
    localparam int SYNC   = CLKS_PER_US * 47 / 10;
    localparam int LEFT   = CLKS_PER_US * 94 / 10;      // sync start to the first pixel
    logic [12:0] cnt;                           // within a half line
    logic  [3:0] rest;
    logic [10:0] hl;                            // half line in the frame, 0-1049
    logic [13:0] x;                             // clks since the line started
    localparam int PSTEP = 27 / (2 * CLKS_PER_US);      // pixels per clk: 13.5 / CLKS_PER_US
    logic  [8:0] pacc;
    wire   [8:0] pacc_n = pacc + 9'(27 % (2 * CLKS_PER_US));
    wire         carry  = (pacc_n >= 9'(2 * CLKS_PER_US));
    wire   [9:0] px_n   = px + 10'(PSTEP) + 10'(carry);

    wire last = (cnt == 13'(HALF - 1) + 13'(rest >= 4'd9));
    wire [9:0] hf = 10'((hl >= 11'd525) ? hl - 11'd525 : hl);                // half lines since the field began
    wire blank_v  = (hf < 10'd18);
    always_ff @(posedge clk) begin
        field_start <= 1'b0;  line_start <= 1'b0;
        if (reset) begin
            cnt <= 13'd0;  rest <= 4'(REST);  hl <= 11'd0;  x <= 14'd0;  hsync <= 1'b0;  vsync <= 1'b0;
            field <= 1'b0;  line <= 9'd0;  active <= 1'b0;  px <= 10'd0;  py <= 8'd0;  pacc <= 9'd0;
        end else begin
            x <= x + 14'd1;
            if (last) begin
                cnt  <= 13'd0;
                rest <= ((rest >= 4'd9) ? rest - 4'd9 : rest) + 4'(REST);
                hl   <= (hl == 11'd1049) ? 11'd0 : hl + 11'd1;
                if (hl[0]) x <= 14'd0;       // a scan line starts on every even half line
            end else
                cnt <= cnt + 13'd1;
            if (cnt == 13'd0) begin
                if (hf == 10'd0) begin
                    field_start <= 1'b1;  field <= (hl != 11'd0);  line <= 9'd0;  line_start <= 1'b1;
                end else if (~hl[0]) begin
                    line_start <= 1'b1;
                    if (~(hf == 10'd1)) line <= line + 9'd1;
                end
            end
            hsync <= (~hl[0] | blank_v) & (cnt < 13'(SYNC));
            // the separator's vertical output lags the serrated pulse a little
            if (cnt == 13'(SYNC + CLKS_PER_US)) begin
                if (hf == 10'd8)  vsync <= 1'b1;
                if (hf == 10'd13) vsync <= 1'b0;
            end
            // 13.5 MHz pixels, 240 lines from line 21 of the field
            if (x == 14'(LEFT)) begin
                px   <= 10'd0;  pacc <= 9'd0;
                if (line >= 9'd21 && line < 9'd261) begin
                    active <= 1'b1;  py <= 8'(line - 9'd21);
                end
            end else if (active) begin
                pacc <= pacc_n - (carry ? 9'(2 * CLKS_PER_US) : 9'd0);
                px   <= px_n;
                if (px_n > 10'd719) begin
                    active <= 1'b0;  px <= 10'd719;
                end
            end
        end
    end
endmodule

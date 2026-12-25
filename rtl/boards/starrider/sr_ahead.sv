//============================================================================
// sr_ahead.sv - which disc frames Star Rider will show after the next one.
//
// In a race the main program moves the disc itself. Once a turn (0701-074C) it
// adds the step A137 (frames, 8 bits after the point) to its position A130-A132
// and sends the PIF the number of whole frames. So the fraction left in A132 and
// the step tell all later jumps, as long as the speed stays the same.
//
// The jump reaches the disc some turns later. How many is found by comparison:
// each possible delay foretells the next jump, and the one that is right most of
// the time is used.
//============================================================================
module sr_ahead
(
    input  logic        clk,
    input  logic        reset,
    input  logic        bus_we,             // main CPU writes
    input  logic [15:0] bus_a,
    input  logic  [7:0] bus_do,
    input  logic        tick,               // once a turn, when the forecast has been made
    input  logic [15:0] forecast,
    output logic [10:0] step,               // frames per turn, 8 bits after the point
    output logic  [7:0] phase               // the fraction when the forecast frame has been reached
);
    logic [15:0] st;
    logic  [7:0] fr;
    always_ff @(posedge clk)
        if (reset) begin
            st <= 16'd0;  fr <= 8'd0;
        end else if (bus_we) begin
            if (bus_a == 16'hA137) st[15:8] <= bus_do;
            if (bus_a == 16'hA138) st[7:0]  <= bus_do;
            if (bus_a == 16'hA132) fr       <= bus_do;
        end
    wire [10:0] now = (st > 16'h0400) ? 11'h400 : st[10:0];

    logic [15:0] fc_q;
    logic  [7:0] h [0:3];                   // the fraction at the last ticks
    logic  [2:0] guess [0:3];
    logic  [3:0] score [0:3];
    logic  [1:0] best, i;
    logic  [2:0] s;
    logic [15:0] moved;
    logic [10:0] sum;
    assign sum = {3'd0, h[i]} + step;
    always_ff @(posedge clk)
        if (reset) begin
            step <= 11'd0;  phase <= 8'd0;  fc_q <= 16'd0;  best <= 2'd0;  i <= 2'd0;  s <= 3'd0;  moved <= 16'd0;
            for (int k = 0; k < 4; k++) begin h[k] <= 8'd0;  guess[k] <= 3'd0;  score[k] <= 4'd0; end
        end else case (s)
            3'd0: if (tick) begin
                moved <= forecast - fc_q;  fc_q <= forecast;  i <= 2'd0;  s <= 3'd1;
            end
            3'd1: begin                     // were the guesses of the last turn right?
                if (step > 11'h100) begin
                    if (moved != 16'(guess[i])) score[i] <= (score[i] > 4'd4) ? score[i] - 4'd4 : 4'd0;
                    else if (!(&score[i]))      score[i] <= score[i] + 4'd1;
                end
                i <= i + 2'd1;
                if (&i) s <= 3'd2;
            end
            3'd2: begin
                if (score[i] > score[best]) best <= i;
                i <= i + 2'd1;
                if (&i) s <= 3'd3;
            end
            3'd3: begin
                step <= now;
                h[0] <= fr;  h[1] <= h[0];  h[2] <= h[1];  h[3] <= h[2];
                s <= 3'd4;
            end
            3'd4: begin
                phase    <= h[best];
                guess[i] <= sum[10:8];
                i <= i + 2'd1;
                if (&i) s <= 3'd0;
            end
            default: s <= 3'd0;
        endcase
endmodule

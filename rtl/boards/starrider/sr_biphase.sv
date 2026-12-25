//============================================================================
// sr_biphase.sv - VGG sheet 5: reads the biphase ("Manchester") codes in the
// disc's picture into the 6810 at CB00-CB7F.
//
// A bit takes 2 us and is 1 when the level rises in its middle. The first bit of
// a line must be 1; its edge starts the clock. After an accepted edge the decoder
// ignores edges for 1.5 us, so it skips those between two bits. U38 collects the
// bits, U23 takes every eighth, U3/U20 count the bytes.
//============================================================================
module sr_biphase
#(
    parameter int CLKS_PER_US = 80
)
(
    input  logic       clk,
    input  logic       reset,
    input  logic       ntsc,            // comparator U85: 1 = bright
    input  logic       window,          // lines with codes
    input  logic       hblank,
    input  logic       clear,           // start of the byte counter
    input  logic [6:0] addr,            // CPU
    output logic [7:0] q
);
    localparam int HOLD  = CLKS_PER_US * 3 / 2;     // no new edge before this
    localparam int SAMP  = CLKS_PER_US / 4;         // level taken after the edge
    localparam int LOST  = CLKS_PER_US * 3;         // no edge for so long: the code has ended
    logic [2:0] s;
    logic [8:0] t;
    logic       run;
    logic [2:0] n;
    logic [6:0] sr, cnt;
    logic [7:0] ram [0:127];
    wire        on   = window & ~hblank;
    wire        lvl  = s[1];
    wire        edge_i = s[2] ^ s[1];
    wire        samp = run & (t == 9'(SAMP));

    always_ff @(posedge clk) begin
        s <= {s[1:0], ntsc};
        if (reset | ~on) begin
            run <= 1'b0;  t <= 9'd0;  n <= 3'd0;
        end else if (!run) begin
            t <= 9'd0;
            if (edge_i & lvl) run <= 1'b1;
        end else begin
            if (edge_i & t >= 9'(HOLD)) t <= 9'd0;
            else if (t == 9'(LOST)) begin run <= 1'b0;  n <= 3'd0; end
            else t <= t + 9'd1;
            if (samp) begin
                sr <= {sr[5:0], lvl};  n <= n + 3'd1;
            end
        end
        if (reset | clear)            cnt <= 7'd0;
        else if (samp && n == 3'd7)   cnt <= cnt + 7'd1;
        if (samp && n == 3'd7 && !reset) ram[cnt] <= {sr, lvl};
    end
    always_ff @(posedge clk) q <= window ? 8'hFF : ram[addr];
endmodule

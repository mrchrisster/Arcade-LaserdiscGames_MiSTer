//============================================================================
// fx_crt_sync.sv - the board's sync made fit for a television and for MiSTer's
// composite sync. Not on the original board.
//
// The board's horizontal pulse lasts 8.9 us, up to the picture's edge, and one
// field's vertical pulse starts 0.2 us after a horizontal one. sys/sys_top.v's
// csync then loses that vertical pulse's first line: the field starts a whole line
// late instead of half a line early, and the fields change places on a CRT.
// Here the horizontal pulse lasts 4.7 us and the vertical one starts 5.7 us later,
// in both fields alike, so the half line between the fields stays.
//============================================================================
module fx_crt_sync
#(
    parameter int H_LEN   = 67,             // in ce clocks of 14.318 MHz
    parameter int V_DELAY = 82
)
(
    input  logic clk,
    input  logic ce,
    input  logic hs_in, vs_in,
    output logic hs_out, vs_out             // change with ce; hs_out is one ce behind hs_in
);
    logic       hs_q = 1'b0;
    logic [6:0] hn = 7'd0, vn = 7'd0;
    initial begin hs_out = 1'b0;  vs_out = 1'b0; end
    always_ff @(posedge clk)
        if (ce) begin
            hs_q <= hs_in;
            if (hs_in & ~hs_q)    begin hs_out <= 1'b1;  hn <= 7'(H_LEN - 1); end
            else if (hn != 7'd0)  hn <= hn - 7'd1;
            else                  hs_out <= 1'b0;
            if (vs_in == vs_out)  vn <= 7'(V_DELAY);
            else if (vn != 7'd0)  vn <= vn - 7'd1;
            else                  vs_out <= vs_in;
        end
endmodule

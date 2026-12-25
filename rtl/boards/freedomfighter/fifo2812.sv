//============================================================================
// fifo2812.sv - 2812 FIFO, 32 x 8. The oldest byte stands at the output; the
// falling edge of pd drops it. The last byte stays on q when the FIFO is empty.
//============================================================================
module fifo2812
(
    input  logic       clk,
    input  logic       reset,
    input  logic       wr,
    input  logic [7:0] din,
    input  logic       pd,
    output logic [7:0] q,
    output logic       flag,        // 14 or more bytes stored
    output logic       ready        // room for a byte
);
    logic [7:0] mem [0:31];
    logic [4:0] wp, rp;
    logic [5:0] n;
    logic       pd_q;
    wire        push = wr & ready;
    wire        pop  = pd_q & ~pd & (n != 6'd0);
    assign ready = (n < 6'd32);
    assign flag  = (n >= 6'd14);
    always_ff @(posedge clk) begin
        pd_q <= pd;
        if (push) mem[wp] <= din;
        if (reset) begin
            wp <= 5'd0;  rp <= 5'd0;  n <= 6'd0;  q <= 8'd0;  pd_q <= 1'b0;
        end else begin
            if (push) wp <= wp + 5'd1;
            if (pop)  rp <= rp + 5'd1;
            n <= n + 6'(push) - 6'(pop);
            if (n != 6'd0) q <= mem[rp];
        end
    end
endmodule

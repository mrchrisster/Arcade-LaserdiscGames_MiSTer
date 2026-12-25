//============================================================================
// ff_ram.sv - dual-port RAM with registered outputs, inferred as M10K.
// A port that writes sees its new data (the template Quartus 17 accepts for two write ports).
//============================================================================
module ff_ram
#(
    parameter int AW = 10,
    parameter int DW = 8
)
(
    input  logic          clk,
    input  logic [AW-1:0] a_addr,
    input  logic          a_we,
    input  logic [DW-1:0] a_din,
    output logic [DW-1:0] a_q,
    input  logic [AW-1:0] b_addr,
    input  logic          b_we,
    input  logic [DW-1:0] b_din,
    output logic [DW-1:0] b_q
);
    logic [DW-1:0] mem [0:(1<<AW)-1];

    always_ff @(posedge clk) begin
        if (a_we) begin
            mem[a_addr] <= a_din;
            a_q <= a_din;
        end else
            a_q <= mem[a_addr];
    end
    always_ff @(posedge clk) begin
        if (b_we) begin
            mem[b_addr] <= b_din;
            b_q <= b_din;
        end else
            b_q <= mem[b_addr];
    end
endmodule

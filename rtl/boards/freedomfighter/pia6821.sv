//============================================================================
// pia6821.sv - Motorola 6821 PIA, fully synchronous.
//
// ce is the falling edge of the CPU's E clock: register reads and writes take
// effect there. dout is combinational and must be sampled at ce. The control
// inputs are sampled on every clk, so a pulse shorter than an E cycle is seen.
//============================================================================
module pia6821
(
    input  logic       clk,
    input  logic       reset,
    input  logic       ce,
    input  logic       cs,
    input  logic       rnw,
    input  logic [1:0] rs,
    input  logic [7:0] din,
    output logic [7:0] dout,

    input  logic [7:0] pa_i,
    output logic [7:0] pa_o,
    output logic [7:0] pa_oe,
    input  logic       ca1,
    input  logic       ca2_i,
    output logic       ca2_o,
    output logic       ca2_oe,

    input  logic [7:0] pb_i,
    output logic [7:0] pb_o,
    output logic [7:0] pb_oe,
    input  logic       cb1,
    input  logic       cb2_i,
    output logic       cb2_o,
    output logic       cb2_oe,

    output logic       irqa_n,
    output logic       irqb_n
);
    // one port; WRITE_STROBE: handshake starts on a write (port B) instead of a read (port A)
    logic [7:0] dout_a, dout_b;

    pia6821_port #(.WRITE_STROBE(1'b0)) port_a
    (
        .clk, .reset, .ce, .cs(cs & ~rs[1]), .rnw, .rs0(rs[0]), .din, .dout(dout_a),
        .p_i(pa_i), .p_o(pa_o), .p_oe(pa_oe),
        .c1(ca1), .c2_i(ca2_i), .c2_o(ca2_o), .c2_oe(ca2_oe), .irq_n(irqa_n)
    );

    pia6821_port #(.WRITE_STROBE(1'b1)) port_b
    (
        .clk, .reset, .ce, .cs(cs & rs[1]), .rnw, .rs0(rs[0]), .din, .dout(dout_b),
        .p_i(pb_i), .p_o(pb_o), .p_oe(pb_oe),
        .c1(cb1), .c2_i(cb2_i), .c2_o(cb2_o), .c2_oe(cb2_oe), .irq_n(irqb_n)
    );

    assign dout = rs[1] ? dout_b : dout_a;
endmodule

module pia6821_port
#(
    parameter logic WRITE_STROBE = 1'b0
)
(
    input  logic       clk,
    input  logic       reset,
    input  logic       ce,
    input  logic       cs,
    input  logic       rnw,
    input  logic       rs0,
    input  logic [7:0] din,
    output logic [7:0] dout,
    input  logic [7:0] p_i,
    output logic [7:0] p_o,
    output logic [7:0] p_oe,
    input  logic       c1,
    input  logic       c2_i,
    output logic       c2_o,
    output logic       c2_oe,
    output logic       irq_n
);
    logic [5:0] cr;
    logic       flag1, flag2, c1_q, c2_q, strobe;

    wire c1_edge   = (c1 ^ c1_q) & (c1 == cr[1]);
    wire c2_edge   = (c2_i ^ c2_q) & (c2_i == cr[4]) & ~cr[5];
    wire data_sel  = cs & ~rs0 & cr[2];
    wire data_rd   = data_sel &  rnw;
    wire strobe_on = data_sel & (rnw ^ WRITE_STROBE);

    assign c2_oe = cr[5];
    assign c2_o  = cr[4] ? cr[3] : strobe;      // 110/111: fixed level; 100/101: handshake or pulse
    assign irq_n = ~((flag1 & cr[0]) | (flag2 & cr[3] & ~cr[5]));

    always_comb begin
        if (rs0)        dout = {flag1, flag2 & ~cr[5], cr};
        else if (cr[2]) dout = (p_o & p_oe) | (p_i & ~p_oe);
        else            dout = p_oe;
    end

    always_ff @(posedge clk) begin
        c1_q <= c1;
        c2_q <= c2_i;
        if (reset) begin
            cr <= '0;  p_o <= '0;  p_oe <= '0;
            flag1 <= 1'b0;  flag2 <= 1'b0;  strobe <= 1'b1;
        end else begin
            if (ce) begin
                if (cs && !rnw) begin
                    if (rs0)        cr   <= din[5:0];
                    else if (cr[2]) p_o  <= din;
                    else            p_oe <= din;
                end
                if (data_rd) begin
                    flag1 <= 1'b0;
                    flag2 <= 1'b0;
                end
                // handshake ends at the C1 edge, pulse mode ends one E cycle later
                if (strobe_on)  strobe <= 1'b0;
                else if (cr[3]) strobe <= 1'b1;
            end
            if (c1_edge) begin
                flag1 <= 1'b1;
                if (!cr[3]) strobe <= 1'b1;
            end
            if (c2_edge) flag2 <= 1'b1;
            if (!cr[5])  strobe <= 1'b1;
        end
    end
endmodule

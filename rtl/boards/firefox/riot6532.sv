//============================================================================
// riot6532.sv - MOS 6532: 128 bytes RAM, two ports, interval timer, PA7 edge detector.
// ce ends a bus cycle: writes and side effects of reads happen there. q is
// combinational from registered RAM output, valid two clks after the address.
//============================================================================
module riot6532
(
    input  logic       clk,
    input  logic       reset,
    input  logic       ce,
    input  logic       cs,
    input  logic       we,
    input  logic       rs_n,            // 0 = RAM
    input  logic [6:0] a,
    input  logic [7:0] din,
    output logic [7:0] q,
    input  logic [7:0] pa_i, pb_i,
    output logic [7:0] pa_o, pa_oe, pb_o, pb_oe,
    output logic       irq_n
);
    logic [7:0] ram_q, timer;
    logic [9:0] pre, div;
    logic       tf, pf, tie, pie, pol, pa7_q;
    wire        io  = ce & cs & rs_n;
    wire  [7:0] pa  = (pa_o & pa_oe) | (pa_i & ~pa_oe);
    wire  [7:0] pb  = (pb_o & pb_oe) | (pb_i & ~pb_oe);
    wire        twr = io & we & a[2] & a[4];
    wire        trd = io & ~we & a[2] & ~a[0];
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(7)) ram
    (
        .clk, .a_addr(a), .a_we(ce & cs & ~rs_n & we), .a_din(din), .a_q(ram_q),
        .b_addr(7'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign irq_n = ~((tf & tie) | (pf & pie));

    always_comb
        if (~rs_n)     q = ram_q;
        else if (a[2]) q = a[0] ? {tf, pf, 6'd0} : timer;
        else
            case (a[1:0])
                2'd0:    q = pa;
                2'd1:    q = pa_oe;
                2'd2:    q = pb;
                default: q = pb_oe;
            endcase

    always_ff @(posedge clk)
        if (reset) begin
            pa_o <= 8'd0;  pa_oe <= 8'd0;  pb_o <= 8'd0;  pb_oe <= 8'd0;
            timer <= 8'hFF;  pre <= 10'd0;  div <= 10'd1023;  tf <= 1'b0;  pf <= 1'b0;  tie <= 1'b0;  pie <= 1'b0;  pol <= 1'b0;  pa7_q <= 1'b0;
        end else if (ce) begin
            pa7_q <= pa[7];
            if (pa[7] != pa7_q && pa[7] == pol) pf <= 1'b1;
            else if (io & ~we & a[2] & a[0])    pf <= 1'b0;

            if (twr) begin
                timer <= din;  tie <= a[3];  tf <= 1'b0;  pre <= 10'd0;
                case (a[1:0])
                    2'd0:    div <= 10'd0;
                    2'd1:    div <= 10'd7;
                    2'd2:    div <= 10'd63;
                    default: div <= 10'd1023;
                endcase
            end else begin
                if (trd) tie <= a[3];
                if (pre == 10'd0) begin
                    timer <= timer - 8'd1;
                    pre   <= (tf | timer == 8'd0) ? 10'd0 : div;    // one count per cycle after the time is up
                end else pre <= pre - 10'd1;
                if (pre == 10'd0 && timer == 8'd0) tf <= 1'b1;
                else if (trd) begin
                    tf <= 1'b0;
                    if (tf) pre <= div;
                end
            end
            if (io & we & a[2] & ~a[4]) begin pol <= a[0];  pie <= a[1]; end
            if (io & we & ~a[2])
                case (a[1:0])
                    2'd0:    pa_o  <= din;
                    2'd1:    pa_oe <= din;
                    2'd2:    pb_o  <= din;
                    default: pb_oe <= din;
                endcase
        end
endmodule

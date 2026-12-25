//============================================================================
// ptm6840.sv - Motorola 6840 timer, the part the Freedom Fighter sound board uses:
// writes, three 16-bit timers in continuous mode on the E clock, square wave outputs.
//
// Not built: external clocks, gates, single-shot, dual 8-bit and measuring modes,
// timer 3's prescaler, interrupts. Reads return the counters.
//============================================================================
module ptm6840
(
    input  logic       clk,
    input  logic       reset,
    input  logic       ce,          // E falls
    input  logic       cs,
    input  logic       rnw,
    input  logic [2:0] rs,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic [2:0] o            // outputs of timers 3, 2, 1
);
    logic  [7:0] cr [0:2], msb, lsb;
    logic [15:0] latch [0:2], cnt [0:2];
    logic  [2:0] sq;
    wire  [15:0] cnt_sel = cnt[rs[2:1] - 2'd1];

    wire wr = ce & cs & ~rnw;
    always_comb begin
        if (rs[2:1] == 2'd0) dout = 8'h00;
        else                 dout = rs[0] ? lsb : cnt_sel[15:8];
    end

    always_ff @(posedge clk)
        if (reset) begin
            msb <= 8'd0;  lsb <= 8'd0;
            cr[0] <= 8'h01;  cr[1] <= 8'h00;  cr[2] <= 8'h00;
        end else begin
            if (ce & cs & rnw & (rs[2:1] != 2'd0) & ~rs[0]) lsb <= cnt_sel[7:0];
            if (wr)
                case (rs)
                    3'd0:    if (cr[1][0]) cr[0] <= din; else cr[2] <= din;
                    3'd1:    cr[1] <= din;
                    3'd2, 3'd4, 3'd6: msb <= din;
                    default: ;
                endcase
        end

    genvar i;
    generate
        for (i = 0; i < 3; i = i + 1) begin : timer
            wire load = wr & rs[0] & (rs[2:1] == 2'(i + 1));
            always_ff @(posedge clk) begin
                if (reset) begin
                    latch[i] <= 16'hFFFF;  cnt[i] <= 16'hFFFF;  sq[i] <= 1'b0;
                end else begin
                    if (load) latch[i] <= {msb, din};
                    if (cr[0][0]) begin                                 // all timers held
                        cnt[i] <= latch[i];  sq[i] <= 1'b0;
                    end else if (load & ~cr[i][4]) begin                // this mode restarts on a latch write
                        cnt[i] <= {msb, din};  sq[i] <= 1'b0;
                    end else if (ce & cr[i][1]) begin
                        cnt[i] <= (cnt[i] == 16'd0) ? latch[i] : cnt[i] - 16'd1;
                        if (cnt[i] == 16'd0) sq[i] <= ~sq[i];
                    end
                end
            end
            assign o[i] = sq[i] & cr[i][7];
        end
    endgenerate
endmodule

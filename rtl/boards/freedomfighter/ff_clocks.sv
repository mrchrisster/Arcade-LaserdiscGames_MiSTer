//============================================================================
// ff_clocks.sv - all clock enables of the Freedom Fighter boardset.
//
// The VGG board divides 24 MHz to 12 MHz and steps PROM U114 through a loop of
// 12 states, which gives the main CPU's E and Q, the DRAM strobes and the 6 MHz
// pixel clock. The disc's horizontal sync stops the loop once per line in the
// state where LATCH and RAS_n are both high (sheet 3: U82, U115, U116, U117).
//============================================================================
module ff_clocks
#(
    parameter bit FAST = 1'b0       // simulation only: clk is 12 MHz and every clk is a step
)
(
    input  logic       clk,         // 80 MHz
    input  logic       reset,       // for tests; the boards' clocks run on through a reset
    input  logic       hsync_disc,  // high during the disc's horizontal sync pulse

    output logic       ce_e,        // main E falls
    output logic       ce_q,        // main Q falls
    output logic       ce_a,        // main Q rises: address and write data are valid
    output logic       ce_12m,      // one step of the PROM loop
    output logic       ce_6m,       // pixel clock
    output logic [7:0] q,           // U101: 0 E, 1 RAS_n, 2 CAS_n, 3 MUX0, 4 MUX1, 5 Q, 6 LATCH, 7 to U103B
    output logic       stopped,

    output logic       ce_pif_e, ce_pif_q, ce_pif_a,   // 1 MHz
    output logic       ce_snd_e, ce_snd_q, ce_snd_a    // 2 MHz
);
    // 24 MHz: 3 steps out of 10
    logic [3:0] acc = 4'd0;
    wire        ce_24m = (acc >= 4'd7);
    always_ff @(posedge clk)
        if (reset)       acc <= 4'd0;
        else if (ce_24m) acc <= acc - 4'd7;
        else             acc <= acc + 4'd3;

    // the PROM's loop, as read from SRPRU114.BIN
    logic [3:0] state = 4'd0;
    logic [3:0] state_nxt;
    logic [7:0] prom;
    always_comb begin
        state_nxt = (state == 4'd11) ? 4'd0 : state + 4'd1;
        case (state_nxt)
            4'd0:    prom = 8'h04;
            4'd1:    prom = 8'h8C;
            4'd2:    prom = 8'h88;
            4'd3:    prom = 8'h28;
            4'd4:    prom = 8'hAA;
            4'd5:    prom = 8'hB6;
            4'd6:    prom = 8'h35;
            4'd7:    prom = 8'hFD;
            4'd8:    prom = 8'hF9;
            4'd9:    prom = 8'h59;
            4'd10:   prom = 8'hDB;
            default: prom = 8'h87;
        endcase
    end

    // genlock
    logic dsync = 1'b0, inhibit = 1'b0, t12 = 1'b0;
    logic [7:0] u101 = 8'h04;
    assign q = u101;
    wire  stop = inhibit & q[6] & q[1];
    wire  step = (FAST | (ce_24m & t12)) & ~stop;

    always_ff @(posedge clk) begin
        ce_e <= 1'b0;  ce_q <= 1'b0;  ce_a <= 1'b0;  ce_6m <= 1'b0;
        ce_12m  <= step;
        stopped <= stop;
        if (reset) begin
            state <= 4'd0;  u101 <= 8'h04;  t12 <= 1'b0;
            dsync <= 1'b0;  inhibit <= 1'b0;
        end else begin
            if (stop)        t12 <= 1'b1;       // U82 presets the 12 MHz divider
            else if (ce_24m) t12 <= ~t12;
            if (step) begin
                state <= state_nxt;
                u101  <= prom;
                ce_e  <=  q[0] & ~prom[0];
                ce_q  <=  q[5] & ~prom[5];
                ce_a  <= ~q[5] &  prom[5];
                ce_6m <= state[0];
            end
            if (!hsync_disc)                    dsync   <= 1'b0;
            else if (step && !q[0] && prom[0])  dsync   <= 1'b1;
            if (!hsync_disc || !dsync)          inhibit <= 1'b0;
            else if (step && q[0] && !prom[0])  inhibit <= 1'b1;
        end
    end

    // PIF (4 MHz crystal / 4) and sound (8 MHz / 4): Q leads E by a quarter cycle
    localparam logic [6:0] PE = FAST ? 7'd11 : 7'd79, PA = FAST ? 7'd2 : 7'd19, PQ = FAST ? 7'd8 : 7'd59;
    localparam logic [5:0] SE = FAST ? 6'd5  : 6'd39, SA = FAST ? 6'd1 : 6'd9,  SQ = FAST ? 6'd3 : 6'd29;
    logic [6:0] pcnt = 7'd0;
    logic [5:0] scnt = 6'd0;
    always_ff @(posedge clk) begin
        if (reset) begin
            pcnt <= 7'd0;  scnt <= 6'd0;
        end else begin
            pcnt <= (pcnt == PE) ? 7'd0 : pcnt + 7'd1;
            scnt <= (scnt == SE) ? 6'd0 : scnt + 6'd1;
        end
        ce_pif_e <= ~reset & (pcnt == PE);
        ce_pif_a <= ~reset & (pcnt == PA);
        ce_pif_q <= ~reset & (pcnt == PQ);
        ce_snd_e <= ~reset & (scnt == SE);
        ce_snd_a <= ~reset & (scnt == SA);
        ce_snd_q <= ~reset & (scnt == SQ);
    end
endmodule

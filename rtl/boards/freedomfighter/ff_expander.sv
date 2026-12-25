//============================================================================
// ff_expander.sv - Williams 16-8888: shows a 1024-sample window of the disc's line
// at twice its width: sampled at 24 MHz, shown at 12 MHz. See ARCHITECTURE.md 5.
//
// The board's two memories hold the even and the odd samples of a line, and two lines each (A9 = WSEL, RDSEL).
// Here each of the two RAMs holds one whole line instead; the picture is the same.
//
// disc_rgb is the picture as it arrives now, like the analog signal of the original.
// line_load is the end of the sync pulse, where the VGG's horizontal counter starts.
//============================================================================
module ff_expander
#(
    parameter bit FAST = 1'b0       // simulation only: clk is 12 MHz
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic        line_load,
    input  logic        expand,
    input  logic  [8:0] pan,
    input  logic [23:0] disc_rgb,
    output logic [23:0] rgb
);
    // 24 MHz: 3 steps out of 10; with FAST one clk is two steps
    logic [3:0] acc;
    wire        ce_24m = FAST | (acc >= 4'd7);
    logic       div;                                    // 24 -> 12 MHz

    logic [10:0] wait_cnt;                              // 24 MHz steps before the first sample
    logic [9:0]  wa, ra;
    logic        writing, bank, exp_q;
    logic [8:0]  pan_q;
    logic [14:0] q0, q1;
    wire  [10:0] wait_new = 11'd1024 - {1'b0, pan_q, 1'b0};
    wire         ce_12m   = FAST | (ce_24m & div);
    wire         we       = ce_24m & writing & (wait_cnt == 11'd0);

    always_ff @(posedge clk) begin
        if (reset) begin
            acc <= 4'd0;  div <= 1'b0;  wait_cnt <= 11'd0;  wa <= 10'd0;  ra <= 10'd0;
            writing <= 1'b0;  bank <= 1'b0;  exp_q <= 1'b0;  pan_q <= 9'd0;
        end else begin
            acc   <= (acc >= 4'd7) ? acc - 4'd7 : acc + 4'd3;
            exp_q <= expand;
            if (expand & ~exp_q) pan_q <= pan;          // once per field
            if (line_load) begin
                acc  <= 4'd0;  div <= 1'b0;
                bank <= ~bank;  wa <= 10'd0;  ra <= 10'd0;  writing <= 1'b1;  wait_cnt <= wait_new;
            end else if (ce_24m) begin
                div <= ~div;
                if (wait_cnt > (FAST ? 11'd1 : 11'd0)) wait_cnt <= wait_cnt - (FAST ? 11'd2 : 11'd1);
                else                                   wait_cnt <= 11'd0;
                if (we) begin
                    wa <= wa + (FAST ? 10'd2 : 10'd1);              // FAST: every other sample, 12 MHz
                    if (&wa[9:1] & (FAST | wa[0])) writing <= 1'b0;
                end
                if (ce_12m & (ra != 10'd1023)) ra <= ra + 10'd1;
            end
        end
    end

    wire [9:0]  rd  = FAST ? {ra[9:1], 1'b0} : ra;
    wire [14:0] din = {disc_rgb[23:19], disc_rgb[15:11], disc_rgb[7:3]};
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(10), .DW(15)) m1
    (
        .clk, .a_addr(wa), .a_we(we & ~bank), .a_din(din), .a_q(), .b_addr(rd), .b_we(1'b0), .b_din(15'd0), .b_q(q0)
    );
    ff_ram #(.AW(10), .DW(15)) m2
    (
        .clk, .a_addr(wa), .a_we(we & bank), .a_din(din), .a_q(), .b_addr(rd), .b_we(1'b0), .b_din(15'd0), .b_q(q1)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    wire [14:0] s = bank ? q0 : q1;
    always_ff @(posedge clk)
        rgb <= expand ? {s[14:10], s[14:12], s[9:5], s[9:7], s[4:0], s[4:2]} : disc_rgb;
endmodule

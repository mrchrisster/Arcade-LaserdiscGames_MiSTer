//============================================================================
// fx_sound.sv - sound half of the Firefox main PCB (SP-253 sheets 7B to 8B): 6502A,
// RAM, 6532, four POKEYs in one package, TMS5220, the latches to and from the main CPU,
// the filters and the bucket-brigade delay between left and right.
//============================================================================
module fx_sound
(
    input  logic        clk,
    input  logic        reset,              // power-up
    input  logic        rst_cpu,            // RSTSOUND
    input  logic        ce,                 // 1.79 MHz, end of a 6502 cycle
    input  logic        ce2r,               // 7.16 MHz

    input  logic        dl_we,              // image 18000: 4M (8 KB), 1C000: 4N (16 KB)
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    input  logic        main_wr,            // the main CPU writes the latch
    input  logic  [7:0] main_do,
    input  logic        main_rd,            // the main CPU has read the answer
    output logic  [7:0] main_di,
    output logic        mainflag, soundflag,

    input  logic signed [15:0] dsk_l, dsk_r,// disc sound at the mixing point's level, already switched
    output logic signed [15:0] left, right
);
    //---------------------------------------------------------------- CPU
    logic [15:0] a;
    logic  [7:0] di, dout;
    logic        we, riot_irq_n;
    /* verilator lint_off PINCONNECTEMPTY */
    cpu6502 cpu
    (
        .clk, .reset_n(~(rst_cpu | reset)), .ce, .irq_n(riot_irq_n), .nmi_n(~mainflag), .di, .a, .dout, .we, .sync(), .dbg()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    wire       low    = (a[15:14] == 2'd0);
    wire       s_ram  = low & (a[13:11] == 3'd0);
    wire       s_riot = low & (a[13:11] == 3'd1);
    wire       s_rd   = low & (a[13:11] == 3'd2);
    wire       s_wr   = low & (a[13:11] == 3'd3);
    wire       s_pok  = low & a[13];

    //---------------------------------------------------------------- memories
    logic [7:0] ram_q, m_q, n_q, riot_q, latch;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(11)) ram (.clk, .a_addr(a[10:0]), .a_we(ce & we & s_ram), .a_din(dout), .a_q(ram_q), .b_addr(11'd0), .b_we(1'b0), .b_din(8'd0), .b_q());
    ff_ram #(.AW(13)) r4m (.clk, .a_addr(a[12:0]), .a_we(1'b0), .a_din(8'd0), .a_q(m_q), .b_addr(dl_addr[12:0]), .b_we(dl_we & dl_addr[18:13] == 6'd12), .b_din(dl_data), .b_q());
    ff_ram #(.AW(14)) r4n (.clk, .a_addr(a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(n_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd7), .b_din(dl_data), .b_q());
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- latches and flags
    always_ff @(posedge clk) begin
        if (main_wr)        latch   <= main_do;
        if (ce & s_wr & we) main_di <= dout;
        if (reset | rst_cpu) begin
            mainflag <= 1'b0;  soundflag <= 1'b0;
        end else begin
            if (main_wr)              mainflag <= 1'b1;
            else if (ce & s_rd & ~we) mainflag <= 1'b0;
            if (ce & s_wr & we)       soundflag <= 1'b1;
            else if (main_rd)         soundflag <= 1'b0;
        end
    end

    //---------------------------------------------------------------- 6532 and speech
    logic [7:0] pa_o, pa_oe, pb_o, pb_oe, tms_q;
    logic       tms_ready_n;
    wire  [7:0] pa   = (pa_o & pa_oe) | ~pa_oe;                 // undriven lines float high
    wire        ws_n = pa[0], rs_n = pa[1], sp_off = pa[5];     // PA5 low switches the speech chip's supply on
    riot6532 riot
    (
        .clk, .reset(reset | rst_cpu), .ce, .cs(s_riot), .we, .rs_n(a[7]), .a(a[6:0]), .din(dout), .q(riot_q),
        .pa_i({mainflag, soundflag, 1'b1, 1'b1, 1'b1, tms_ready_n, 2'b11}), .pb_i(rs_n ? 8'hFF : tms_q),
        .pa_o, .pa_oe, .pb_o, .pb_oe, .irq_n(riot_irq_n)
    );
    // 2 Phi / 11 (LS163 loaded with 5)
    logic [3:0] d11;
    wire        ce_tms = ce2r & (d11 == 4'd15);
    always_ff @(posedge clk) if (reset) d11 <= 4'd5; else if (ce2r) d11 <= (d11 == 4'd15) ? 4'd5 : d11 + 4'd1;
    logic signed [13:0] tms_s;
    /* verilator lint_off PINCONNECTEMPTY */
    tms5220 speech
    (
        .clk, .reset(reset | sp_off), .ce(ce_tms), .ws_n, .rs_n, .din((pb_o & pb_oe) | ~pb_oe), .q(tms_q), .ready_n(tms_ready_n), .int_n(), .snd(tms_s)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- POKEYs
    logic [7:0] pk_q [0:3];
    logic [5:0] pk_s [0:3];
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : pokeys
        pokey pk (.clk, .reset, .ce, .cs(s_pok & (a[12:11] == 2'(i))), .we, .a(a[3:0]), .din(dout), .q(pk_q[i]), .snd(pk_s[i]));
    end endgenerate

    always_ff @(posedge clk)
        if      (a[15:14] == 2'd3) di <= n_q;
        else if (a[15:14] == 2'd2) di <= m_q;
        else if (a[15:14] == 2'd1) di <= 8'hFF;             // 4K/L is empty
        else if (s_ram)            di <= ram_q;
        else if (s_riot)           di <= riot_q;
        else if (s_rd)             di <= latch;
        else if (s_pok)            di <= pk_q[a[12:11]];
        else                       di <= 8'hFF;

    //---------------------------------------------------------------- mixing and filters
    // Left: POKEYs 3 and 2, right: 1 and 0, speech on both. The level of speech against POKEY is a
    // guess (docs/Firefox.md); 120 POKEY steps come to 10560, the speech's swing to +-20480.
    logic signed [15:0] in_l, in_r;
    wire signed [9:0]   tms_d = {tms_s[11:4], 2'b00};       // 8-bit DAC
    logic               over;
    always_ff @(posedge clk) begin
        over <= (tms_s > 14'sd2047) | (tms_s < -14'sd2048);
        in_l <= 16'($signed({9'd0, {1'b0, pk_s[3]} + {1'b0, pk_s[2]}}) * 16'sd88) + 16'(tms_d * 16'sd40);
        in_r <= 16'($signed({9'd0, {1'b0, pk_s[1]} + {1'b0, pk_s[0]}}) * 16'sd88) + 16'(tms_d * 16'sd40);
    end
    logic [2:0] d8;
    logic       bb_ck, ce_f;
    always_ff @(posedge clk) begin
        ce_f <= ce & (d8 == 3'd7);                          // 224 kHz for the filters
        if (reset) begin d8 <= 3'd0;  bb_ck <= 1'b0; end
        else if (ce) begin d8 <= d8 + 3'd1;  bb_ck <= ~bb_ck; end
    end
    logic signed [15:0] f_l, f_r, d_l, d_r, g_l, g_r;
    fx_lowpass lp_l (.clk, .reset, .ce(ce_f), .in(in_l), .out(f_l));
    fx_lowpass lp_r (.clk, .reset, .ce(ce_f), .in(in_r), .out(f_r));
    // R5106 bucket brigades, clocked with 895 kHz: 256 stages assumed. They sit behind the point where the
    // disc is mixed in, so its sound crosses over as well.
    function automatic logic signed [15:0] sat(input logic signed [16:0] s);
        return (s > 17'sd32767) ? 16'sh7FFF : (s < -17'sd32768) ? 16'sh8000 : s[15:0];
    endfunction
    logic signed [15:0] m_l, m_r;
    always_ff @(posedge clk) begin
        m_l <= sat(17'(f_l) + 17'(dsk_l));
        m_r <= sat(17'(f_r) + 17'(dsk_r));
    end
    logic [31:0] bb_q;
    logic  [7:0] bb_a;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(8), .DW(32)) bbd
    (
        .clk, .a_addr(bb_a), .a_we(ce & bb_ck), .a_din({m_l, m_r}), .a_q(), .b_addr(bb_a), .b_we(1'b0), .b_din(32'd0), .b_q(bb_q)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    always_ff @(posedge clk)
        if (reset) begin bb_a <= 8'd0;  d_l <= 16'sd0;  d_r <= 16'sd0; end
        else if (ce & bb_ck) begin {d_l, d_r} <= bb_q;  bb_a <= bb_a + 8'd1; end
    fx_lowpass lp_dl (.clk, .reset, .ce(ce_f), .in(d_l), .out(g_l));
    fx_lowpass lp_dr (.clk, .reset, .ce(ce_f), .in(d_r), .out(g_r));

    // direct through 10K, the other side delayed through 22K; coupling capacitors take the DC away
    logic signed [16:0] o_l, o_r;
    logic signed [31:0] dc_l, dc_r;
    wire signed [16:0]  hp_l = o_l - 17'(dc_l >>> 14), hp_r = o_r - 17'(dc_r >>> 14);
    always_ff @(posedge clk) begin
        o_l <= 17'(m_l) + 17'((20'(g_r) * 20'sd7) >>> 4);
        o_r <= 17'(m_r) + 17'((20'(g_l) * 20'sd7) >>> 4);
        if (reset) begin dc_l <= 32'sd0;  dc_r <= 32'sd0; end
        else if (ce_f) begin dc_l <= dc_l + 32'(hp_l);  dc_r <= dc_r + 32'(hp_r); end
        left  <= sat(hp_l);
        right <= sat(hp_r);
    end
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = &{1'b0, over, pa_o[7:6], pa_oe[7:6]};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule

// Sallen-Key low-pass 12K / 12K / 5.4 nF / 2.7 nF: 3.47 kHz, Q 0.71. State variable filter at 224 kHz.
module fx_lowpass
(
    input  logic               clk, reset, ce,
    input  logic signed [15:0] in,
    output logic signed [15:0] out
);
    logic signed [25:0] lp, bp, hp;                 // 6 bits after the point, 3 bits of headroom
    logic         [1:0] s;
    function automatic logic signed [25:0] kf(input logic signed [25:0] v);     // 2 sin(pi f / fs) = 0.0976
        return (v >>> 4) + (v >>> 5) + (v >>> 8);
    endfunction
    function automatic logic signed [25:0] kq(input logic signed [25:0] v);     // 1 / Q = 1.414
        return v + (v >>> 2) + (v >>> 3) + (v >>> 5) + (v >>> 7);
    endfunction
    always_ff @(posedge clk)
        if (reset) begin
            lp <= '0;  bp <= '0;  hp <= '0;  s <= 2'd0;
        end else begin
            s <= ce ? 2'd1 : (s != 2'd0) ? s + 2'd1 : 2'd0;
            case (s)
                2'd1:    lp <= lp + kf(bp);
                2'd2:    hp <= {{4{in[15]}}, in, 6'd0} - lp - kq(bp);
                2'd3:    bp <= bp + kf(hp);
                default: ;
            endcase
        end
    wire signed [19:0] v = lp[25:6];
    assign out = (v > 20'sd32767) ? 16'sh7FFF : (v < -20'sd32768) ? 16'sh8000 : v[15:0];
endmodule

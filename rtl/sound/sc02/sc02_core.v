// ---------------------------------------------------------------------------
// sc02_core -- the Votrax SC-02 / Silicon Systems SSI-263 speech chip.
//
// Register behaviour from the data sheet (sc02_regs.v, Ian).  The phoneme ROM
// is the one read from the die, and the filter tuning, transition, closure and
// noise rules are those measured on real chips by the ssi263-speech project
// (https://github.com/tgeczy/ssi263-speech, MIT, (c) 2026 Tamas Geczy); this
// file is a fixed-point rewrite of that model for a few hundred ALMs.  See
// docs/thayers_quest_voice.md; tables: gen_tables.py.
//
// Everything is counted in XCK cycles.  The tract runs at XCK / (2*(256-FF)),
// the switched-capacitor clock of the original, on one shared multiplier: a
// small program (sc02_prog.bin) of multiply-adds over a state RAM.
// ---------------------------------------------------------------------------
`default_nettype none

module sc02_core #(
    parameter ROMFILE  = "rtl/sound/sc02/sc02_phoneme_rom.bin",
    parameter COEFFILE = "rtl/sound/sc02/sc02_coef.bin",
    parameter PROGFILE = "rtl/sound/sc02/sc02_prog.bin",
    parameter OUT_SHIFT = 7
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  d_in,
    output wire        d7_out,
    output wire        d7_oe,
    input  wire [2:0]  rs,
    input  wire        r_w,
    input  wire        cs0,
    input  wire        cs1_n,
    input  wire        pd_rst_n,
    input  wire        xck,
    output reg         ar_n,
    output wire        ar_oe,                 // open collector: drive low only
    output reg signed [15:0] audio_pcm,
    output reg         audio_valid
);

// ---- clock enable, registers ----------------------------------------------
reg [2:0] xs;
always @(posedge clk) xs <= {xs[1:0], xck};
wire xck_en = xs[1] & ~xs[2];

wire [1:0]  dr;
wire [5:0]  ph;
wire [11:0] infl;
wire [3:0]  rate, amp;
wire [2:0]  artic;
wire [7:0]  ff;
wire        ctl, wr_phoneme, mode_load;
sc02_regs u_regs (
    .clk(clk), .rst_n(rst_n), .d_in(d_in), .d7_out(d7_out), .d7_oe(d7_oe),
    .rs(rs), .r_w(r_w), .cs0(cs0), .cs1_n(cs1_n), .pd_rst_n(pd_rst_n), .ar_n_in(ar_n),
    .dr(dr), .ph(ph), .infl(infl), .rate(rate), .artic(artic), .amp(amp), .ff(ff), .ctl(ctl),
    .wr_phoneme(wr_phoneme), .mode_load(mode_load), .pd_pulse());
assign ar_oe = ~ar_n;

// mode, latched when CTL falls
reg [1:0] mode;
always @(posedge clk or negedge rst_n)
    if (!rst_n) mode <= 2'b11; else if (mode_load) mode <= dr;

// ---- phoneme ROM (one clock behind ph) ------------------------------------
(* romstyle = "M10K" *) reg [23:0] prom [0:63];
initial $readmemb(ROMFILE, prom);
reg [23:0] pq = 24'd0;
always @(posedge clk) pq <= prom[ph];
wire [3:0] r_f1 = pq[23:20], r_f2 = pq[19:16], r_f3 = pq[15:12], r_va = pq[11:8], r_fa = pq[7:4];
wire       r_nas = pq[3], r_closing = ~pq[2], r_stop = pq[1], r_b02 = pq[0];
reg        load;                              // the new phoneme's row is out
always @(posedge clk) load <= wr_phoneme;

// ---- timing: all speech timing is in units of (16 - rate) XCK --------------
reg [3:0] rdiv = 4'd0;
reg       rtick = 1'b0;
always @(posedge clk) begin
    rtick <= 1'b0;
    if (wr_phoneme) rdiv <= 4'd0;
    else if (xck_en) begin
        rdiv <= rdiv + 1'd1;
        if (rdiv == ~rate) begin rdiv <= 4'd0; rtick <= 1'b1; end   // 16 - rate cycles
    end
end

wire [1:0]  last_frame = mode == 2'b01 ? 2'd0 : ~dr;                // 4 - DR frames of 4096, or one in mode 1
reg  [13:0] prog_t;
reg         quarter;                                                // a quarter of the phoneme has passed
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin prog_t <= 0; ar_n <= 1'b1; quarter <= 1'b0; end
    else if (wr_phoneme) begin prog_t <= 0; ar_n <= 1'b1; quarter <= 1'b0; end
    else if (rtick) begin
        prog_t <= prog_t + 1'd1;
        if (prog_t[11:0] == {last_frame, 10'h3FF}) quarter <= 1'b1;
        if (prog_t == {last_frame, 12'hFFF}) begin prog_t <= 0; if (mode != 0) ar_n <= 1'b0; end
    end

reg [7:0] vol;                                                      // 4.4, see volume below

// ---- closure: stops shut the tract, a burst follows when the next opens ----
reg [9:0] f1c, f2c, f3c, vac, fac;
reg       nas, no_src;
reg       shut, onto_silence, b02;
reg [3:0] held_fa;
reg       held_b02;
always @(posedge clk) if (wr_phoneme) begin held_fa <= r_fa; held_b02 <= r_b02; end
wire burst = load & shut & ~r_closing & |held_fa & |amp;

// ---- transitions ----------------------------------------------------------
// codes are 4.6 fixed point and move linearly; at articulation 5, 4 codes a frame
reg [5:0] artdiv;
always @(*) case (artic)
    3'd0: artdiv = 6'd45; 3'd1: artdiv = 6'd35; 3'd2: artdiv = 6'd27; 3'd3: artdiv = 6'd21;
    3'd4: artdiv = 6'd18; 3'd5: artdiv = 6'd15; 3'd6: artdiv = 6'd13; default: artdiv = 6'd12;
endcase
reg [5:0] acnt = 6'd0;
reg       atick = 1'b0;
reg [1:0] aphase = 2'd0;
always @(posedge clk) begin
    atick <= 1'b0;
    if (rtick) begin
        if (acnt >= artdiv) begin acnt <= 6'd0; atick <= 1'b1; aphase <= aphase + 1'd1; end
        else acnt <= acnt + 1'd1;
    end
end

function [9:0] slew(input [9:0] cur, input [9:0] tgt, input [2:0] n);
    reg signed [10:0] d;
    begin
        d = $signed({1'b0, tgt}) - $signed({1'b0, cur});
        slew = d[10] ? ((-d <= n) ? tgt : cur - n) : ((d <= n) ? tgt : cur + n);
    end
endfunction

wire [9:0] va_tgt = no_src ? 10'd0 : {r_va, 6'd32};
wire [9:0] fa_tgt = (no_src | r_closing) ? 10'd0 : {r_fa, 6'd0};
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
        f1c <= 0; f2c <= 0; f3c <= 0; vac <= 0; fac <= 0;
        nas <= 1'b0; no_src <= 1'b1; shut <= 1'b0; onto_silence <= 1'b1; b02 <= 1'b1;
    end else begin
        if (atick) begin
            f1c <= slew(f1c, {r_f1, 6'd32}, &aphase ? 3'd3 : 3'd2);
            f2c <= slew(f2c, {r_f2, 6'd32}, 3'd1);
            f3c <= slew(f3c, {r_f3, 6'd32}, 3'd1);
            vac <= slew(vac, va_tgt, 3'd6);
            fac <= slew(fac, fa_tgt, 3'd6);
        end
        if (load) begin
            nas          <= r_nas;
            no_src       <= ~|amp;                                  // loaded at amplitude 0: silent
            onto_silence <= ~|vol[7:4] | (~|vac[9:6] & ~|fac[9:6]);
            if (|r_fa & ~r_closing) b02 <= r_b02;
            if (~|amp) begin vac <= 0; fac <= 0; end
            if (burst) begin fac <= {held_fa, 6'd0}; b02 <= held_b02; end
            if (~r_closing) shut <= 1'b0;
        end
        else if (r_closing & ~wr_phoneme & (~r_stop | onto_silence | quarter)) shut <= 1'b1;
    end

// ---- volume: glides over a phoneme's length; the closure works in 4 ms -----
reg [6:0] vcnt;
reg [5:0] cdiv;
reg       fast;
wire [7:0] vol_tgt = (shut | ctl) ? 8'd0 : {amp, 4'd0};
wire [6:0] vdiv    = {1'b0, last_frame, 4'd0} + 7'd16 + last_frame; // 17 * frames - 1
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin vol <= 0; vcnt <= 0; cdiv <= 0; fast <= 1'b0; end
    else begin
        if (shut | ctl) fast <= 1'b1; else if (vol == vol_tgt) fast <= 1'b0;
        if (xck_en) cdiv <= cdiv + 1'd1;
        if (rtick) vcnt <= vcnt >= vdiv ? 7'd0 : vcnt + 1'd1;
        if (fast ? (xck_en & &cdiv) : (rtick & vcnt == 0))
            vol <= vol < vol_tgt ? (fast && vol_tgt - vol > 4 ? vol + 8'd4 : vol + 8'd1) :
                   vol > vol_tgt ? (fast && vol - vol_tgt > 4 ? vol - 8'd4 : vol - 8'd1) : vol;
    end

// ---- pitch: period 8 * (4096 - I) XCK --------------------------------------
// mode 3: I10..I6 is the target, one count per 16 * (8 - I5..I3) ticks; the rest acts at once
reg [10:0] trans;
reg [6:0]  gdiv;
wire [10:0] trans_tgt = mode == 2'b11 ? {infl[10:6], 6'd0} : {infl[10:3], 3'd0};
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin trans <= 0; gdiv <= 0; end
    else if (mode != 2'b11) trans <= trans_tgt;
    else if (rtick) begin
        if (gdiv >= {~infl[5:3], 4'hF}) begin
            gdiv <= 0;
            if (trans < trans_tgt) trans <= trans + 1'd1; else if (trans > trans_tgt) trans <= trans - 1'd1;
        end else gdiv <= gdiv + 1'd1;
    end
wire [11:0] pitch = {infl[11], trans} + infl[2:0];

// ---- filter clock and the two sources --------------------------------------
reg [8:0] fcnt;
reg       fs_en;
wire [8:0] fdiv = {~ff, 1'b1};                                      // 2 * (256 - FF) - 1
reg [14:0] pcnt;
reg [5:0]  w0, w1;                                                  // the pulse, shared by two samples by its place
reg [14:0] lfsr;
wire [8:0] frest = fdiv - fcnt;
wire       pulse = xck_en & pcnt >= {~pitch, 3'b111};
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin fcnt <= 0; fs_en <= 0; pcnt <= 0; w0 <= 0; w1 <= 0; lfsr <= 15'd1; end
    else begin
        fs_en <= 1'b0;
        if (xck_en) begin
            pcnt <= pulse ? 15'd0 : pcnt + 1'd1;
            if (fcnt >= fdiv) begin fcnt <= 0; fs_en <= 1'b1; end else fcnt <= fcnt + 1'd1;
        end
        if (fs_en) begin w0 <= w1; w1 <= 0; lfsr <= {lfsr[13:0], lfsr[14] ^ lfsr[13]}; end
        if (pulse) begin
            w0 <= |frest[8:6] ? 6'd63 : frest[5:0];
            w1 <= |fcnt[8:6]  ? 6'd63 : fcnt[5:0];
        end
    end

// ---- vocal tract: one multiplier, a state RAM, a program --------------------
localparam SW = 27;
(* romstyle = "M10K" *) reg [23:0] crom [0:511];
(* romstyle = "M10K" *) reg [15:0] mrom [0:63];
(* ramstyle = "M10K, no_rw_check" *) reg [SW-1:0] sram [0:63];      // {node, sample mod 4}
integer i;
initial begin
    $readmemb(COEFFILE, crom);
    $readmemb(PROGFILE, mrom);
    for (i = 0; i < 64; i = i + 1) sram[i] = 0;
end

reg [5:0]  pc;
reg [2:0]  st;
reg [1:0]  now;
reg [15:0] mi;
reg [23:0] cq;
reg [SW-1:0] sq;
reg signed [50:0] mp, acc;
wire [3:0] code = mi[15:13] == 3'd0 ? f1c[9:6] : mi[15:13] == 3'd1 ? f2c[9:6] :
                  mi[15:13] == 3'd5 ? {1'b0, mi[12:10]} : f3c[9:6];
wire [2:0] sect = {mi[15:14], mi[13]} == 3'd1 && nas ? 3'd2 : mi[15:13];
wire [9:0]  voice = w0 * vac[9:6];
wire [14:0] nmag  = {fac, 5'd0};                                   // twice the published level: matches a real cabinet
wire [14:0] nmag5 = b02 ? nmag[14:1] + nmag[14:4] + nmag[14:5] : nmag;   // 0.59 of it goes straight to F5
wire signed [15:0] noise2 = !b02 ? 16'sd0 : lfsr[0] ? {1'b0, nmag} : -{1'b0, nmag};
wire signed [15:0] noise5 = lfsr[0] ? {1'b0, nmag5} : -{1'b0, nmag5};
wire signed [SW-1:0] res = acc >>> 22;

// pc moves on in state 6, so mi is the next step's in 7: keep what is needed
reg [3:0] mi_node;
reg       mi_end;
always @(posedge clk) if (st == 3'd6) begin mi_node <= mi[7:4]; mi_end <= mi[0]; end

reg          swe;
reg [5:0]    swa;
reg [SW-1:0] swd;
always @(posedge clk) begin
    mi <= mrom[pc];
    cq <= crom[{sect, code, mi[9:8]}];
    sq <= sram[{mi[7:4], now - mi[3:2]}];
    if (swe) sram[swa] <= swd;
    mp <= $signed(st == 3'd7 ? {2'b00, vol, 14'd0} : cq) * $signed(st == 3'd7 ? res : sq);
end

wire signed [50:0] vout = mp >>> (22 + OUT_SHIFT);
reg [1:0] tail;
always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
        pc <= 0; st <= 0; now <= 0; acc <= 0; swe <= 0; swa <= 0; swd <= 0; tail <= 0; audio_pcm <= 0; audio_valid <= 0;
    end else begin
        swe <= 1'b0; audio_valid <= 1'b0; tail <= {tail[0], 1'b0};
        case (st)
            3'd0: begin                                             // idle; the sources go into nodes 0, 6 and 10
                pc <= 0;
                if (fs_en) begin
                    now <= now + 1'd1; st <= 3'd1;
                    swe <= 1'b1; swa <= {4'd0, now + 2'd1}; swd <= {3'd0, voice, 14'd0};
                end
            end
            3'd1: begin swe <= 1'b1; swa <= {4'd6,  now}; swd <= {{(SW-16){noise2[15]}}, noise2}; st <= 3'd2; end
            3'd2: begin swe <= 1'b1; swa <= {4'd10, now}; swd <= {{(SW-16){noise5[15]}}, noise5}; st <= 3'd3; acc <= 0; end
            // one multiply-add: mi is out in 3, coefficient and state in 4, the product in 5, the sum in 6
            3'd3: st <= 3'd4;
            3'd4: st <= 3'd5;
            3'd5: st <= 3'd6;
            3'd6: begin
                acc <= acc + mp;
                pc  <= pc + 1'd1;
                st  <= mi[1] ? 3'd7 : 3'd3;
            end
            3'd7: begin                                             // the section's output
                swe <= 1'b1; swa <= {mi_node, now}; swd <= res;
                acc <= 0;
                st  <= mi_end ? 3'd0 : 3'd3;
                tail[0] <= mi_end;
            end
        endcase
        if (tail[0]) begin
            audio_valid <= 1'b1;
            audio_pcm <= vout > 32767 ? 16'sd32767 : vout < -32768 ? -16'sd32768 : vout[15:0];
        end
    end

endmodule
`default_nettype wire

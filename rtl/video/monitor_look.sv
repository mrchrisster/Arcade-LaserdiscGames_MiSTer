// monitor_look - what the two monitors Dragon's Lair shipped with did to the disc picture (docs/monitor_look.md).
// Both took composite video and separated colour from brightness with a simple 3.58 MHz trap, not a comb filter.
//   sel:  1 = Electrohome G07 (19MON/NTSC), 2 = Wells-Gardner (P371 board), anything else = untouched picture
//   comp: 0 = only the trap on the brightness, colour stays clean
//         1 = the picture is first turned back into a composite signal, then trapped and decoded again: soft colour,
//             coloured edges, crawling dots
//   rep:  1 on 15 kHz rasters, where the mixer shows every film sample for two clocks
// Everything runs once per film sample (13.5 MHz film sampling) and every setting has the same delay, so "off" is exact.
// The carrier advances 35/132 turn per sample: 858 samples a line give 227.5 turns, and the line and frame alternation of
// real NTSC follow by themselves on a 525-line raster.
// y/u/v/sync/DE come from the mixer, pos from the raster generator 4 clocks earlier; the RGB converter behind this takes
// another 4 clocks, so pos leaves 8 clocks later than the picture does.
module monitor_look (
    input  wire        clk,
    input  wire        clk_en,
    input  wire  [1:0] sel,
    input  wire        comp,
    input  wire        rep,
    input  wire        phase,       // h_pos[0]; the mixer's first copy of a sample sits at 0
    input  wire  [7:0] y_in, u_in, v_in,
    input  wire        hs_in, vs_in, de_in,
    input  wire [25:0] pos_in,
    output reg   [7:0] y_out,
    output wire  [7:0] u_out, v_out,
    output wire        hs_out, vs_out, de_out,
    output wire [25:0] pos_out
);
    integer i;
    reg [2:0] sel_s, sel_q;
    always @(posedge clk) begin sel_s <= {comp, sel}; sel_q <= sel_s; end
    wire on_eh = (sel_q[1:0] === 2'd1), on_wg = (sel_q[1:0] === 2'd2);   // ===: an unconnected input in a test bench is Off
    wire on_c  = (sel_q[2] === 1'b1) & (on_eh | on_wg);
    wire en    = clk_en & (~rep | phase);

    // ---- delay lines: 15 samples for the picture, 8 clocks more for the raster position ----
    wire [5:0] dly = rep ? 6'd30 : 6'd15;
    (* ramstyle = "M10K, no_rw_check" *) reg [18:0] ram_v [0:63];
    (* ramstyle = "M10K, no_rw_check" *) reg [25:0] ram_p [0:63];
    initial for (i = 0; i < 64; i = i + 1) begin ram_v[i] = 19'd0; ram_p[i] = 26'd0; end
    reg  [5:0] wp = 6'd0, rv = 6'd0, rp = 6'd0;
    reg [18:0] qv;
    reg [25:0] qp;
    always @(posedge clk) if (clk_en) begin
        wp <= wp + 6'd1;
        rv <= wp - dly + 6'd2;          // one clock for this register, one for the RAM
        rp <= wp - dly - 6'd6;
        ram_v[wp] <= {u_in, v_in, hs_in, vs_in, de_in};
        ram_p[wp] <= pos_in;
        qv <= ram_v[rv];
        qp <= ram_p[rp];
    end
    assign {hs_out, vs_out, de_out} = qv[2:0];
    assign pos_out = qp;

    // ---- carrier: {sin, cos} tables, 132 steps a turn ----
    // 0..131  scaled for encoding:  256 x 0.8524 (Cb -> U in Y steps), 256 x 1.2021 (Cr -> V)
    // 256..387 for decoding:        128 x 2/0.8524, 128 x 2/1.2021
    (* ramstyle = "M10K" *) reg signed [19:0] car [0:511];
    initial $readmemh("rtl/video/monitor_look_carrier.hex", car);
    reg  [7:0] ph_e = 8'd0, ph_d = 8'd54;       // the decoder sees a sample 6 steps later: 54 = -6 x 35 mod 132
    reg signed [19:0] qe, qd;
    always @(posedge clk) if (en) begin
        ph_e <= (ph_e >= 8'd97) ? ph_e - 8'd97 : ph_e + 8'd35;
        ph_d <= (ph_d >= 8'd97) ? ph_d - 8'd97 : ph_d + 8'd35;
    end
    always @(posedge clk) if (en) begin qe <= car[{1'b0, ph_e}]; qd <= car[{1'b1, ph_d}]; end
    wire signed [9:0] es = qe[19:10], ec = qe[9:0], ds = qd[19:10], dc = qd[9:0];

    // ---- encoder: y + colour on the carrier (2 steps) ----
    wire signed [8:0] cb = {~u_in[7], ~u_in[7], u_in[6:0]};
    wire signed [8:0] cr = {~v_in[7], ~v_in[7], v_in[6:0]};
    (* multstyle = "dsp" *) reg signed [18:0] mb, mr;
    reg         [7:0] y1;
    reg signed [10:0] x;                // the composite signal, or plain y
    wire signed [19:0] chr = mb + mr + 20'sd128;
    always @(posedge clk) if (en) begin
        mb <= cb * es;
        mr <= cr * ec;
        y1 <= y_in;
        x  <= $signed({3'b000, y1}) + (on_c ? chr[18:8] : 11'sd0);
    end

    // ---- the trap: 17-tap symmetric FIR (13 steps) ----
    reg signed [10:0] t [0:16];
    always @(posedge clk) if (en) begin
        t[0] <= x;
        for (i = 1; i < 17; i = i + 1) t[i] <= t[i-1];
    end

    reg signed [7:0] c [0:8];           // in 64ths; centre + 2 x the rest = 64; zero at the carrier, or dots stay on flat colours
    always @(posedge clk) begin
        c[0] <= on_eh ? 8'sd48 : on_wg ? 8'sd54 : 8'sd64;
        c[1] <= on_eh ? 8'sd2 : on_wg ? -8'sd1 : 8'sd0;
        c[2] <= (on_eh | on_wg) ? 8'sd12 : 8'sd0;
        c[3] <= (on_eh | on_wg) ? -8'sd4 : 8'sd0;
        c[4] <= (on_eh | on_wg) ? -8'sd4 : 8'sd0;
        c[5] <= (on_eh | on_wg) ? 8'sd1 : 8'sd0;
        c[6] <= on_eh ? 8'sd5 : on_wg ? 8'sd7 : 8'sd0;
        c[7] <= on_eh ? -8'sd3 : on_wg ? -8'sd5 : 8'sd0;
        c[8] <= (on_eh | on_wg) ? -8'sd1 : 8'sd0;
    end

    reg signed [11:0] a [0:8];
    (* multstyle = "dsp" *) reg signed [19:0] m [0:8];
    reg signed [19:0] s0, s1, s2;
    wire signed [19:0] sum = s0 + s1 + s2;
    always @(posedge clk) if (en) begin
        a[0] <= t[8];
        for (i = 1; i < 9; i = i + 1) a[i] <= t[8-i] + t[8+i];
        for (i = 0; i < 9; i = i + 1) m[i] <= a[i] * c[i];
        s0 <= m[0] + m[1] + m[2];
        s1 <= m[3] + m[4] + m[5];
        s2 <= m[6] + m[7] + m[8] + 20'sd32;
        y_out <= sum[19] ? 8'd0 : (sum[18:14] != 5'd0) ? 8'd255 : sum[13:6];
    end

    // ---- colour decoder: carrier x signal, then averages over 4 and 8 samples ----
    // Together 0.65 MHz wide, which is what both boards have, and close to zero at the carrier and twice the carrier.
    (* multstyle = "dsp" *) reg signed [20:0] db, dr;
    wire signed [12:0] eb = db[20:8], er = dr[20:8];
    reg signed [12:0] b4 [0:3], r4 [0:3];
    reg signed [14:0] ab = 15'sd0, ar = 15'sd0;
    (* ramstyle = "MLAB, no_rw_check" *) reg [29:0] box [0:7];
    initial begin
        for (i = 0; i < 4; i = i + 1) begin b4[i] = 13'sd0; r4[i] = 13'sd0; end
        for (i = 0; i < 8; i = i + 1) box[i] = 30'd0;
        for (i = 0; i < 17; i = i + 1) t[i] = 11'sd0;      // the running sums must never see an undefined start
        db = 21'sd0; dr = 21'sd0; mb = 19'sd0; mr = 19'sd0; y1 = 8'd0; x = 11'sd0; qe = 20'sd0; qd = 20'sd0;
    end
    reg         [2:0] bp = 3'd0;
    wire       [29:0] bo = box[bp];                     // what was put in 8 samples ago
    reg signed [17:0] sb = 18'sd0, sr = 18'sd0;
    reg         [7:0] uq, vq;
    wire signed [17:0] ub = (sb + 18'sd8) >>> 4, ur = (sr + 18'sd8) >>> 4;
    always @(posedge clk) if (en) begin
        db <= t[3] * ds + 21'sd128;
        dr <= t[3] * dc + 21'sd128;
        b4[0] <= eb; r4[0] <= er;
        for (i = 1; i < 4; i = i + 1) begin b4[i] <= b4[i-1]; r4[i] <= r4[i-1]; end
        ab <= ab + eb - b4[3];
        ar <= ar + er - r4[3];
        box[bp] <= {ab, ar};
        bp <= bp + 3'd1;
        sb <= sb + ab - $signed(bo[29:15]);
        sr <= sr + ar - $signed(bo[14:0]);
        uq <= (ub > 18'sd127) ? 8'd255 : (ub < -18'sd128) ? 8'd0 : {~ub[7], ub[6:0]};
        vq <= (ur > 18'sd127) ? 8'd255 : (ur < -18'sd128) ? 8'd0 : {~ur[7], ur[6:0]};
    end
    assign u_out = on_c ? uq : qv[18:11];
    assign v_out = on_c ? vq : qv[10:3];
endmodule

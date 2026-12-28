//============================================================================
// fx_gfx.sv - Firefox graphics PCB: tiles, motion objects, line buffers, colours
// (SP-253 sheets 9A to 12B). Sync and clocks come from fx_sync.sv.
//
// CPU port: a, wr and din belong to the CPU's bus cycle; wr is one clk at its end.
// q is valid a few clks after a. a[12] = 0 tiles (1000-1FFF), 1 motion (2000-2FFF).
//============================================================================
module fx_gfx
(
    input  logic        clk,
    input  logic        reset,

    input  logic        ce2r, ce2f,
    input  logic  [8:0] h,
    input  logic        v1,
    input  logic  [8:1] gv,

    input  logic        cs_pf, cs_mo,           // 1000-1FFF, 2000-2FFF
    input  logic [11:0] a,
    input  logic        wr,
    input  logic  [7:0] din,
    output logic  [7:0] q,

    // picture ROMs: tiles 8 KB, motion objects 32 KB x 5 planes; data two clks after the address
    output logic [12:0] tile_a,
    input  logic  [7:0] tile_d,
    output logic [14:0] mo_a,
    input  logic [39:0] mo_d,                   // bit planes 4..0

    output logic [23:0] rgb,                    // changes with ce2r
    output logic  [1:0] mix                     // 3 = graphics only, 0 = disc only
);
    //---------------------------------------------------------------- tiles (sheets 10A, 10B)
    logic [7:0] pf_cpu, pf_v, code, pfd, pal_q [0:2], mo_cpu, mod;
    ff_ram #(.AW(12)) pfram
    (
        .clk, .a_addr(a), .a_we(wr & cs_pf), .a_din(din), .a_q(pf_cpu),
        .b_addr({gv[8:3], h[8:3]}), .b_we(1'b0), .b_din(8'd0), .b_q(pf_v)
    );
    logic       h4s;                            // 4H*
    logic [3:0] pf;
    assign tile_a = {code, gv[2], gv[1], v1, h4s, ~h[1]};
    always_ff @(posedge clk) if (ce2r) begin
        if (h[1:0] == 2'b01) h4s <= h[2];
        if (h[2:0] == 3'b001) code <= pf_v;
        if (h[0]) pfd <= tile_d;
        pf <= h[0] ? pfd[3:0] : pfd[7:4];
    end

    //---------------------------------------------------------------- motion object RAM and latches (sheets 10A, 10B, 11A)
    logic [1:0] bank;
    logic [6:4] l;                              // which of the eight pictures
    logic [3:0] ml1, ml2;
    logic       match1, hor8, vert8;
    logic [7:0] fl;                             // 7F
    logic [9:0] mop;
    logic       vflip, aflip, hflip, match;
    logic [1:0] cb;
    logic [3:0] mb;
    always_comb
        case (h[3:2])
            2'd0:    mb = 4'd0;
            2'd1:    mb = 4'd1;
            2'd2:    mb = {1'b1, l};
            default: mb = 4'd2;
        endcase
    ff_ram #(.AW(11)) moram
    (
        .clk, .a_addr(a[10:0]), .a_we(wr & cs_mo & ~a[11]), .a_din(din), .a_q(mo_cpu),
        .b_addr({bank, h[8:4], mb}), .b_we(1'b0), .b_din(8'd0), .b_q(mod)
    );
    assign hor8  = fl[1];
    assign vert8 = fl[0];
    wire [8:0] vsum = {1'b0, gv[7:1], v1} + {1'b0, mod};
    wire       vhit = (gv[8] ^ vert8 ^ vsum[8]) & vsum[7];

    // shifters: plane bits go out in order D7..D0, or D0..D7 with HFLIP
    logic [39:0] sh;
    logic        shld;                          // set for one 2 Phi period, half a period early
    wire         shld_d = (h[2:0] == 3'b101);
    wire   [4:0] pix;
    genvar p;
    generate for (p = 0; p < 5; p = p + 1) begin : planes
        assign pix[p] = hflip ? sh[8*p] : sh[8*p + 7];
        always_ff @(posedge clk) if (ce2r) begin
            if (shld)       sh[8*p +: 8] <= mo_d[8*p +: 8];
            else if (hflip) sh[8*p +: 8] <= {1'b0, sh[8*p + 1 +: 7]};
            else            sh[8*p +: 8] <= {sh[8*p +: 7], 1'b0};
        end
    end endgenerate
    assign mo_a = {mop, ml2 ^ {4{vflip}}, ~h[3] ^ aflip};
    always_ff @(posedge clk) begin
        if (ce2f) shld <= shld_d;
        if (ce2r && h[1:0] == 2'b01)
            case (h[3:2])
                2'd0: fl <= mod;                                                    // MOC1
                2'd1: begin l <= vsum[6:4];  ml1 <= vsum[3:0];  match1 <= vhit; end   // MOC2
                2'd2: begin mop <= {fl[7:6], mod};  vflip <= fl[4];  aflip <= fl[5];  ml2 <= ml1; end   // MOC3
                2'd3: begin hflip <= fl[5];  match <= match1;  cb <= fl[3:2]; end   // MOC4
            endcase
    end
    wire [7:0] mo_px = {cb, 1'b0, pix};                     // plane 5 is not fitted: always 0
    wire       av    = (pix == 5'd0) | ~match;

    //---------------------------------------------------------------- line buffers (sheets 12A, 12B)
    // One is drawn while the other is shown and cleared behind the beam.
    logic       sel;                                        // 1: buffer 1 is shown
    logic [8:0] c1, c2;
    logic [7:0] b1_q, b2_q, b1, b2, mov;
    wire        ld1 = shld & h[3] &  gv[1];
    wire        ld2 = shld & h[3] & ~gv[1];
    always_ff @(posedge clk) begin
        if (ce2f) begin
            if (ld2 & ~sel) sel <= 1'b1;
            if (ld1 &  sel) sel <= 1'b0;
            b1 <= b1_q;
            b2 <= b2_q;
        end
        if (ce2r) begin
            c1  <= (ld2 & ~sel) ? 9'd0 : ld1 ? {hor8, mod} : c1 + 9'd1;     // the clear is asynchronous on the board
            c2  <= (ld1 &  sel) ? 9'd0 : ld2 ? {hor8, mod} : c2 + 9'd1;
            mov <= sel ? b1 : b2;
        end
    end
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(9)) buf1
    (
        .clk, .a_addr(c1), .a_we(ce2f & (sel | ~av)), .a_din(sel ? 8'd0 : mo_px), .a_q(),
        .b_addr(c1), .b_we(1'b0), .b_din(8'd0), .b_q(b1_q)
    );
    ff_ram #(.AW(9)) buf2
    (
        .clk, .a_addr(c2), .a_we(ce2f & (~sel | ~av)), .a_din(~sel ? 8'd0 : mo_px), .a_q(),
        .b_addr(c2), .b_we(1'b0), .b_din(8'd0), .b_q(b2_q)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- colour RAM and output (sheets 12A, 12B)
    // A CPU access takes the address lines; PIXCK stops meanwhile, so the last colour stays.
    wire        cs_col = cs_mo & a[11] & (a[9:8] != 2'd3);
    logic [8:0] col_a;
    logic [7:0] col_v [0:2];
    always_ff @(posedge clk) col_a <= (pf != 4'd0) ? {5'b10000, pf} : {1'b0, mov};
    genvar c;
    generate for (c = 0; c < 3; c = c + 1) begin : colours
        ff_ram #(.AW(9)) ram
        (
            .clk, .a_addr({a[10], a[7:0]}), .a_we(wr & cs_mo & a[11] & (a[9:8] == 2'(c))), .a_din(din), .a_q(pal_q[c]),
            .b_addr(col_a), .b_we(1'b0), .b_din(8'd0), .b_q(col_v[c])
        );
    end endgenerate
    always_ff @(posedge clk) begin
        if (ce2r & ~cs_col) begin
            rgb <= {col_v[0], col_v[1], col_v[2][7:2], 2'b00};
            mix <= col_v[2][1:0];
        end
        if (reset) bank <= 2'd0;                            // the board does not reset it
        else if (wr & cs_mo & a[11] & (a[9:8] == 2'd3)) bank <= din[1:0];
    end

    always_comb
        if (cs_pf)       q = pf_cpu;
        else if (~a[11]) q = mo_cpu;
        else if (a[9:8] != 2'd3) q = pal_q[a[9:8]];
        else             q = 8'hFF;
endmodule

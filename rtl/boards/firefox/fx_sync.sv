//============================================================================
// fx_sync.sv - clocks and sync of the Firefox graphics PCB (SP-253 sheets 9A, 9B).
//
// 4 Phi = 14.318181 MHz. 910 of them make a line, in two half lines of 455; 525 half
// lines make a field. With LOCK the disc's sync restarts both counters.
// Everything here changes with ce4. ce2r / ce2f mark the edges of 2 Phi (7.16 MHz):
// they are high in the clk after which the edge's new values are visible.
//============================================================================
module fx_sync
(
    input  logic       clk,             // 80 MHz
    input  logic       reset,           // power-up only
    input  logic       ce4,             // 14.318181 MHz

    input  logic       lock_n,          // main PCB latch 0, Q3
    input  logic       dsk_hsync,       // from the demodulator, high = sync
    input  logic       dsk_vsync,
    input  logic       dsk_field,       // frame pulse, once every two fields

    output logic       ce2r, ce2f,      // combinational: 2 Phi rises / falls with this clk
    output logic [8:0] h,               // 256H .. 1H
    output logic       v1,              // 1V, the field
    output logic [8:1] gv,              // G256V .. G2V
    output logic       vblank,
    output logic       lhaf,
    output logic       lock,
    output logic       irq_n,           // G32V nand G64V
    output logic       grf_h, grf_v,    // monitor sync, high = sync
    output logic [9:0] x4,              // 4 Phi clocks since the line began
    output logic       ce_e, ce_q, ce_a // CPU clocks: E falls, Q falls, Q rises
);
    //---------------------------------------------------------------- half lines
    logic [11:0] hc;                    // 9A, 10A, 11A
    logic        hld, hs1, hs2, hrst1, hrst2, hlock;
    wire         hrst  = hs1 & ~hs2 & lock;             // LS273 10C and 10B
    wire         hrip  = (hc == 12'hFFF);
    wire         hld_d = (hrip & ~hlock) | hrst;        // registered in 10C

    // vertical
    logic [11:0] vc;                    // 7A, 9E, 8A
    logic        vs_s, vs1, vs2, vset, vclr, vld_q;
    wire         vspl  = (vc == 12'hFFF) & hld;
    wire         vld   = (vspl & ~lock) | (vs1 & ~vs2 & lock);
    wire  [11:0] vc_n  = vld ? 12'hDF3 : hld ? vc + 12'd1 : vc;

    //---------------------------------------------------------------- 2 Phi and H
    logic        phi, lhaf_q;
    wire         hclr  = lhaf & ~lhaf_q;                // one 4 Phi clock
    wire         phi_c = hclr | (~phi & ~lhaf & hld);   // 8B held low
    assign ce2r = ce4 & ~phi & ~phi_c;
    assign ce2f = ce4 & phi;
    logic [10:0] hx;
    logic        lck_q;
    assign h = hx[8:0];
    wire         hof   = hx[10];                        // 11H QC: the line never ended
    wire         lck   = lhaf_q & h[6];                 // 9K

    // CPU clocks
    logic        eclk, qclk;
    wire         toge  = ~phi & h[0];
    wire         e_up  = toge & ~h[1], e_dn = toge & h[1];
    assign ce_e = ce4 & eclk & e_dn;
    assign ce_q = ce2r & qclk & eclk;                   // 11B takes ECLK_n when 2 Phi rises
    assign ce_a = ce2r & ~qclk & ~eclk;

    assign irq_n = ~(gv[5] & gv[6]);

    always_ff @(posedge clk) begin
        if (reset) begin
            hc <= 12'hE3A;  hld <= 1'b0;  hs1 <= 1'b0;  hs2 <= 1'b0;  hrst1 <= 1'b0;  hrst2 <= 1'b0;  hlock <= 1'b0;
            vc <= 12'hDF3;  vs_s <= 1'b0;  vs1 <= 1'b0;  vs2 <= 1'b0;  vset <= 1'b0;  vclr <= 1'b0;  vld_q <= 1'b0;
            phi <= 1'b0;  lhaf <= 1'b0;  lhaf_q <= 1'b0;  hx <= 11'd0;  lck_q <= 1'b0;  eclk <= 1'b0;  qclk <= 1'b0;
            v1 <= 1'b0;  gv <= 8'd0;  vblank <= 1'b1;  lock <= 1'b0;  grf_h <= 1'b0;  grf_v <= 1'b0;  x4 <= 10'd0;
        end else begin
            if (ce4) begin
                hs1 <= dsk_hsync;  hs2 <= hs1;
                hc    <= hld ? 12'hE3A : hc + 12'd1;
                hld   <= hld_d;
                hrst1 <= hrst;  hrst2 <= hrst1;
                if (hld)                    hlock <= 1'b1;      // latch 9J, only of use with LOCK
                if (~lock | hrst2)          hlock <= 1'b0;
                if (hrst)      lhaf <= 1'b0;
                else if (hld)  lhaf <= ~lhaf;
                lhaf_q <= lhaf;

                if (hld) vs_s <= dsk_vsync;             // 8E, at the end of HLD
                vs1 <= vs_s;  vs2 <= vs1;
                vc    <= vc_n;
                vld_q <= vld;
                vset  <= (vc[8:4] == 5'b11111);
                vclr  <= vc[4] & ~vc[5];
                if (vclr)      vblank <= 1'b0;
                else if (vset) vblank <= 1'b1;

                // sheet 9B: odd / even scan
                if (vld_q & ~vld) v1 <= ~v1;
                if (vld_q)                      grf_v <= 1'b1;
                else if (vc[3] & vc[2])         grf_v <= 1'b0;

                // sheet 9A: graphics sync chain
                phi <= phi_c ? 1'b0 : ~phi;
                if (hclr) begin hx <= 11'd0;  x4 <= 10'd0; end
                else begin
                    if (~phi & ~phi_c) hx <= hx + 11'd1;
                    if (x4 != 10'h3FF) x4 <= x4 + 10'd1;
                end
                if (vblank)                  gv <= 8'd0;
                else if (hld & ~lhaf & ~hrst) gv <= gv + 8'd1;  // LHAF rises

                if (hclr)       grf_h <= 1'b1;
                else if (h[6])  grf_h <= 1'b0;

                if (hof)                 lock <= 1'b0;
                else if (lck & ~lck_q)   lock <= ~lock_n;
                lck_q <= lck;

                if (e_up) eclk <= 1'b1;
                if (e_dn) eclk <= 1'b0;
                if (~phi & ~phi_c) qclk <= ~eclk;
            end
            if (dsk_field & lock) v1 <= 1'b0;
        end
    end
endmodule

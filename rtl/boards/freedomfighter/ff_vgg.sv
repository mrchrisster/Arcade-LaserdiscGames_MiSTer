//============================================================================
// ff_vgg.sv - Williams 16-8885 video graphics generator (Freedom Fighter).
//
// Screen RAM, blitter, palette, latches and the PIA that talks to the PIF and to
// the expander. Makes the overlay's colour and the key that shows the disc.
// See ARCHITECTURE.md 4.
//
// STAR_RIDER = 1: Star Rider's image ROM map and the biphase decoder of sheet 5.
//============================================================================
module ff_vgg
#(
    parameter bit STAR_RIDER  = 1'b0,
    parameter int CLKS_PER_US = 80
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic        zoom_b4,
    input  logic        ce_e, ce_q,
    input  logic        ce_12m, ce_6m,
    input  logic  [7:0] ck_q,           // ff_clocks' q
    input  logic        ck_stopped,
    input  logic        hsync_disc, vsync_disc,
    input  logic        ntsc,           // disc picture brighter than half white, for the biphase decoder

    input  logic        dl_we,
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    // CPU board
    input  logic [15:0] bus_a,
    input  logic  [7:0] bus_do,
    input  logic        bus_rnw,
    input  logic        bus_stb,
    input  logic  [3:0] page,
    output logic  [7:0] vgg_di,
    output logic        irq_n, firq_n,
    output logic        end_screen_n, clk_4ms,

    // image ROMs
    output logic [18:0] rom_addr,
    input  logic  [7:0] rom_data,

    // PIF
    input  logic  [7:0] link_i,
    output logic  [7:0] link_o, link_oe,
    output logic        hand1,          // CB2: the CPU's strobe, pulled up
    input  logic        hand2,          // CB1: the PIF's strobe

    // expander
    output logic  [8:0] pan,
    output logic        expand,

    // picture, one pixel per ce_6m
    output logic  [7:0] ovl_r, ovl_g, ovl_b,
    output logic        ovl_key,        // 1 = the disc is visible here
    output logic        hblank, vblank, hsync, vsync, field,
    output logic  [5:0] h,
    output logic  [8:0] v
);
    logic t_hb, t_vb, exp_window;
    ff_vgg_timing timing
    (
        .clk, .reset, .zoom_b4, .ce_12m, .q(ck_q), .stopped(ck_stopped), .hsync_disc, .vsync_disc,
        .h, .v, .hblank(t_hb), .vblank(t_vb), .hsync, .vsync, .field, .exp_window
    );
    assign end_screen_n = ~t_vb;
    assign clk_4ms      = v[5];

    //---------------------------------------------------------------- decode
    wire wr      = bus_stb & ~bus_rnw;
    wire sel_cb  = (bus_a[15:8] == 8'hCB) & bus_a[7];
    wire sel_pia = sel_cb & (bus_a[6:4] == 3'd0);
    wire sel_fld = sel_cb & (bus_a[6:4] == 3'd1);
    wire sel_vc  = sel_cb & (bus_a[6:4] == 3'd2);
    wire sel_sc  = sel_cb & (bus_a[6:4] == 3'd3);
    wire sel_pal = (bus_a[15:11] == 5'b11000);

    logic [4:0] ipage;
    logic [5:0] xlate, bank;
    logic       bg_off, exp_off;
    always_ff @(posedge clk)
        if (reset) begin
            ipage <= 5'd0;  xlate <= 6'd0;  bank <= 6'd0;  bg_off <= 1'b0;  exp_off <= 1'b0;
        end else if (wr & sel_cb)
            case (bus_a[6:4])
                3'd4: if (bus_a[0]) xlate <= bus_do[5:0]; else ipage <= bus_do[4:0];
                3'd5: {exp_off, bg_off} <= bus_do[1:0];
                3'd6: bank <= bus_do[5:0];
                default: ;
            endcase

    //---------------------------------------------------------------- screen RAM and blitter
    logic        halt_n;
    logic  [7:0] mem_q, pia_q, bip_q;
    logic [23:0] vid_q;
    logic  [5:0] h_q;
    ff_vgg_mem #(.STAR_RIDER(STAR_RIDER)) mem
    (
        .clk, .reset, .ce_e, .ce_q, .dl_we, .dl_addr, .dl_data,
        .bus_a, .bus_do, .bus_rnw, .bus_stb, .page, .sel_blit(sel_sc), .ipage, .xlate, .mem_q, .halt_n,
        .rom_addr, .rom_data, .vid_v(v[7:0]), .vid_h(h_q), .vid_q
    );

    //---------------------------------------------------------------- biphase decoder, CB00-CB7F
    generate if (STAR_RIDER) begin : with_biphase
        wire low64  = (v[8:6] == 3'd0);
        wire window = (v[7:0] >= 8'hF1 && v[7:0] <= 8'hFE) | (low64 & v[5:0] == 6'd11 & ~field);
        sr_biphase #(.CLKS_PER_US(CLKS_PER_US)) biphase
        (
            .clk, .reset, .ntsc, .window, .hblank(t_hb), .clear(low64 & v[5:1] == 5'd4 & ~field), .addr(bus_a[6:0]), .q(bip_q)
        );
    end else begin : no_biphase
        assign bip_q = 8'hFF;
    end endgenerate
    wire sel_bip = (bus_a[15:8] == 8'hCB) & ~bus_a[7];

    //---------------------------------------------------------------- PIA
    logic [7:0] pa_o, pa_oe;
    logic       ca2_o, ca2_oe, cb2_o, cb2_oe;
    pia6821 u7
    (
        .clk, .reset, .ce(ce_e), .cs(sel_pia), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(pia_q),
        .pa_i(pan[7:0]), .pa_o, .pa_oe, .ca1(halt_n), .ca2_i(1'b1), .ca2_o, .ca2_oe,
        .pb_i(link_i), .pb_o(link_o), .pb_oe(link_oe), .cb1(hand2), .cb2_i(1'b1), .cb2_o, .cb2_oe,
        .irqa_n(firq_n), .irqb_n(irq_n)
    );
    assign pan    = {ca2_o | ~ca2_oe, pa_o | ~pa_oe};
    assign hand1  = cb2_o | ~cb2_oe;
    assign expand = exp_window & ~exp_off;

    //---------------------------------------------------------------- palette
    logic [7:0] pal_gr, pal_lb, pc_gr, pc_lb;
    logic [3:0] px;
    ff_ram #(.AW(10)) u98_u99
    (
        .clk, .a_addr(bus_a[10:1]), .a_we(wr & sel_pal & ~bus_a[0]), .a_din(bus_do), .a_q(pc_gr),
        .b_addr({bank, px}), .b_we(1'b0), .b_din(8'd0), .b_q(pal_gr)
    );
    ff_ram #(.AW(10)) u96_u97
    (
        .clk, .a_addr(bus_a[10:1]), .a_we(wr & sel_pal & bus_a[0]), .a_din(bus_do), .a_q(pc_lb),
        .b_addr({bank, px}), .b_we(1'b0), .b_din(8'd0), .b_q(pal_lb)
    );

    always_comb begin
        if      (bus_a < 16'hA000) vgg_di = mem_q;
        else if (sel_pal)          vgg_di = bus_a[0] ? pc_lb : pc_gr;
        else if (sel_pia)          vgg_di = pia_q;
        else if (sel_fld)          vgg_di = {~field, 7'h7F};
        else if (sel_vc)           vgg_di = v[7:0];
        else if (sel_bip)          vgg_di = bip_q;
        else                       vgg_di = 8'hFF;
    end

    //---------------------------------------------------------------- pixels
    // Microsecond n shows the six pixels read in microsecond n-1. Colour and key follow one pixel later.
    logic [23:0] sr;
    logic        hb1, vb1;
    assign px = sr[23:20];
    // luminance scales the colour: c * l * 255 / 225
    function automatic logic [7:0] dac(input logic [3:0] c, input logic [3:0] l);
        logic [7:0]  p;
        logic [16:0] s;
        p = 8'(c) * 8'(l);
        s = 17'(p) * 17'd291;
        return s[15:8];
    endfunction
    always_ff @(posedge clk)
        if (ce_6m) begin
            h_q     <= h;
            sr      <= (h_q != h) ? vid_q : {sr[19:0], 4'd0};
            hb1     <= t_hb;
            vb1     <= t_vb;
            hblank  <= hb1;
            vblank  <= vb1;
            ovl_key <= (px == 4'd0) & ~bg_off;
            ovl_r   <= dac(pal_gr[3:0], pal_lb[7:4]);
            ovl_g   <= dac(pal_gr[7:4], pal_lb[7:4]);
            ovl_b   <= dac(pal_lb[3:0], pal_lb[7:4]);
        end
endmodule

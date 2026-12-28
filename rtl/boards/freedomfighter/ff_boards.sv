//============================================================================
// ff_boards.sv - the complete Freedom Fighter boardset: CPU, VGG, sound, PIF and
// expander, plus the disc's sync and the 22VP931. Pictures of the disc and the
// image ROMs are outside.
//
// disc_rgb must follow disc_px, disc_py, disc_field and frame like a video signal: disc_field 1 of frame D is the
// lower field of picture D + 15 of ffr.m2v, disc_field 0 the upper field of picture D + 16.
// rom_addr needs its data within half a microsecond.
//============================================================================
module ff_boards
#(
    parameter bit FAST        = 1'b0,       // simulation only: clk is 12 MHz instead of 80 MHz
    parameter int FIRST_FRAME = 1000
)
(
    input  logic        clk,
    input  logic        reset,

    input  logic        dl_we,              // MRA offsets, see ARCHITECTURE.md 9
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,
    output logic [17:0] rom_addr,
    input  logic  [7:0] rom_data,

    input  logic  [7:0] sw_coin, sw_x, sw_y,
    input  logic        zoom_b4,            // 1: Star Rider's limit for the 2x zoom, line B4
    input  logic        mem_protect,
    input  logic        wd_enable,
    output logic  [7:0] led,
    input  logic  [9:0] nv_addr,
    input  logic        nv_we,
    input  logic  [3:0] nv_din,
    output logic  [3:0] nv_q,
    output logic        nv_written,

    // disc
    output logic [16:0] frame,
    output logic [15:0] next_frame,         // what the PIF will ask for next, two fields ahead
    output logic        line_start,
    output logic  [8:0] line,
    output logic        moving,
    output logic  [2:0] unmute,             // audio 2, audio 1, video
    output logic        disc_field, disc_active, field_start,
    output logic  [9:0] disc_px,
    output logic  [7:0] disc_py,
    input  logic [23:0] disc_rgb,

    // picture and sound
    output logic        ce_pix,             // 6 MHz, the overlay's pixels
    output logic        ce_pix2,            // 12 MHz, for the finer disc picture
    output logic [23:0] rgb,
    output logic        hsync, vsync, hblank, vblank,
    output logic signed [15:0] snd_left, snd_right
);
    //---------------------------------------------------------------- clocks and disc sync
    logic       hsync_disc, vsync_disc;
    ff_disc_sync #(.CLKS_PER_US(FAST ? 12 : 80)) sync
    (
        .clk, .reset, .hsync(hsync_disc), .vsync(vsync_disc), .field(disc_field), .field_start, .line_start, .line,
        .active(disc_active), .px(disc_px), .py(disc_py)
    );

    logic       ce_e, ce_q, ce_a, ce_12m, ce_6m, stopped, ce_pif_e, ce_pif_q, ce_pif_a, ce_snd_e, ce_snd_q, ce_snd_a;
    logic [7:0] ck_q;
    // The oscillators do not stop for a reset. The 6809s take their reset on E, so without clocks they would miss it.
    ff_clocks #(.FAST(FAST)) clocks
    (
        .clk, .reset(1'b0), .hsync_disc, .ce_e, .ce_q, .ce_a, .ce_12m, .ce_6m, .q(ck_q), .stopped,
        .ce_pif_e, .ce_pif_q, .ce_pif_a, .ce_snd_e, .ce_snd_q, .ce_snd_a
    );
    assign ce_pix  = ce_6m;
    assign ce_pix2 = ce_12m;

    //---------------------------------------------------------------- CPU and VGG
    logic [15:0] bus_a;
    logic  [7:0] bus_do, vgg_di, snd_data;
    logic        bus_rnw, bus_stb, vgg_irq_n, vgg_firq_n, end_screen_n, clk_4ms, snd_strobe, snd_ack, snd_reset;
    logic  [3:0] page;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_cpu_board cpu
    (
        .clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we, .dl_addr, .dl_data,
        .prg_data(8'hFF), .bus_a, .bus_do, .bus_rnw, .bus_stb, .page, .vgg_di, .vgg_irq_n, .vgg_firq_n, .end_screen_n, .clk_4ms,
        .sw_coin, .sw_x, .sw_y, .mem_protect, .snd_data, .snd_strobe, .snd_ack, .snd_reset,
        .wd_enable, .wd_reset(), .led, .nv_addr, .nv_we, .nv_din, .nv_q, .nv_written
    );

    logic [7:0] vb_o, vb_oe, pa_o, pa_oe, ovl_r, ovl_g, ovl_b;
    logic       hand1, hand2, expand, ovl_key, vsync_vgg;
    logic [18:0] vgg_ra;
    assign rom_addr = vgg_ra[17:0];
    logic [8:0] pan;
    wire  [7:0] link = (vb_o & vb_oe) | (pa_o & pa_oe) | (~vb_oe & ~pa_oe);        // RN1 pulls up
    ff_vgg vgg
    (
        .clk, .reset, .star_rider(1'b0), .zoom_b4, .ce_e, .ce_q, .ce_12m, .ce_6m, .ck_q, .ck_stopped(stopped), .hsync_disc, .vsync_disc, .ntsc(1'b0),
        .dl_we, .dl_addr, .dl_data, .bus_a, .bus_do, .bus_rnw, .bus_stb, .page, .vgg_di,
        .irq_n(vgg_irq_n), .firq_n(vgg_firq_n), .end_screen_n, .clk_4ms, .rom_addr(vgg_ra), .rom_data,
        .link_i(link), .link_o(vb_o), .link_oe(vb_oe), .hand1, .hand2, .pan, .expand,
        .ovl_r, .ovl_g, .ovl_b, .ovl_key, .hblank, .vblank, .hsync, .vsync(vsync_vgg), .field(), .h(), .v()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign vsync = vsync_vgg;

    //---------------------------------------------------------------- PIF and player
    // A disc frame starts on the lower field (BLOCKERS.md B-14).
    logic [7:0] vp_do, vp_di;
    logic       vp_wr, vp_rd, vp_dav, vp_dak;
    ff_pif pif
    (
        .clk, .reset, .ce_e(ce_pif_e), .ce_q(ce_pif_q), .ce_a(ce_pif_a), .dl_we, .dl_addr, .dl_data,
        .link_i(link), .link_o(pa_o), .link_oe(pa_oe), .hand1, .hand2,
        .vp_do, .vp_wr, .vp_di, .vp_rd, .vp_dav, .vp_dak, .next_frame
    );

    // 11 MHz for the player; in simulation 11/3 MHz without the 8049's own divider
    localparam int XT_INC = 11, XT_MOD = FAST ? 36 : 80;
    logic [6:0] xacc;
    logic       ce_11m;
    always_ff @(posedge clk)
        if (reset) begin
            xacc <= 7'd0;  ce_11m <= 1'b0;
        end else begin
            ce_11m <= (xacc >= 7'(XT_MOD - XT_INC));
            xacc   <= (xacc >= 7'(XT_MOD - XT_INC)) ? xacc - 7'(XT_MOD - XT_INC) : xacc + 7'(XT_INC);
        end
    ldp_22vp931 #(.CLKS_PER_US(FAST ? 12 : 80), .XTAL_DIV(FAST ? 0 : 1), .FIRST_FRAME(FIRST_FRAME)) player
    (
        .clk, .reset, .ce_11m, .dl_we(dl_we & (dl_addr[18:11] == 8'h38)), .dl_addr(dl_addr[10:0]), .dl_data,
        .field_start, .code_field(disc_field), .line_start, .line,
        .wdata(vp_do), .wr(vp_wr), .rd(vp_rd), .rdata(vp_di), .dav(vp_dav), .dak(vp_dak), .frame, .moving, .unmute
    );

    //---------------------------------------------------------------- sound
    ff_sound sound
    (
        .clk, .reset(reset | snd_reset), .star_rider(1'b0), .rom_addr(), .rom_data(8'hFF), .ce_e(ce_snd_e), .ce_q(ce_snd_q), .ce_a(ce_snd_a), .dl_we, .dl_addr, .dl_data,
        .cmd(snd_data), .strobe(snd_strobe), .ack(snd_ack), .left(snd_left), .right(snd_right)
    );

    //---------------------------------------------------------------- expander and key
    logic        hs_q;
    logic [23:0] exp_rgb;
    always_ff @(posedge clk) hs_q <= hsync;
    ff_expander #(.FAST(FAST)) expander
    (
        .clk, .reset, .line_load(hs_q & ~hsync), .expand, .pan,
        .disc_rgb((unmute[0] & disc_active) ? disc_rgb : 24'd0), .rgb(exp_rgb)
    );
    assign rgb = (hblank | vblank) ? 24'd0 : ovl_key ? exp_rgb : {ovl_r, ovl_g, ovl_b};
endmodule

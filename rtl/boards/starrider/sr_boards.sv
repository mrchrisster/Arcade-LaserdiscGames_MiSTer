//============================================================================
// sr_boards.sv - the complete Star Rider boardset: CPU, VGG, sound, PIF and
// expander, plus the disc's sync and the PR-8210-A. Pictures of the disc and the
// banked and image ROMs are outside.
//
// disc_rgb must follow disc_px, disc_py, disc_field and frame like a video signal.
// The lowest 14 lines of the disc's picture carry the game's track data.
// rom_addr and prg_addr need their data within half a microsecond.
//============================================================================
module sr_boards
#(
    parameter bit FAST        = 1'b0,       // simulation only: clk is 12 MHz instead of 80 MHz
    parameter int SPINUP_MS   = 6000
)
(
    input  logic        clk,
    input  logic        reset,

    input  logic        dl_we,              // MRA offsets, see ARCHITECTURE.md 9
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,
    output logic [18:0] rom_addr,           // sr_rom's layout
    input  logic  [7:0] rom_data,
    output logic [18:0] prg_addr,
    input  logic  [7:0] prg_data,

    input  logic  [7:0] sw_coin, sw_x, sw_y,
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
    output logic [15:0] next_frame,         // the frame after this one at the present speed
    output logic [10:0] step,               // and for the frames after that: frames per turn, 8 bits after the point,
    output logic  [7:0] phase,              // and the fraction at next_frame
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
    output logic signed [15:0] snd_left, snd_right,
    output logic [63:0] dbg                 // for sr_status: frame, LED, PIF status, player, last code, jumps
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
    logic [7:0] prg_q;
    ff_cpu_board #(.EXT_ROM(1'b1)) cpu
    (
        .clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we, .dl_addr, .dl_data,
        .prg_data(prg_q), .bus_a, .bus_do, .bus_rnw, .bus_stb, .page, .vgg_di, .vgg_irq_n, .vgg_firq_n, .end_screen_n, .clk_4ms,
        .sw_coin, .sw_x, .sw_y, .mem_protect, .snd_data, .snd_strobe, .snd_ack, .snd_reset,
        .wd_enable, .wd_reset(), .led, .nv_addr, .nv_we, .nv_din, .nv_q, .nv_written
    );

    // U8, U26, U45 on page 0 and U15 on page 4; U37's socket is empty
    logic       prg_ok;
    assign prg_ok   = ~page[2] | (bus_a[15:14] == 2'd0);
    assign prg_q    = prg_ok ? prg_data : 8'hFF;
    assign prg_addr = page[2] ? {5'b10110, bus_a[13:0]} : bus_a[15] ? {6'b100111, bus_a[12:0]} : {4'b1010, bus_a[14:0]};

    logic [7:0] vb_o, vb_oe, pa_o, pa_oe, ovl_r, ovl_g, ovl_b;
    logic       hand1, hand2, expand, ovl_key, vsync_vgg;
    logic       vfield, disc_bright, code;
    logic [8:0] pan;
    wire  [7:0] link = (vb_o & vb_oe) | (pa_o & pa_oe) | (~vb_oe & ~pa_oe);        // RN1 pulls up
    ff_vgg #(.CLKS_PER_US(FAST ? 12 : 80)) vgg
    (
        .clk, .reset, .star_rider(1'b1), .zoom_b4(1'b1), .ce_e, .ce_q, .ce_12m, .ce_6m, .ck_q, .ck_stopped(stopped), .hsync_disc, .vsync_disc, .ntsc(code | disc_bright),
        .dl_we, .dl_addr, .dl_data, .bus_a, .bus_do, .bus_rnw, .bus_stb, .page, .vgg_di,
        .irq_n(vgg_irq_n), .firq_n(vgg_firq_n), .end_screen_n, .clk_4ms, .rom_addr, .rom_data,
        .link_i(link), .link_o(vb_o), .link_oe(vb_oe), .hand1, .hand2, .pan, .expand,
        .ovl_r, .ovl_g, .ovl_b, .ovl_key, .hblank, .vblank, .hsync, .vsync(vsync_vgg), .field(vfield), .h(), .v()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign vsync = vsync_vgg;

    //---------------------------------------------------------------- PIF and player
    logic [7:0] pif_st, pif_nt;
    logic [2:0] plan;
    logic       plan_fwd;
    logic [8:0] pl_st;
    logic jump_n, scan_c, jump_ctl, remote_ctl, remote, standby, squelch_n, vref_n;
    sr_pif pif
    (
        .clk, .reset, .ce_e(ce_pif_e), .ce_q(ce_pif_q), .ce_a(ce_pif_a), .dl_we, .dl_addr, .dl_data,
        .link_i(link), .link_o(pa_o), .link_oe(pa_oe), .hand1, .hand2, .clk_4ms, .field(vfield),
        .jump_n, .scan_c, .jump_ctl, .remote_ctl, .remote, .standby, .squelch_n, .vref_n, .status(pif_st), .note(pif_nt), .plan, .plan_fwd
    );
    ldp_pr8210a #(.CLKS_PER_US(FAST ? 12 : 80), .SPINUP_MS(SPINUP_MS)) player
    (
        .clk, .reset, .field_start, .disc_field, .line_start, .line, .jump_n, .scan_c, .jump_ctl, .remote_ctl, .remote,
        .standby, .squelch_n, .vref_n, .code, .frame, .forecast(next_frame), .plan, .plan_fwd, .moving, .unmute, .state(pl_st)
    );
    sr_ahead ahead
    (
        .clk, .reset, .bus_we(bus_stb & ~bus_rnw), .bus_a, .bus_do, .tick(line_start && line == 9'd151 && !disc_field), .forecast(next_frame), .step, .phase
    );
    // The codes in the picture: brightness from the disc picture, half white as the limit
    logic [9:0] luma;
    always_ff @(posedge clk) begin
        luma        <= 10'(disc_rgb[23:16]) + {1'b0, disc_rgb[15:8], 1'b0} + 10'(disc_rgb[7:0]);
        disc_bright <= (luma >= 10'd440) & unmute[0] & disc_active;
    end

    //---------------------------------------------------------------- sound
    ff_sound #(.EXT_ROM(1'b1)) sound
    (
        .clk, .reset(reset | snd_reset), .star_rider(1'b1), .rom_addr(), .rom_data(8'hFF), .ce_e(ce_snd_e), .ce_q(ce_snd_q), .ce_a(ce_snd_a), .dl_we, .dl_addr, .dl_data,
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

    //---------------------------------------------------------------- state for tests
    logic [7:0] cmds, jumps, jumps_q;
    logic       jq;
    always_ff @(posedge clk) begin
        jq <= jump_n;
        if (reset) begin
            cmds <= 8'd0;  jumps <= 8'd0;  jumps_q <= 8'd0;
        end else begin
            if (pl_st[8]) cmds <= cmds + 8'd1;
            if (field_start & ~disc_field) begin jumps_q <= jumps;  jumps <= 8'd0; end
            else if (jq & ~jump_n & ~jump_ctl) jumps <= jumps + 8'd1;
        end
    end
    assign dbg = {frame[15:0], pif_nt, pif_st, 1'b0, pl_st[7:5], jump_ctl, scan_c, standby, squelch_n, pl_st[4:0], unmute, cmds, jumps_q};
endmodule

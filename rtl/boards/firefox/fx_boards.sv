//============================================================================
// fx_boards.sv - the complete Firefox boardset: main PCB, graphics PCB, demodulator's
// sync and video switches, and the 22VP931 player. The film's pictures are outside.
// See docs/Firefox.md. dl_addr follows the image layout there.
//============================================================================
module fx_boards
#(
    parameter bit FAST        = 1'b0,       // simulation only: clk is 36 MHz instead of 80 MHz
    parameter int FIRST_FRAME = 1000,
    parameter int WD_SHIFT    = 0
)
(
    input  logic        clk,                // 80 MHz
    input  logic        reset,

    input  logic        dl_we,
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    input  logic  [7:0] rdin0, opt0, opt1,
    input  logic        coin_l, coin_r, coin_aux,       // active low
    input  logic  [7:0] pitch, roll,
    output logic  [3:0] led,
    output logic  [1:0] coin_cnt,
    input  logic  [7:0] nv_addr,
    input  logic        nv_we,
    input  logic  [7:0] nv_din,
    output logic  [7:0] nv_q,
    output logic        nv_stored,

    // disc
    output logic [16:0] frame,
    output logic        line_start,
    output logic  [8:0] line,
    output logic        moving,
    output logic  [2:0] unmute,
    output logic        disc_field, disc_active, field_start,
    output logic  [9:0] disc_px,
    output logic  [7:0] disc_py,
    input  logic [23:0] disc_rgb,

    // picture and sound
    output logic        ce_pix,             // 14.3 MHz
    output logic [23:0] rgb,
    output logic        hsync, vsync, hblank, vblank,
    output logic        field,              // 1V
    input  logic signed [15:0] dsk_l, dsk_r,// disc sound, before the cabinet's switches
    output logic signed [15:0] snd_left, snd_right,
    output logic [124:0] link_log           // the last field's traffic with the player, for tools/fx/link_log.py
);
    localparam int CLKS_PER_US = FAST ? 36 : 80;

    // the download goes to memories all over the chip: one more register on the way
    logic        rl_we = 1'b0;
    logic [18:0] rl_addr;
    logic  [7:0] rl_data;
    always_ff @(posedge clk) begin
        rl_we <= dl_we;  rl_addr <= dl_addr;  rl_data <= dl_data;
    end

    //---------------------------------------------------------------- 14.318181 MHz = 80 MHz * 63 / 352
    localparam logic [8:0] INC = FAST ? 9'd35 : 9'd63, TOP = FAST ? 9'd53 : 9'd289;      // 35 / 88 in simulation
    logic [8:0] acc = 9'd0;
    logic       ce4 = 1'b0;
    always_ff @(posedge clk) begin
        ce4 <= ~reset & (acc >= TOP);
        if (reset) acc <= 9'd0;
        else       acc <= (acc >= TOP) ? acc - TOP : acc + INC;
    end

    //---------------------------------------------------------------- disc sync and the demodulator's separator (sheet 13B)
    // The same quarter crystal would drift against the player's on the cabinet; here both come from one clock.
    logic       hs_disc;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_disc_sync #(.CLKS_PER_US(CLKS_PER_US)) sync
    (
        .clk, .reset, .hsync(hs_disc), .vsync(), .field(disc_field), .field_start, .line_start, .line,
        .active(disc_active), .px(disc_px), .py(disc_py)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    logic       lhs, lvs, lfr;
    fx_sepsync #(.CLKS_PER_US(CLKS_PER_US)) sep (.clk, .reset, .csync(hs_disc), .line, .disc_field, .hsync(lhs), .vsync(lvs), .frame(lfr));

    //---------------------------------------------------------------- graphics PCB
    logic       ce2r, ce2f, v1, vbl, lhaf, lock, lock_n, irq_n, grf_h, grf_v, ce_e, ce_q, ce_a;
    logic [8:0] h;
    logic [8:1] gv;
    logic [9:0] x4;
    fx_sync timing
    (
        .clk, .reset, .ce4, .lock_n, .dsk_hsync(lhs), .dsk_vsync(lvs), .dsk_field(lfr), .ce2r, .ce2f, .h, .v1, .gv, .vblank(vbl), .lhaf, .lock,
        .irq_n, .grf_h, .grf_v, .x4, .ce_e, .ce_q, .ce_a
    );
    logic [15:0] bus_a;
    logic  [7:0] bus_do, gfx_di, tile_d;
    logic        bus_wr, cs_pf, cs_mo;
    logic [12:0] tile_a;
    logic [14:0] mo_a;
    logic [39:0] mo_d;
    logic [23:0] g_rgb;
    logic  [1:0] mix;
    fx_gfx gfx
    (
        .clk, .reset, .ce2r, .ce2f, .h, .v1, .gv, .cs_pf, .cs_mo, .a(bus_a[11:0]), .wr(bus_wr), .din(bus_do), .q(gfx_di),
        .tile_a, .tile_d, .mo_a, .mo_d, .rgb(g_rgb), .mix
    );
    // image 16000: tiles 6P (8 KB); 20000 + 8000 n: plane n, C chip then A chip
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(13)) r6p (.clk, .a_addr(tile_a), .a_we(1'b0), .a_din(8'd0), .a_q(tile_d), .b_addr(rl_addr[12:0]), .b_we(rl_we & rl_addr[18:13] == 6'd11), .b_din(rl_data), .b_q());
    genvar p;
    generate for (p = 0; p < 5; p = p + 1) begin : planes
        ff_ram #(.AW(15)) rom (.clk, .a_addr(mo_a), .a_we(1'b0), .a_din(8'd0), .a_q(mo_d[8*p +: 8]), .b_addr(rl_addr[14:0]), .b_we(rl_we & rl_addr[18:15] == 4'(p + 4)), .b_din(rl_data), .b_q());
    end endgenerate
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- main PCB
    logic       sw_dskl, sw_dskr, snd_reset, snd_wr, snd_rd, mainflag, soundflag, dsk_wr, dsk_rd, dsk_reset, dav, dak;
    logic [7:0] snd_di, dsk_do, dsk_di;
    fx_main #(.WD_SHIFT(WD_SHIFT)) main
    (
        .clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we(rl_we), .dl_addr(rl_addr), .dl_data(rl_data), .bus_a, .bus_do, .bus_wr, .cs_pf, .cs_mo, .gfx_di, .irq_n, .vblank(vbl), .lock_n,
        .rdin0, .opt0, .opt1, .coin_l, .coin_r, .coin_aux, .pitch, .roll, .led, .coin_cnt,
        .dsk_do, .dsk_wr, .dsk_rd, .dsk_reset, .dsk_di, .dsk_dav(dav), .dsk_full(~dak), .sw_dskl, .sw_dskr,
        .snd_reset, .snd_wr, .snd_di, .snd_rd, .mainflag, .soundflag, .nv_addr, .nv_we, .nv_din, .nv_q, .nv_stored
    );
    fx_sound sound
    (
        .clk, .reset, .rst_cpu(snd_reset), .ce(ce_q), .ce2r, .dl_we(rl_we), .dl_addr(rl_addr), .dl_data(rl_data), .main_wr(snd_wr), .main_do(bus_do), .main_rd(snd_rd),
        .main_di(snd_di), .mainflag, .soundflag, .dsk_l(sw_dskl ? dsk_l : 16'sd0), .dsk_r(sw_dskr ? dsk_r : 16'sd0), .left(snd_left), .right(snd_right)
    );

    //---------------------------------------------------------------- player: 11 MHz, ROM at image 1A000
    localparam logic [6:0] XTOP = FAST ? 7'd97 : 7'd69;         // 11 / 80; 11 / 108 without the 8049's divider
    logic [6:0] xacc;
    logic       ce_11m;
    always_ff @(posedge clk)
        if (reset) begin
            xacc <= 7'd0;  ce_11m <= 1'b0;
        end else begin
            ce_11m <= (xacc >= XTOP);
            xacc   <= (xacc >= XTOP) ? xacc - XTOP : xacc + 7'd11;
        end
    ldp_22vp931 #(.CLKS_PER_US(CLKS_PER_US), .XTAL_DIV(FAST ? 0 : 1), .FIRST_FRAME(FIRST_FRAME)) player
    (
        .clk, .reset(reset | dsk_reset), .ce_11m, .dl_we(rl_we & (rl_addr[18:11] == 8'h34)), .dl_addr(rl_addr[10:0]), .dl_data(rl_data),
        .field_start, .code_field(disc_field), .line_start, .line,
        .wdata(dsk_do), .wr(dsk_wr), .rd(dsk_rd), .rdata(dsk_di), .dav, .dak, .frame, .moving, .unmute
    );

    //---------------------------------------------------------------- what went over the link in one field (debugging)
    logic  [7:0] lg_n;
    logic [23:0] lg_cmd;
    logic [47:0] lg_msg;
    logic  [8:0] lg_cl, lg_ml;
    logic  [2:0] lg_cn, lg_mn;
    logic        lg_rst, lg_dav;
    always_ff @(posedge clk) begin
        lg_dav <= dav;
        if (dsk_reset) lg_rst <= 1'b1;
        if (dsk_wr) begin
            lg_cmd <= {lg_cmd[15:0], dsk_do};
            if (lg_cn == 3'd0) lg_cl <= line;
            if (lg_cn != 3'd7) lg_cn <= lg_cn + 3'd1;
        end
        if (dav & ~lg_dav) begin
            lg_msg <= {lg_msg[39:0], dsk_di};
            if (lg_mn == 3'd0) lg_ml <= line;
            if (lg_mn != 3'd7) lg_mn <= lg_mn + 3'd1;
        end
        if (field_start) begin
            link_log <= {lg_n, frame, disc_field, moving, lock, lg_rst, lg_cn, lg_cl, lg_cmd, lg_mn, lg_ml, lg_msg};
            lg_n <= lg_n + 8'd1;  lg_cn <= 3'd0;  lg_mn <= 3'd0;  lg_rst <= 1'b0;
        end
        if (reset) lg_n <= 8'd0;
    end

    //---------------------------------------------------------------- video switches (sheets 14A, 14B): thirds of graphics and disc
    // The disc's active line is 752 long and starts at 138, seen from the graphics' line start. Two more on each side: MiSTer's
    // OSD (sys/osd.v) counts in steps of 8 clks from the end of the last line, and with 752 the next line begins just where
    // such a step does. Its lines then jumped by 8 clks, a wavy menu on a CRT (sim/fx/fx_osd_tb.sv).
    localparam logic [9:0] X0 = 10'd136, X1 = X0 + 10'd756;
    logic [23:0] dsk;
    logic  [1:0] hb_d, ce_d;
    function automatic logic [7:0] blend(input logic [7:0] g, input logic [7:0] d, input logic [1:0] m);
        logic [9:0]  t;
        logic [18:0] r;
        case (m)
            2'd0:    t = {1'b0, d, 1'b0} + {2'b00, d};
            2'd1:    t = {1'b0, d, 1'b0} + {2'b00, g};
            2'd2:    t = {1'b0, g, 1'b0} + {2'b00, d};
            default: t = {1'b0, g, 1'b0} + {2'b00, g};
        endcase
        r = t * 19'd683;                                        // / 3
        return r[18:11];
    endfunction
    assign field = v1;
    always_ff @(posedge clk) begin
        ce_pix <= ce4;
        if (ce4) begin
            dsk    <= (disc_active & unmute[0]) ? disc_rgb : 24'd0;
            hblank <= ~(x4 >= X0 && x4 < X1);
            vblank <= vbl;
            hsync  <= grf_h;
            vsync  <= grf_v;
            rgb    <= {blend(g_rgb[23:16], dsk[23:16], mix), blend(g_rgb[15:8], dsk[15:8], mix), blend(g_rgb[7:0], dsk[7:0], mix)};
        end
    end
endmodule

// The separator's one-shots: horizontal sync without the half-line pulses, a 200 us vertical pulse from the second broad
// pulse on, and a frame pulse in the field whose vertical sync starts in the middle of a line.
module fx_sepsync
#(
    parameter int CLKS_PER_US = 80
)
(
    input  logic       clk, reset,
    input  logic       csync,               // the disc's sync, one pulse per half line in the blanking
    input  logic [8:0] line,
    input  logic       disc_field,
    output logic       hsync, vsync, frame
);
    logic        cs_q;
    logic [12:0] t40;                       // 40 us, not retriggerable: hides the pulses in the middle of a line
    logic  [8:0] th;                        // 4.5 us
    logic [13:0] tv;                        // 200 us
    logic  [3:0] pulse;                     // half lines since the field began
    logic  [8:0] line_q;
    wire         up = csync & ~cs_q;
    always_ff @(posedge clk) begin
        cs_q <= csync;
        if (reset) begin
            t40 <= 13'd0;  th <= 9'd0;  tv <= 14'd0;  pulse <= 4'd15;  line_q <= 9'd0;
        end else begin
            line_q <= line;
            if (t40 != 13'd0) t40 <= t40 - 13'd1;
            else if (up) begin t40 <= 13'(CLKS_PER_US * 40);  th <= 9'(CLKS_PER_US * 9 / 2); end
            if (th != 9'd0 && ~(up && t40 == 13'd0)) th <= th - 9'd1;
            if (line == 9'd0 && line_q != 9'd0) pulse <= 4'd0;
            else if (up & pulse != 4'd15)       pulse <= pulse + 4'd1;
            if (up & pulse == 4'd6)  tv <= 14'(CLKS_PER_US * 200);           // half line 7: the second broad pulse
            else if (tv != 14'd0)    tv <= tv - 14'd1;
        end
        hsync <= (th != 9'd0);
        vsync <= (tv != 14'd0);
        frame <= (tv != 14'd0) & disc_field;
    end
endmodule

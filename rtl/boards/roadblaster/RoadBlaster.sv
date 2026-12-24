//============================================================================
// Road Blaster (Data East, 1985) and Bega's Battle (1983) — VDO-1 / VDO-2 board pair: 2x 6502A,
// 2x AY-3-8910, MC68B50 serial link to a Sony LDP-1000.
//
// Facts come from the game program itself (disassembly), Daphne bega.cpp and MAME deco_ld.cpp;
// what is still a guess is listed in docs/road_blaster_board.md and docs/begas_battle.md.
//
// Main 6502:   0000-0FFF RAM            1000 R joystick / W coin counters
//              1001 R coins, starts, DSW1 / W clears the coin NMI
//              1002 R DSW2              1003 R bit 7 = vblank / W video control
//              1004 W sound command     1006-1007 MC68B50
//              1800-1837 palette (write only, inverted BBGGGRRR)
//              2000-3FFF two tile planes, A11 not decoded: 2000 code / 2400 attribute (plane A),
//              3000 / 3400 (plane B); the first and last tile rows double as the sprite lists
//              C000-FFFF ROM, Bega's Battle 4000-FFFF
//   IRQ = MC68B50 receive, NMI = coin.
// Sound 6502:  0000-07FF RAM, 2000/4000 AY 1 data/address, 6000/8000 AY 2 data/address,
//              A000 R command (IRQ until read), C000 W unknown, E000-FFFF ROM
//   NMI = music tick, every 32 lines.
//============================================================================
module RoadBlaster
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000,
    parameter [31:0] CPU_HZ = 32'd1_500_000,     // both 6502A: 12 MHz / 8, the AY clock too
    parameter [31:0] BAUD   = 32'd9600
)
(
    input                reset,        // active LOW
    input                clk_sys,
    input                bega,         // 1 = Bega's Battle: 48K program, a second set of graphics for plane A

    input          [6:0] p1,           // {button 3, brake, turbo, right, left, up, down} active HIGH
    input          [3:0] cab,          // {coin2, coin1, start2, start1} active HIGH
    input         [15:0] dsw,          // dsw[7:0] = DSW1 ($1001, low nibble), dsw[15:8] = DSW2 ($1002); active low

    output signed [15:0] sound_l,
    output signed [15:0] sound_r,

    // ---- shared program ROM: 0000 main (C000-FFFF), 4000 sound (E000-FFFF);
    //      Bega's Battle: 4000 main (4000-FFFF), 0000 sound ----
    output reg    [15:0] rom_addr,
    input          [7:0] rom_data,
    // ---- shared sprite ROM: 3 planes of 8K; Bega's Battle: 3 at 2000 (plane B), 3 at 8000 (plane A) ----
    output reg    [15:0] gfx_addr,
    input          [7:0] gfx_data,

    input                pause,
    input                disc_hold,
    input          [3:0] post_seek_frames,
    input                disc_2997,
    input         [16:0] disc_leader,
    input                vblank,

    output               ld_search_cmd_o,
    output               ld_play_end_o,
    output        [16:0] ld_frame_o,
    output               ld_playing_o,

    // ---- overlay ----
    input         [15:0] ovl_hraw,     // 512-wide raster column
    input         [15:0] ovl_vpos,
    input         [15:0] ovl_vnext,    // ovl_vpos of the next raster line
    output reg    [23:0] ovl_rgb,
    output reg           ovl_opaque,

    output               dbg_led,      // solid once the program has written its video control port

    // ---- high-score file (config/nvram), see rtl/score_keeper.sv ----
    input                nv_download, nv_wr,
    input          [9:0] nv_addr,
    input          [7:0] nv_din,
    output         [7:0] nv_q,
    output               nv_request,

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::ldp_i_t  ldp_0_i,
    input  chip_pool_pkg::ldp_o_t  ldp_0_o,
    output chip_pool_pkg::m6502_i_t cpu_0_i,    // main CPU
    input  chip_pool_pkg::m6502_o_t cpu_0_o,
    output chip_pool_pkg::m6502_i_t cpu_1_i,    // sound CPU
    input  chip_pool_pkg::m6502_o_t cpu_1_o,
    output chip_pool_pkg::ay_i_t   ay_0_i,      // AY 1
    input  chip_pool_pkg::ay_o_t   ay_0_o,
    output chip_pool_pkg::jt49_i_t jt49_0_i,    // AY 2
    input  chip_pool_pkg::jt49_o_t jt49_0_o,
    output chip_pool_pkg::ram_i_t  ram0_i,      // main RAM
    input  chip_pool_pkg::ram_o_t  ram0_o,
    output chip_pool_pkg::ram_i_t  ram1_i,      // tile planes
    input  chip_pool_pkg::ram_o_t  ram1_o,
    output chip_pool_pkg::ram_i_t  ram2_i,      // sound RAM
    input  chip_pool_pkg::ram_o_t  ram2_o
);
    wire sk_hold;                                 // score_keeper is copying
    //--------------------------------------------------------- clocking ------
    localparam [31:0] CDIV32 = CLK_HZ / CPU_HZ;
    localparam  [7:0] CDIV   = CDIV32[7:0];
    reg  [7:0] cdiv;
    reg        ce_m, ce_s, ce_ay;                 // the two CPUs half a cycle apart
    always @(posedge clk_sys) begin
        ce_m <= 1'b0; ce_s <= 1'b0; ce_ay <= 1'b0;
        if (!reset) cdiv <= 8'd0;
        else if (!pause && !sk_hold) begin
            cdiv  <= (cdiv == CDIV - 8'd1) ? 8'd0 : cdiv + 8'd1;
            ce_m  <= (cdiv == CDIV - 8'd1);
            ce_ay <= (cdiv == CDIV - 8'd1);
            ce_s  <= (cdiv == (CDIV >> 1));
        end
    end

    //--------------------------------------------------------- CPUs ----------
    wire [15:0] ma = cpu_0_o.a,     sa = cpu_1_o.a;
    wire  [7:0] mdo = cpu_0_o.dout, sdo = cpu_1_o.dout;
    reg   [7:0] mdi, sdi;
    wire        mwe = cpu_0_o.we,   swe = cpu_1_o.we;
    wire        m_irq_n, m_nmi_n, s_irq_n;
    reg         s_nmi_n;
    assign cpu_0_i.reset_n = reset;    assign cpu_0_i.ce = ce_m;        assign cpu_0_i.irq_n = m_irq_n;
    assign cpu_0_i.nmi_n = m_nmi_n;    assign cpu_0_i.di = mdi;
    assign cpu_1_i.reset_n = reset;    assign cpu_1_i.ce = ce_s;        assign cpu_1_i.irq_n = s_irq_n;
    assign cpu_1_i.nmi_n = s_nmi_n;    assign cpu_1_i.di = sdi;
    wire m_wr = ce_m & mwe, m_rd = ce_m & ~mwe;   // one clock, at the end of the bus cycle
    wire s_wr = ce_s & swe, s_rd = ce_s & ~swe;

    // One ROM port, shared by turns, locked to the CPU phases: 2 clocks for the ROM, 1 to spare.
    reg [3:0] md, sd;
    reg [3:0] vec = 4'd0;
    reg [7:0] mrom, srom;
    wire [15:0] m_ra = bega ? ma : {2'b00, ma[13:0]};
    wire [15:0] s_ra = {1'b0, ~bega, 1'b0, sa[12:0]};
    always @(posedge clk_sys) begin
        md <= {md[2:0], ce_m};  sd <= {sd[2:0], ce_s};
        if (md[0]) rom_addr <= m_ra;
        if (sd[0]) rom_addr <= s_ra;
        if (md[3]) mrom <= rom_data;
        if (sd[3]) srom <= rom_data;
        if (!reset) begin                           // reset vectors ready before either CPU starts
            md <= 4'd0; sd <= 4'd0; vec <= vec + 4'd1;
            rom_addr <= vec[3] ? s_ra : m_ra;
            if (vec == 4'd7)  mrom <= rom_data;
            if (vec == 4'd15) srom <= rom_data;
        end
    end

    //--------------------------------------------------------- main decode ---
    wire m_ram  = (ma[15:12] == 4'h0);
    wire m_io   = (ma[15:11] == 5'b00010);        // 1000-17FF
    wire m_pal  = (ma[15:11] == 5'b00011);        // 1800-1FFF
    wire m_vram = (ma[15:13] == 3'b001);          // 2000-3FFF
    wire        sk_own, sk_we;
    wire [13:0] sk_addr, sk_raddr;
    wire  [7:0] sk_din;
    // Best five drivers: 0270-02A1, a name (8) and a score (2) each. C02F follows the call that writes the defaults;
    // the same routine puts the best score in B2-B3.
    // Bega's Battle: 0233-026B, the best score (3), eight more slots of scores and names; 4427 ends the defaults routine.
    wire sk_trap  = (ma == (bega ? 16'h4427 : 16'hC02F)) & ~mwe;
    wire sk_touch = m_ram & mwe & (bega ? (ma[11:0] >= 12'h233) & (ma[11:0] < 12'h26C)
                                        : (ma[11:0] >= 12'h270) & (ma[11:0] < 12'h2A2));
    assign ram0_i.a_addr = sk_own ? sk_addr : {2'd0, ma[11:0]};  assign ram0_i.a_we = sk_own ? sk_we : m_ram & mwe;
    assign ram0_i.a_din  = sk_own ? sk_din : mdo;                assign ram0_i.b_addr = sk_raddr;
    assign nv_q = ram0_o.b_q;
    score_keeper #(.N(10'd50), .ID(8'h12), .WORK(14'h0270), .XTRA(1'b1), .XA(14'h00B2),
                   .N2(10'd57), .ID2(8'h14), .WORK2(14'h0233), .QUIET(CLK_HZ[27:0])) u_scores (
        .clk(clk_sys), .run(reset), .alt(bega), .en(1'b1), .trap(sk_trap), .touch(sk_touch), .hold(sk_hold),
        .own(sk_own), .addr(sk_addr), .we(sk_we), .din(sk_din), .q(ram0_o.a_q),
        .nv_download(nv_download), .nv_wr(nv_wr), .nv_addr(nv_addr), .nv_din(nv_din), .nv_raddr(sk_raddr), .request(nv_request)
    );
    reg [10:0] vr_a;  reg vr_pl;
    assign ram1_i.a_addr = {2'd0, ma[12], ma[10:0]};  assign ram1_i.a_we = m_vram & mwe;
    assign ram1_i.a_din  = mdo;                       assign ram1_i.b_addr = {2'd0, vr_pl, vr_a};

    wire [7:0] in0 = {1'b1, ~p1};
    wire [7:0] in1 = {~cab[3], ~cab[2], ~cab[0], ~cab[1], dsw[3:0]};
    wire       acia_irq;
    reg  [7:0] acia_st, acia_rx;
    reg  [7:0] m_ioq;
    always @(posedge clk_sys)
        case (ma[2:0])
            3'd0: m_ioq <= in0;
            3'd1: m_ioq <= in1;
            3'd2: m_ioq <= dsw[15:8];
            3'd3: m_ioq <= {vblank, 7'd0};
            3'd6: m_ioq <= acia_st;
            3'd7: m_ioq <= acia_rx;
            default: m_ioq <= 8'hBF;              // 1004-1005: sound CPU status, never read by this game
        endcase
    always @(*)
        if      (ma[15] | (bega & ma[14])) mdi = mrom;
        else if (m_ram)  mdi = ram0_o.a_q;
        else if (m_vram) mdi = ram1_o.a_q;
        else if (m_io)   mdi = m_ioq;
        else             mdi = 8'hFF;

    // Coin: latched, cleared by the handler's write to 1001.
    reg [1:0] coin_q;  reg coin_nmi, vctl_seen;
    // 1003: the program writes 08, and 09 around every disc search (picture blanking?); not modelled.
    always @(posedge clk_sys)
        if (!reset) begin coin_q <= 2'b00; coin_nmi <= 1'b0; vctl_seen <= 1'b0; end
        else begin
            coin_q <= cab[3:2];
            if (|(cab[3:2] & ~coin_q)) coin_nmi <= 1'b1;
            else if (m_wr && m_io && ma[2:0] == 3'd1) coin_nmi <= 1'b0;
            if (m_wr && m_io && ma[2:0] == 3'd3) vctl_seen <= 1'b1;
        end
    assign m_nmi_n = ~coin_nmi;
    assign dbg_led = vctl_seen;

    //--------------------------------------------------------- MC68B50 -------
    // Whole bytes at the line rate (10 bits each); the program sets /64, 8N1, receive interrupt.
    localparam [31:0] BYTE_CLKS = (CLK_HZ / BAUD) * 32'd10;
    reg  [6:0] ctl;                               // CR7 = receive interrupt, CR6-5 = transmit
    reg        cr7, rdrf, ovrn, tdre, tx_run, rx_run;
    reg [19:0] tx_t, rx_t;
    reg  [7:0] tdr, tsr, rsr;
    reg        ld_stb, ld_pop;
    wire       mrst = (ctl[1:0] == 2'b11);
    assign acia_irq = (cr7 & (rdrf | ovrn)) | (tdre & (ctl[6:5] == 2'b01));
    assign m_irq_n  = ~acia_irq;
    wire acia_w = m_wr & m_io & (ma[2:1] == 2'b11), acia_rd = m_rd & m_io & (ma[2:0] == 3'd7);
    always @(posedge clk_sys) begin
        ld_stb <= 1'b0; ld_pop <= 1'b0;
        acia_st <= {acia_irq, 1'b0, ovrn, 3'b000, tdre & ~mrst, rdrf};
        if (!reset) begin
            ctl <= 7'h03; cr7 <= 1'b0; rdrf <= 1'b0; ovrn <= 1'b0; tdre <= 1'b1; tx_run <= 1'b0; rx_run <= 1'b0;
            tx_t <= 20'd0; rx_t <= 20'd0; tdr <= 8'd0; tsr <= 8'd0; rsr <= 8'd0; acia_rx <= 8'd0;
        end else begin
            // transmitter
            if (tx_run && !pause) begin
                if (tx_t == 20'd0) begin tx_run <= 1'b0; ld_stb <= 1'b1; end else tx_t <= tx_t - 20'd1;
            end
            if (!tx_run && !ld_stb && !tdre) begin tsr <= tdr; tdre <= 1'b1; tx_run <= 1'b1; tx_t <= BYTE_CLKS[19:0]; end
            // receiver
            if (rx_run) begin
                if (rx_t != 20'd0) begin if (!pause) rx_t <= rx_t - 20'd1; end
                else begin
                    rx_run <= 1'b0;
                    if (rdrf) ovrn <= 1'b1; else begin acia_rx <= rsr; rdrf <= 1'b1; end
                end
            end else if (ldp_0_o.tx_valid && !ld_pop) begin
                rsr <= ldp_0_o.tx_byte; ld_pop <= 1'b1; rx_run <= 1'b1; rx_t <= BYTE_CLKS[19:0];
            end
            // CPU side
            if (acia_rd) begin rdrf <= 1'b0; ovrn <= 1'b0; end
            if (acia_w && !ma[0]) begin {cr7, ctl} <= mdo; end
            if (acia_w &&  ma[0]) begin tdr <= mdo; tdre <= 1'b0; end
            if (mrst) begin rdrf <= 1'b0; ovrn <= 1'b0; tdre <= 1'b1; end
        end
    end

    //--------------------------------------------------------- LDP-1000 ------
    assign ldp_0_i.player_sel = 4'd3;             // Sony serial front-end (LDP-1450, a superset)
    assign ldp_0_i.pr8210_555 = 1'b0;
    assign ldp_0_i.cmd_stb = ld_stb;  assign ldp_0_i.cmd_byte = tsr;
    assign ldp_0_i.blip = 1'b0;       assign ldp_0_i.tx_pop = ld_pop;
    assign ldp_0_i.pause = pause;     assign ldp_0_i.disc_hold = disc_hold;
    assign ldp_0_i.post_seek_frames = post_seek_frames;  assign ldp_0_i.disc_2997 = disc_2997;
    assign ldp_0_i.park_frame = disc_leader;  assign ldp_0_i.status_rd = 1'b0;
    assign ldp_0_i.cmd_oe = 1'b1;
    assign ld_search_cmd_o = ldp_0_o.search_cmd;  assign ld_play_end_o = ldp_0_o.play_end;
    assign ld_frame_o = ldp_0_o.curr_frame;       assign ld_playing_o = ldp_0_o.playing;

    //--------------------------------------------------------- sound CPU -----
    wire s_ram = (sa[15:13] == 3'd0);
    assign ram2_i.a_addr = {3'd0, sa[10:0]};  assign ram2_i.a_we = s_ram & swe;
    assign ram2_i.a_din  = sdo;               assign ram2_i.b_addr = 14'd0;
    reg [7:0] cmd;  reg cmd_irq;
    always @(posedge clk_sys)
        if (!reset) begin cmd <= 8'd0; cmd_irq <= 1'b0; end
        else if (m_wr && m_io && ma[2:0] == 3'd4) begin cmd <= mdo; cmd_irq <= 1'b1; end
        else if (s_rd && sa[15:13] == 3'b101) cmd_irq <= 1'b0;
    assign s_irq_n = ~cmd_irq;
    always @(*)
        if      (sa[15:13] == 3'b111) sdi = srom;
        else if (s_ram)               sdi = ram2_o.a_q;
        else if (sa[15:13] == 3'b101) sdi = cmd;
        else                          sdi = 8'hFF;

    // Music tick: every 32 lines, 491.7 Hz (Daphne tuned 500 Hz by ear).
    localparam [31:0] NMI_CLKS = (CLK_HZ / 32'd15734) * 32'd32;
    reg [17:0] nmi_t;
    always @(posedge clk_sys)
        if (!reset) begin nmi_t <= 18'd0; s_nmi_n <= 1'b1; end
        else if (!pause) begin
            nmi_t   <= (nmi_t == NMI_CLKS[17:0] - 18'd1) ? 18'd0 : nmi_t + 18'd1;
            s_nmi_n <= nmi_t[17] | (nmi_t < NMI_CLKS[18:1]);
        end

    // AY 1 = the shared jt49_bus, AY 2 = the shared bare jt49 (address latched here).
    reg [3:0] ay2_a;
    always @(posedge clk_sys) if (!reset) ay2_a <= 4'd0; else if (s_wr && sa[15:13] == 3'b100) ay2_a <= sdo[3:0];
    assign ay_0_i.ce = ce_ay;
    assign ay_0_i.bdir = s_wr & (sa[15:13] == 3'b001 || sa[15:13] == 3'b010);
    assign ay_0_i.bc1  = s_wr & (sa[15:13] == 3'b010);
    assign ay_0_i.din = sdo;  assign ay_0_i.ioa_in = 8'hFF;  assign ay_0_i.iob_in = 8'hFF;
    wire ay2_w = s_wr & (sa[15:13] == 3'b011);
    assign jt49_0_i.rst_n = reset;  assign jt49_0_i.ce = ce_ay;  assign jt49_0_i.addr = ay2_a;
    assign jt49_0_i.cs_n = ~ay2_w;  assign jt49_0_i.wr_n = ~ay2_w;  assign jt49_0_i.din = sdo;
    // Same scale and bias as the other AY boards: 0..24480, silence at -12288. AY 1 right, AY 2 left (Daphne).
    reg [9:0] mix1, mix2;
    always @(posedge clk_sys) begin
        mix1 <= {2'd0, ay_0_o.a}   + {2'd0, ay_0_o.b}   + {2'd0, ay_0_o.c};
        mix2 <= {2'd0, jt49_0_o.a} + {2'd0, jt49_0_o.b} + {2'd0, jt49_0_o.c};
    end
    assign sound_r = $signed({1'b0, mix1, 5'd0}) - 16'sd12288;
    assign sound_l = $signed({1'b0, mix2, 5'd0}) - 16'sd12288;

    //--------------------------------------------------------- palette -------
    (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] pal [0:63];
    always @(posedge clk_sys) if (m_wr && m_pal) pal[ma[5:0]] <= mdo;

    //--------------------------------------------------------- renderer ------
    // Draws the next line into one half of a double line buffer: sprites, then plane A, then plane B
    // (MAME's order). Colour group 6 for sprites and 5 for tiles, also MAME's: the program animates
    // group 5 and leaves 6 alone. About 3,300 clocks of the 5,080 in a line.
    localparam [7:0] V_OFS = 8'd8;                // 240 lines from the second tile row
    reg  [3:0] lbuf [0:511];                      // {sprite, pixel}
    reg  [8:0] lb_wa;  reg [3:0] lb_wd;  reg lb_we;
    wire [8:0] lb_ra = {ovl_vpos[0], ovl_hraw[8:1]};
    reg  [3:0] lb_q;
    always @(posedge clk_sys) begin
        if (lb_we) lbuf[lb_wa] <= lb_wd;
        lb_q <= lbuf[lb_ra];
    end

    localparam [3:0] R_IDLE=0, R_CLR=1, R_S0=2, R_S1=3, R_S2=4, R_S3=5, R_T0=6, R_T1=7, R_G0=8, R_G1=9, R_G2=10,
                     R_G3=11, R_PX=12, R_NEXT=13;
    reg  [3:0] rs;
    reg  [1:0] rw;                                // RAM / ROM wait
    reg [15:0] line_q;                            // line being (or last) drawn
    reg  [7:0] y;
    reg        half, spr, pl;
    reg  [4:0] n;                                 // sprite slot (16: 8 at the top, 8 at the bottom) or tile column
    reg        wide;                              // second half of a 16-wide sprite
    reg  [7:0] s_at, s_code, s_y, s_x, t_code, g0, g1, g2;
    reg  [2:0] px;
    reg  [8:0] wx;
    wire [7:0] s_dy   = y - s_y;
    wire [3:0] s_row  = s_at[1] ? s_dy[3:0] : ~s_dy[3:0];              // row 0 is the last byte
    wire       s_half = s_at[2] ? ~wide : wide;
    wire [12:0] s_cell = {s_code, s_half, s_row};
    wire [12:0] t_cell = {ram1_o.b_q[1:0], t_code, ~y[2:0]};           // valid when the attribute arrives
    reg  [12:0] gcell;
    wire  [2:0] g_base = !bega ? 3'd0 : pl ? 3'd1 : 3'd4;             // first 8K of this plane's graphics
    wire [2:0] bitn   = (spr && s_at[2]) ? 3'd7 - px : px;             // bit 0 is the leftmost pixel
    wire [2:0] pix    = {g0[bitn], g1[bitn], g2[bitn]};
    wire [10:0] slot  = {(n[3] ? 6'b011111 : 6'b000000), n[2:0], 2'b00};
    always @(posedge clk_sys) begin
        lb_we <= 1'b0;
        if (!reset) begin rs <= R_IDLE; line_q <= 16'hFFFF; rw <= 2'd0; end
        else if (rw != 2'd0) rw <= rw - 2'd1;
        else case (rs)
            R_IDLE: if (ovl_vnext != line_q) begin
                line_q <= ovl_vnext; y <= ovl_vnext[7:0] + V_OFS; half <= ovl_vnext[0];
                wx <= 9'd0; rs <= R_CLR;
            end
            R_CLR: begin
                lb_we <= 1'b1; lb_wa <= {half, wx[7:0]}; lb_wd <= 4'd0; wx <= wx + 9'd1;
                if (wx[7:0] == 8'hFF) begin spr <= 1'b1; pl <= 1'b1; n <= 5'd0; rs <= R_S0; end
            end
            // sprite list: attribute, code, y, x
            R_S0: begin vr_pl <= pl; vr_a <= slot;          wide <= 1'b0; rw <= 2'd2; rs <= R_S1; end
            R_S1: begin s_at <= ram1_o.b_q;   vr_a <= slot | 11'd1; rw <= 2'd2; rs <= ram1_o.b_q[0] ? R_S2 : R_NEXT; end
            R_S2: begin s_code <= ram1_o.b_q; vr_a <= slot | 11'd2; rw <= 2'd2; rs <= R_S3; end
            R_S3: begin s_y <= ram1_o.b_q;    vr_a <= slot | 11'd3; rw <= 2'd2; rs <= R_G0; end
            R_T0: begin vr_pl <= pl; vr_a <= {1'b0, y[7:3], n};     rw <= 2'd2; rs <= R_T1; end
            R_T1: begin t_code <= ram1_o.b_q; vr_a <= {1'b1, y[7:3], n}; rw <= 2'd2; rs <= R_G0; end
            R_G0: begin
                if (spr) begin
                    if (!wide) s_x <= ram1_o.b_q;
                    gcell <= s_cell; gfx_addr <= {g_base, s_cell};
                    wx <= {1'b0, wide ? s_x : ram1_o.b_q} + {5'd0, wide, 3'd0};
                end else begin
                    gcell <= t_cell; gfx_addr <= {g_base, t_cell}; wx <= {1'b0, n, 3'd0};
                end
                rw <= 2'd2; rs <= (spr && s_dy[7:4] != 4'd0) ? R_NEXT : R_G1;
            end
            R_G1: begin g0 <= gfx_data; gfx_addr <= {g_base + 3'd1, gcell}; rw <= 2'd2; rs <= R_G2; end
            R_G2: begin g1 <= gfx_data; gfx_addr <= {g_base + 3'd2, gcell}; rw <= 2'd2; rs <= R_G3; end
            R_G3: begin g2 <= gfx_data; px <= 3'd0; rs <= R_PX; end
            R_PX: begin
                lb_wa <= {half, wx[7:0]}; wx <= wx + 9'd1; px <= px + 3'd1;
                lb_wd <= {spr, pix};  lb_we <= !wx[8] && (pix != 3'd0);
                if (px == 3'd7) begin
                    if (spr && !wide) begin wide <= 1'b1; rs <= R_G0; end else rs <= R_NEXT;
                end
            end
            R_NEXT: begin
                n <= n + 5'd1; rs <= spr ? R_S0 : R_T0;
                if (spr && n == 5'd15) begin
                    n <= 5'd0; pl <= ~pl;                      // plane B's list first, then plane A's
                    if (!pl) begin spr <= 1'b0; pl <= 1'b0; rs <= (y[7:3] == 5'd0 || y[7:3] == 5'd31) ? R_IDLE : R_T0; end
                end else if (!spr && n == 5'd31) begin
                    pl <= 1'b1; if (pl) rs <= R_IDLE;
                end
            end
            default: rs <= R_IDLE;
        endcase
    end

    // Line buffer 1 clock, colour 1 clock: settled long before the raster samples it.
    wire [7:0] col = ~pal[{lb_q[3] ? 3'd6 : 3'd5, lb_q[2:0]}];
    function [7:0] dac(input [2:0] v); dac = (v[0] ? 8'h21 : 8'h00) + (v[1] ? 8'h47 : 8'h00) + (v[2] ? 8'h97 : 8'h00); endfunction
    reg in_win;
    always @(posedge clk_sys) begin
        in_win     <= (ovl_vpos < 16'd240) && (ovl_hraw < 16'd512);
        ovl_rgb    <= {dac(col[2:0]), dac(col[5:3]), dac({col[7:6], 1'b0})};
        ovl_opaque <= in_win && (lb_q[2:0] != 3'd0);
    end
endmodule

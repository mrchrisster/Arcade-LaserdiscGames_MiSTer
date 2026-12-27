//============================================================================
// Interstellar Laser Fantasy (Funai / Gakken, 1983) — three Z80s, two SN76489, one 32x32 tile plane, 48 sprites,
// Pioneer LD-V1000. Facts and open points: docs/interstellar_board.md.
//
//   main    0000-9FFF program  A000-A7FF RAM  A800-ABFF tile numbers  AC00-AFFF tile colours  B000-B1FF sprites
//           IN  0 stick, buttons  2 DSW1  3 DSW2, coins, starts  5 latch from the disc CPU
//           OUT 0 sound command   2 lamps, sound gates  3 re-arm the coin NMI  4 background colour  5 latch to the disc CPU
//   sound   0000-1FFF program  4000-47FF RAM   IN 0 command, 1 re-arm the NMI   OUT 1, 2 the SN76489s (bits reversed)
//   disc    0000-17FF program  1800-1FFF RAM   0 player  1 latches  2 IN re-arms the NMI  3 OUT not 0 = hide the disc
// Inter Stellar: Zangus (zangus = 1) differs in the disc CPU's memory only: 0000-1BFF program, 1C00-1FFF RAM, 2000-7FFF the film's
// hit boxes, which lie in the graphics ROM at A000-FFFF.
//============================================================================
module Interstellar
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000,
    parameter [31:0] CPU_HZ = 32'd3_072_000,     // as on Esh's Aurunmilla, 18.432 MHz / 6
    parameter [31:0] CPU_HZ_ZANGUS = 32'd4_000_000,     // at 3.072 MHz its main loop misses every other vertical interrupt during play
    parameter [31:0] SN_HZ  = 32'd3_072_000      // the boards have one crystal; the program's notes are in tune at 3.579545 MHz
)
(
    input                reset,        // active LOW
    input                clk_sys,

    input          [5:0] in0,          // {button 2, button 1, down, up, left, right} active HIGH
    input          [4:0] cab,          // {test, start2, start1, coin2, coin1} active HIGH
    input         [15:0] dsw,          // DSW2 (bits 0-2), DSW1

    output signed [15:0] sound_l,
    output signed [15:0] sound_r,

    output reg    [15:0] rom_addr,     // shared program ROM: main 0000, sound A000, disc C000
    input          [7:0] rom_data,
    output reg    [15:0] gfx_addr,     // shared graphics ROM: planes 2, 1, 0 at 0000, 2000, 4000, PROMs R, G, B at 6000
    input          [7:0] gfx_data,
    input                zangus,
    output        [14:0] tbl_addr,     // Zangus: hit boxes, second port of the graphics ROM
    input          [7:0] tbl_data,

    input                pause,
    input                disc_hold,
    input          [3:0] post_seek_frames,
    input                disc_2997,
    input         [16:0] disc_leader,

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

    output               dbg_led,      // solid once the disc CPU has shown the disc

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::z80w_i_t    z80m_i,   // main
    input  chip_pool_pkg::z80w_o_t    z80m_o,
    output chip_pool_pkg::z80_i_t     z80d_i,   // disc (the player firmware's Z80; this board uses the built-in player)
    input  chip_pool_pkg::z80_o_t     z80d_o,
    output chip_pool_pkg::z80_i_t     z80s_i,   // sound
    input  chip_pool_pkg::z80_o_t     z80s_o,
    output chip_pool_pkg::sn76489_i_t sn0_i, sn1_i,
    input  chip_pool_pkg::sn76489_o_t sn0_o, sn1_o,
    output chip_pool_pkg::ldp_i_t     ldp_0_i,
    input  chip_pool_pkg::ldp_o_t     ldp_0_o,
    output chip_pool_pkg::ram_i_t     ram0_i,   // main: 0000 work, 0800 tiles, 0C00 colours, 1000 sprites
    input  chip_pool_pkg::ram_o_t     ram0_o,
    output chip_pool_pkg::ram_i_t     ram1_i,   // 0000 sound CPU, 0800 disc CPU
    input  chip_pool_pkg::ram_o_t     ram1_o,
    output chip_pool_pkg::ram_i_t     ram2_i,   // two line buffers
    input  chip_pool_pkg::ram_o_t     ram2_o,
    output chip_pool_pkg::ram_i_t     ram3_i,   // colours {green, red}
    input  chip_pool_pkg::ram_o_t     ram3_o,
    output chip_pool_pkg::ram_i_t     ram4_i,   // colours {0, blue}
    input  chip_pool_pkg::ram_o_t     ram4_o
);
    //--------------------------------------------------------- clocking ------
    wire       frozen = pause;
    reg        run;                               // colour tables copied
    wire [31:0] cpu_hz = zangus ? CPU_HZ_ZANGUS : CPU_HZ;
    reg [31:0] acc, acc_sn;
    reg        ce, ce_sn;
    always @(posedge clk_sys) begin
        ce <= 1'b0; ce_sn <= 1'b0;
        if (!reset) begin acc <= 32'd0; acc_sn <= 32'd0; end
        else if (!frozen && run) begin
            if (acc_sn + SN_HZ >= CLK_HZ) begin acc_sn <= acc_sn + SN_HZ - CLK_HZ; ce_sn <= 1'b1; end
            else acc_sn <= acc_sn + SN_HZ;
            if (acc + cpu_hz >= CLK_HZ) begin acc <= acc + cpu_hz - CLK_HZ; ce <= 1'b1; end
            else acc <= acc + cpu_hz;
        end
    end

    //--------------------------------------------------------- CPUs ----------
    wire [15:0] ma = z80m_o.a, sa = z80s_o.a, da = z80d_o.a;
    wire  [7:0] mq = z80m_o.dout, sq = z80s_o.dout, dq = z80d_o.dout;
    wire m_mem = ~z80m_o.mreq_n & z80m_o.rfsh_n, m_io = ~z80m_o.iorq_n & z80m_o.m1_n;
    wire s_mem = ~z80s_o.mreq_n & z80s_o.rfsh_n, s_io = ~z80s_o.iorq_n & z80s_o.m1_n;
    wire d_mem = ~z80d_o.mreq_n & z80d_o.rfsh_n, d_io = ~z80d_o.iorq_n & z80d_o.m1_n;
    wire m_iack = ~z80m_o.iorq_n & ~z80m_o.m1_n, d_iack = ~z80d_o.iorq_n & ~z80d_o.m1_n;
    // one clock at the start of each I/O access
    reg  m_wq, s_wq, d_wq, s_rq, d_rq;
    wire m_out = m_io & ~z80m_o.wr_n & ~m_wq;
    wire s_out = s_io & ~z80s_o.wr_n & ~s_wq, s_in = s_io & ~z80s_o.rd_n & ~s_rq;
    wire d_out = d_io & ~z80d_o.wr_n & ~d_wq, d_in = d_io & ~z80d_o.rd_n & ~d_rq;
    always @(posedge clk_sys) begin
        m_wq <= m_io & ~z80m_o.wr_n;
        s_wq <= s_io & ~z80s_o.wr_n;  s_rq <= s_io & ~z80s_o.rd_n;
        d_wq <= d_io & ~z80d_o.wr_n;  d_rq <= d_io & ~z80d_o.rd_n;
    end

    // One ROM port and one small RAM port, shared by turns of 4 clocks: a CPU has 26 clocks to a cycle (Zangus 20).
    reg  [1:0] tn, tc;                            // whose turn, clock in the turn
    reg  [7:0] m_rom, s_rom, d_rom, s_ram, d_ram;
    always @(posedge clk_sys) begin
        tc <= tc + 2'd1;
        if (!reset) begin tn <= 2'd0; tc <= 2'd0; end
        else if (tc == 2'd3) tn <= (tn == 2'd2) ? 2'd0 : tn + 2'd1;
        if (tc == 2'd0) rom_addr <= (tn == 2'd0) ? ma : (tn == 2'd1) ? {3'b101, sa[12:0]} : {3'b110, da[12:0]};
        if (tc == 2'd3) case (tn)
            2'd0: m_rom <= rom_data;
            2'd1: begin s_rom <= rom_data; s_ram <= ram1_o.a_q; end
            default: begin d_rom <= rom_data; d_ram <= ram1_o.a_q; end
        endcase
    end
    wire s_cs = s_mem & (sa[15:13] == 3'b010);
    wire d_ramsel = (da[12:11] == 2'b11) & (~zangus | da[10]);
    wire d_cs = d_mem & (da[15:13] == 3'b000) & d_ramsel;
    assign tbl_addr = da[14:0];
    assign ram1_i.a_addr = (tn == 2'd1) ? {3'd0, sa[10:0]} : {3'd1, da[10:0]};
    assign ram1_i.a_din  = (tn == 2'd1) ? sq : dq;
    assign ram1_i.a_we   = (tc == 2'd1) & ((tn == 2'd1) ? s_cs & ~z80s_o.wr_n : (tn == 2'd2) & d_cs & ~z80d_o.wr_n);
    assign ram1_i.b_addr = 14'd0;

    wire m_cs = (ma[15:13] == 3'b101) & ~(ma[12] & ma[11]);                   // A000-B7FF
    assign ram0_i.a_addr = {1'b0, ma[12:0]};  assign ram0_i.a_we = m_mem & m_cs & ~z80m_o.wr_n;  assign ram0_i.a_din = mq;

    //--------------------------------------------------------- ports ---------
    reg  [7:0] snd_lat, m2d, d2m, bg, lamps, ld_in, ld_cmd;
    reg        hide, seen;
    reg        m_nmi_n, s_nmi_n, d_nmi_n, m_int_n, d_int_n;
    reg  [1:0] coin_q;
    reg  [7:0] m_di, s_di, d_di;
    always @(posedge clk_sys) begin
        if (m_io) case (ma[2:0])
            3'd0: m_di <= {2'b00, in0};
            3'd2: m_di <= dsw[7:0];
            3'd3: m_di <= {cab[2], cab[3], ~cab[0], ~cab[1], cab[4], dsw[10:8]};
            3'd5: m_di <= d2m;
            default: m_di <= 8'hFF;
        endcase
        else m_di <= m_cs ? ram0_o.a_q : m_rom;
        s_di <= s_io ? (sa[1:0] == 2'd0 ? snd_lat : 8'hFF) : (sa[15:13] == 3'b010) ? s_ram : s_rom;
        d_di <= d_io ? (da[1:0] == 2'd0 ? ld_in : da[1:0] == 2'd1 ? m2d : 8'hFF) :
                da[15] ? 8'h00 : (zangus & |da[14:13]) ? tbl_data : d_ramsel ? d_ram : d_rom;
    end

    wire sstb = ldp_0_o.status_strobe, cstb = ldp_0_o.command_strobe;     // idle high
    reg  sstb_q, cstb_q;
    localparam [31:0] LINE_CLKS = CLK_HZ / 32'd15734;
    reg  [12:0] lt;
    reg   [7:0] v;                                // lines since the disc's vertical sync
    reg         vint_q;
    always @(posedge clk_sys) begin
        sstb_q <= sstb; cstb_q <= cstb; coin_q <= cab[1:0];
        if (!reset) begin
            snd_lat <= 8'd0; m2d <= 8'hFF; d2m <= 8'd0; bg <= 8'd0; lamps <= 8'd0; ld_in <= 8'hFC; ld_cmd <= 8'hFF;
            hide <= 1'b1; seen <= 1'b0; coin_q <= 2'b11; sstb_q <= 1'b1; cstb_q <= 1'b1;
            m_nmi_n <= 1'b1; s_nmi_n <= 1'b1; d_nmi_n <= 1'b1; m_int_n <= 1'b1; d_int_n <= 1'b1;
            lt <= 13'd0; v <= 8'd0; vint_q <= 1'b0;
        end else begin
            if (!sstb) ld_in <= ldp_0_o.status;
            // main: interrupt at the bottom of the picture, NMI from the coin slots
            if (sstb_q & ~sstb) begin lt <= 13'd0; v <= 8'd0; end
            else if (!frozen) begin
                if (lt == LINE_CLKS[12:0] - 13'd1) begin lt <= 13'd0; if (!(&v)) v <= v + 8'd1; end
                else lt <= lt + 13'd1;
            end
            vint_q <= &v;
            if (&v & ~vint_q) m_int_n <= 1'b0; else if (m_iack) m_int_n <= 1'b1;
            if (|(cab[1:0] & ~coin_q)) m_nmi_n <= 1'b0;
            if (m_out) case (ma[2:0])
                3'd0: begin snd_lat <= mq; s_nmi_n <= 1'b0; end
                3'd2: lamps <= mq;
                3'd3: m_nmi_n <= 1'b1;
                3'd4: bg <= mq;
                3'd5: begin m2d <= mq; d_nmi_n <= 1'b0; end
                default: ;
            endcase
            // sound: IN 1 re-arms its NMI
            if (s_in && sa[1:0] == 2'd1) s_nmi_n <= 1'b1;
            // disc: interrupt with the player's status strobe
            if (sstb_q & ~sstb) d_int_n <= 1'b0; else if (d_iack) d_int_n <= 1'b1;
            if (d_in && da[1:0] == 2'd2) d_nmi_n <= 1'b1;
            if (d_out) case (da[1:0])
                2'd0: ld_cmd <= dq;
                2'd1: d2m <= dq;
                2'd3: begin hide <= |dq; if (dq == 8'd0) seen <= 1'b1; end
                default: ;
            endcase
        end
    end
    assign dbg_led = seen;

    assign z80m_i.ce = ce;  assign z80m_i.wait_n = 1'b1;  assign z80m_i.int_n = m_int_n;  assign z80m_i.nmi_n = m_nmi_n;  assign z80m_i.di = m_di;
    assign z80s_i.ce = ce;  assign z80s_i.int_n = 1'b1;     assign z80s_i.nmi_n = s_nmi_n;  assign z80s_i.di = s_di;
    assign z80d_i.ce = ce;  assign z80d_i.int_n = d_int_n;  assign z80d_i.nmi_n = d_nmi_n;  assign z80d_i.di = d_di;

    //--------------------------------------------------------- LD-V1000 ------
    assign ldp_0_i.player_sel = 4'd0;             // PLAYER_LDV1000
    assign ldp_0_i.pr8210_555 = 1'b0;
    assign ldp_0_i.cmd_stb = cstb_q & ~cstb;      // the latch as it stands at the command strobe
    assign ldp_0_i.cmd_byte = ld_cmd;
    assign ldp_0_i.blip = 1'b0;       assign ldp_0_i.tx_pop = 1'b0;
    assign ldp_0_i.pause = pause;     assign ldp_0_i.disc_hold = disc_hold;
    assign ldp_0_i.post_seek_frames = post_seek_frames;  assign ldp_0_i.disc_2997 = disc_2997;
    assign ldp_0_i.park_frame = disc_leader;  assign ldp_0_i.status_rd = sstb_q & ~sstb;
    assign ldp_0_i.cmd_oe = ~cstb;
    assign ld_search_cmd_o = ldp_0_o.search_cmd;  assign ld_play_end_o = ldp_0_o.play_end;
    assign ld_frame_o = ldp_0_o.curr_frame;       assign ld_playing_o = ldp_0_o.playing;

    //--------------------------------------------------------- sound ---------
    // jt89 takes a byte when chip select and write go low, at any clock.
    reg  [7:0] sn_d;
    reg  [1:0] sn_w;
    always @(posedge clk_sys)
        if (!reset) begin sn_w <= 2'b00; sn_d <= 8'd0; end
        else begin
            if (s_out && (sa[1] ^ sa[0])) begin
                sn_w <= sa[1:0];
                sn_d <= {sq[0], sq[1], sq[2], sq[3], sq[4], sq[5], sq[6], sq[7]};
            end else if (!(s_io & ~z80s_o.wr_n)) sn_w <= 2'b00;
        end
    assign sn0_i.rst = ~reset;  assign sn0_i.ce = ce_sn;  assign sn0_i.din = sn_d;  assign sn0_i.wr_n = ~sn_w[0];  assign sn0_i.cs_n = ~sn_w[0];
    assign sn1_i.rst = ~reset;  assign sn1_i.ce = ce_sn;  assign sn1_i.din = sn_d;  assign sn1_i.wr_n = ~sn_w[1];  assign sn1_i.cs_n = ~sn_w[1];
    wire signed [15:0] sn0 = {sn0_o.sound, 5'd0}, sn1 = {sn1_o.sound, 5'd0};
    reg  signed [16:0] mix;
    always @(posedge clk_sys) mix <= sn0 + sn1;
    assign sound_l = mix[16:1];
    assign sound_r = mix[16:1];

    //--------------------------------------------------------- renderer ------
    // Draws the next line into one half of the double line buffer: tiles, then the sprites from 0 up (the last one wins).
    localparam [7:0] V_OFS = 8'd8;
    wire [17:0] hp;                               // picture column, 10 fraction bits
    wire        on_tiles;
    // The video board is Esh's Aurunmilla's: 6.144 MHz pixels, see EshsAurunmilla.sv.
    assign hp = {ovl_hraw[8:0], 9'd0} + {2'b00, ovl_hraw[8:0], 7'd0} + {5'd0, ovl_hraw[8:0], 4'd0} - 18'd33280;
    assign on_tiles = ovl_hraw >= 16'd51 && ovl_hraw < 16'd451;

    localparam [3:0] R_PAL0=0, R_PAL1=1, R_PAL2=2, R_PAL3=3, R_IDLE=4, R_CODE=5, R_ATTR=6, R_G0=7, R_G1=8, R_G2=9, R_PIX=10,
                     R_SAT=11, R_SY=12, R_SC=13, R_SX=14, R_NEXT=15;
    reg  [3:0] rs;
    reg  [1:0] rw_t;                              // RAM / ROM wait
    reg [15:0] line_q;
    reg  [7:0] y, code, g0, g1, g2, s_x, s_at;
    reg  [3:0] s_row;
    reg        half, spr, wide;
    reg  [6:0] n;                                 // tile column or sprite
    reg  [2:0] pn;
    reg  [4:0] cl;
    reg [12:0] vr_a;
    reg  [8:0] wx;
    reg  [7:0] pi, pr, pg;                        // colour copy
    reg        pal_we, lb_we;
    reg        lb_go;                             // plane 0 has been taken
    reg  [8:0] lb_wa;
    reg  [7:0] lb_wd;
    assign ram0_i.b_addr = {1'b0, vr_a};
    assign ram2_i.a_addr = {5'd0, lb_wa};  assign ram2_i.a_we = lb_we;   assign ram2_i.a_din = lb_wd;
    assign ram2_i.b_addr = {5'd0, ovl_vpos[0], hp[17:10]};
    assign ram3_i.a_addr = {6'd0, pi};     assign ram3_i.a_we = pal_we;  assign ram3_i.a_din = {pg[3:0], pr[3:0]};
    assign ram4_i.a_addr = {6'd0, pi};     assign ram4_i.a_we = pal_we;  assign ram4_i.a_din = {4'd0, gfx_data[3:0]};
    assign ram3_i.b_addr = {6'd0, ram2_o.b_q};
    assign ram4_i.b_addr = {6'd0, ram2_o.b_q};

    wire [7:0] vq    = ram0_o.b_q;
    wire [7:0] s_dy  = y - (8'd240 - vq);         // line inside the sprite
    wire       fx    = spr & s_at[6];
    wire [2:0] bitn  = fx ? pn : 3'd7 - pn;       // bit 7 is the leftmost pixel
    wire [2:0] pix   = {g0[bitn], g1[bitn], g2[bitn]};
    wire [12:0] gcell = spr ? {code, s_row[3], wide ^ s_at[6], s_row[2:0]} & 13'h1FFF : {2'b00, code, y[2:0]};
    always @(posedge clk_sys) begin
        lb_we <= 1'b0; pal_we <= 1'b0;
        if (!reset) begin rs <= R_PAL0; rw_t <= 2'd0; line_q <= 16'hFFFF; pi <= 8'd0; run <= 1'b0; end
        else if (rw_t != 2'd0) rw_t <= rw_t - 2'd1;
        else case (rs)
            // colour PROMs into the two colour RAMs
            R_PAL0: begin gfx_addr <= {8'h60, pi}; rw_t <= 2'd2; rs <= R_PAL1; end
            R_PAL1: begin pr <= gfx_data; gfx_addr <= {8'h61, pi}; rw_t <= 2'd2; rs <= R_PAL2; end
            R_PAL2: begin pg <= gfx_data; gfx_addr <= {8'h62, pi}; rw_t <= 2'd2; pal_we <= 1'b0; rs <= R_PAL3; end
            R_PAL3: begin
                pal_we <= ~pal_we;                // written on the first pass, next colour on the second
                if (pal_we) begin pal_we <= 1'b0; pi <= pi + 8'd1; rs <= (&pi) ? R_IDLE : R_PAL0; if (&pi) run <= 1'b1; end
            end

            R_IDLE: if (ovl_vnext != line_q) begin
                line_q <= ovl_vnext; y <= ovl_vnext[7:0] + V_OFS; half <= ovl_vnext[0];
                spr <= 1'b0; wide <= 1'b0; n <= 7'd0; rs <= R_CODE;
            end
            R_CODE: begin vr_a <= {3'b010, y[7:3], n[4:0]}; rw_t <= 2'd2; rs <= R_ATTR; end
            R_ATTR: begin code <= vq; vr_a[10] <= 1'b1; wx <= {1'b0, n[4:0], 3'd0}; rw_t <= 2'd2; rs <= R_G0; end

            // sprite: colour and flips, y, number, x
            R_SAT:  begin vr_a <= {4'b1000, n, 2'd2}; rw_t <= 2'd2; rs <= R_SY; wide <= 1'b0; end
            R_SY:   begin s_at <= vq; vr_a[1:0] <= 2'd0; rw_t <= 2'd2; rs <= (vq == 8'hFF) ? R_NEXT : R_SC; end
            R_SC:   begin s_row <= s_dy[3:0] ^ {4{s_at[7]}}; vr_a[1:0] <= 2'd1; rw_t <= 2'd2; rs <= (s_dy[7:4] != 4'd0) ? R_NEXT : R_SX; end
            R_SX:   begin code <= vq; vr_a[1:0] <= 2'd3; rw_t <= 2'd2; rs <= R_G0; end

            R_G0:   begin
                if (!spr) cl <= {1'b0, vq[3:0]}; else cl <= s_at[4:0];
                if (spr) begin if (!wide) s_x <= vq; wx <= {1'b0, wide ? s_x : vq} + {5'd0, wide, 3'd0}; end
                gfx_addr <= {3'b000, gcell}; rw_t <= 2'd2; rs <= R_G1;
            end
            R_G1:   begin g0 <= gfx_data; gfx_addr <= {3'b001, gcell}; rw_t <= 2'd2; rs <= R_G2; end
            R_G2:   begin g1 <= gfx_data; gfx_addr <= {3'b010, gcell}; rw_t <= 2'd2; rs <= R_PIX; pn <= 3'd0; end
            R_PIX:  begin
                if (pn == 3'd0 && !lb_go) begin g2 <= gfx_data; end
                else begin
                    lb_we <= !wx[8] && (!spr || pix != 3'd0); lb_wa <= {half, wx[7:0]}; lb_wd <= {cl, pix};
                    wx <= wx + 9'd1; pn <= pn + 3'd1;
                    if (pn == 3'd7) begin
                        if (spr && !wide) begin wide <= 1'b1; rs <= R_G0; end else rs <= R_NEXT;
                    end
                end
            end
            R_NEXT: begin
                n <= n + 7'd1; rs <= spr ? R_SAT : R_CODE;
                if (!spr && n == 7'd31) begin spr <= 1'b1; n <= 7'd0; rs <= R_SAT; end
                if (spr && n == 7'd127) rs <= R_IDLE;
            end
            default: rs <= R_IDLE;
        endcase
    end
    always @(posedge clk_sys) lb_go <= (rs == R_PIX) && (rw_t == 2'd0) && !(pn == 3'd7);

    // Resistors as in Hypseus: 8F, 43, 1F, 0E. Background: one byte, 2 bits blue, 3 green, 3 red.
    function [7:0] dac(input [3:0] c); dac = (c[3] ? 8'h8F : 8'h00) + (c[2] ? 8'h43 : 8'h00) + (c[1] ? 8'h1F : 8'h00) + (c[0] ? 8'h0E : 8'h00); endfunction
    function [7:0] w3(input [2:0] c); w3 = (c[0] ? 8'h21 : 8'h00) + (c[1] ? 8'h47 : 8'h00) + (c[2] ? 8'h97 : 8'h00); endfunction
    reg [1:0] tq;  reg lit;
    always @(posedge clk_sys) begin
        tq  <= {tq[0], on_tiles};
        lit <= tq[0] && (ram2_o.b_q[2:0] != 3'd0);         // with the colour RAMs' output
        ovl_rgb    <= lit ? {dac(ram3_o.b_q[3:0]), dac(ram3_o.b_q[7:4]), dac(ram4_o.b_q[3:0])}
                          : {w3(bg[2:0]), w3(bg[5:3]), w3({bg[7:6], 1'b0})};
        ovl_opaque <= (ovl_vpos < 16'd240) && (ovl_hraw < 16'd512) && (hide || lit);
    end
endmodule

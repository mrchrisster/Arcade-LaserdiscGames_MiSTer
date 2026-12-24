//============================================================================
// GP World (Sega, 1984) — Z80 + LD-V1000.
//
// Memory:  0x0000-0xBFFF ROM (48K)      0xC000-0xC7FF sprite RAM (64 x 8)
//          0xC800-0xCFFF colour RAM     0xD000-0xD7FF tile RAM (64x32 codes)
//          0xD800 LD-V1000 latch        0xDA00-0xDA03 8255 (sound board)
//          0xDA20 pedal ADC             0xE000-0xFFFF work RAM
// Ports:   OUT 01 b6 NMI enable, b2 start lamp
//          IN  80 shifter  81 coins/start/test  82 DSW1  83 DSW2
// LDP:     at each command strobe the output latch goes to the player and the
//          status comes back into the input latch, then NMI (MAME gpworld.cpp).
// IRQ:     once per field, after the NMI; cleared by the interrupt acknowledge.
// Video:   tiles 2bpp 8x8, visible columns 19-63 = 360 px, drawn over 4bpp
//          sprites (gpw_sprites.sv, graphics in DDR via gpw_spr_mem.sv).
// Sound:   the board is discrete analog (undocumented); gpw_sound.sv plays Hypseus-style
//          samples on the same writes, if gpwsound.bin is in the .tar.
//============================================================================

module GPWorld
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000,
    // Both emulators guess 5 MHz from Astron Belt; no schematic yet.
    parameter [31:0] CPU_HZ = 32'd5_000_000
)
(
    input                reset,        // active LOW
    input                clk_sys,

    input          [7:0] p1,           // {test,gear,brake,gas, right,left,down,up} active HIGH
    input          [3:0] cab,          // {coin2, coin1, start2, start1} active HIGH
    input                service,
    input         [15:0] dsw,          // dsw[7:0] = DSW1, dsw[15:8] = DSW2
    input         [15:0] ana_l,        // left stick  {Y, X}, -127..127: X steers
    input         [15:0] ana_r,        // right stick {Y, X}: Y up = gas, down = brake
    input          [1:0] steer_sens,   // OSD Steering: 0 Normal, 1 Soft, 2 Softer

    output signed [15:0] sound_l,
    output signed [15:0] sound_r,

    // ---- shared program ROM ----
    output        [15:0] rom_addr,
    input          [7:0] rom_data,

    // ---- shared graphics ROM (tile generator, 4K) ----
    output        [12:0] chr_rom_a,
    input          [7:0] chr_rom_q,

    // ---- sprite graphics (DDR, see gpw_spr_mem.sv) ----
    // The engine itself is shared with Astron Belt: Arcade-LaserdiscGames.sv
    input         [10:0] spr_eng_A,
    output         [8:0] spr_x,
    output signed  [8:0] spr_vofs,
    input          [7:0] spx,           // {colour, pen}; pen 0 = none

    // ---- sound samples (DDR, same port) ----
    output               snd_rd_req,
    output        [17:1] snd_rd_addr,
    input                snd_rd_valid,
    input         [15:0] snd_rd_data,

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
    // hraw is the 512-wide raster column: 360 source columns do not fit the
    // shared 320 space without dropping every ninth one.
    input         [15:0] ovl_hraw,
    input         [15:0] ovl_vpos,
    input                ovl_ce_pix,
    output reg    [23:0] ovl_rgb,
    output reg           ovl_opaque,

    // Sticky: solid once the CPU writes port 0x01.
    output               dbg_led,

    // ---- high-score file (config/nvram), see rtl/score_keeper.sv ----
    input                nv_download, nv_wr,
    input          [9:0] nv_addr,
    input          [7:0] nv_din,
    output         [7:0] nv_q,
    output               nv_request,

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::z80w_i_t z80w_0_i,
    input  chip_pool_pkg::z80w_o_t z80w_0_o,
    output chip_pool_pkg::ldp_i_t  ldp_0_i,
    input  chip_pool_pkg::ldp_o_t  ldp_0_o,
    output chip_pool_pkg::ram_i_t  ram0_i,      // work RAM
    input  chip_pool_pkg::ram_o_t  ram0_o,
    output chip_pool_pkg::ram_i_t  ram1_i,      // tile RAM
    input  chip_pool_pkg::ram_o_t  ram1_o,
    output chip_pool_pkg::ram_i_t  ram2_i,      // sprite RAM
    input  chip_pool_pkg::ram_o_t  ram2_o,
    output chip_pool_pkg::ram_i_t  ram3_i,      // colour RAM, low byte lane
    input  chip_pool_pkg::ram_o_t  ram3_o,
    output chip_pool_pkg::ram_i_t  ram4_i,      // colour RAM, high byte lane
    input  chip_pool_pkg::ram_o_t  ram4_o
);

    wire sk_hold;                                 // score_keeper is copying
    //--------------------------------------------------------- clocking ------
    localparam [5:0] CDIV = CLK_HZ / CPU_HZ;
    reg [5:0] cdiv;
    reg       cpu_ce;
    always @(posedge clk_sys) begin
        if (!reset) begin cdiv <= 6'd0; cpu_ce <= 1'b0; end
        else if (pause | sk_hold | (disc_hold & ldp_0_o.ldv_fw)) cpu_ce <= 1'b0;   // freeze with the firmware player
        else begin
            cpu_ce <= (cdiv == CDIV - 6'd1);
            cdiv   <= (cdiv == CDIV - 6'd1) ? 6'd0 : cdiv + 6'd1;
        end
    end

    //--------------------------------------------------------- CPU -----------
    wire [15:0] cpu_A;
    wire  [7:0] cpu_Dout;
    reg   [7:0] cpu_Din;
    wire        n_rd, n_wr, n_mreq, n_iorq, n_m1;
    reg         n_irq, n_nmi;

    // The shared T80 (z80w_0).
    assign z80w_0_i.ce = cpu_ce;  assign z80w_0_i.wait_n = 1'b1;
    assign z80w_0_i.int_n = n_irq;  assign z80w_0_i.nmi_n = n_nmi;  assign z80w_0_i.di = cpu_Din;
    assign cpu_A = z80w_0_o.a;  assign cpu_Dout = z80w_0_o.dout;
    assign n_m1 = z80w_0_o.m1_n;  assign n_mreq = z80w_0_o.mreq_n;  assign n_iorq = z80w_0_o.iorq_n;
    assign n_rd = z80w_0_o.rd_n;  assign n_wr = z80w_0_o.wr_n;

    wire mem_access = ~n_mreq;
    wire io_access  = ~n_iorq & n_m1;
    wire int_ack    = ~n_iorq & ~n_m1;
    wire [7:0] io_A = cpu_A[7:0];

    //--------------------------------------------------------- memory --------
    wire cs_rom  = mem_access & (cpu_A <  16'hC000);
    wire cs_spr  = mem_access & (cpu_A[15:11] == 5'b11000);      // C000-C7FF
    wire cs_pal  = mem_access & (cpu_A[15:11] == 5'b11001);      // C800-CFFF
    wire cs_vram = mem_access & (cpu_A[15:11] == 5'b11010);      // D000-D7FF
    wire cs_ldp  = mem_access & (cpu_A == 16'hD800);
    wire cs_ppi  = mem_access & (cpu_A[15:2] == 14'h3680);       // DA00-DA03
    wire cs_adc  = mem_access & (cpu_A == 16'hDA20);
    wire cs_ram  = mem_access & (cpu_A[15:13] == 3'b111);        // E000-FFFF

    wire [7:0] spr_cpu_D, pal_lo_cpu_D, pal_hi_cpu_D, vram_cpu_D, ram_D;

    assign rom_addr = cpu_A;

    // Work RAM: the shared ram0 block.
    wire        sk_own, sk_we;
    wire [13:0] sk_addr, sk_raddr;
    wire  [7:0] sk_din;
    // Ranking list: F800-FA51, 99 places of score (3) and initials (3). 009C follows the calls that write the defaults.
    wire sk_trap  = cs_rom & ~n_m1 & ~n_rd & (cpu_A == 16'h009C);
    wire sk_touch = cs_ram & ~n_wr & (cpu_A >= 16'hF800) & (cpu_A < 16'hFA52);
    assign ram0_i.a_addr = sk_own ? sk_addr : {1'b0, cpu_A[12:0]};  assign ram0_i.a_we = sk_own ? sk_we : cs_ram & ~n_wr;
    assign ram0_i.a_din  = sk_own ? sk_din : cpu_Dout;              assign ram0_i.b_addr = sk_raddr;
    assign nv_q = ram0_o.b_q;
    score_keeper #(.N(10'd594), .ID(8'h0A), .WORK(14'h1800), .QUIET(CLK_HZ[27:0])) u_scores (
        .clk(clk_sys), .run(reset), .alt(1'b0), .en(1'b1), .trap(sk_trap), .touch(sk_touch), .hold(sk_hold),
        .own(sk_own), .addr(sk_addr), .we(sk_we), .din(sk_din), .q(ram0_o.a_q),
        .nv_download(nv_download), .nv_wr(nv_wr), .nv_addr(nv_addr), .nv_din(nv_din), .nv_raddr(sk_raddr), .request(nv_request)
    );
    assign ram_D = ram0_o.a_q;

    // Sprite RAM: the shared ram2 block.
    assign ram2_i.a_addr = {3'd0, cpu_A[10:0]};  assign ram2_i.a_we = cs_spr & ~n_wr;
    assign ram2_i.a_din = cpu_Dout;  assign ram2_i.b_addr = {3'd0, spr_eng_A};
    assign spr_cpu_D = ram2_o.a_q;

    // Colour RAM split by byte lane so the renderer reads a whole 12-bit entry at once.
    wire [9:0] pal_rd_A;
    wire [7:0] pal_lo_D, pal_hi_D;
    // Colour RAM lanes: the shared ram3 / ram4 blocks.
    assign ram3_i.a_addr = {4'd0, cpu_A[10:1]};  assign ram3_i.a_we = cs_pal & ~n_wr & ~cpu_A[0];
    assign ram3_i.a_din = cpu_Dout;  assign ram3_i.b_addr = {4'd0, pal_rd_A};
    assign pal_lo_cpu_D = ram3_o.a_q;  assign pal_lo_D = ram3_o.b_q;
    assign ram4_i.a_addr = {4'd0, cpu_A[10:1]};  assign ram4_i.a_we = cs_pal & ~n_wr &  cpu_A[0];
    assign ram4_i.a_din = cpu_Dout;  assign ram4_i.b_addr = {4'd0, pal_rd_A};
    assign pal_hi_cpu_D = ram4_o.a_q;  assign pal_hi_D = ram4_o.b_q;

    // Second copy for sprite colour lookups ($CA00-$CBFF), so tiles and sprites resolve together.
    wire [9:0] spal_rd_A;
    wire [7:0] spal_lo_D, spal_hi_D;
    dpram_dc #(.widthad_a(10)) u_spal_lo (
        .clock_a(clk_sys), .address_a(cpu_A[10:1]), .q_a(),
        .wren_a(cs_pal & ~n_wr & ~cpu_A[0]), .data_a(cpu_Dout),
        .clock_b(clk_sys), .address_b(spal_rd_A), .data_b(8'd0), .wren_b(1'b0), .q_b(spal_lo_D)
    );
    dpram_dc #(.widthad_a(10)) u_spal_hi (
        .clock_a(clk_sys), .address_a(cpu_A[10:1]), .q_a(),
        .wren_a(cs_pal & ~n_wr &  cpu_A[0]), .data_a(cpu_Dout),
        .clock_b(clk_sys), .address_b(spal_rd_A), .data_b(8'd0), .wren_b(1'b0), .q_b(spal_hi_D)
    );

    wire [10:0] vram_rd_A;
    wire  [7:0] vram_rd_D;
    // Tile RAM: the shared ram1 block.
    assign ram1_i.a_addr = {3'd0, cpu_A[10:0]};  assign ram1_i.a_we = cs_vram & ~n_wr;
    assign ram1_i.a_din = cpu_Dout;  assign ram1_i.b_addr = {3'd0, vram_rd_A};
    assign vram_cpu_D = ram1_o.a_q;  assign vram_rd_D = ram1_o.b_q;

    // Tile generator lives in the top-level shared graphics pool.
    wire [12:0] char_A;
    wire  [7:0] char_D;
    assign chr_rom_a = char_A;
    assign char_D    = chr_rom_q;

    //--------------------------------------------------------- I/O -----------
    wire cs_io01_w = io_access & ~n_wr & (io_A == 8'h01);

    reg [7:0] io01;
    reg       io_w_seen;
    always @(posedge clk_sys) begin
        if (!reset) begin io01 <= 8'd0; io_w_seen <= 1'b0; end
        else if (cpu_ce && cs_io01_w) begin
            io01      <= cpu_Dout;
            io_w_seen <= 1'b1;
        end
    end
    assign dbg_led = io_w_seen;
    wire nmi_en = io01[6];

    // Shifter is a two-position lever; the gear button toggles it. 1 = LOW gear.
    reg gear_low, gear_q;
    always @(posedge clk_sys) begin
        if (!reset) begin gear_low <= 1'b1; gear_q <= 1'b0; end
        else begin
            gear_q <= p1[6];
            if (p1[6] & ~gear_q) gear_low <= ~gear_low;
        end
    end

    // IN0 b4 SHIFT; IN1 b0 COIN1, b1 COIN2, b2 TEST, b3 SERVICE, b4 START (MAME).
    wire [7:0] in0 = {3'b111, gear_low, 4'b1111};
    wire [7:0] in1 = ~{3'b000, cab[0], service, p1[7], cab[3], cab[2]};

    // Wheel, active LOW: two 4-bit counts of wheel travel since the last read, right in
    // [3:0], left in [7:4]. The ROM (0870) adds 2*(right - left) to the steering, clamped
    // to +/-10 in the race (3BE6), so amounts above 5 steer no harder.
    // The D-pad gives 4 each way, as before; the left stick X gives 0..5 past a dead zone.
    function [7:0] mag(input [7:0] v);           // |v| of a -128..127 axis
        mag = v[7] ? ((v == 8'h80) ? 8'd127 : (~v + 8'd1)) : v;
    endfunction
    wire [7:0] ax_m = mag(ana_l[7:0]);
    // OSD Steering picks the thresholds (|X| out of 127) where the amount steps up:
    //   Normal  12 35 58 81 104   even steps (core 17a)
    //   Soft    20 48 72 94 114   wider dead zone, small amounts last longer
    //   Softer  28 58 84 106 122  widest dead zone, 5 only at full stick
    reg  [7:0] th1, th2, th3, th4, th5;
    always @* case (steer_sens)
        2'd1:    {th1, th2, th3, th4, th5} = {8'd20, 8'd48, 8'd72, 8'd94,  8'd114};
        2'd2:    {th1, th2, th3, th4, th5} = {8'd28, 8'd58, 8'd84, 8'd106, 8'd122};
        default: {th1, th2, th3, th4, th5} = {8'd12, 8'd35, 8'd58, 8'd81,  8'd104};
    endcase
    wire [2:0] ax_amt = (ax_m < th1) ? 3'd0 : (ax_m < th2) ? 3'd1 : (ax_m < th3) ? 3'd2 :
                        (ax_m < th4) ? 3'd3 : (ax_m < th5) ? 3'd4 : 3'd5;
    wire [2:0] ar   = ana_l[7] ? 3'd0 : ax_amt;
    wire [2:0] al   = ana_l[7] ? ax_amt : 3'd0;
    wire [2:0] st_r = (p1[3] && ar < 3'd4) ? 3'd4 : ar;
    wire [2:0] st_l = (p1[2] && al < 3'd4) ? 3'd4 : al;
    wire [7:0] wheel = ~{1'b0, st_l, 1'b0, st_r};

    // 8255 (control $98): A in = wheel, B out = sound, C low out (b0 pedal select).
    reg [7:0] ppi_b, ppi_c;
    always @(posedge clk_sys) begin
        if (!reset) begin ppi_b <= 8'hFF; ppi_c <= 8'h00; end
        else if (cpu_ce && cs_ppi && ~n_wr) begin
            case (cpu_A[1:0])
                2'd1: ppi_b <= cpu_Dout;
                2'd2: ppi_c <= cpu_Dout;
                default: ;
            endcase
        end
    end
    reg [7:0] ppi_D;
    always @(*) begin
        case (cpu_A[1:0])
            2'd0:    ppi_D = wheel;
            2'd1:    ppi_D = ppi_b;
            2'd2:    ppi_D = ppi_c;
            default: ppi_D = 8'hFF;
        endcase
    end

    // Pedals: b0 of port C selects gas (1) or brake (0); 8-bit ADC at 0xDA20.
    // The race (3817) takes gas = ADC - 0x10 up to 0x7F, brake = 4 steps of ADC[7:5].
    // Buttons give full travel; the right stick Y gives 0x10 + 1.125 * (travel past 12).
    wire [7:0] ay_m = mag(ana_r[15:8]);
    wire [7:0] ay_d = (ay_m < 8'd12) ? 8'd0 : ay_m - 8'd12;
    wire [7:0] ay_adc = (ay_d == 8'd0) ? 8'd0 : 8'h10 + ay_d + (ay_d >> 3);
    wire [7:0] gas_adc   = p1[4] ? 8'hFF :  ana_r[15] ? ay_adc : 8'h00;    // stick up
    wire [7:0] brake_adc = p1[5] ? 8'hFF : ~ana_r[15] ? ay_adc : 8'h00;    // stick down
    wire [7:0] pedal = ppi_c[0] ? gas_adc : brake_adc;

    //--------------------------------------------------------- LD player -----
    wire [7:0] ld_status;
    wire       ld_cmd_strobe;
    reg  [7:0] ld_out_latch, ld_in_latch;

    always @(posedge clk_sys) begin
        if (!reset) ld_out_latch <= 8'hFF;
        else if (cpu_ce && cs_ldp && ~n_wr) ld_out_latch <= cpu_Dout;
    end

    // Exchange on the falling edge of the command strobe: send the latch, wait for the
    // front-end (a C2 reply needs ~20 clocks of BCD conversion), capture the status,
    // pop it, then NMI. The IRQ follows at the strobe's rising edge, after the NMI.
    reg       ld_cmd_stb, ld_status_rd, strobe_q;
    reg [5:0] xch_cnt;
    always @(posedge clk_sys) begin
        ld_cmd_stb   <= 1'b0;
        ld_status_rd <= 1'b0;
        if (!reset) begin
            n_nmi <= 1'b1; n_irq <= 1'b1; strobe_q <= 1'b1;
            xch_cnt <= 6'd0; ld_in_latch <= 8'hFF;
        end else begin
            strobe_q <= ld_cmd_strobe;
            if (strobe_q & ~ld_cmd_strobe & nmi_en) begin
                ld_cmd_stb <= 1'b1;
                xch_cnt    <= 6'd40;
            end else if (xch_cnt != 6'd0) begin
                xch_cnt <= xch_cnt - 6'd1;
                if (xch_cnt == 6'd1) begin
                    ld_in_latch  <= ld_status;
                    ld_status_rd <= 1'b1;
                    n_nmi        <= 1'b0;
                end
            end
            if (~strobe_q & ld_cmd_strobe) begin
                n_nmi <= 1'b1;
                n_irq <= 1'b0;
            end else if (int_ack) n_irq <= 1'b1;
        end
    end

    // The shared laserdisc player (ldp_0), as an LD-V1000.
    assign ldp_0_i.player_sel = 4'd0;   // PLAYER_LDV1000
    assign ldp_0_i.pr8210_555 = 1'b0;
    assign ldp_0_i.cmd_stb = ld_cmd_stb;  assign ldp_0_i.cmd_byte = ld_out_latch;
    assign ldp_0_i.blip = 1'b0;  assign ldp_0_i.tx_pop = 1'b0;
    assign ldp_0_i.pause = pause;  assign ldp_0_i.disc_hold = disc_hold;
    assign ldp_0_i.post_seek_frames = post_seek_frames;  assign ldp_0_i.disc_2997 = disc_2997;
    assign ldp_0_i.park_frame = disc_leader;  assign ldp_0_i.status_rd = ld_status_rd;
    assign ldp_0_i.cmd_oe = 1'b1;   // Astron 834-5174: IC112 LS374 /OE = COMMAND STROBE; the ROM writes FF itself
    assign ld_status = ldp_0_o.status;  assign ld_cmd_strobe = ldp_0_o.command_strobe;
    assign ld_search_cmd_o = ldp_0_o.search_cmd;  assign ld_play_end_o = ldp_0_o.play_end;
    assign ld_frame_o = ldp_0_o.curr_frame;  assign ld_playing_o = ldp_0_o.playing;

    //--------------------------------------------------------- sound ---------
    // One pulse per CPU write (the T80 holds WR_n across several clock enables).
    reg  mw_q, iow_q;
    wire mw  = mem_access & ~n_wr;
    wire iow = io_access & ~n_wr;
    always @(posedge clk_sys) begin mw_q <= mw; iow_q <= iow; end
    wire mw_go  = mw  & ~mw_q;
    wire iow_go = iow & ~iow_q;

    wire signed [15:0] snd;
    gpw_sound #(.CLK_HZ(CLK_HZ)) u_snd (
        .clk(clk_sys), .reset_n(reset),
        .da01_wr(mw_go && cpu_A == 16'hDA01 && cpu_Dout != 8'hFF),
        .dac_wr (mw_go && (cpu_A == 16'hDAC0 || cpu_A == 16'hDAE0)),
        .ign_clr(iow_go && io_A == 8'h01 && cpu_Dout == 8'h00),
        .gear_evt(p1[6] & ~gear_q),
        .wr_data(cpu_Dout),
        .gear_low(gear_low),
        .rd_req(snd_rd_req), .rd_addr(snd_rd_addr), .rd_valid(snd_rd_valid), .rd_data(snd_rd_data),
        .sound(snd)
    );
    assign sound_l = snd;
    assign sound_r = snd;

    //--------------------------------------------------------- CPU read mux --
    always @(*) begin
        if      (cs_rom)  cpu_Din = rom_data;
        else if (cs_ram)  cpu_Din = ram_D;
        else if (cs_spr)  cpu_Din = spr_cpu_D;
        else if (cs_pal)  cpu_Din = cpu_A[0] ? pal_hi_cpu_D : pal_lo_cpu_D;
        else if (cs_vram) cpu_Din = vram_cpu_D;
        else if (cs_ldp)  cpu_Din = ld_in_latch;
        else if (cs_ppi)  cpu_Din = ppi_D;
        else if (cs_adc)  cpu_Din = pedal;
        else if (io_access & ~n_rd) begin
            case (io_A)
                8'h80:   cpu_Din = in0;
                8'h81:   cpu_Din = in1;
                8'h82:   cpu_Din = dsw[7:0];
                8'h83:   cpu_Din = dsw[15:8];
                default: cpu_Din = 8'hFF;
            endcase
        end
        else              cpu_Din = 8'hFF;
    end

    //--------------------------------------------------------- renderer ------
    // 360 source columns across the 512 raster (x45/64), two screen lines per overlay row.
    // Vertical placement measured against Hypseus 3.0.2 on the course-select screen (core 15i
    // screenshot vs Hypseus, both on the 480-line disc picture; scales already matched):
    //   tiles   ("PUSH START" 209 vs 251, "CREDITS" 385 vs 428): 42 lines (21 rows) too high,
    //           so the first visible line shows overlay row -5 (rows above 0 are empty);
    //   sprites: the player car already matched at -12 (Hypseus draws sprites 12 rows down,
    //           tiles 5, gpworld.cpp draw_sprite p = 12 / repaint p = 5). Only sprite #1, the
    //           course-select square, sat 24 lines low: Hypseus moves it 8 rows, or 1 at the top
    //           (gpw_sprites.sv applies that per sprite).
    localparam signed [8:0] V_OFS     = -9'sd5;
    localparam signed [8:0] SPR_V_OFS = -9'sd12;
    wire [21:0] sx_mul = ovl_hraw[9:0] * 12'd45;
    wire  [8:0] src_x  = sx_mul[14:6];
    wire signed [9:0] ty_tile = $signed({2'b00, ovl_vpos[7:0]}) + V_OFS;
    wire        tile_row_ok = ~ty_tile[9];        // overlay rows above 0 hold no tiles
    wire  [7:0] src_y  = ty_tile[7:0];
    // DIAG-REVERT-2026-10-16: original below -- no horizontal gate (hblank pixel leaks into x=0)
    // wire        in_win = (ovl_vpos < 16'd240);
    wire        in_win = (ovl_vpos < 16'd240) && (ovl_hraw < 16'd512);   // DIAG: active columns only

    // Fetch one cell ahead and adopt only a completed pass at the cell boundary.
    wire [8:0] px_pf = src_x + 9'd8;

    reg  [2:0]  fs;
    reg  [7:0]  pf_code, pf_p0;
    reg  [5:0]  pf_cell;
    reg  [7:0]  pf_py;
    reg  [7:0]  done_code, done_p0, done_p1;
    reg  [5:0]  done_cell;
    reg  [7:0]  done_py;
    reg         done_valid;
    reg  [7:0]  cur_code, cur_p0, cur_p1;
    reg  [5:0]  cur_cell;
    reg  [7:0]  cur_py;

    reg  [10:0] vram_A_r;
    reg  [12:0] char_A_r;
    assign vram_rd_A = vram_A_r;
    assign char_A    = char_A_r;

    always @(posedge clk_sys) begin
        if (!reset) begin
            fs <= 3'd0; done_valid <= 1'b0;
            done_cell <= 6'h3F; done_py <= 8'hFF;
            cur_cell <= 6'h3F; cur_py <= 8'hFF;
            cur_p0 <= 8'd0; cur_p1 <= 8'd0; cur_code <= 8'd0;
        end else begin
            // dpram_dc reads are registered: each capture waits one cycle after its address.
            case (fs)
                3'd0: begin
                    vram_A_r <= {src_y[7:3], px_pf[8:3] + 6'd19};
                    pf_cell  <= px_pf[8:3];
                    pf_py    <= src_y;
                    fs       <= 3'd1;
                end
                3'd1: fs <= 3'd2;
                3'd2: begin pf_code <= vram_rd_D; fs <= 3'd3; end
                // Plane 0 at +0x000, plane 1 at +0x800, 8 bytes per code.
                3'd3: begin char_A_r <= {2'b00, pf_code, pf_py[2:0]}; fs <= 3'd4; end
                3'd4: begin char_A_r <= {2'b01, pf_code, pf_py[2:0]}; fs <= 3'd5; end
                3'd5: begin pf_p0 <= char_D; fs <= 3'd6; end
                3'd6: begin
                    done_p0    <= pf_p0;
                    done_p1    <= char_D;
                    done_code  <= pf_code;
                    done_cell  <= pf_cell;
                    done_py    <= pf_py;
                    done_valid <= 1'b1;
                    fs <= 3'd0;
                end
                default: fs <= 3'd0;
            endcase

            if (done_valid && (src_x[8:3] == done_cell) && (src_y == done_py) &&
                ((src_x[8:3] != cur_cell) || (src_y != cur_py))) begin
                cur_p0   <= done_p0;
                cur_p1   <= done_p1;
                cur_code <= done_code;
                cur_cell <= src_x[8:3];
                cur_py   <= src_y;
            end
        end
    end

    // MSB is the leftmost pixel; colour = {code[7:2], pixel} into the first 256 entries.
    wire [2:0] bsel = ~src_x[2:0];
    wire [1:0] pix  = {cur_p1[bsel], cur_p0[bsel]};
    assign pal_rd_A = {2'b00, cur_code[7:2], pix};

    //--------------------------------------------------------- sprites -----
    assign spr_x = src_x;  assign spr_vofs = SPR_V_OFS;
    assign spal_rd_A = {2'b01, spx};

    // Daphne gpworld::palette_calculate: R = lo[3:0], G = lo[7:4], B = hi[3:0].
    // MAME swaps R and B; both are guesses -- flip PAL_RB_SWAP to try MAME's.
    localparam PAL_RB_SWAP = 1'b0;
    wire [3:0] c_r = PAL_RB_SWAP ? pal_hi_D[3:0] : pal_lo_D[3:0];
    wire [3:0] c_g = pal_lo_D[7:4];
    wire [3:0] c_b = PAL_RB_SWAP ? pal_lo_D[3:0] : pal_hi_D[3:0];
    // Daphne maps a black entry to the transparent pen, as well as pixel 0.
    wire       c_black = ({pal_hi_D[3:0], pal_lo_D} == 12'd0);
    wire [3:0] s_r = PAL_RB_SWAP ? spal_hi_D[3:0] : spal_lo_D[3:0];
    wire [3:0] s_g = spal_lo_D[7:4];
    wire [3:0] s_b = PAL_RB_SWAP ? spal_lo_D[3:0] : spal_hi_D[3:0];

    // Tiles over sprites (Daphne draws sprites first). Sprite pixels are opaque even when black.
    wire tile_op = tile_row_ok && (pix != 2'd0) && !c_black;
    wire spr_op  = (spx[3:0] != 4'd0);

    // Gear indicator. The cabinet's shifter is a physical lever with no picture of its own; Daphne
    // and Hypseus print HIGH/LOW (Hypseus "Lo") bottom-left so a pad player knows the gear. Two
    // 8x8 letters at overlay columns 8..23, rows 216..223, white, over everything.
    wire       gear_win = tile_row_ok && (ty_tile >= 10'sd216) && (ty_tile < 10'sd224) &&
                          (src_x >= 9'd8) && (src_x < 9'd24);
    wire [8:0] gear_x   = src_x - 9'd8;
    reg  [7:0] gear_row;
    always @* begin
        case ({gear_low, gear_x[3], ty_tile[2:0]})
            // H I
            5'b0_0_000, 5'b0_0_001, 5'b0_0_010, 5'b0_0_100, 5'b0_0_101, 5'b0_0_110: gear_row = 8'h66;
            5'b0_0_011: gear_row = 8'h7E;
            5'b0_1_000, 5'b0_1_110: gear_row = 8'h3C;
            5'b0_1_001, 5'b0_1_010, 5'b0_1_011, 5'b0_1_100, 5'b0_1_101: gear_row = 8'h18;
            // L O
            5'b1_0_110: gear_row = 8'h7E;
            5'b1_0_000, 5'b1_0_001, 5'b1_0_010, 5'b1_0_011, 5'b1_0_100, 5'b1_0_101: gear_row = 8'h60;
            5'b1_1_000, 5'b1_1_110: gear_row = 8'h3C;
            5'b1_1_001, 5'b1_1_010, 5'b1_1_011, 5'b1_1_100, 5'b1_1_101: gear_row = 8'h66;
            default: gear_row = 8'h00;
        endcase
    end
    wire gear_op = gear_win && gear_row[~gear_x[2:0]];

    always @(posedge clk_sys) begin
        if (!reset) begin ovl_rgb <= 24'd0; ovl_opaque <= 1'b0; end
        else if (ovl_ce_pix) begin
            ovl_rgb    <= gear_op ? 24'hFFFFFF :
                          tile_op ? {c_r, c_r, c_g, c_g, c_b, c_b} : {s_r, s_r, s_g, s_g, s_b, s_b};
            ovl_opaque <= in_win && (gear_op || tile_op || spr_op);
        end
    end

endmodule

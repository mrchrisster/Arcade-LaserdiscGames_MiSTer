//============================================================================
//  Dragon's Lair / Space Ace (US set) Main CPU Board
//  Based on MAME dlair.cpp (dlus_map / dlair_ldv1000) by Aaron Giles
//  Single Z80 @ (real 4 MHz) + AY-3-8910 (real 2 MHz) + Pioneer LD-V1000
//  laserdisc.  The LD is a real command/status HLE (rtl/ldp/,
//  see "LaserDisc" section below) — replaced the
//  earlier constant-ready stub. This module has NO video output of its own;
//  all game video is on the LaserDisc, decoded/composited in the top file
//  (rtl/video/) — an earlier standalone LED-band raster that lived here was
//  superseded by that pipeline and removed (, see led_band.v).
//  Memory map (dlus_map), reads mirror 0x1FC7 / writes mirror 0x1FC7,
//  device-select = A5:A3, bank-select = A15:A13:
//    0x0000-0x9FFF  R   ROM (region size 0xA000)
//    0xA000-0xA7FF  RW  Work RAM (2KB, mirror 0x1800 -> 0xA000-0xBFFF)
//    0xC000  R  AY-3-8910 data_r          (bank 110, dev 000)
//    0xC008  R  P1 input                  (bank 110, dev 001)
//    0xC010  R  SYSTEM input (+LD status) (bank 110, dev 010)
//    0xC020  R  laserdisc_r (LD status)   (bank 110, dev 100)
//    0xE000  W  AY-3-8910 data_w          (bank 111, dev 000)
//    0xE008  W  misc_w (LD strobe/enter)  (bank 111, dev 001)
//    0xE010  W  AY-3-8910 address_w       (bank 111, dev 010)
//    0xE020  W  laserdisc_w (data latch)  (bank 111, dev 100)
//    0xE038-0xE03F W led_den1 (7-seg 0-7)  (bank 111, dev 111, A2:A0 = digit)
//    0xE030-0xE037 W led_den2 (7-seg 8-15) (bank 111, dev 110, A2:A0 = digit)
//  Thayer's Quest (RDI board, is_thayers=1) shares this Z80, LaserDisc and program
//  ROM but is a different machine: the ROM/RAM split differs and every peripheral
//  is I/O-mapped rather than memory-mapped.
//    0x0000-0x7FFF R ROM (tq_u33)   0x8000-0xBFFF RW RAM 16KB   0xC000-0xDFFF R ROM (tq_u1)
//    IN  0x40 irq status   IN 0x80 COP data    IN 0xF0 LD data
//    IN  0xF1 DSWB/coins/strobes    IN 0xF2 DSWA
//    OUT 0x20 COP G2:G0    OUT 0x80 COP data   OUT 0xA0/0xC0/0xF3 interrupt acks
//    OUT 0xF4 LD data      OUT 0xF5 LD ctrl    OUT 0xF6/0xF7 scoreboard
//  Its interrupts are LATCHED and cleared only by those port acks -- an interrupt
//  acknowledge cycle does NOT clear them, unlike Dragon's Lair below.
//  Interrupt: single periodic IRQ0 @ ~30.5 Hz (hold), cleared on Z80 INTA
//  (M1 + IORQ).  AY needs a 1 T-state WAIT when addressed.
//  CLOCK (fixed; re-based): the core runs in the single
//  CLK_CORE domain from the PLL, whose rate arrives as the CLK_HZ parameter
//  (CORE_CLK_HZ in Arcade-LaserdiscGames.sv, 80 MHz today; was 40 MHz).  The Z80
//  and AY rates are REAL-HARDWARE constants and never change — only the
//  dividers do: Z80 = 4.00 MHz, AY = 2.00 MHz, both derived from CLK_HZ below.
//  Real-time signals (IRQ ~30.5 Hz, LD strobes) are counted in absolute
//  CLK_CORE cycles, scaled from CLK_HZ, so they stay wall-clock accurate.
//============================================================================

module DragonsLair_CPU
#(
    // core clock rate, threaded down from CORE_CLK_HZ in
    // Arcade-LaserdiscGames.sv.  The Z80/AY clock enables derive from it -- never re-hardcode 40e6.
    parameter [31:0] CLK_HZ = 32'd80_000_000
)
(
    input         reset,             // active LOW (fed to RESET_n)
    input         clk_sys,           // master clock (80 MHz as of ; was 40 MHz)

    // Player inputs (active HIGH; inverted to active-low bus internally)
    input   [7:0] p1,                // {skill3,skill2,skill1, btn1, right, left, down, up}
    input   [3:0] cab,               // {coin2, coin1, start2, start1}

    // Option switches, read through the AY I/O ports:
    //   dsw[7:0]  = DSW1 -> AY port A
    //   dsw[15:8] = DSW2 -> AY port B
    input  [15:0] dsw,

    // Board select: 0 = Dragon's Lair / Space Ace (dlus_map), 1 = Thayer's Quest (RDI)
    input         quick_start,     // OSD: short start-up waits (Dragon's Lair, Space Ace)
    input         tq_skip_name,    // OSD: start Thayer's without the name entry
    input         is_thayers,
    input         is_spaceace,
    // MRA LD player override (index 1, byte 2): 0 = DIP decides, 1 = LD-V1000, 2 = PR-7820
    input   [1:0] ld_player,

    // Audio (AY-3-8910)
    output signed [15:0] sound,

    // Main program ROM download (index 0) -> 0x0000-0x9FFF
    input         rom_cs_i,
    input         cop_rom_cs_i,    // MRA index 2 -> COP421 program ROM
    // ---- shared program ROM ----
    output [15:0] rom_addr,
    input   [7:0] rom_data,
    // Port B read-only tap of shared program ROM (used by Training Mode outcome classifier)
    output [15:0] tr_rom_addr,
    input   [7:0] tr_rom_data,

    input  [24:0] ioctl_addr,
    input   [7:0] ioctl_data,
    input         ioctl_wr,

    // Thayer's Quest 40-key panel matrix (10 rows x 4), active HIGH.  Unused by
    // Dragon's Lair and Space Ace, which have no keyboard.
    input  [39:0] tq_keys,

    input         pause,
    input         disc_hold,      // video path priming -> freeze disc motion

    // LED score/status digits (16 x 4-bit, flattened) for the top-level FB compositor
    output [63:0] led_digits_o,
    // Space Ace skill level, latched from the game's own scoreboard write
    output  [1:0] skill_o,       // 0 = none yet, 1 = Cadet, 2 = Captain, 3 = Space Ace
    // Training Mode live expected moves (snooped from Z80 RAM 0xA0E0..0xA15F):
    //   [0]=UP, [1]=DOWN, [2]=LEFT, [3]=RIGHT, [4]=SWORD/ENERGIZE
    output  [4:0] trainer_act_o, // move window currently open
    output  [4:0] trainer_pre_o, // move window opening within ~1.0s (<=31 ticks @ 30.5 Hz)

    // Bring-up "core alive" heartbeat LED
    output        dbg_led,
    // Thayer's diagnostic field.  dbg_ld_status is LATCHED at the IN 0xF0 read, so
    // it is the byte the ROM actually saw, not whatever the player shows right now.
    output reg [7:0] dbg_ld_status,
    output reg       dbg_d0_seen,      // sticky: status was EVER 0xD0 (ST_SEARCH_FIN)
    output    [19:0] dbg_seek_digits,  // raw SEARCH digits as received, 5 nibbles

    // LDV1000 HLE current disc frame -> streamer video/audio position
    output        search_cmd_o,   // Z80's CMD_SEARCH accepted (1-cycle)
    output        play_end_o,     // playback stopped (1-cycle)
    output [16:0] ld_frame_o,

    // LDV1000 HLE playing flag -> streamer audio ring gate
    output        ld_playing_o,
    // MRA-tunable post-seek tail drain (index 1, byte 1). 0 = instant flush.
    input   [3:0] post_seek_frames,
    input         disc_2997,      // .dlv encode rate -> LD transport

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::z80w_i_t z80w_0_i,
    input  chip_pool_pkg::z80w_o_t z80w_0_o,
    output chip_pool_pkg::ldp_i_t  ldp_0_i,
    input  chip_pool_pkg::ldp_o_t  ldp_0_o,
    output chip_pool_pkg::ay_i_t   ay_0_i,
    input  chip_pool_pkg::ay_o_t   ay_0_o,
    output chip_pool_pkg::ram_i_t  ram0_i,      // work RAM
    input  chip_pool_pkg::ram_o_t  ram0_o,
    output chip_pool_pkg::t400_i_t t400_0_i,    // Thayer's COP421
    input  chip_pool_pkg::t400_o_t t400_0_o
);

//------------------------------------------------------- Clock Enables -------------------------------------------------------//

// clk_sys -> cen_4m (Z80, 4 MHz) and cen_2m (AY, 2 MHz).  Both are REAL-HARDWARE rates and do
// not change with the core clock -- only the divider does.
localparam [5:0] CDIV_MOD  = CLK_HZ / 32'd2_000_000;   // 40 @ 80 MHz -> AY  = 2 MHz
localparam [5:0] CDIV_HALF = CLK_HZ / 32'd4_000_000;   // 20 @ 80 MHz -> Z80 = 4 MHz
reg [5:0] cdiv = 6'd0;
always_ff @(posedge clk_sys) cdiv <= (cdiv == CDIV_MOD - 6'd1) ? 6'd0 : cdiv + 6'd1;
wire cen_4m = (cdiv == 6'd0) | (cdiv == CDIV_HALF);   // 4.00 MHz  (Z80)
wire cen_2m = (cdiv == 6'd0);                          // 2.00 MHz  (AY)

//------------------------------------------------------------ CPU -------------------------------------------------------------//

wire [15:0] cpu_A;
wire  [7:0] cpu_Dout;
wire        n_m1, n_mreq, n_iorq, n_rd, n_wr, n_rfsh;

// The shared T80 (z80w_0).
// CEN is gated by disc_hold to freeze GAME TIME while the video path primes after a seek:
// the Z80 runs on a real-time ~30.5 Hz IRQ, so if the picture is held but the CPU keeps
// counting it schedules the segment end from a moment the player has not seen yet.
assign z80w_0_i.ce     = cen_4m & ~pause & ~disc_hold;
assign z80w_0_i.wait_n = cpu_wait_n;
assign z80w_0_i.int_n  = n_irq;
assign z80w_0_i.nmi_n  = 1'b1;
assign z80w_0_i.di     = cpu_Din;
assign cpu_A    = z80w_0_o.a;
assign cpu_Dout = z80w_0_o.dout;
assign n_m1     = z80w_0_o.m1_n;
assign n_mreq   = z80w_0_o.mreq_n;
assign n_iorq   = z80w_0_o.iorq_n;
assign n_rd     = z80w_0_o.rd_n;
assign n_wr     = z80w_0_o.wr_n;
assign n_rfsh   = z80w_0_o.rfsh_n;

//------------------------------------------------------ Address Decoding ------------------------------------------------------//

wire mem_access = ~n_mreq & n_rfsh;
wire io_access  = ~n_iorq & n_m1;    // M1 high excludes the interrupt-acknowledge cycle

// Bank select = A15:A13, device select = A5:A3 (A3/A4/A5 per the schematics)
wire [2:0] dev = cpu_A[5:3];

wire dl_rom = mem_access & (cpu_A[15:13] <= 3'b100);   // 0x0000-0x9FFF
wire dl_ram = mem_access & (cpu_A[15:13] == 3'b101);   // 0xA000-0xBFFF (2KB mirrored x4)
wire bankC  = mem_access & (cpu_A[15:13] == 3'b110) & ~is_thayers;   // 0xC000 read strobes
wire bankE  = mem_access & (cpu_A[15:13] == 3'b111) & ~is_thayers;   // 0xE000 write strobes

// Thayer's: ROM either side of a 16KB RAM window.
wire tq_rom = mem_access & (~cpu_A[15] | (cpu_A[15:13] == 3'b110));
wire tq_ram = mem_access & (cpu_A[15:14] == 2'b10);

wire cs_rom = is_thayers ? tq_rom : dl_rom;
wire cs_ram = is_thayers ? tq_ram : dl_ram;

// Read strobes (0xC0xx)
wire cs_ay_data_r = bankC & ~n_rd & (dev == 3'b000);   // 0xC000
wire cs_p1        = bankC & ~n_rd & (dev == 3'b001);   // 0xC008
wire cs_system    = bankC & ~n_rd & (dev == 3'b010);   // 0xC010
wire cs_ld_r      = bankC & ~n_rd & (dev == 3'b100);   // 0xC020

// Write strobes (0xE0xx)
wire cs_ay_data_w = bankE & ~n_wr & (dev == 3'b000);   // 0xE000
wire cs_misc_w    = bankE & ~n_wr & (dev == 3'b001);   // 0xE008
wire cs_ay_addr_w = bankE & ~n_wr & (dev == 3'b010);   // 0xE010
wire cs_ld_w      = bankE & ~n_wr & (dev == 3'b100);   // 0xE020
wire cs_led2_w    = bankE & ~n_wr & (dev == 3'b110);   // 0xE030-0xE037
wire cs_led1_w    = bankE & ~n_wr & (dev == 3'b111);   // 0xE038-0xE03F

// Thayer's I/O ports
wire       tq_io = io_access & is_thayers;
wire [7:0] io_A  = cpu_A[7:0];
wire cs_tq_irqst = tq_io & ~n_rd & (io_A == 8'h40);
wire cs_tq_coprd = tq_io & ~n_rd & (io_A == 8'h80);
wire cs_tq_ldrd  = tq_io & ~n_rd & (io_A == 8'hF0);
wire cs_tq_f1    = tq_io & ~n_rd & (io_A == 8'hF1);
wire cs_tq_f2    = tq_io & ~n_rd & (io_A == 8'hF2);
wire cs_tq_copg  = tq_io & ~n_wr & (io_A == 8'h20);
wire cs_tq_copwr = tq_io & ~n_wr & (io_A == 8'h80);
wire cs_tq_ackt  = tq_io & ~n_wr & (io_A == 8'hA0);   // TIMER INT ack
wire cs_tq_ackd  = tq_io & ~n_wr & (io_A == 8'hC0);   // DATA RDY INT ack
wire cs_tq_ackp  = tq_io & ~n_wr & (io_A == 8'hF3);   // periodic INT ack + re-arm
wire cs_tq_ldwr  = tq_io & ~n_wr & (io_A == 8'hF4);
wire cs_tq_ldctl = tq_io & ~n_wr & (io_A == 8'hF5);
wire cs_tq_den1  = tq_io & ~n_wr & (io_A == 8'hF6);
wire cs_tq_den2  = tq_io & ~n_wr & (io_A == 8'hF7);
// SSI-263 speech chip, ports 0x00-0x07 (MAME thayers.cpp maps all eight; the
// chip ignores the register address on reads).  The core latches write data on
// the DESELECT edge, per the datasheet, so the select must FALL at the end of
// each Z80 IO cycle -- hence the rd/wr strobe term.
wire ssi_sel     = tq_io & (io_A[7:3] == 5'd0) & (~n_rd | ~n_wr);
wire cs_tq_ssird = tq_io & ~n_rd & (io_A[7:3] == 5'd0);

//--------------------------------------------------------- CPU Data Mux -------------------------------------------------------//

wire [7:0] rom_D;
wire [7:0] workram_D;
wire [7:0] ay_dout;

// P1 (0xC008): active-low. Daphne calls this the "joystick/spaceace skill query" (lair.cpp:771).
// b5/b6/b7 are NOT unused -- they are Space Ace's Cadet/Captain/Space Ace
// skill-level buttons (daughter board; lair.cpp:1055-1063). Dragon's Lair just never reads them.
wire [7:0] p1_bus = ~p1;

// SYSTEM (0xC010): b0 START1, b1 START2, b2 COIN1, b3 COIN2 (active-low),
// b4/b5 unused (high), b6 LD status-strobe, b7 LD command/ready (active-high,
// from the LD stub below).
// LD Player DIP.  Each ROM dispatches its LD send routine on its OWN bit and polarity at
// $0213 (bit tested on $A011 = AY port B = dsw[15:8]):
//   Dragon's Lair  bit 3,(hl) / jp z,$026E  -> dsw[11] CLEAR = PR-7820
//   Space Ace      bit 0,(hl) / jp nz,$026E -> dsw[8]  SET   = PR-7820
// Both MRAs default their bit to LD-V1000.  Thayer's is LD-V1000 only and uses dsw[11:8] as
// its own DIP bank B, so it must never be decoded as a player select.
// Pre-Rev-E DL ROMs use dsw[11] for Joystick Feedback Sound, so their MRAs fix the player here.
wire pr7820_mode = is_thayers         ? 1'b0   :
                   (ld_player == 2'd1) ? 1'b0   :
                   (ld_player == 2'd2) ? 1'b1   :
                   is_spaceace        ? dsw[8] : ~dsw[11];

// SYSTEM (0xC010) b7: the LD-V1000 reports its command strobe here; the PR-7820 has no strobes
// at all and instead drives its /READY line onto the same bit (Daphne lair.cpp m_misc_val 0x80).
// b6 is the LD-V1000 status strobe; the PR-7820 never asserts it, so it idles high.
wire [7:0] system_bus = pr7820_mode ? {ld_ready_n, 1'b1, 2'b11, ~cab}
                                    : {~ld_command_strobe, ld_status_strobe, 2'b11, ~cab};

// Thayer's 0xF1: b7/b6 are the LD strobes straight from the HLE (idle high, assert low) --
// unlike SYSTEM b7 above, which inverts the command strobe.  b5/b4 coin 2/1 active low,
// b3:0 DIP bank B (the board only returns the low nibble of that switch).
wire [7:0] tq_f1_bus = {ld_command_strobe, ld_status_strobe, ~cab[3], ~cab[2], dsw[11:8]};

wire [7:0] cpu_Din =
    cs_rom            ? rom_D       :
    (cs_ram & ~n_rd)  ? workram_D   :
    cs_ay_data_r      ? ay_dout     :
    cs_p1             ? p1_bus      :
    cs_system         ? system_bus  :
    cs_ld_r           ? ld_status   :   // 0xC020 laserdisc_r
    cs_tq_irqst       ? irq_status  :   // 0x40 interrupt status
    cs_tq_coprd       ? cop_rd      :   // 0x80 COP data
    cs_tq_ldrd        ? ld_status   :   // 0xF0 laserdisc data
    cs_tq_f1          ? tq_f1_bus   :   // 0xF1
    cs_tq_f2          ? dsw[7:0]    :   // 0xF2 DSWA
    // 0x00-0x07: only D7 is driven by the SSI-263, and it reads back as the
    // inverse of A/_R.  The other seven are open bus on the real part.
    cs_tq_ssird       ? {ssi_d7_out, 7'h7F} :
    8'hFF;

//----------------------------------------------------- AY 1 T-state WAIT ------------------------------------------------------//

// The GI sound chip requires the Z80 to insert one T-state WAIT (~250 ns)
// whenever the AY is addressed (read or write).  Bounded generator: drives
// WAIT_n low for exactly one CPU clock-enable on the first cycle of an AY
// access, then releases and disarms until the access ends.  It can only ever
// add 0 or 1 wait states, never hang.
reg  cpu_wait_n   = 1'b1;
reg  ay_wait_done = 1'b0;
wire ay_access    = cs_ay_data_r | cs_ay_data_w | cs_ay_addr_w;

always_ff @(posedge clk_sys) begin
    if (!reset) begin
        cpu_wait_n   <= 1'b1;
        ay_wait_done <= 1'b0;
    end
    else begin
        if (cen_4m) begin
            if (ay_access & ~ay_wait_done) begin
                cpu_wait_n   <= 1'b0;   // one wait state
                ay_wait_done <= 1'b1;
            end
            else begin
                cpu_wait_n <= 1'b1;
            end
        end
        if (~ay_access) ay_wait_done <= 1'b0;  // rearm once the access ends
    end
end

//-------------------------------------------------------- Program ROM ---------------------------------------------------------//

// Program ROM lives at TOP LEVEL and is shared by every board: only one board
// runs at a time, so private 64K copies cost 192 M10K for nothing.
// Dragon's Lair / Space Ace / Thayer's Quest: 40K at CPU 0000-9FFF.
// Read side still gated by cs_rom in the data mux above.
assign rom_addr = cpu_A[15:0];
wire [7:0] rom_qs;
dl_quick_start dl_quick_start
(
    .clk(clk_sys), .dl_wr(ioctl_wr & rom_cs_i), .dl_addr(ioctl_addr), .dl_data(ioctl_data),
    .option(quick_start), .enable(~is_thayers), .addr(cpu_A),
    .m1_fetch(~n_m1 & ~n_mreq & ~n_rd), .rom_q(rom_data), .q(rom_qs)
);
tq_name_skip tq_name_skip
(
    .clk(clk_sys), .reset_n(reset),
    .option(tq_skip_name), .is_thayers(is_thayers),
    .addr(cpu_A), .m1_fetch(~n_m1 & ~n_mreq & ~n_rd),
    .rom_q(rom_qs), .q(rom_D)
);

//---------------------------------------------------------- Work RAM ----------------------------------------------------------//

// 16KB work RAM.  Dragon's Lair / Space Ace use only the low 2KB (A[10:0], so 0xA000-0xBFFF
// still mirrors x4 exactly as before); Thayer's uses all of it linearly across 0x8000-0xBFFF.
wire [13:0] ram_A = is_thayers ? cpu_A[13:0] : {3'b000, cpu_A[10:0]};

// The shared ram0 block.
assign ram0_i.a_addr = ram_A;
assign ram0_i.a_we   = cs_ram & ~n_wr;
assign ram0_i.a_din  = cpu_Dout;
assign ram0_i.b_addr = 14'd0;
assign workram_D     = ram0_o.a_q;

//------------------------------------------- Training Mode Z80 RAM Snooper (0xA0E0..0xA1DF) ------------------------------------//
// Identical live move-table layout across Dragon's Lair (Rev E/F/F2), DLE 1.1/2.1, and Space Ace (A/A2/A3):
//   0xA008[2]        : 1 while an interactive segment is running & 30.5 Hz timers are ticking
//   0xA00E[6:0]      : current scene ID (indexes ROM scene table at tr_tbl_base)
//   0xA05A write     : Z80 accepted a valid player move (immediately hides arrows during delayed branches)
//   0xA0E0 + s*16    : up to 16 move slots (terminated by first slot with byte +0 bit[7] == 0):
//       +0 : [7]=active, [3:0]=expected move (0=SWORD/ENERGIZE, 1=UP, 2=DOWN, 4=LEFT, 8=RIGHT)
//       +1 : [1:0]=sub-window count (1..3), [3:2]=sel0, [5:4]=sel1, [7:6]=sel2
//    +2..5 : outcome bytes (0xFF = ignore; otherwise target seg index or >=0x80 next room)
//      +12 : pre-window countdown ticks (30.5 Hz; 1..31 = ~1.0s early warning preview)
//   +13..15: sub-window 0..2 active duration ticks (first non-zero is the open sub-window)
//
// Because 0xA0E0 holds BOTH winning moves AND wrong-move death traps (each pointing to a target
// segment in ROM), a tiny FSM walks Port B of u_prog_rom right as 0xA008[2] rises 0->1 and marks
// tr_s_ok[slot][k] = 1 ONLY for outcomes that survive or advance (filtering out death/skull clips
// where target iy0[4]|iy0[5] == 1, up to 4 hops).

// Auto-detect ROM scene table base address during program ROM download (index 0):
// Every DL Rev E/F/F2, DLE 1.1/2.1, and Space Ace A/A2/A3 ROM has the unique sequence
//   78 CB 27 5F 16 00 21 <tbl_lo> <tbl_hi>
// right inside the segment loader (~0x155E..0x15D2).
reg  [3:0] tr_pat_st    = 4'd0;
reg [15:0] tr_tbl_base  = 16'd0;
reg        tr_tbl_valid = 1'b0;
always_ff @(posedge clk_sys) begin
    if (ioctl_wr && rom_cs_i) begin
        if (ioctl_addr == 25'd0) begin
            tr_pat_st    <= 4'd0;
            tr_tbl_valid <= 1'b0;
        end else if (ioctl_addr < 25'h02000 && !tr_tbl_valid) begin
            case (tr_pat_st)
                4'd0: tr_pat_st <= (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd1: tr_pat_st <= (ioctl_data == 8'hCB) ? 4'd2 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd2: tr_pat_st <= (ioctl_data == 8'h27) ? 4'd3 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd3: tr_pat_st <= (ioctl_data == 8'h5F) ? 4'd4 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd4: tr_pat_st <= (ioctl_data == 8'h16) ? 4'd5 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd5: tr_pat_st <= (ioctl_data == 8'h00) ? 4'd6 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd6: tr_pat_st <= (ioctl_data == 8'h21) ? 4'd7 : (ioctl_data == 8'h78) ? 4'd1 : 4'd0;
                4'd7: begin
                    tr_tbl_base[7:0] <= ioctl_data;
                    tr_pat_st        <= 4'd8;
                end
                4'd8: begin
                    tr_tbl_base[15:8] <= ioctl_data;
                    tr_tbl_valid      <= 1'b1;
                    tr_pat_st         <= 4'd0;
                end
                default: tr_pat_st <= 4'd0;
            endcase
        end
    end
end

wire        tr_ram_we   = dl_ram & ~is_thayers & ~n_wr;
wire [10:0] tr_addr11   = cpu_A[10:0];
wire [10:0] tr_slot_off = tr_addr11 - 11'h0E0;
wire        tr_slot_hit = tr_ram_we & (tr_addr11 >= 11'h0E0) & (tr_addr11 < 11'h1E0);
wire  [3:0] tr_slot_idx = tr_slot_off[7:4];
wire  [3:0] tr_byte_idx = tr_slot_off[3:0];

reg         tr_seg_run;       // snooped 0xA008[2]
reg         tr_seg_run_q;
reg   [6:0] tr_scene_id;      // snooped 0xA00E[6:0]
reg         tr_accepted;      // set on 0xA05A write while tr_seg_run==1; cleared on next segment load
reg  [15:0] tr_s_active;      // slot +0 bit 7 (16 slots)
reg  [15:0] tr_s_prim;        // slot +0 bit 4 (primary/main-path move flag)
reg   [3:0] tr_s_dir   [0:15]; // slot +0 bits [3:0]
reg   [7:0] tr_s_hdr1  [0:15]; // slot +1
reg   [7:0] tr_out_mem [0:63]; // raw outcome bytes: {slot[3:0], k[1:0]}
reg   [3:0] tr_s_ok    [0:15]; // classified GOOD/WIN flags (1=survive/win, 0=death/ignore)
reg  [15:0] tr_s_t0_nz, tr_s_t0_soon; // slot +12: !=0, <=14 (~0.46s, SDQ-matched lead time)
reg  [15:0] tr_s_t1_nz, tr_s_t1_soon; // slot +13: !=0, <=14 (~0.46s)
reg  [15:0] tr_s_t2_nz, tr_s_t2_soon; // slot +14: !=0, <=14 (~0.46s)
reg  [15:0] tr_s_t3_nz;               // slot +15: !=0

wire        tr_d_nz   = (cpu_Dout != 8'd0);
wire        tr_d_soon = (cpu_Dout != 8'd0) && (cpu_Dout <= 8'd14);

// ROM-walking outcome classifier FSM (Port B of shared u_prog_rom)
localparam [3:0]
    TRF_IDLE    = 4'd0,
    TRF_SC_LO   = 4'd1,
    TRF_SC_HI   = 4'd2,
    TRF_PICK    = 4'd3,
    TRF_SEG_LO  = 4'd4,
    TRF_SEG_HI  = 4'd5,
    TRF_B0      = 4'd6,
    TRF_B1      = 4'd7,
    TRF_DONE    = 4'd8;

reg   [3:0] trf_st;
reg         trf_wait;         // 1-cycle wait for synchronous ROM Port B read
reg  [15:0] trf_rom_a;
reg  [15:0] trf_sc_ptr;
reg  [15:0] trf_seg_ptr;
reg   [7:0] trf_b0;
reg   [3:0] trf_slot;
reg   [1:0] trf_k;
reg   [6:0] trf_cur;
reg   [2:0] trf_hop;
reg         trf_ready;
assign tr_rom_addr = trf_rom_a;

wire [5:0] trf_out_idx = {trf_slot, trf_k};
wire [7:0] trf_out_val = tr_out_mem[trf_out_idx];

integer ti_seq;
always_ff @(posedge clk_sys) begin
    if (!reset || is_thayers) begin
        tr_seg_run   <= 1'b0;
        tr_seg_run_q <= 1'b0;
        tr_scene_id  <= 7'd0;
        tr_accepted  <= 1'b0;
        tr_s_active  <= 16'd0;
        tr_s_prim    <= 16'd0;
        tr_s_t0_nz   <= 16'd0; tr_s_t0_soon <= 16'd0;
        tr_s_t1_nz   <= 16'd0; tr_s_t1_soon <= 16'd0;
        tr_s_t2_nz   <= 16'd0; tr_s_t2_soon <= 16'd0;
        tr_s_t3_nz   <= 16'd0;
        for (ti_seq = 0; ti_seq < 16; ti_seq = ti_seq + 1) begin
            tr_s_dir[ti_seq]  <= 4'd0;
            tr_s_hdr1[ti_seq] <= 8'd0;
            tr_s_ok[ti_seq]   <= 4'd0;
        end
        trf_st      <= TRF_IDLE;
        trf_wait    <= 1'b0;
        trf_rom_a   <= 16'd0;
        trf_sc_ptr  <= 16'd0;
        trf_seg_ptr <= 16'd0;
        trf_b0      <= 8'd0;
        trf_slot    <= 4'd0;
        trf_k       <= 2'd0;
        trf_cur     <= 7'd0;
        trf_hop     <= 3'd0;
        trf_ready   <= 1'b0;
    end else begin
        tr_seg_run_q <= tr_seg_run;

        if (tr_ram_we && (tr_addr11 == 11'h008)) begin
            tr_seg_run <= cpu_Dout[2];
            if (!cpu_Dout[2]) begin
                tr_accepted <= 1'b0;
                trf_ready   <= 1'b0;
                trf_st      <= TRF_IDLE;
            end
        end
        if (tr_ram_we && (tr_addr11 == 11'h00E)) begin
            tr_scene_id <= cpu_Dout[6:0];
        end
        if (tr_ram_we && (tr_addr11 == 11'h05A) && tr_seg_run) begin
            tr_accepted <= 1'b1;
        end
        if (tr_slot_hit) begin
            case (tr_byte_idx)
                4'd0: begin
                    tr_s_active[tr_slot_idx] <= cpu_Dout[7];
                    tr_s_prim[tr_slot_idx]   <= cpu_Dout[4];
                    tr_s_dir[tr_slot_idx]    <= cpu_Dout[3:0];
                end
                4'd1: tr_s_hdr1[tr_slot_idx] <= cpu_Dout;
                4'd2: tr_out_mem[{tr_slot_idx, 2'd0}] <= cpu_Dout;
                4'd3: tr_out_mem[{tr_slot_idx, 2'd1}] <= cpu_Dout;
                4'd4: tr_out_mem[{tr_slot_idx, 2'd2}] <= cpu_Dout;
                4'd5: tr_out_mem[{tr_slot_idx, 2'd3}] <= cpu_Dout;
                4'd12: begin
                    tr_s_t0_nz[tr_slot_idx]   <= tr_d_nz;
                    tr_s_t0_soon[tr_slot_idx] <= tr_d_soon;
                end
                4'd13: begin
                    tr_s_t1_nz[tr_slot_idx]   <= tr_d_nz;
                    tr_s_t1_soon[tr_slot_idx] <= tr_d_soon;
                end
                4'd14: begin
                    tr_s_t2_nz[tr_slot_idx]   <= tr_d_nz;
                    tr_s_t2_soon[tr_slot_idx] <= tr_d_soon;
                end
                4'd15: tr_s_t3_nz[tr_slot_idx] <= tr_d_nz;
                default: ;
            endcase
        end

        // Trigger ROM classification on rising edge of tr_seg_run (0xA008[2]: 0->1)
        if (tr_seg_run && !tr_seg_run_q) begin
            trf_ready <= 1'b0;
            trf_slot  <= 4'd0;
            trf_k     <= 2'd0;
            if (tr_tbl_valid && tr_s_active[0]) begin
                trf_rom_a <= tr_tbl_base + {8'd0, tr_scene_id, 1'b0};
                trf_wait  <= 1'b1;
                trf_st    <= TRF_SC_LO;
            end else begin
                // No active slots (cutscene/attract) or unknown ROM fallback
                trf_st    <= TRF_PICK;
            end
        end else begin
            case (trf_st)
                TRF_IDLE: ;

                TRF_SC_LO: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        trf_sc_ptr[7:0] <= tr_rom_data;
                        trf_rom_a       <= trf_rom_a + 16'd1;
                        trf_wait        <= 1'b1;
                        trf_st          <= TRF_SC_HI;
                    end
                end

                TRF_SC_HI: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        trf_sc_ptr[15:8] <= tr_rom_data;
                        trf_st           <= TRF_PICK;
                    end
                end

                TRF_PICK: begin
                    if (!tr_s_active[trf_slot]) begin
                        trf_ready <= 1'b1;
                        trf_st    <= TRF_DONE;
                    end else if (!tr_tbl_valid) begin
                        // Fallback if ROM signature wasn't found: any non-0xFF outcome
                        tr_s_ok[trf_slot][trf_k] <= (trf_out_val != 8'hFF);
                        if (trf_k == 2'd3) begin
                            trf_k <= 2'd0;
                            if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                            else trf_slot <= trf_slot + 4'd1;
                        end else trf_k <= trf_k + 2'd1;
                    end else if (trf_out_val == 8'hFF) begin
                        tr_s_ok[trf_slot][trf_k] <= 1'b0;
                        if (trf_k == 2'd3) begin
                            trf_k <= 2'd0;
                            if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                            else trf_slot <= trf_slot + 4'd1;
                        end else trf_k <= trf_k + 2'd1;
                    end else if (trf_out_val[7]) begin
                        // Bit 7 == 1 -> jump to next scene/room -> WIN!
                        tr_s_ok[trf_slot][trf_k] <= 1'b1;
                        if (trf_k == 2'd3) begin
                            trf_k <= 2'd0;
                            if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                            else trf_slot <= trf_slot + 4'd1;
                        end else trf_k <= trf_k + 2'd1;
                    end else begin
                        // Follow seg_ptr = ROM16[trf_sc_ptr + cur*2]
                        trf_cur   <= trf_out_val[6:0];
                        trf_hop   <= 3'd0;
                        trf_rom_a <= trf_sc_ptr + {8'd0, trf_out_val[6:0], 1'b0};
                        trf_wait  <= 1'b1;
                        trf_st    <= TRF_SEG_LO;
                    end
                end

                TRF_SEG_LO: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        trf_seg_ptr[7:0] <= tr_rom_data;
                        trf_rom_a        <= trf_rom_a + 16'd1;
                        trf_wait         <= 1'b1;
                        trf_st           <= TRF_SEG_HI;
                    end
                end

                TRF_SEG_HI: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        trf_seg_ptr[15:8] <= tr_rom_data;
                        trf_rom_a         <= {tr_rom_data, trf_seg_ptr[7:0]};
                        trf_wait          <= 1'b1;
                        trf_st            <= TRF_B0;
                    end
                end

                TRF_B0: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        trf_b0 <= tr_rom_data;
                        if (tr_rom_data[7]) begin
                            // Target segment has move slots -> ALIVE / WIN!
                            tr_s_ok[trf_slot][trf_k] <= 1'b1;
                            trf_st <= TRF_PICK;
                            if (trf_k == 2'd3) begin
                                trf_k <= 2'd0;
                                if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                                else trf_slot <= trf_slot + 4'd1;
                            end else trf_k <= trf_k + 2'd1;
                        end else if (tr_rom_data[4]) begin
                            // Target segment has iy0 bit 4 (death) -> DEAD! Bit 5 alone is decided with iy1: skull or the won last fight
                            tr_s_ok[trf_slot][trf_k] <= 1'b0;
                            trf_st <= TRF_PICK;
                            if (trf_k == 2'd3) begin
                                trf_k <= 2'd0;
                                if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                                else trf_slot <= trf_slot + 4'd1;
                            end else trf_k <= trf_k + 2'd1;
                        end else begin
                            // No-slot non-death segment -> read iy1 (next segment / room)
                            trf_rom_a <= trf_seg_ptr + 16'd1;
                            trf_wait  <= 1'b1;
                            trf_st    <= TRF_B1;
                        end
                    end
                end

                TRF_B1: begin
                    if (trf_wait) trf_wait <= 1'b0;
                    else begin
                        if (tr_rom_data[7]) begin
                            // iy1 bit 7 == 1 -> advances to next room -> WIN!
                            tr_s_ok[trf_slot][trf_k] <= 1'b1;
                            trf_st <= TRF_PICK;
                            if (trf_k == 2'd3) begin
                                trf_k <= 2'd0;
                                if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                                else trf_slot <= trf_slot + 4'd1;
                            end else trf_k <= trf_k + 2'd1;
                        end else if (trf_hop < 3'd3 && !trf_b0[5]) begin
                            // Follow 1-hop cutscene chain (up to 4 total hops)
                            trf_hop   <= trf_hop + 3'd1;
                            trf_cur   <= tr_rom_data[6:0];
                            trf_rom_a <= trf_sc_ptr + {8'd0, tr_rom_data[6:0], 1'b0};
                            trf_wait  <= 1'b1;
                            trf_st    <= TRF_SEG_LO;
                        end else begin
                            // Skull (iy0 bit 5, no next room) or hop limit exceeded -> treat as non-winning
                            tr_s_ok[trf_slot][trf_k] <= 1'b0;
                            trf_st <= TRF_PICK;
                            if (trf_k == 2'd3) begin
                                trf_k <= 2'd0;
                                if (trf_slot == 4'd15) begin trf_ready <= 1'b1; trf_st <= TRF_DONE; end
                                else trf_slot <= trf_slot + 4'd1;
                            end else trf_k <= trf_k + 2'd1;
                        end
                    end
                end

                TRF_DONE: ;
                default: trf_st <= TRF_IDLE;
            endcase
        end
    end
end

// Sequential 1-slot-per-clock evaluator (sweeps all 16 slots in <=32 clocks = 400 ns @ 80 MHz,
// saving ~400 ALMs / ~40 LABs vs an unrolled 16-slot combinational tree!):
//   Pass 0: ignore diagonals (dir not in {0,1,2,4,8}) and pick ONE canonical live winning action
//           (preferring primary b0.bit4==1, then first live cardinal slot in ROM table order).
//   Pass 1: evaluate active & preview timers ONLY for the single chosen direction, then latch
//           tr_act_r / tr_pre_r (active suppresses preview so strictly <=1 action ever displays).
reg  [3:0] tr_sc_idx;
reg        tr_sc_pass;
reg        tr_sc_chain;
reg  [4:0] tr_sc_prim, tr_sc_any, tr_pick_dir;
reg  [4:0] tr_act_acc, tr_pre_acc;
reg  [4:0] tr_act_r,   tr_pre_r;

wire       sc_en    = tr_seg_run & trf_ready & ~tr_accepted & ~is_thayers;
wire       sc_act   = tr_sc_chain & tr_s_active[tr_sc_idx];
wire [3:0] sc_dir   = tr_s_dir[tr_sc_idx];
wire       sc_card  = (sc_dir == 4'd0) || (sc_dir == 4'd1) || (sc_dir == 4'd2) ||
                      (sc_dir == 4'd4) || (sc_dir == 4'd8);
wire [4:0] sc_mask  = (sc_dir == 4'd0) ? 5'b10000 : {1'b0, sc_dir};
wire [7:0] sc_hdr1  = tr_s_hdr1[tr_sc_idx];
wire [1:0] sc_cnt   = sc_hdr1[1:0];
wire [3:0] sc_okv   = tr_s_ok[tr_sc_idx];
wire       sc_ok0   = sc_okv[sc_hdr1[3:2]];
wire       sc_ok1   = sc_okv[sc_hdr1[5:4]];
wire       sc_ok2   = sc_okv[sc_hdr1[7:6]];
wire       sc_t0n   = tr_s_t0_nz[tr_sc_idx];
wire       sc_t0s   = tr_s_t0_soon[tr_sc_idx];
wire       sc_t1n   = tr_s_t1_nz[tr_sc_idx];
wire       sc_t1s   = tr_s_t1_soon[tr_sc_idx];
wire       sc_t2n   = tr_s_t2_nz[tr_sc_idx];
wire       sc_t2s   = tr_s_t2_soon[tr_sc_idx];
wire       sc_t3n   = tr_s_t3_nz[tr_sc_idx];
wire       sc_live  = ((sc_cnt >= 2'd1) && sc_t1n && sc_ok0) ||
                      ((sc_cnt >= 2'd2) && sc_t2n && sc_ok1) ||
                      ((sc_cnt >= 2'd3) && sc_t3n && sc_ok2);

reg        sc_hit_act, sc_hit_pre;
always @* begin
    sc_hit_act = 1'b0;
    sc_hit_pre = 1'b0;
    if (sc_act && sc_card && (sc_mask == tr_pick_dir)) begin
        if (sc_t0n) begin
            if (sc_t0s && (sc_cnt >= 2'd1) && sc_t1n && sc_ok0)
                sc_hit_pre = 1'b1;
        end else if ((sc_cnt >= 2'd1) && sc_t1n) begin
            if (sc_ok0)
                sc_hit_act = 1'b1;
            else if (sc_t1s && (sc_cnt >= 2'd2) && sc_t2n && sc_ok1)
                sc_hit_pre = 1'b1;
        end else if ((sc_cnt >= 2'd2) && sc_t2n) begin
            if (sc_ok1)
                sc_hit_act = 1'b1;
            else if (sc_t2s && (sc_cnt >= 2'd3) && sc_t3n && sc_ok2)
                sc_hit_pre = 1'b1;
        end else if ((sc_cnt >= 2'd3) && sc_t3n) begin
            if (sc_ok2)
                sc_hit_act = 1'b1;
        end
    end
end

wire [4:0] sc_nxt_prim = (sc_act && sc_card && sc_live && tr_s_prim[tr_sc_idx] && (tr_sc_prim == 5'd0))
                         ? sc_mask : tr_sc_prim;
wire [4:0] sc_nxt_any  = (sc_act && sc_card && sc_live && (tr_sc_any == 5'd0))
                         ? sc_mask : tr_sc_any;
wire [4:0] sc_nxt_act  = sc_hit_act ? (tr_act_acc | sc_mask) : tr_act_acc;
wire [4:0] sc_nxt_pre  = sc_hit_pre ? (tr_pre_acc | sc_mask) : tr_pre_acc;

always_ff @(posedge clk_sys) begin
    if (!reset || !sc_en) begin
        tr_sc_idx   <= 4'd0;
        tr_sc_pass  <= 1'b0;
        tr_sc_chain <= 1'b1;
        tr_sc_prim  <= 5'd0;
        tr_sc_any   <= 5'd0;
        tr_pick_dir <= 5'd0;
        tr_act_acc  <= 5'd0;
        tr_pre_acc  <= 5'd0;
        tr_act_r    <= 5'd0;
        tr_pre_r    <= 5'd0;
    end else if (!tr_sc_pass) begin
        if (!sc_act || (tr_sc_idx == 4'd15)) begin
            tr_pick_dir <= (sc_nxt_prim != 5'd0) ? sc_nxt_prim : sc_nxt_any;
            tr_sc_pass  <= 1'b1;
            tr_sc_idx   <= 4'd0;
            tr_sc_chain <= 1'b1;
            tr_act_acc  <= 5'd0;
            tr_pre_acc  <= 5'd0;
        end else begin
            tr_sc_prim  <= sc_nxt_prim;
            tr_sc_any   <= sc_nxt_any;
            tr_sc_chain <= 1'b1;
            tr_sc_idx   <= tr_sc_idx + 4'd1;
        end
    end else begin
        if (!sc_act || (tr_sc_idx == 4'd15)) begin
            tr_act_r    <= sc_nxt_act;
            tr_pre_r    <= (sc_nxt_act != 5'd0) ? 5'd0 : sc_nxt_pre;
            tr_sc_pass  <= 1'b0;
            tr_sc_idx   <= 4'd0;
            tr_sc_chain <= 1'b1;
            tr_sc_prim  <= 5'd0;
            tr_sc_any   <= 5'd0;
        end else begin
            tr_act_acc  <= sc_nxt_act;
            tr_pre_acc  <= sc_nxt_pre;
            tr_sc_chain <= 1'b1;
            tr_sc_idx   <= tr_sc_idx + 4'd1;
        end
    end
end
assign trainer_act_o = tr_act_r;
assign trainer_pre_o = tr_pre_r;

//-------------------------------------------------------- AY-3-8910 -----------------------------------------------------------//

// Driven directly from the main Z80:
//   0xE010 address_w -> {bdir,bc1} = 2'b11 (latch register address)
//   0xE000 data_w    -> {bdir,bc1} = 2'b10 (write data)
//   0xC000 data_r    -> read dout (bdir/bc1 idle; jt49 dout tracks reg)
// Ports A/B are inputs = DSW1/DSW2.
wire ay_bdir = cs_ay_data_w | cs_ay_addr_w;
wire ay_bc1  = cs_ay_addr_w;

wire [7:0] ay_A, ay_B, ay_C;

// The shared AY (ay_0).
assign ay_0_i.ce     = cen_2m;
assign ay_0_i.bdir   = ay_bdir;
assign ay_0_i.bc1    = ay_bc1;
assign ay_0_i.din    = cpu_Dout;
assign ay_0_i.ioa_in = dsw[7:0];
assign ay_0_i.iob_in = dsw[15:8];
assign ay_dout = ay_0_o.dout;
assign ay_A    = ay_0_o.a;
assign ay_B    = ay_0_o.b;
assign ay_C    = ay_0_o.c;

// Mix three unsigned 8-bit channels -> signed 16-bit (as in the Kangaroo copy).
wire [9:0] ay_sum = {2'b00, ay_A} + {2'b00, ay_B} + {2'b00, ay_C};
wire signed [15:0] ay_signed = {1'b0, ay_sum, 5'd0} - 16'sd12288;

//----------------------------------------------------- SSI-263 speech ---------------------------------------------------------//
// Thayer's Quest only.  Real formant synthesiser (rtl/sound/sc02, Ian's core):
// five cascaded switched-capacitor sections reimplemented digitally, register
// behaviour from the 1985 Votrax SC-02 / SSI-263A datasheet.
//
// XCK is 860 kHz (MAME thayers.cpp: SSI263HLE(config, m_ssi, 860000)).  The core
// treats XCK as data and edge-detects it, so feed it a real square wave; the
// filter sample rate Fs = XCK / (2*(256-FF)) falls out of that, which is how the
// Filter Frequency register works for free.
//
// sc02_core is instantiated directly rather than sc02_top: the wrapper presents
// a bidirectional D7 and an open-collector A/R as tri-states, which do not
// synthesise as internal Quartus nets.  The core exposes the enables explicitly.
localparam [11:0] XCK_HALF = CLK_HZ / 32'd1_720_000;   // half period of 860 kHz
reg [11:0] xck_cnt = 12'd0;
reg        xck     = 1'b0;
always_ff @(posedge clk_sys) begin
    if (!reset) begin xck_cnt <= 12'd0; xck <= 1'b0; end
    else if (xck_cnt >= XCK_HALF - 12'd1) begin xck_cnt <= 12'd0; xck <= ~xck; end
    else xck_cnt <= xck_cnt + 12'd1;
end

wire               ssi_d7_out, ssi_d7_oe;
wire signed [15:0] ssi_pcm;

sc02_core #(.ROMFILE("rtl/sound/sc02/sc02_phoneme_rom.bin")) u_ssi263 (
    .clk(clk_sys), .rst_n(reset),
    .d_in(cpu_Dout), .d7_out(ssi_d7_out), .d7_oe(ssi_d7_oe),
    .rs(io_A[2:0]),
    .r_w(n_wr),              // 1 = read; n_wr is low only during a write
    .cs0(ssi_sel), .cs1_n(1'b0),
    .pd_rst_n(reset),
    .xck(xck), .div2(1'b0),  // a real 860 kHz wave, so no internal divide
    .ar_n(), .ar_oe(ssi_ar_oe),
    .audio_pcm(ssi_pcm), .audio_valid(), .audio_sd(),
    .rom_row_flip(1'b0)      // die read is correct as transcribed, see Ian's README
);

// Speech and the AY sum at a resistor junction on the real board.  Both legs are
// halved so a loud phrase over a loud AY cannot clip.  Dragon's Lair and Space
// Ace keep the un-halved AY path exactly as they have it today.
wire signed [16:0] tq_snd_sum = {ay_signed[15], ay_signed} + {ssi_pcm[15], ssi_pcm};
// Space Ace's beeps run at 2x (its Normal = the shared Beep Volume's Max), saturating.  Same -12288 bias.
wire        [16:0] ay_sa_ac  = {1'b0, ay_sum, 6'd0};                       // 0 .. 48960
wire        [16:0] ay_sa_sub = ay_sa_ac - 17'd12288;
wire signed [15:0] ay_sa     = (ay_sa_ac > 17'd45055) ? 16'sd32767 : ay_sa_sub[15:0];
// 2026-10-18: Space Ace boost added.  Original:
// assign sound = is_thayers ? tq_snd_sum[16:1] : ay_signed;
assign sound = is_thayers ? tq_snd_sum[16:1] : is_spaceace ? ay_sa : ay_signed;


// Laserdisc player: one shared transport (rtl/ldp/ldp_transport.sv) plus a protocol
// front-end per player, selected at runtime by player_sel (see rtl/ldp/ldp_top.sv).
wire  [7:0] ld_status;
wire        ld_status_strobe, ld_command_strobe, ld_ready_n;
wire [16:0] ld_curr_frame;   // routed to the video path via ld_frame_o below (disc->film map, dlv_streamer.v)
wire        ld_playing_w;    // mode==M_PLAY, for the streamer's audio ring gate
wire [16:0] dbg_seek_frame_w;
wire [19:0] dbg_end_frame_w;   // raw SEARCH digits (5 nibbles)   // segment start/end frame probe
wire  [3:0] dbg_flags_w;                         // sticky autostop telemetry

// The shared laserdisc player (ldp_0).
assign ldp_0_i.player_sel       = {3'd0, pr7820_mode};   // 0 = LD-V1000, 1 = PR-7820
assign ldp_0_i.pr8210_555       = 1'b0;
assign ldp_0_i.cmd_stb          = ld_cmd_stb;
assign ldp_0_i.cmd_byte         = ld_data_latch;
assign ldp_0_i.blip             = 1'b0;                  // PR-8210 only
assign ldp_0_i.tx_pop           = 1'b0;                  // LDP-1450 only
assign ldp_0_i.pause            = pause;                 // freeze disc motion during pause
assign ldp_0_i.disc_hold        = disc_hold;             // video path still priming
assign ldp_0_i.post_seek_frames = post_seek_frames;
assign ldp_0_i.disc_2997        = disc_2997;
// DL / Space Ace / Thayer's never send 0xC2, so the frame-readback queue is
// unreachable here and status_rd is provably don't-care: tied off to keep
// these three bit-identical to the build they are known good on.
assign ldp_0_i.park_frame       = 17'd0;
assign ldp_0_i.status_rd        = 1'b0;
// DL/SA: OUT DISC DATA (misc b5) low enables U21 onto the LD bus (Cinematronics O&M manual, "disc player
// interface"); high = released.  Thayer's: U16 74LS374 /OE = U14 74LS175 Q2-bar, D2 = D5 of OUT $F5
// (I/O board 834-5004 sheet 1): bit 5 HIGH drives the bus; ROM $1EA2 holds it for one command strobe.
assign ldp_0_i.cmd_oe           = is_thayers ? misc_reg[5] : ~misc_reg[5];
assign ld_status         = ldp_0_o.status;
assign ld_status_strobe  = ldp_0_o.status_strobe;
assign ld_command_strobe = ldp_0_o.command_strobe;
assign ld_ready_n        = ldp_0_o.ready_n;
assign search_cmd_o      = ldp_0_o.search_cmd;
assign play_end_o        = ldp_0_o.play_end;
assign ld_curr_frame     = ldp_0_o.curr_frame;
assign ld_playing_w      = ldp_0_o.playing;
assign dbg_seek_frame_w  = ldp_0_o.dbg_seek_frame;   // segment START frame
assign dbg_end_frame_w   = ldp_0_o.dbg_end_frame;    // segment END frame
assign dbg_flags_w       = ldp_0_o.dbg_flags;        // autostop armed/fired

// expose disc frame to the top (streamer maps -> mjpeg frame + audio sample)
// Latch what the ROM read, and remember whether the player ever produced the
// success code the boot loop is waiting for at $1DFD.
always_ff @(posedge clk_sys) begin
    if (!reset) begin dbg_ld_status <= 8'd0; dbg_d0_seen <= 1'b0; end
    else begin
        if (cs_tq_ldrd)              dbg_ld_status <= ld_status;
        if (ld_status == 8'hD0)      dbg_d0_seen   <= 1'b1;
    end
end
assign dbg_seek_digits = dbg_end_frame_w;
assign ld_frame_o    = ld_curr_frame;
assign ld_playing_o  = ld_playing_w;

//------------------------------------------------- misc_w / LD data latch -----------------------------------------------------//
// misc_w (0xE008): b4 coin counter, b5 1->0 = strobe latched byte to LD,
//                  b6 = LD ENTER (0 = assert), b7 = INT/EXT.
// laserdisc_w (0xE020): latch the byte to send to the LD.
// The stub does not act on the command; ld_cmd_captured records the last byte
// strobed out for future real-LD command processing.
reg [7:0] misc_reg       = 8'd0;
reg [7:0] ld_data_latch  = 8'd0;
reg [7:0] ld_cmd_captured= 8'd0;   // last byte strobed to the LD (misc b5 1->0)
reg       ld_cmd_stb     = 1'b0;   // 1-cyc pulse -> LDV1000 controller (byte = ld_data_latch)
reg       tq_wr_busy     = 1'b0;   // OUT 0xF4 spans many clk_sys cycles; latch once per access
reg       tq_send        = 1'b0;   // defers the strobe a cycle so cmd_byte is settled

always_ff @(posedge clk_sys) begin
    if (!reset) begin
        misc_reg        <= 8'd0;
        ld_data_latch   <= 8'd0;
        ld_cmd_captured <= 8'd0;
        ld_cmd_stb      <= 1'b0;
        tq_wr_busy      <= 1'b0;
        tq_send         <= 1'b0;
    end
    else begin
        ld_cmd_stb <= 1'b0;                            // default: no strobe this cycle
        if (cs_ld_w) ld_data_latch <= cpu_Dout;        // 0xE020 laserdisc_w
        if (cs_misc_w) begin
            if (misc_reg[5] & ~cpu_Dout[5]) begin      // b5 1->0 = OUT DISC DATA
                ld_cmd_captured <= ld_data_latch;
                ld_cmd_stb      <= 1'b1;               // hand the byte to the LDV1000
            end
            misc_reg <= cpu_Dout;
        end

        // Thayer's sends on the data write itself (Daphne port 0xF4 -> write_ldv1000); the
        // 0xF5 latch carries the coin counter / ENTER / INT-EXT bits but does not gate it.
        if (cs_tq_ldwr) begin
            if (~tq_wr_busy) begin
                ld_data_latch <= cpu_Dout;
                tq_wr_busy    <= 1'b1;
                tq_send       <= 1'b1;
            end
        end
        else tq_wr_busy <= 1'b0;

        if (tq_send) begin
            tq_send         <= 1'b0;
            ld_cmd_captured <= ld_data_latch;
            ld_cmd_stb      <= 1'b1;
        end

        if (cs_tq_ldctl) misc_reg <= cpu_Dout;
    end
end

//------------------------------------------------- Thayer's COP421 + interrupts -----------------------------------------------//
// The COP is Thayer's only MCU: its D port drives the timer tick (D0) and keyboard data-ready
// (D1), both active low (Daphne thayers_write_d_port / MAME cop_d_w).
wire [3:0] cop_d;
wire [7:0] cop_rd;

Thayers_COP #(.CLK_HZ(CLK_HZ)) u_cop
(
    .clk_sys(clk_sys), .reset_n(reset),
    .rom_cs_i(cop_rom_cs_i), .ioctl_addr(ioctl_addr), .ioctl_data(ioctl_data), .ioctl_wr(ioctl_wr),
    .z80_dout(cpu_Dout), .wr_g(cs_tq_copg), .wr_data(cs_tq_copwr), .rd_data(cop_rd),
    .cop_d(cop_d),
    .keys(tq_keys),
    .t400_0_i(t400_0_i), .t400_0_o(t400_0_o)
);

// Four LATCHED active-low sources ORed onto the Z80 IRQ.  Each is asserted by its hardware and
// cleared ONLY by the matching port ack -- an interrupt acknowledge does NOT clear them.
// The periodic source is a board one-shot: T = 1.1 * R30 * C53 = 8.25 ms (MAME thayers.cpp).
// It is ASSERTED at reset, so Thayer's first EI takes an interrupt immediately, and OUT 0xF3
// both acks it and re-arms the one-shot.
localparam [19:0] PERIODIC_TICKS = (CLK_HZ / 32'd1_000_000) * 20'd8250;
localparam        cart_present   = 1'b1;   // _CART PRES -- no cartridge fitted

// SSI-263 A/_R (speech request), active LOW, driven by the real synthesis core
// further down.  Open collector on the real board: the chip pulls the line low
// to ask for the next phoneme and the board pull-up returns it high.  This was
// a localparam tied permanently inactive, so Thayer's waited forever on the
// first phrase it tried to speak -- the disc-status announcement at boot.
wire       ssi_ar_oe;
wire       ssi_req      = ~ssi_ar_oe;

reg        timer_int    = 1'b1;
reg        data_rdy_int = 1'b1;
reg        periodic_int = 1'b0;
reg [19:0] periodic_cnt = 20'd0;
reg        periodic_run = 1'b0;
reg  [3:0] cop_d_q      = 4'hF;

// IN (0x40): b7 and b1:0 read 0, b3 is tied to +5V (MAME irqstate_r).
wire [7:0] irq_status = {1'b0, cart_present, data_rdy_int, timer_int, 1'b1, ssi_req, 2'b00};
wire       n_irq_tq   = timer_int & data_rdy_int & periodic_int & ssi_req;

always_ff @(posedge clk_sys) begin
    if (!reset) begin
        timer_int <= 1'b1; data_rdy_int <= 1'b1; periodic_int <= 1'b0;
        periodic_cnt <= 20'd0; periodic_run <= 1'b0; cop_d_q <= 4'hF;
    end
    else begin
        cop_d_q <= cop_d;
        // Acks first, so a source re-asserting in the same cycle is not lost.
        if (cs_tq_ackt) timer_int    <= 1'b1;
        if (cs_tq_ackd) data_rdy_int <= 1'b1;
        if (cs_tq_ackp) begin
            periodic_int <= 1'b1;
            periodic_cnt <= 20'd0;
            periodic_run <= 1'b1;
        end
        if (periodic_run) begin
            if (periodic_cnt >= PERIODIC_TICKS - 20'd1) begin
                periodic_run <= 1'b0;
                periodic_int <= 1'b0;
            end
            else periodic_cnt <= periodic_cnt + 20'd1;
        end
        // The COP asserts on the falling edge of its D pins, matching MAME's cop_d_w.
        if (cop_d_q[0] & ~cop_d[0]) timer_int    <= 1'b0;
        if (cop_d_q[1] & ~cop_d[1]) data_rdy_int <= 1'b0;
    end
end

//----------------------------------------------------- LED digit latches ------------------------------------------------------//
// Two banks of 8 common-anode 7-seg digits.  Z80 writes a 4-bit digit code:
//   0xE038-0xE03F (led_den1) -> digits[0..7]   (MAME led_den1_w: m_digits[0|off])
//   0xE030-0xE037 (led_den2) -> digits[8..15]  (MAME led_den2_w: m_digits[8|off])
// The 7-seg lookup (led_map in MAME) is applied at render time by led_band.v
// (rtl/video/), fed via led_digits_o below — the top file's score/status band.
reg [3:0] led_digits [0:15];
integer li;
initial for (li = 0; li < 16; li = li + 1) led_digits[li] = 4'd0;

always_ff @(posedge clk_sys) begin
    if (cs_led1_w) led_digits[{1'b0, cpu_A[2:0]}] <= cpu_Dout[3:0];  // den1 (E038) -> digits 0..7  (MAME dlair.cpp:332)
    if (cs_led2_w) led_digits[{1'b1, cpu_A[2:0]}] <= cpu_Dout[3:0];  // den2 (E030) -> digits 8..15 (MAME dlair.cpp:338)
    // Thayer's packs the digit select into the DATA byte, not the address (Daphne
    // write_scoreboard).  #unverified -- slot mapping still needs checking on a running game.
    if (cs_tq_den1) led_digits[{1'b0, cpu_Dout[6:4]}] <= cpu_Dout[3:0];
    if (cs_tq_den2) led_digits[{1'b1, cpu_Dout[6:4]}] <= cpu_Dout[3:0];
end

// Expose the 16 digits (flattened) to the top-level compositor: led_digits_o[i*4 +: 4] =
// led_digits[i], digit 0 in the low nibble.
reg [1:0] skill_lat;
always @(posedge clk_sys) begin
    if (!reset) skill_lat <= 2'd0;                       // reset is active LOW on this module
    else if (cs_led1_w && (cpu_Dout == 8'hCC)) begin
        case (cpu_A[2:0])
            3'd6:    skill_lat <= 2'd1;                  // Cadet
            3'd5:    skill_lat <= 2'd2;                  // Captain
            3'd3:    skill_lat <= 2'd3;                  // Space Ace
            default: ;                                   // digit 7 = the common marker, ignore
        endcase
    end
end
assign skill_o = skill_lat;

assign led_digits_o = {led_digits[15], led_digits[14], led_digits[13], led_digits[12],
                       led_digits[11], led_digits[10], led_digits[ 9], led_digits[ 8],
                       led_digits[ 7], led_digits[ 6], led_digits[ 5], led_digits[ 4],
                       led_digits[ 3], led_digits[ 2], led_digits[ 1], led_digits[ 0]};

// Segment-boundary frame probe, displayed as 5 hex digits per score field.

//------------------------------------------------------ Periodic IRQ0 ---------------------------
// Single periodic IRQ0 @ ~30.5 Hz (hold), cleared on Z80 interrupt-acknowledge (M1 + IORQ).
localparam [21:0] IRQ_PERIOD = (64'd1310720 * CLK_HZ) / 64'd40_000_000;  // clk_sys / 30.518 Hz

reg n_irq_dl = 1'b1;
wire n_irq = is_thayers ? n_irq_tq : n_irq_dl;
reg [21:0] irq_cnt = 22'd0;
always_ff @(posedge clk_sys) begin
    if (!reset) begin
        n_irq_dl <= 1'b1;
        irq_cnt  <= 22'd0;
    end
    // the IRQ counter IS game-time -- it must freeze with the CPU, or the
    // interrupt phase walks by the hold duration on every seek even though the Z80 is stopped.
    else begin
        // Only the TIMER freezes. The INTA clear below stays ungated: if the hold happened to
        // assert during an interrupt-acknowledge cycle, gating it would drop the clear and the
        // Z80 would re-enter the ISR on resume.
        if (!disc_hold && !is_thayers) begin
            if (irq_cnt >= IRQ_PERIOD - 22'd1) begin
                irq_cnt <= 22'd0;
                n_irq_dl <= 1'b0;             // assert (hold)
            end
            else begin
                irq_cnt <= irq_cnt + 22'd1;
            end
        end
        if (~n_m1 & ~n_iorq) n_irq_dl <= 1'b1;  // INTA clears the hold (Dragon's Lair only)
    end
end

//---------------------------------------------------- Heartbeat LED -----------------------------------------------------------//

reg [23:0] hb_cnt = 24'd0;
// Held clear while this board is not selected, so a blink can only ever mean the
// Dragon's Lair board is the one running.
always_ff @(posedge clk_sys) if (!reset) hb_cnt <= 24'd0; else hb_cnt <= hb_cnt + 24'd1;
assign dbg_led = hb_cnt[23];   // "core alive" blink, clk_sys/2^24

endmodule

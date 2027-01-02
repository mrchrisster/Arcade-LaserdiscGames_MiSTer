//============================================================================
// Dragon's Lair / Space Ace (US set) for MiSTer
// Copyright (C) 2026 Rodimus
// Based on MAME dlair.cpp; converted in place from the Kangaroo core copy
//  Permission is hereby granted, free of charge, to any person obtaining a
//  copy of this software and associated documentation files (the "Software"),
//  to deal in the Software without restriction, including without limitation
//  the rights to use, copy, modify, merge, publish, distribute, sublicense,
//  and/or sell copies of the Software, and to permit persons to whom the
//  Software is furnished to do so, subject to the following conditions:
//  The above copyright notice and this permission notice shall be included in
//  all copies or substantial portions of the Software.
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
//  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//  DEALINGS IN THE SOFTWARE.
//============================================================================

module emu
(
    `include "sys/emu_ports.vh"
);

assign ADC_BUS  = 'Z;
// External scoreboard (rtl/scoreboard_tx.sv): SNAC pin 1 and the MiSTer's serial port carry the same line.
wire sb_on, sb_tx;
assign USER_OUT = {5'b11111, sb_on ? sb_tx : 1'b1, 1'b1};
assign {UART_RTS, UART_DTR} = 0;
assign UART_TXD = sb_on & sb_tx;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
// DIAG-REVERT-2026-10-15: original below -- SDRAM now carries DL2's RAM (dl2_sdram)
// assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML, SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'Z;

assign VGA_SCALER = 0;
assign VGA_DISABLE = 0;
`ifdef MISTER_FB
assign FB_FORCE_BLANK = 0;
`endif
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

wire signed [15:0] audio_l, audio_r;
wire signed [15:0] audio_l_dl, audio_r_dl;
// AY beeps mixed with the .dlv PCM, saturating.  The AY arrives biased by -12288, so gain is
// applied to the SWING and the bias re-applied.
wire [1:0]         beep_vol = status[19:18];
wire signed [17:0] ay_l_w   = {{2{audio_l[15]}}, audio_l};
wire signed [17:0] ay_r_w   = {{2{audio_r[15]}}, audio_r};
wire signed [17:0] ay_bias;                                 // M.A.C.H. 3's and Astron Belt's boards are centred on 0
wire signed [17:0] ay_l_ac  = ay_l_w + ay_bias;             // 0 .. 24480, silence = 0
wire signed [17:0] ay_r_ac  = ay_r_w + ay_bias;
wire signed [17:0] ay_l_g   = (beep_vol == 2'd0) ?  ay_l_ac                    - ay_bias :
                              (beep_vol == 2'd1) ? (ay_l_ac + (ay_l_ac >>> 1)) - ay_bias :
                              (beep_vol == 2'd2) ? (ay_l_ac <<< 1)             - ay_bias :
                                                   18'sd0;
wire signed [17:0] ay_r_g   = (beep_vol == 2'd0) ?  ay_r_ac                    - ay_bias :
                              (beep_vol == 2'd1) ? (ay_r_ac + (ay_r_ac >>> 1)) - ay_bias :
                              (beep_vol == 2'd2) ? (ay_r_ac <<< 1)             - ay_bias :
                                                   18'sd0;
wire signed [15:0] ay_l_s   = (ay_l_g >  18'sd32767) ?  16'sd32767 :
                              (ay_l_g < -18'sd32768) ? -16'sd32768 : ay_l_g[15:0];
wire signed [15:0] ay_r_s   = (ay_r_g >  18'sd32767) ?  16'sd32767 :
                              (ay_r_g < -18'sd32768) ? -16'sd32768 : ay_r_g[15:0];
// Beep Speaker (status[24:23]): Stereo, or the board sound folded to mono on one side only.
wire [1:0]         beep_spk = status[24:23];
wire signed [16:0] ay_sum   = ay_l_s + ay_r_s;
wire signed [15:0] ay_mono  = ay_sum[16:1];
wire signed [15:0] ay_l_o   = (beep_spk == 2'd0) ? ay_l_s : (beep_spk == 2'd1) ? ay_mono : 16'sd0;
wire signed [15:0] ay_r_o   = (beep_spk == 2'd0) ? ay_r_s : (beep_spk == 2'd2) ? ay_mono : 16'sd0;
wire signed [15:0] pcm_l_f, pcm_r_f;    // disc sound, faded by Astron Belt's board (below)
wire signed [16:0] mix_l = ay_l_o + pcm_l_f;
wire signed [16:0] mix_r = ay_r_o + pcm_r_f;
wire signed [15:0] sat_l = (mix_l >  17'sd32767) ?  16'sd32767 :
                           (mix_l < -17'sd32768) ? -16'sd32768 : mix_l[15:0];
wire signed [15:0] sat_r = (mix_r >  17'sd32767) ?  16'sd32767 :
                           (mix_r < -17'sd32768) ? -16'sd32768 : mix_r[15:0];
assign AUDIO_L = pause_cpu ? 16'd0 : sat_l;
assign AUDIO_R = pause_cpu ? 16'd0 : sat_r;
assign AUDIO_S = 1;   // signed
assign AUDIO_MIX = 0; // no mix, true stereo

assign LED_POWER = 0;
wire dbg_led;
wire dbg_led_dl;
// Driven in the Dragon's Lair II section below, where DL2 mirrors the controller
// board's D6/D7 Comm2 activity LEDs onto these two.
wire [1:0] led_disk_w;
wire       led_user_w;
assign LED_DISK  = led_disk_w;
assign LED_USER  = led_user_w;  // DL: ~0.6 Hz "core alive" heartbeat from DragonsLair_CPU.
                                // Cliff: the real PCB's test LED (port 0x6E on / 0x6F off).
assign BUTTONS = 0;


wire [1:0] ar = status[14:13];
// Menu settings whose places differ: both cores are public, so each keeps its own (see CONF_STR).
`ifdef CHD_VIDEO
wire [1:0] trainer_sel  = status[57:56];
wire       ld_fast_srch = status[30];
`else
wire [1:0] trainer_sel  = status[60:59];
wire       ld_fast_srch = 1'b0;
`endif
// Game identity, declared here because band_off below depends on it.
// Loaded from the MRA <rom index="1"> mod byte, in the always block further down.
reg [7:0] game_mod = 8'd0;
`ifdef BADLANDS_CORE
// The Badlands core: the original Badlands board (Konami, 6809 + LD-V1000, rtl/boards/badlands/) and no other game.
// Same source, built with the macro BADLANDS_CORE (docs/badlands_core.md). The other boards are constant 0 and drop out.
wire is_badl     = 1'b1;
wire is_spaceace = 1'b0,
     is_thayers = 1'b0, is_cliff = 1'b0, is_dl2 = 1'b0, is_gtg = 1'b0, is_sdq = 1'b0, is_mach3 = 1'b0, is_cobram3 = 1'b0, is_usvs = 1'b0, is_gpw = 1'b0, is_astron = 1'b0, is_singe = 1'b0, is_bega = 1'b0, is_rblast = 1'b0, is_esh = 1'b0, is_zang = 1'b0, is_istel = 1'b0;
`else
`ifdef CHD_VIDEO
wire is_badl     = (game_mod == 8'd14);  // Badlands (Konami): 6809 + LD-V1000, see rtl/boards/badlands/. The CHD core has room for it.
`else
// The main core. Badlands has its own since 2027-01: its board is the largest (1,700 ALMs) and made room for the monitor look.
wire is_badl     = 1'b0;
`endif
wire is_spaceace = (game_mod == 8'd1);
wire is_thayers  = (game_mod == 8'd2);
wire is_cliff    = (game_mod == 8'd3);   // Cliff Hanger: its own board, see rtl/cliff/
wire is_dl2      = (game_mod == 8'd4);   // Dragon's Lair II: 8088 board, see rtl/dlair2/
wire is_gtg      = (game_mod == 8'd5);   // Goal To Go: same PCB as Cliff Hanger
wire is_sdq      = (game_mod == 8'd6);   // Super Don Quix-ote: Z80 + LD-V1000, see rtl/superdon/
wire is_mach3    = (game_mod == 8'd7);   // M.A.C.H. 3: 8088 + PR-8210, see rtl/mach3/
wire is_cobram3  = (game_mod == 8'd8);   // Cobra Command, M.A.C.H. 3 conversion kit
wire is_usvs     = (game_mod == 8'd9);   // Us vs Them: same board again
wire is_gpw      = (game_mod == 8'd10);  // GP World (Sega): Z80 + LD-V1000, see rtl/gpworld/
wire is_astron   = (game_mod == 8'd11);  // Astron Belt (Sega, Pioneer board): see rtl/boards/astron/
wire is_singe    = (game_mod == 8'd12);  // Singe (American Laser Games): no game CPU, the RV32 runs the
                                         // game's Lua script and drives the disc directly (fw/singe/)
wire is_bega     = (game_mod == 8'd16);  // Bega's Battle (Data East): Road Blaster's board
wire is_rblast   = (game_mod == 8'd13) | is_bega;  // Road Blaster (Data East): see rtl/boards/roadblaster/
wire is_esh      = (game_mod == 8'd15);  // Esh's Aurunmilla (Funai): Z80 + LD-V1000, see rtl/boards/esh/
wire is_zang     = (game_mod == 8'd18);  // Inter Stellar: Zangus (Funai): Interstellar's board, more disc ROM
wire is_istel    = (game_mod == 8'd17) | is_zang;  // Interstellar (Funai): three Z80s + LD-V1000, see rtl/boards/interstellar/
`endif
// One Gottlieb/Mylstar rev-2 board runs all three; MAME's cobram3 config differs
// from g2laser only in sound-board mods.  Us vs Them reads a third button.
wire mach3_board = is_mach3 | is_cobram3 | is_usvs;
wire has_save    = is_cliff | is_gtg | is_sdq | mach3_board | is_gpw | is_singe | is_rblast | is_badl | is_esh;   // boards with a save file
// Cliff Hanger and Goal To Go are the same board; everything that gates the board
// or muxes its outputs keys on this, not on is_cliff.
wire cliff_board = is_cliff | is_gtg;

// One-hot board select. Exactly one bit is set, so exactly one board leaves reset
// and drives the shared outputs below. Dragon's Lair is DERIVED from the others
// rather than carrying an exclusion list, so adding a board cannot leave it
// running alongside the new one.
localparam BRD_DL = 0, BRD_CLIFF = 1, BRD_SDQ = 2, BRD_DL2 = 3, BRD_MACH3 = 4, BRD_GPW = 5, BRD_AST = 6,
           BRD_SINGE = 7, BRD_RB = 8, BRD_BL = 9, BRD_ESH = 10, BRD_IST = 11;
wire [11:0] brd_c;   // decoded from game_mod; registered into brd below
assign brd_c[BRD_SINGE] = is_singe;
`ifdef ENABLE_ALL_BOARDS
assign brd_c[BRD_CLIFF] = cliff_board;
assign brd_c[BRD_SDQ]   = is_sdq;
assign brd_c[BRD_DL2]   = is_dl2;
assign brd_c[BRD_MACH3] = mach3_board;
assign brd_c[BRD_GPW]   = is_gpw;
assign brd_c[BRD_AST]   = is_astron;
assign brd_c[BRD_RB]    = is_rblast;
assign brd_c[BRD_BL]    = is_badl;
assign brd_c[BRD_ESH]   = is_esh;
assign brd_c[BRD_IST]   = is_istel;
`else
assign brd_c[BRD_CLIFF] = 1'b0;
assign brd_c[BRD_SDQ]   = 1'b0;
assign brd_c[BRD_DL2]   = 1'b0;
assign brd_c[BRD_MACH3] = 1'b0;
assign brd_c[BRD_GPW]   = 1'b0;
assign brd_c[BRD_AST]   = 1'b0;
assign brd_c[BRD_RB]    = 1'b0;
assign brd_c[BRD_BL]    = 1'b0;
assign brd_c[BRD_ESH]   = 1'b0;
assign brd_c[BRD_IST]   = 1'b0;
`endif
assign brd_c[BRD_DL]    = ~|brd_c[11:1];

// Registered: game_mod only changes while a game loads, and every board mux keys on brd.
// Decoded combinationally it sat at the head of the disc player's frame-counter paths
// (game_mod -> ldp_0 input mux -> ldp_transport.curr_frame), the CLK_CORE limiter.
reg [11:0] brd = 12'h001;   // clocked by CLK_CORE, after its declaration
assign ay_bias = (brd[BRD_MACH3] | brd[BRD_AST]) ? 18'sd0 : 18'sd12288;

// ---- shared program ROM ----
// Every board used to carry its own 64K dpram: four copies, 256 M10K, of which
// at most one is ever addressed.  Pooling them frees ~192 M10K.  Each board now
// presents a 16-bit read address and takes the shared data back.
wire [15:0] dl_rom_a, dl_tr_rom_a, cl_rom_a, sd_rom_a, d2_rom_a, m3_rom_a, gp_rom_a, as_rom_a, rb_rom_a, bl_rom_a, es_rom_a, is_rom_a;
wire  [7:0] prog_q;
wire [15:0] prog_rd_a = brd[BRD_IST]   ? is_rom_a :
                        brd[BRD_ESH]   ? es_rom_a :
                        brd[BRD_BL]    ? bl_rom_a :
                        brd[BRD_RB]    ? rb_rom_a :
                        brd[BRD_AST]   ? as_rom_a :
                        brd[BRD_GPW]   ? gp_rom_a :
                        brd[BRD_MACH3] ? m3_rom_a :
                        brd[BRD_DL2]   ? d2_rom_a :
                        brd[BRD_CLIFF] ? cl_rom_a :
                        brd[BRD_SDQ]   ? sd_rom_a : dl_rom_a;
// Program bytes occupy a different slice of ioctl index 0 per game, so the write
// MUST be gated per board -- ungated, Super Don's char and PROM data would land
// on top of program space, and Mach 3's tile and sprite data would wrap round
// the 64K ROM and overwrite the program.  game_mod is latched from index 1,
// which every MRA places BEFORE index 0; reversing that order truncates the ROM.
wire [24:0] prog_limit = mach3_board ? 25'h0C000 : is_sdq ? 25'h04000 : is_gpw ? 25'h0C000 : 25'h10000;
// M.A.C.H. 3 family: 0A000 = sound ROM N1 (8K); 1E000 = sound ROM T3 (8K), which lands on E000.
wire        prog_we    = ioctl_wr & (ioctl_index == 8'd0) & ((ioctl_addr < prog_limit) | (mach3_board & (ioctl_addr[24:13] == 12'h00F)));
wire [15:0] prog_ab;                                        // second read port, for M.A.C.H. 3's sound CPUs
wire  [7:0] prog_qb;

// LED bar off -> the video gets the band's rows back (full screen).
// Cliff Hanger has no scoreboard at all: it draws lives and score through the
// TMS9928A overlay, so the band is meaningless there and is forced off.
// Dragon's Lair II has NO scoreboard: the original scored nothing, Daphne's
// lair2.cpp contains no scoreboard code at all (unlike lair.cpp) and MAME's
// dlair2.cpp instantiates no such device. Credits appear in the LDP-1450 text
// overlay when the game wants them seen. Turning the band off also returns its
// BAND_H rows to the picture and switches VIDEO_ARY back to 480.
// M.A.C.H. 3 / Cobra Command / Us vs Them draw score and lives through their own
// tile+sprite overlay genlocked onto the disc picture, so the band would only
// duplicate it and steal rows from the game's own display.
wire band_off = status[20] | cliff_board | is_dl2 | is_sdq | mach3_board | is_gpw | is_astron | is_singe | is_rblast | is_badl | is_esh | is_istel;
// Video Timing (menu entry status[58:57], see rtl/video/vid_timing_pick.sv):
//   2'd0 = HDMI 480p (59.94 Hz progressive, 27 MHz)
//   2'd1 = CRT 480i  (15.734 kHz interlaced fields w/ N64 half-line, pixrep)
//   2'd2 = CRT 240p  (15.734 kHz progressive 240p60 scanlines, pixrep)
wire [1:0] vid_timing_sel;
wire       crt_480i_mode  = (vid_timing_sel == 2'd1);
wire       crt_240p_mode  = (vid_timing_sel == 2'd2);
wire       crt_15k_mode   = crt_480i_mode | crt_240p_mode;
wire       crt_mode       = crt_240p_mode;
wire       flip           = status[11];   // 180 deg rotation for an inverted monitor, not a mirror

wire horz = 1'b1;   // DL/SA are horizontal-only

// Standard 4:3 display aspect ratio (led_band overlays cleanly onto the top of the active video window).
assign VIDEO_ARX = (!ar) ? 13'd4 : (13'(ar) - 13'd1);
assign VIDEO_ARY = (!ar) ? 13'd3 : 13'd0;

`include "build_id.v"
localparam CONF_STR = {
`ifdef CHD_VIDEO
	"LaserdiscCHD;;",
	"SC0,CHD,Load Disc (.chd);",
`else
	"LaserdiscGames;;",
	"SC0,TAR,Load Game (.tar);",
`endif
	"H1O9,Disc Side,Side 1,Side 2;",
	"H4O[42],Autosave Scores,On,Off;",
`ifdef CHD_VIDEO
	"H6O[57:56],Training (Arrows),Off,On,Active Only;",
	"-;",
	"DIP;",   // what the arcade operator could set: the board's own switches
	"P1,Video;",
	"P1O[59:58],Video Timing,Auto,HDMI 480p,CRT 480i,CRT 240p;",
`else
	"H6O[60:59],Training (Arrows),Off,On,Active Only;",
	"-;",
	"DIP;",   // what the arcade operator could set: the board's own switches
	"P1,Video;",
	"P1O[58:57],Video Timing,Auto,HDMI 480p,CRT 480i,CRT 240p;",
`endif
	"H5P1O[49:46],CRT H offset,0,+1,+2,+3,+4,+5,+6,+7,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H5P1O[53:50],CRT V offset,0,+1,+2,+3,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H5P1O[45:43],CRT scale,100%,98%,97%,95%,93%,92%,90%,88%;",
`ifndef CHD_VIDEO
	"P1O[63:62],Monitor Look,Off,Electrohome,Wells-Gardner;",
	"P1OA,Composite Effects,Off,On;",
`endif
	"P1ODE,Aspect Ratio,Original,Full screen,[ARC1],[ARC2];",
	"P1OK,LED Bar,On,Off;",
	"H6P1OV,External Scoreboard,Off,On;",   // operator hardware, docs/external_scoreboard.md
	"P1OB,Flip Screen,Off,On;",
	"P1OFH,Scanlines,None,25%,50%,75%;",
	"P2,Sound and Pause;",
	"P2OIJ,Beep Volume,Normal,Loud,Max,Off;",
	"P2ONO,Beep Speaker,Stereo,Left,Right;",
	"P2OP,Pause when OSD is open,On,Off;",
	"P2OQ,Dim video after 10s,On,Off;",
	// Everything that changes how game or player behave and that no cabinet had.  Defaults and their reasons: docs/menu_defaults.md
	"P3,Hacks (not original);",
`ifdef CHD_VIDEO
	"H8P3OS,Picture in Search,Black,Hold Last;",   // hidden while the LD-V1000 firmware itself switches the picture
`else
	"P3OS,Picture in Search,Black,Hold Last;",
`endif
	"P3OR,LD-V1000 Player,Firmware,HLE;",
`ifdef CHD_VIDEO
	"H8P3OU,Fast Search,Off,On;",   // only for players without their own program
`endif
	"P3O13,Seek Delay,0,1,2,3,4,5;",
`ifndef CHD_VIDEO
	"P3O57,Scene Run-On,Launcher,0,1,2,3,4,5;",
`endif
	"H6P3OM,Quick Start,On,Off;",   // on by default
	"H7P3O[61],Skip Name Entry,Off,On;",
	"H2P3O[40:39],Steering,Normal,Soft,Softer;",
	"H3P3O[41],Up/Down,Normal,Swapped;",
	// DIAG-REVERT-2026-10-15: new page, delete on revert. DPS step = 800 MHz VCO / 8 = 156 ps, 5 steps per entry.
	"P4,SDRAM Options;",
	"P4O[38:36],SDRAM Read Latch,Auto,Normal,Early,Late,Later;",
	"P4O[35:32],SDRAM Clk Phase,Auto,0.0ns,0.8ns,1.6ns,2.3ns,3.1ns,3.9ns,4.7ns,5.5ns,6.3ns,7.0ns,7.8ns,8.6ns,9.4ns,10.2ns,10.9ns;",
	"-;",
	"R0,Reset;",
	"J1,Button1,Button2,Button3,Button4,Coin,Start 1P,Start 2P,Pause;",
	"jn,A,B,X,Y,Select,Start,R,L;",
	"V,v",`BUILD_DATE
};

wire        forced_scandoubler, vga_scaler;
wire        ini_ok, ini_csync, ini_ypbpr, ini_sog;   // MiSTer.ini, for Video Timing "Auto"
wire [63:0] status_new;
wire        status_migrate;
wire  [1:0] buttons;
// DIAG-REVERT-2026-10-15: original below
// wire [31:0] status;
wire [63:0] status;   // DIAG: widened for the SDRAM options at O[38:32]
wire [10:0] ps2_key;

wire        hps_ioctl_download;
wire  [7:0] hps_ioctl_index;
wire        hps_ioctl_wr;
wire [24:0] hps_ioctl_addr;
wire  [7:0] hps_ioctl_dout;

wire        nv4_dl = hps_ioctl_download && hps_ioctl_index == 8'd4;   // the save file

wire        rv_ioctl_download;
wire  [7:0] rv_ioctl_index;
wire [24:0] rv_ioctl_addr;
wire  [7:0] rv_ioctl_dout;
wire        rv_ioctl_wr;
wire        rv_self_rst;

wire        rv_ioctl_sel   = rv_ioctl_download & ~hps_ioctl_download;
wire        ioctl_download = hps_ioctl_download | rv_ioctl_download;
wire  [7:0] ioctl_index    = rv_ioctl_sel ? rv_ioctl_index : hps_ioctl_index;
wire [24:0] ioctl_addr     = rv_ioctl_sel ? rv_ioctl_addr  : hps_ioctl_addr;
wire  [7:0] ioctl_dout     = rv_ioctl_sel ? rv_ioctl_dout  : hps_ioctl_dout;
wire        ioctl_wr       = rv_ioctl_sel ? rv_ioctl_wr    : hps_ioctl_wr;

wire        gpw_ioctl_wait;         // GP World sprite ROM -> DDR download stall
wire        d2_sd_ioctl_wait;       // DIAG-REVERT-2026-10-15: new, delete on revert. DL2 ROM -> SDRAM stall
wire        d2_cal_hold;            // DIAG-REVERT-2026-10-15: new, delete on revert. SDRAM phase sweep holds DL2
wire        ext_ioctl_wait = gpw_ioctl_wait | (brd[BRD_DL2] & d2_sd_ioctl_wait);
wire        ioctl_upload;
wire        ioctl_upload_req;
wire  [7:0] ioctl_din;

wire [15:0] joystick_0, joystick_1;
wire [15:0] joy_analog_0_hps;
reg  [15:0] joy_analog_0 = 16'd0;   // one clock late: it crosses the whole chip
                              // left stick / lightgun as analog: Y [15:8], X [7:0], -127..127
wire [15:0] joy_analog_r0;    // right stick, same format (GP World pedals)
wire [24:0] ps2_mouse;        // [24] toggles per packet, [7:0] status, [15:8] dX, [23:16] dY
wire [15:0] joy = joystick_0 | joystick_1;

wire [21:0] gamma_bus;
wire        direct_video;
wire        video_rotated = 1'b0;   // screen_rotate removed (ROT0) — video is never rotated

// Multi-slot hps_io SD block-mount interface (VDNUM=3: SC0=.m2v/.tar, SC1=.ogg, SC2=.dat)
wire  [2:0] sd_img_mounted;
wire [63:0] sd_img_size;
wire [31:0] sd_lba_arr[3];
wire  [5:0] sd_blk_cnt_arr[3];
wire  [2:0] sd_rd_bus;
wire  [2:0] sd_wr_bus = 3'b000;
wire  [2:0] sd_ack_bus;
wire  [8:0] sd_buff_addr;
wire  [7:0] sd_buff_dout;
wire  [7:0] sd_buff_din_arr[3];
wire        sd_buff_wr;
assign sd_buff_din_arr[0] = 8'd0;
assign sd_buff_din_arr[1] = 8'd0;
assign sd_buff_din_arr[2] = 8'd0;

hps_io #(.CONF_STR(CONF_STR), .VDNUM(3)) hps_io
(
	.clk_sys(CLK_CORE),   // was CLK_10M (Kangaroo leftover); core is single-clock now
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(gamma_bus),
	.direct_video(direct_video),
	.video_rotated(video_rotated),

	.forced_scandoubler(forced_scandoubler),
	.vga_scaler(vga_scaler),
	.ini_ok(ini_ok), .ini_csync(ini_csync), .ini_ypbpr(ini_ypbpr), .ini_sog(ini_sog),

	.buttons(buttons),
	.status(status),
	.status_in({64'd0, status_new}),
	.status_set(status_migrate),
	.status_menumask({ldp_0_ldv_fw, ~is_thayers, ~(brd[BRD_DL] & ~is_thayers), ~crt_15k_mode, ~has_save, ~is_cobram3, ~is_gpw, ~is_gtg, direct_video}),

	.ioctl_download(hps_ioctl_download),
	.ioctl_upload(ioctl_upload),
	.ioctl_upload_req(ioctl_upload_req),
	.ioctl_upload_index(8'd4),
	.ioctl_wr(hps_ioctl_wr),
	.ioctl_addr(hps_ioctl_addr),
	.ioctl_dout(hps_ioctl_dout),
	.ioctl_din(ioctl_din),
	.ioctl_index(hps_ioctl_index),
	// DIAG-REVERT-2026-10-15: original below
	// .ioctl_wait(gpw_ioctl_wait),
	.ioctl_wait(ext_ioctl_wait),   // DIAG: DL2 ROM bytes also land in SDRAM


	.joystick_0(joystick_0),
	.joystick_1(joystick_1),
	.joystick_l_analog_0(joy_analog_0_hps),
	.joystick_r_analog_0(joy_analog_r0),
	.ps2_mouse(ps2_mouse),
	.ps2_key(ps2_key),

	// SD block-mount slots 0..2 -> rv32_subsys (all CLK_CORE, no CDC)
	.img_mounted(sd_img_mounted),
	.img_readonly(),
	.img_size(sd_img_size),
	.sd_lba(sd_lba_arr),
	.sd_blk_cnt(sd_blk_cnt_arr),
	.sd_rd(sd_rd_bus),
	.sd_wr(sd_wr_bus),
	.sd_ack(sd_ack_bus),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din_arr),
	.sd_buff_wr(sd_buff_wr)
);

vid_timing_pick vid_timing_pick
(
	.clk(CLK_CORE), .status(status),
	.ini_ok(ini_ok), .composite_sync(ini_csync), .ypbpr(ini_ypbpr), .vga_sog(ini_sog),
	.forced_scandoubler(forced_scandoubler), .vga_scaler(vga_scaler), .direct_video(direct_video),
	.timing(vid_timing_sel), .status_new(status_new), .migrate(status_migrate)
);

////////////////////   CLOCKS   ///////////////////

// Core clock is 80 MHz.  Every clock-coupled constant DERIVES from CORE_CLK_HZ -- never
// re-hardcode a frequency: a too-wide literal in a narrow register truncates silently and lints
// clean.  100 MHz was rejected because it forces 45% vertical blanking and destabilises the scaler.
localparam [31:0] CORE_CLK_HZ = 32'd80_000_000;   // single source of truth for the core clock

// Deliberately frequency-agnostic: CORE_CLK_HZ is the one place the number appears.
wire CLK_CORE;                  // the core clock: CORE_CLK_HZ (80 MHz), = DDRAM_CLK = CLK_VIDEO
always @(posedge CLK_CORE) joy_analog_0 <= joy_analog_0_hps;
always @(posedge CLK_CORE) brd <= brd_c;   // board select, registered (see brd above)
wire CLK_100M;                  // PLL outclk_1, 100 MHz. Was an unused 10 MHz Kangaroo leftover;
                                // retargeted for MCL86's CORE_CLK_INT, which the MCL86 datasheet
                                // says must be 100 MHz for its timing to track a real 8088.
                                // VCO stays at 800 MHz; only the C1 divider changed (80 -> 8).
wire locked;

// DIAG-REVERT-2026-10-15: original block below
// pll pll
// (
//     .refclk(CLK_50M),
//     .rst(0),
//     .outclk_0(CLK_CORE),
//     .outclk_1(CLK_100M),
//     .locked(locked)
// );
// DIAG: outclk_1 is now CLK_SDRAM (80 MHz, copy of C0) and the PLL's reconfig port drives its phase.
wire        CLK_SDRAM;
wire        CLK_RV;
wire [63:0] reconfig_to_pll;
wire [63:0] reconfig_from_pll;
wire        cfg_waitrequest;
wire        cfg_write;
wire  [5:0] cfg_address;
wire [31:0] cfg_data;

pll pll
(
    .refclk(CLK_50M),
    .rst(0),
    .outclk_0(CLK_CORE),
    .outclk_1(CLK_SDRAM),
    .outclk_2(CLK_RV),
    .reconfig_to_pll(reconfig_to_pll),
    .reconfig_from_pll(reconfig_from_pll),
    .locked(locked)
);

pll_cfg pll_cfg
(
    .mgmt_clk(CLK_50M),
    .mgmt_reset(0),
    .mgmt_waitrequest(cfg_waitrequest),
    .mgmt_read(0),
    .mgmt_readdata(),
    // writes come from sdram_phase_ctl
    .mgmt_write(cfg_write),
    .mgmt_address(cfg_address),
    .mgmt_writedata(cfg_data),
    .reconfig_to_pll(reconfig_to_pll),
    .reconfig_from_pll(reconfig_from_pll)
);

// SDRAM clock phase. One DPS step = VCO/8 = 156 ps (800 MHz VCO), 80 per 80 MHz period;
// manual OSD entries are 5 steps. Auto: dl2_sdram sweeps all 80 after a DL2 load and parks mid-window.
wire       ph_auto = (status[35:32] == 4'd0);
wire [6:0] cal_ph;
wire       cal_tgl, ph_ack_tgl;

sdram_phase_ctl #(.CNT_SEL(5'd1), .MAN_STEP(7'd5)) phase_ctl
(
    .clk(CLK_50M),
    .sel(status[35:32]),
    .cal_val(cal_ph),
    .cal_tgl(cal_tgl),
    .ack_tgl(ph_ack_tgl),
    .cfg_waitrequest(cfg_waitrequest),
    .cfg_write(cfg_write),
    .cfg_address(cfg_address),
    .cfg_data(cfg_data)
);

// Phase moved: ack the calibrator and re-measure the read latch.
reg  [2:0] ph_ack_s = 3'd0;
always @(posedge CLK_CORE) ph_ack_s <= {ph_ack_s[1:0], ph_ack_tgl};
wire       sdr_recal = ph_ack_s[2] ^ ph_ack_s[1];

// SDRAM_CLK: same inverted DDR output as sdram.sv's, on the phase-steppable CLK_SDRAM.
altddio_out
#(
    .extend_oe_disable("OFF"),
    .intended_device_family("Cyclone V"),
    .invert_output("OFF"),
    .lpm_hint("UNUSED"),
    .lpm_type("altddio_out"),
    .oe_reg("UNREGISTERED"),
    .power_up_high("OFF"),
    .width(1)
)
sdramclk_ddr
(
    .datain_h(1'b0),
    .datain_l(1'b1),
    .outclock(CLK_SDRAM),
    .dataout(SDRAM_CLK),
    .aclr(1'b0),
    .aset(1'b0),
    .oe(1'b1),
    .outclocken(1'b1),
    .sclr(1'b0),
    .sset(1'b0)
);

// MPEG-2 Video / Memory / Compute PLL (50 MHz -> 27 MHz dot_clk, 90 MHz clk_mem, 81 MHz clk_dec)
wire clk_vid_27;
wire clk_mem_90;
wire clk_dec_81;
wire mpeg_pll_locked;

sys_pll sys_pll
(
    .refclk   (CLK_50M),
    .rst      (1'b0),
    .outclk_0 (clk_vid_27),
    .outclk_1 (clk_mem_90),
    .outclk_2 (),
    .outclk_3 (clk_dec_81),
    .locked   (mpeg_pll_locked)
);

assign CLK_VIDEO = clk_vid_27;   // 27 MHz video dot clock

// LD-V1000 model (status[27]: 0 = real firmware, 1 = HLE).  ldp_top samples it in reset, so a change on
// the OSD resets the game (~0.8 ms) and the new model is the one running -- no manual reset needed.
reg        ldv_hle_q = 1'b0;
reg [15:0] ldv_model_rst_cnt = 16'd0;
reg        ldv_model_rst = 1'b0;    // registered: the reset reaches the whole core
always @(posedge CLK_CORE) begin
    ldv_hle_q <= status[27];
    if (ldv_hle_q != status[27])        ldv_model_rst_cnt <= 16'hFFFF;
    else if (ldv_model_rst_cnt != 16'd0) ldv_model_rst_cnt <= ldv_model_rst_cnt - 16'd1;
    ldv_model_rst <= (ldv_model_rst_cnt != 16'd0);
end

reg         es_test_rst = 1'b0;   // Esh's Aurunmilla: restart into the operator menu, driven below
wire rv32_reset = RESET | status[0] | buttons[1] | hps_ioctl_download | ldv_model_rst | rv_self_rst | es_test_rst;
wire reset      = rv32_reset | rv_ioctl_download;

///////////////////         Keyboard           //////////////////

reg btn_up       = 0;
reg btn_down     = 0;
reg btn_left     = 0;
reg btn_right    = 0;
reg btn_fire     = 0;
reg btn_fire2    = 0;
reg btn_coin1    = 0;
reg btn_coin2    = 0;
reg btn_1p_start = 0;
reg btn_2p_start = 0;
reg btn_pause    = 0;
reg btn_service  = 0;

// 2026-10-18: was inverted -- hps_io sets ps2_key[9] = 1 while held, so every key latched ON at release.
// wire pressed = ~ps2_key[9];
wire pressed = ps2_key[9];
wire [7:0] code = ps2_key[7:0];
always @(posedge CLK_CORE) begin
	reg old_state;
	old_state <= ps2_key[10];
	if(old_state != ps2_key[10]) begin
		case(code)
			// Thayer's uses 1, 2 and P as panel keys, so those three bindings are
			// gated off for it.  Coin (5/6) and service (9) do not collide, and the
			// real Thayer's panel has no start button -- you press a key.
			'h16: if (!is_thayers) btn_1p_start <= pressed; // 1 = Player 1 Start
			'h1E: if (!is_thayers) btn_2p_start <= pressed; // 2 = Player 2 Start
			'h2E: btn_coin1    <= pressed; // 5 = Coin Input 1
			'h36: btn_coin2    <= pressed; // 6 = Coin Input 2
			'h4D: if (!is_thayers) btn_pause <= pressed; // P = Pause
			'h46: btn_service  <= pressed; // 9 = Test Advance

			'h75: btn_up       <= pressed; // up         = Up
			'h72: btn_down     <= pressed; // down       = Down
			'h6B: btn_left     <= pressed; // left       = Left
			'h74: btn_right    <= pressed; // right      = Right
			'h14: btn_fire     <= pressed; // ctrl       = Draw Slow
			'h12: btn_fire2    <= pressed; // left shift = Draw Fast
		endcase 
	end
end

//------------------------------------------------------------------------------
// Thayer's Quest 40-key panel -> real USB keyboard.
// The panel is 10 rows x 4 bits scanned serially by the COP421 (see
// rtl/Thayers_COP.sv).  Index = row*4 + bit, active HIGH.
// Dual-mapped keys follow the panel legends: 1/Clear, 3/Enter, 4/Space.
//------------------------------------------------------------------------------
reg [39:0] tq_keys = 40'd0;
always @(posedge CLK_CORE) begin
	reg tq_old;
	tq_old <= ps2_key[10];
	if (tq_old != ps2_key[10]) begin
		case (code)
			'h05: tq_keys[0]  <= pressed;  // F1  Yes
			'h15: tq_keys[1]  <= pressed;  // Q
			'h16: tq_keys[2]  <= pressed;  // 1   / Clear
			'h66: tq_keys[2]  <= pressed;  // Backspace -> Clear
			'h1E: tq_keys[3]  <= pressed;  // 2

			'h06: tq_keys[4]  <= pressed;  // F2  Items
			'h1D: tq_keys[5]  <= pressed;  // W   Amulet
			'h1C: tq_keys[6]  <= pressed;  // A
			'h1A: tq_keys[7]  <= pressed;  // Z   Spell of Release

			'h04: tq_keys[8]  <= pressed;  // F3  Drop Item
			'h24: tq_keys[9]  <= pressed;  // E   Black Mace
			'h1B: tq_keys[10] <= pressed;  // S   Dagger
			'h22: tq_keys[11] <= pressed;  // X   Scepter

			'h0C: tq_keys[12] <= pressed;  // F4  Give Score
			'h2D: tq_keys[13] <= pressed;  // R   Blood Sword
			'h23: tq_keys[14] <= pressed;  // D   Great Circlet
			'h21: tq_keys[15] <= pressed;  // C   Spell of Seeing

			'h03: tq_keys[16] <= pressed;  // F5  Replay
			'h2C: tq_keys[17] <= pressed;  // T   Chalice
			'h2B: tq_keys[18] <= pressed;  // F   Hunting Horn
			'h2A: tq_keys[19] <= pressed;  // V   Shield

			'h0B: tq_keys[20] <= pressed;  // F6  Combine Action
			'h35: tq_keys[21] <= pressed;  // Y   Coins
			'h34: tq_keys[22] <= pressed;  // G   Long Bow
			'h32: tq_keys[23] <= pressed;  // B   Silver Wheat

			'h83: tq_keys[24] <= pressed;  // F7  Save Game
			'h3C: tq_keys[25] <= pressed;  // U   Cold Fire
			'h33: tq_keys[26] <= pressed;  // H   Medallion
			'h31: tq_keys[27] <= pressed;  // N   Staff

			'h0A: tq_keys[28] <= pressed;  // F8  Update
			'h43: tq_keys[29] <= pressed;  // I   Crown
			'h3B: tq_keys[30] <= pressed;  // J   Onyx Seal
			'h3A: tq_keys[31] <= pressed;  // M   Spell of Understanding

			'h01: tq_keys[32] <= pressed;  // F9  Hint
			'h44: tq_keys[33] <= pressed;  // O   Crystal
			'h42: tq_keys[34] <= pressed;  // K   Orb of Quoid
			'h25: tq_keys[35] <= pressed;  // 4   / Space
			'h29: tq_keys[35] <= pressed;  // Spacebar -> 4/Space

			'h09: tq_keys[36] <= pressed;  // F10 No
			'h4D: tq_keys[37] <= pressed;  // P
			'h4B: tq_keys[38] <= pressed;  // L
			'h26: tq_keys[39] <= pressed;  // 3   / Enter
			'h5A: tq_keys[39] <= pressed;  // Enter -> 3/Enter
		endcase
	end
end

// Pad -> panel, as the MRA names them: A,B,X,Y = Choice 1-4 (same keys as keyboard 1-4),
// Start 1P / 2P slots = Items (F2) / Drop Item (F3).  Thayer's reads no other pad bit.
wire [39:0] tq_pad = {joystick_0[6], 3'b000, joystick_0[7], 26'd0,     // [39] 3/Enter, [35] 4/Space
                      joystick_0[10], 3'b000, joystick_0[9],           // [8] Drop Item, [4] Items
                      joystick_0[5], joystick_0[4], 2'b00};            // [3] 2, [2] 1/Clear

//////////////////  Arcade Buttons/Interfaces   ///////////////////////////

// Dragon's Lair / Space Ace: 4-way joystick + one action button (SWORD).
//Player 1
wire m_up1      = btn_up        | joystick_0[3];
wire m_down1    = btn_down      | joystick_0[2];
wire m_left1    = btn_left      | joystick_0[1];
wire m_right1   = btn_right     | joystick_0[0];
wire m_action1  = btn_fire      | joystick_0[4];
// Space Ace's skill-level daughter board on port $C008, active-low via p1_bus = ~p1.
// MRA button order (Fire,Cadet,Captain,SpaceAce) = joystick_0[4..7].  DL never reads these bits.
wire m_skill1   = joystick_0[5];   // Cadet      -> p1[5]
wire m_skill2   = joystick_0[6];   // Captain    -> p1[6]
wire m_skill3   = joystick_0[7];   // Space Ace  -> p1[7]

//Start/Coin
wire m_start1   = btn_1p_start  | joystick_0[9];
wire m_start2   = btn_2p_start  | joystick_0[10];
wire m_coin1    = btn_coin1     | joystick_0[8];
wire m_coin2    = btn_coin2     | joystick_1[8];
wire m_pause    = btn_pause     | joystick_0[11];
// DL2 service switch: keyboard 9, or pad button 4 (Y). Daphne lair2.cpp
// SWITCH_SERVICE clears bit 7 of banks[0], i.e. port 0x201 bit 7, active low.
// Without it service mode is unreachable and the EEPROM cannot be initialised.
wire m_service  = btn_service   | joystick_0[7];

// Esh's Aurunmilla reads its TEST switch at power-on only, and its settings are behind it. Holding Test Menu for two seconds
// resets the core and keeps the switch on until the program has run for two seconds.
localparam [27:0] ES_2S = CORE_CLK_HZ[26:0] * 2;
reg  [27:0] es_hold = 28'd0, es_run = 28'd0;
reg         es_test_l = 1'b0;
always @(posedge CLK_CORE) begin
	es_test_rst <= 1'b0;
	if (!brd[BRD_ESH] || !m_service) es_hold <= 28'd0;
	else if (es_hold != ES_2S + 28'd1023) begin
		es_hold     <= es_hold + 28'd1;
		es_test_rst <= (es_hold >= ES_2S);
	end
	if (reset) es_run <= 28'd0; else if (es_run != ES_2S) es_run <= es_run + 28'd1;
	if (es_test_rst) es_test_l <= 1'b1;
	else if (!brd[BRD_ESH] || (!reset && es_run == ES_2S)) es_test_l <= 1'b0;
end

// PAUSE SYSTEM (operates in CLK_CORE for CPU pause; video compositing runs on clk_vid_27 below)
wire pause_cpu;
wire [23:0] rgb_out;
pause #(8,8,8,CORE_CLK_HZ/32'd1_000_000) pause
(
	.*,
	.clk_sys(CLK_CORE),
	.user_button(m_pause),
	.pause_request(1'b0),
	.options(~status[26:25]),
	.r(8'd0), .g(8'd0), .b(8'd0)
);

///////////////                 Video                  ////////////////

// ---- MPEG-2 + Overlay Compositing Declarations ----
wire [63:0] led_digits_flat;
wire [63:0] led_digits_dl;
wire        rr_ce_pix, rr_vblank;
wire [15:0] rr_hpos, rr_vpos;
wire        led_lit;

// Cliff Hanger's TMS9928A overlay: score, lives, and the "ACTION" gameplay cue.
wire  [3:0] cliff_ovl_color;
wire        cliff_ovl_opaque;
wire        d2_txt_lit;
wire [23:0] sdq_ovl_rgb;
wire        sdq_ovl_opaque;
wire [23:0] gpw_ovl_rgb;
wire        gpw_ovl_opaque;
wire [23:0] ast_ovl_rgb;
wire        ast_ovl_opaque;
wire [23:0] rb_ovl_rgb;
wire        rb_ovl_opaque;
wire [23:0] bl_ovl_rgb;
wire        bl_ovl_opaque;
wire [23:0] es_ovl_rgb;
wire        es_ovl_opaque;
wire [23:0] is_ovl_rgb;
wire        is_ovl_opaque;
wire [23:0] m3_ovl_rgb;
wire        m3_ovl_opaque;

function [23:0] tms_rgb(input [3:0] c);
    case (c)
        4'd0:  tms_rgb = 24'h000000;
        4'd1:  tms_rgb = 24'h000000;
        4'd2:  tms_rgb = 24'h21C842;
        4'd3:  tms_rgb = 24'h5EDC78;
        4'd4:  tms_rgb = 24'h5455ED;
        4'd5:  tms_rgb = 24'h7D76FC;
        4'd6:  tms_rgb = 24'hD4524D;
        4'd7:  tms_rgb = 24'h42EBF5;
        4'd8:  tms_rgb = 24'hFC5554;
        4'd9:  tms_rgb = 24'hFF7978;
        4'd10: tms_rgb = 24'hD4C154;
        4'd11: tms_rgb = 24'hE6CE80;
        4'd12: tms_rgb = 24'h21B03B;
        4'd13: tms_rgb = 24'hC95BBA;
        4'd14: tms_rgb = 24'hCCCCCC;
        default: tms_rgb = 24'hFFFFFF;
    endcase
endfunction
wire [23:0] ovl_rgb = tms_rgb(cliff_ovl_color);

// Seek-hold state (driven in seek-hold block below, declared here for boards & compositor)
reg         fb_seek_hold;
reg         seek_was_play;
reg         seek_is_seg;
reg         seek_black;
wire        seek_pause   = seek_is_seg;

// CLK_CORE virtual scanline coordinates driven by ovl_line_cdc
wire [15:0] ovl_sx;
wire [15:0] ovl_sy;
wire [15:0] ovl_sy_nx;
wire [15:0] ovl_vrel, ovl_y192;
wire        ovl_y_in;
wire        ovl_crt_240p;

wire        d2_lit_g     = d2_txt_lit       & brd[BRD_DL2];
wire        cliff_op_g   = cliff_ovl_opaque & brd[BRD_CLIFF];
wire        sdq_op_g     = sdq_ovl_opaque   & brd[BRD_SDQ];
wire        m3_op_g      = m3_ovl_opaque    & brd[BRD_MACH3];
wire        gpw_op_g     = gpw_ovl_opaque   & brd[BRD_GPW];
wire        ast_op_g     = ast_ovl_opaque   & brd[BRD_AST];
wire        rb_op_g      = rb_ovl_opaque    & brd[BRD_RB];
wire        bl_op_g      = bl_ovl_opaque    & brd[BRD_BL];
wire        es_op_g      = es_ovl_opaque    & brd[BRD_ESH];
wire        is_op_g      = is_ovl_opaque    & brd[BRD_IST];
wire [23:0] singe_ovl_rgb;     // Singe overlay plane, scanned by rv32_subsys (singe_overlay.sv)
wire        singe_ovl_opaque;
wire        sg_op_g      = singe_ovl_opaque & brd[BRD_SINGE];
wire [23:0] ovl_bus_rgb    = sg_op_g ? singe_ovl_rgb : rb_op_g ? rb_ovl_rgb : bl_op_g ? bl_ovl_rgb : es_op_g ? es_ovl_rgb : is_op_g ? is_ovl_rgb :
                             d2_lit_g ? 24'hFFFFFF : sdq_op_g ? sdq_ovl_rgb : gpw_op_g ? gpw_ovl_rgb :
                             ast_op_g ? ast_ovl_rgb : m3_op_g  ? m3_ovl_rgb : ovl_rgb;
wire        ovl_bus_opaque = d2_lit_g | cliff_op_g | sdq_op_g | m3_op_g | gpw_op_g | ast_op_g | sg_op_g | rb_op_g | bl_op_g | es_op_g | is_op_g;

// DIP switches arrive from the OSD (or self-contained .tar via RV32) on ioctl index 254.
// dsw[7:0] = DSW1 (AY port A), dsw[15:8] = DSW2 (AY port B).
// hps_dip_valid tracks whether MiSTer Main / OSD has written DIPs for the active game_mod so
// RV32 preserves user OSD DIPs when launching via .mra, but loads rom/dip.bin on direct .tar
// load or live game switch.
reg [7:0] dip_sw[8] = '{8'h00,8'h00,8'h00,8'h00,8'h00,8'h00,8'h00,8'h00};
reg       hps_dip_valid = 1'b0;
reg       mra_prog      = 1'b0;
always @(posedge CLK_CORE) begin
	if (ioctl_wr && (ioctl_index == 8'd254) && !ioctl_addr[24:3])
		dip_sw[ioctl_addr[2:0]] <= ioctl_dout;
	if (hps_ioctl_wr && (hps_ioctl_index == 8'd254))
		hps_dip_valid <= 1'b1;
	else if (rv_ioctl_sel && rv_ioctl_wr && (rv_ioctl_index == 8'd1) && (rv_ioctl_addr == 25'd0) && (rv_ioctl_dout != game_mod))
		hps_dip_valid <= 1'b0;
	// Launcher's own program: MRA index 1, byte 2 bit 3 tells RV32 to keep the MRA's ROMs and skip the ones in the .tar.
	// Cleared when a .tar of another game streams its own index 1.
	if (ioctl_wr && (ioctl_index == 8'd1)) begin
		if (ioctl_addr == 25'd0) mra_prog <= 1'b0;
		if (ioctl_addr == 25'd2) mra_prog <= ioctl_dout[3] & ~rv_ioctl_sel;
	end
end
wire [15:0] dsw = {dip_sw[1], dip_sw[0]};

// MRA <rom index="1"> mod byte: absent (Dragon's Lair) => 0, Space Ace's MRA writes 01.
// This is the ONLY thing that enables the skill field on the LED band.
// MRA index 1, byte 1: post-seek tail drain length (film ticks).
// 0 = instant flush (old behaviour), 5 ≈ 208 ms ≈ 5 film frames.
// Write the desired value in the MRA <rom index="1"> as the second byte.
reg [3:0] post_seek_frames_r = 4'd0;
// MRA index 1, byte 2: LD player override, 0 = DIP decides, 1 = LD-V1000, 2 = PR-7820.
// Cleared at byte 0 so an MRA without byte 2 never inherits the previous game's override.
reg [1:0] ld_player_r = 2'd0;
// Byte 2 bit 2: run the LD-V1000 HLE instead of its real firmware, whatever the OSD says (GP World).
reg       ldv_hle_mra = 1'b0;
// MRA index 1, bytes 3..4: disc frame the standalone .m2v starts at, little-endian -- the number in
// Daphne's framefile. Valid only when byte 4 arrives; cleared at byte 0 like ld_player_r. Absent, the
// firmware uses its per-game default (Dragon's Lair 150, others 0).
reg [15:0] leader_ovr_r = 16'd0;
reg        leader_ovr_v = 1'b0;
// MRA index 1, byte 5: stop tail (film ticks the picture runs on after PLAY->STOP), Dragon's Lair
// and Space Ace only. Absent => 4. Cleared at byte 0 like the others.
reg  [3:0] stop_tail_r  = 4'd0;
reg        stop_tail_v  = 1'b0;
`ifdef CHD_VIDEO
wire [3:0] stop_tail_eff = 4'd0;
wire [2:0] seg_tail_sel  = status[7:5];
wire [3:0] post_seek_eff = 4'd0;
`else
wire [3:0] stop_tail_eff = (brd[BRD_DL] & (game_mod == 8'd0 | is_spaceace)) ?
                           (stop_tail_v ? stop_tail_r : 4'd4) : 4'd0;
// Segment Tail (status[7:5]) lets the player override that per-config without editing the MRA.
// The framework owns status[], so the MRA value cannot be pushed into it as a power-on default --
// instead selection 0 MEANS "use the MRA byte", and 1-6 are explicit overrides of 0-5.  status[]
// powers up at 0, so a fresh config and every existing one keep the MRA value exactly as today.
wire [2:0] seg_tail_sel  = status[7:5];
wire [3:0] post_seek_eff = (seg_tail_sel == 3'd0) ? post_seek_frames_r
                                                  : {1'b0, seg_tail_sel - 3'd1};
`endif
always @(posedge CLK_CORE) begin
    if (ioctl_wr && (ioctl_index == 8'd1)) begin
        if (ioctl_addr == 25'd0) game_mod          <= ioctl_dout;
        if (ioctl_addr == 25'd0) ld_player_r       <= 2'd0;
        if (ioctl_addr == 25'd2) ld_player_r       <= ioctl_dout[1:0];
        if (ioctl_addr == 25'd0) ldv_hle_mra       <= 1'b0;
        if (ioctl_addr == 25'd2) ldv_hle_mra       <= ioctl_dout[2];
        if (ioctl_addr == 25'd1) post_seek_frames_r <= ioctl_dout[3:0];
        if (ioctl_addr == 25'd0) leader_ovr_v       <= 1'b0;
        if (ioctl_addr == 25'd3) leader_ovr_r[7:0]  <= ioctl_dout;
        if (ioctl_addr == 25'd4) begin leader_ovr_r[15:8] <= ioctl_dout; leader_ovr_v <= 1'b1; end
        if (ioctl_addr == 25'd0) stop_tail_v        <= 1'b0;
        if (ioctl_addr == 25'd5) begin stop_tail_r <= ioctl_dout[3:0]; stop_tail_v <= 1'b1; end
    end
end
// Cliff reads five DIP banks through port 0x62; the OSD already delivers eight bytes.
wire [39:0] dsw40 = {dip_sw[4], dip_sw[3], dip_sw[2], dip_sw[1], dip_sw[0]};
wire [1:0] skill_level;   // from DragonsLair_CPU's scoreboard snoop
wire [1:0] skill_dl;
wire [4:0] trainer_act_dl, trainer_pre_dl;
wire [16:0] ld_frame_dl;
wire        seek_pulse_dl, play_end_dl, ld_playing_dl;
wire game_run = ~reset;

wire [16:0] ld_curr_frame_top;   // LD disc frame from DragonsLair -> dlv_streamer

// ---- Seek hold ----
// A real LD player stalls visibly while the head moves and the games were built around it, so hold
// both streams on a seek, refill, then release together.  Release needs SEEK_PRIME post-seek frames
// decoded AND the audio ring primed.
wire       fb_seek_pulse;      // = the Z80's CMD_SEARCH, straight from the LDV1000
// 1-cycle pulse when playback STOPS (any mechanism).  Mirrors fb_seek_edge, for the END of a
// segment instead of the start.
wire       fb_play_end;
reg        fb_seek_q;          // edge-detect the arm. Belt-and-braces --
wire       fb_seek_edge = fb_seek_pulse & ~fb_seek_q;   // if the source ever stuck HIGH, a
                               // LEVEL-triggered arm would re-arm every cycle and the hold could
                               // never release (FSM-model-proven). An EDGE can only arm once.
wire       fb_aud_primed;      // from dlv_streamer (ring >= SEEK_FILL)

wire        ld_playing_top;      // LD mode==PLAY from DragonsLair -> dlv_streamer
wire        disc_2997_w;         // .dlv encode rate from the header -> LD transports
wire [16:0] ld_leader_w;         // .dlv header@28 -> transport park position

/////////////////////////////  Shared CPU / sound chip pool  /////////////////////////////
// Only one board runs at a time (brd[] is one-hot), so every CPU, sound chip, the laserdisc
// player and the large RAMs exist ONCE here and the running board drives them over its bus
// ports (rtl/chip_pool_pkg.sv). Inactive boards are held in reset as before.

// z80w_0: Dragon's Lair / Space Ace / Thayer's, Cliff Hanger / Goal To Go, Super Don, GP World, Astron Belt, Esh's Aurunmilla
chip_pool_pkg::z80w_i_t dl_z80w_0_i, cl_z80w_0_i, sd_z80w_0_i, gp_z80w_0_i, as_z80w_0_i, es_z80w_0_i, is_z80w_0_i, z80w_0_i;
chip_pool_pkg::z80w_o_t z80w_0_o;
assign z80w_0_i = brd[BRD_IST] ? is_z80w_0_i : brd[BRD_ESH] ? es_z80w_0_i : brd[BRD_AST] ? as_z80w_0_i : brd[BRD_GPW] ? gp_z80w_0_i : brd[BRD_SDQ] ? sd_z80w_0_i :
                  brd[BRD_CLIFF] ? cl_z80w_0_i : dl_z80w_0_i;

wire [15:0] z80w_0_a;
wire  [7:0] z80w_0_do;
wire        z80w_0_m1_n, z80w_0_mreq_n, z80w_0_iorq_n, z80w_0_rd_n, z80w_0_wr_n, z80w_0_rfsh_n;

T80s #(.Mode(0), .T2Write(1), .IOWait(1)) z80w_0
(
    .RESET_n(game_run), .CLK(CLK_CORE), .CEN(z80w_0_i.ce), .WAIT_n(z80w_0_i.wait_n), .INT_n(z80w_0_i.int_n),
    .NMI_n(z80w_0_i.nmi_n), .BUSRQ_n(1'b1),
    .M1_n(z80w_0_m1_n), .MREQ_n(z80w_0_mreq_n), .IORQ_n(z80w_0_iorq_n), .RD_n(z80w_0_rd_n), .WR_n(z80w_0_wr_n),
    .RFSH_n(z80w_0_rfsh_n), .HALT_n(), .BUSAK_n(), .A(z80w_0_a), .DI(z80w_0_i.di), .DO(z80w_0_do)
);

assign z80w_0_o.a = z80w_0_a;           assign z80w_0_o.dout = z80w_0_do;
assign z80w_0_o.m1_n = z80w_0_m1_n;     assign z80w_0_o.mreq_n = z80w_0_mreq_n; assign z80w_0_o.iorq_n = z80w_0_iorq_n;
assign z80w_0_o.rd_n = z80w_0_rd_n;     assign z80w_0_o.wr_n = z80w_0_wr_n;     assign z80w_0_o.rfsh_n = z80w_0_rfsh_n;

`ifdef ENABLE_ALL_BOARDS
// mcl88_0: the 8088 of Dragon's Lair II and of M.A.C.H. 3 / Cobra Command / Us vs Them. A board that is not running sees an
// idle bus.
chip_pool_pkg::mcl88_i_t d2_mcl88_0_i, m3_mcl88_0_i, mcl88_0_i;
chip_pool_pkg::mcl88_o_t mcl88_0_o, d2_mcl88_0_o, m3_mcl88_0_o;
localparam chip_pool_pkg::mcl88_o_t MCL88_IDLE = '{lock_n: 1'b1, ad_oe: 1'b0, ad_out: 20'd0, s6_3_mux: 1'b0, s2_s0: 3'b111};
assign mcl88_0_i = brd[BRD_MACH3] ? m3_mcl88_0_i : d2_mcl88_0_i;
assign d2_mcl88_0_o = brd[BRD_DL2]   ? mcl88_0_o : MCL88_IDLE;
assign m3_mcl88_0_o = brd[BRD_MACH3] ? mcl88_0_o : MCL88_IDLE;
mcl88 mcl88_0 (.core_clk(CLK_CORE), .fast(~brd[BRD_MACH3]), .i(mcl88_0_i), .o(mcl88_0_o));
`endif

// ay_0: Dragon's Lair / Space Ace / Thayer's, Road Blaster chip 1, M.A.C.H. 3 chip H4 (jt49_bus, COMP 3'b010)
chip_pool_pkg::ay_i_t dl_ay_0_i, rb_ay_0_i, m3_ay_0_i, ay_0_i;
chip_pool_pkg::ay_o_t ay_0_o;
assign ay_0_i = brd[BRD_RB] ? rb_ay_0_i : brd[BRD_MACH3] ? m3_ay_0_i : dl_ay_0_i;

wire [7:0] ay_0_dout, ay_0_a, ay_0_b, ay_0_c, ay_0_iob;
wire [9:0] ay_0_snd;

jt49_bus #(.COMP(3'b010)) ay_0
(
    .rst_n(game_run), .clk(CLK_CORE), .clk_en(ay_0_i.ce), .bdir(ay_0_i.bdir), .bc1(ay_0_i.bc1), .din(ay_0_i.din),
    .sel(1'b1), .dout(ay_0_dout), .sound(ay_0_snd), .A(ay_0_a), .B(ay_0_b), .C(ay_0_c), .sample(),
    .IOA_in(ay_0_i.ioa_in), .IOA_out(), .IOB_in(ay_0_i.iob_in), .IOB_out(ay_0_iob)
);

assign ay_0_o.dout = ay_0_dout;  assign ay_0_o.a = ay_0_a;  assign ay_0_o.b = ay_0_b;  assign ay_0_o.c = ay_0_c;
assign ay_0_o.iob_out = ay_0_iob;  assign ay_0_o.sound = ay_0_snd;

`ifdef ENABLE_ALL_BOARDS
// jt49_0: Dragon's Lair II move beep, Road Blaster chip 2, M.A.C.H. 3 chip K4 (jt49 register core, COMP 3'b010)
chip_pool_pkg::jt49_i_t d2_jt49_0_i, rb_jt49_0_i, m3_jt49_0_i, jt49_0_i;
chip_pool_pkg::jt49_o_t jt49_0_o;
assign jt49_0_i = brd[BRD_RB] ? rb_jt49_0_i : brd[BRD_MACH3] ? m3_jt49_0_i : d2_jt49_0_i;

wire [7:0] jt49_0_a, jt49_0_b, jt49_0_c;

jt49 #(.COMP(3'b010)) jt49_0
(
    .rst_n(jt49_0_i.rst_n), .clk(CLK_CORE), .clk_en(jt49_0_i.ce), .sel(1'b1),
    .addr(jt49_0_i.addr), .cs_n(jt49_0_i.cs_n), .wr_n(jt49_0_i.wr_n), .din(jt49_0_i.din),
    .dout(), .sound(), .A(jt49_0_a), .B(jt49_0_b), .C(jt49_0_c), .sample(),
    .IOA_in(8'd0), .IOA_out(), .IOB_in(8'd0), .IOB_out()
);

assign jt49_0_o.a = jt49_0_a;  assign jt49_0_o.b = jt49_0_b;  assign jt49_0_o.c = jt49_0_c;

// m6502_0 / m6502_1: Road Blaster main and sound CPU, M.A.C.H. 3 sound board T3 (music, speech) and N1 (effects)
chip_pool_pkg::m6502_i_t rb_m6502_0_i, rb_m6502_1_i, m3_m6502_0_i, m3_m6502_1_i, m6502_0_i, m6502_1_i;
chip_pool_pkg::m6502_o_t m6502_0_o, m6502_1_o;
assign m6502_0_i = brd[BRD_MACH3] ? m3_m6502_0_i : rb_m6502_0_i;
assign m6502_1_i = brd[BRD_MACH3] ? m3_m6502_1_i : rb_m6502_1_i;

wire [15:0] m6502_0_a, m6502_1_a;
wire  [7:0] m6502_0_do, m6502_1_do;
wire        m6502_0_we, m6502_1_we;

cpu6502 m6502_0 (.clk(CLK_CORE), .reset_n(m6502_0_i.reset_n), .ce(m6502_0_i.ce), .irq_n(m6502_0_i.irq_n), .nmi_n(m6502_0_i.nmi_n),
    .di(m6502_0_i.di), .a(m6502_0_a), .dout(m6502_0_do), .we(m6502_0_we), .sync(), .dbg());
cpu6502 m6502_1 (.clk(CLK_CORE), .reset_n(m6502_1_i.reset_n), .ce(m6502_1_i.ce), .irq_n(m6502_1_i.irq_n), .nmi_n(m6502_1_i.nmi_n),
    .di(m6502_1_i.di), .a(m6502_1_a), .dout(m6502_1_do), .we(m6502_1_we), .sync(), .dbg());

assign m6502_0_o.a = m6502_0_a;  assign m6502_0_o.dout = m6502_0_do;  assign m6502_0_o.we = m6502_0_we;
assign m6502_1_o.a = m6502_1_a;  assign m6502_1_o.dout = m6502_1_do;  assign m6502_1_o.we = m6502_1_we;
`endif

// t400_0: Thayer's Quest COP421 (T400 t400_core + its power-on reset; on the Dragon's Lair CPU board)
chip_pool_pkg::t400_i_t dl_t400_0_i, t400_0_i;
chip_pool_pkg::t400_o_t t400_0_o;
assign t400_0_i = dl_t400_0_i;

wire [9:0] t400_0_pm_a;
wire [5:0] t400_0_dm_a;
wire [3:0] t400_0_dm_d, t400_0_d, t400_0_d_en, t400_0_g, t400_0_g_en;
wire [7:0] t400_0_l, t400_0_l_en;
wire       t400_0_dm_we, t400_0_so, t400_0_so_en, t400_0_sk, t400_0_sk_en, t400_0_por_n;

t400_por #(.delay_g(4), .cnt_width_g(2)) t400_0_por (.clk_i(CLK_CORE), .por_n_o(t400_0_por_n));

// Generic overrides: opt_type_g = t400_opt_type_421_c (1),
// opt_ck_div_g = t400_opt_ck_div_32_c (3), opt_cko_g = t400_opt_cko_crystal_c (0).
t400_core #(.opt_type_g(1), .opt_ck_div_g(3), .opt_cko_g(0)) t400_0
(
    .ck_i(CLK_CORE), .ck_en_i(t400_0_i.ck_en), .por_n_i(t400_0_por_n), .reset_n_i(game_run), .cko_i(1'b0),
    .pm_addr_o(t400_0_pm_a), .pm_data_i(t400_0_i.pm_data),
    .dm_addr_o(t400_0_dm_a), .dm_we_o(t400_0_dm_we), .dm_data_o(t400_0_dm_d), .dm_data_i(t400_0_i.dm_data),
    .io_l_i(t400_0_i.io_l), .io_l_o(t400_0_l), .io_l_en_o(t400_0_l_en),
    .io_d_o(t400_0_d), .io_d_en_o(t400_0_d_en),
    .io_g_i(t400_0_i.io_g), .io_g_o(t400_0_g), .io_g_en_o(t400_0_g_en),
    .io_in_i(4'hF), .si_i(t400_0_i.si), .so_o(t400_0_so), .so_en_o(t400_0_so_en), .sk_o(t400_0_sk), .sk_en_o(t400_0_sk_en)
);

assign t400_0_o.pm_addr = t400_0_pm_a;  assign t400_0_o.dm_addr = t400_0_dm_a;  assign t400_0_o.dm_we = t400_0_dm_we;
assign t400_0_o.dm_data = t400_0_dm_d;  assign t400_0_o.io_l = t400_0_l;        assign t400_0_o.io_l_en = t400_0_l_en;
assign t400_0_o.io_d = t400_0_d;        assign t400_0_o.io_d_en = t400_0_d_en;  assign t400_0_o.io_g = t400_0_g;
assign t400_0_o.io_g_en = t400_0_g_en;  assign t400_0_o.so = t400_0_so;         assign t400_0_o.so_en = t400_0_so_en;
assign t400_0_o.sk = t400_0_sk;         assign t400_0_o.sk_en = t400_0_sk_en;

`ifdef ENABLE_ALL_BOARDS
// sn76489_0: Super Don, Badlands, Interstellar chip 1 (jt89)
chip_pool_pkg::sn76489_i_t sd_sn76489_0_i, bl_sn76489_0_i, is_sn76489_0_i, is_sn76489_1_i, sn76489_0_i;
chip_pool_pkg::sn76489_o_t sn76489_0_o;
assign sn76489_0_i = brd[BRD_IST] ? is_sn76489_0_i : brd[BRD_BL] ? bl_sn76489_0_i : sd_sn76489_0_i;

wire signed [10:0] sn76489_0_snd;
wire               sn76489_0_rdy;

jt89 sn76489_0
(
    .rst(sn76489_0_i.rst), .clk(CLK_CORE), .clk_en(sn76489_0_i.ce),
    .wr_n(sn76489_0_i.wr_n), .cs_n(sn76489_0_i.cs_n), .din(sn76489_0_i.din),
    .sound(sn76489_0_snd), .ready(sn76489_0_rdy)
);

assign sn76489_0_o.sound = sn76489_0_snd;  assign sn76489_0_o.ready = sn76489_0_rdy;

// Interstellar only: its second SN76489 and its sound Z80
chip_pool_pkg::sn76489_o_t sn76489_1_o;
wire signed [10:0] sn76489_1_snd;
wire               sn76489_1_rdy;
jt89 sn76489_1
(
    .rst(is_sn76489_1_i.rst), .clk(CLK_CORE), .clk_en(is_sn76489_1_i.ce),
    .wr_n(is_sn76489_1_i.wr_n), .cs_n(is_sn76489_1_i.cs_n), .din(is_sn76489_1_i.din),
    .sound(sn76489_1_snd), .ready(sn76489_1_rdy)
);
assign sn76489_1_o.sound = sn76489_1_snd;  assign sn76489_1_o.ready = sn76489_1_rdy;

chip_pool_pkg::z80_i_t is_z80_2_i;
chip_pool_pkg::z80_o_t z80_2_o;
wire [15:0] z80_2_a;
wire  [7:0] z80_2_do;
wire        z80_2_m1_n, z80_2_mreq_n, z80_2_iorq_n, z80_2_rd_n, z80_2_wr_n, z80_2_rfsh_n;
T80s #(.Mode(0), .T2Write(1), .IOWait(1)) z80_2
(
    .RESET_n(game_run), .CLK(CLK_CORE), .CEN(is_z80_2_i.ce), .WAIT_n(1'b1), .INT_n(is_z80_2_i.int_n),
    .NMI_n(is_z80_2_i.nmi_n), .BUSRQ_n(1'b1),
    .M1_n(z80_2_m1_n), .MREQ_n(z80_2_mreq_n), .IORQ_n(z80_2_iorq_n), .RD_n(z80_2_rd_n), .WR_n(z80_2_wr_n),
    .RFSH_n(z80_2_rfsh_n), .HALT_n(), .BUSAK_n(), .A(z80_2_a), .DI(is_z80_2_i.di), .DO(z80_2_do)
);
assign z80_2_o.a = z80_2_a;             assign z80_2_o.dout = z80_2_do;
assign z80_2_o.m1_n = z80_2_m1_n;       assign z80_2_o.mreq_n = z80_2_mreq_n;  assign z80_2_o.iorq_n = z80_2_iorq_n;
assign z80_2_o.rd_n = z80_2_rd_n;       assign z80_2_o.wr_n = z80_2_wr_n;      assign z80_2_o.rfsh_n = z80_2_rfsh_n;
`endif

// ldp_0 (laserdisc player HLE): every board. LD-V1000 for DL/SA/Thayer's, Super Don, GP World, Astron;
// PR-7820 for DL/SA by DIP; PR-8210 for Cliff / Goal To Go and (555-timed) M.A.C.H. 3; LDP-1450 for DL2.
chip_pool_pkg::ldp_i_t dl_ldp_0_i, cl_ldp_0_i, sd_ldp_0_i, gp_ldp_0_i, as_ldp_0_i, d2_ldp_0_i, m3_ldp_0_i, rb_ldp_0_i, bl_ldp_0_i, es_ldp_0_i, is_ldp_0_i, ldp_0_i;
chip_pool_pkg::ldp_i_t sg_ldp_0_i;
chip_pool_pkg::ldp_o_t ldp_0_o;
// Singe: no player protocol; the RV32 puts transport ops on ldp_top's direct port (ldx_*).
wire        ldx_act;
wire [16:0] rv_clip_end;   // last disc frame of the loaded clip, from the RV32 (clamps the stop tail)

// ---- Singe gun / mouse / pad input (read by the RV32 Singe engine) ----
// Raw only: the engine (fw/singe/rv32/hal_rv32.c) turns it into a crosshair position, so
// sensitivity and mapping can change without an FPGA build.
//  - mouse: wrapping 12-bit sums of the PS/2 X/Y deltas (Y up-positive, as PS/2 sends it)
//  - analog: joystick 0 left stick, Y [15:8] X [7:0], -127..127. MiSTer lightguns (GunCon 2,
//    Sinden, Wiimote...) arrive here as an absolute, calibrated screen position.
reg [11:0] sg_mx_acc = 12'd0, sg_my_acc = 12'd0;
reg        sg_mtog = 1'b0;
always @(posedge CLK_CORE) begin
    sg_mtog <= ps2_mouse[24];
    if (sg_mtog != ps2_mouse[24]) begin
        sg_mx_acc <= sg_mx_acc + {{4{ps2_mouse[4]}}, ps2_mouse[15:8]};
        sg_my_acc <= sg_my_acc + {{4{ps2_mouse[5]}}, ps2_mouse[23:16]};
    end
end
wire [31:0] singe_pos = {4'd0, sg_my_acc, 4'd0, sg_mx_acc};
// Pad bits in the core's J1 order, with the keyboard keys every board shares OR'd in:
// arrows, Ctrl (fire), Left Shift (reload), 9 (options), 5 (coin), 1 / 2 (start), P (pause).
wire [15:0] singe_pad = joystick_0 |
    {4'd0, btn_pause, btn_2p_start, btn_1p_start, btn_coin1, btn_service, 1'b0, btn_fire2, btn_fire,
     btn_up, btn_down, btn_left, btn_right};
// [22:19]: CRT scale (k of (120-k)/120 on a 15 kHz raster): a light gun aims at the raster, the crosshair is in the picture
wire [31:0] singe_btn = {9'd0, ((vid_timing_sel == 2'd1) | (vid_timing_sel == 2'd2)) ? {status[45:43], 1'b0} : 4'd0, ps2_mouse[2:0], singe_pad};
wire [31:0] singe_ana = {16'd0, joy_analog_0};
wire  [3:0] ldx_op;
wire [16:0] ldx_arg;
assign sg_ldp_0_i.player_sel = 4'd4;                       // PLAYER_DIRECT
assign sg_ldp_0_i.pr8210_555 = 1'b0;
assign sg_ldp_0_i.cmd_stb = 1'b0;  assign sg_ldp_0_i.cmd_byte = 8'd0;
assign sg_ldp_0_i.blip = 1'b0;  assign sg_ldp_0_i.tx_pop = 1'b0;
assign sg_ldp_0_i.pause = pause_cpu;  assign sg_ldp_0_i.disc_hold = fb_seek_hold;
assign sg_ldp_0_i.post_seek_frames = post_seek_eff;  assign sg_ldp_0_i.disc_2997 = disc_2997_w;
assign sg_ldp_0_i.park_frame = 17'd0;  assign sg_ldp_0_i.status_rd = 1'b0;
assign sg_ldp_0_i.cmd_oe = 1'b1;
assign ldp_0_i = brd[BRD_IST] ? is_ldp_0_i : brd[BRD_ESH] ? es_ldp_0_i : brd[BRD_BL] ? bl_ldp_0_i : brd[BRD_RB] ? rb_ldp_0_i : brd[BRD_SINGE] ? sg_ldp_0_i : brd[BRD_AST]   ? as_ldp_0_i : brd[BRD_GPW] ? gp_ldp_0_i : brd[BRD_MACH3] ? m3_ldp_0_i :
                 brd[BRD_DL2]   ? d2_ldp_0_i : brd[BRD_SDQ] ? sd_ldp_0_i : brd[BRD_CLIFF] ? cl_ldp_0_i : dl_ldp_0_i;

wire  [7:0] ldp_0_status, ldp_0_tx_byte, ldp_0_glyph, ldp_0_tx, ldp_0_ty;
wire        ldp_0_sstb, ldp_0_cstb, ldp_0_ready_n, ldp_0_fvalid, ldp_0_tx_valid;
wire        ldp_0_search, ldp_0_end, ldp_0_playing, ldp_0_twe, ldp_0_ton;
wire        ldp_0_moving;    // disc advancing -> mpeg2video runs only while 1 (Daphne vldp still frame)
wire  [4:0] ldp_0_spd_q4;    // variable-speed PLAY (GP World A0-A7) -> mpeg2video, see the decoder's speed lock
wire  [7:0] ldp_0_adv_cnt;
wire [16:0] ldp_0_frame, ldp_0_seek_f;
wire [16:0] ldp_0_seek_tgt;   // commanded seek target (Daphne-style), -> rv32 LD_SEEK_FRAME
wire [19:0] ldp_0_end_f;
wire  [3:0] ldp_0_flags;
wire  [1:0] ldp_0_aud_en;        // disc audio channels on {1, 2}
wire  [1:0] ldp_0_line;
wire  [5:0] ldp_0_col;

// LD-V1000 runs its real firmware (ROM = ioctl index 5, ldv1000.zip) unless the OSD selects the HLE, or the
// MRA carried no ROM, or the MRA asks for the HLE (index 1, byte 2 bit 2; GP World: at boot, $00DF, it sends
// 0xF2 and waits for the player to drop READY before it writes FF; the real firmware takes F2 as a mode where
// READY never drops, so the game never got past its boot to the coin check. The HLE, as Daphne/Hypseus, clears
// READY for any byte. Astron Belt does the same as GP World, but keeps the firmware: ldv_f2_ack answers F2 for
// it, docs/astron_belt_f2.md).  Settings = the simulation-validated set (verilator/ldv1000_fw/README.md, 2026-10-18):
// film pulldown phase 2, VSYNC only with the spindle running, live host port, ~3 s full-disc search.
chip_pool_pkg::z80_i_t z80_1_i;
chip_pool_pkg::z80_o_t z80_1_o;
wire                   z80_1_rst_n;
wire                   ldp_0_ldv_fw;
wire                   ldp_0_searching;
wire             [2:0] ldp_0_squelch;    // LD-V1000 firmware {video, audio[1:0]} squelch, to the RV32 trace
wire            [31:0] ldp_0_dbg_op, ldp_0_dbg_host;   // transport action / game command byte taps, to the RV32 trace

`ifdef CHD_VIDEO
localparam [16:0] LDV_MAXTRK_EFF = 17'd60000;
`else
localparam [16:0] LDV_MAXTRK_EFF = 17'd56100;
`endif

ldp_top #(.CLK_HZ(CORE_CLK_HZ), .LDV_ROM_INDEX(8'd5), .LDV_FILM_PHASE(4'd2), .LDV_VSYNC_GATE(1'b1),
          .LDV_LIVE_CMD(1'b1), .LDV_SEEK_FAST(10'd340), .LDV_MAXTRACK(LDV_MAXTRK_EFF)) ldp_0
(
    .clk(CLK_CORE), .reset_n(game_run),
    .player_sel(ldp_0_i.player_sel), .pr8210_555(ldp_0_i.pr8210_555),
    .dir_act(ldx_act & brd[BRD_SINGE]), .dir_op(ldx_op), .dir_arg(ldx_arg),
    .cmd_stb(ldp_0_i.cmd_stb), .cmd_byte(ldp_0_i.cmd_byte), .blip(ldp_0_i.blip),
    .status(ldp_0_status), .status_strobe(ldp_0_sstb), .command_strobe(ldp_0_cstb), .ready_n(ldp_0_ready_n),
    .frame_valid(ldp_0_fvalid), .tx_valid(ldp_0_tx_valid), .tx_byte(ldp_0_tx_byte), .tx_pop(ldp_0_i.tx_pop),
    .search_cmd_o(ldp_0_search), .seek_target_o(ldp_0_seek_tgt), .play_end_o(ldp_0_end), .curr_frame(ldp_0_frame),
    .pause(ldp_0_i.pause), .disc_hold(ldp_0_i.disc_hold), .playing(ldp_0_playing), .disc_moving(ldp_0_moving), .audio_en(ldp_0_aud_en),
    .spd_q4(ldp_0_spd_q4), .adv_cnt(ldp_0_adv_cnt),
    .dbg_seek_frame(ldp_0_seek_f), .dbg_end_frame(ldp_0_end_f), .dbg_flags(ldp_0_flags),
    .post_seek_frames(ldp_0_i.post_seek_frames), .disc_2997(ldp_0_i.disc_2997),
    // Dragon's Lair / Space Ace stop at a clip's end and expect its last picture on screen
    // (death scenes close an iris); the MPEG picture trails the disc by ~4 frames.
    .stop_tail_frames(stop_tail_eff), .clip_end_frame(rv_clip_end),
    .park_frame(ldp_0_i.park_frame), .status_rd(ldp_0_i.status_rd),
    .txt_we(ldp_0_twe), .txt_line(ldp_0_line), .txt_col(ldp_0_col), .txt_glyph(ldp_0_glyph), .txt_on(ldp_0_ton),
    .txt_x(ldp_0_tx), .txt_y(ldp_0_ty),
    .ldv_fw_en(~status[27] & ~ldv_hle_mra & ~brd[BRD_IST]), .cmd_oe(ldp_0_i.cmd_oe), .ldv_f2_ack(brd[BRD_AST]), .ldv_spin_ms(is_thayers ? 16'd6500 : 16'd0), .ldv_f2_mode(brd[BRD_BL]), .searching(ldp_0_searching), .fast_search(ld_fast_srch), .ldv_fw(ldp_0_ldv_fw), .ldv_squelch(ldp_0_squelch),
    .dbg_op(ldp_0_dbg_op), .dbg_host(ldp_0_dbg_host),
    .ioctl_download(ioctl_download), .ioctl_index(ioctl_index), .ioctl_addr(ioctl_addr),
    .ioctl_dout(ioctl_dout), .ioctl_wr(ioctl_wr),
    .z80_i(z80_1_i), .z80_o(z80_1_o), .z80_rst_n(z80_1_rst_n),
    .avld_en(chd_avld_en), .avld_valid(chd_avld_valid),
    .avld_line1718(chd_avld_l1718), .avld_pic_bin(chd_avld_pic),
    .ext_field_tick(chd_vsync_tick), .chd_pal_mode(chd_pal_mode),
    .ldv_track_o(ldp_0_ldv_track), .ldv_fieldnum_o(ldp_0_ldv_fnum), .ldv_fetch_o(ldp_0_ldv_fetch),
    .ldv_use_fw_o(ldp_0_ldv_use_fw), .ldv_sub_fld_o(ldp_0_ldv_sub_fld), .chd_vsq_o(ldp_0_chd_vsq)
);

wire        chd_avld_en, chd_avld_valid, chd_vsync_tick, chd_seek_ready;
wire [23:0] chd_avld_l1718;
wire [16:0] chd_avld_pic;
wire [16:0] ldp_0_ldv_track;
wire        ldp_0_ldv_fnum;
wire        ldp_0_ldv_fetch;
wire        ldp_0_ldv_use_fw;
wire  [1:0] ldp_0_ldv_sub_fld;
wire        ldp_0_chd_vsq;

// z80_1: the LD-V1000's own Z80 (player firmware), driven by ldp_0. Interstellar takes it for its disc CPU and uses the
// built-in player instead.
chip_pool_pkg::z80_i_t is_z80_1_i;
chip_pool_pkg::z80_i_t z80_1_x;
assign z80_1_x = brd[BRD_IST] ? is_z80_1_i : z80_1_i;
wire [15:0] z80_1_a;
wire  [7:0] z80_1_do;
wire        z80_1_m1_n, z80_1_mreq_n, z80_1_iorq_n, z80_1_rd_n, z80_1_wr_n, z80_1_rfsh_n;
T80s #(.Mode(0), .T2Write(1), .IOWait(1)) z80_1
(
    .RESET_n((z80_1_rst_n | brd[BRD_IST]) & game_run), .CLK(CLK_CORE), .CEN(z80_1_x.ce), .WAIT_n(1'b1), .INT_n(z80_1_x.int_n),
    .NMI_n(z80_1_x.nmi_n), .BUSRQ_n(1'b1),
    .M1_n(z80_1_m1_n), .MREQ_n(z80_1_mreq_n), .IORQ_n(z80_1_iorq_n), .RD_n(z80_1_rd_n), .WR_n(z80_1_wr_n),
    .RFSH_n(z80_1_rfsh_n), .HALT_n(), .BUSAK_n(), .A(z80_1_a), .DI(z80_1_x.di), .DO(z80_1_do)
);
assign z80_1_o.a = z80_1_a;             assign z80_1_o.dout = z80_1_do;
assign z80_1_o.m1_n = z80_1_m1_n;       assign z80_1_o.mreq_n = z80_1_mreq_n;  assign z80_1_o.iorq_n = z80_1_iorq_n;
assign z80_1_o.rd_n = z80_1_rd_n;       assign z80_1_o.wr_n = z80_1_wr_n;      assign z80_1_o.rfsh_n = z80_1_rfsh_n;

assign ldp_0_o.status = ldp_0_status;          assign ldp_0_o.status_strobe = ldp_0_sstb;
assign ldp_0_o.command_strobe = ldp_0_cstb;    assign ldp_0_o.ready_n = ldp_0_ready_n;
assign ldp_0_o.frame_valid = ldp_0_fvalid;     assign ldp_0_o.tx_valid = ldp_0_tx_valid;
assign ldp_0_o.tx_byte = ldp_0_tx_byte;        assign ldp_0_o.search_cmd = ldp_0_search;
assign ldp_0_o.play_end = ldp_0_end;           assign ldp_0_o.curr_frame = ldp_0_frame;
assign ldp_0_o.playing = ldp_0_playing;        assign ldp_0_o.dbg_seek_frame = ldp_0_seek_f;
assign ldp_0_o.dbg_end_frame = ldp_0_end_f;    assign ldp_0_o.dbg_flags = ldp_0_flags;
assign ldp_0_o.txt_we = ldp_0_twe;             assign ldp_0_o.txt_line = ldp_0_line;
assign ldp_0_o.txt_col = ldp_0_col;            assign ldp_0_o.txt_glyph = ldp_0_glyph;
assign ldp_0_o.txt_on = ldp_0_ton;             assign ldp_0_o.txt_x = ldp_0_tx;
assign ldp_0_o.txt_y = ldp_0_ty;             assign ldp_0_o.ldv_fw = ldp_0_ldv_fw;

/////////////////////////////  Shared RAM blocks  /////////////////////////////
// Port A = CPU side (read/write), port B = video side (read-only). Sized to the largest user.
//   ram0 16K work RAM : DL/SA/Thayer's 16K, Cliff 4K, Super Don 2K, GP World 8K, Mach 3 8K, Astron 2K
//   ram1 16K tile RAM : Cliff TMS VRAM 16K, Super Don 1K, GP World 2K, Mach 3 1K, Astron FIX 2K
//   ram2  4K          : GP World sprites 2K, Mach 3 character RAM 4K, Astron OBJ 2K
//   (Road Blaster: main 4K, tile planes 4K, sound 2K in ram0 / ram1 / ram2; Badlands: video 2K, work 1K in ram0 / ram1; Esh: work 2K, video 2K in ram0 / ram1;
//    Interstellar: main 6K, sound + disc CPU 4K, line buffers 512, colours 2x 256 in ram0 to ram4)
//   ram3  1K          : GP World colour (low lane) 1K, Mach 3 sprite RAM 256, Astron colour (even) 256
//   ram4  2K          : GP World colour (high lane) 1K, Astron colour (odd) 256, Mach 3 sound CPUs 2x 1K
chip_pool_pkg::ram_i_t dl_ram0_i, cl_ram0_i, sd_ram0_i, gp_ram0_i, m3_ram0_i, as_ram0_i, rb_ram0_i, bl_ram0_i, es_ram0_i, is_ram0_i;
chip_pool_pkg::ram_i_t cl_ram1_i, sd_ram1_i, gp_ram1_i, m3_ram1_i, as_ram1_i, rb_ram1_i, bl_ram1_i, es_ram1_i, is_ram1_i;
chip_pool_pkg::ram_i_t gp_ram2_i, m3_ram2_i, as_ram2_i, rb_ram2_i, is_ram2_i;
chip_pool_pkg::ram_i_t gp_ram3_i, m3_ram3_i, as_ram3_i, is_ram3_i;
chip_pool_pkg::ram_i_t gp_ram4_i, as_ram4_i, m3_ram4_i, is_ram4_i;
chip_pool_pkg::ram_i_t ram0_i, ram1_i, ram2_i, ram3_i, ram4_i;
chip_pool_pkg::ram_o_t ram0_o, ram1_o, ram2_o, ram3_o, ram4_o;
assign ram0_i = brd[BRD_IST] ? is_ram0_i : brd[BRD_ESH] ? es_ram0_i : brd[BRD_BL] ? bl_ram0_i : brd[BRD_RB] ? rb_ram0_i : brd[BRD_AST] ? as_ram0_i : brd[BRD_GPW] ? gp_ram0_i : brd[BRD_MACH3] ? m3_ram0_i :
                brd[BRD_SDQ] ? sd_ram0_i : brd[BRD_CLIFF] ? cl_ram0_i : dl_ram0_i;
assign ram1_i = brd[BRD_IST] ? is_ram1_i : brd[BRD_ESH] ? es_ram1_i : brd[BRD_BL] ? bl_ram1_i : brd[BRD_RB] ? rb_ram1_i : brd[BRD_AST] ? as_ram1_i : brd[BRD_GPW] ? gp_ram1_i : brd[BRD_MACH3] ? m3_ram1_i :
                brd[BRD_SDQ] ? sd_ram1_i : cl_ram1_i;
assign ram2_i = brd[BRD_IST] ? is_ram2_i : brd[BRD_RB] ? rb_ram2_i : brd[BRD_AST] ? as_ram2_i : brd[BRD_MACH3] ? m3_ram2_i : gp_ram2_i;
assign ram3_i = brd[BRD_IST] ? is_ram3_i : brd[BRD_AST] ? as_ram3_i : brd[BRD_MACH3] ? m3_ram3_i : gp_ram3_i;
assign ram4_i = brd[BRD_IST] ? is_ram4_i : brd[BRD_AST] ? as_ram4_i : brd[BRD_MACH3] ? m3_ram4_i : gp_ram4_i;

wire [7:0] ram0_qa, ram0_qb, ram1_qa, ram1_qb, ram2_qa, ram2_qb, ram3_qa, ram3_qb, ram4_qa, ram4_qb;

dpram_dc #(.widthad_a(14)) ram0 (
    .clock_a(CLK_CORE), .address_a(ram0_i.a_addr), .q_a(ram0_qa), .wren_a(ram0_i.a_we), .data_a(ram0_i.a_din),
    .clock_b(CLK_CORE), .address_b(ram0_i.b_addr), .q_b(ram0_qb), .wren_b(1'b0), .data_b(8'd0)
);
`ifdef ENABLE_ALL_BOARDS
dpram_dc #(.widthad_a(14)) ram1 (
    .clock_a(CLK_CORE), .address_a(ram1_i.a_addr), .q_a(ram1_qa), .wren_a(ram1_i.a_we), .data_a(ram1_i.a_din),
    .clock_b(CLK_CORE), .address_b(ram1_i.b_addr), .q_b(ram1_qb), .wren_b(1'b0), .data_b(8'd0)
);
dpram_dc #(.widthad_a(12)) ram2 (
    .clock_a(CLK_CORE), .address_a(ram2_i.a_addr[11:0]), .q_a(ram2_qa), .wren_a(ram2_i.a_we), .data_a(ram2_i.a_din),
    .clock_b(CLK_CORE), .address_b(ram2_i.b_addr[11:0]), .q_b(ram2_qb), .wren_b(1'b0), .data_b(8'd0)
);
dpram_dc #(.widthad_a(10)) ram3 (
    .clock_a(CLK_CORE), .address_a(ram3_i.a_addr[9:0]), .q_a(ram3_qa), .wren_a(ram3_i.a_we), .data_a(ram3_i.a_din),
    .clock_b(CLK_CORE), .address_b(ram3_i.b_addr[9:0]), .q_b(ram3_qb), .wren_b(1'b0), .data_b(8'd0)
);
dpram_dc #(.widthad_a(11)) ram4 (
    .clock_a(CLK_CORE), .address_a(ram4_i.a_addr[10:0]), .q_a(ram4_qa), .wren_a(ram4_i.a_we), .data_a(ram4_i.a_din),
    .clock_b(CLK_CORE), .address_b(ram4_i.b_addr[10:0]), .q_b(ram4_qb), .wren_b(1'b0), .data_b(8'd0)
);
`else
assign {ram1_qa, ram1_qb, ram2_qa, ram2_qb, ram3_qa, ram3_qb, ram4_qa, ram4_qb} = '0;
`endif

assign ram0_o.a_q = ram0_qa;  assign ram0_o.b_q = ram0_qb;
assign ram1_o.a_q = ram1_qa;  assign ram1_o.b_q = ram1_qb;
assign ram2_o.a_q = ram2_qa;  assign ram2_o.b_q = ram2_qb;
assign ram3_o.a_q = ram3_qa;  assign ram3_o.b_q = ram3_qb;
assign ram4_o.a_q = ram4_qa;  assign ram4_o.b_q = ram4_qb;

//Instantiate Dragon's Lair top-level game module
DragonsLair #(.CLK_HZ(CORE_CLK_HZ)) dl_inst
(
	.rom_addr(dl_rom_a), .rom_data(prog_q),
	.tr_rom_addr(dl_tr_rom_a), .tr_rom_data(prog_qb),
	.tq_keys(tq_keys | tq_pad),
	.dbg_ld_status(dbg_ld_status_dl),
	.dbg_d0_seen(dbg_d0_seen_dl),
	.dbg_seek_digits(dbg_seek_digits_dl),
	.reset(game_run & brd[BRD_DL]),   // active-low; held in reset while another board runs

	.clk_sys(CLK_CORE),   // 80 MHz: Z80=/20=4MHz, AY=/40=2MHz (real-hardware speeds, dividers derived)

	// P1 (0xC008): {3'b0, action, right, left, down, up} active-high (inverted to active-low bus inside)
	.p1({m_skill3, m_skill2, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	// SYSTEM (0xC010) cabinet bits: {coin2, coin1, start2, start1} active-high
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	// dsw[7:0] = DSW1 (AY port A), dsw[15:8] = DSW2 (AY port B)
	.dsw(dsw),
	.is_thayers(is_thayers),
	.quick_start(~status[22]),
	.tq_skip_name(status[61]),
	.is_spaceace(is_spaceace),
	.ld_player(ld_player_r),

	.sound_l(audio_l_dl),
	.sound_r(audio_r_dl),

	.ioctl_addr(ioctl_addr),
	.ioctl_data(ioctl_dout),
	.ioctl_wr(ioctl_wr),
	.ioctl_index(ioctl_index),

	.pause(pause_cpu),
// The seek hold freezes the DISC as well as the picture, so the game cannot execute frames it
// has not shown yet.  fb_seek_hold is already in the CLK_CORE domain, so no CDC is needed.
	.disc_hold(fb_seek_hold),

	.led_digits_o(led_digits_dl),
	.skill_o(skill_dl),
	.trainer_act_o(trainer_act_dl),
	.trainer_pre_o(trainer_pre_dl),
	.dbg_led(dbg_led_dl),
	.ld_frame_o(ld_frame_dl), .ld_search_cmd_o(seek_pulse_dl),   // HLE-DRIVE /
	.ld_play_end_o(play_end_dl),
	.ld_playing_o(ld_playing_dl),
	.post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w),

	// shared chip pool
	.z80w_0_i(dl_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(dl_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ay_0_i(dl_ay_0_i), .ay_0_o(ay_0_o), .ram0_i(dl_ram0_i), .ram0_o(ram0_o),
	.t400_0_i(dl_t400_0_i), .t400_0_o(t400_0_o)
);

`ifdef ENABLE_ALL_BOARDS
//------------------------------------------------------------------------------
// Cliff Hanger (Stern) — separate board: Z80 + TMS9928A overlay + Pioneer PR-8210.
// Only one of the two game modules is out of reset at a time; every shared output
// below is muxed on cliff_board so the idle board cannot drive the video or audio path.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_cl, audio_r_cl;
// Save files: index 4 is config/nvram/<launcher>.nvm. Each board has its own layout (docs/high_scores.md).
wire         [7:0] cl_file_q, gp_file_q, rb_file_q, bl_file_q, m3_file_q;
wire               cl_save_req, gp_save_req, rb_save_req, bl_save_req, m3_save_req;

wire        [16:0] ld_frame_cl;
wire               seek_pulse_cl, play_end_cl, ld_playing_cl, dbg_led_cl;

CliffHanger #(.CLK_HZ(CORE_CLK_HZ)) cliff_inst
(
	.rom_addr(cl_rom_a), .rom_data(prog_q),
	.reset(game_run & brd[BRD_CLIFF]),
	.clk_sys(CLK_CORE),

	// p1: {b3,b2,b1,action, right,left,down,up}; Cliff uses action=BUTTON1, skill1(B)=BUTTON2
	.p1({m_skill3, m_skill2, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.dsw(dsw40),

	.sound_l(audio_l_cl),
	.sound_r(audio_r_cl),

	.ioctl_addr(ioctl_addr),
	.ioctl_data(ioctl_dout),
	.ioctl_wr(ioctl_wr),
	.ioctl_index(ioctl_index),

	.pause(pause_cpu),
	.disc_hold(fb_seek_hold),
	.post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w),
	.nv_download(nv4_dl && brd[BRD_CLIFF]), .nv_wr(ioctl_wr && ioctl_addr < 25'h800),
	.nv_addr(ioctl_addr[10:0]), .nv_din(ioctl_dout), .nv_q(cl_file_q), .nv_request(cl_save_req),
	.is_gtg(is_gtg),
	.disc_side2(status[9]),

	.ld_search_cmd_o(seek_pulse_cl),
	.ld_play_end_o(play_end_cl),
	.ld_frame_o(ld_frame_cl),
	.ld_playing_o(ld_playing_cl),
	.dbg_led(dbg_led_cl),

	// TMS9928A overlay -> composited via ovl_line_cdc
	.ovl_hpos(ovl_sx), .ovl_vpos(ovl_sy), .ovl_ce_pix(rr_ce_pix),
	.ovl_hraw(rr_hpos), .ovl_y192(ovl_y192), .ovl_y_in(ovl_y_in),
	.ovl_color(cliff_ovl_color), .ovl_opaque(cliff_ovl_opaque),

	// shared chip pool
	.z80w_0_i(cl_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(cl_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ram0_i(cl_ram0_i), .ram0_o(ram0_o), .ram1_i(cl_ram1_i), .ram1_o(ram1_o)
);

//------------------------------------------------------------------------------
// Super Don Quix-ote (Universal) — Z80 + LD-V1000.  Character tilemap overlay
// coloured by a board PROM, so it presents RGB rather than a palette index.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_sd, audio_r_sd;
wire [7:0] sdq_file_q;
wire sdq_save_req;
wire        [16:0] ld_frame_sd;
wire               seek_pulse_sd, play_end_sd, ld_playing_sd, dbg_led_sd;

SuperDon #(.CLK_HZ(CORE_CLK_HZ)) sdq_inst
(
	.rom_addr(sd_rom_a), .rom_data(prog_q),
	.chr_rom_a(sd_chr_a), .chr_rom_q(gfx_chr_q),
	.reset(game_run & brd[BRD_SDQ]),
    .score_download(hps_ioctl_download && hps_ioctl_index == 8'd4 && brd[BRD_SDQ]),
    .score_upload(ioctl_upload && hps_ioctl_index == 8'd4),
    .score_file_q(sdq_file_q), .score_request(sdq_save_req),
	.clk_sys(CLK_CORE),

	// 4-way stick + one action button; MAME superdq IN0/IN1
	.p1({m_skill3, m_skill2, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.dsw(dsw),

	.sound_l(audio_l_sd),
	.sound_r(audio_r_sd),

	.ioctl_addr(ioctl_addr),
	.ioctl_data(ioctl_dout),
	.ioctl_wr(ioctl_wr),
	.ioctl_index(ioctl_index),

	.pause(pause_cpu),
	.disc_hold(fb_seek_hold),
	.post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w),
	.disc_leader(ld_leader_w),

	.ld_search_cmd_o(seek_pulse_sd),
	.ld_play_end_o(play_end_sd),
	.ld_frame_o(ld_frame_sd),
	.ld_playing_o(ld_playing_sd),

	.ovl_hpos(ovl_sx), .ovl_vpos(ovl_sy), .ovl_ce_pix(rr_ce_pix),
	.ovl_hraw(rr_hpos), .ovl_vnext(ovl_sy_nx), .ovl_flip(flip),
	.ovl_rgb(sdq_ovl_rgb), .ovl_opaque(sdq_ovl_opaque),
	.dbg_led(dbg_led_sd),

	// shared chip pool
	.z80w_0_i(sd_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(sd_ldp_0_i), .ldp_0_o(ldp_0_o),
	.sn76489_0_i(sd_sn76489_0_i), .sn76489_0_o(sn76489_0_o),
	.ram0_i(sd_ram0_i), .ram0_o(ram0_o), .ram1_i(sd_ram1_i), .ram1_o(ram1_o)
);

//------------------------------------------------------------------------------
// GP World (Sega) — Z80 + LD-V1000. Tiles over sprites; the discrete-analog
// sound board is not implemented.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_gp, audio_r_gp;
wire        [16:0] ld_frame_gp;
wire               seek_pulse_gp, play_end_gp, ld_playing_gp, dbg_led_gp;
wire        [12:0] gp_chr_a;
wire               gp_spr_req, gp_spr_valid;
wire        [17:0] gp_spr_addr;
wire        [15:0] gp_spr_data;
wire               gp_snd_req, gp_snd_valid;
wire        [17:1] gp_snd_addr;
wire        [15:0] gp_snd_data;

// The sprite engine of GP World and Astron Belt.
wire        [10:0] spr_eng_a;
wire         [7:0] spr_px;
wire         [8:0] gp_spr_x, as_spr_x;
wire signed  [8:0] gp_spr_vofs, as_spr_vofs;
reg spr_15k_s, spr_15k;
always @(posedge CLK_CORE) begin spr_15k_s <= (vid_timing_sel == 2'd1) | (vid_timing_sel == 2'd2); spr_15k <= spr_15k_s; end
gpw_sprites sega_sprites
(
	.clk(CLK_CORE), .reset(game_run & (brd[BRD_GPW] | brd[BRD_AST])), .astron(brd[BRD_AST]),
	.spr_a(spr_eng_a), .spr_q(ram2_o.b_q),
	.rd_req(gp_spr_req), .rd_addr(gp_spr_addr), .rd_valid(gp_spr_valid), .rd_data(gp_spr_data),
	.vpos(ovl_sy), .vnx(ovl_sy_nx), .use_vnx(spr_15k), .v_ofs(brd[BRD_AST] ? as_spr_vofs : gp_spr_vofs), .src_x(brd[BRD_AST] ? as_spr_x : gp_spr_x),
	.px(spr_px)
);

GPWorld #(.CLK_HZ(CORE_CLK_HZ)) gpw_inst
(
	.rom_addr(gp_rom_a), .rom_data(prog_q),
	.chr_rom_a(gp_chr_a), .chr_rom_q(gfx_chr_q),
	.spr_eng_A(spr_eng_a), .spr_x(gp_spr_x), .spr_vofs(gp_spr_vofs), .spx(spr_px),
	.snd_rd_req(gp_snd_req), .snd_rd_addr(gp_snd_addr),
	.snd_rd_valid(gp_snd_valid), .snd_rd_data(gp_snd_data),
	.nv_download(nv4_dl && brd[BRD_GPW]), .nv_wr(ioctl_wr && ioctl_addr < 25'h400),
	.nv_addr(ioctl_addr[9:0]), .nv_din(ioctl_dout), .nv_q(gp_file_q), .nv_request(gp_save_req),
	.ana_l(joy_analog_0), .ana_r(joy_analog_r0), .steer_sens(status[40:39]),
	.reset(game_run & brd[BRD_GPW]),
	.clk_sys(CLK_CORE),

	// A gas, B brake, X gear toggle, Y test
	.p1({m_skill3, m_skill2, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.service(btn_service),
	.dsw(dsw),

	.sound_l(audio_l_gp),
	.sound_r(audio_r_gp),

	.pause(pause_cpu),
	.disc_hold(fb_seek_hold),
	.post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w),
	.disc_leader(ld_leader_w),

	.ld_search_cmd_o(seek_pulse_gp),
	.ld_play_end_o(play_end_gp),
	.ld_frame_o(ld_frame_gp),
	.ld_playing_o(ld_playing_gp),

	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_ce_pix(rr_ce_pix),
	.ovl_rgb(gpw_ovl_rgb), .ovl_opaque(gpw_ovl_opaque),
	.dbg_led(dbg_led_gp),

	// shared chip pool
	.z80w_0_i(gp_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(gp_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ram0_i(gp_ram0_i), .ram0_o(ram0_o), .ram1_i(gp_ram1_i), .ram1_o(ram1_o),
	.ram2_i(gp_ram2_i), .ram2_o(ram2_o), .ram3_i(gp_ram3_i), .ram3_o(ram3_o),
	.ram4_i(gp_ram4_i), .ram4_o(ram4_o)
);

//------------------------------------------------------------------------------
// Astron Belt (Sega, Pioneer board) — Z80 + LD-V1000. Tiles over sprites,
// analog sound board after its circuit diagram (astron_sound.sv).
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_as, audio_r_as;
wire         [7:0] as_disc_gain;
wire        [16:0] ld_frame_as;
wire               seek_pulse_as, play_end_as, ld_playing_as, dbg_led_as;
wire        [12:0] as_chr_a;

Astron #(.CLK_HZ(CORE_CLK_HZ)) astron_inst
(
	.rom_addr(as_rom_a), .rom_data(prog_q),
	.chr_rom_a(as_chr_a), .chr_rom_q(gfx_chr_q),
	.spr_eng_A(spr_eng_a), .spr_x(as_spr_x), .spr_vofs(as_spr_vofs), .spx(spr_px),
	.ioctl_addr(ioctl_addr), .ioctl_data(ioctl_dout),
	.ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
	.reset(game_run & brd[BRD_AST]),
	.clk_sys(CLK_CORE),

	// A fire, B continue
	.p1({2'b00, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.service(btn_service),
	.dsw(dsw),

	.sound_l(audio_l_as),
	.sound_r(audio_r_as),
	.disc_gain(as_disc_gain),

	.pause(pause_cpu),
	.disc_hold(fb_seek_hold),
	.post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w),
	.disc_leader(ld_leader_w),

	.ld_search_cmd_o(seek_pulse_as),
	.ld_play_end_o(play_end_as),
	.ld_frame_o(ld_frame_as),
	.ld_playing_o(ld_playing_as),

	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_ce_pix(rr_ce_pix),
	.ovl_vnext(ovl_sy_nx),   // DIAG-REVERT-2026-10-16: added for the hblank cell-0 prefetch
	.ovl_rgb(ast_ovl_rgb), .ovl_opaque(ast_ovl_opaque),
	.dbg_led(dbg_led_as),

	// shared chip pool
	.z80w_0_i(as_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(as_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ram0_i(as_ram0_i), .ram0_o(ram0_o), .ram1_i(as_ram1_i), .ram1_o(ram1_o),
	.ram2_i(as_ram2_i), .ram2_o(ram2_o), .ram3_i(as_ram3_i), .ram3_o(ram3_o),
	.ram4_i(as_ram4_i), .ram4_o(ram4_o)
);

//------------------------------------------------------------------------------
// Road Blaster (Data East, 1985), Bega's Battle (1983) - 2x 6502, 2x AY-3-8910, 68B50 to a Sony LDP-1000.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_rb, audio_r_rb;
wire        [16:0] ld_frame_rb;
wire               seek_pulse_rb, play_end_rb, ld_playing_rb, dbg_led_rb;
wire        [15:0] rb_gfx_a;
wire         [7:0] gfx_spr_q;

reg bega_q;  always @(posedge CLK_CORE) bega_q <= is_bega;
RoadBlaster #(.CLK_HZ(CORE_CLK_HZ)) roadblaster_inst
(
	.reset(game_run & brd[BRD_RB]), .clk_sys(CLK_CORE), .bega(bega_q),
	.p1({bega_q ? m_action1 : m_skill2, m_skill1 | btn_fire2, bega_q ? m_skill2 : m_action1,   // A / Ctrl turbo, B / Left Shift brake;
	     m_right1, m_left1, m_up1, m_down1}),                                                    // Bega: A fire, B barrier, X teleport
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.dsw(dsw),
	.sound_l(audio_l_rb), .sound_r(audio_r_rb),
	.rom_addr(rb_rom_a), .rom_data(prog_q),
	.gfx_addr(rb_gfx_a), .gfx_data(gfx_spr_q),
	.nv_download(nv4_dl && brd[BRD_RB]), .nv_wr(ioctl_wr && ioctl_addr < 25'h400),
	.nv_addr(ioctl_addr[9:0]), .nv_din(ioctl_dout), .nv_q(rb_file_q), .nv_request(rb_save_req),
	.pause(pause_cpu), .disc_hold(fb_seek_hold), .post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w), .disc_leader(ld_leader_w), .vblank(rr_vblank),
	.ld_search_cmd_o(seek_pulse_rb), .ld_play_end_o(play_end_rb), .ld_frame_o(ld_frame_rb), .ld_playing_o(ld_playing_rb),
	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_vnext(ovl_sy_nx),
	.ovl_rgb(rb_ovl_rgb), .ovl_opaque(rb_ovl_opaque),
	.dbg_led(dbg_led_rb),
	.ldp_0_i(rb_ldp_0_i), .ldp_0_o(ldp_0_o), .ay_0_i(rb_ay_0_i), .ay_0_o(ay_0_o), .jt49_0_i(rb_jt49_0_i), .jt49_0_o(jt49_0_o),
	.cpu_0_i(rb_m6502_0_i), .cpu_0_o(m6502_0_o), .cpu_1_i(rb_m6502_1_i), .cpu_1_o(m6502_1_o),
	.ram0_i(rb_ram0_i), .ram0_o(ram0_o), .ram1_i(rb_ram1_i), .ram1_o(ram1_o), .ram2_i(rb_ram2_i), .ram2_o(ram2_o)
);

//------------------------------------------------------------------------------
// Badlands (Konami, 1984) - 6809, SN76489, one tile plane, Pioneer LD-V1000.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_bl, audio_r_bl;
wire        [16:0] ld_frame_bl;
wire               seek_pulse_bl, play_end_bl, ld_playing_bl, dbg_led_bl;
wire        [15:0] bl_gfx_a;

Badlands #(.CLK_HZ(CORE_CLK_HZ)) badlands_inst
(
	.reset(game_run & brd[BRD_BL]), .clk_sys(CLK_CORE),
	.ctl({m_action1 | m_skill1 | btn_fire2, m_start2, m_start1, m_service, m_coin2, m_coin1}),   // 1P start = with the opening dialogue, 2P = PASS
	.dsw(dsw),
	.sound_l(audio_l_bl), .sound_r(audio_r_bl),
	.rom_addr(bl_rom_a), .rom_data(prog_q),
	.gfx_addr(bl_gfx_a), .gfx_data(gfx_spr_q),
	.nv_download(nv4_dl && brd[BRD_BL]), .nv_wr(ioctl_wr && ioctl_addr < 25'h400),
	.nv_addr(ioctl_addr[9:0]), .nv_din(ioctl_dout), .nv_q(bl_file_q), .nv_request(bl_save_req),
	.pause(pause_cpu), .disc_hold(fb_seek_hold), .post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w), .disc_leader(ld_leader_w),
	.ld_search_cmd_o(seek_pulse_bl), .ld_play_end_o(play_end_bl), .ld_frame_o(ld_frame_bl), .ld_playing_o(ld_playing_bl),
	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_vnext(ovl_sy_nx),
	.ovl_rgb(bl_ovl_rgb), .ovl_opaque(bl_ovl_opaque),
	.dbg_led(dbg_led_bl),
	.ldp_0_i(bl_ldp_0_i), .ldp_0_o(ldp_0_o), .sn76489_0_i(bl_sn76489_0_i), .sn76489_0_o(sn76489_0_o),
	.ram0_i(bl_ram0_i), .ram0_o(ram0_o), .ram1_i(bl_ram1_i), .ram1_o(ram1_o)
);

//------------------------------------------------------------------------------
// Esh's Aurunmilla (Funai / Gakken, 1984) - Z80, one tile plane, a tone, battery RAM, Pioneer LD-V1000.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_es, audio_r_es;
wire        [16:0] ld_frame_es;
wire               seek_pulse_es, play_end_es, ld_playing_es, dbg_led_es;
wire        [15:0] es_gfx_a;
wire         [7:0] es_file_q;
wire               es_save_req;

EshsAurunmilla #(.CLK_HZ(CORE_CLK_HZ)) esh_inst
(
	.reset(game_run & brd[BRD_ESH]), .clk_sys(CLK_CORE),
	.in0({m_service | es_test_l, m_start2, m_start1, m_coin2, m_coin1}),
	.in1({btn_fire2, m_action1 | m_skill1, m_right1, m_left1, m_down1, m_up1}),
	.stage7_org(dsw[0]),
	.sound_l(audio_l_es), .sound_r(audio_r_es),
	.rom_addr(es_rom_a), .rom_data(prog_q),
	.gfx_addr(es_gfx_a), .gfx_data(gfx_spr_q),
	.nv_download(hps_ioctl_download && hps_ioctl_index == 8'd4 && brd[BRD_ESH]), .nv_wr(ioctl_wr && ioctl_addr < 25'h400),
	.nv_addr(ioctl_addr[9:0]), .nv_din(ioctl_dout), .nv_q(es_file_q), .nv_request(es_save_req),
	.pause(pause_cpu), .disc_hold(fb_seek_hold), .post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w), .disc_leader(ld_leader_w),
	.ld_search_cmd_o(seek_pulse_es), .ld_play_end_o(play_end_es), .ld_frame_o(ld_frame_es), .ld_playing_o(ld_playing_es),
	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_vnext(ovl_sy_nx),
	.ovl_rgb(es_ovl_rgb), .ovl_opaque(es_ovl_opaque),
	.dbg_led(dbg_led_es),
	.z80w_0_i(es_z80w_0_i), .z80w_0_o(z80w_0_o), .ldp_0_i(es_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ram0_i(es_ram0_i), .ram0_o(ram0_o), .ram1_i(es_ram1_i), .ram1_o(ram1_o)
);

//------------------------------------------------------------------------------
// Interstellar Laser Fantasy (Funai / Gakken, 1983) - three Z80s, two SN76489, tiles and sprites, Pioneer LD-V1000.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_is, audio_r_is;
wire        [16:0] ld_frame_is;
wire               seek_pulse_is, play_end_is, ld_playing_is, dbg_led_is;
wire        [15:0] is_gfx_a;
wire        [14:0] is_tbl_a;
wire         [7:0] gfx_spr_qb;

Interstellar #(.CLK_HZ(CORE_CLK_HZ)) interstellar_inst
(
	.reset(game_run & brd[BRD_IST]), .clk_sys(CLK_CORE),
	.in0({btn_fire2 | m_skill1, m_action1, m_down1, m_up1, m_left1, m_right1}),
	.cab({m_service, m_start2, m_start1, m_coin2, m_coin1}),
	.dsw(dsw),
	.sound_l(audio_l_is), .sound_r(audio_r_is),
	.rom_addr(is_rom_a), .rom_data(prog_q),
	.gfx_addr(is_gfx_a), .gfx_data(gfx_spr_q),
	.zangus(is_zang), .tbl_addr(is_tbl_a), .tbl_data(gfx_spr_qb),
	.pause(pause_cpu), .disc_hold(fb_seek_hold), .post_seek_frames(post_seek_eff),
	.disc_2997(disc_2997_w), .disc_leader(ld_leader_w),
	.ld_search_cmd_o(seek_pulse_is), .ld_play_end_o(play_end_is), .ld_frame_o(ld_frame_is), .ld_playing_o(ld_playing_is),
	.ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_vnext(ovl_sy_nx),
	.ovl_rgb(is_ovl_rgb), .ovl_opaque(is_ovl_opaque),
	.dbg_led(dbg_led_is),
	.z80m_i(is_z80w_0_i), .z80m_o(z80w_0_o), .z80d_i(is_z80_1_i), .z80d_o(z80_1_o), .z80s_i(is_z80_2_i), .z80s_o(z80_2_o),
	.sn0_i(is_sn76489_0_i), .sn0_o(sn76489_0_o), .sn1_i(is_sn76489_1_i), .sn1_o(sn76489_1_o),
	.ldp_0_i(is_ldp_0_i), .ldp_0_o(ldp_0_o),
	.ram0_i(is_ram0_i), .ram0_o(ram0_o), .ram1_i(is_ram1_i), .ram1_o(ram1_o), .ram2_i(is_ram2_i), .ram2_o(ram2_o),
	.ram3_i(is_ram3_i), .ram3_o(ram3_o), .ram4_i(is_ram4_i), .ram4_o(ram4_o)
);

//------------------------------------------------------------------------------
// Dragon's Lair II (Leland) — 8088 board. No video hardware of its own: the
// LDP-1450 renders DL2's text itself. RAM is too large for block RAM (the core
// is at 75% of its M10K) so it lives in DDR, using ddram.sv's spare "rom" port.
// Everything here is in the CLK_CORE domain -- see DragonsLair2.sv on why the
// CPU is not given its own 100 MHz clock.
//------------------------------------------------------------------------------
wire        [27:1] d2_mem_addr;
wire        [15:0] d2_mem_din, d2_mem_dout;
wire         [1:0] d2_mem_be;
wire               d2_mem_we, d2_mem_req, d2_mem_ack;
wire        [16:0] ld_frame_d2;
wire               seek_pulse_d2, play_end_d2, ld_playing_d2;
wire        [23:0] d2_ram_addr;
wire         [7:0] d2_ram_din, d2_ram_dout;
wire               d2_ram_rd, d2_ram_wr, d2_ram_busy;
wire               d2_tx_stb, d2_rx_valid, d2_rx_pop;
wire         [7:0] d2_tx_byte, d2_rx_byte;
wire signed [15:0] d2_audio;              // PC speaker: DL2's boot/attract beeps
wire               d2_txt_we, d2_txt_on;
wire         [1:0] d2_txt_line;
wire         [5:0] d2_txt_col;
wire         [7:0] d2_txt_glyph, d2_txt_x, d2_txt_y;

DragonsLair2 #(.CLK_HZ(CORE_CLK_HZ)) dl2_inst
(
	.rom_addr(d2_rom_a), .rom_data(prog_q),
	.core_clk(CLK_CORE),
	// DIAG-REVERT-2026-10-15: original below
	// .reset_n(game_run & brd[BRD_DL2]),
	.reset_n(game_run & brd[BRD_DL2] & ~d2_cal_hold),   // DIAG: held while the SDRAM phase sweep runs
	.pause(pause_cpu),   // PAUSE-2026-10-20: new, delete on revert. Same pause as its LDP-1450 (d2_ldp_0_i.pause)

	// DL2 has no DIPs (EEPROM-configured); controls only.
	.p1({m_skill3, m_skill2, m_skill1, m_action1, m_right1, m_left1, m_down1, m_up1}),
	.cab({m_coin2, m_coin1, m_start2, m_start1}),
	.service(m_service),

	.ioctl_addr(ioctl_addr), .ioctl_data(ioctl_dout),
	.ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),

	.ram_addr(d2_ram_addr), .ram_din(d2_ram_din),
	.ram_rd(d2_ram_rd), .ram_wr(d2_ram_wr),
	.ram_dout(d2_ram_dout), .ram_busy(d2_ram_busy),

	.ld_tx_stb(d2_tx_stb), .ld_tx_byte(d2_tx_byte),
	.ld_rx_valid(d2_rx_valid), .ld_rx_byte(d2_rx_byte), .ld_rx_pop(d2_rx_pop),

	.audio(d2_audio),

	.dbg_addr(), .dbg_type(), .dbg_halt(),

	// shared chip pool
	.mcl88_0_i(d2_mcl88_0_i), .mcl88_0_o(d2_mcl88_0_o), .jt49_0_i(d2_jt49_0_i), .jt49_0_o(jt49_0_o)
);

// DIAG-REVERT-2026-10-15: original block below (DL2's main RAM in DDR)
// // DL2's main RAM in DDR, through the port the framebuffer does not use.
// ddram_byte_port #(.BASE(28'h1000000)) dl2_ram
// (
// 	.clk(CLK_CORE), .reset_n(game_run & brd[BRD_DL2]),
// 	.cpu_addr(d2_ram_addr), .cpu_din(d2_ram_din),
// 	.cpu_rd(d2_ram_rd), .cpu_wr(d2_ram_wr),
// 	.cpu_dout(d2_ram_dout), .busy(d2_ram_busy),
// 	.mem_addr(d2_mem_addr), .mem_din(d2_mem_din), .mem_be(d2_mem_be),
// 	.mem_we(d2_mem_we), .mem_req(d2_mem_req), .mem_ack(d2_mem_ack),
// 	.mem_dout(d2_mem_dout)
// );
// DIAG: DL2's main RAM in SDRAM. Its DDR rom-port side is tied off (no requests ever start).
assign {d2_mem_addr, d2_mem_din, d2_mem_be, d2_mem_we, d2_mem_req} = '0;

wire       sdr_rd_auto = (status[38:36] == 3'd0);
wire [1:0] sdr_rd_mode = (status[38:36] == 3'd2) ? 2'd0 :
                         (status[38:36] == 3'd3) ? 2'd2 :
                         (status[38:36] == 3'd4) ? 2'd3 : 2'd1;

dl2_sdram dl2_ram
(
	.clk(CLK_CORE),
	.por_reset(~locked),

	.ioctl_download(ioctl_download),
	.ioctl_wr2(ioctl_wr & (ioctl_index == 8'd0) & (ioctl_addr < 25'h10000) & brd[BRD_DL2]),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(d2_sd_ioctl_wait),

	.rd_auto(sdr_rd_auto),
	.rd_mode(sdr_rd_mode),
	.ram_addr(d2_ram_addr), .ram_din(d2_ram_din),
	.ram_rd(d2_ram_rd), .ram_wr(d2_ram_wr),
	.ram_dout(d2_ram_dout), .ram_busy(d2_ram_busy),

	.recal(sdr_recal),
	.ph_auto(ph_auto),
	.ld_hold(status[0]),
	.ph_req_val(cal_ph),
	.ph_req_tgl(cal_tgl),
	.cal_hold(d2_cal_hold),

	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CKE(SDRAM_CKE),
	// SDRAM_CLK is driven from CLK_SDRAM by sdramclk_ddr
	.SDRAM_CLK()
);

// DL2's Sony LDP-1450, in the core domain so its strobes are never crossed.
// DL2's player is the shared ldp_0, as a Sony LDP-1450.
assign d2_ldp_0_i.player_sel = 4'd3;                       // PLAYER_LDP1450
assign d2_ldp_0_i.pr8210_555 = 1'b0;
assign d2_ldp_0_i.cmd_stb = d2_tx_stb;  assign d2_ldp_0_i.cmd_byte = d2_tx_byte;
assign d2_ldp_0_i.blip = 1'b0;  assign d2_ldp_0_i.tx_pop = d2_rx_pop;
assign d2_ldp_0_i.pause = pause_cpu;  assign d2_ldp_0_i.disc_hold = fb_seek_hold;
assign d2_ldp_0_i.post_seek_frames = post_seek_eff;  assign d2_ldp_0_i.disc_2997 = disc_2997_w;
assign d2_ldp_0_i.park_frame = 17'd0;  assign d2_ldp_0_i.status_rd = 1'b0;
assign d2_ldp_0_i.cmd_oe = 1'b1;   // LD-V1000 firmware only
assign d2_rx_valid = ldp_0_o.tx_valid;  assign d2_rx_byte = ldp_0_o.tx_byte;
assign seek_pulse_d2 = ldp_0_o.search_cmd;  assign play_end_d2 = ldp_0_o.play_end;
assign ld_frame_d2 = ldp_0_o.curr_frame;  assign ld_playing_d2 = ldp_0_o.playing;
// Text overlay feed, gated to DL2 (ldp_top already gates it to the LDP-1450 selection).
assign d2_txt_we = ldp_0_o.txt_we & brd[BRD_DL2];  assign d2_txt_line = ldp_0_o.txt_line;
assign d2_txt_col = ldp_0_o.txt_col;  assign d2_txt_glyph = ldp_0_o.txt_glyph;
assign d2_txt_on = ldp_0_o.txt_on & brd[BRD_DL2];
assign d2_txt_x = ldp_0_o.txt_x;  assign d2_txt_y = ldp_0_o.txt_y;

// D6/D7 on the DL2 controller board are the Comm2 activity LEDs to and from the
// disc player (owner's manual p.5). Stretched to ~105 ms so a single byte shows.
reg [22:0] d2_led_tx_cnt, d2_led_rx_cnt;
reg        d2_rx_valid_q;
always @(posedge CLK_CORE) begin
	if (reset) begin
		d2_led_tx_cnt <= 23'd0; d2_led_rx_cnt <= 23'd0; d2_rx_valid_q <= 1'b0;
	end else begin
		d2_rx_valid_q <= d2_rx_valid;
		if (d2_tx_stb)                    d2_led_tx_cnt <= 23'h7FFFFF;
		else if (|d2_led_tx_cnt)          d2_led_tx_cnt <= d2_led_tx_cnt - 23'd1;
		if (d2_rx_valid & ~d2_rx_valid_q) d2_led_rx_cnt <= 23'h7FFFFF;
		else if (|d2_led_rx_cnt)          d2_led_rx_cnt <= d2_led_rx_cnt - 23'd1;
	end
end
// LED_DISK[1] high takes the LED off the system's own activity indicator
// (sys_top.v: led_disk[1] ? ~led_disk[0] : ~(led_disk[0] | gp_out[29])).
assign led_disk_w = is_dl2 ? {1'b1, |d2_led_rx_cnt} : 2'b00;  // D7, Comm2 RX from the player
assign led_user_w = is_dl2 ? |d2_led_tx_cnt : dbg_led;   // D6, Comm2 TX to the player

//------------------------------------------------------------------------------
// M.A.C.H. 3 / Cobra Command / Us vs Them (Mylstar) — 8088 + Pioneer PR-8210.
// Tile+sprite overlay genlocked onto the disc picture; the board presents RGB
// already in the shared overlay space.  Sound board: mach3_sound.sv.
//------------------------------------------------------------------------------
wire signed [15:0] audio_l_m3, audio_r_m3;
wire        [16:0] ld_frame_m3;
wire               seek_pulse_m3, play_end_m3, ld_playing_m3;
wire               m3_blip, m3_overlay_en, m3_bg_pri, m3_sprbank, m3_video_en;
wire               m3_ld_cmd_stb;   // byte written to the LD command register (whole-word PR-8210 input)
wire         [7:0] m3_ld_cmd_byte;
wire        [11:0] m3_vram_a, m3_chram_a;
wire         [7:0] m3_vram_d, m3_spram_a, m3_spram_d;
wire               m3_pal_we;
wire         [4:0] m3_pal_wa;
wire         [7:0] m3_pal_wd;
wire         [7:0] m3_snd_data;
wire               m3_snd_stb;
// M.A.C.H. 3 target data: 2 KB double buffer the RV32 firmware fills from m3target.bin
// (one 1 KB packet per 53 disc frames, fw/main.c). Written in CLK_RV as 512 words, read in
// CLK_CORE a byte at a time. The packet-start toggle and its bank cross as a pair: the bank
// is written in the same RV store as the toggle and is then quiet for ~1.7 s.
wire               m3t_we;
wire         [8:0] m3t_waddr;
wire        [31:0] m3t_wdata;
wire               m3t_start_tgl, m3t_bank;
wire        [10:0] m3_tgt_addr;
reg         [31:0] m3t_ram [0:511];
reg         [31:0] m3t_q;
reg          [1:0] m3t_bsel;
reg          [7:0] m3_tgt_data;
always @(posedge CLK_RV) if (m3t_we) m3t_ram[m3t_waddr] <= m3t_wdata;
always @(posedge CLK_CORE) begin
	m3t_q       <= m3t_ram[m3_tgt_addr[10:2]];
	m3t_bsel    <= m3_tgt_addr[1:0];
	m3_tgt_data <= m3t_q >> {m3t_bsel, 3'b000};
end
reg  [2:0] m3t_tgl_s;
reg  [1:0] m3t_bank_s;
always @(posedge CLK_CORE) begin
	m3t_tgl_s  <= {m3t_tgl_s[1:0], m3t_start_tgl};
	m3t_bank_s <= {m3t_bank_s[0], m3t_bank};
end
wire m3_tgt_start = m3t_tgl_s[2] ^ m3t_tgl_s[1];

// IN1: b0 SERVICE is active LOW, b5 TILT is active LOW, the rest active HIGH.
wire [7:0] m3_in1 = {m_start2, m_start1, 1'b1, 1'b0, m_coin2, m_coin1, m_skill3, ~m_service};
// Cobra Command steers like an aircraft; OSD "Up/Down: Swapped" makes down move the sight down.
wire       m3_swap = is_cobram3 & status[41];
wire       m3_up = m3_swap ? m_down1 : m_up1, m3_dn = m3_swap ? m_up1 : m_down1;
// IN4: Us vs Them reads THREE buttons at b4-b6; the other two use b5-b6.
// Cobra Command starts a 1P/2P game from IN4[6:5] (B/A), so OR Start1/Start2 there too.
wire [7:0] m3_in4 = is_usvs
    ? {1'b0, m_skill2, m_skill1,  m_action1, m_right1, m_left1, m_down1, m_up1}
    : {1'b0, m_skill1 | (is_cobram3 & m_start1), m_action1 | (is_cobram3 & m_start2), 1'b0, m_right1, m_left1, m3_dn, m3_up};

Mach3 #(.CLK_HZ(CORE_CLK_HZ)) mach3_inst
(
    .rom_addr(m3_rom_a), .rom_data(prog_q),
    .core_clk(CLK_CORE), .reset_n(game_run & brd[BRD_MACH3]),
    .pause(pause_cpu), .is_cobra(is_cobram3),
	.nv_download(nv4_dl && brd[BRD_MACH3]), .nv_wr(ioctl_wr && ioctl_addr < 25'h1000),
	.nv_addr(ioctl_addr[11:0]), .nv_din(ioctl_dout), .nv_q(m3_file_q), .nv_request(m3_save_req),
    .in1(m3_in1), .in4(m3_in4), .dsw(dip_sw[0]),
    .track_h(8'hFF), .track_v(8'hFF),     // trackball unused by all three games
    .ioctl_addr(ioctl_addr), .ioctl_data(ioctl_dout),
    .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
    .ld_blip(m3_blip), .ld_cmd_stb(m3_ld_cmd_stb), .ld_cmd_byte(m3_ld_cmd_byte), .ld_frame(ld_frame_m3),
    .ld_video_active(~fb_seek_hold),      // no picture while the seek holds the framebuffer
    .ld_overlay_en(m3_overlay_en),
    .bg_priority(m3_bg_pri), .spritebank(m3_sprbank), .video_en(m3_video_en),
    .tgt_addr(m3_tgt_addr), .tgt_data(m3_tgt_data), .tgt_start(m3_tgt_start), .tgt_bank(m3t_bank_s[1]),
    .snd_data(m3_snd_data), .snd_stb(m3_snd_stb),
    .vram_rd_a(m3_vram_a), .vram_rd_d(m3_vram_d),
    .chram_rd_a(m3_chram_a), .chram_rd_d(),   // char RAM unused: tiles come from ROM
    .spram_rd_a(m3_spram_a), .spram_rd_d(m3_spram_d),
    .pal_we(m3_pal_we), .pal_wa(m3_pal_wa), .pal_wd(m3_pal_wd),
    .vblank(rr_vblank),
    .dbg_addr(), .dbg_type(), .dbg_halt(),

	// shared chip pool
    .mcl88_0_i(m3_mcl88_0_i), .mcl88_0_o(m3_mcl88_0_o),
    .ram0_i(m3_ram0_i), .ram0_o(ram0_o), .ram1_i(m3_ram1_i), .ram1_o(ram1_o),
    .ram2_i(m3_ram2_i), .ram2_o(ram2_o), .ram3_i(m3_ram3_i), .ram3_o(ram3_o)
);

// Its two ROMs sit behind the 8088's 40K in the shared program ROM: N1 at A000, T3 at E000 (both 8K).
wire [13:0] m3_snd_rom_a;
mach3_sound #(.CLK_HZ(CORE_CLK_HZ)) mach3_snd
(
    .clk(CLK_CORE), .reset_n(game_run & brd[BRD_MACH3]), .pause(pause_cpu), .n1_off(is_cobram3), .cmd(m3_snd_data), .cmd_stb(m3_snd_stb),
    .rom_addr(m3_snd_rom_a), .rom_data(prog_qb), .audio(audio_l_m3),
    .cpu_0_i(m3_m6502_0_i), .cpu_0_o(m6502_0_o), .cpu_1_i(m3_m6502_1_i), .cpu_1_o(m6502_1_o),
    .ay_0_i(m3_ay_0_i), .ay_0_o(ay_0_o), .jt49_0_i(m3_jt49_0_i), .jt49_0_o(jt49_0_o),
    .ram_i(m3_ram4_i), .ram_o(ram4_o)
);
assign audio_r_m3 = audio_l_m3;
assign prog_ab = brd[BRD_DL] ? dl_tr_rom_a : {1'b1, m3_snd_rom_a[13], 1'b1, m3_snd_rom_a[12:0]};

mach3_video mach3_gfx
(
    .core_clk(CLK_CORE), .reset_n(game_run & brd[BRD_MACH3]),
    .ioctl_addr(ioctl_addr), .ioctl_data(ioctl_dout),
    .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
    .bg_priority(m3_bg_pri), .spritebank(m3_sprbank),
    .video_en(m3_video_en), .genlock(m3_overlay_en),
    .pal_we(m3_pal_we), .pal_wa(m3_pal_wa), .pal_wd(m3_pal_wd),
    .vram_rd_a(m3_vram_a), .vram_rd_d(m3_vram_d),
    .spram_rd_a(m3_spram_a), .spram_rd_d(m3_spram_d),
    .ovl_hraw(rr_hpos), .ovl_vpos(ovl_sy), .ovl_ce_pix(rr_ce_pix),
    .ovl_rgb(m3_ovl_rgb), .ovl_opaque(m3_ovl_opaque),
    .chr_rom_a(m3_chr_a), .chr_rom_q(gfx_chr_q),
    .spr_rom_a(m3_spr_a), .spr_rom_q(gfx_spr_q)
);

// Gottlieb drives the PR-8210 blip from a 555, not a bit-banged loop like
// Cliff's, so this instance needs the wider one/zero boundary.  Every other
// ldp_top keeps the default and is unchanged.
// Mach 3's player is the shared ldp_0, as a PR-8210 driven by Gottlieb's 555 (1497 us bit boundary).
assign m3_ldp_0_i.player_sel = 4'd2;                       // PLAYER_PR8210
assign m3_ldp_0_i.pr8210_555 = 1'b1;
assign m3_ldp_0_i.cmd_stb = m3_ld_cmd_stb;  assign m3_ldp_0_i.cmd_byte = m3_ld_cmd_byte;
assign m3_ldp_0_i.blip = 1'b0;     // decoded from whole bytes instead (m3_ld_cmd_*), see Mach3.sv
assign m3_ldp_0_i.tx_pop = 1'b0;
assign m3_ldp_0_i.pause = pause_cpu;  assign m3_ldp_0_i.disc_hold = fb_seek_hold;
assign m3_ldp_0_i.post_seek_frames = post_seek_eff;  assign m3_ldp_0_i.disc_2997 = disc_2997_w;
assign m3_ldp_0_i.park_frame = ld_leader_w;  assign m3_ldp_0_i.status_rd = 1'b0;
assign m3_ldp_0_i.cmd_oe = 1'b1;   // LD-V1000 firmware only
assign seek_pulse_m3 = ldp_0_o.search_cmd;  assign play_end_m3 = ldp_0_o.play_end;
assign ld_frame_m3 = ldp_0_o.curr_frame;  assign ld_playing_m3 = ldp_0_o.playing;

wire [12:0] m3_chr_a, sd_chr_a;
wire [15:0] m3_spr_a;
wire  [7:0] gfx_chr_q;

wire [12:0] gfx_chr_rd_a = brd[BRD_MACH3] ? m3_chr_a : brd[BRD_GPW] ? gp_chr_a :
                           brd[BRD_AST]   ? as_chr_a : sd_chr_a;

wire gfx_chr_we = ioctl_wr & (ioctl_index == 8'd0) &
                  ((mach3_board & (ioctl_addr >= 25'h0C000) & (ioctl_addr < 25'h0E000)) |
                   (is_sdq      & (ioctl_addr >= 25'h04000) & (ioctl_addr < 25'h06000)) |
                   (is_gpw      & (ioctl_addr >= 25'h0C000) & (ioctl_addr < 25'h0D000)) |
                   (is_astron   & (ioctl_addr >= 25'h10000) & (ioctl_addr < 25'h11000)));

wire [16:0] gfx_spr_off = ioctl_addr[16:0] - 17'h0E000;
wire gfx_spr_we = ioctl_wr & (ioctl_index == 8'd0) & (mach3_board | is_rblast | is_badl | is_esh | is_istel) &
                  (ioctl_addr >= 25'h0E000) & (ioctl_addr < 25'h1E000);

dpram_dc #(.widthad_a(13)) u_gfx_chr (
    .clock_a(CLK_CORE), .address_a(gfx_chr_rd_a), .q_a(gfx_chr_q),
    .wren_a(1'b0), .data_a(8'd0),
    .clock_b(CLK_CORE), .address_b(ioctl_addr[12:0]), .data_b(ioctl_dout),
    .wren_b(gfx_chr_we), .q_b()
);

dpram_dc #(.widthad_a(16)) u_gfx_spr (
    .clock_a(CLK_CORE), .address_a(brd[BRD_IST] ? is_gfx_a : brd[BRD_ESH] ? es_gfx_a : brd[BRD_BL] ? bl_gfx_a : brd[BRD_RB] ? rb_gfx_a : m3_spr_a), .q_a(gfx_spr_q),
    .wren_a(1'b0), .data_a(8'd0),
    .clock_b(CLK_CORE), .address_b(ioctl_download ? gfx_spr_off[15:0] : {1'b1, is_tbl_a}), .data_b(ioctl_dout),
    .wren_b(gfx_spr_we), .q_b(gfx_spr_qb)
);

localparam [15:0] TXT_XM = 16'd422, TXT_XSUB = 16'd19;
localparam [15:0] TXT_YM = 16'd486, TXT_YSUB = 16'd20;
wire [23:0] d2_org_xm = {16'd0, d2_txt_x} * TXT_XM;
wire [23:0] d2_org_ym = {16'd0, d2_txt_y} * TXT_YM;
wire [15:0] d2_org_xs = d2_org_xm[23:7];
wire [15:0] d2_org_ys = d2_org_ym[23:7];
reg   [8:0] d2_org_x, d2_org_y;
always @(posedge CLK_CORE) begin
    d2_org_x <= (d2_org_xs > TXT_XSUB) ? d2_org_xs[8:0] - TXT_XSUB[8:0] : 9'd0;
    d2_org_y <= (d2_org_ys > TXT_YSUB) ? d2_org_ys[8:0] - TXT_YSUB[8:0] : 9'd0;
end
text_overlay #(.FONT_HEX("rtl/video/ldp1450_font.hex")) dl2_text (
    .clk(CLK_CORE),
    .sx(ovl_sx), .sy(ovl_sy),
    .wr(d2_txt_we), .wr_line(d2_txt_line), .wr_col(d2_txt_col), .wr_glyph(d2_txt_glyph),
    .org_x(d2_org_x), .org_y(d2_org_y),
    .enable(is_dl2 & d2_txt_on),
    .lit(d2_txt_lit)
);

// M5: GP World sprite ROM arbitrates onto DDR3 ram2 (DDRAM2_*) via ram2_arbiter
// at physical 0x30C8_0000..0x30CF_FFFF so ram1 (mpeg2video) stays 100% isolated.
wire [27:1] gp_mem_addr;
wire [15:0] gp_mem_din;
wire  [1:0] gp_mem_be;
wire        gp_mem_we;
wire        gp_mem_req;
wire        gp_mem_ack;
wire [15:0] gp_mem_dout;

gpw_spr_mem #(.BASE(28'h0C80000)) gpw_spr_ddr
(
    .clk(CLK_CORE), .en(is_gpw | is_astron),
    .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_index(ioctl_index),
    .ioctl_wait(gpw_ioctl_wait),
    .rd_req(gp_spr_req), .rd_addr(gp_spr_addr), .rd_valid(gp_spr_valid), .rd_data(gp_spr_data),
    .snd_req(gp_snd_req), .snd_addr(gp_snd_addr), .snd_valid(gp_snd_valid), .snd_data(gp_snd_data),
    .mem_addr(gp_mem_addr), .mem_din(gp_mem_din), .mem_be(gp_mem_be), .mem_we(gp_mem_we),
    .mem_req(gp_mem_req), .mem_ack(gp_mem_ack), .mem_dout(gp_mem_dout)
);

`else
// M1-M4 DL/SA/TQ prototype tie-offs for gated-off boards & external SDRAM
wire signed [15:0] audio_l_cl = 16'sd0, audio_r_cl = 16'sd0;
wire signed [15:0] audio_l_sd = 16'sd0, audio_r_sd = 16'sd0;
wire signed [15:0] audio_l_gp = 16'sd0, audio_r_gp = 16'sd0;
wire signed [15:0] audio_l_as = 16'sd0, audio_r_as = 16'sd0;
wire         [7:0] as_disc_gain = 8'd255;
wire signed [15:0] audio_l_m3 = 16'sd0, audio_r_m3 = 16'sd0;
wire signed [15:0] d2_audio   = 16'sd0;
wire signed [15:0] audio_l_rb = 16'sd0, audio_r_rb = 16'sd0;
wire        [16:0] ld_frame_rb = 17'd0;
wire               seek_pulse_rb = 1'b0, play_end_rb = 1'b0, ld_playing_rb = 1'b0, dbg_led_rb = 1'b0;
wire        [16:0] ld_frame_cl = 17'd0, ld_frame_sd = 17'd0, ld_frame_gp = 17'd0;
wire        [16:0] ld_frame_as = 17'd0, ld_frame_d2 = 17'd0, ld_frame_m3 = 17'd0;
wire               seek_pulse_cl = 1'b0, seek_pulse_sd = 1'b0, seek_pulse_gp = 1'b0;
wire               seek_pulse_as = 1'b0, seek_pulse_d2 = 1'b0, seek_pulse_m3 = 1'b0;
wire               play_end_cl = 1'b0, play_end_sd = 1'b0, play_end_gp = 1'b0;
wire               play_end_as = 1'b0, play_end_d2 = 1'b0, play_end_m3 = 1'b0;
wire               ld_playing_cl = 1'b0, ld_playing_sd = 1'b0, ld_playing_gp = 1'b0;
wire               ld_playing_as = 1'b0, ld_playing_d2 = 1'b0, ld_playing_m3 = 1'b0;
wire               dbg_led_cl = 1'b0, dbg_led_sd = 1'b0, dbg_led_gp = 1'b0, dbg_led_as = 1'b0;

assign {cl_rom_a, sd_rom_a, d2_rom_a, m3_rom_a, gp_rom_a, as_rom_a, rb_rom_a, bl_rom_a} = '0;
assign bl_ldp_0_i = '0; assign bl_ram0_i = '0; assign bl_ram1_i = '0;
assign es_ldp_0_i = '0; assign es_ram0_i = '0; assign es_ram1_i = '0; assign es_z80w_0_i = '0;
assign is_ldp_0_i = '0; assign is_ram0_i = '0; assign is_ram1_i = '0; assign is_z80w_0_i = '0; assign is_z80_1_i = '0;
assign rb_ldp_0_i = '0; assign rb_ay_0_i = '0; assign rb_ram0_i = '0; assign rb_ram1_i = '0; assign rb_ram2_i = '0;
assign cl_z80w_0_i = '0; assign sd_z80w_0_i = '0; assign gp_z80w_0_i = '0; assign as_z80w_0_i = '0;
assign cl_ldp_0_i  = '0; assign sd_ldp_0_i  = '0; assign gp_ldp_0_i  = '0;
assign as_ldp_0_i  = '0; assign d2_ldp_0_i  = '0; assign m3_ldp_0_i  = '0;
assign cl_ram0_i   = '0; assign sd_ram0_i   = '0; assign gp_ram0_i   = '0; assign m3_ram0_i = '0; assign as_ram0_i = '0;
assign cl_ram1_i   = '0; assign sd_ram1_i   = '0; assign gp_ram1_i   = '0; assign m3_ram1_i = '0; assign as_ram1_i = '0;
assign gp_ram2_i   = '0; assign m3_ram2_i   = '0; assign as_ram2_i   = '0;
assign gp_ram3_i   = '0; assign m3_ram3_i   = '0; assign as_ram3_i   = '0;
assign gp_ram4_i   = '0; assign as_ram4_i   = '0; assign m3_ram4_i   = '0; assign m3_ay_0_i   = '0;
assign prog_ab     = dl_tr_rom_a;

assign cliff_ovl_color  = 4'd0;  assign cliff_ovl_opaque = 1'b0;
assign sdq_ovl_rgb      = 24'd0; assign sdq_ovl_opaque   = 1'b0;
assign gpw_ovl_rgb      = 24'd0; assign gpw_ovl_opaque   = 1'b0;
assign ast_ovl_rgb      = 24'd0; assign ast_ovl_opaque   = 1'b0;
assign rb_ovl_rgb       = 24'd0; assign rb_ovl_opaque    = 1'b0;
assign bl_ovl_rgb       = 24'd0; assign bl_ovl_opaque    = 1'b0;
assign es_ovl_rgb       = 24'd0; assign es_ovl_opaque    = 1'b0;
assign is_ovl_rgb       = 24'd0; assign is_ovl_opaque    = 1'b0;
assign m3_ovl_rgb       = 24'd0; assign m3_ovl_opaque    = 1'b0;
assign d2_txt_lit       = 1'b0;

wire [27:1] gp_mem_addr = 27'd0;
wire [15:0] gp_mem_din  = 16'd0;
wire  [1:0] gp_mem_be   = 2'd0;
wire        gp_mem_we   = 1'b0;
wire        gp_mem_req  = 1'b0;
wire        gp_mem_ack;
wire [15:0] gp_mem_dout;

assign gpw_ioctl_wait   = 1'b0;
assign d2_sd_ioctl_wait = 1'b0;
assign d2_cal_hold      = 1'b0;
assign cal_ph           = 7'd0;
assign cal_tgl          = 1'b0;
assign led_disk_w       = 2'b00;
assign led_user_w       = dbg_led;

assign SDRAM_DQ         = 16'hZZZZ;
assign SDRAM_A          = 13'd0;
assign SDRAM_BA         = 2'd0;
assign SDRAM_DQML       = 1'b1;
assign SDRAM_DQMH       = 1'b1;
assign SDRAM_nCS        = 1'b1;
assign SDRAM_nWE        = 1'b1;
assign SDRAM_nRAS       = 1'b1;
assign SDRAM_nCAS       = 1'b1;
assign SDRAM_CKE        = 1'b0;
`endif

// One 64K program ROM for every board.  Only one board leaves reset, so its
// address wins the mux above and the other boards' addresses are don't-care.
dpram_dc #(.widthad_a(16)) u_prog_rom (
    .clock_a(CLK_CORE), .address_a(prog_rd_a), .q_a(prog_q),
    .wren_a(1'b0), .data_a(8'd0),
    .clock_b(CLK_CORE), .address_b(ioctl_download ? ioctl_addr[15:0] : prog_ab), .data_b(ioctl_dout),
    .wren_b(prog_we), .q_b(prog_qb)
);

// ---- shared outputs: whichever board is running ----
assign audio_l           = brd[BRD_IST] ? audio_l_is : brd[BRD_ESH] ? audio_l_es : brd[BRD_BL] ? audio_l_bl : brd[BRD_RB] ? audio_l_rb : brd[BRD_AST] ? audio_l_as : brd[BRD_GPW] ? audio_l_gp : brd[BRD_MACH3] ? audio_l_m3   : brd[BRD_DL2] ? d2_audio      : brd[BRD_CLIFF] ? audio_l_cl    : brd[BRD_SDQ] ? audio_l_sd    : audio_l_dl;
assign audio_r           = brd[BRD_IST] ? audio_r_is : brd[BRD_ESH] ? audio_r_es : brd[BRD_BL] ? audio_r_bl : brd[BRD_RB] ? audio_r_rb : brd[BRD_AST] ? audio_r_as : brd[BRD_GPW] ? audio_r_gp : brd[BRD_MACH3] ? audio_r_m3   : brd[BRD_DL2] ? d2_audio      : brd[BRD_CLIFF] ? audio_r_cl    : brd[BRD_SDQ] ? audio_r_sd    : audio_r_dl;
assign ld_curr_frame_top = brd[BRD_IST] ? ld_frame_is : brd[BRD_ESH] ? ld_frame_es : brd[BRD_BL] ? ld_frame_bl : brd[BRD_RB] ? ld_frame_rb : brd[BRD_SINGE] ? ldp_0_o.curr_frame : brd[BRD_AST] ? ld_frame_as : brd[BRD_GPW] ? ld_frame_gp : brd[BRD_MACH3] ? ld_frame_m3  : brd[BRD_DL2] ? ld_frame_d2   : brd[BRD_CLIFF] ? ld_frame_cl   : brd[BRD_SDQ] ? ld_frame_sd   : ld_frame_dl;
assign fb_seek_pulse     = brd[BRD_IST] ? seek_pulse_is : brd[BRD_ESH] ? seek_pulse_es : brd[BRD_BL] ? seek_pulse_bl : brd[BRD_RB] ? seek_pulse_rb : brd[BRD_SINGE] ? ldp_0_o.search_cmd : brd[BRD_AST] ? seek_pulse_as : brd[BRD_GPW] ? seek_pulse_gp : brd[BRD_MACH3] ? seek_pulse_m3: brd[BRD_DL2] ? seek_pulse_d2 : brd[BRD_CLIFF] ? seek_pulse_cl : brd[BRD_SDQ] ? seek_pulse_sd : seek_pulse_dl;
assign fb_play_end       = brd[BRD_IST] ? play_end_is : brd[BRD_ESH] ? play_end_es : brd[BRD_BL] ? play_end_bl : brd[BRD_RB] ? play_end_rb : brd[BRD_SINGE] ? ldp_0_o.play_end   : brd[BRD_AST] ? play_end_as : brd[BRD_GPW] ? play_end_gp : brd[BRD_MACH3] ? play_end_m3  : brd[BRD_DL2] ? play_end_d2   : brd[BRD_CLIFF] ? play_end_cl   : brd[BRD_SDQ] ? play_end_sd   : play_end_dl;
assign ld_playing_top    = brd[BRD_IST] ? ld_playing_is : brd[BRD_ESH] ? ld_playing_es : brd[BRD_BL] ? ld_playing_bl : brd[BRD_RB] ? ld_playing_rb : brd[BRD_SINGE] ? ldp_0_o.playing    : brd[BRD_AST] ? ld_playing_as : brd[BRD_GPW] ? ld_playing_gp : brd[BRD_MACH3] ? ld_playing_m3: brd[BRD_DL2] ? ld_playing_d2 : brd[BRD_CLIFF] ? ld_playing_cl : brd[BRD_SDQ] ? ld_playing_sd : ld_playing_dl;
// DL2 drives LED_USER from its own Comm2 counters below, so its leg is 0 rather than
// falling through to Dragon's Lair's heartbeat.
assign dbg_led           = brd[BRD_IST] ? dbg_led_is : brd[BRD_ESH] ? dbg_led_es : brd[BRD_BL] ? dbg_led_bl : brd[BRD_RB] ? dbg_led_rb : brd[BRD_AST] ? dbg_led_as : brd[BRD_GPW] ? dbg_led_gp : brd[BRD_MACH3] ? 1'b0 : brd[BRD_DL2] ? 1'b0          : brd[BRD_CLIFF] ? dbg_led_cl    : brd[BRD_SDQ] ? dbg_led_sd    : dbg_led_dl;
// The scoreboard band and the Space Ace skill select belong to the Dragon's Lair board only.
// Thayer's Quest: the boot-hang diagnostic field (LD status / search digits in slots 0-7, 2026-09-13)
// was removed 2026-10-18; the band shows the game's own digits again.  These debug outputs of
// DragonsLair stay connected but unused.
wire  [7:0] dbg_ld_status_dl;
wire        dbg_d0_seen_dl;
wire [19:0] dbg_seek_digits_dl;

assign led_digits_flat   = brd[BRD_DL] ? led_digits_dl : 64'd0;
assign skill_level       = brd[BRD_DL] ? skill_dl      : 2'd0;

assign sb_on = status[31] & brd[BRD_DL] & ~is_thayers;
scoreboard_tx #(.CLK_HZ(CORE_CLK_HZ)) scoreboard_inst
(
    .clk(CLK_CORE), .enable(sb_on), .ace(is_spaceace),
    .digits(led_digits_flat), .skill(skill_level), .tx(sb_tx)
);

// MiSTer NVRAM index 4 is per-launcher: every board answers with its own file.
wire [7:0] nv_ioctl_din;
wire       nv_upload_req;
`ifdef ENABLE_ALL_BOARDS
assign ioctl_din = brd[BRD_SDQ] ? sdq_file_q : brd[BRD_ESH] ? es_file_q : brd[BRD_CLIFF] ? cl_file_q : brd[BRD_GPW] ? gp_file_q :
                   brd[BRD_RB] ? rb_file_q : brd[BRD_BL] ? bl_file_q : brd[BRD_MACH3] ? m3_file_q : nv_ioctl_din;
wire save_req = (brd[BRD_SDQ] && sdq_save_req) || (brd[BRD_ESH] && es_save_req) || (brd[BRD_CLIFF] && cl_save_req) ||
                          (brd[BRD_GPW] && gp_save_req) || (brd[BRD_RB] && rb_save_req) || (brd[BRD_BL] && bl_save_req) ||
                          (brd[BRD_MACH3] && m3_save_req) ||
                          (brd[BRD_SINGE] && nv_upload_req);
`else
assign ioctl_din = nv_ioctl_din;
wire save_req = brd[BRD_SINGE] && nv_upload_req;
`endif
// OSD "Autosave Scores". MiSTer writes the file when the OSD is next opened after this pulse. A change made while it is off
// is remembered and saved once it is switched on.
reg save_pend = 1'b0, save_pulse = 1'b0;
always @(posedge CLK_CORE) begin
	save_pulse <= 1'b0;
	if (save_req) save_pend <= 1'b1;
	else if (nv4_dl) save_pend <= 1'b0;
	else if (save_pend && !status[42]) begin save_pend <= 1'b0; save_pulse <= 1'b1; end
end
assign ioctl_upload_req = save_pulse;

`ifdef MISTER_FB
assign FB_EN     = 1'b0;
assign FB_FORMAT = 5'b00100;
assign FB_WIDTH  = 12'd320;
assign FB_HEIGHT = 12'd240;
assign FB_BASE   = 32'h30000000;
assign FB_STRIDE = 14'd640;
`endif

// ============================================================================
// RV32IMC Soft-Core (DDR3 ram2 @ 80 MHz) + Stripped MPEG-2 (DDR3 ram1 @ 90 MHz)
// ============================================================================
// DDR3 ram1 (DDRAM_*) is 100% exclusively owned by mem_shim_burst for
// mpeg2video reference & display framebuffers (zero read-arbitration contention).
// DDR3 ram2 (DDRAM2_*) is dedicated to rv32_subsys (Hazard3 RV32IMC + D-cache).
`ifdef CHD_VIDEO
assign DDRAM_CLK = clk_dec_81;
`else
assign DDRAM_CLK = clk_mem_90;
`endif

wire signed [15:0] rv_pcm_l, rv_pcm_r;
wire signed [15:0] rv_sfx_l, rv_sfx_r;
wire signed [15:0] chd_aud_l, chd_aud_r;
wire               chd_pal_mode;
`ifdef CHD_VIDEO
wire signed [16:0] chd_mix_l = chd_aud_l + rv_sfx_l;
wire signed [16:0] chd_mix_r = chd_aud_r + rv_sfx_r;
wire signed [15:0] pcm_l = (chd_mix_l > 17'sd32767) ? 16'sd32767 : (chd_mix_l < -17'sd32768) ? -16'sd32768 : chd_mix_l[15:0];
wire signed [15:0] pcm_r = (chd_mix_r > 17'sd32767) ? 16'sd32767 : (chd_mix_r < -17'sd32768) ? -16'sd32768 : chd_mix_r[15:0];
`else
wire signed [15:0] pcm_l = rv_pcm_l;
wire signed [15:0] pcm_r = rv_pcm_r;
`endif
// Astron Belt's sound board fades the disc's sound; every other game passes it unchanged.
reg  signed [24:0] pcm_l_m, pcm_r_m;
always @(posedge CLK_CORE) begin
	pcm_l_m <= pcm_l * $signed({1'b0, as_disc_gain});
	pcm_r_m <= pcm_r * $signed({1'b0, as_disc_gain});
end
wire               pcm_fade = brd[BRD_AST] & (as_disc_gain != 8'd255);
assign pcm_l_f = pcm_fade ? pcm_l_m[23:8] : pcm_l;
assign pcm_r_f = pcm_fade ? pcm_r_m[23:8] : pcm_r;
wire               rv_video_ready;
wire               rv_disc_2997;
wire        [15:0] rv_disc_leader;
wire               rv_aud_primed;

assign disc_2997_w   = is_thayers | is_dl2 | is_gpw | is_astron | is_singe | is_rblast | is_badl | is_esh | is_istel | rv_disc_2997;
assign ld_leader_w   = (is_spaceace | is_dl2 | is_singe | is_rblast | is_esh | is_istel) ? 17'd0 : 17'd151;
// M4: RV32IMC asserts rv_video_ready only after BOTH MPEG-2 preroll_done AND
// Tremor AUDIO_PCM_FIFO priming (when SC1 .ogg is mounted), releasing A/V in sync.
assign fb_aud_primed = 1'b1;

// MPEG-2 active-low reset (survives OSD DIP writes so HDMI/CRT sync never drops)
wire mpeg_rst_n = locked & mpeg_pll_locked & ~(RESET | status[0] | buttons[1]);

reg [1:0] mem_rst_sync;
`ifdef CHD_VIDEO
always @(posedge clk_dec_81 or negedge mpeg_rst_n) begin
`else
always @(posedge clk_mem_90 or negedge mpeg_rst_n) begin
`endif
    if (!mpeg_rst_n) mem_rst_sync <= 2'b00;
    else             mem_rst_sync <= {mem_rst_sync[0], 1'b1};
end
wire mem_rst_n = mem_rst_sync[1];

// ---- RV32IMC VLDP Seek & Audio Subsystem (CLK_CORE = 80 MHz, DDRAM2_*) ----
wire        dma_sd_ack, dma_sd_buff_wr, dma_sd_rd;
wire [31:0] dma_sd_lba;
wire  [5:0] dma_sd_blk_cnt;

wire        rv_hdr_wr;
wire  [7:0] rv_hdr_addr, rv_hdr_wdata;
wire  [8:0] rv_hdr_len;
wire        rv_dma_start, rv_dma_stop, rv_dma_inject_hdr, rv_dma_append_end;
wire [31:0] rv_dma_lba, rv_dma_max_bytes;
wire  [8:0] rv_dma_byte_off;
wire        rv_cdc_flush, rv_auto_linear;
wire        strm_busy, strm_eof;

wire        rv_soft_flush_dec, rv_vbuf_flush_dec, rv_preroll_load_dec, rv_fw_pause_dec;
wire        rv_disp_quiesce_dec, rv_disp_keep_dec, mpeg_disp_quiesced_dec;   // seek hold
wire  [5:0] rv_preroll_cnt_dec;
wire        mpeg_preroll_done_dec, mpeg_preroll_active_dec;
wire  [5:0] mpeg_dbg_preroll_cnt_dec;
wire [31:0] mpeg_dbg_seek_dec;   // decoder state for a preroll timeout (MMIO 0x21C)

// ---- DDR3 ram2 Arbiter (RV32IMC + GP World Sprite ROM; ram1 stays 100% isolated) ----
wire        rv_ddr2_clk;
wire [28:0] rv_ddr2_addr;
wire  [7:0] rv_ddr2_burstcnt;
wire        rv_ddr2_rd, rv_ddr2_we;
wire [63:0] rv_ddr2_din, rv_ddr2_dout;
wire  [7:0] rv_ddr2_be;
wire        rv_ddr2_dout_ready, rv_ddr2_busy;

ram2_arbiter u_ram2_arb (
    .clk_rv           (CLK_RV),
    .reset            (RESET | buttons[1]),   // NOT on ioctl_download, NOT on status[0]: GP World's sprite ROM
                                         // is written THROUGH this arbiter during the download, and MiSTer
                                         // Main holds status[0] (reset) for the whole MRA load. Held in
                                         // reset the arbiter never acked: gpw_spr_mem held ioctl_wait until
                                         // its 1 ms write timeout on every one of the 192 KB of sprite
                                         // bytes (a ~200 s load) and no sprite byte reached DDR. The RV32
                                         // is in reset then (reset above), so it cannot hold the bus.

    .rv_addr          (rv_ddr2_addr),
    .rv_burstcnt      (rv_ddr2_burstcnt),
    .rv_rd            (rv_ddr2_rd),
    .rv_we            (rv_ddr2_we),
    .rv_din           (rv_ddr2_din),
    .rv_be            (rv_ddr2_be),
    .rv_dout          (rv_ddr2_dout),
    .rv_dout_ready    (rv_ddr2_dout_ready),
    .rv_busy          (rv_ddr2_busy),

    .gp_mem_addr      (gp_mem_addr),
    .gp_mem_din       (gp_mem_din),
    .gp_mem_be        (gp_mem_be),
    .gp_mem_we        (gp_mem_we),
    .gp_mem_req       (gp_mem_req),
    .gp_mem_ack       (gp_mem_ack),
    .gp_mem_dout      (gp_mem_dout),

    .DDRAM2_CLK       (DDRAM2_CLK),
    .DDRAM2_ADDR      (DDRAM2_ADDR),
    .DDRAM2_BURSTCNT  (DDRAM2_BURSTCNT),
    .DDRAM2_RD        (DDRAM2_RD),
    .DDRAM2_WE        (DDRAM2_WE),
    .DDRAM2_DIN       (DDRAM2_DIN),
    .DDRAM2_BE        (DDRAM2_BE),
    .DDRAM2_DOUT      (DDRAM2_DOUT),
    .DDRAM2_DOUT_READY(DDRAM2_DOUT_READY),
    .DDRAM2_BUSY      (DDRAM2_BUSY)
);

rv32_subsys #(
    .FW_HEX      ("rtl/rv32/fw_rom.hex"),
    .CORE_CLK_HZ (CORE_CLK_HZ)
) u_rv32 (
    .clk_core                 (CLK_CORE),
    .clk_rv                   (CLK_RV),
    .reset                    (rv32_reset),
    .clk_dec                  (clk_dec_81),
    .mpeg_rst_n               (mpeg_rst_n),

    .DDRAM2_CLK               (rv_ddr2_clk),
    .DDRAM2_ADDR              (rv_ddr2_addr),
    .DDRAM2_BURSTCNT          (rv_ddr2_burstcnt),
    .DDRAM2_RD                (rv_ddr2_rd),
    .DDRAM2_WE                (rv_ddr2_we),
    .DDRAM2_DIN               (rv_ddr2_din),
    .DDRAM2_BE                (rv_ddr2_be),
    .DDRAM2_DOUT              (rv_ddr2_dout),
    .DDRAM2_DOUT_READY        (rv_ddr2_dout_ready),
    .DDRAM2_BUSY              (rv_ddr2_busy),

    .img_mounted              (sd_img_mounted),
    .img_size                 (sd_img_size),
    .sd_lba_0                 (sd_lba_arr[0]),
    .sd_lba_1                 (sd_lba_arr[1]),
    .sd_lba_2                 (sd_lba_arr[2]),
    .sd_blk_cnt_0             (sd_blk_cnt_arr[0]),
    .sd_blk_cnt_1             (sd_blk_cnt_arr[1]),
    .sd_blk_cnt_2             (sd_blk_cnt_arr[2]),
    .sd_rd                    (sd_rd_bus),
    .sd_ack                   (sd_ack_bus),
    .sd_buff_addr             (sd_buff_addr),
    .sd_buff_dout             (sd_buff_dout),
    .sd_buff_wr               (sd_buff_wr),

    .dma_sd_ack               (dma_sd_ack),
    .dma_sd_buff_wr           (dma_sd_buff_wr),
    .dma_sd_lba               (dma_sd_lba),
    .dma_sd_blk_cnt           (dma_sd_blk_cnt),
    .dma_sd_rd                (dma_sd_rd),

    .hdr_wr                   (rv_hdr_wr),
    .hdr_addr                 (rv_hdr_addr),
    .hdr_wdata                (rv_hdr_wdata),
    .hdr_len                  (rv_hdr_len),
    .dma_start                (rv_dma_start),
    .dma_stop                 (rv_dma_stop),
    .dma_lba                  (rv_dma_lba),
    .dma_byte_off             (rv_dma_byte_off),
    .dma_max_bytes            (rv_dma_max_bytes),
    .dma_inject_hdr           (rv_dma_inject_hdr),
    .dma_append_seq_end       (rv_dma_append_end),
    .cdc_flush                (rv_cdc_flush),
    .fw_auto_linear           (rv_auto_linear),
    .dma_busy                 (strm_busy),
    .dma_eof                  (strm_eof),

    .mpeg_soft_flush_dec      (rv_soft_flush_dec),
    .mpeg_vbuf_flush_dec      (rv_vbuf_flush_dec),
    .mpeg_preroll_load_dec    (rv_preroll_load_dec),
    .mpeg_preroll_cnt_dec     (rv_preroll_cnt_dec),
    .mpeg_fw_pause_dec        (rv_fw_pause_dec),
    .mpeg_disp_quiesce_dec    (rv_disp_quiesce_dec),
    .mpeg_disp_keep_dec       (rv_disp_keep_dec),
    .mpeg_disp_quiesced_dec   (mpeg_disp_quiesced_dec),
    .mpeg_preroll_done_dec    (mpeg_preroll_done_dec),
    .mpeg_preroll_active_dec  (mpeg_preroll_active_dec),
    .mpeg_busy_dec            (mpeg_busy),
    .mpeg_video_live_dec      (mpeg_video_live),
    .mpeg_dbg_preroll_cnt_dec (mpeg_dbg_preroll_cnt_dec),
    .mpeg_dbg_seek_dec        (mpeg_dbg_seek_dec),

    .ld_curr_frame            (ld_curr_frame_top),
    .ld_seek_target           (ldp_0_seek_tgt),
    .ld_leader_ovr            ({leader_ovr_v, leader_ovr_r}),
    .fb_seek_edge             (fb_seek_edge),
    .ld_playing               (ld_playing_top),
    .pause_cpu                (pause_cpu),
    .fb_seek_hold             (fb_seek_hold),
    .game_mod                 (game_mod),
    .clip_end                 (rv_clip_end),
    .tgt_we                   (m3t_we),
    .tgt_waddr                (m3t_waddr),
    .tgt_wdata                (m3t_wdata),
    .tgt_start_tgl            (m3t_start_tgl),
    .tgt_bank                 (m3t_bank),
    .singe_pos                (singe_pos),
    .singe_btn                (singe_btn),
    .singe_ana                (singe_ana),
    .ld_squelch               (ldp_0_squelch),
    .ld_dbg_op                (ldp_0_dbg_op),
    .ld_dbg_host              (ldp_0_dbg_host),
    .nv_ioctl_download        (hps_ioctl_download && !brd[BRD_SDQ] && !brd[BRD_ESH]),
    .nv_ioctl_upload          (ioctl_upload),
    .nv_ioctl_index           (hps_ioctl_index),
    .nv_ioctl_addr            (hps_ioctl_addr),
    .nv_ioctl_dout            (hps_ioctl_dout),
    .nv_ioctl_wr              (hps_ioctl_wr),
    .nv_ioctl_din             (nv_ioctl_din),
    .nv_upload_req            (nv_upload_req),
    .ovl_hraw                 (rr_hpos[9:0]),
    .ovl_ce_pix               (rr_ce_pix),
    .ovl_sy                   (ovl_sy[7:0]),
    .ovl_sy_nx                (ovl_sy_nx[7:0]),
    .singe_ovl_rgb            (singe_ovl_rgb),
    .singe_ovl_opaque         (singe_ovl_opaque),
    .ldx_act                  (ldx_act),
    .ldx_op                   (ldx_op),
    .ldx_arg                  (ldx_arg),
    .ch_en                    (ldp_0_aud_en),

    .video_ready              (rv_video_ready),
    .disc_2997                (rv_disc_2997),
    .disc_leader              (rv_disc_leader),
    .aud_primed               (rv_aud_primed),
    .pcm_l                    (rv_pcm_l),
    .pcm_r                    (rv_pcm_r),
    .sfx_pcm_l                (rv_sfx_l),
    .sfx_pcm_r                (rv_sfx_r),
    .dbg_scratch              (),

    .rv_ioctl_download        (rv_ioctl_download),
    .rv_ioctl_index           (rv_ioctl_index),
    .rv_ioctl_addr            (rv_ioctl_addr),
    .rv_ioctl_dout            (rv_ioctl_dout),
    .rv_ioctl_wr              (rv_ioctl_wr),
    .ext_ioctl_wait           (ext_ioctl_wait),
    .hps_dip_valid            (hps_dip_valid),
    .mra_prog                 (mra_prog),
    .hps_ioctl_download       (hps_ioctl_download),
    .rv_self_rst              (rv_self_rst)
);

// ---- Hardware SD -> ES-FIFO DMA Streamer (CLK_CORE 80 MHz) -> vidfeed_cdc -> mpeg2video ----
`ifdef CHD_VIDEO
wire [7:0]  mpeg_r, mpeg_g, mpeg_b;
wire        mpeg_pixel_en;
wire        mpeg_hsync, mpeg_vsync;
wire [11:0] mpeg_h_pos_al, mpeg_v_pos_al;
wire        mpeg_hb_al, mpeg_vb_al;
wire        mpeg_video_live;
wire [13:0] mpeg_hsz_dec;
wire [13:0] mpeg_vsz_dec;
wire        mpeg_busy = 1'b0;

assign dma_sd_lba               = 32'd0;
assign dma_sd_blk_cnt           = 6'd0;
assign dma_sd_rd                = 1'b0;
assign strm_busy                = 1'b0;
assign strm_eof                 = 1'b0;
assign mpeg_disp_quiesced_dec   = 1'b1;
assign mpeg_preroll_done_dec    = 1'b1;
assign mpeg_preroll_active_dec  = 1'b0;
assign mpeg_dbg_preroll_cnt_dec = 16'd0;
assign mpeg_dbg_seek_dec        = 32'd0;

chd_video_top #(.LEADIN(17'd900)) u_chd_video (
    .clk_core       (CLK_CORE),
    .clk_mem        (clk_dec_81),
    .dot_clk        (clk_vid_27),
    .reset_core     (reset),
    .rst_mem_n      (mem_rst_n),
    .rst_dot_n      (dot_rst_n),

    .ldv_track      (ldp_0_ldv_track),
    .ldv_fieldnum   (ldp_0_ldv_fnum),
    .ldv_fetch      (ldp_0_ldv_fetch),
    .ldv_use_fw     (ldp_0_ldv_use_fw),
    .ldv_sub_fld    (ldp_0_ldv_sub_fld),
    .game_mod       (game_mod),
    .ldp_playing    (ldp_0_playing),
    .ldv_squelch    ({ldp_0_chd_vsq, ldp_0_squelch[1:0]}),
    .ldp_aud_en     (ldp_0_aud_en),
    .pause_cpu      (pause_cpu),
    .seek_pulse     (fb_seek_edge),
    .vid_timing     (vt_dot),
    .disp_shrink    (shrink_dot),

    .avld_en        (chd_avld_en),
    .avld_valid     (chd_avld_valid),
    .avld_line1718  (chd_avld_l1718),
    .avld_pic_bin   (chd_avld_pic),
    .chd_vsync_tick (chd_vsync_tick),
    .chd_pal_mode   (chd_pal_mode),
    .chd_seek_ready (chd_seek_ready),

    .aud_l          (chd_aud_l),
    .aud_r          (chd_aud_r),

    .vid_r          (mpeg_r),
    .vid_g          (mpeg_g),
    .vid_b          (mpeg_b),
    .vid_pixel_en   (mpeg_pixel_en),
    .vid_hsync      (mpeg_hsync),
    .vid_vsync      (mpeg_vsync),
    .vid_h_pos_al   (mpeg_h_pos_al),
    .vid_v_pos_al   (mpeg_v_pos_al),
    .vid_hb_al      (mpeg_hb_al),
    .vid_vb_al      (mpeg_vb_al),
    .vid_live       (mpeg_video_live),
    .vid_hsz        (mpeg_hsz_dec),
    .vid_vsz        (mpeg_vsz_dec),

    .ddr3_addr          (DDRAM_ADDR),
    .ddr3_burstcnt      (DDRAM_BURSTCNT),
    .ddr3_read          (DDRAM_RD),
    .ddr3_write         (DDRAM_WE),
    .ddr3_writedata     (DDRAM_DIN),
    .ddr3_byteenable    (DDRAM_BE),
    .ddr3_readdata      (DDRAM_DOUT),
    .ddr3_readdatavalid (DDRAM_DOUT_READY),
    .ddr3_waitrequest   (DDRAM_BUSY)
);
`else
assign chd_avld_en    = 1'b0;
assign chd_avld_valid = 1'b0;
assign chd_avld_l1718 = 24'd0;
assign chd_avld_pic   = 17'd0;
assign chd_seek_ready = 1'b1;
assign chd_vsync_tick = 1'b0;
assign chd_pal_mode   = 1'b0;
assign chd_aud_l      = 16'sd0;
assign chd_aud_r      = 16'sd0;

wire [7:0] es_wr_data;
wire       es_wr_valid;
wire       es_wr_ready;

m2v_es_streamer u_m2v_strm (
    .clk                (CLK_CORE),
    .reset              (rv32_reset),
    .auto_linear        (rv_auto_linear),

    .img_mounted        (sd_img_mounted[0]),
    .img_size           (sd_img_size),
    .sd_lba             (dma_sd_lba),
    .sd_blk_cnt         (dma_sd_blk_cnt),
    .sd_rd              (dma_sd_rd),
    .sd_ack             (dma_sd_ack),
    .sd_buff_addr       (sd_buff_addr),
    .sd_buff_dout       (sd_buff_dout),
    .sd_buff_wr         (dma_sd_buff_wr),

    .hdr_wr             (rv_hdr_wr),
    .hdr_addr           (rv_hdr_addr),
    .hdr_wdata          (rv_hdr_wdata),
    .hdr_len            (rv_hdr_len),

    .dma_start          (rv_dma_start),
    .dma_stop           (rv_dma_stop),
    .dma_lba            (rv_dma_lba),
    .dma_byte_off       (rv_dma_byte_off),
    .dma_max_bytes      (rv_dma_max_bytes),
    .dma_inject_hdr     (rv_dma_inject_hdr),
    .dma_append_seq_end (rv_dma_append_end),

    .busy               (strm_busy),
    .eof_reached        (strm_eof),
    .bytes_sent         (),

    .es_data            (es_wr_data),
    .es_valid           (es_wr_valid),
    .es_ready           (es_wr_ready)
);

wire [7:0] dec_stream_data;
wire       dec_stream_valid;
wire       mpeg_busy;

vidfeed_cdc u_vidfeed_cdc (
    .rst_n    (mpeg_rst_n && !rv_cdc_flush),
    .wr_clk   (CLK_CORE),
    .wr_data  (es_wr_data),
    .wr_valid (es_wr_valid),
    .wr_ready (es_wr_ready),
    .rd_clk   (clk_dec_81),
    .rd_data  (dec_stream_data),
    .rd_valid (dec_stream_valid),
    .rd_ready (~mpeg_busy)
);

// ---- Runtime Modeline Sequencer (clk_dec_81 domain) ----
// The three picture timings:
//   0: HDMI 480p (720x480p @ 59.94 Hz, 858x525 @ 27 MHz)
//   1: CRT 480i  (720x480i @ 59.94 Hz, 15.734 kHz interlaced fields w/ halfline=429, pixrep)
//   2: CRT 240p  (720x240p @ 60.05 Hz, 15.734 kHz progressive 262-line scanlines, pixrep)
localparam [3:0] REG_WR_HOR      = 4'h1;
localparam [3:0] REG_WR_HOR_SYNC = 4'h2;
localparam [3:0] REG_WR_VER      = 4'h3;
localparam [3:0] REG_WR_VER_SYNC = 4'h4;
localparam [3:0] REG_WR_VID_MODE = 4'h5;
localparam [3:0] REG_WR_TRICK    = 4'hb;

wire        mpeg_sync_rst;
wire [13:0] mpeg_hsz_dec;
wire [13:0] mpeg_vsz_dec;

reg  [2:0]  dec_rdy_cnt;
always @(posedge clk_dec_81) begin
    if (!mpeg_rst_n || !mpeg_sync_rst) dec_rdy_cnt <= 3'd0;
    else if (dec_rdy_cnt != 3'd7)      dec_rdy_cnt <= dec_rdy_cnt + 3'd1;
end
wire dec_ready = (dec_rdy_cnt == 3'd7);

reg [1:0] vt_s1, vt_s2, vt_prev;
reg       vt_init;
reg       seq_run;
// CRT H/V offset: the sync pulses move, the picture data does not. + is right / down, like the other cores' options of that name.
// One H step is 2 of 858 dots (0.15 us), one V step is one line. Down ends at +3: the vertical sync may not start inside the picture.
reg  [7:0] co_s1, co_s2, co;             // {V, H} menu entries
wire signed [5:0] co_h = {{2{co[3]}}, co[3:0]};
wire signed [5:0] co_v = (co[7:4] < 4'd4) ? {2'b0, co[7:4]} : $signed({2'b0, co[7:4]}) - 6'sd12;
reg [2:0] seq_step;

always @(posedge clk_dec_81) begin
    if (!mpeg_rst_n) begin
        vt_s1    <= 2'd0;
        vt_s2    <= 2'd0;
        vt_prev  <= 2'd0;
        vt_init  <= 1'b0;
        seq_run  <= 1'b0;
        seq_step <= 3'd0;
        co_s1 <= 8'd0;  co_s2 <= 8'd0;  co <= 8'd0;
    end else begin
        vt_s1 <= vid_timing_sel;
        vt_s2 <= vt_s1;
        co_s1 <= status[53:46];
        co_s2 <= co_s1;
        if (seq_run) begin
            if (seq_step == 3'd5) seq_run <= 1'b0;
            seq_step <= seq_step + 3'd1;
        end else if (dec_ready && (!vt_init || (vt_s2 != vt_prev) || (co_s2 != co && co_s2 == co_s1))) begin
            vt_prev  <= vt_s2;
            co       <= co_s2;
            vt_init  <= 1'b1;
            seq_run  <= 1'b1;
            seq_step <= 3'd0;
        end
    end
end

wire       ml_il    = (vt_prev == 2'd1);
wire       ml_p240  = (vt_prev == 2'd2);
wire       ml_15k   = ml_il | ml_p240;
wire [10:0] ml_trick = { ml_il ? 1'b0 : 1'b1, // [10] deinterlace=0 on 480i fields, 1 on progressive
                         5'b00000,            // [9:5] repeat_frame = 0
                         1'b1,                // [4] persistence = 1
                         3'b000,              // [3:1] source_select = 0
                         1'b0 };              // [0] flush_vbuf = 0

wire [11:0] ml_hs = ml_15k ? 12'd735 - {{5{co_h[5]}}, co_h, 1'b0} : 12'd735;      // 721..751, sync 63 dots wide
wire [11:0] ml_vs = 12'd244 - {{6{co_v[5]}}, co_v};                                 // 241..252, 3 lines
reg  [3:0]  ml_addr;
reg  [31:0] ml_data;
always @* begin
    case (seq_step)
        3'd0: begin
            ml_addr = REG_WR_HOR;
            ml_data = {4'b0, 12'd720, 4'b0, 12'd857};
        end
        3'd1: begin
            ml_addr = REG_WR_HOR_SYNC;
            ml_data = {4'b0, ml_hs, 4'b0, ml_hs + 12'd62};
        end
        3'd2: begin
            ml_addr = REG_WR_VER;
            ml_data = ml_p240 ? {4'b0, 12'd240, 4'b0, 12'd261}
                    : ml_il   ? {4'b0, 12'd480, 4'b0, 12'd261}
                              : {4'b0, 12'd480, 4'b0, 12'd524};
        end
        3'd3: begin
            ml_addr = REG_WR_VER_SYNC;
            ml_data = ml_15k ? {4'b0, ml_vs, 4'b0, ml_vs + 12'd3}
                             : {4'b0, 12'd488, 4'b0, 12'd494};
        end
        3'd4: begin
            ml_addr = REG_WR_VID_MODE;
            ml_data = ml_p240 ? {4'b0, 12'd0,   13'b0, 3'b010}  // pixrep=1, interlaced=0
                    : ml_il   ? {4'b0, 12'd429, 13'b0, 3'b011}  // pixrep=1, interlaced=1, halfline=429
                              : {4'b0, 12'd0,   13'b0, 3'b000}; // progressive
        end
        default: begin
            ml_addr = REG_WR_TRICK;
            ml_data = {21'b0, ml_trick};
        end
    endcase
end

// Sync pause_cpu | fb_seek_hold | disc-not-moving into clk_dec_81.
// The picture must stand still whenever the disc does (STOP, still frame, SEARCH busy, PARK), as
// Daphne's VLDP holds the searched frame until PLAY. Before this the decoder free-ran through every
// stop, so the video ran ahead of curr_frame into whatever followed on the disc.
reg pause_dec_s1, pause_dec_s2;
always @(posedge clk_dec_81) begin
    pause_dec_s1 <= pause_cpu | fb_seek_hold | ~ldp_0_moving;
    pause_dec_s2 <= pause_dec_s1;
end
// Variable-speed PLAY into the decoder domain. Both change at most once per disc frame (~33 ms), so
// a two-stage synchroniser plus "same value two clocks running" hands over a whole, settled word.
reg  [4:0] spd_q4_s1, spd_q4_s2, spd_q4_dec = 5'd4;
reg  [7:0] adv_s1, adv_s2, adv_dec = 8'd0;
always @(posedge clk_dec_81) begin
    spd_q4_s1 <= ldp_0_spd_q4;  spd_q4_s2 <= spd_q4_s1;
    adv_s1    <= ldp_0_adv_cnt; adv_s2    <= adv_s1;
    if (spd_q4_s2 == spd_q4_s1) spd_q4_dec <= spd_q4_s2;
    if (adv_s2 == adv_s1)       adv_dec    <= adv_s2;
end

// Sub-720 horizontal stretch (<720 -> 720) on 15 kHz analog rasters, and vertical scaling for 240p/480i
wire       hfill_dec  = ml_15k && (mpeg_hsz_dec != 14'd0) && (mpeg_hsz_dec < 14'd720);
wire [1:0] vscale_dec = (ml_p240 && (mpeg_vsz_dec > 14'd288))                         ? 2'd3 : // 480 -> 240p decimate
                        (ml_il   && (mpeg_vsz_dec != 14'd0) && (mpeg_vsz_dec <= 14'd288)) ? 2'd2 : // 240 -> 480i line double
                                                                                        2'd0;

// CRT scale (status[45:43]): the film and the overlay shrunk together inside a black border, for a CRT set up for
// console-sized pictures. 15 kHz only; k = 2 x the menu entry, picture = (120-k)/120. A film wider than 720 is left alone.
wire [3:0] shrink_dec = (ml_15k && (mpeg_hsz_dec != 14'd0) && (mpeg_hsz_dec <= 14'd720)) ? {status[45:43], 1'b0} : 4'd0;

wire  [1:0] mpeg_mem_cmd;
wire [21:0] mpeg_mem_addr;
wire [63:0] mpeg_mem_dta;
wire        mpeg_mem_en;
wire        mpeg_mem_valid;
wire [63:0] shim_mem_dta;
wire        shim_mem_en;
wire        shim_mem_almost_full;

wire  [7:0] mpeg_r, mpeg_g, mpeg_b;
wire        mpeg_pixel_en;
wire        mpeg_hsync, mpeg_vsync;
wire [11:0] mpeg_h_pos_al, mpeg_v_pos_al;
wire        mpeg_hb_al, mpeg_vb_al;
wire        mpeg_video_live;

mpeg2video u_mpeg2video (
    .clk                    (clk_dec_81),
    .mem_clk                (clk_mem_90),
    .dot_clk                (clk_vid_27),
    .dot_ce                 (1'b1),
    .rst                    (mpeg_rst_n),

    .stream_data            (dec_stream_data),
    .stream_valid           (dec_stream_valid),
    .busy                   (mpeg_busy),

    .reg_addr               (seq_run ? ml_addr : 4'd0),
    .reg_wr_en              (seq_run),
    .reg_dta_in             (ml_data),
    .reg_rd_en              (1'b0),
    .reg_dta_out            (),

    .pause                  (pause_dec_s2 | rv_fw_pause_dec),
    .step_req               (1'b0),
    .freeze_wd              (1'b0),
    .vbuf_flush             (rv_vbuf_flush_dec),
    .soft_flush             (rv_soft_flush_dec),
    .disp_quiesce           (rv_disp_quiesce_dec),
    .disp_keep              (rv_disp_keep_dec),
    .disp_quiesced          (mpeg_disp_quiesced_dec),
    .preroll_load           (rv_preroll_load_dec),
    .spd_q4                 (spd_q4_dec),
    .adv_cnt                (adv_dec),
    .preroll_cnt_in         (rv_preroll_cnt_dec),
    .preroll_active         (mpeg_preroll_active_dec),
    .preroll_done           (mpeg_preroll_done_dec),
    .dbg_preroll_cnt        (mpeg_dbg_preroll_cnt_dec),
    .dbg_seek               (mpeg_dbg_seek_dec),
    .disp_hfill_en          (hfill_dec),
    .disp_vscale_mode       (vscale_dec),
    .disp_shrink            (shrink_dec),
    .mon_sel                ({status[10], status[63:62]}),

    .error                  (),
    .interrupt              (),
    .watchdog_rst           (),
    .sync_rst_out           (mpeg_sync_rst),
    .horizontal_size_out    (mpeg_hsz_dec),
    .vertical_size_out      (mpeg_vsz_dec),
    .aspect_ratio_out       (),
    .frame_rate_code_out    (),
    .video_live             (mpeg_video_live),
    .dbg_vbuf_fill          (),
    .dbg_pickups            (),

    .r                      (mpeg_r),
    .g                      (mpeg_g),
    .b                      (mpeg_b),
    .y                      (),
    .u                      (),
    .v                      (),
    .pixel_en               (mpeg_pixel_en),
    .h_sync                 (mpeg_hsync),
    .v_sync                 (mpeg_vsync),
    .c_sync                 (),
    .h_pos                  (),
    .v_pos                  (),
    .h_pos_aligned          (mpeg_h_pos_al),
    .v_pos_aligned          (mpeg_v_pos_al),
    .h_blank_aligned        (mpeg_hb_al),
    .v_blank_aligned        (mpeg_vb_al),

    .mem_req_rd_cmd         (mpeg_mem_cmd),
    .mem_req_rd_addr        (mpeg_mem_addr),
    .mem_req_rd_dta         (mpeg_mem_dta),
    .mem_req_rd_en          (mpeg_mem_en),
    .mem_req_rd_valid       (mpeg_mem_valid),
    .mem_res_wr_dta         (shim_mem_dta),
    .mem_res_wr_en          (shim_mem_en),
    .mem_res_wr_almost_full (shim_mem_almost_full)
);

mem_shim_burst #(.ADDR_ERR(22'h0BFFFF), .NSETS(64)) u_mem_shim_burst (
    .clk                    (clk_mem_90),
    .rst_n                  (mem_rst_n),
    .hard_rst_n             (mem_rst_n),
    .cwf_en                 (1'b1),
    .dual_en                (1'b1),

    .mem_req_rd_cmd         (mpeg_mem_cmd),
    .mem_req_rd_addr        (mpeg_mem_addr),
    .mem_req_rd_dta         (mpeg_mem_dta),
    .mem_req_rd_en          (mpeg_mem_en),
    .mem_req_rd_valid       (mpeg_mem_valid),

    .mem_res_wr_dta         (shim_mem_dta),
    .mem_res_wr_en          (shim_mem_en),
    .mem_res_wr_almost_full (shim_mem_almost_full),

    .ddr3_addr              (DDRAM_ADDR),
    .ddr3_burstcnt          (DDRAM_BURSTCNT),
    .ddr3_read              (DDRAM_RD),
    .ddr3_write             (DDRAM_WE),
    .ddr3_writedata         (DDRAM_DIN),
    .ddr3_byteenable        (DDRAM_BE),
    .ddr3_readdata          (DDRAM_DOUT),
    .ddr3_readdatavalid     (DDRAM_DOUT_READY),
    .ddr3_waitrequest       (DDRAM_BUSY),

    .debug_state            (),
    .debug_saved_cmd        (),
    .debug_sdram_busy       (),
    .debug_sdram_ack        (),
    .debug_rd_count         (),
    .debug_wr_count         (),
    .debug_rsp_count        (),
    .debug_read_pend_cycles (),
    .debug_cache_missrate   ()
);
`endif

// ---- Seek-hold controller (CLK_CORE) ----
// Preserves authentic LaserDisc seek pause & OSD Seek Delay / Seek Behaviour;
// driven by RV32IMC preroll_done (M3) && aud_primed (M4).
`ifdef CHD_VIDEO
wire        video_ready_w = chd_seek_ready;
`else
wire        video_ready_w = rv_video_ready;
`endif
localparam [27:0] SEEK_TMO      = CORE_CLK_HZ;
localparam [27:0] SEEK_DLY_STEP = (CORE_CLK_HZ / 32'd5) * 32'd2;
wire  [2:0] seek_dly_sel = status[3:1];
reg  [27:0] seek_dly_target;
always @* begin
    case (seek_dly_sel)
        3'd1:    seek_dly_target = SEEK_DLY_STEP;
        3'd2:    seek_dly_target = SEEK_DLY_STEP * 28'd2;
        3'd3:    seek_dly_target = SEEK_DLY_STEP * 28'd3;
        3'd4:    seek_dly_target = SEEK_DLY_STEP * 28'd4;
        3'd5:    seek_dly_target = SEEK_DLY_STEP * 28'd5;
        default: seek_dly_target = 28'd0;
    endcase
end

always @(posedge CLK_CORE) begin
    if (reset) begin
        seek_was_play <= 1'b0;
        seek_is_seg   <= 1'b0;
    end else begin
        if (fb_play_end)  seek_was_play <= 1'b1;
        if (fb_seek_edge) begin
            seek_is_seg   <= seek_was_play | fb_play_end;
            seek_was_play <= 1'b0;
        end
    end
end

wire [27:0] seek_dly_eff = seek_pause ? seek_dly_target : 28'd0;
reg  [27:0] fb_dly_cnt;
reg  [27:0] fb_seek_tmr;
wire        fb_buffered     = video_ready_w & fb_aud_primed;
wire        fb_dly_done     = (fb_dly_cnt >= seek_dly_eff);
wire [27:0] fb_seek_tmo     = SEEK_TMO + seek_dly_eff;
wire        fb_seek_release = (fb_buffered && fb_dly_done) || (fb_seek_tmr >= fb_seek_tmo);

`ifdef CHD_VIDEO
// Black while the disc searches, as the players did (Picture in Search, default).  Singe games hold the picture.
// With the LD-V1000 firmware the firmware itself switches the picture (chd_vsq).
wire        seek_auth    = ~status[28] & ~brd[BRD_SINGE];
wire        seek_black_w = seek_auth & ~ldp_0_ldv_fw & fb_seek_hold & (seek_pause | (ldp_0_i.player_sel != 4'd0));
`else
// Players without their own program here (PR-7820, PR-8210, Sony, built-in LD-V1000): black while the new picture is fetched.
// The built-in LD-V1000 also jumps a few pictures on while playing (SKIP); those stay visible, hence seek_pause.
// Singe games hold their picture.
wire        seek_auth    = ~status[28] & ~brd[BRD_SINGE];
wire        seek_black_w = ~ldp_0_ldv_fw & fb_seek_hold & (seek_pause | (ldp_0_i.player_sel != 4'd0));
reg         ldv_vsq_q = 1'b0;   // the player's video squelch, one clock late for timing
// Nothing streams before the first search, or the first PLAY on the Dragon's Lair board (fw/main.c g_no_picture), so until then the decoder can only show
// what an earlier game left in memory: keep it black.  Thayer's Quest starts its film without a search.
reg         no_pic = 1'b1, vrdy_q = 1'b1;
wire        no_pic_black = no_pic & ~brd[BRD_SINGE] & ~is_thayers;
`endif
reg         rr_vblank_q;
wire        fb_vbl_rise = rr_vblank & ~rr_vblank_q;

always @(posedge CLK_CORE) begin
    rr_vblank_q <= rr_vblank;
    if (reset) begin
        rr_vblank_q  <= 1'b0;
        fb_seek_q    <= 1'b0;
        fb_seek_hold <= 1'b0;
        seek_black   <= 1'b1;
`ifndef CHD_VIDEO
        no_pic       <= 1'b1;
        vrdy_q       <= 1'b1;
`endif
        fb_dly_cnt   <= 28'd0;
        fb_seek_tmr  <= 28'd0;
    end else begin
        fb_seek_q <= fb_seek_pulse;
`ifdef CHD_VIDEO
        if (fb_vbl_rise) seek_black <= seek_black_w | (seek_black & seek_auth & (fb_seek_hold | ldp_0_searching));
`else
        ldv_vsq_q <= ldp_0_squelch[2];
        // The LD-V1000 turns its picture off for a search and on again when it has landed.  Honour that as the CHD core does:
        // black from the player's squelch until it is lifted and the target picture is on screen (fb_seek_hold released).
        if (fb_vbl_rise) seek_black <= no_pic_black | (seek_auth & (seek_black_w | ldv_vsq_q | (seek_black & (fb_seek_hold | ldp_0_searching))));
        vrdy_q    <= video_ready_w;
        if (video_ready_w & ~vrdy_q) no_pic <= 1'b0;
`endif
        if (fb_seek_hold) begin
            if (fb_seek_tmr < fb_seek_tmo)   fb_seek_tmr  <= fb_seek_tmr + 28'd1;
            if (fb_buffered && !fb_dly_done) fb_dly_cnt   <= fb_dly_cnt + 28'd1;
            if (fb_seek_release)             fb_seek_hold <= 1'b0;
        end
        if (fb_seek_edge) begin
            fb_seek_hold <= 1'b1;
            fb_dly_cnt   <= 28'd0;
            if (!fb_seek_hold) fb_seek_tmr <= 28'd0;
        end
    end
end

// ============================================================================
// Overlay Genlock & Compositor (clk_vid_27 = 27 MHz dot_clk)
// ============================================================================
reg [1:0] dot_rst_s;
always @(posedge clk_vid_27 or negedge mpeg_rst_n) begin
    if (!mpeg_rst_n) dot_rst_s <= 2'b00;
    else             dot_rst_s <= {dot_rst_s[0], 1'b1};
end
wire dot_rst_n = dot_rst_s[1];

// 2-FF sync quasi-static geometry & OSD flags into clk_vid_27
reg [13:0] hsz_dot_s1, hsz_dot;
reg [13:0] vsz_dot_s1, vsz_dot;
reg  [1:0] vt_dot_s1,  vt_dot;
reg        flip_dot_s1, flip_dot;
reg        boff_dot_s1, boff_dot;
reg        sblk_dot_s1, sblk_dot;
reg        sa_dot_s1,   sa_dot;
reg        tq_dot_s1,   tq_dot;
reg  [1:0] skl_dot_s1,  skl_dot;
reg [63:0] led_dot_s1,  led_dot;
reg  [1:0] sl_dot_s1,   sl_dot;
reg  [2:0] ps_dot_s1,   ps_dot;
reg  [1:0] trm_dot_s1,  trm_dot;
reg  [4:0] tra_dot_s1,  tra_dot;
reg  [4:0] trp_dot_s1,  trp_dot;
reg        tr_vb_q;
reg  [2:0] tr_flash_cnt;

always @(posedge clk_vid_27) begin
    hsz_dot_s1  <= mpeg_hsz_dec;    hsz_dot  <= hsz_dot_s1;
    vsz_dot_s1  <= mpeg_vsz_dec;    vsz_dot  <= vsz_dot_s1;
    vt_dot_s1   <= vid_timing_sel;  vt_dot   <= vt_dot_s1;
    flip_dot_s1 <= flip;            flip_dot <= flip_dot_s1;
    boff_dot_s1 <= band_off;        boff_dot <= boff_dot_s1;
    sblk_dot_s1 <= seek_black;      sblk_dot <= sblk_dot_s1;
    sa_dot_s1   <= is_spaceace;     sa_dot   <= sa_dot_s1;
    tq_dot_s1   <= is_thayers;      tq_dot   <= tq_dot_s1;
    skl_dot_s1  <= skill_level;     skl_dot  <= skl_dot_s1;
    led_dot_s1  <= led_digits_flat; led_dot  <= led_dot_s1;
    sl_dot_s1   <= status[16:15];   sl_dot   <= sl_dot_s1;
    ps_dot_s1   <= status[45:43];   ps_dot   <= ps_dot_s1;
    trm_dot_s1  <= (brd[BRD_DL] & ~is_thayers) ? trainer_sel : 2'd0;
    trm_dot     <= trm_dot_s1;
    tra_dot_s1  <= trainer_act_dl;  tra_dot  <= tra_dot_s1;
    trp_dot_s1  <= trainer_pre_dl;  trp_dot  <= trp_dot_s1;
    tr_vb_q     <= mpeg_vb_al;
    if (tra_dot == 5'd0)
        tr_flash_cnt <= 3'b100;     // start bright flash immediately when active window opens
    else if (mpeg_vb_al & ~tr_vb_q)
        tr_flash_cnt <= tr_flash_cnt + 3'd1;
end

wire        il_dot      = (vt_dot == 2'd1);
wire        p240_dot    = (vt_dot == 2'd2);
wire        crt15k_dot  = il_dot | p240_dot;
wire        hfill_dot   = crt15k_dot && (hsz_dot != 14'd0) && (hsz_dot < 14'd720);
wire [11:0] act_w_dot   = (hfill_dot || (hsz_dot == 14'd0) || (hsz_dot >= 14'd720)) ? 12'd720 : hsz_dot[11:0];
wire [11:0] act_h_dot   = p240_dot ? 12'd240 : ((vsz_dot == 14'd0) || (il_dot && vsz_dot <= 14'd288)) ? 12'd480 : vsz_dot[11:0];   // 480i doubles a 240-line film

wire  [3:0] shrink_dot  = (crt15k_dot && (hsz_dot != 14'd0) && (hsz_dot <= 14'd720)) ? {ps_dot, 1'b0} : 4'd0;
wire        dot_in_pic;

wire [15:0] dot_x_512;
wire [15:0] dot_y_vid;
wire [23:0] dot_ovl_rgb;
wire        dot_ovl_opaque;

ovl_line_cdc u_ovl_cdc (
    .clk_core        (CLK_CORE),
    .rst_core        (reset),
    .core_hraw       (rr_hpos),
    .core_sx         (ovl_sx),
    .core_sy         (ovl_sy),
    .core_sy_nx      (ovl_sy_nx),
    .core_vrel       (ovl_vrel),
    .core_y192       (ovl_y192),
    .core_y_in       (ovl_y_in),
    .core_crt_240p   (ovl_crt_240p),
    .core_ce_pix     (rr_ce_pix),
    .core_vblank     (rr_vblank),
    .core_ovl_rgb    (ovl_bus_rgb),
    .core_ovl_opaque (ovl_bus_opaque),

    .dot_clk         (clk_vid_27),
    .dot_rst_n       (dot_rst_n),
    .dot_h_pos       (mpeg_h_pos_al),
    .dot_v_pos       (mpeg_v_pos_al),
    .dot_h_blank     (mpeg_hb_al),
    .dot_v_blank     (mpeg_vb_al),
    .dot_pixrep      (crt15k_dot),
    .dot_interlaced  (il_dot),
    .dot_p240        (p240_dot),
    .dot_act_w       (act_w_dot),
    .dot_act_h       (act_h_dot),
    .dot_flip        (flip_dot),
    .dot_shrink      (shrink_dot),
    .dot_in_pic      (dot_in_pic),
    .dot_x_512       (dot_x_512),
    .dot_y_vid       (dot_y_vid),
    .dot_ovl_rgb     (dot_ovl_rgb),
    .dot_ovl_opaque  (dot_ovl_opaque)
);

assign rr_vpos = ovl_vrel;

led_band #(.X_START(16'd58), .SCALE_LOG2(2'd1), .X_START_SKILL(16'd22)) led_band_i (
    .hc         (dot_x_512),
    .vc         (dot_y_vid),
    .crt_240p   (p240_dot),
    .led_digits (led_dot),
    .skill_en   (sa_dot),
    .skill      (skl_dot),
    .tq_mode    (tq_dot),
    .seg_lit    (led_lit)
);

wire        tr_ovl_opaque;
wire [23:0] tr_ovl_rgb;
dl_trainer_osd u_dl_trainer (
    .hc          (dot_x_512),
    .vc          (dot_y_vid),
    .crt_240p    (p240_dot),
    .enable_mode (trm_dot),
    .is_spaceace (sa_dot),
    .flash_on    (tr_flash_cnt[2]),
    .act_mask    (tra_dot),
    .pre_mask    (trp_dot),
    .opaque      (tr_ovl_opaque),
    .rgb         (tr_ovl_rgb)
);

wire       dot_band_lit = led_lit & ~boff_dot & mpeg_pixel_en & dot_in_pic;
wire       dot_tr_lit   = tr_ovl_opaque & mpeg_pixel_en & dot_in_pic;
wire       dot_ovl_lit  = dot_ovl_opaque & mpeg_pixel_en;
wire [7:0] comp_dot_r   = ~mpeg_pixel_en ? 8'h00 : dot_band_lit ? 8'hFF : dot_tr_lit ? tr_ovl_rgb[23:16] : dot_ovl_lit ? dot_ovl_rgb[23:16] : (sblk_dot ? 8'h00 : mpeg_r);
wire [7:0] comp_dot_g   = ~mpeg_pixel_en ? 8'h00 : dot_band_lit ? 8'h00 : dot_tr_lit ? tr_ovl_rgb[15:8]  : dot_ovl_lit ? dot_ovl_rgb[15:8]  : (sblk_dot ? 8'h00 : mpeg_g);
wire [7:0] comp_dot_b   = ~mpeg_pixel_en ? 8'h00 : dot_band_lit ? 8'h00 : dot_tr_lit ? tr_ovl_rgb[7:0]   : dot_ovl_lit ? dot_ovl_rgb[7:0]   : (sblk_dot ? 8'h00 : mpeg_b);

// 1-pixel/clock gamma LUT (supports both ce_pix=1 @ 27 MHz 480p/24p and ce_pix=~h_pos[0] @ 13.5 MHz 15 kHz)
wire        dot_ce_pix = crt15k_dot ? ~mpeg_h_pos_al[0] : 1'b1;
wire [23:0] gamma_rgb;
wire        gamma_hs, gamma_vs, gamma_hb, gamma_vb, gamma_de;

gamma_fast u_gamma (
    .clk_vid    (clk_vid_27),
    .ce_pix     (dot_ce_pix),
    .gamma_bus  (gamma_bus),
    .HSync      (mpeg_hsync),
    .VSync      (mpeg_vsync),
    .HBlank     (mpeg_hb_al),
    .VBlank     (mpeg_vb_al),
    .DE         (mpeg_pixel_en),
    .RGB_in     ({comp_dot_r, comp_dot_g, comp_dot_b}),
    .HSync_out  (gamma_hs),
    .VSync_out  (gamma_vs),
    .HBlank_out (gamma_hb),
    .VBlank_out (gamma_vb),
    .DE_out     (gamma_de),
    .RGB_out    (gamma_rgb)
);

reg dot_ce_q;
reg dot_f1_q;
always @(posedge clk_vid_27) begin
    dot_ce_q <= dot_ce_pix;
    if (dot_ce_pix)
        dot_f1_q <= il_dot ? mpeg_v_pos_al[0] : 1'b0;
end

assign CE_PIXEL = dot_ce_q;
assign VGA_R    = gamma_rgb[23:16];
assign VGA_G    = gamma_rgb[15:8];
assign VGA_B    = gamma_rgb[7:0];
assign VGA_HS   = gamma_hs;
assign VGA_VS   = gamma_vs;
assign VGA_DE   = gamma_de;
assign VGA_F1   = dot_f1_q;
assign VGA_SL   = crt15k_dot ? 2'd0 : sl_dot;

endmodule

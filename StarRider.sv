//============================================================================
// Star Rider (Williams, 1984) for MiSTer
//
// Five boards and a Pioneer PR-8210-A player.
// Boards: rtl/boards/starrider/sr_boards.sv. See docs/StarRider.md.
//============================================================================
module emu
(
    `include "sys/emu_ports.vh"
);

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML, SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'Z;
assign VGA_SCALER    = 0;
assign VGA_DISABLE   = 0;
assign HDMI_FREEZE   = 0;
assign HDMI_BLACKOUT = 0;
`ifdef MISTER_FB
assign FB_EN = 0;
assign FB_FORMAT = 0;
assign FB_WIDTH = 0;
assign FB_HEIGHT = 0;
assign FB_BASE = 0;
assign FB_STRIDE = 0;
assign FB_FORCE_BLANK = 0;
`endif
assign LED_POWER = 0;
assign BUTTONS   = 0;

//---------------------------------------------------------------- clock
wire clk, locked;
/* verilator lint_off PINCONNECTEMPTY */
pll pll
(
    .refclk(CLK_50M), .rst(1'b0), .outclk_0(clk), .outclk_1(), .outclk_2(), .locked(locked),
    .reconfig_to_pll(64'd0), .reconfig_from_pll()
);
/* verilator lint_on PINCONNECTEMPTY */

//---------------------------------------------------------------- HPS
`include "build_id.v"
localparam CONF_STR =
{
    "StarRider;;",
    "SC0,TARFFD,Load Game (.tar);",
    "-;",
    "P1,Controls;",
    "P1O[2:1],Mouse Speed,Normal,Slow,Fast,Fastest;",
    "P2,Video;",
    "P2O[6:5],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
    "P2O[9:7],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
    "P2O[10],Deinterlacing,Weave,Bob;",
    "P2O[21],Lowest Lines,Hidden,Shown;",
    "P3,Audio;",
    "P3O[12:11],Disc Volume,Original,x2,x3,Off;",
    "P3O[14:13],Game Volume,Original,Half,Quarter,Off;",
    "P3O[15],Disc Sound,Stereo,Both Speakers;",
    "-;",
    "O[16],Autosave Settings,On,Off;",
    "O[17],Show Status,Off,On;",
    "O[19],Service Switch,Auto-Up,Manual-Down;",
    "R[18],Service Advance;",
    "R[20],High Score Reset;",
    "R[0],Reset;",
    "J1,Turbo,Throttle,Brake,1P Start,2P Start,Coin;",
    "jn,A,R,L,Start,X,Select;",
    "V,v",`BUILD_DATE
};

wire [127:0] status;
wire   [1:0] buttons;
wire         forced_scandoubler, direct_video;
wire  [21:0] gamma_bus;
wire  [31:0] joystick_0, joystick_1;
wire  [15:0] stick_0;
wire  [24:0] ps2_mouse;
wire  [10:0] ps2_key;

wire         ioctl_download, ioctl_wr, ioctl_upload, ioctl_rd;
wire  [15:0] ioctl_index, ioctl_dout;
wire  [26:0] ioctl_addr;
reg   [15:0] ioctl_din;
reg          save_req;

wire         img_mounted;
wire  [63:0] img_size;
wire  [31:0] sd_lba [1];
wire   [5:0] sd_blk_cnt [1];
wire         sd_rd, sd_ack, sd_buff_wr;
wire  [12:0] sd_buff_addr;
wire  [15:0] sd_buff_dout;
wire  [15:0] sd_buff_din [1];
assign sd_blk_cnt[0]  = 6'd31;              // 16 KB at a time
assign sd_buff_din[0] = 16'd0;

/* verilator lint_off PINMISSING */
hps_io #(.CONF_STR(CONF_STR), .WIDE(1), .VDNUM(1)) hps_io
(
    .clk_sys(clk), .HPS_BUS(HPS_BUS), .EXT_BUS(), .gamma_bus(gamma_bus),
    .direct_video(direct_video), .forced_scandoubler(forced_scandoubler),
    .buttons(buttons), .status(status), .status_menumask(16'd0),
    .joystick_0(joystick_0), .joystick_1(joystick_1), .joystick_l_analog_0(stick_0), .ps2_mouse(ps2_mouse), .ps2_key(ps2_key),
    .ioctl_download(ioctl_download), .ioctl_index(ioctl_index), .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
    .ioctl_upload(ioctl_upload), .ioctl_upload_req(save_req), .ioctl_upload_index(8'd4), .ioctl_din(ioctl_din), .ioctl_rd(ioctl_rd), .ioctl_wait(1'b0),
    .img_mounted(img_mounted), .img_readonly(), .img_size(img_size),
    .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_wr(1'b0), .sd_ack(sd_ack),
    .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din), .sd_buff_wr(sd_buff_wr)
);
/* verilator lint_on PINMISSING */

//---------------------------------------------------------------- downloads: 16-bit words to bytes
// index 0 = ROMs, 3 = factory settings, 4 = saved settings (one nibble per byte, upper half A)
reg         b_we, b_second;
reg  [26:0] b_addr;
reg   [7:0] b_data, b_high;
wire        tar_busy, tar_done, tar_wr;
wire [26:0] tar_addr;
wire [15:0] tar_data;
always @(posedge clk) begin
    b_we <= 0;  b_second <= 0;
    if (tar_wr) begin                       // the ROMs in a .tar are the same as index 0
        b_we <= 1;  b_addr <= tar_addr;  b_data <= tar_data[7:0];  b_high <= tar_data[15:8];  b_second <= 1;
    end else if (ioctl_wr & ioctl_download) begin
        b_we <= 1;  b_addr <= ioctl_addr;  b_data <= ioctl_dout[7:0];  b_high <= ioctl_dout[15:8];  b_second <= 1;
    end else if (b_second) begin
        b_we <= 1;  b_addr[0] <= 1;  b_data <= b_high;
    end
end
reg         b_tar;
always @(posedge clk) if (tar_wr) b_tar <= 1; else if (ioctl_wr) b_tar <= 0;
wire is_rom  = b_tar | (ioctl_index[7:0] == 8'd0);
wire rom_we  = b_we & is_rom & (b_addr < 27'h20000);
wire img_we  = b_we & is_rom & (b_addr >= 27'h20000) & (b_addr < 27'h7C004);
wire set_we  = b_we & ~b_tar & (ioctl_index[7:0] == 8'd3 | ioctl_index[7:0] == 8'd4) & (b_addr < 27'd1024) & (b_data[7:4] == 4'hA);
wire [26:0] img_a = b_addr - 27'h20000;

reg loaded = 0, dl_q;
always @(posedge clk) begin
    dl_q <= ioctl_download;
    if (dl_q & ~ioctl_download & (ioctl_index[7:0] == 8'd0) || tar_done) loaded <= 1;
end

//---------------------------------------------------------------- reset, and the service switches, half a second each
reg [26:0] adv_t = 0, hsr_t = 0;
reg [15:0] rst_t = 16'hFFFF;
wire hard = RESET | ~locked | buttons[1] | status[0] | ioctl_download | tar_busy | ~loaded;
always @(posedge clk) begin
    if (hard) rst_t <= 16'hFFFF; else if (rst_t != 0) rst_t <= rst_t - 16'd1;
    if (status[18]) adv_t <= 27'd40_000_000; else if (adv_t != 0) adv_t <= adv_t - 27'd1;
    if (status[20]) hsr_t <= 27'd40_000_000; else if (hsr_t != 0) hsr_t <= hsr_t - 27'd1;
end
reg reset = 1;
always @(posedge clk) reset <= (rst_t != 0);

//---------------------------------------------------------------- settings memory
wire  [3:0] nv_q;
wire        nv_written;
reg         nv_half = 0;
reg   [2:0] nv_t = 0;
reg         dirty = 0, osd_q;
wire  [9:0] nv_a = ioctl_download ? b_addr[9:0] : {ioctl_addr[9:1], nv_half};
always @(posedge clk) begin
    nv_t <= nv_t + 3'd1;                    // read both halves of the word in turn
    if (nv_t == 3'd7) begin
        nv_half <= ~nv_half;
        if (nv_half) ioctl_din[15:8] <= {4'hA, nv_q}; else ioctl_din[7:0] <= {4'hA, nv_q};
    end
    osd_q    <= OSD_STATUS;
    save_req <= 0;
    if (ioctl_download) dirty <= 0;
    else if (nv_written) dirty <= 1;
    else if (OSD_STATUS & ~osd_q & dirty & ~status[16]) begin
        save_req <= 1;  dirty <= 0;
    end
end

//---------------------------------------------------------------- controls
reg k_up = 0, k_down = 0, k_left = 0, k_right = 0, k_turbo = 0, k_p1 = 0, k_p2 = 0, k_coin = 0, k_coin2 = 0, k_adv = 0, key_q = 0;
always @(posedge clk) begin
    key_q <= ps2_key[10];
    if (key_q != ps2_key[10])
        case (ps2_key[7:0])
            8'h75: k_up    <= ps2_key[9];
            8'h72: k_down  <= ps2_key[9];
            8'h6B: k_left  <= ps2_key[9];
            8'h74: k_right <= ps2_key[9];
            8'h29: k_turbo <= ps2_key[9];   // Space
            8'h16: k_p1    <= ps2_key[9];   // 1
            8'h1E: k_p2    <= ps2_key[9];   // 2
            8'h2E: k_coin  <= ps2_key[9];   // 5
            8'h36: k_coin2 <= ps2_key[9];   // 6
            8'h46: k_adv   <= ps2_key[9];   // 9
            default: ;
        endcase
end
wire [31:0] joy = joystick_0 | joystick_1;
wire  [5:0] steer;
wire  [3:0] gas;
wire  [1:0] brk;
sr_controls controls
(
    .clk, .reset, .ps2_mouse, .stick(stick_0), .left(joy[1] | k_left), .right(joy[0] | k_right), .gas(joy[3] | joy[5] | k_up), .brake(joy[2] | joy[6] | k_down),
    .speed(status[2:1]), .steer_code(steer), .gas_code(gas), .brake_code(brk)
);
wire turbo  = joy[4] | k_turbo | ps2_mouse[1];
wire start1 = joy[7] | k_p1;
wire start2 = joy[8] | k_p2;
wire [7:0] sw_coin = {2'b00, k_coin2, 1'b0, k_coin | joy[9], hsr_t != 0, k_adv | (adv_t != 0), ~status[19]};

//---------------------------------------------------------------- the boards
wire [18:0] rom_addr, prg_addr;
wire  [7:0] rom_data, prg_data, led, disc_py;
wire [16:0] frame;
wire [15:0] next_frame;
wire  [8:0] line;
wire [10:0] step;
wire  [7:0] phase;
wire  [2:0] unmute;
wire        line_start, disc_field, disc_active, field_start, moving, ce_pix, ce_pix2, hs, vs, hb, vb;
wire  [9:0] disc_px;
wire [23:0] disc_rgb, rgb;
wire [63:0] dbg;
wire signed [15:0] game_l, game_r, disc_l, disc_r;
sr_boards boards
(
    .clk, .reset, .dl_we(rom_we), .dl_addr(b_addr[18:0]), .dl_data(b_data), .rom_addr, .rom_data, .prg_addr, .prg_data,
    .sw_coin, .sw_x({~start2, ~start1, steer}), .sw_y({1'b1, ~turbo, brk, gas}), .mem_protect(1'b0), .wd_enable(1'b0), .led,
    .nv_addr(nv_a), .nv_we(set_we), .nv_din(b_data[3:0]), .nv_q, .nv_written,
    .frame, .next_frame, .step, .phase, .line_start, .line, .moving, .unmute, .disc_field, .disc_active, .field_start, .disc_px, .disc_py, .disc_rgb,
    .ce_pix, .ce_pix2, .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb), .snd_left(game_l), .snd_right(game_r), .dbg
);
sr_rom rom (.clk, .wr(img_we), .wr_addr(img_a[18:0]), .wr_data(b_data), .a_addr(rom_addr), .a_data(rom_data), .b_addr(prg_addr), .b_data(prg_data));

//---------------------------------------------------------------- the disc; a frame starts with the upper field here
wire        d_mounted, d_rd, d_ack, d_wr;
wire [63:0] d_size;
wire [31:0] d_lba;
ff_tar tar
(
    .clk, .reset(~locked), .img_mounted(img_mounted), .img_size, .sd_lba(sd_lba[0]), .sd_rd(sd_rd), .sd_ack, .sd_buff_addr, .sd_buff_dout, .sd_buff_wr,
    .d_mounted, .d_size, .d_lba, .d_rd, .d_ack, .d_wr, .busy(tar_busy), .done(tar_done), .rom_wr(tar_wr), .rom_addr(tar_addr), .rom_data(tar_data)
);
wire       mounted, miss, late;
wire [5:0] ahead;
ff_disc_stream disc
(
    .clk, .reset(~locked), .deep(11'd1500), .img_mounted(d_mounted), .img_size(d_size), .sd_lba(d_lba), .sd_rd(d_rd), .sd_ack(d_ack), .sd_buff_addr, .sd_buff_dout, .sd_buff_wr(d_wr),
    .ddr_busy(DDRAM_BUSY), .ddr_burst(DDRAM_BURSTCNT), .ddr_addr(DDRAM_ADDR), .ddr_dout(DDRAM_DOUT), .ddr_ready(DDRAM_DOUT_READY),
    .ddr_rd(DDRAM_RD), .ddr_din(DDRAM_DIN), .ddr_we(DDRAM_WE),
    .forecast(next_frame), .step, .phase, .frame, .field(~disc_field), .line_start, .line, .active(disc_active), .px(disc_px), .py(disc_py),
    .rgb(disc_rgb), .snd_l(disc_l), .snd_r(disc_r), .mounted, .ahead, .miss, .late
);
assign DDRAM_CLK = clk;
assign DDRAM_BE  = 8'hFF;
assign DDRAM2_CLK = clk;
assign {DDRAM2_BURSTCNT, DDRAM2_ADDR, DDRAM2_RD, DDRAM2_DIN, DDRAM2_BE, DDRAM2_WE} = 0;

assign LED_USER = sd_rd | sd_ack;
reg [24:0] miss_t = 0;                      // 0.4 s
reg [24:0] late_t = 0;
always @(posedge clk) begin
    if (miss & unmute[0]) miss_t <= '1; else if (miss_t != 0) miss_t <= miss_t - 25'd1;
    if (late & unmute[0]) late_t <= '1; else if (late_t != 0) late_t <= late_t - 25'd1;
end
assign LED_DISK = {1'b0, miss_t != 0};

//---------------------------------------------------------------- picture
// Read-ahead bar in the bottom lines: green = frames in memory, red = a picture came too late, yellow = decoder late, blue = no disc
reg  [9:0] bar_x;
reg        hb_q;
reg  [8:0] bar_y;
always @(posedge clk) if (ce_pix2) begin
    hb_q <= hb;
    bar_x <= hb ? 10'd0 : bar_x + 10'd1;
    if (vb) bar_y <= 0; else if (hb & ~hb_q) bar_y <= bar_y + 9'd1;
end
wire bar_on = status[17] & (bar_y >= 9'd232) & (bar_y < 9'd236);
wire [23:0] bar_c = ~mounted ? 24'h2020FF : (miss_t != 0) ? 24'hFF0000 : (late_t != 0) ? 24'hFFFF00 : (bar_x < {1'b0, ahead, 3'b000}) ? 24'h00D000 : 24'h202020;
wire st_area, st_dot;
sr_status status_text (.clk, .ce(ce_pix2), .x(bar_x), .y(bar_y), .value(dbg), .area(st_area), .dot(st_dot));
// The last lines hold the disc's track code and scratch text of the game: on the monitor they lie behind the bezel
wire        low_on  = ~status[21] & (bar_y >= 9'd224);
wire [23:0] out_rgb = bar_on ? bar_c : (st_area & status[17]) ? {24{st_dot}} : low_on ? 24'd0 : rgb;

wire [1:0] ar = status[6:5];
assign VIDEO_ARX = (ar == 0) ? 13'd4 : 13'(ar) - 13'd1;
assign VIDEO_ARY = (ar == 0) ? 13'd3 : 13'd0;
// The boards need the player's full NTSC sync with its half-line pulses; displays and the scaler get one pulse per line.
// Vertical sync keeps its half-line shift in every other field: that is the interlace on a CRT. sys/arcade_video.v would
// remove it, so the mixer is used directly. Only the scandoubler gets a vertical sync that starts with a line.
wire       doubled = forced_scandoubler | (status[9:7] != 0);
reg [11:0] hs_gap = 0;
reg        hs_in, hs_one = 0;
reg        v_ce, v_hs, v_vs, v_hb, v_vb, v_f1;
reg [23:0] v_rgb;
always @(posedge clk) begin
    hs_in <= hs;
    if (hs_gap != 0) hs_gap <= hs_gap - 12'd1;
    if (hs & ~hs_in & (hs_gap == 0)) begin
        hs_one <= 1;  hs_gap <= 12'd3800;   // 47 us: longer than a half line, shorter than a line
    end else if (~hs) hs_one <= 0;

    v_ce <= ce_pix2;
    if (ce_pix2) begin
        v_rgb <= out_rgb;  v_hs <= hs_one;  v_hb <= hb;
        if (~doubled | (hs_one & ~v_hs)) v_vs <= vs;
        if (v_hb & ~hb) v_vb <= vb;
        if (vb) v_f1 <= disc_field;         // 1 = the lower lines
    end
end
video_mixer #(.LINE_LENGTH(644), .HALF_DEPTH(0), .GAMMA(1)) video_mixer
(
    .CLK_VIDEO(clk), .CE_PIXEL, .ce_pix(v_ce), .scandoubler(doubled), .hq2x(status[9:7] == 3'd1), .gamma_bus,
    .R(v_rgb[23:16]), .G(v_rgb[15:8]), .B(v_rgb[7:0]), .HSync(v_hs), .VSync(v_vs), .HBlank(v_hb), .VBlank(v_vb),
    .HDMI_FREEZE(1'b0), .freeze_sync(), .VGA_R, .VGA_G, .VGA_B, .VGA_VS, .VGA_HS, .VGA_DE
);
assign CLK_VIDEO = clk;
assign VGA_SL    = (status[9:7] > 3'd1) ? 2'(status[9:7] - 3'd1) : 2'd0;
// Bob: without the field signal the scaler shows every field on its own, with doubled lines. Its built-in bob
// (HDMI_BOB_DEINT) puts a subtraction before a multiplier and misses the HDMI clock by 2 ns.
assign VGA_F1    = v_f1 & ~doubled & ~status[10];
assign HDMI_BOB_DEINT = 0;

//---------------------------------------------------------------- sound
// The board amplifies the disc 3.3 times and weakens its own channels (sheet 3); two pots set the disc's level. Here the
// films' peaks, a quarter of full scale, come out as loud as the effects' peaks, and both together just fit (BLOCKERS B-07).
function automatic signed [18:0] disc_gain(input signed [15:0] s, input [1:0] v);
    case (v)
        2'd0:    return 19'(s) <<< 1;
        2'd1:    return 19'(s) <<< 2;
        2'd2:    return (19'(s) <<< 2) + (19'(s) <<< 1);
        default: return 19'sd0;
    endcase
endfunction
function automatic signed [18:0] game_gain(input signed [15:0] s, input [1:0] v);
    case (v)
        2'd0:    return 19'(s) >>> 1;
        2'd1:    return 19'(s) >>> 2;
        2'd2:    return 19'(s) >>> 3;
        default: return 19'sd0;
    endcase
endfunction
function automatic [15:0] sat(input signed [18:0] s);
    return (s > 19'sd32767) ? 16'h7FFF : (s < -19'sd32768) ? 16'h8000 : s[15:0];
endfunction
reg signed [15:0] dl, dr;
reg signed [18:0] dl2, dr2, gl2, gr2, ml, mr;
wire signed [16:0] both = 17'(dl) + 17'(dr);
always @(posedge clk) begin
    dl  <= unmute[1] ? disc_l : 16'sd0;
    dr  <= unmute[2] ? disc_r : 16'sd0;
    // one channel alone goes to both speakers at full level, two are averaged
    dl2 <= disc_gain(status[15] ? ((unmute[1] & unmute[2]) ? both[16:1] : 16'(both)) : dl, status[12:11]);
    dr2 <= disc_gain(status[15] ? ((unmute[1] & unmute[2]) ? both[16:1] : 16'(both)) : dr, status[12:11]);
    gl2 <= game_gain(game_l, status[14:13]);
    gr2 <= game_gain(game_r, status[14:13]);
    ml  <= dl2 + gl2;
    mr  <= dr2 + gr2;
end
reg [15:0] out_l, out_r;
always @(posedge clk) begin out_l <= sat(ml);  out_r <= sat(mr); end
assign AUDIO_L   = out_l;
assign AUDIO_R   = out_r;
assign AUDIO_S   = 1;
assign AUDIO_MIX = 0;
endmodule

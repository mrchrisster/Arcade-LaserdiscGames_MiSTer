//============================================================================
// Firefox (Atari Games, 1984) for MiSTer
//
// Atari's boardset with a Philips 22VP931 player: rtl/boards/firefox/fx_boards.sv.
// See docs/Firefox.md. Film reader, video and card handling as in FreedomFighter.sv.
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
    "Firefox;;",
    "SC0,TARFFD,Load Game (.tar);",
    "-;",
    "P1,Yoke;",
    "P1O[2:1],Mouse Speed,Normal,Slow,Fast;",
    "P1O[4],Up/Down,Normal,Swapped;",
    "P2,Video;",
    "P2O[6:5],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
    "P2O[9:7],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
    "P2O[10],Deinterlacing,Weave,Bob;",
    "P3,Audio;",
    "P3O[12:11],Disc Volume,Original,x2,Half,Off;",
    "P3O[14:13],Volume,Original,Half,Quarter,Off;",
    "P3O[15],Disc Sound,Stereo,Both Speakers;",
    "-;",
    "O[16],Autosave Settings,On,Off;",
    "O[17],Show Read-Ahead,Off,On;",
    "DIP;",
    "O[18],Self-Test Switch,Off,On;",
    "R[0],Reset;",
    "J1,Left Fire,Right Fire,Left Thumb,Right Thumb,Coin,Coin 2,Aux Coin;",
    "jn,A,B,X,Y,Select,Start;",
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
// index 0 = ROMs, 4 = saved settings and scores, 254 = option switches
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
wire rom_we  = b_we & is_rom & (b_addr < 27'h48000);
wire set_we  = b_we & ~b_tar & (ioctl_index[7:0] == 8'd4) & (b_addr < 27'd256);
reg [7:0] opt0 = 0, opt1 = 0;
always @(posedge clk) if (b_we & ~b_tar & ioctl_index[7:0] == 8'd254 & b_addr[26:1] == 0) if (b_addr[0]) opt1 <= b_data; else opt0 <= b_data;

reg loaded = 0, dl_q;
always @(posedge clk) begin
    dl_q <= ioctl_download;
    if (dl_q & ~ioctl_download & (ioctl_index[7:0] == 8'd0) || tar_done) loaded <= 1;
end

//---------------------------------------------------------------- reset
reg [15:0] rst_t = 16'hFFFF;
wire hard = RESET | ~locked | buttons[1] | status[0] | (ioctl_download & ioctl_index[7:0] != 8'd254) | tar_busy | ~loaded;
always @(posedge clk) begin
    if (hard) rst_t <= 16'hFFFF; else if (rst_t != 0) rst_t <= rst_t - 16'd1;
end
reg reset = 1;
always @(posedge clk) reset <= (rst_t != 0);

//---------------------------------------------------------------- settings memory: the EEPROM side of the board's two X2212
wire  [7:0] nv_q;
wire        nv_written;
reg         nv_half = 0;
reg   [2:0] nv_t = 0;
reg         dirty = 0, osd_q;
wire  [7:0] nv_a = ioctl_download ? b_addr[7:0] : {ioctl_addr[7:1], nv_half};
always @(posedge clk) begin
    nv_t <= nv_t + 3'd1;                    // read both halves of the word in turn
    if (nv_t == 3'd7) begin
        nv_half <= ~nv_half;
        if (nv_half) ioctl_din[15:8] <= nv_q; else ioctl_din[7:0] <= nv_q;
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
reg k_up = 0, k_down = 0, k_left = 0, k_right = 0, k_lf = 0, k_rf = 0, k_lt = 0, k_rt = 0, k_coin = 0, k_coin2 = 0, k_aux = 0, k_slam = 0, key_q = 0;
always @(posedge clk) begin
    key_q <= ps2_key[10];
    if (key_q != ps2_key[10])
        case (ps2_key[7:0])
            8'h75: k_up    <= ps2_key[9];
            8'h72: k_down  <= ps2_key[9];
            8'h6B: k_left  <= ps2_key[9];
            8'h74: k_right <= ps2_key[9];
            8'h14: k_lf    <= ps2_key[9];   // Ctrl
            8'h11: k_rf    <= ps2_key[9];   // Alt
            8'h29: k_lt    <= ps2_key[9];   // Space
            8'h12: k_rt    <= ps2_key[9];   // Shift
            8'h2E: k_coin  <= ps2_key[9];   // 5
            8'h36: k_coin2 <= ps2_key[9];   // 6
            8'h46: k_aux   <= ps2_key[9];   // 9
            8'h2C: k_slam  <= ps2_key[9];   // T
            default: ;
        endcase
end
wire [31:0] joy = joystick_0 | joystick_1;
wire  [7:0] pitch, roll;
wire  [1:0] m_btn;
fx_stick yoke
(
    .clk, .reset, .ps2_mouse, .stick(stick_0), .pad({joy[3] | k_up, joy[2] | k_down, joy[1] | k_left, joy[0] | k_right}),
    .speed(status[2:1]), .inv_y(status[4]), .pitch, .roll, .mouse_btn(m_btn)
);
wire [7:0] rdin0 = ~{m_btn[0] | joy[4] | k_lf, m_btn[1] | joy[5] | k_rf, joy[6] | k_lt, joy[7] | k_rt, k_slam, status[18], 2'b00};

//---------------------------------------------------------------- the boards
wire  [3:0] led;
wire  [1:0] coin_cnt;
wire  [7:0] disc_py;
wire [16:0] frame;
wire  [8:0] line;
wire  [2:0] unmute;
wire        line_start, disc_field, disc_active, field_start, moving, ce_pix2, hs, vs, hb, vb, vfield;
wire  [9:0] disc_px;
wire [23:0] disc_rgb, rgb;
wire signed [15:0] game_l, game_r, disc_l, disc_r;
wire [124:0] link_log;
reg  signed [15:0] dl, dr;
fx_boards boards
(
    .clk, .reset, .dl_we(rom_we), .dl_addr(b_addr[18:0]), .dl_data(b_data),
    .rdin0, .opt0, .opt1, .coin_l(~(joy[8] | k_coin)), .coin_r(~(joy[9] | k_coin2)), .coin_aux(~(joy[10] | k_aux)), .pitch, .roll, .led, .coin_cnt,
    .nv_addr(nv_a), .nv_we(set_we), .nv_din(b_data), .nv_q, .nv_stored(nv_written),
    .frame, .line_start, .line, .moving, .unmute, .disc_field, .disc_active, .field_start, .disc_px, .disc_py, .disc_rgb,
    .ce_pix(ce_pix2), .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb), .field(vfield), .dsk_l(dl), .dsk_r(dr), .snd_left(game_l), .snd_right(game_r), .link_log
);

//---------------------------------------------------------------- the disc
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
    .clk, .reset(~locked), .deep(11'd62), .img_mounted(d_mounted), .img_size(d_size), .sd_lba(d_lba), .sd_rd(d_rd), .sd_ack(d_ack), .sd_buff_addr, .sd_buff_dout, .sd_buff_wr(d_wr),
    .ddr_busy(DDRAM_BUSY), .ddr_burst(DDRAM_BURSTCNT), .ddr_addr(DDRAM_ADDR), .ddr_dout(DDRAM_DOUT), .ddr_ready(DDRAM_DOUT_READY),
    .ddr_rd(DDRAM_RD), .ddr_din(DDRAM_DIN), .ddr_we(DDRAM_WE),
    .forecast(frame[15:0] + 16'd1), .step(11'd0), .phase(8'd0), .frame, .field(disc_field), .line_start, .line, .active(disc_active), .px(disc_px), .py(disc_py),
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
`ifdef FX_LINK_LOG                          // 125 bits, 6 pixels each, read back by tools/fx/link_log.py
reg   [2:0] log_c;
reg [124:0] log_s;
always @(posedge clk) if (ce_pix2) begin
    if (hb)                 begin log_c <= 3'd0;  log_s <= link_log; end
    else if (log_c == 3'd5) begin log_c <= 3'd0;  log_s <= log_s << 1; end
    else                    log_c <= log_c + 3'd1;
end
wire [23:0] out_rgb = (bar_y >= 9'd228 && bar_y < 9'd236) ? {24{log_s[124]}} : rgb;
`else
wire [23:0] out_rgb = bar_on ? bar_c : rgb;
`endif

wire [1:0] ar = status[6:5];
assign VIDEO_ARX = (ar == 0) ? 13'd4 : 13'(ar) - 13'd1;
assign VIDEO_ARY = (ar == 0) ? 13'd3 : 13'd0;
// Vertical sync keeps its half-line shift in every other field: that is the interlace on a CRT. sys/arcade_video.v would
// remove it, so the mixer is used directly. Only the scandoubler gets a vertical sync that starts with a line.
wire       doubled = forced_scandoubler | (status[9:7] != 0);
wire       crt_hs, crt_vs;
fx_crt_sync crt_sync (.clk, .ce(ce_pix2), .hs_in(hs), .vs_in(vs), .hs_out(crt_hs), .vs_out(crt_vs));
reg        v_ce, v_hs, v_vs, v_hb, v_vb, v_f1;
reg [23:0] v_rgb;
always @(posedge clk) begin
    v_ce <= ce_pix2;
    if (ce_pix2) begin
        v_rgb <= out_rgb;  v_hs <= crt_hs;  v_hb <= hb;
        if (~doubled | (crt_hs & ~v_hs)) v_vs <= crt_vs;
        if (v_hb & ~hb) v_vb <= vb;
        if (vb) v_f1 <= vfield;             // 1 = the lower lines
    end
end
video_mixer #(.LINE_LENGTH(760), .HALF_DEPTH(0), .GAMMA(1)) video_mixer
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
// The disc's level against the game is set by pots on the board; here it follows the ratio MAME uses (docs/Firefox.md).
function automatic signed [15:0] disc_gain(input signed [16:0] s, input [1:0] v);
    case (v)
        2'd0:    return 16'(s >>> 2);
        2'd1:    return 16'(s >>> 1);
        2'd2:    return 16'(s >>> 3);
        default: return 16'sd0;
    endcase
endfunction
wire signed [15:0] pl_l, pl_r;
ldp_22vp931_audio player_audio(.on1(unmute[1]), .on2(unmute[2]), .in1(disc_l), .in2(disc_r), .out_l(pl_l), .out_r(pl_r));
wire signed [16:0] both = 17'(pl_l) + 17'(pl_r);
always @(posedge clk) begin
    dl <= disc_gain(status[15] ? 17'(both >>> 1) : 17'(pl_l), status[12:11]);
    dr <= disc_gain(status[15] ? 17'(both >>> 1) : 17'(pl_r), status[12:11]);
end
reg [15:0] out_l, out_r;
always @(posedge clk) begin
    out_l <= (status[14:13] == 2'd3) ? 16'd0 : game_l >>> status[14:13];
    out_r <= (status[14:13] == 2'd3) ? 16'd0 : game_r >>> status[14:13];
end
assign AUDIO_L   = out_l;
assign AUDIO_R   = out_r;
assign AUDIO_S   = 1;
assign AUDIO_MIX = 0;
endmodule

//============================================================================
// chd_video_top.sv — Gate 4 CHD Video, Audio & DDR3 Engine (ram1 exclusive)
//============================================================================
// Replaces mpeg2video + mem_shim_burst + m2v_es_streamer under `CHD_VIDEO`.
// Owns DDR3 ram1 (DDRAM_*, 90 MHz) exclusively.
//
// Shared DDR3 layout (physical 0x3800_0000 .. 0x3C5B_FFFF, 70 MB):
//   0x3800_0000 (word 0x0700_0000): FPGA -> Linux mailbox (5 x 64-bit words)
//   0x3800_0040 (word 0x0700_0008): Linux -> FPGA mailbox (4 x 64-bit words)
//   0x3810_0000 (word 0x0702_0000): 128 x 512 KB field slots (slot = field[6:0], 64 MB)
//     +0x0000 (word +0)   : Slot header (4 x 64-bit words, magic="SLOT" written last)
//     +0x0040 (word +8)   : Decoded 16-bit stereo PCM (up to 1024 samples = 512 words, 4 KB)
//     +0x1040 (word +520) : Compressed 'avhu' video payload (up to 508 KB — fits NTSC & PAL!)
//   0x3C10_0000 (word 0x0782_0000): Quad YUY2 framebuffers (4 x 1 MB = 512 lines x 2048 B)
//   0x3C50_0000 (word 0x078A_0000): Full-disc AVLD table (512 KB, 131072 fields)
//   0x3C58_0000 (word 0x078B_0000): Full-disc PIC2FLD LUT (256 KB, 65536 pics)
//============================================================================

`timescale 1ns/1ps

module chd_video_top
#(
    parameter [16:0] LEADIN = 17'd900
)
(
    input  wire        clk_core,       // 80 MHz core clock
    input  wire        clk_mem,        // 90 MHz DDR3 + avhu_video_dec clock
    input  wire        dot_clk,        // 27 MHz video output clock
    input  wire        reset_core,     // active-high core reset
    input  wire        rst_mem_n,      // active-low clk_mem reset
    input  wire        rst_dot_n,      // active-low dot_clk reset

    // ---- LD-V1000 / universal player position & control (clk_core) ----
    input  wire [16:0] ldv_track,      // track (use_fw=1) OR 1-based picture number (use_fw=0)
    input  wire        ldv_fieldnum,   // 0=top, 1=bottom
    input  wire        ldv_fetch,      // 1-clk pulse when track/frame updated
    input  wire        ldv_use_fw,     // 1=LD-V1000 fw track mode, 0=universal curr_frame mode (PIC2FLD)
    input  wire  [1:0] ldv_sub_fld,    // sub-field offset (0..2) in universal mode
    input  wire  [7:0] game_mod,       // active game_mod for chd_feeder auto-switch
    input  wire        ldp_playing,    // 1 when playing (for audio & missed-field counter)
    input  wire  [2:0] ldv_squelch,    // {video_sq, aud2_sq, aud1_sq}
    input  wire  [1:0] ldp_aud_en,     // {ch1, ch2} audio enable
    input  wire        pause_cpu,
    input  wire        seek_pulse,     // 1-clk pulse in clk_core when game issues a seek (arms HLE seek-hold)
    input  wire  [1:0] vid_timing,     // 0=HDMI 480p/576p, 1=CRT 480i/576i, 2=CRT 240p/288p (dot_clk)
    input  wire  [3:0] disp_shrink,    // CRT scale (dot_clk): even k=0..14, picture=(120-k)/120 in NTSC 15kHz

    // ---- AVLD VBI output & 480i VSYNC genlock tick back to ldv_mech (clk_core) ----
    output reg         avld_en,        // 1 once Linux CHD feeder reports chd_ready
    output reg         avld_valid,     // 1 if current field is within CHD total_fields
    output reg  [23:0] avld_line1718,  // raw 24-bit Philips code (lines 17/18)
    output reg  [16:0] avld_pic_bin,   // binary picture number decoded from BCD
    output reg         chd_vsync_tick, // 1-clk pulse in clk_core at every 480i/576i VBlank (genlock!)
    output reg         chd_pal_mode,   // 1 when active CHD is PAL 576i 50 Hz (clk_core)
    output reg         chd_seek_ready, // 0 while HLE/universal seek is waiting for landing slot decode (clk_core)

    // ---- Stereo PCM audio out (clk_core, 44,056 Hz locked to 59.94 Hz) ----
    output reg signed [15:0] aud_l,
    output reg signed [15:0] aud_r,

    // ---- Video output (dot_clk, drop-in match to mpeg2video -> ovl_line_cdc) ----
    output reg   [7:0] vid_r,
    output reg   [7:0] vid_g,
    output reg   [7:0] vid_b,
    output reg         vid_pixel_en,
    output reg         vid_hsync,
    output reg         vid_vsync,
    output reg  [11:0] vid_h_pos_al,
    output reg  [11:0] vid_v_pos_al,
    output reg         vid_hb_al,
    output reg         vid_vb_al,
    output reg         vid_live,
    output reg  [13:0] vid_hsz,
    output reg  [13:0] vid_vsz,

    // ---- DDR3 ram1 port (clk_mem, 90 MHz exclusive) ----
    output reg  [28:0] ddr3_addr,
    output reg   [7:0] ddr3_burstcnt,
    output reg         ddr3_read,
    output reg         ddr3_write,
    output reg  [63:0] ddr3_writedata,
    output reg   [7:0] ddr3_byteenable,
    input  wire [63:0] ddr3_readdata,
    input  wire        ddr3_readdatavalid,
    input  wire        ddr3_waitrequest
);

    localparam [28:0] MBX_TX_BASE = 29'h0700_0000; // 0x3800_0000
    localparam [28:0] MBX_RX_BASE = 29'h0700_0008; // 0x3800_0040
    localparam [28:0] SLOT_BASE   = 29'h0702_0000; // 0x3810_0000 (128 x 65536 words = 512 KB/slot)
    // Quad-buffered YUY2 framebuffers (2 per parity -> 100% tear-free VBlank flip!)
    localparam [28:0] FB_E0_BASE  = 29'h0782_0000; // 0x3C10_0000 (even/top bank 0)
    localparam [28:0] FB_E1_BASE  = 29'h0784_0000; // 0x3C20_0000 (even/top bank 1)
    localparam [28:0] FB_O0_BASE  = 29'h0786_0000; // 0x3C30_0000 (odd/bot  bank 0)
    localparam [28:0] FB_O1_BASE  = 29'h0788_0000; // 0x3C40_0000 (odd/bot  bank 1)
    // Full-disc AVLD lookup table (512 KB, 2 fields per 64-bit word -> <1 us instant lookup!)
    localparam [28:0] AVLD_TBL_BASE = 29'h078A_0000; // 0x3C50_0000 .. 0x3C57_FFFF
    // Full-disc Picture->Field lookup table (256 KB, 2 x 32-bit entries/word, 65536 pics -> universal mode!)
    localparam [28:0] PIC2FLD_BASE  = 29'h078B_0000; // 0x3C58_0000 .. 0x3C5B_FFFF

    localparam [31:0] MAGIC_CHD1  = 32'h43484431;  // "CHD1"
    localparam [31:0] MAGIC_HOST  = 32'h484F5354;  // "HOST"
    localparam [31:0] MAGIC_SLOT  = 32'h534C4F54;  // "SLOT"

    // ========================================================================
    // 1. CDC: clk_core -> clk_mem (head track/fieldnum/fetch pulse & play state)
    // ========================================================================
    reg        core_fetch_tgl;
    reg        core_seek_armed;
    reg        core_seek_lat;
    reg  [2:0] core_seek_done_sync;
    wire       core_seek_done_edge = core_seek_done_sync[2] ^ core_seek_done_sync[1];
    reg        mem_seek_done_tgl;
    reg [16:0] core_track_lat;
    reg        core_fnum_lat;
    reg        core_use_fw_lat;
    reg  [1:0] core_sub_lat;
    reg  [7:0] core_gmod_lat;
    reg        core_play_lat;
    reg  [2:0] core_sq_lat;

    always @(posedge clk_core) begin
        if (reset_core) begin
            core_fetch_tgl      <= 1'b0;
            core_seek_armed     <= 1'b0;
            core_seek_lat       <= 1'b0;
            core_seek_done_sync <= 3'b000;
            chd_seek_ready      <= 1'b1;
            core_track_lat      <= 17'd901;
            core_fnum_lat       <= 1'b0;
            core_use_fw_lat     <= 1'b1;
            core_sub_lat        <= 2'd0;
            core_gmod_lat       <= 8'd0;
            core_play_lat       <= 1'b0;
            core_sq_lat         <= 3'b000;
        end else begin
            core_seek_done_sync <= {core_seek_done_sync[1:0], mem_seek_done_tgl};
            core_play_lat       <= ldp_playing;
            core_sq_lat         <= ldv_squelch;
            core_gmod_lat       <= game_mod;
            core_use_fw_lat     <= ldv_use_fw;

            // HLE/universal seek-hold handshake:
            //   - LD-V1000 firmware (use_fw=1) or no CHD live (!avld_en) -> always ready (never stall fw/boot)
            //   - HLE/universal seek_pulse -> hold disc_hold until landing slot hits & decodes (usually <5 ms;
            //     cleanly absorbs 100-250 ms cold-seek storage spikes with zero missed fields!)
            if (ldv_use_fw || !avld_en) begin
                core_seek_armed <= 1'b0;
                chd_seek_ready  <= 1'b1;
            end else begin
                if (core_seek_done_edge)
                    chd_seek_ready <= 1'b1;
                if (seek_pulse) begin
                    chd_seek_ready  <= 1'b0;
                    core_seek_armed <= 1'b1;
                end
            end

            if (ldv_fetch) begin
                core_track_lat  <= ldv_track;
                core_fnum_lat   <= ldv_fieldnum;
                core_sub_lat    <= ldv_sub_fld;
                core_seek_lat   <= (!ldv_use_fw && avld_en) && (core_seek_armed || seek_pulse);
                if (!seek_pulse)
                    core_seek_armed <= 1'b0;
                core_fetch_tgl  <= ~core_fetch_tgl;
            end
        end
    end

    reg  [2:0] mem_fetch_sync;
    reg [16:0] mem_req_track;
    reg        mem_req_fnum;
    reg        mem_use_fw;
    reg  [1:0] mem_req_sub;
    reg  [7:0] mem_game_mod;
    reg        mem_playing;
    reg  [2:0] mem_squelch;
    reg        mem_fetch_pend;
    reg        mem_seek_wait;
    reg        mem_seek_decoding;
    reg        mem_seek_poll;
    reg [31:0] mem_req_seq;
    reg [31:0] mem_tgt_field_idx;

    wire mem_fetch_edge = mem_fetch_sync[2] ^ mem_fetch_sync[1];

    // Periodic mailbox poll timer (~1 ms @ 90 MHz) so host_ready is seen even while stopped
    reg [16:0] poll_cnt;
    wire       poll_tick = (poll_cnt == 17'd90000);

    // ========================================================================
    // 2. Scanout Timing Generator (dot_clk = 27.000 MHz)
    //    Supports NTSC & PAL in all 3 modes:
    //      vid_timing==0: Progressive 480p (858x525 @ 59.94 Hz) / 576p (864x625 @ 50.00 Hz), 1:1 27 MHz
    //      vid_timing==1: Interlaced  480i (1716x262.5 @ 59.94 Hz) / 576i (1728x312.5 @ 50.00 Hz), pixrep
    //      vid_timing==2: Progressive 240p (1716x262 @ 60.05 Hz) / 288p (1728x312 @ 50.08 Hz), pixrep
    // ========================================================================
    reg [10:0] h_cnt;      // 0..857/863 (prog) or 0..1715/1727 (15kHz pixrep)
    reg  [9:0] v_cnt;      // 0..524/624 (prog) or 0..261/262/311/312 (15kHz)
    reg        dot_field;  // 0=even/top, 1=odd/bottom (interlaced only)

    // Synced video geometry, PAL flag & live flag into dot_clk
    reg        dot_live_s1, dot_live;
    reg        dot_pal_s1,  dot_pal;
    reg [10:0] dot_w_s1, dot_w;
    reg  [9:0] dot_h_s1, dot_h;
    reg        dot_vsq_s1, dot_vsq;
    reg        dot_fbrdy_s1, dot_fbrdy;
    reg        dot_show;               // clean top-of-field unblank gate (zero mid-field / stale flashes!)

    wire        dot_prog = (vid_timing == 2'd0);
    wire        dot_il   = (vid_timing == 2'd1);
    wire        dot_p240 = (vid_timing == 2'd2);

    wire [10:0] h_act = dot_prog ? 11'd720 : 11'd1440;
    wire [10:0] h_max = dot_prog ? (dot_pal ? 11'd863  : 11'd857)
                                 : (dot_pal ? 11'd1727 : 11'd1715);
    wire  [9:0] v_act = dot_prog ? (dot_pal ? 10'd576  : 10'd480)
                                 : (dot_pal ? 10'd288  : 10'd240);
    wire  [9:0] v_max = dot_prog ? (dot_pal ? 10'd624  : 10'd524)
                                 : (dot_pal ? ((dot_il && !dot_field) ? 10'd312 : 10'd311)
                                            : ((dot_il && !dot_field) ? 10'd262 : 10'd261));

    // Cross-domain line-prefetch & VBlank handshake (dot_clk -> clk_mem & clk_core)
    reg        dot_lreq_tgl;
    reg  [8:0] dot_lreq_y;
    reg        dot_lreq_bank;
    reg        dot_lreq_fnum;
    reg        dot_vbl_tgl;            // toggles once per field/frame at v_cnt==v_act, h_cnt==0

    // Vertical crop:
    //   PAL  312-line VBI discs crop 24 lines (288 active); shorter PAL discs center-crop; <=288 crop 0.
    //   NTSC 262-line VBI discs crop 22 lines (240 active); 244-line discs center-crop 2; <=240 crop 0.
    wire [8:0] dot_ycrop = dot_pal
        ? ((dot_h >= 10'd310) ? 9'd24 : (dot_h > 10'd288) ? {1'b0, (dot_h[8:1] - 8'd144)} : 9'd0)
        : ((dot_h >= 10'd260) ? 9'd22 : (dot_h > 10'd240) ? {1'b0, (dot_h[8:1] - 8'd120)} : 9'd0);

    // CRT scale (NTSC 15 kHz 480i/240p only): shrink video into [3k..720-3k-1] x [k..240-k-1] matching ovl_line_cdc
    wire        shr_en  = (disp_shrink != 4'd0) && !dot_pal && !dot_prog;
    wire [10:0] shr_hx0 = {5'd0, disp_shrink, 2'b00} + {6'd0, disp_shrink, 1'b0}; // 6k dots (3k pixels)
    wire [10:0] shr_hx1 = 11'd1440 - shr_hx0;
    wire  [8:0] shr_vy0 = {5'd0, disp_shrink};
    wire  [8:0] shr_vy1 = 9'd240 - {5'd0, disp_shrink};
    reg  [12:0] shr_mul;
    reg   [8:0] shr_v_rel_q, shr_src_y;
    reg  [21:0] shr_vp;
    wire [22:0] shr_vrnd = {1'b0, shr_vp} + 23'd2048;
    wire  [9:0] nxt_v_w  = (v_cnt >= v_max) ? 10'd0 : (v_cnt + 10'd1);

    always @(posedge dot_clk) begin
        case (disp_shrink[3:1])
            3'd0: shr_mul <= 13'd4096;  3'd1: shr_mul <= 13'd4165;  3'd2: shr_mul <= 13'd4237;  3'd3: shr_mul <= 13'd4312;
            3'd4: shr_mul <= 13'd4389;  3'd5: shr_mul <= 13'd4468;  3'd6: shr_mul <= 13'd4551;  default: shr_mul <= 13'd4637;
        endcase
        // 3-stage vertical map computed early in the line (h_cnt 58..60) before prefetch at h_cnt==64
        if (h_cnt == 11'd58)
            shr_v_rel_q <= (nxt_v_w[8:0] >= shr_vy0 && nxt_v_w[8:0] < shr_vy1) ? (nxt_v_w[8:0] - shr_vy0) : 9'd0;
        if (h_cnt == 11'd59)
            shr_vp <= shr_v_rel_q * shr_mul;
        if (h_cnt == 11'd60)
            shr_src_y <= (shr_vrnd[22:12] > 11'd239) ? 9'd239 : shr_vrnd[20:12];
    end

    always @(posedge dot_clk or negedge rst_dot_n) begin
        if (!rst_dot_n) begin
            h_cnt         <= 11'd0;
            v_cnt         <= 10'd0;
            dot_field     <= 1'b0;
            dot_lreq_tgl  <= 1'b0;
            dot_lreq_y    <= 9'd0;
            dot_lreq_bank <= 1'b0;
            dot_lreq_fnum <= 1'b0;
            dot_vbl_tgl   <= 1'b0;
            dot_live_s1   <= 1'b0; dot_live <= 1'b0;
            dot_pal_s1    <= 1'b0; dot_pal  <= 1'b0;
            dot_w_s1      <= 11'd720; dot_w <= 11'd720;
            dot_h_s1      <= 10'd262; dot_h <= 10'd262;
            dot_vsq_s1    <= 1'b0; dot_vsq  <= 1'b0;
            dot_fbrdy_s1  <= 1'b0; dot_fbrdy <= 1'b0;
            dot_show      <= 1'b0;
        end else begin
            dot_live_s1  <= mem_chd_live;                 dot_live  <= dot_live_s1;
            dot_pal_s1   <= mem_pal_mode;                 dot_pal   <= dot_pal_s1;
            dot_w_s1     <= mem_host_w;                   dot_w     <= dot_w_s1;
            dot_h_s1     <= mem_host_h;                   dot_h     <= dot_h_s1;
            dot_vsq_s1   <= mem_squelch[2];               dot_vsq   <= dot_vsq_s1;
            dot_fbrdy_s1 <= (fb_fresh_e && fb_fresh_o);   dot_fbrdy <= dot_fbrdy_s1;

            // Blank immediately on video squelch; unblank ONLY cleanly at top of a fresh field/frame!
            if (dot_vsq || !dot_live)
                dot_show <= 1'b0;
            else if (h_cnt >= h_max && v_cnt >= v_max && dot_fbrdy)
                dot_show <= 1'b1;

            if (h_cnt >= h_max) begin
                h_cnt <= 11'd0;
                if (v_cnt >= v_max) begin
                    v_cnt     <= 10'd0;
                    dot_field <= dot_il ? ~dot_field : 1'b0;
                end else begin
                    v_cnt <= v_cnt + 10'd1;
                end
            end else begin
                h_cnt <= h_cnt + 11'd1;
            end

            // Fire VBlank toggle at exact start of VBlank (v_cnt == v_act, h_cnt == 0)
            // Drives both atomic buffer flip in clk_mem and genlocked 59.94/50 Hz field_tick in clk_core!
            if (v_cnt == v_act && h_cnt == 11'd0)
                dot_vbl_tgl <= ~dot_vbl_tgl;

            // Trigger DDR3 prefetch for the NEXT active line into the idle ping-pong bank (~v_cnt[0]) at h_cnt==64.
            // Gives 29.4 us margin in 480p/576p and 61.2 us in 480i/576i/240p!
            if (h_cnt == 11'd64) begin
                if (v_cnt >= v_max) begin
                    dot_lreq_y    <= dot_ycrop + (shr_en ? shr_src_y : 9'd0);
                    dot_lreq_bank <= 1'b0;
                    dot_lreq_fnum <= dot_il ? ~dot_field : 1'b0; // line 0: next field in 480i, FB_E in 480p/240p
                    dot_lreq_tgl  <= ~dot_lreq_tgl;
                end else if (v_cnt < (v_act - 10'd1)) begin
                    if (dot_prog) begin
                        dot_lreq_y    <= dot_ycrop + nxt_v_w[9:1];
                        dot_lreq_bank <= nxt_v_w[0];
                        dot_lreq_fnum <= nxt_v_w[0];             // weave: even lines from FB_E, odd from FB_O
                    end else begin
                        dot_lreq_y    <= dot_ycrop + (shr_en ? shr_src_y : nxt_v_w[8:0]);
                        dot_lreq_bank <= ~v_cnt[0];
                        dot_lreq_fnum <= dot_il ? dot_field : 1'b0;
                    end
                    dot_lreq_tgl <= ~dot_lreq_tgl;
                end
            end
        end
    end

    // ========================================================================
    // 3. Ping-Pong 2-Line YUY2 Buffer (clk_mem write 64-bit -> dot_clk read 64-bit)
    //    2 banks x 256 words x 64-bit = 512 x 64-bit (~4 M10Ks)
    // ========================================================================
    (* ramstyle = "M10K" *) reg [63:0] line_buf [0:511];
    reg        lbuf_we;
    reg  [8:0] lbuf_waddr;
    reg [63:0] lbuf_wdata;

    always @(posedge clk_mem) begin
        if (lbuf_we)
            line_buf[lbuf_waddr] <= lbuf_wdata;
    end

    // Horizontal Bresenham mapper for CRT scale: maps 720-6k active pixels -> 0..719
    wire [9:0]  shr_w_pix  = 10'd720 - shr_hx0[9:0]; // 720 - 6k (exact match to ovl_line_cdc safe_w!)
    wire        shr_in_x   = !shr_en || ((h_cnt >= shr_hx0) && (h_cnt < shr_hx1));
    wire        shr_in_y   = !shr_en || ((v_cnt[8:0] >= shr_vy0) && (v_cnt[8:0] < shr_vy1));
    wire        shr_in_box = shr_in_x && shr_in_y;
    reg  [9:0]  shr_px;
    reg  [10:0] shr_hacc;
    wire [10:0] shr_hnext  = shr_hacc + 11'd720;
    wire [10:0] shr_w11    = {1'b0, shr_w_pix};
    wire [10:0] shr_w11_x2 = {shr_w_pix, 1'b0};

    always @(posedge dot_clk or negedge rst_dot_n) begin
        if (!rst_dot_n) begin
            shr_px   <= 10'd0;
            shr_hacc <= 11'd0;
        end else if (!shr_en || !shr_in_x) begin
            shr_px   <= 10'd0;
            shr_hacc <= 11'd0;
        end else if (h_cnt[0]) begin
            if (shr_hnext >= shr_w11_x2) begin
                shr_hacc <= shr_hnext - shr_w11_x2;
                shr_px   <= (shr_px >= 10'd718) ? 10'd719 : (shr_px + 10'd2);
            end else begin
                shr_hacc <= shr_hnext - shr_w11;
                shr_px   <= (shr_px >= 10'd719) ? 10'd719 : (shr_px + 10'd1);
            end
        end
    end

    wire [9:0] dot_px    = dot_prog ? h_cnt[9:0] : (shr_en ? shr_px : h_cnt[10:1]); // 0..719 during active
    wire [8:0] lbuf_radr = {v_cnt[0], dot_px[9:2]};
    reg [63:0] lbuf_q;

    always @(posedge dot_clk) begin
        lbuf_q <= line_buf[lbuf_radr];
    end

    // Pipeline stage 1: extract Y, Cb, Cr for current pixel (dot_px[1:0])
    reg [10:0] h_d1, h_d2, h_d3;
    reg  [9:0] v_d1, v_d2, v_d3;
    reg        f_d1, f_d2, f_d3;
    reg        inb_d1, inb_d2, inb_d3;
    reg  [1:0] px_sub_d1;

    reg  [7:0] y_s1, cb_s1, cr_s1;
    reg signed [17:0] r_s2, g_s2, b_s2;

    always @(posedge dot_clk) begin
        h_d1 <= h_cnt;  h_d2 <= h_d1;  h_d3 <= h_d2;
        v_d1 <= v_cnt;  v_d2 <= v_d1;  v_d3 <= v_d2;
        f_d1 <= dot_field; f_d2 <= f_d1; f_d3 <= f_d2;
        inb_d1 <= shr_in_box; inb_d2 <= inb_d1; inb_d3 <= inb_d2;
        px_sub_d1 <= dot_px[1:0];

        // Select Y, Cb, Cr from 64-bit word {Cr2, Y3, Cb2, Y2, Cr0, Y1, Cb0, Y0}
        case (px_sub_d1)
            2'd0: begin y_s1 <= lbuf_q[7:0];   cb_s1 <= lbuf_q[15:8];  cr_s1 <= lbuf_q[31:24]; end
            2'd1: begin y_s1 <= lbuf_q[23:16]; cb_s1 <= lbuf_q[15:8];  cr_s1 <= lbuf_q[31:24]; end
            2'd2: begin y_s1 <= lbuf_q[39:32]; cb_s1 <= lbuf_q[47:40]; cr_s1 <= lbuf_q[63:56]; end
            2'd3: begin y_s1 <= lbuf_q[55:48]; cb_s1 <= lbuf_q[47:40]; cr_s1 <= lbuf_q[63:56]; end
        endcase

        // Stage 2: BT.601 studio-swing YCbCr -> RGB (scaled by 256)
        begin : yuv2rgb
            reg signed [9:0] c_v, d_v, e_v;
            c_v = (y_s1 > 8'd16) ? $signed({2'b00, y_s1 - 8'd16}) : 10'sd0;
            d_v = $signed({2'b00, cb_s1}) - 10'sd128;
            e_v = $signed({2'b00, cr_s1}) - 10'sd128;
            r_s2 <= (18'sd298 * c_v) + (18'sd409 * e_v) + 18'sd128;
            g_s2 <= (18'sd298 * c_v) - (18'sd100 * d_v) - (18'sd208 * e_v) + 18'sd128;
            b_s2 <= (18'sd298 * c_v) + (18'sd516 * d_v) + 18'sd128;
        end

        // Stage 3: clamp to 8-bit RGB and align sync/blank signals (480p/576p, 480i/576i, 240p/288p)
        if (dot_prog) begin
            vid_vsync <= dot_pal ? ((v_d3 >= 10'd581) && (v_d3 < 10'd586))
                                 : ((v_d3 >= 10'd489) && (v_d3 < 10'd495));
            vid_hsync <= dot_pal ? ((h_d3 >= 11'd732) && (h_d3 < 11'd796))
                                 : ((h_d3 >= 11'd736) && (h_d3 < 11'd798));
        end else if (dot_p240) begin
            vid_vsync <= dot_pal ? ((v_d3 >= 10'd290) && (v_d3 < 10'd293))
                                 : ((v_d3 >= 10'd244) && (v_d3 < 10'd247));
            vid_hsync <= dot_pal ? ((h_d3 >= 11'd1464) && (h_d3 < 11'd1590))
                                 : ((h_d3 >= 11'd1472) && (h_d3 < 11'd1596));
        end else begin : vsync_il
            reg [10:0] vs_dot;
            reg  [9:0] vs_s, vs_e;
            vs_dot = f_d3 ? 11'd0 : (dot_pal ? 11'd864 : 11'd858);
            vs_s   = dot_pal ? 10'd290 : 10'd244;
            vs_e   = dot_pal ? 10'd293 : 10'd247;
            vid_vsync <= ((v_d3 == vs_s) && (h_d3 >= vs_dot)) ||
                         ((v_d3 >  vs_s) && (v_d3 <  vs_e))   ||
                         ((v_d3 == vs_e) && (h_d3 <  vs_dot));
            vid_hsync <= dot_pal ? ((h_d3 >= 11'd1464) && (h_d3 < 11'd1590))
                                 : ((h_d3 >= 11'd1472) && (h_d3 < 11'd1596));
        end
        vid_h_pos_al <= {1'b0, h_d3};
        vid_v_pos_al <= dot_il ? {1'b0, v_d3, f_d3} : {2'b00, v_d3};
        vid_hb_al    <= (h_d3 >= h_act);
        vid_vb_al    <= (v_d3 >= v_act);
        vid_pixel_en <= (h_d3 < h_act) && (v_d3 < v_act);
        vid_live     <= dot_live;
        vid_hsz      <= 14'd720;
        vid_vsz      <= dot_p240 ? (dot_pal ? 14'd288 : 14'd240)
                                 : (dot_pal ? 14'd576 : 14'd480);

        if (!dot_show || !inb_d3 || (h_d3 >= h_act) || (v_d3 >= v_act)) begin
            vid_r <= 8'd0;
            vid_g <= 8'd0;
            vid_b <= 8'd0;
        end else begin
            vid_r <= (r_s2 < 18'sd0) ? 8'd0 : (r_s2[17:8] > 10'd255) ? 8'd255 : r_s2[15:8];
            vid_g <= (g_s2 < 18'sd0) ? 8'd0 : (g_s2[17:8] > 10'd255) ? 8'd255 : g_s2[15:8];
            vid_b <= (b_s2 < 18'sd0) ? 8'd0 : (b_s2[17:8] > 10'd255) ? 8'd255 : b_s2[15:8];
        end
    end

    // ========================================================================
    // 4. Stereo 16-bit PCM Audio FIFO (clk_mem write 64-bit -> clk_core read 32-bit)
    //    1024 x 64-bit + 1-bit odd-last-word flag (exact 735/736 sample count!)
    //    Plus FIFO-fill proportional NCO trim so audio never drifts or slows.
    // ========================================================================
    (* ramstyle = "M10K" *) reg [63:0] aud_fifo [0:1023];
    reg        aud_half [0:1023];      // 1 = only low 32-bit stereo sample is valid (odd 735-sample field!)
    reg [10:0] aud_wptr;               // 10-bit word address + 1 wrap bit (clk_mem)
    reg [11:0] aud_rptr;               // 11-bit sample index (bit[0] selects lo/hi 32-bit sample) (clk_core)
    reg        aud_we;
    reg  [9:0] aud_waddr;
    reg [63:0] aud_wdata;
    reg        aud_whalf;
    reg [63:0] aud_rdata;
    reg        aud_rhalf;

    // Gray-coded 11-bit word pointer sync (clk_mem -> clk_core AND clk_core -> clk_mem)
    wire [10:0] aud_wptr_gray = aud_wptr ^ (aud_wptr >> 1);
    reg  [10:0] aud_wg_s1, aud_wg_s2;
    reg  [10:0] aud_wptr_core;

    wire [10:0] aud_rword_core = aud_rptr[11:1];
    wire [10:0] aud_rptr_gray  = aud_rword_core ^ (aud_rword_core >> 1);
    reg  [10:0] aud_rg_s1, aud_rg_s2;
    reg  [10:0] aud_rptr_mem;
    wire [10:0] aud_fill_mem   = aud_wptr - aud_rptr_mem;

    always @(posedge clk_mem) begin
        if (aud_we) begin
            aud_fifo[aud_waddr] <= aud_wdata;
            aud_half[aud_waddr] <= aud_whalf;
        end
    end

    // Sync dot_vbl_tgl -> clk_core for genlocked 59.94006 Hz field_tick
    reg [2:0] core_vbl_sync;

    // Native CHD sample rate NCO from 80 MHz clk_core (44056, 44100, 48000, etc.)
    // with gentle +/-0.39% (>>8) FIFO-fill trim so audio locks cleanly to 480i/480p/240p/576i/576p.
    reg  [15:0] aud_rate_s1, aud_rate_core;
    wire [10:0] aud_fill_core = aud_wptr_core - aud_rptr[11:1];
    wire [15:0] aud_trim      = {8'd0, aud_rate_core[15:8]};
    wire [26:0] aud_nom       = {11'd0, aud_rate_core};
    wire [26:0] aud_hi        = aud_nom + {11'd0, aud_trim};
    wire [26:0] aud_lo        = aud_nom - {11'd0, aud_trim};
    wire [26:0] aud_step      = (aud_fill_core > 11'd740) ? aud_hi :
                                (aud_fill_core < 11'd250) ? aud_lo :
                                                            aud_nom;
    wire [10:0] aud_prime_thr = chd_pal_mode
        ? ((aud_rate_core >= 16'd46000) ? 11'd460 : 11'd420)
        : ((aud_rate_core >= 16'd46000) ? 11'd390 : 11'd360);
    reg  [26:0] aud_step_q;
    reg  [9:0]  aud_raddr_q;           // 1-cycle lagged read address: keeps aud_rptr next-state logic off the 8-M10K address bus
    reg  [26:0] aud_nco;
    reg         aud_primed;            // holds off drain until 1 field (~16 ms) is buffered after seek!
    wire        aud_tick = (aud_nco + aud_step_q >= 27'd80_000_000);
    wire [31:0] aud_samp = aud_rptr[0] ? aud_rdata[63:32] : aud_rdata[31:0];

    integer gi;
    always @(posedge clk_core) begin
        aud_raddr_q <= aud_rptr[10:1];
        aud_rdata   <= aud_fifo[aud_raddr_q];
        aud_rhalf   <= aud_half[aud_raddr_q];
        if (reset_core) begin
            core_vbl_sync  <= 3'b000;
            chd_vsync_tick <= 1'b0;
            aud_rate_s1    <= 16'd44056;
            aud_rate_core  <= 16'd44056;
            aud_step_q     <= 27'd44056;
            aud_wg_s1      <= 11'd0;
            aud_wg_s2      <= 11'd0;
            aud_wptr_core  <= 11'd0;
            aud_rptr       <= 12'd0;
            aud_nco        <= 27'd0;
            aud_primed     <= 1'b0;
            aud_l          <= 16'sd0;
            aud_r          <= 16'sd0;
        end else begin
            core_vbl_sync  <= {core_vbl_sync[1:0], dot_vbl_tgl};
            chd_vsync_tick <= core_vbl_sync[2] ^ core_vbl_sync[1];
            aud_rate_s1    <= mem_aud_rate;
            aud_rate_core  <= aud_rate_s1;
            aud_step_q     <= aud_step;

            aud_wg_s1 <= aud_wptr_gray;
            aud_wg_s2 <= aud_wg_s1;
            aud_wptr_core[10] <= aud_wg_s2[10];
            for (gi = 9; gi >= 0; gi = gi - 1)
                aud_wptr_core[gi] <= aud_wptr_core[gi + 1] ^ aud_wg_s2[gi];

            if (aud_tick)
                aud_nco <= aud_nco + aud_step_q - 27'd80_000_000;
            else
                aud_nco <= aud_nco + aud_step_q;

            // Flush stale audio when stopped/squelched, then prime 1 field (~360 words = 16 ms) before playing!
            if (!ldp_playing || ldv_squelch[2]) begin
                aud_rptr   <= {aud_wptr_core, 1'b0};
                aud_primed <= 1'b0;
                aud_l      <= 16'sd0;
                aud_r      <= 16'sd0;
            end else if (!aud_primed) begin
                aud_l <= 16'sd0;
                aud_r <= 16'sd0;
                if (aud_fill_core >= aud_prime_thr)
                    aud_primed <= 1'b1;
            end else if (aud_tick) begin
                if (aud_rptr[11:1] != aud_wptr_core) begin
                    // If this word is marked odd-last (only low sample valid), skip high slot!
                    if (!aud_rptr[0] && aud_rhalf)
                        aud_rptr <= aud_rptr + 12'd2;
                    else
                        aud_rptr <= aud_rptr + 12'd1;

                    if (!pause_cpu) begin
                        aud_l <= (ldp_aud_en[1] && !ldv_squelch[0]) ? $signed(aud_samp[15:0])  : 16'sd0;
                        aud_r <= (ldp_aud_en[0] && !ldv_squelch[1]) ? $signed(aud_samp[31:16]) : 16'sd0;
                    end else begin
                        aud_l <= 16'sd0;
                        aud_r <= 16'sd0;
                    end
                end else begin
                    aud_l <= 16'sd0;
                    aud_r <= 16'sd0;
                end
            end
        end
    end

    // ========================================================================
    // 5. avhu_video_dec Instance + Compact Input/Output Burst FIFOs (clk_mem 90 MHz)
    // ========================================================================
    // Input FIFO: 64 x 64-bit = 512 bytes (512B DDR3 read bursts -> byte serializer)
    reg [63:0] vin_buf [0:63];
    reg  [6:0] vin_wptr, vin_rptr_w;   // word pointers (0..63, bit 6 wrap)
    reg  [2:0] vin_bsel;               // byte select within 64-bit word (0..7)
    wire [6:0] vin_used = vin_wptr - vin_rptr_w;
    wire       vin_empty = (vin_wptr == vin_rptr_w);
    wire [63:0] vin_word = vin_buf[vin_rptr_w[5:0]];
    reg  [7:0] vin_byte;
    always @(*) begin
        case (vin_bsel)
            3'd0: vin_byte = vin_word[7:0];
            3'd1: vin_byte = vin_word[15:8];
            3'd2: vin_byte = vin_word[23:16];
            3'd3: vin_byte = vin_word[31:24];
            3'd4: vin_byte = vin_word[39:32];
            3'd5: vin_byte = vin_word[47:40];
            3'd6: vin_byte = vin_word[55:48];
            3'd7: vin_byte = vin_word[63:56];
        endcase
    end

    reg        dec_start, dec_abort;
    reg [10:0] dec_w;
    reg  [9:0] dec_h;
    reg [19:0] dec_vlen;
    wire       dec_in_ready;
    wire [7:0] dec_y0, dec_cb, dec_y1, dec_cr;
    wire [9:0] dec_x_pair;
    wire [8:0] dec_y;
    wire       dec_out_valid;
    wire       dec_busy, dec_done, dec_err;

    // Output packing FIFO: 64 x 64-bit words + 17-bit {y[8:0], xw[7:0]} offset
    reg [63:0] vout_buf  [0:63];
    reg [16:0] vout_off  [0:63];
    reg  [6:0] vout_wptr, vout_rptr;
    wire [6:0] vout_used = vout_wptr - vout_rptr;
    wire       vout_full = (vout_used >= 7'd60);
    reg [31:0] vout_lo_pair;
    reg        vout_has_lo;
    reg  [8:0] vout_cur_y;
    reg  [7:0] vout_cur_xw;

    wire dec_out_ready = !vout_full;

    avhu_video_dec u_avhu_dec (
        .clk        (clk_mem),
        .reset      (!rst_mem_n),
        .start      (dec_start),
        .abort      (dec_abort),
        .cfg_width  (dec_w),
        .cfg_height (dec_h),
        .cfg_vlen   (dec_vlen),
        .in_data    (vin_byte),
        .in_valid   (!vin_empty),
        .in_ready   (dec_in_ready),
        .out_y0     (dec_y0),
        .out_cb     (dec_cb),
        .out_y1     (dec_y1),
        .out_cr     (dec_cr),
        .out_x_pair (dec_x_pair),
        .out_y      (dec_y),
        .out_valid  (dec_out_valid),
        .out_ready  (dec_out_ready),
        .busy       (dec_busy),
        .done       (dec_done),
        .err        (dec_err)
    );

    // ========================================================================
    // 6. Main DDR3 ram1 Arbiter & Field Decode Controller (clk_mem 90 MHz)
    // ========================================================================
    reg        disp_buf;               // 0 or 1: currently displayed framebuffer
    reg        mem_chd_live;           // 1 once at least 1 field decoded & host_ready
    reg        mem_host_ready;
    reg        mem_has_avld;
    reg        mem_pal_mode;           // 1 for PAL 576i 50 Hz CHDs (MBX_RX[0] bit 2)
    reg [15:0] mem_aud_rate;           // Native CHD audio sample rate in Hz (MBX_RX[1][47:32])
    reg [10:0] mem_host_w;
    reg  [9:0] mem_host_h;
    reg [31:0] mem_total_fields;
    reg [31:0] mem_missed_fields;
    reg [31:0] mem_decoded_fields;
    reg [31:0] mem_disp_field_idx;

    // AVLD & PAL latches in clk_mem -> synced to clk_core
    reg        mem_avld_valid;
    reg [23:0] mem_avld_l1718;
    reg [16:0] mem_avld_pic;

    always @(posedge clk_core) begin
        if (reset_core) begin
            avld_en       <= 1'b0;
            avld_valid    <= 1'b0;
            avld_line1718 <= 24'd0;
            avld_pic_bin  <= 17'd0;
            chd_pal_mode  <= 1'b0;
        end else begin
            avld_en       <= mem_host_ready && mem_has_avld;
            avld_valid    <= mem_avld_valid;
            avld_line1718 <= mem_avld_l1718;
            avld_pic_bin  <= mem_avld_pic;
            chd_pal_mode  <= mem_host_ready && mem_pal_mode;
        end
    end

    // Line-prefetch CDC (dot_clk -> clk_mem)
    reg  [2:0] lreq_sync;
    reg        lreq_pend;
    reg  [8:0] lreq_y_lat;
    reg        lreq_bank_lat;
    reg        lreq_fnum_lat;
    wire       lreq_edge = lreq_sync[2] ^ lreq_sync[1];

    // DDR3 FSM states
    localparam [4:0]
        DM_IDLE      = 5'd0,
        DM_LPF_CMD   = 5'd1,
        DM_LPF_RD    = 5'd2,
        DM_MBX_WR    = 5'd3,
        DM_MBX_RCMD  = 5'd4,
        DM_MBX_RD    = 5'd5,
        DM_SHDR_CMD  = 5'd6,
        DM_SHDR_RD   = 5'd7,
        DM_SHDR_CHK  = 5'd8,
        DM_PCM_CMD   = 5'd9,
        DM_PCM_RD    = 5'd10,
        DM_VIN_CMD   = 5'd11,
        DM_VIN_RD    = 5'd12,
        DM_VOUT_WR   = 5'd13,
        DM_AVLD_CMD  = 5'd14,
        DM_AVLD_RD   = 5'd15,
        DM_P2F_CMD   = 5'd16,
        DM_P2F_RD    = 5'd17;

    reg  [4:0] dm_st;
    reg  [7:0] dm_cnt;
    reg  [7:0] lpf_word_off;          // 0, 60, 120
    reg        mbx_pend;
    reg        slot_pend;
    reg        pcm_pend;
    reg        vid_active;
    reg [31:0] cur_field_idx;
    reg [31:0] pal_base_fld;           // snapped PAL field index for exact 50.00 Hz linear stepping
    reg  [6:0] cur_slot;
    reg [16:0] vin_words_rem;
    reg [16:0] vin_word_off;
    reg  [9:0] pcm_words_rem;
    reg  [9:0] pcm_word_off;
    reg        pcm_is_odd;
    reg [63:0] shdr [0:3];
    reg [63:0] mrx  [0:3];

    // Quad-buffered framebuffers (2 banks per parity, swapped ONLY at VBlank!)
    //   Even/top field (fnum=0, dot_field=0): FB_E0 / FB_E1
    //   Odd/bot  field (fnum=1, dot_field=1): FB_O0 / FB_O1
    reg        disp_e_sel, disp_o_sel;
    reg        pend_e_bank, pend_e_swap, pend_e_fresh;
    reg        pend_o_bank, pend_o_swap, pend_o_fresh;
    reg        fb_fresh_e, fb_fresh_o; // cleared on video squelch -> zero stale-scene flash frames!
    reg        dec_fnum_lat;
    reg        dec_fresh_lat;
    reg        draw_bank_lat;
    reg        dec_drain_pend;
    reg  [2:0] mem_vbl_sync;
    wire       mem_vbl_edge = mem_vbl_sync[2] ^ mem_vbl_sync[1];

    wire [28:0] disp_fb_base = lreq_fnum_lat ? (disp_o_sel ? FB_O1_BASE : FB_O0_BASE)
                                             : (disp_e_sel ? FB_E1_BASE : FB_E0_BASE);
    wire [28:0] draw_fb_base = dec_fnum_lat  ? (draw_bank_lat ? FB_O1_BASE : FB_O0_BASE)
                                             : (draw_bank_lat ? FB_E1_BASE : FB_E0_BASE);

    // Horizontal center-crop for wider CHDs (e.g. 760px Star Rider -> skip 5 words = 20px per side)
    wire  [7:0] x_crop_words = (mem_host_w > 11'd720) ? ((mem_host_w - 11'd720) >> 3) : 8'd0;

    // Target CHD field index from LD-V1000 head (use_fw=1)
    wire [31:0] calc_field_idx = (mem_req_track > LEADIN)
                               ? ({14'd0, mem_req_track - LEADIN - 17'd1, mem_req_fnum})
                               : 32'd0;
    wire        in_program     = (mem_req_track > LEADIN) && (calc_field_idx < mem_total_fields);

    // 2-stage registered BCD -> binary for AVLD line17/18 (keeps clk_dec_81 > 84 MHz in both corners!)
    reg [16:0] bcd_hi_q, bcd_lo_q;
    reg        bcd_calc_d1, bcd_calc_d2;
    always @(posedge clk_mem) begin
        bcd_hi_q <= ({14'd0, mem_avld_l1718[18:16]} * 17'd10000) + ({13'd0, mem_avld_l1718[15:12]} * 17'd1000);
        bcd_lo_q <= ({13'd0, mem_avld_l1718[11:8]}  * 17'd100)   + ({13'd0, mem_avld_l1718[7:4]}   * 17'd10) + {13'd0, mem_avld_l1718[3:0]};
    end

    integer gm;
    always @(posedge clk_mem or negedge rst_mem_n) begin
        if (!rst_mem_n) begin
            mem_fetch_sync    <= 3'b000;
            mem_vbl_sync      <= 3'b000;
            mem_req_track     <= 17'd901;
            mem_req_fnum      <= 1'b0;
            mem_use_fw        <= 1'b1;
            mem_req_sub       <= 2'd0;
            mem_game_mod      <= 8'd0;
            mem_playing       <= 1'b0;
            mem_squelch       <= 3'b000;
            mem_fetch_pend    <= 1'b0;
            mem_seek_wait     <= 1'b0;
            mem_seek_decoding <= 1'b0;
            mem_seek_poll     <= 1'b0;
            mem_seek_done_tgl <= 1'b0;
            mem_req_seq       <= 32'd0;
            mem_tgt_field_idx <= 32'd0;
            poll_cnt          <= 17'd0;
            lreq_sync         <= 3'b000;
            lreq_pend         <= 1'b0;
            lreq_y_lat        <= 9'd0;
            lreq_bank_lat     <= 1'b0;
            lreq_fnum_lat     <= 1'b0;
            disp_e_sel        <= 1'b0;
            disp_o_sel        <= 1'b0;
            pend_e_bank       <= 1'b0;
            pend_e_swap       <= 1'b0;
            pend_e_fresh      <= 1'b0;
            pend_o_bank       <= 1'b0;
            pend_o_swap       <= 1'b0;
            pend_o_fresh      <= 1'b0;
            fb_fresh_e        <= 1'b0;
            fb_fresh_o        <= 1'b0;
            dec_fnum_lat      <= 1'b0;
            dec_fresh_lat     <= 1'b0;
            draw_bank_lat     <= 1'b1;
            dec_drain_pend    <= 1'b0;
            disp_buf          <= 1'b0;
            mem_chd_live      <= 1'b0;
            mem_host_ready    <= 1'b0;
            mem_has_avld      <= 1'b0;
            mem_pal_mode      <= 1'b0;
            mem_host_w        <= 11'd720;
            mem_host_h        <= 10'd262;
            mem_total_fields  <= 32'd0;
            mem_missed_fields <= 32'd0;
            mem_aud_rate      <= 16'd44056;
            mem_decoded_fields<= 32'd0;
            mem_disp_field_idx<= 32'd0;
            mem_avld_valid    <= 1'b0;
            mem_avld_l1718    <= 24'd0;
            mem_avld_pic      <= 17'd0;
            bcd_calc_d1       <= 1'b0;
            bcd_calc_d2       <= 1'b0;
            dm_st             <= DM_IDLE;
            dm_cnt            <= 8'd0;
            lpf_word_off      <= 8'd0;
            mbx_pend          <= 1'b1;
            slot_pend         <= 1'b0;
            pcm_pend          <= 1'b0;
            pcm_is_odd        <= 1'b0;
            vid_active        <= 1'b0;
            cur_field_idx     <= 32'd0;
            pal_base_fld      <= 32'd0;
            cur_slot          <= 7'd0;
            vin_wptr          <= 7'd0;
            vin_rptr_w        <= 7'd0;
            vin_bsel          <= 3'd0;
            vin_words_rem     <= 17'd0;
            vin_word_off      <= 17'd0;
            pcm_words_rem     <= 10'd0;
            pcm_word_off      <= 10'd0;
            vout_wptr         <= 7'd0;
            vout_rptr         <= 7'd0;
            vout_has_lo       <= 1'b0;
            dec_start         <= 1'b0;
            dec_abort         <= 1'b0;
            lbuf_we           <= 1'b0;
            aud_we            <= 1'b0;
            aud_whalf         <= 1'b0;
            aud_wptr          <= 11'd0;
            aud_rg_s1         <= 11'd0;
            aud_rg_s2         <= 11'd0;
            aud_rptr_mem      <= 11'd0;
            ddr3_addr         <= 29'd0;
            ddr3_burstcnt     <= 8'd1;
            ddr3_read         <= 1'b0;
            ddr3_write        <= 1'b0;
            ddr3_writedata    <= 64'd0;
            ddr3_byteenable   <= 8'hFF;
        end else begin
            // Default single-cycle pulses
            dec_start   <= 1'b0;
            dec_abort   <= 1'b0;
            lbuf_we     <= 1'b0;
            aud_we      <= 1'b0;
            bcd_calc_d1 <= 1'b0;
            bcd_calc_d2 <= bcd_calc_d1;
            if (bcd_calc_d2)
                mem_avld_pic <= bcd_hi_q + bcd_lo_q;

            // Sync triggers & audio read pointer (for overflow guard)
            mem_fetch_sync <= {mem_fetch_sync[1:0], core_fetch_tgl};
            mem_vbl_sync   <= {mem_vbl_sync[1:0], dot_vbl_tgl};
            mem_playing    <= core_play_lat;
            mem_squelch    <= core_sq_lat;
            mem_game_mod   <= core_gmod_lat;
            mem_use_fw     <= core_use_fw_lat;
            lreq_sync      <= {lreq_sync[1:0], dot_lreq_tgl};

            aud_rg_s1 <= aud_rptr_gray;
            aud_rg_s2 <= aud_rg_s1;
            aud_rptr_mem[10] <= aud_rg_s2[10];
            for (gm = 9; gm >= 0; gm = gm - 1)
                aud_rptr_mem[gm] <= aud_rptr_mem[gm + 1] ^ aud_rg_s2[gm];

            // Atomic VBlank framebuffer swap + post-seek freshness tracking (zero tearing & zero flash frames!)
            if (mem_squelch[2]) begin
                fb_fresh_e   <= 1'b0;
                fb_fresh_o   <= 1'b0;
                pend_e_fresh <= 1'b0;
                pend_o_fresh <= 1'b0;
            end
            if (mem_vbl_edge) begin
                if (pend_e_swap) begin
                    disp_e_sel  <= pend_e_bank;
                    pend_e_swap <= 1'b0;
                    if (!mem_squelch[2] && pend_e_fresh)
                        fb_fresh_e <= 1'b1;
                end
                if (pend_o_swap) begin
                    disp_o_sel  <= pend_o_bank;
                    pend_o_swap <= 1'b0;
                    if (!mem_squelch[2] && pend_o_fresh)
                        fb_fresh_o <= 1'b1;
                end
            end

            if (lreq_edge) begin
                lreq_pend     <= 1'b1;
                lreq_y_lat    <= dot_lreq_y;
                lreq_bank_lat <= dot_lreq_bank;
                lreq_fnum_lat <= dot_lreq_fnum;
            end

            if (poll_tick) begin
                poll_cnt <= 17'd0;
                mbx_pend <= 1'b1;
                if (mem_seek_wait && !vid_active && !mem_fetch_pend)
                    mem_seek_poll <= 1'b1;
            end else begin
                poll_cnt <= poll_cnt + 17'd1;
            end

            if (mem_fetch_edge) begin
                mem_req_track  <= core_track_lat;
                mem_req_fnum   <= core_fnum_lat;
                mem_req_sub    <= core_sub_lat;
                mem_req_seq    <= mem_req_seq + 32'd1;
                mem_fetch_pend <= 1'b1;
                mbx_pend       <= 1'b1;
                if (core_seek_lat) begin
                    mem_seek_wait     <= 1'b1;
                    mem_seek_decoding <= 1'b0;
                    mem_seek_poll     <= 1'b0;
                    if (vid_active) begin
                        dec_abort  <= 1'b1;
                        vid_active <= 1'b0;
                    end
                end
            end

            // Feed bytes from vin_buf into avhu_video_dec
            if (!vin_empty && dec_in_ready) begin
                if (vin_bsel == 3'd7) begin
                    vin_bsel   <= 3'd0;
                    vin_rptr_w <= vin_rptr_w + 7'd1;
                end else begin
                    vin_bsel <= vin_bsel + 3'd1;
                end
            end

            // Collect decoded YUY2 pairs from avhu_video_dec into 64-bit vout_buf
            if (dec_out_valid && dec_out_ready) begin
                if (!vout_has_lo) begin
                    vout_lo_pair <= {dec_cr, dec_y1, dec_cb, dec_y0};
                    vout_cur_y   <= dec_y;
                    vout_cur_xw  <= dec_x_pair[8:1];
                    vout_has_lo  <= 1'b1;
                end else begin
                    vout_buf[vout_wptr[5:0]] <= {dec_cr, dec_y1, dec_cb, dec_y0, vout_lo_pair};
                    vout_off[vout_wptr[5:0]] <= {vout_cur_y, vout_cur_xw};
                    vout_wptr                <= vout_wptr + 7'd1;
                    vout_has_lo               <= 1'b0;
                end
            end

            // When avhu_video_dec finishes, mark drain pending; publish to VBlank swap once vout_buf is empty!
            if (dec_done) begin
                vid_active <= 1'b0;
                if (mem_seek_wait && mem_seek_decoding) begin
                    mem_seek_wait     <= 1'b0;
                    mem_seek_decoding <= 1'b0;
                    mem_seek_poll     <= 1'b0;
                    mem_seek_done_tgl <= ~mem_seek_done_tgl;
                end
                if (!dec_err) begin
                    dec_drain_pend     <= 1'b1;
                    mem_decoded_fields <= mem_decoded_fields + 32'd1;
                    mem_disp_field_idx <= cur_field_idx;
                end
            end
            if (dec_drain_pend && (vout_used == 7'd0)) begin
                dec_drain_pend <= 1'b0;
                mem_chd_live   <= 1'b1;
                if (!dec_fnum_lat) begin
                    pend_e_bank  <= draw_bank_lat;
                    pend_e_swap  <= 1'b1;
                    pend_e_fresh <= dec_fresh_lat && !mem_squelch[2];
                end else begin
                    pend_o_bank  <= draw_bank_lat;
                    pend_o_swap  <= 1'b1;
                    pend_o_fresh <= dec_fresh_lat && !mem_squelch[2];
                end
            end

            // Clear DDR3 command strobes once accepted
            if (ddr3_read && !ddr3_waitrequest)
                ddr3_read <= 1'b0;
            if (ddr3_write && !ddr3_waitrequest)
                ddr3_write <= 1'b0;

            // ---- DDR3 Arbiter FSM ----
            case (dm_st)
                DM_IDLE: begin
                    // Priority 1: real-time 480i line prefetch (3 bursts x 60 words = 180 words)
                    if (lreq_pend && mem_chd_live) begin
                        lreq_pend    <= 1'b0;
                        lpf_word_off <= 8'd0;
                        dm_st        <= DM_LPF_CMD;
                    end
                    // Priority 2: new field fetch -> instant AVLD (use_fw=1) or PIC2FLD (use_fw=0) lookup, then slot check
                    else if (mem_fetch_pend) begin
                        mem_fetch_pend <= 1'b0;
                        if (mem_host_ready) begin
                            if (mem_use_fw) begin
                                if (in_program) begin
                                    cur_field_idx     <= calc_field_idx;
                                    mem_tgt_field_idx <= calc_field_idx;
                                    cur_slot          <= calc_field_idx[6:0];
                                    slot_pend         <= 1'b1;
                                    dm_st             <= mem_has_avld ? DM_AVLD_CMD : DM_SHDR_CMD;
                                end else begin
                                    mem_avld_valid <= 1'b0;
                                end
                            end else if (mem_pal_mode && mem_req_sub != 2'd3) begin
                                // PAL 50 Hz universal mode: linear +1 field/tick while playing (sub=1), or hold pair while still (sub=0)
                                reg [31:0] pal_next;
                                if (mem_req_sub == 2'd1)
                                    pal_next = ((cur_field_idx + 32'd1) < mem_total_fields) ? (cur_field_idx + 32'd1) : cur_field_idx;
                                else
                                    pal_next = {pal_base_fld[31:1], mem_req_fnum};
                                cur_field_idx     <= pal_next;
                                pal_base_fld      <= pal_next;
                                mem_tgt_field_idx <= pal_next;
                                cur_slot          <= pal_next[6:0];
                                slot_pend         <= 1'b1;
                                mbx_pend          <= 1'b1;
                                dm_st             <= DM_SHDR_CMD;
                            end else begin
                                // Universal non-firmware player mode (or PAL seek snap sub=3): look up pic -> exact CHD field via PIC2FLD_BASE
                                slot_pend <= 1'b1;
                                dm_st     <= DM_P2F_CMD;
                            end
                        end else begin
                            mem_avld_valid <= 1'b0;
                        end
                    end
                    // Priority 3: flush decoded pixels to draw_fb (16-word bursts or drain)
                    else if (vout_used >= 7'd16 || (!dec_busy && vout_used != 7'd0)) begin
                        dm_cnt <= 8'd0;
                        dm_st  <= DM_VOUT_WR;
                    end
                    // Priority 4: mailbox sync (FPGA->Linux write + Linux->FPGA read)
                    else if (mbx_pend) begin
                        mbx_pend <= 1'b0;
                        dm_cnt   <= 8'd0;
                        dm_st    <= DM_MBX_WR;
                    end
                    // Priority 4b: 1 ms seek-landing slot re-check while waiting for a cold seek
                    else if (mem_seek_poll && mem_seek_wait && !vid_active) begin
                        mem_seek_poll <= 1'b0;
                        if (mem_host_ready)
                            dm_st <= DM_SHDR_CMD;
                        else begin
                            mem_seek_wait     <= 1'b0;
                            mem_seek_done_tgl <= ~mem_seek_done_tgl;
                        end
                    end
                    // Priority 5: burst PCM audio into aud_fifo
                    else if (pcm_pend && pcm_words_rem != 10'd0) begin
                        dm_st <= DM_PCM_CMD;
                    end
                    // Priority 6: refill avhu_video_dec input FIFO (32-word bursts)
                    else if (vid_active && vin_words_rem != 17'd0 && vin_used <= 7'd24) begin
                        dm_st <= DM_VIN_CMD;
                    end
                end

                // ---- 1. Line Prefetch (3 x 60 words = 180 words = 720 YUY2 pixels, centered for >720px CHDs) ----
                DM_LPF_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        ddr3_addr     <= disp_fb_base + {12'd0, lreq_y_lat, (lpf_word_off + x_crop_words)};
                        ddr3_burstcnt <= 8'd60;
                        ddr3_read     <= 1'b1;
                        dm_cnt        <= 8'd0;
                        dm_st         <= DM_LPF_RD;
                    end
                end
                DM_LPF_RD: begin
                    if (ddr3_readdatavalid) begin
                        lbuf_we    <= 1'b1;
                        lbuf_waddr <= {lreq_bank_lat, lpf_word_off + dm_cnt};
                        lbuf_wdata <= ddr3_readdata;
                        if (dm_cnt == 8'd59) begin
                            if (lpf_word_off == 8'd120)
                                dm_st <= DM_IDLE;
                            else begin
                                lpf_word_off <= lpf_word_off + 8'd60;
                                dm_st        <= DM_LPF_CMD;
                            end
                        end else begin
                            dm_cnt <= dm_cnt + 8'd1;
                        end
                    end
                end

                // ---- 2. Decoded YUY2 pixel writeback (single-word writes, fast at 90 MHz) ----
                DM_VOUT_WR: begin
                    if (!ddr3_waitrequest) begin
                        ddr3_addr       <= draw_fb_base + {12'd0, vout_off[vout_rptr[5:0]]};
                        ddr3_burstcnt   <= 8'd1;
                        ddr3_writedata  <= vout_buf[vout_rptr[5:0]];
                        ddr3_byteenable <= 8'hFF;
                        ddr3_write      <= 1'b1;
                        vout_rptr       <= vout_rptr + 7'd1;
                        if (dm_cnt == 8'd15 || (vout_used == 7'd1))
                            dm_st <= DM_IDLE;
                        else
                            dm_cnt <= dm_cnt + 8'd1;
                    end
                end

                // ---- 3. Mailbox Write (5 words @ 0x3800_0000) & Read (4 words @ 0x3800_0040) ----
                DM_MBX_WR: begin
                    if (!ddr3_waitrequest) begin
                        ddr3_addr       <= MBX_TX_BASE + {21'd0, dm_cnt};
                        ddr3_burstcnt   <= 8'd1;
                        ddr3_byteenable <= 8'hFF;
                        ddr3_write      <= 1'b1;
                        case (dm_cnt[2:0])
                            3'd0: ddr3_writedata <= {MAGIC_CHD1, 26'd0, 1'b1, mem_squelch, mem_playing, mem_chd_live};
                            3'd1: ddr3_writedata <= {mem_req_seq, 14'd0, mem_req_fnum, mem_req_track};
                            3'd2: ddr3_writedata <= {mem_decoded_fields, mem_missed_fields};
                            3'd3: ddr3_writedata <= {8'd0, mem_avld_l1718, mem_disp_field_idx};
                            default: ddr3_writedata <= {23'd0, mem_use_fw, mem_game_mod, mem_tgt_field_idx};
                        endcase
                        if (dm_cnt == 8'd4)
                            dm_st <= DM_MBX_RCMD;
                        else
                            dm_cnt <= dm_cnt + 8'd1;
                    end
                end
                DM_MBX_RCMD: begin
                    if (!ddr3_write && !ddr3_read && !ddr3_waitrequest) begin
                        ddr3_addr     <= MBX_RX_BASE;
                        ddr3_burstcnt <= 8'd4;
                        ddr3_read     <= 1'b1;
                        dm_cnt        <= 8'd0;
                        dm_st         <= DM_MBX_RD;
                    end
                end
                DM_MBX_RD: begin
                    if (ddr3_readdatavalid) begin
                        mrx[dm_cnt[1:0]] <= ddr3_readdata;
                        if (dm_cnt == 8'd3) begin
                            if (mrx[0][63:32] == MAGIC_HOST && mrx[0][0]) begin
                                mem_host_ready   <= 1'b1;
                                mem_has_avld     <= mrx[0][1];
                                mem_pal_mode     <= mrx[0][2];
                                mem_host_w       <= mrx[0][26:16];
                                mem_host_h       <= mrx[0][15:6];
                                mem_total_fields <= mrx[1][31:0];
                                mem_aud_rate     <= (mrx[1][47:32] >= 16'd8000) ? mrx[1][47:32]
                                                                                : (mrx[0][2] ? 16'd44100 : 16'd44056);
                            end else begin
                                mem_host_ready   <= 1'b0;
                                mem_has_avld     <= 1'b0;
                                mem_pal_mode     <= 1'b0;
                                mem_aud_rate     <= 16'd44056;
                            end
                            dm_st <= DM_IDLE;
                        end else begin
                            dm_cnt <= dm_cnt + 8'd1;
                        end
                    end
                end

                // ---- 3b. Instant Full-Disc AVLD Lookup (1 word @ 0x3A50_0000 + field/2) ----
                DM_AVLD_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        ddr3_addr     <= AVLD_TBL_BASE + {13'd0, cur_field_idx[16:1]};
                        ddr3_burstcnt <= 8'd1;
                        ddr3_read     <= 1'b1;
                        dm_st         <= DM_AVLD_RD;
                    end
                end
                DM_AVLD_RD: begin
                    if (ddr3_readdatavalid) begin
                        mem_avld_valid <= 1'b1;
                        mem_avld_l1718 <= cur_field_idx[0] ? ddr3_readdata[55:32] : ddr3_readdata[23:0];
                        bcd_calc_d1    <= 1'b1;
                        dm_st          <= DM_SHDR_CMD;
                    end
                end

                // ---- 3c. Universal Player Picture->Field Lookup (1 word @ 0x3A58_0000 + pic/2) ----
                DM_P2F_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        ddr3_addr     <= PIC2FLD_BASE + {14'd0, mem_req_track[15:1]};
                        ddr3_burstcnt <= 8'd1;
                        ddr3_read     <= 1'b1;
                        dm_st         <= DM_P2F_RD;
                    end
                end
                DM_P2F_RD: begin
                    if (ddr3_readdatavalid) begin
                        reg [17:0] p2f_base, p2f_res;
                        p2f_base = mem_req_track[0] ? ddr3_readdata[49:32] : ddr3_readdata[17:0];
                        p2f_res  = mem_pal_mode ? p2f_base : (p2f_base + {16'd0, mem_req_sub});
                        cur_field_idx     <= {14'd0, p2f_res};
                        pal_base_fld      <= {14'd0, p2f_res};
                        mem_tgt_field_idx <= {14'd0, p2f_res};
                        cur_slot          <= p2f_res[6:0];
                        mbx_pend          <= 1'b1;
                        dm_st             <= DM_SHDR_CMD;
                    end
                end

                // ---- 4. Read Slot Header (4 words @ SLOT_BASE + slot * 65536 = 512 KB stride) ----
                DM_SHDR_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        ddr3_addr     <= SLOT_BASE + {6'd0, cur_slot, 16'd0};
                        ddr3_burstcnt <= 8'd4;
                        ddr3_read     <= 1'b1;
                        dm_cnt        <= 8'd0;
                        dm_st         <= DM_SHDR_RD;
                    end
                end
                DM_SHDR_RD: begin
                    if (ddr3_readdatavalid) begin
                        shdr[dm_cnt[1:0]] <= ddr3_readdata;
                        if (dm_cnt == 8'd3)
                            dm_st <= DM_SHDR_CHK;
                        else
                            dm_cnt <= dm_cnt + 8'd1;
                    end
                end
                DM_SHDR_CHK: begin
                    slot_pend <= 1'b0;
                    if (shdr[0][31:0] == MAGIC_SLOT && shdr[0][63:32] == cur_field_idx) begin
                        // Slot hit! Queue PCM burst ONLY while playing & unsquelched (exact odd/even sample count!)
                        pcm_is_odd    <= shdr[1][32];
                        pcm_words_rem <= shdr[1][42:33] + {9'd0, shdr[1][32]};
                        pcm_word_off  <= 10'd0;
                        pcm_pend      <= mem_playing && !mem_squelch[2] && (shdr[1][43:32] != 12'd0);

                        // Kick off avhu_video_dec into the BACK buffer for this parity (zero tearing!)
                        dec_abort      <= 1'b0;
                        dec_drain_pend <= 1'b0;
                        dec_fnum_lat   <= cur_field_idx[0];
                        dec_fresh_lat  <= !mem_squelch[2];
                        draw_bank_lat  <= cur_field_idx[0] ? ~disp_o_sel : ~disp_e_sel;
                        dec_w          <= shdr[1][31:21];
                        dec_h          <= shdr[1][20:11];
                        dec_vlen       <= shdr[1][63:44];
                        dec_start      <= 1'b1;
                        vin_wptr       <= 7'd0;
                        vin_rptr_w     <= 7'd0;
                        vin_bsel       <= 3'd0;
                        vin_words_rem  <= shdr[1][63:47] + {16'd0, |shdr[1][46:44]};
                        vin_word_off   <= 17'd0;
                        vout_wptr      <= 7'd0;
                        vout_rptr      <= 7'd0;
                        vout_has_lo    <= 1'b0;
                        vid_active     <= 1'b1;
                        if (mem_seek_wait)
                            mem_seek_decoding <= 1'b1;
                    end else begin
                        // Slot miss: count missed field when playing (not while cleanly holding for a cold seek)
                        if (mem_playing && !mem_seek_wait)
                            mem_missed_fields <= mem_missed_fields + 32'd1;
                    end
                    dm_st <= DM_IDLE;
                end

                // ---- 5. PCM Audio Burst Read (32 words at a time from +0x0040) ----
                DM_PCM_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        reg [7:0] blen;
                        blen = (pcm_words_rem > 10'd32) ? 8'd32 : pcm_words_rem[7:0];
                        ddr3_addr     <= SLOT_BASE + {6'd0, cur_slot, 16'd8} + {19'd0, pcm_word_off};
                        ddr3_burstcnt <= blen;
                        ddr3_read     <= 1'b1;
                        dm_cnt        <= blen;
                        dm_st         <= DM_PCM_RD;
                    end
                end
                DM_PCM_RD: begin
                    if (ddr3_readdatavalid) begin
                        // Overflow guard: never wrap past aud_rptr_mem
                        if (aud_fill_mem < 11'd960) begin
                            aud_we    <= 1'b1;
                            aud_waddr <= aud_wptr[9:0];
                            aud_wdata <= ddr3_readdata;
                            aud_whalf <= (pcm_words_rem == 10'd1) && pcm_is_odd;
                            aud_wptr  <= aud_wptr + 11'd1;
                        end

                        pcm_words_rem <= pcm_words_rem - 10'd1;
                        pcm_word_off  <= pcm_word_off + 10'd1;
                        if (dm_cnt == 8'd1) begin
                            if (pcm_words_rem == 10'd1) pcm_pend <= 1'b0;
                            dm_st <= DM_IDLE;
                        end else begin
                            dm_cnt <= dm_cnt - 8'd1;
                        end
                    end
                end

                // ---- 6. Compressed avhu Video Burst Read (32 words at a time from +0x1040) ----
                DM_VIN_CMD: begin
                    if (!ddr3_read && !ddr3_waitrequest) begin
                        reg [7:0] vblen;
                        vblen = (vin_words_rem > 17'd32) ? 8'd32 : vin_words_rem[7:0];
                        ddr3_addr     <= SLOT_BASE + {6'd0, cur_slot, 16'd520} + {12'd0, vin_word_off};
                        ddr3_burstcnt <= vblen;
                        ddr3_read     <= 1'b1;
                        dm_cnt        <= vblen;
                        dm_st         <= DM_VIN_RD;
                    end
                end
                DM_VIN_RD: begin
                    if (ddr3_readdatavalid) begin
                        vin_buf[vin_wptr[5:0]] <= ddr3_readdata;
                        vin_wptr               <= vin_wptr + 7'd1;
                        vin_words_rem          <= vin_words_rem - 17'd1;
                        vin_word_off           <= vin_word_off + 17'd1;
                        if (dm_cnt == 8'd1)
                            dm_st <= DM_IDLE;
                        else
                            dm_cnt <= dm_cnt - 8'd1;
                    end
                end

                default: dm_st <= DM_IDLE;
            endcase
        end
    end

endmodule

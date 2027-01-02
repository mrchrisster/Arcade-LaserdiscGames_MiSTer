//============================================================================
// rtl/video/ovl_line_cdc.sv
// ---------------------------------------------------------------------------
// Dual-clock scanline genlock bridge & active-window coordinate mapper between
// CLK_CORE (80 MHz arcade board overlay renderers) and dot_clk (27 MHz
// mpeg2video output).
//
// 1. On dot_clk (27 MHz):
//    - Maps mpeg2video's aligned raster position (dot_h_pos, dot_v_pos) and
//      effective active window (dot_act_w x dot_act_h, with optional pixel
//      repetition on 15 kHz 480i/240p and 180-deg flip) into canonical
//      512x480 (512x240 in 240p) coordinates (dot_x_512, dot_y_vid) using a
//      zero-DSP Bresenham accumulator that works for any MPEG width
//      (352, 480, 512, 640, 704, 720).
//    - Reads the pre-rendered 512-pixel {opaque, rgb[23:0]} overlay scanline
//      from a 2-line (1024 x 25-bit = 2 M10Ks) dual-clock ping-pong BRAM.
//
// 2. On CLK_CORE (80 MHz):
//    - At each dot_clk hblank start, receives the next active scanline index
//      and sweeps a 576-pixel virtual line (0..511 active + 512..575 hblank
//      prefetch window for SuperDon / GPWorld / Astron) at CLK_CORE/4
//      (20.00 MHz -> 28.80 us/line, finishing comfortably inside both 31.77 us
//      480p lines and 63.55 us 15 kHz lines).
//    - Pulses core_ce_pix on cycle 3 of each 4-cycle pixel window (after 3
//      full settle clocks for 3-stage pipelines like mach3_video: vram_rd_a ->
//      tile_code -> chr_rom_q) and captures into line_bram on the following
//      clock, so every board's registered output is 100% settled.
//============================================================================

module ovl_line_cdc (
    // ---------------- CLK_CORE (80 MHz) side ----------------
    input  wire        clk_core,
    input  wire        rst_core,            // active-high

    output reg  [15:0] core_hraw,           // 0..575 (0..511 active, 512..575 hblank prefetch)
    output wire [15:0] core_sx,             // 0..319 shared Daphne overlay X (core_hraw * 5 / 8)
    output reg  [15:0] core_sy,             // 0..239 shared Daphne overlay Y
    output reg  [15:0] core_sy_nx,          // next line's 0..239 Y (for hblank tile/sprite prefetch)
    output reg  [15:0] core_vrel,           // 0..479 (or 0..239 in 240p) line index
    output reg  [15:0] core_y192,           // Cliff Hanger's row: core_vrel scaled to 0..191 (x 205/256 in 240p, x 205/512 in 480)
    output reg         core_y_in,           // core_vrel is inside the picture
    output reg         core_crt_240p,       // 1 in 240p mode
    output reg         core_ce_pix,         // 1-cycle pixel strobe in CLK_CORE
    output wire        core_vblank,         // synced vblank level in CLK_CORE

    input  wire [23:0] core_ovl_rgb,        // composited board overlay RGB
    input  wire        core_ovl_opaque,     // composited board overlay opaque bit

    // ---------------- dot_clk (27 MHz) side -----------------
    input  wire        dot_clk,
    input  wire        dot_rst_n,           // active-low

    input  wire [11:0] dot_h_pos,           // mpeg2video.h_pos_aligned
    input  wire [11:0] dot_v_pos,           // mpeg2video.v_pos_aligned (woven 0..479 in 480i/480p, 0..239 in 240p)
    input  wire        dot_h_blank,         // mpeg2video.h_blank_aligned
    input  wire        dot_v_blank,         // mpeg2video.v_blank_aligned
    input  wire        dot_pixrep,          // 1 on 15 kHz 480i/240p (2 dot_clks per pixel)
    input  wire        dot_interlaced,      // 1 on 480i
    input  wire        dot_p240,            // 1 on 240p
    input  wire [11:0] dot_act_w,           // active width in non-pixrep pixels (e.g. 512 or 720)
    input  wire [11:0] dot_act_h,           // active height (480 or 240)
    input  wire        dot_flip,            // 180-deg rotation
    input  wire [3:0]  dot_shrink,          // CRT scale: k, picture = (120-k)/120 of a 720-dot 15 kHz raster (even, 0 = off)
    output wire        dot_in_pic,          // inside the shrunk picture (1 when off)

    output wire [15:0] dot_x_512,           // 0..511 mapped X (for led_band & overlay alignment)
    output wire [15:0] dot_y_vid,           // mapped Y (for led_band)
    output reg  [23:0] dot_ovl_rgb,         // aligned with dot_x_512 / mpeg2video r,g,b
    output reg         dot_ovl_opaque
);

    // ========================================================================
    // 1. dot_clk Horizontal Bresenham Mapper (0..dot_act_w-1 -> 0..511)
    // ========================================================================
    wire [11:0] safe_h      = (dot_act_h == 12'd0) ? (dot_p240 ? 12'd240 : 12'd480) : dot_act_h;
`ifdef CHD_VIDEO
    wire        dot_pal     = (safe_h > 12'd480);
`else
    wire        dot_pal     = 1'b0;          // only CHDs can be PAL; constant, so the PAL scaling drops out
`endif
    wire        shr_il_ntsc = dot_interlaced & ~dot_pal;
    // CRT scale: the same box mpeg2video.v / chd_video_top.sv shrinks the film into (3k dots left, k lines per 240 on top).
    // Disabled on PAL 576i (safe_h > 480) where active height is 576, not 480.
    wire        shr     = (dot_shrink != 4'd0) & ~dot_pal;
    wire [11:0] shr_top = dot_p240 ? {8'd0, dot_shrink} : {7'd0, dot_shrink, 1'b0};
    wire [11:0] shr_bot = (dot_p240 ? 12'd240 : 12'd480) - shr_top;                         // first line below the picture
    wire [11:0] shr_hx0 = {6'd0, dot_shrink, 2'b00} + {7'd0, dot_shrink, 1'b0};             // 3k dots, two h_pos each
    wire        in_x    = ~shr | ((dot_h_pos >= shr_hx0) & (dot_h_pos < 12'd1440 - shr_hx0));
    assign dot_in_pic   = in_x & (~shr | ((dot_v_pos >= shr_top) & (dot_v_pos < shr_bot)));

    wire [11:0] safe_w = shr ? (12'd720 - shr_hx0) : (dot_act_w < 12'd256) ? 12'd512 : dot_act_w;

    reg [11:0]  dot_disp_y;                  // the source line being displayed
    reg  [8:0]  x512_cur;
    reg  [12:0] x_acc;

    // On pixrep rasters (15 kHz 480i/240p), h_pos increments 0,1,2,3... where
    // pairs (0,1), (2,3) are one logical pixel; step after the odd dot (dot_h_pos[0]==1).
    wire dot_step_x = ~dot_h_blank && (~dot_pixrep || dot_h_pos[0]);

    wire [12:0] acc_plus_512 = x_acc + 13'd512;
    wire [12:0] w13          = {1'b0, safe_w};
    wire [12:0] w13_x2       = {safe_w, 1'b0};

    always @(posedge dot_clk or negedge dot_rst_n) begin
        if (!dot_rst_n) begin
            x512_cur <= 9'd0;
            x_acc    <= 13'd0;
        end else if (dot_h_blank | ~in_x) begin
            x512_cur <= 9'd0;
            x_acc    <= 13'd0;
        end else if (dot_step_x) begin
            if (acc_plus_512 >= w13_x2) begin
                // Only reached when safe_w < 512 (e.g. 352 -> 512 upscale: step +2)
                x_acc    <= acc_plus_512 - w13_x2;
                x512_cur <= (x512_cur >= 9'd510) ? 9'd511 : (x512_cur + 9'd2);
            end else if (acc_plus_512 >= w13) begin
                // Standard step +1 (every pixel when safe_w == 512; 512/720 of pixels when 720)
                x_acc    <= acc_plus_512 - w13;
                x512_cur <= (x512_cur == 9'd511) ? 9'd511 : (x512_cur + 9'd1);
            end else begin
                // Hold pixel (only when safe_w > 512, e.g. 720)
                x_acc    <= acc_plus_512;
            end
        end
    end

    wire [8:0]  x512_mapped = dot_flip ? (9'd511 - x512_cur) : x512_cur;
    wire [11:0] y_max       = safe_h - 12'd1;
    wire [11:0] y_clamped   = (dot_v_pos > y_max) ? y_max : dot_v_pos;
    wire [11:0] y_mapped    = dot_flip ? (y_max - y_clamped) : y_clamped;

    assign dot_x_512 = {7'd0, x512_mapped};
    assign dot_y_vid = {4'd0, shr ? dot_disp_y : y_mapped};

    // ========================================================================
    // 2. Next-Line Request Handshake (dot_clk -> CLK_CORE)
    // ========================================================================
    reg        dot_hb_q;
    reg        dot_disp_bank;
    reg        dot_req_tgl;
    reg [11:0] dot_req_y;                    // the line to render
    reg [11:0] dot_req_y_nx;                 // the line rendered after it
    reg [11:0] dot_req_y_a;                  // 240p shrunk: a source line without a raster line of its own, rendered first
    reg        dot_req_two;                  //   ... and is there one
    reg        dot_req_p240;
    reg        dot_req_pal;

    wire [11:0] v_step_line = dot_interlaced ? 12'd2 : 12'd1;
    // At the start of a line's hblank the line rendered so far goes on screen for the NEXT raster line, so the one to
    // render now is the line after that. In vblank that is the first line, and in its last line the second one; where
    // vblank ends is learnt from the frame before (one value per field, 480i fields differ by a line).
    wire [11:0] f0 = {11'd0, dot_interlaced & ~dot_v_pos[0]};                     // first line of the coming field
    reg  [11:0] vb_v, vl0, vl1;
    reg         vb_q, hb_v;
    always @(posedge dot_clk) begin
        vb_q <= dot_v_blank;
        hb_v <= dot_h_blank;
        if (dot_v_blank & dot_h_blank & ~hb_v) vb_v <= dot_v_pos;     // at hblank start: the parity bit flips two clocks before the line ends
        if (vb_q & ~dot_v_blank) begin if (dot_interlaced & vb_v[0]) vl1 <= vb_v; else vl0 <= vb_v; end
    end
    wire        vb_last = dot_v_blank & (dot_v_pos == ((dot_interlaced & dot_v_pos[0]) ? vl1 : vl0));
    wire [11:0] v_two   = dot_v_pos + {v_step_line[10:0], 1'b0};
    wire        wrap    = dot_v_blank ? ~vb_last : (v_two >= safe_h);
    wire [11:0] next_raw_v  = wrap ? f0 : dot_v_blank ? f0 + v_step_line : v_two;
    wire [11:0] next2_raw_v = (~wrap & (next_raw_v + v_step_line >= safe_h)) ? f0 : (next_raw_v + v_step_line);

    // Raster line -> source line: round((v - top) * 120/(120-k)), the vertical scaler's nearest line; 0 outside the
    // picture. In NTSC 480i, scale by the field line (m_v[11:1] - dot_shrink) and re-attach parity m_v[0] so both
    // Field 0 (even) and Field 1 (odd) map to the EXACT same 240-line overlay row -> 59.94 Hz, zero interlace flicker!
    reg  [12:0] shr_mul;                     // 4096 * 120/(120-k)
    always @(posedge dot_clk) case (dot_shrink[3:1])
        3'd0: shr_mul <= 13'd4096;  3'd1: shr_mul <= 13'd4165;  3'd2: shr_mul <= 13'd4237;  3'd3: shr_mul <= 13'd4312;
        3'd4: shr_mul <= 13'd4389;  3'd5: shr_mul <= 13'd4468;  3'd6: shr_mul <= 13'd4551;  default: shr_mul <= 13'd4637;
    endcase
    reg  [2:0]  rq_st;
    reg  [11:0] rq_n, rq_n2, m_v;
    reg  [21:0] m_p;
    reg         m_out;
    reg         m_par;
    wire [11:0] m_rel = m_v - shr_top;
    // In interlaced 480i CRT scale, scale in 240-line field space and preserve field parity m_par
    // so even/odd fields always sample matching field lines (eliminates 480i shrunk text flicker).
    wire [8:0]  m_in  = shr_il_ntsc ? m_rel[9:1] : m_rel[8:0];
    wire [22:0] m_rnd = {1'b0, m_p} + 23'd2048;
    wire [11:0] m_src = m_out ? 12'd0
                              : shr_il_ntsc ? {1'b0, m_rnd[21:12], m_par}
                                               : {1'b0, m_rnd[22:12]};
    always @(posedge dot_clk) begin
        m_p   <= m_in * shr_mul;
        m_out <= shr & ((m_v < shr_top) | (m_v >= shr_bot));
        m_par <= m_v[0];
    end
    reg  [11:0] s_m, s_0;                    // source lines of the raster line before, and of the next
    wire        two_0 = shr & (dot_p240     ? ((rq_n > shr_top)          & (s_0 == s_m + 12'd2)) :
                               shr_il_ntsc  ? ((rq_n >= shr_top + 12'd2) & (s_0 == s_m + 12'd4)) : 1'b0);
    wire [11:0] s_1f  = (shr & dot_p240    & (m_src == s_0 + 12'd2)) ? (s_0 + 12'd1) :
                        (shr & shr_il_ntsc & (m_src == s_0 + 12'd4)) ? (s_0 + 12'd2) : m_src;     // first one rendered for the line after

    always @(posedge dot_clk or negedge dot_rst_n) begin
        if (!dot_rst_n) begin
            dot_hb_q      <= 1'b1;
            dot_disp_bank <= 1'b0;
            dot_req_tgl   <= 1'b0;
            dot_req_y     <= 12'd0;
            dot_req_y_nx  <= 12'd1;
            dot_req_y_a   <= 12'd0;
            dot_req_two   <= 1'b0;
            dot_req_p240  <= 1'b0;
            dot_req_pal   <= 1'b0;
            dot_disp_y    <= 12'd0;
            rq_st <= 3'd0; rq_n <= 12'd0; rq_n2 <= 12'd0; m_v <= 12'd0; s_m <= 12'd0; s_0 <= 12'd0;
        end else begin
            dot_hb_q <= dot_h_blank;
            if (rq_st != 3'd0) rq_st <= rq_st + 3'd1;            // 1..4, then 0
            case (rq_st)
                3'd1: m_v <= rq_n;
                3'd2: begin m_v <= rq_n2; s_m <= m_src; end
                3'd3: s_0 <= m_src;
                3'd4: begin
                    rq_st        <= 3'd0;
                    dot_req_y    <= dot_flip ? (y_max - s_0) : s_0;
                    dot_req_y_nx <= dot_flip ? (y_max - s_1f) : s_1f;
                    dot_req_y_a  <= dot_flip ? (y_max - s_m - v_step_line) : (s_m + v_step_line);
                    dot_req_two  <= two_0;
                    dot_req_p240 <= dot_p240;
                    dot_req_pal  <= dot_pal;
                    dot_req_tgl  <= ~dot_req_tgl;
                end
                default: ;
            endcase
            if (dot_h_blank && !dot_hb_q) begin
                // Entering hblank: swap display bank to the buffer CLK_CORE just rendered,
                // and request CLK_CORE to render the upcoming line into the freed bank.
                dot_disp_bank <= ~dot_disp_bank;
                dot_disp_y    <= dot_req_y;
                rq_n          <= next_raw_v;
                rq_n2         <= next2_raw_v;
                m_v           <= next_raw_v - v_step_line;
                rq_st         <= 3'd1;
            end
        end
    end

    // ========================================================================
    // 3. Dual-Clock 2-Line Ping-Pong Overlay BRAM (1024 x 25-bit = 2 M10Ks)
    // ========================================================================
    reg [24:0] line_bram [0:1023];
    reg        core_wr_bank;

    // Write port (CLK_CORE): writes rendered pixel for core_hraw_q (1 cycle after address presented to board)
    reg        core_wr_en;
    reg [8:0]  core_wr_x;
    always @(posedge clk_core) begin
        if (core_wr_en)
            line_bram[{core_wr_bank, core_wr_x}] <= {core_ovl_opaque, core_ovl_rgb};
    end

    // Read port (dot_clk): pre-addressed by next x512 so registered output aligns cleanly
    wire [8:0] next_x512_for_rd = (dot_h_blank | ~in_x) ? (dot_flip ? 9'd511 : 9'd0) : x512_mapped;
    reg [24:0] dot_bram_q;
    always @(posedge dot_clk) begin
        dot_bram_q <= line_bram[{dot_disp_bank, next_x512_for_rd}];
    end

    always @* begin
        if (dot_h_blank || dot_v_blank || !dot_in_pic) begin
            dot_ovl_opaque = 1'b0;
            dot_ovl_rgb    = 24'd0;
        end else begin
            dot_ovl_opaque = dot_bram_q[24];
            dot_ovl_rgb    = dot_bram_q[23:0];
        end
    end

    // ========================================================================
    // 4. CLK_CORE Virtual Scanline Renderer (80 MHz / 4 = 20.00 MHz pixel walk)
    // ========================================================================
    reg [2:0] req_tgl_s;
    reg [1:0] vbl_s;
    always @(posedge clk_core) begin
        if (rst_core) begin
            req_tgl_s <= 3'd0;
            vbl_s     <= 2'b11;
        end else begin
            req_tgl_s <= {req_tgl_s[1:0], dot_req_tgl};
            vbl_s     <= {vbl_s[0], dot_v_blank};
        end
    end
    assign core_vblank = vbl_s[1];

    wire core_line_kick = (req_tgl_s[2] ^ req_tgl_s[1]);

    // 512 -> 320 Daphne overlay coordinate: x * 5 / 8
    wire [18:0] sx_mul = core_hraw * 16'd5;
    assign core_sx = sx_mul[18:3];

    reg        sweep_run;
    reg [1:0]  ce_div;
    // A 240p line may take two sweeps when the picture is shrunk (57.6 of 63.5 us): first the source line that has no
    // raster line of its own, then the line's own over it, transparent pixels left alone, so no stroke of text vanishes.
    reg         second;                                   // the next sweep to start is a second one
    wire        core_load = core_line_kick | (sweep_run & second & (ce_div == 2'd3) & (core_hraw == 16'd575));
    wire [11:0] ld_y  = (dot_req_two & ~second) ? dot_req_y_a : dot_req_y;
    wire [11:0] ld_nx = (dot_req_two & ~second) ? dot_req_y   : dot_req_y_nx;
    reg  [23:0] y205;                                     // follows ld_y long before it is loaded
    reg  [23:0] y427, y427_nx;                            // PAL 576 -> 240 vertical scale (427/1024 = 0.41699 vs 240/576 = 0.41667)
    always @(posedge clk_core) begin
        y205    <= {12'd0, ld_y}  * 24'd205;
        y427    <= {12'd0, ld_y}  * 24'd427;
        y427_nx <= {12'd0, ld_nx} * 24'd427;
    end
    reg         wr_over;                                  // this sweep writes opaque pixels only

    always @(posedge clk_core) begin
        core_ce_pix <= 1'b0;
        core_wr_en  <= 1'b0;
        if (rst_core) begin
            sweep_run     <= 1'b0;
            second        <= 1'b0;
            wr_over       <= 1'b0;
            ce_div        <= 2'd0;
            core_hraw     <= 16'd575;
            core_sy       <= 16'd0;
            core_sy_nx    <= 16'd0;
            core_vrel     <= 16'd0;
            core_y192     <= 16'd0;
            core_y_in     <= 1'b1;
            core_crt_240p <= 1'b0;
            core_wr_bank  <= 1'b1;
            core_wr_x     <= 9'd0;
        end else if (core_load) begin
            // Latch line parameters (stable since dot_req_tgl flipped simultaneously in dot_clk)
            core_wr_bank  <= ~dot_disp_bank;
            second        <= dot_req_two & ~second;
            wr_over       <= dot_req_two & second;
            core_vrel     <= {4'd0, ld_y};
            core_y192     <= dot_req_p240 ? y205[23:8] : {1'b0, y205[23:9]};
            core_y_in     <= ld_y < (dot_req_p240 ? 12'd240 : dot_req_pal ? 12'd576 : 12'd480);
            core_crt_240p <= dot_req_p240;
            core_sy       <= dot_req_p240 ? {4'd0, ld_y}  : dot_req_pal ? {2'd0, y427[23:10]}    : {5'd0, ld_y[11:1]};
            core_sy_nx    <= dot_req_p240 ? {4'd0, ld_nx} : dot_req_pal ? {2'd0, y427_nx[23:10]} : {5'd0, ld_nx[11:1]};
            core_hraw     <= 16'd0;
            ce_div        <= 2'd0;
            sweep_run     <= 1'b1;
        end else if (sweep_run) begin
            if (ce_div == 2'd2) begin
                ce_div      <= 2'd3;
                core_ce_pix <= 1'b1;
            end else if (ce_div == 2'd3) begin
                ce_div <= 2'd0;
                // Capture pixel rendered during the 4-cycle window for current core_hraw
                if (core_hraw < 16'd512) begin
                    core_wr_en <= ~wr_over | core_ovl_opaque;
                    core_wr_x  <= core_hraw[8:0];
                end
                if (core_hraw == 16'd575) begin
                    sweep_run <= 1'b0;
                end else begin
                    core_hraw <= core_hraw + 16'd1;
                end
            end else begin
                ce_div <= ce_div + 2'd1;
            end
        end
    end

endmodule

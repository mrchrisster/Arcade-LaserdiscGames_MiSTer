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

    output wire [15:0] dot_x_512,           // 0..511 mapped X (for led_band & overlay alignment)
    output wire [15:0] dot_y_vid,           // mapped Y (for led_band)
    output reg  [23:0] dot_ovl_rgb,         // aligned with dot_x_512 / mpeg2video r,g,b
    output reg         dot_ovl_opaque
);

    // ========================================================================
    // 1. dot_clk Horizontal Bresenham Mapper (0..dot_act_w-1 -> 0..511)
    // ========================================================================
    wire [11:0] safe_w = (dot_act_w < 12'd256) ? 12'd512 : dot_act_w;
    wire [11:0] safe_h = (dot_act_h == 12'd0)  ? (dot_p240 ? 12'd240 : 12'd480) : dot_act_h;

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
        end else if (dot_h_blank) begin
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
    assign dot_y_vid = {4'd0, y_mapped};

    // ========================================================================
    // 2. Next-Line Request Handshake (dot_clk -> CLK_CORE)
    // ========================================================================
    reg        dot_hb_q;
    reg        dot_disp_bank;
    reg        dot_req_tgl;
    reg [11:0] dot_req_y;
    reg [11:0] dot_req_y_nx;
    reg        dot_req_p240;

    wire [11:0] v_step_line = dot_interlaced ? 12'd2 : 12'd1;
    wire [11:0] next_raw_v  = dot_v_blank ? {11'd0, dot_interlaced & dot_v_pos[0]}
                            : ((dot_v_pos + v_step_line >= safe_h) ? 12'd0 : (dot_v_pos + v_step_line));
    wire [11:0] next2_raw_v = (next_raw_v + v_step_line >= safe_h) ? 12'd0 : (next_raw_v + v_step_line);

    wire [11:0] next_y_eff  = dot_flip ? (y_max - next_raw_v)  : next_raw_v;
    wire [11:0] next2_y_eff = dot_flip ? (y_max - next2_raw_v) : next2_raw_v;

    always @(posedge dot_clk or negedge dot_rst_n) begin
        if (!dot_rst_n) begin
            dot_hb_q      <= 1'b1;
            dot_disp_bank <= 1'b0;
            dot_req_tgl   <= 1'b0;
            dot_req_y     <= 12'd0;
            dot_req_y_nx  <= 12'd1;
            dot_req_p240  <= 1'b0;
        end else begin
            dot_hb_q <= dot_h_blank;
            if (dot_h_blank && !dot_hb_q) begin
                // Entering hblank: swap display bank to the buffer CLK_CORE just rendered,
                // and request CLK_CORE to render the upcoming line into the freed bank.
                dot_disp_bank <= ~dot_disp_bank;
                dot_req_y     <= next_y_eff;
                dot_req_y_nx  <= next2_y_eff;
                dot_req_p240  <= dot_p240;
                dot_req_tgl   <= ~dot_req_tgl;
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
    wire [8:0] next_x512_for_rd = dot_h_blank ? (dot_flip ? 9'd511 : 9'd0) : x512_mapped;
    reg [24:0] dot_bram_q;
    always @(posedge dot_clk) begin
        dot_bram_q <= line_bram[{dot_disp_bank, next_x512_for_rd}];
    end

    always @* begin
        if (dot_h_blank || dot_v_blank) begin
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

    wire [23:0] y205 = {12'd0, dot_req_y} * 24'd205;      // stable long before the kick, so it costs the line nothing
    reg        sweep_run;
    reg [1:0]  ce_div;

    always @(posedge clk_core) begin
        core_ce_pix <= 1'b0;
        core_wr_en  <= 1'b0;
        if (rst_core) begin
            sweep_run     <= 1'b0;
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
        end else if (core_line_kick) begin
            // Latch line parameters (stable since dot_req_tgl flipped simultaneously in dot_clk)
            core_wr_bank  <= ~dot_disp_bank;
            core_vrel     <= {4'd0, dot_req_y};
            core_y192     <= dot_req_p240 ? y205[23:8] : {1'b0, y205[23:9]};
            core_y_in     <= dot_req_y < (dot_req_p240 ? 12'd240 : 12'd480);
            core_crt_240p <= dot_req_p240;
            core_sy       <= dot_req_p240 ? {4'd0, dot_req_y}    : {5'd0, dot_req_y[11:1]};
            core_sy_nx    <= dot_req_p240 ? {4'd0, dot_req_y_nx} : {5'd0, dot_req_y_nx[11:1]};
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
                    core_wr_en <= 1'b1;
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

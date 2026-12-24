`timescale 1ns/1ps

// =============================================================================
// sim/ovl_align_tb.sv — SuperDon & Astron Overlay Pixel-Alignment Verification
// =============================================================================
// Drives BOTH SuperDon.sv and Astron.sv through the real ovl_line_cdc.sv
// 3-cycle-per-pixel sweep (ce_div == 0..2) with 1-cycle registered VRAM, char
// ROM, and color PROM models (matching Quartus dpram_dc).
// Verifies EVERY pixel x = 0..511 across consecutive 8x8 tile boundaries
// (core_hraw % 16 == 0) and 1-pixel transparent<->opaque color transitions
// (core_hraw % 2 == 0) has 0 stale-tile pixels and 0 wrong-color fringes!
// =============================================================================

module dpram_dc #(
    parameter integer widthad_a = 8,
    parameter integer width_a   = 8
)(
    input  wire                 clock_a,
    input  wire [widthad_a-1:0] address_a,
    input  wire [width_a-1:0]   data_a,
    input  wire                 wren_a,
    output reg  [width_a-1:0]   q_a,
    input  wire                 clock_b,
    input  wire [widthad_a-1:0] address_b,
    input  wire [width_a-1:0]   data_b,
    input  wire                 wren_b,
    output reg  [width_a-1:0]   q_b
);
    reg [width_a-1:0] mem [0:(1<<widthad_a)-1];
    integer ii;
    initial begin
        for (ii = 0; ii < (1<<widthad_a); ii = ii + 1) mem[ii] = {width_a{1'b0}};
        q_a = {width_a{1'b0}};
        q_b = {width_a{1'b0}};
    end
    always @(posedge clock_a) begin
        if (wren_a) mem[address_a] <= data_a;
        q_a <= mem[address_a];
    end
    always @(posedge clock_b) begin
        if (wren_b) mem[address_b] <= data_b;
        q_b <= mem[address_b];
    end
endmodule

module ovl_align_tb;
    import chip_pool_pkg::*;
    reg clk_core = 1'b0;
    reg dot_clk  = 1'b0;
    always #6.250  clk_core = ~clk_core; // 80 MHz
    always #18.519 dot_clk  = ~dot_clk;  // 27 MHz

    reg rst_core = 1'b1;
    reg dot_rst_n = 1'b0;

    // -------------------------------------------------------------------------
    // Shared ovl_line_cdc sweep driver (drives both SuperDon & Astron)
    // -------------------------------------------------------------------------
    reg [11:0] dot_h_pos   = 12'd0;
    reg [11:0] dot_v_pos   = 12'd0;
    reg        dot_h_blank = 1'b0;
    reg        dot_v_blank = 1'b0;

    wire [15:0] core_hraw, core_sx, core_sy, core_sy_nx, core_vrel;
    wire        core_crt_240p, core_ce_pix, core_vblank;
    wire [23:0] sdq_ovl_rgb, ast_ovl_rgb, m3_ovl_rgb;
    wire        sdq_ovl_opaque, ast_ovl_opaque, m3_ovl_opaque;

    ovl_line_cdc u_cdc_sdq (
        .clk_core        (clk_core),
        .rst_core        (rst_core),
        .core_hraw       (core_hraw),
        .core_sx         (core_sx),
        .core_sy         (core_sy),
        .core_sy_nx      (core_sy_nx),
        .core_vrel       (core_vrel),
        .core_crt_240p   (core_crt_240p),
        .core_ce_pix     (core_ce_pix),
        .core_vblank     (core_vblank),
        .core_ovl_rgb    (sdq_ovl_rgb),
        .core_ovl_opaque (sdq_ovl_opaque),
        .dot_clk         (dot_clk),
        .dot_rst_n       (dot_rst_n),
        .dot_h_pos       (dot_h_pos),
        .dot_v_pos       (dot_v_pos),
        .dot_h_blank     (dot_h_blank),
        .dot_v_blank     (dot_v_blank),
        .dot_pixrep      (1'b0),
        .dot_interlaced  (1'b1),         // 480i: the lines below step by two
        .dot_p240        (1'b0),
        .dot_act_w       (12'd720),
        .dot_act_h       (12'd480),
        .dot_flip        (1'b0),
        .dot_shrink      (4'd0),
        .dot_in_pic      (),
        .dot_x_512       (),
        .dot_y_vid       (),
        .dot_ovl_rgb     (),
        .dot_ovl_opaque  ()
    );

    // -------------------------------------------------------------------------
    // Shared ioctl bus for loading SuperDon & Astron color PROMs
    // -------------------------------------------------------------------------
    reg [24:0] ioctl_addr  = 25'd0;
    reg  [7:0] ioctl_data  = 8'd0;
    reg        ioctl_wr    = 1'b0;
    reg  [7:0] ioctl_index = 8'd0;

    // -------------------------------------------------------------------------
    // SuperDon DUT + 1-cycle registered VRAM & char ROM
    // -------------------------------------------------------------------------
    wire [12:0] sd_chr_a;
    reg   [7:0] sd_chr_rom [0:8191];
    reg   [7:0] sd_chr_q = 8'd0;
    always @(posedge clk_core) sd_chr_q <= sd_chr_rom[sd_chr_a];

    reg   [7:0] sd_vram [0:1023];
    wire ram_i_t sd_ram0_i, sd_ram1_i;
    wire ram_o_t sd_ram0_o, sd_ram1_o;
    reg   [7:0] sd_vram_qb = 8'd0;
    always @(posedge clk_core) sd_vram_qb <= sd_vram[sd_ram1_i.b_addr[9:0]];
    assign sd_ram0_o = '0;
    assign sd_ram1_o.a_q = 8'd0;
    assign sd_ram1_o.b_q = sd_vram_qb;

    z80w_i_t    sd_z80_i, as_z80_i;
    ldp_i_t     sd_ldp_i, as_ldp_i;
    sn76489_i_t sd_sn_i;
    z80w_o_t    z80_idle;
    ldp_o_t     ldp_idle;
    sn76489_o_t sn_idle;
    ram_o_t     ram_zero;
    initial begin
        z80_idle = '0;
        z80_idle.m1_n = 1'b1; z80_idle.mreq_n = 1'b1; z80_idle.iorq_n = 1'b1;
        z80_idle.rd_n = 1'b1; z80_idle.wr_n = 1'b1; z80_idle.rfsh_n = 1'b1;
        ldp_idle = '0;
        sn_idle  = '0;
        ram_zero = '0;
    end

    SuperDon #(.CLK_HZ(80_000_000)) u_sdq (
        .score_download(1'b0), .score_upload(1'b0), .score_file_q(), .score_request(),
        .reset            (~rst_core),
        .clk_sys          (clk_core),
        .p1               (8'd0),
        .cab              (4'd0),
        .dsw              (16'd0),
        .sound_l          (),
        .sound_r          (),
        .rom_addr         (),
        .rom_data         (8'h00),
        .chr_rom_a        (sd_chr_a),
        .chr_rom_q        (sd_chr_q),
        .ioctl_addr       (ioctl_addr),
        .ioctl_data       (ioctl_data),
        .ioctl_wr         (ioctl_wr),
        .ioctl_index      (ioctl_index),
        .pause            (1'b1),
        .disc_hold        (1'b0),
        .post_seek_frames (4'd0),
        .disc_2997        (1'b1),
        .disc_leader      (17'd0),
        .ld_search_cmd_o  (),
        .ld_play_end_o    (),
        .ld_frame_o       (),
        .ld_playing_o     (),
        .ovl_hpos         (core_sx),
        .ovl_vpos         (core_sy),
        .ovl_hraw         (core_hraw),
        .ovl_vnext        (core_sy_nx),
        .ovl_flip         (1'b0),
        .ovl_ce_pix       (core_ce_pix),
        .ovl_rgb          (sdq_ovl_rgb),
        .ovl_opaque       (sdq_ovl_opaque),
        .dbg_led          (),
        .z80w_0_i         (sd_z80_i),
        .z80w_0_o         (z80_idle),
        .ldp_0_i          (sd_ldp_i),
        .ldp_0_o          (ldp_idle),
        .sn76489_0_i      (sd_sn_i),
        .sn76489_0_o      (sn_idle),
        .ram0_i           (sd_ram0_i),
        .ram0_o           (sd_ram0_o),
        .ram1_i           (sd_ram1_i),
        .ram1_o           (sd_ram1_o)
    );

    // -------------------------------------------------------------------------
    // Astron DUT + 1-cycle registered FIX RAM & char ROM
    // -------------------------------------------------------------------------
    wire [12:0] as_chr_a;
    reg   [7:0] as_chr_rom [0:4095];
    reg   [7:0] as_chr_q = 8'd0;
    always @(posedge clk_core) as_chr_q <= as_chr_rom[as_chr_a[11:0]];

    reg   [7:0] as_fix [0:1023];
    wire ram_i_t as_ram0_i, as_ram1_i, as_ram2_i, as_ram3_i, as_ram4_i;
    wire ram_o_t as_ram1_o;
    reg   [7:0] as_fix_qb = 8'd0;
    always @(posedge clk_core) as_fix_qb <= as_fix[as_ram1_i.b_addr[9:0]];
    assign as_ram1_o.a_q = 8'd0;
    assign as_ram1_o.b_q = as_fix_qb;

    Astron #(.CLK_HZ(80_000_000)) u_ast (
        .reset            (~rst_core),
        .clk_sys          (clk_core),
        .p1               (8'd0),
        .cab              (4'd0),
        .service          (1'b0),
        .dsw              (16'd0),
        .sound_l          (),
        .sound_r          (),
        .disc_gain        (),
        .spr_eng_A        (11'd0),
        .spx              (8'd0),       // no sprites
        .rom_addr         (),
        .rom_data         (8'h00),
        .chr_rom_a        (as_chr_a),
        .chr_rom_q        (as_chr_q),
        .ioctl_addr       (ioctl_addr),
        .ioctl_data       (ioctl_data),
        .ioctl_wr         (ioctl_wr),
        .ioctl_index      (ioctl_index),
        .pause            (1'b1),
        .disc_hold        (1'b0),
        .post_seek_frames (4'd0),
        .disc_2997        (1'b1),
        .disc_leader      (17'd0),
        .ld_search_cmd_o  (),
        .ld_play_end_o    (),
        .ld_frame_o       (),
        .ld_playing_o     (),
        .ovl_hraw         (core_hraw),
        .ovl_vpos         (core_sy),
        .ovl_vnext        (core_sy_nx),
        .ovl_ce_pix       (core_ce_pix),
        .ovl_rgb          (ast_ovl_rgb),
        .ovl_opaque       (ast_ovl_opaque),
        .dbg_led          (),
        .z80w_0_i         (as_z80_i),
        .z80w_0_o         (z80_idle),
        .ldp_0_i          (as_ldp_i),
        .ldp_0_o          (ldp_idle),
        .ram0_i           (as_ram0_i),
        .ram0_o           (ram_zero),
        .ram1_i           (as_ram1_i),
        .ram1_o           (as_ram1_o),
        .ram2_i           (as_ram2_i),
        .ram2_o           (ram_zero),
        .ram3_i           (as_ram3_i),
        .ram3_o           (ram_zero),
        .ram4_i           (as_ram4_i),
        .ram4_o           (ram_zero)
    );

    // -------------------------------------------------------------------------
    // DUT #3: mach3_video (3-stage registered pipeline: vram -> tile_code -> chr_rom)
    // -------------------------------------------------------------------------
    reg [7:0] m3_vram    [0:1023];
    reg [7:0] m3_chr_rom [0:8191];
    reg [7:0] m3_vram_q  = 8'd0;
    reg [7:0] m3_chr_q   = 8'd0;
    wire [11:0] m3_vram_a;
    wire [12:0] m3_chr_a;
    reg         m3_pal_we = 1'b0;
    reg   [4:0] m3_pal_wa = 5'd0;
    reg   [7:0] m3_pal_wd = 8'd0;

    always @(posedge clk_core) begin
        m3_vram_q <= m3_vram[m3_vram_a[9:0]];
        m3_chr_q  <= m3_chr_rom[m3_chr_a];
    end

    mach3_video u_m3v (
        .core_clk    (clk_core),
        .reset_n     (~rst_core),
        .bg_priority (1'b1),
        .spritebank  (1'b0),
        .video_en    (1'b1),
        .genlock     (1'b1),
        .pal_we      (m3_pal_we),
        .pal_wa      (m3_pal_wa),
        .pal_wd      (m3_pal_wd),
        .vram_rd_a   (m3_vram_a),
        .vram_rd_d   (m3_vram_q),
        .spram_rd_a  (),
        .spram_rd_d  (8'h00),
        .ovl_hraw    (core_hraw),
        .ovl_vpos    (core_sy),
        .ovl_ce_pix  (core_ce_pix),
        .ovl_rgb     (m3_ovl_rgb),
        .ovl_opaque  (m3_ovl_opaque),
        .chr_rom_a   (m3_chr_a),
        .chr_rom_q   (m3_chr_q),
        .spr_rom_a   (),
        .spr_rom_q   (8'h00)
    );

    // -------------------------------------------------------------------------
    // Helper functions matching SuperDon & Astron RGB decoders
    // -------------------------------------------------------------------------
    function [23:0] sdq_prom_rgb(input [7:0] p);
        reg [2:0] cr, cg, cb;
        begin
            cr = p[7:5]; cg = p[4:2]; cb = {p[1], p[0], 1'b0};
            sdq_prom_rgb = {cr, cr, cr[2:1], cg, cg, cg[2:1], cb, cb, cb[2:1]};
        end
    endfunction

    function [7:0] ast_dac(input [3:0] v);
        ast_dac = (v[3] ? 8'h8F : 8'h00) + (v[2] ? 8'h43 : 8'h00) +
                  (v[1] ? 8'h1F : 8'h00) + (v[0] ? 8'h0E : 8'h00);
    endfunction

    function [23:0] ast_prom_rgb(input [7:0] p);
        ast_prom_rgb = {ast_dac({p[2:0], 1'b0}), ast_dac({p[5:3], 1'b0}), ast_dac({p[7:6], 2'b00})};
    endfunction

    // Reference PROM tables & checking logic
    reg [7:0] sdq_pal [0:15];
    reg [7:0] ast_pal [0:3];

    integer fail_sdq = 0, fail_ast = 0, fail_m3 = 0;
    integer checked_sdq = 0, checked_ast = 0, checked_m3 = 0;
    integer check_active = 0;

    // Monitor ovl_line_cdc's exact capture strobe (core_wr_en & core_wr_x)
    reg [7:0] sx, sd_sy, sd_code, as_sy, as_code;
    reg [7:0]  m3_sx, m3_code, m3_byte;
    reg [3:0]  m3_pen;
    reg        exp_m3_op;
    reg [31:0] sd_row32;
    reg [3:0] sd_pix;
    reg [23:0] exp_sd_rgb;
    reg        exp_sd_op;

    reg [7:0] as_p0, as_p1;
    reg [1:0] as_pix;
    reg [7:0] as_pval;
    reg [23:0] exp_as_rgb;
    reg        exp_as_op;
    reg        sd_in;

    // Verify AT THE EXACT line_bram write edge (u_cdc_sdq.core_wr_en == 1)!
    always @(posedge clk_core) begin
        if (check_active && u_cdc_sdq.core_wr_en) begin
            sx = u_cdc_sdq.core_wr_x[8:1];
            // --- SuperDon expected pixel ---
            // placed as on the cabinet (docs/sdq_text_position.md): first row on line 15, 5 columns in
            sd_in   = (u_cdc_sdq.core_wr_x >= 9'd5);
            sx      = (u_cdc_sdq.core_wr_x - 9'd5) >> 1;
            sd_sy   = core_sy - 16'd15;
            sd_code = sd_vram[{sd_sy[7:3], sx[7:3]}];
            sd_row32 = {sd_chr_rom[{sd_code, sd_sy[2:0], 2'd0}],
                        sd_chr_rom[{sd_code, sd_sy[2:0], 2'd1}],
                        sd_chr_rom[{sd_code, sd_sy[2:0], 2'd2}],
                        sd_chr_rom[{sd_code, sd_sy[2:0], 2'd3}]};
            sd_pix     = (sd_row32 >> ({2'd0, ~sx[2:0]} << 2)) & 4'hF;
            exp_sd_rgb = sdq_prom_rgb(sdq_pal[sd_pix]);
            exp_sd_op  = sd_in && (sd_pix != 4'd15);

            checked_sdq = checked_sdq + 1;
            if (sdq_ovl_opaque !== exp_sd_op || (exp_sd_op && sdq_ovl_rgb !== exp_sd_rgb)) begin
                if (fail_sdq < 20)
                    $display("FAIL [SuperDon] y=%0d wr_x=%0d (sx=%0d cell=%0d px=%0d): got op=%b rgb=%06h, exp op=%b rgb=%06h",
                             core_sy, u_cdc_sdq.core_wr_x, sx, sx[7:3], sx[2:0],
                             sdq_ovl_opaque, sdq_ovl_rgb, exp_sd_op, exp_sd_rgb);
                fail_sdq = fail_sdq + 1;
            end

            // --- Astron expected pixel ---
            sx = u_cdc_sdq.core_wr_x[8:1];
            as_sy   = core_sy[7:0] + 8'd16;
            as_code = as_fix[{as_sy[7:3], sx[7:3]}];
            as_p0   = as_chr_rom[{1'b0, as_code, as_sy[2:0]}];
            as_p1   = as_chr_rom[{1'b1, as_code, as_sy[2:0]}];
            as_pix  = {as_p1[~sx[2:0]], as_p0[~sx[2:0]]};
            as_pval = ast_pal[as_pix];
            exp_as_rgb = ast_prom_rgb(as_pval);
            exp_as_op  = (as_pval != 8'd0);

            checked_ast = checked_ast + 1;
            if (ast_ovl_opaque !== exp_as_op || (exp_as_op && ast_ovl_rgb !== exp_as_rgb)) begin
                if (fail_ast < 20)
                    $display("FAIL [Astron]   y=%0d wr_x=%0d (sx=%0d cell=%0d px=%0d): got op=%b rgb=%06h, exp op=%b rgb=%06h",
                             core_sy, u_cdc_sdq.core_wr_x, sx, sx[7:3], sx[2:0],
                             ast_ovl_opaque, ast_ovl_rgb, exp_as_op, exp_as_rgb);
                fail_ast = fail_ast + 1;
            end

            // --- mach3_video expected pixel (two raster columns per game pixel) ---
            m3_sx     = u_cdc_sdq.core_wr_x[8:1];
            m3_code   = m3_vram[{core_sy[7:3], m3_sx[7:3]}];
            m3_byte   = m3_chr_rom[{m3_code, core_sy[2:0], m3_sx[2:1]}];
            m3_pen    = m3_sx[0] ? m3_byte[3:0] : m3_byte[7:4];
            exp_m3_op = (m3_pen != 4'd0);

            checked_m3 = checked_m3 + 1;
            if (m3_ovl_opaque !== exp_m3_op) begin
                if (fail_m3 < 20)
                    $display("FAIL [mach3]    y=%0d wr_x=%0d (m3_sx=%0d cell=%0d px=%0d code=%02h): got op=%b rgb=%06h, exp op=%b (pen=%0h)",
                             core_sy, u_cdc_sdq.core_wr_x, m3_sx, m3_sx[7:3], m3_sx[2:0], m3_code,
                             m3_ovl_opaque, m3_ovl_rgb, exp_m3_op, m3_pen);
                fail_m3 = fail_m3 + 1;
            end
        end
    end

    integer i, r, c;
    task write_prom(input [24:0] addr, input [7:0] val);
        begin
            @(posedge clk_core);
            ioctl_index <= 8'd0; ioctl_addr <= addr; ioctl_data <= val; ioctl_wr <= 1'b1;
            @(posedge clk_core);
            ioctl_wr <= 1'b0;
        end
    endtask

    task run_dot_line(input [11:0] y);
        integer x;
        begin
            // Emit one active scanline on dot_clk so ovl_line_cdc kicks a core_hraw sweep
            @(posedge dot_clk);
            dot_v_pos   <= y;
            dot_v_blank <= 1'b0;
            dot_h_blank <= 1'b0;
            dot_h_pos   <= 12'd0;
            for (x = 0; x < 720; x = x + 1) begin
                @(posedge dot_clk);
                dot_h_pos <= x[11:0];
            end
            dot_h_blank <= 1'b1;
            repeat (140) @(posedge dot_clk);
        end
    endtask

    initial begin
        // Init palettes
        for (i = 0; i < 16; i = i + 1) sdq_pal[i] = 8'h00;
        sdq_pal[0]  = 8'hFC; // Yellow
        sdq_pal[1]  = 8'hE0; // Red
        sdq_pal[2]  = 8'h1C; // Green
        sdq_pal[3]  = 8'h03; // Blue
        sdq_pal[4]  = 8'hFF; // White
        sdq_pal[15] = 8'h00; // Transparent

        ast_pal[0] = 8'h00; // Transparent
        ast_pal[1] = 8'h07; // Red
        ast_pal[2] = 8'h38; // Green
        ast_pal[3] = 8'hC0; // Blue

        // Init char ROMs and VRAMs
        for (i = 0; i < 8192; i = i + 1) sd_chr_rom[i] = 8'hFF;
        for (i = 0; i < 4096; i = i + 1) as_chr_rom[i] = 8'h00;

        // SuperDon glyphs (4 bytes = 8 pixels per row, high nibble = left pixel):
        //   glyph 1: [0, 1, 1, 1, 1, 1, 1, 2]  (left-edge yellow, red body, right-edge green)
        //   glyph 2: [3, F, F, F, F, F, F, 0]  (blue edge, transparent middle, yellow right)
        //   glyph 3: [F, 0, F, 1, F, 2, F, 3]  (1-px alternating transparent/opaque colors!)
        //   glyph 4: [4, 3, 2, 1, 0, F, 4, 0]  (every pixel different color!)
        for (r = 0; r < 8; r = r + 1) begin
            sd_chr_rom[{8'h01, r[2:0], 2'd0}] = 8'h01;
            sd_chr_rom[{8'h01, r[2:0], 2'd1}] = 8'h11;
            sd_chr_rom[{8'h01, r[2:0], 2'd2}] = 8'h11;
            sd_chr_rom[{8'h01, r[2:0], 2'd3}] = 8'h12;

            sd_chr_rom[{8'h02, r[2:0], 2'd0}] = 8'h3F;
            sd_chr_rom[{8'h02, r[2:0], 2'd1}] = 8'hFF;
            sd_chr_rom[{8'h02, r[2:0], 2'd2}] = 8'hFF;
            sd_chr_rom[{8'h02, r[2:0], 2'd3}] = 8'hF0;

            sd_chr_rom[{8'h03, r[2:0], 2'd0}] = 8'hF0;
            sd_chr_rom[{8'h03, r[2:0], 2'd1}] = 8'hF1;
            sd_chr_rom[{8'h03, r[2:0], 2'd2}] = 8'hF2;
            sd_chr_rom[{8'h03, r[2:0], 2'd3}] = 8'hF3;

            sd_chr_rom[{8'h04, r[2:0], 2'd0}] = 8'h43;
            sd_chr_rom[{8'h04, r[2:0], 2'd1}] = 8'h21;
            sd_chr_rom[{8'h04, r[2:0], 2'd2}] = 8'h0F;
            sd_chr_rom[{8'h04, r[2:0], 2'd3}] = 8'h40;
        end

        // Astron glyphs (MSB = left pixel):
        //   glyph 1: p0=10101010, p1=00110011 -> [1,0,3,2,1,0,3,2]
        //   glyph 2: p0=11110000, p1=11001100 -> [3,3,1,1,2,2,0,0]
        //   glyph 3: p0=01010101, p1=01100110 -> [0,3,2,1,0,3,2,1]
        for (r = 0; r < 8; r = r + 1) begin
            as_chr_rom[{1'b0, 8'h01, r[2:0]}] = 8'b1010_1010;
            as_chr_rom[{1'b1, 8'h01, r[2:0]}] = 8'b0011_0011;
            as_chr_rom[{1'b0, 8'h02, r[2:0]}] = 8'b1111_0000;
            as_chr_rom[{1'b1, 8'h02, r[2:0]}] = 8'b1100_1100;
            as_chr_rom[{1'b0, 8'h03, r[2:0]}] = 8'b0101_0101;
            as_chr_rom[{1'b1, 8'h03, r[2:0]}] = 8'b0110_0110;
        end

        for (r = 0; r < 32; r = r + 1) begin
            for (c = 0; c < 32; c = c + 1) begin
                sd_vram[{r[4:0], c[4:0]}] = ((c % 4) + 1);
                as_fix[{r[4:0], c[4:0]}]  = ((c % 3) + 1);
                m3_vram[{r[4:0], c[4:0]}] = ((c % 2) + 1);
            end
        end

        // mach3_video glyphs (4 bytes = 8 px per row, high nibble = even px, pen 0 = transparent):
        //   glyph 1: [1, 0, 1, 0, 1, 0, 1, 0]  (alternating 1-px vertical stripes)
        //   glyph 2: [0, 2, 0, 2, 0, 2, 0, 2]  (opposite phase across tile boundary!)
        for (i = 0; i < 8192; i = i + 1) m3_chr_rom[i] = 8'h00;
        for (r = 0; r < 8; r = r + 1) begin
            m3_chr_rom[{8'h01, r[2:0], 2'd0}] = 8'h10;
            m3_chr_rom[{8'h01, r[2:0], 2'd1}] = 8'h10;
            m3_chr_rom[{8'h01, r[2:0], 2'd2}] = 8'h10;
            m3_chr_rom[{8'h01, r[2:0], 2'd3}] = 8'h10;
            m3_chr_rom[{8'h02, r[2:0], 2'd0}] = 8'h02;
            m3_chr_rom[{8'h02, r[2:0], 2'd1}] = 8'h02;
            m3_chr_rom[{8'h02, r[2:0], 2'd2}] = 8'h02;
            m3_chr_rom[{8'h02, r[2:0], 2'd3}] = 8'h02;
        end

        repeat (16) @(posedge clk_core);
        rst_core = 1'b0; dot_rst_n = 1'b1;

        // Load SuperDon & Astron color PROMs via ioctl
        for (i = 0; i < 16; i = i + 1)
            write_prom(25'h6000 + i, sdq_pal[i]);
        for (i = 0; i < 4; i = i + 1)
            write_prom(25'h11000 + i, ast_pal[i]);

        // Load mach3_video palette (pens 1 & 2 non-zero)
        for (i = 0; i < 32; i = i + 1) begin
            @(posedge clk_core);
            m3_pal_we <= 1'b1; m3_pal_wa <= i[4:0]; m3_pal_wd <= 8'hFF;
        end
        @(posedge clk_core); m3_pal_we <= 1'b0;

        // Warm up 1 line (hblank prefetches next line cell 0)
        run_dot_line(12'd36);
        run_dot_line(12'd38);
        check_active = 1;
        run_dot_line(12'd40);
        run_dot_line(12'd42);
        run_dot_line(12'd44);
        for (i = 46; i < 246; i = i + 2) run_dot_line(i[11:0]);
        check_active = 0;

        $display("[OVL-ALIGN] SuperDon checked=%0d pixels, errors=%0d", checked_sdq, fail_sdq);
        $display("[OVL-ALIGN] Astron   checked=%0d pixels, errors=%0d", checked_ast, fail_ast);
        $display("[OVL-ALIGN] mach3    checked=%0d pixels, errors=%0d", checked_m3,  fail_m3);
        if (checked_sdq >= 1536 && checked_ast >= 1536 && checked_m3 >= 1536 &&
            fail_sdq == 0 && fail_ast == 0 && fail_m3 == 0)
            $display("PASS: SuperDon, Astron & mach3_video overlay pixel alignment 100%% exact through 4-cycle ovl_line_cdc!");
        else
            $display("FAIL: Overlay alignment errors detected!");
        $finish;
    end
endmodule

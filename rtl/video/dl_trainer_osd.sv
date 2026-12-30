//============================================================================
// dl_trainer_osd.sv — Dragon's Lair / DLE v2.1 / Space Ace Training Mode OSD
//----------------------------------------------------------------------------
// Renders Super Don Quix-ote style edge prompts in 1983 Dragon's Lair
// Marquee Bold pixel art (Style B: chunky crimson & gold arrows + SWORD
// banner, or cyan/blue ENERGIZE banner for Space Ace).
//
// Zero BRAMs, zero multipliers, pure combinational in the 27 MHz dot_clk
// domain right alongside led_band.v (zero latency offset vs video).
//
// Coordinates:
//   hc       : 0..511 active picture X (dot_x_512, flip & shrink adjusted)
//   vc       : 0..479 (480i/480p) or 0..239 (240p) active picture Y
//   crt_240p : 1 in 240p (1x vertical scale), 0 in 480i/480p (2x vertical)
//
// Mask bit order for act_mask / pre_mask:
//   [0] = UP, [1] = DOWN, [2] = LEFT, [3] = RIGHT, [4] = SWORD / ENERGIZE
//
// enable_mode:
//   2'd0 = Off
//   2'd1 = On (SDQ-style: ~0.46s dim early warning + bright active prompt in central SDQ area)
//   2'd2 = Active Only (bright active prompts only, no early warning)
//============================================================================

module dl_trainer_osd (
    input  wire [15:0] hc,
    input  wire [15:0] vc,
    input  wire        crt_240p,
    input  wire  [1:0] enable_mode,
    input  wire        is_spaceace,
    input  wire        flash_on,
    input  wire  [4:0] act_mask,
    input  wire  [4:0] pre_mask,
    output reg         opaque,
    output reg  [23:0] rgb
);

    // ------------------------------------------------------------------------
    // Effective visibility per prompt (active overrides preview)
    // ------------------------------------------------------------------------
    wire en_act = (enable_mode != 2'd0);
    wire en_pre = (enable_mode == 2'd1);

    wire [4:0] eff_act = en_act ? act_mask : 5'd0;
    wire [4:0] eff_pre = en_pre ? (pre_mask & ~act_mask) : 5'd0;
    wire [4:0] show    = eff_act | eff_pre;

    // Canonical 240-line vertical coordinate so 480i/480p (2x V) and 240p (1x V)
    // share identical box math with zero multipliers.
    wire [9:0] x  = hc[9:0];
    wire [8:0] yv = crt_240p ? vc[8:0] : vc[9:1];   // 0..239

    // ------------------------------------------------------------------------
    // Super Don Quix-ote central area placement in (512 x 240) virtual space:
    //   Single action per screen -> dead center at (256, 120) so eyes stay on the action,
    //   well clear of CRT overscan & top LED scoreboard.
    // ------------------------------------------------------------------------
    localparam [9:0] ARR_X0 = 10'd232;
    localparam [8:0] ARR_Y0 = 9'd108;

    wire [9:0] bd_x0 = is_spaceace ? 10'd195 : 10'd213;
    wire [9:0] bd_w2 = is_spaceace ? 10'd122 : 10'd86;   // width in 512-space (2x sprite px)
    wire [5:0] bd_w  = is_spaceace ? 6'd61   : 6'd43;    // sprite width in 1x px
    localparam [8:0] BD_Y0 = 9'd112;

    // Shared directional bounding-box hit test + single-action priority
    wire in_arr = (x >= ARR_X0) && (x < ARR_X0 + 10'd48) && (yv >= ARR_Y0) && (yv < ARR_Y0 + 9'd24);
    wire hit_up = show[0] && in_arr;
    wire hit_dn = show[1] && in_arr;
    wire hit_lt = show[2] && in_arr;
    wire hit_rt = show[3] && in_arr;
    wire hit_bd = show[4] && (x >= bd_x0) && (x < bd_x0 + bd_w2) && (yv >= BD_Y0) && (yv < BD_Y0 + 9'd15);

    // ------------------------------------------------------------------------
    // 1. Style B ("1983 Marquee Bold") Arrow Sprite — 24x24, horizontally symmetric
    //    Returns 3-bit color index: 0=trans, 1=outline, 2=gold, 3=hi, 4=crimson
    // ------------------------------------------------------------------------
    function automatic [2:0] arrow_b_up(input [4:0] r, input [4:0] c);
        reg [3:0] cs;
        begin
            // Fold right half onto left half (0..11) for exact symmetry & 50% LUT savings
            cs = (c < 5'd12) ? c[3:0] : (5'd23 - c);
            arrow_b_up = 3'd0;
            case (r)
                5'd0:  if (cs >= 4'd10) arrow_b_up = 3'd1;
                5'd1:  if (cs == 4'd9)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd10) arrow_b_up = 3'd3;
                5'd2:  if (cs == 4'd8)  arrow_b_up = 3'd1;
                       else if (cs <= 4'd10 && cs >= 4'd9) arrow_b_up = 3'd3;
                       else if (cs == 4'd11) arrow_b_up = 3'd2;
                5'd3:  if (cs == 4'd7)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd8 && cs <= 4'd9) arrow_b_up = 3'd3;
                       else if (cs >= 4'd10) arrow_b_up = 3'd2;
                5'd4:  if (cs == 4'd6)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd7 && cs <= 4'd8) arrow_b_up = 3'd3;
                       else if (cs >= 4'd9 && cs <= 4'd10) arrow_b_up = 3'd2;
                       else if (cs == 4'd11) arrow_b_up = 3'd4;
                5'd5:  if (cs == 4'd5)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd6 && cs <= 4'd7) arrow_b_up = 3'd3;
                       else if (cs >= 4'd8 && cs <= 4'd9) arrow_b_up = 3'd2;
                       else if (cs >= 4'd10) arrow_b_up = 3'd4;
                5'd6:  if (cs == 4'd4)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd5 && cs <= 4'd6) arrow_b_up = 3'd3;
                       else if (cs >= 4'd7 && cs <= 4'd8) arrow_b_up = 3'd2;
                       else if (cs >= 4'd9) arrow_b_up = 3'd4;
                5'd7:  if (cs == 4'd3)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd4 && cs <= 4'd5) arrow_b_up = 3'd3;
                       else if (cs >= 4'd6 && cs <= 4'd7) arrow_b_up = 3'd2;
                       else if (cs >= 4'd8) arrow_b_up = 3'd4;
                5'd8:  if (cs == 4'd2)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd3 && cs <= 4'd4) arrow_b_up = 3'd3;
                       else if (cs >= 4'd5 && cs <= 4'd6) arrow_b_up = 3'd2;
                       else if (cs >= 4'd7) arrow_b_up = 3'd4;
                5'd9:  if (cs == 4'd1)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd2 && cs <= 4'd3) arrow_b_up = 3'd3;
                       else if (cs >= 4'd4 && cs <= 4'd5) arrow_b_up = 3'd2;
                       else if (cs >= 4'd6) arrow_b_up = 3'd4;
                5'd10: if (cs == 4'd0)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd1 && cs <= 4'd2) arrow_b_up = 3'd3;
                       else if (cs >= 4'd3 && cs <= 4'd4) arrow_b_up = 3'd2;
                       else if (cs >= 4'd5) arrow_b_up = 3'd4;
                5'd11: if (cs == 4'd0)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd1 && cs <= 4'd3) arrow_b_up = 3'd2;
                       else if (cs >= 4'd4) arrow_b_up = 3'd4;
                5'd12: if (cs == 4'd0)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd1 && cs <= 4'd6) arrow_b_up = 3'd2;
                       else if (cs >= 4'd7) arrow_b_up = 3'd4;
                5'd13: if (cs <= 4'd6)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd7 && cs <= 4'd8) arrow_b_up = 3'd2;
                       else if (cs >= 4'd9) arrow_b_up = 3'd4;
                5'd14, 5'd15, 5'd16, 5'd17, 5'd18:
                       if (cs == 4'd6)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd7 && cs <= 4'd8) arrow_b_up = 3'd3;
                       else if (cs == 4'd9) arrow_b_up = 3'd2;
                       else if (cs >= 4'd10) arrow_b_up = 3'd4;
                5'd19: if (cs == 4'd6)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd7 && cs <= 4'd8) arrow_b_up = 3'd3;
                       else if (cs >= 4'd9) arrow_b_up = 3'd2;
                5'd20: if (cs == 4'd6)  arrow_b_up = 3'd1;
                       else if (cs >= 4'd7) arrow_b_up = 3'd2;
                5'd21: if (cs >= 4'd6)  arrow_b_up = 3'd1;
                default: arrow_b_up = 3'd0;
            endcase
        end
    endfunction

    // Shared rotated lookup for whichever directional arrow box we're inside
    wire [4:0] arr_dx = (x - ARR_X0) >> 1;
    wire [4:0] arr_dy = yv - ARR_Y0;
    reg  [4:0] arr_r, arr_c;
    reg        arr_hit, arr_is_pre;
    always @* begin
        arr_hit    = 1'b0;
        arr_is_pre = 1'b0;
        arr_r      = 5'd0;
        arr_c      = 5'd0;
        if (hit_up) begin
            arr_hit    = 1'b1;
            arr_is_pre = eff_pre[0];
            arr_r      = arr_dy;
            arr_c      = arr_dx;
        end else if (hit_dn) begin
            arr_hit    = 1'b1;
            arr_is_pre = eff_pre[1];
            arr_r      = 5'd23 - arr_dy;
            arr_c      = 5'd23 - arr_dx;
        end else if (hit_lt) begin
            arr_hit    = 1'b1;
            arr_is_pre = eff_pre[2];
            arr_r      = arr_dx;
            arr_c      = 5'd23 - arr_dy;
        end else if (hit_rt) begin
            arr_hit    = 1'b1;
            arr_is_pre = eff_pre[3];
            arr_r      = 5'd23 - arr_dx;
            arr_c      = arr_dy;
        end
    end

    wire [2:0] arr_px = arr_hit ? arrow_b_up(arr_r, arr_c) : 3'd0;

    // ------------------------------------------------------------------------
    // 2. Style B Action Banner ("SWORD" for DL/DLE, "ENERGIZE" for Space Ace)
    //    Procedural beveled banner + 5x7 arcade font with 1px drop shadow
    // ------------------------------------------------------------------------
    function automatic [34:0] font5x7(input [3:0] ch);
        case (ch)
            4'd0: font5x7 = 35'b01111_10000_10000_01110_00001_00001_11110; // S
            4'd1: font5x7 = 35'b10001_10001_10001_10101_10101_11011_10001; // W
            4'd2: font5x7 = 35'b01110_10001_10001_10001_10001_10001_01110; // O
            4'd3: font5x7 = 35'b11110_10001_10001_11110_10100_10010_10001; // R
            4'd4: font5x7 = 35'b11110_10001_10001_10001_10001_10001_11110; // D
            4'd5: font5x7 = 35'b11111_10000_10000_11110_10000_10000_11111; // E
            4'd6: font5x7 = 35'b10001_11001_10101_10011_10001_10001_10001; // N
            4'd7: font5x7 = 35'b01110_10001_10000_10111_10001_10001_01110; // G
            4'd8: font5x7 = 35'b01110_00100_00100_00100_00100_00100_01110; // I
            4'd9: font5x7 = 35'b11111_00001_00010_00100_01000_10000_11111; // Z
            default: font5x7 = 35'd0;
        endcase
    endfunction

    function automatic [3:0] banner_char(input sa, input [2:0] idx);
        if (!sa) begin
            case (idx)
                3'd0: banner_char = 4'd0; // S
                3'd1: banner_char = 4'd1; // W
                3'd2: banner_char = 4'd2; // O
                3'd3: banner_char = 4'd3; // R
                3'd4: banner_char = 4'd4; // D
                default: banner_char = 4'd15;
            endcase
        end else begin
            case (idx)
                3'd0: banner_char = 4'd5; // E
                3'd1: banner_char = 4'd6; // N
                3'd2: banner_char = 4'd5; // E
                3'd3: banner_char = 4'd3; // R
                3'd4: banner_char = 4'd7; // G
                3'd5: banner_char = 4'd8; // I
                3'd6: banner_char = 4'd9; // Z
                3'd7: banner_char = 4'd5; // E
            endcase
        end
    endfunction

    function automatic glyph_lit(input sa, input [5:0] tx, input [3:0] ty);
        reg [5:0] rx;
        reg [2:0] ci, fx;
        reg [34:0] bmp;
        reg [4:0] rowb;
        reg [5:0] tw;
        begin
            tw = sa ? 6'd47 : 6'd29;
            glyph_lit = 1'b0;
            if (tx >= 6'd7 && tx < (6'd7 + tw) && ty >= 4'd4 && ty < 4'd11) begin
                rx = tx - 6'd7;
                // Divide by 6 via tiny LUT (rx = 0..46)
                if      (rx < 6'd6)  begin ci = 3'd0; fx = rx[2:0];         end
                else if (rx < 6'd12) begin ci = 3'd1; fx = rx - 6'd6;       end
                else if (rx < 6'd18) begin ci = 3'd2; fx = rx - 6'd12;      end
                else if (rx < 6'd24) begin ci = 3'd3; fx = rx - 6'd18;      end
                else if (rx < 6'd30) begin ci = 3'd4; fx = rx - 6'd24;      end
                else if (rx < 6'd36) begin ci = 3'd5; fx = rx - 6'd30;      end
                else if (rx < 6'd42) begin ci = 3'd6; fx = rx - 6'd36;      end
                else                 begin ci = 3'd7; fx = rx - 6'd42;      end

                if (fx < 3'd5) begin
                    bmp = font5x7(banner_char(sa, ci));
                    case (ty - 4'd4)
                        4'd0: rowb = bmp[34:30];
                        4'd1: rowb = bmp[29:25];
                        4'd2: rowb = bmp[24:20];
                        4'd3: rowb = bmp[19:15];
                        4'd4: rowb = bmp[14:10];
                        4'd5: rowb = bmp[9:5];
                        4'd6: rowb = bmp[4:0];
                        default: rowb = 5'd0;
                    endcase
                    glyph_lit = rowb[3'd4 - fx];
                end
            end
        end
    endfunction

    wire [9:0] bd_dx = x - bd_x0;
    wire [5:0] bx    = bd_dx[6:1];
    wire [3:0] by    = yv - BD_Y0;
    wire [5:0] bw1   = bd_w - 6'd1;
    wire [5:0] bw2   = bd_w - 6'd2;

    reg [2:0] bd_px;
    always @* begin
        bd_px = 3'd0;
        if (hit_bd) begin
            // Rounded 2px notched corners
            if (((bx == 6'd0 || bx == bw1) && (by <= 4'd1 || by >= 4'd13)) ||
                ((bx == 6'd1 || bx == bw2) && (by == 4'd0 || by == 4'd14))) begin
                bd_px = 3'd0;
            end else if ((bx == 6'd0 || bx == bw1 || by == 4'd0 || by == 4'd14) ||
                         ((bx == 6'd1 || bx == bw2) && (by == 4'd1 || by == 4'd13))) begin
                bd_px = 3'd1; // dark outline
            end else if (bx == 6'd1 || bx == bw2 || by == 4'd1 || by == 4'd13) begin
                bd_px = 3'd2; // gold (or cyan) frame border
            end else if (by == 4'd2 || bx == 6'd2) begin
                bd_px = 3'd3; // top-left bevel highlight
            end else begin
                // Inside banner core: foreground text > 1px drop shadow > core fill
                if (glyph_lit(is_spaceace, bx, by))
                    bd_px = 3'd3;
                else if (bx > 6'd2 && by > 4'd2 && glyph_lit(is_spaceace, bx - 6'd1, by - 4'd1))
                    bd_px = 3'd1;
                else
                    bd_px = 3'd4;
            end
        end
    end

    // ------------------------------------------------------------------------
    // 3. Final Priority Mux + Palette Lookup
    //    - Preview (early warning): almost grey (clean neutral silver-grey)
    //    - Active arrows & SWORD  : flashes bright red <-> deep crimson
    //    - Active Space Ace button: flashes vibrant blue & yellow
    // ------------------------------------------------------------------------
    wire       use_bd  = (bd_px != 3'd0);
    wire [2:0] px_idx  = use_bd ? bd_px : arr_px;
    wire       is_pre  = use_bd ? eff_pre[4] : arr_is_pre;
    wire       use_sa  = use_bd & is_spaceace;

    always @* begin
        opaque = (px_idx != 3'd0);
        if (is_pre) begin
            // Almost-grey early-warning state (slightly warm/cool neutral silver-grey)
            case (px_idx)
                3'd1:    rgb = 24'h18181C; // dark charcoal outline
                3'd2:    rgb = 24'h84868C; // muted silver-grey border
                3'd3:    rgb = 24'hB8BAC0; // light grey highlight / text
                default: rgb = 24'h54565C; // almost-grey core fill
            endcase
        end else if (use_sa) begin
            // Space Ace ENERGIZE active: flashing bold BLUE & YELLOW
            if (flash_on) begin
                case (px_idx)
                    3'd1:    rgb = 24'h040C28; // deep navy outline
                    3'd2:    rgb = 24'hFFE600; // bright yellow frame
                    3'd3:    rgb = 24'hFFF888; // bright yellow bevel & text
                    default: rgb = 24'h1058FF; // vibrant electric blue fill
                endcase
            end else begin
                case (px_idx)
                    3'd1:    rgb = 24'h04081C; // deep navy outline
                    3'd2:    rgb = 24'hC89800; // rich golden yellow frame
                    3'd3:    rgb = 24'hE8C420; // warm yellow bevel & text
                    default: rgb = 24'h0A32A8; // royal blue fill
                endcase
            end
        end else begin
            // Active directional arrows & Dragon's Lair SWORD: flashing RED
            if (flash_on) begin
                case (px_idx)
                    3'd1:    rgb = 24'h1A0000; // dark outline
                    3'd2:    rgb = 24'hFF5252; // bright hot-red border
                    3'd3:    rgb = 24'hFFE8DC; // bright flash highlight / SWORD text
                    default: rgb = 24'hFF1414; // blazing red fill
                endcase
            end else begin
                case (px_idx)
                    3'd1:    rgb = 24'h120000; // dark outline
                    3'd2:    rgb = 24'hB81818; // deep red border
                    3'd3:    rgb = 24'hE88080; // rose-red highlight / SWORD text
                    default: rgb = 24'h8C0808; // deep crimson fill
                endcase
            end
        end
    end

endmodule

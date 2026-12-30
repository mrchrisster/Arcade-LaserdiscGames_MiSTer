//============================================================================
// avhu_video_dec.sv — MAME CHD v5 'avhu' Lossless YUY2 Video Field Decoder
//============================================================================
// Decodes a single 'avhu' video payload (from byte 0 of the video section,
// after the hunk header, metadata, and audio payload) into a stream of
// YUY2 4:2:2 pixel pairs: {Y0, Cb, Y1, Cr}.
//
// Supports:
//   - Compressed 'avhu' video (flags[7] == 1): 3 x 272-symbol 16-bit
//     longest-first canonical Huffman trees (Y, Cb, Cr) imported via 5-bit
//     RLE (byte-aligned per tree), continuous delta predictors across rows,
//     and per-row zero-delta RLE codes (256..270 + 271 end-of-row).
//   - Uncompressed raw YUY2 video (cfg_vlen == cfg_width * cfg_height * 2).
//   - Damaged / truncated / malformed streams: asserts `err`, never hangs,
//     and always recovers cleanly on the next `start` pulse.
//
// Resource footprint (Cyclone V): ~2 M10K BRAMs (sym_ram 1024x9, len_ram 512x5),
// ~450-650 ALMs, 3-stage pipelined canonical decode (>100 MHz Fmax).
//============================================================================

`timescale 1ns/1ps

module avhu_video_dec
(
    input  wire        clk,
    input  wire        reset,

    // Field start / abort control
    input  wire        start,          // 1-cycle pulse to begin a new field
    input  wire        abort,          // 1-cycle pulse to abort immediately
    input  wire [10:0] cfg_width,      // Field width in pixels (even, e.g. 720, 760)
    input  wire  [9:0] cfg_height,     // Field height in lines (e.g. 240, 244, 262)
    input  wire [19:0] cfg_vlen,       // Exact video payload byte length

    // Byte-stream input (video payload bytes only)
    input  wire  [7:0] in_data,
    input  wire        in_valid,
    output wire        in_ready,

    // Decoded YUY2 4:2:2 pixel-pair output stream ({Y0, Cb, Y1, Cr})
    output reg   [7:0] out_y0,
    output reg   [7:0] out_cb,
    output reg   [7:0] out_y1,
    output reg   [7:0] out_cr,
    output reg   [9:0] out_x_pair,     // 0 .. (width/2)-1
    output reg   [8:0] out_y,          // 0 .. height-1
    output reg         out_valid,
    input  wire        out_ready,

    // Status
    output reg         busy,
    output reg         done,           // 1-cycle pulse on field completion
    output reg         err             // Latched per field if malformed/damaged data seen
);

    // ------------------------------------------------------------------------
    // RLE length table for symbols 256..270 (symbol 271 = end of row)
    // ------------------------------------------------------------------------
    function automatic [10:0] rle_len_fn(input [3:0] idx);
        case (idx)
            4'd0:    rle_len_fn = 11'd8;
            4'd1:    rle_len_fn = 11'd9;
            4'd2:    rle_len_fn = 11'd10;
            4'd3:    rle_len_fn = 11'd11;
            4'd4:    rle_len_fn = 11'd12;
            4'd5:    rle_len_fn = 11'd13;
            4'd6:    rle_len_fn = 11'd14;
            4'd7:    rle_len_fn = 11'd15;
            4'd8:    rle_len_fn = 11'd16;
            4'd9:    rle_len_fn = 11'd32;
            4'd10:   rle_len_fn = 11'd64;
            4'd11:   rle_len_fn = 11'd128;
            4'd12:   rle_len_fn = 11'd256;
            4'd13:   rle_len_fn = 11'd512;
            4'd14:   rle_len_fn = 11'd1024;
            default: rle_len_fn = 11'd1;
        endcase
    endfunction

    // Tree base offset inside 1024x9 sym_ram (tree 0: 0..271, tree 1: 272..543, tree 2: 544..815)
    function automatic [9:0] tree_base_fn(input [1:0] t);
        case (t)
            2'd0:    tree_base_fn = 10'd0;
            2'd1:    tree_base_fn = 10'd272;
            default: tree_base_fn = 10'd544;
        endcase
    endfunction

    // ------------------------------------------------------------------------
    // FSM states
    // ------------------------------------------------------------------------
    localparam [4:0]
        ST_IDLE       = 5'd0,
        ST_HDR        = 5'd1,
        ST_RAW_Y0     = 5'd2,
        ST_RAW_CB     = 5'd3,
        ST_RAW_Y1     = 5'd4,
        ST_RAW_CR     = 5'd5,
        ST_TREE_INIT  = 5'd6,
        ST_RLE_NB1    = 5'd7,
        ST_RLE_NB2    = 5'd8,
        ST_RLE_RC     = 5'd9,
        ST_RLE_FILL   = 5'd10,
        ST_TREE_ALIGN = 5'd11,
        ST_BLD_PFX    = 5'd12,
        ST_BLD_RD     = 5'd13,
        ST_BLD_WR     = 5'd14,
        ST_DEC_STEP   = 5'd15,
        ST_DEC_ADDR   = 5'd16,
        ST_DEC_USE    = 5'd17,
        ST_DONE       = 5'd18;

    reg [4:0] st;

    // Latched field geometry
    reg [10:0] f_width;
    reg  [9:0] f_half_w;
    reg  [9:0] f_height;
    reg [19:0] bytes_rem;
    reg        eof_seen;

    // ------------------------------------------------------------------------
    // 48-bit LEFT-aligned MSB-first bit buffer (bitbuf[47] is ALWAYS next bit!)
    // Zero-delay peeks: peek16 = bitbuf[47:32], peek8 = bitbuf[47:40], peek5 = bitbuf[47:43]
    // ------------------------------------------------------------------------
    reg [47:0] bitbuf;
    reg  [5:0] bitcnt;

    wire refill_want = busy && (st != ST_IDLE) && (st != ST_DONE) && (bitcnt <= 6'd40);
    wire refill_real = refill_want && (bytes_rem != 20'd0) && in_valid;
    wire refill_zero = refill_want && (bytes_rem == 20'd0);
    wire refill_fire = refill_real || refill_zero;
    wire [7:0] refill_byte = refill_real ? in_data : 8'd0;

    assign in_ready = refill_want && (bytes_rem != 20'd0);

    wire [15:0] peek16 = bitbuf[47:32];
    wire  [4:0] peek5  = bitbuf[47:43];
    wire  [7:0] peek8  = bitbuf[47:40];

    // Bit consumption request from FSM (combinational, applied together with refill)
    reg        bb_consume;
    reg  [4:0] bb_cons_n;
    reg        bb_align;

    // ------------------------------------------------------------------------
    // Small BRAMs: len_ram (272x5, reused per tree) & sym_ram (1024x9, 3 trees)
    // ------------------------------------------------------------------------
    (* ramstyle = "M10K" *) reg [4:0] len_ram [0:511];
    (* ramstyle = "M10K" *) reg [8:0] sym_ram [0:1023];

    reg        len_we;
    reg  [8:0] len_waddr;
    reg  [4:0] len_wdata;
    reg  [8:0] len_raddr;
    reg  [4:0] len_rdata;

    always @(posedge clk) begin
        if (len_we)
            len_ram[len_waddr] <= len_wdata;
        len_rdata <= len_ram[len_raddr];
    end

    reg        sym_we;
    reg  [9:0] sym_waddr;
    reg  [8:0] sym_wdata;
    wire [9:0] sym_raddr;
    reg  [8:0] sym_rdata;

    always @(posedge clk) begin
        if (sym_we)
            sym_ram[sym_waddr] <= sym_wdata;
        sym_rdata <= sym_ram[sym_raddr];
    end

    // ------------------------------------------------------------------------
    // Per-tree canonical tables (3 trees x 16 code lengths)
    // Stored as small register arrays (3 * 16 = 48 entries -> ~200 ALMs, 1-cycle parallel compare)
    // Index 0..15 corresponds to bit-length bl = 1..16 (idx = bl - 1).
    // ------------------------------------------------------------------------
    reg [15:0] first_code [0:2][0:15];
    reg [16:0] end_code   [0:2][0:15];
    reg  [8:0] base_idx   [0:2][0:15];

    // Scratch counters during tree build (reused across trees 0, 1, 2)
    reg  [8:0] bl_cnt     [0:15];
    reg  [8:0] bl_wr_ptr  [0:15];

    // Tree build state registers
    reg  [1:0] cur_tree;       // 0=Y, 1=Cb, 2=Cr
    reg  [8:0] cur_node;       // 0..272
    reg  [4:0] fill_val;
    reg  [5:0] fill_rem;
    reg  [4:0] pfx_bl;         // 16 down to 1
    reg [16:0] pfx_start;
    reg  [8:0] pfx_sym_tot;

    // ------------------------------------------------------------------------
    // Pixel & RLE state
    // ------------------------------------------------------------------------
    reg  [7:0] py, pcb, pcr;
    reg  [7:0] pair_y0, pair_cb, pair_y1;
    reg [10:0] yr;
    reg  [9:0] cbr, crr;
    reg  [9:0] hx;
    reg  [8:0] hy;
    reg  [1:0] comp;           // 0=Y0, 1=Cb, 2=Y1, 3=Cr

    wire [1:0] active_tree = (comp == 2'd0 || comp == 2'd2) ? 2'd0 :
                             (comp == 2'd1)                 ? 2'd1 : 2'd2;

    // ------------------------------------------------------------------------
    // Pipelined canonical Huffman match registers (ST_DEC_STEP -> ST_DEC_ADDR -> ST_DEC_USE)
    // ------------------------------------------------------------------------
    reg [15:0] dec_peek_q;
    reg  [3:0] dec_idx_q;
    reg  [4:0] dec_bl_q;
    reg        dec_invalid_q;
    reg  [1:0] dec_tree_q;

    // Combinational 16-way parallel compare for active_tree (used in ST_DEC_STEP)
    reg [15:0] cmp_lt;
    reg  [3:0] cmp_idx;        // 0..15 -> bl = cmp_idx + 1
    reg        cmp_found;
    integer k;

    always @(*) begin
        for (k = 0; k < 16; k = k + 1) begin
            cmp_lt[k] = ({1'b0, peek16} < end_code[active_tree][k]);
        end
        // Longest-first: find highest k (15 down to 0, i.e. bl=16 down to 1) with cmp_lt[k]==1
        cmp_found = 1'b0;
        cmp_idx   = 4'd0;
        for (k = 0; k < 16; k = k + 1) begin
            if (cmp_lt[k]) begin
                cmp_found = 1'b1;
                cmp_idx   = k[3:0];
            end
        end
    end

    // Combinational symbol address calculation (used in ST_DEC_ADDR)
    wire [15:0] dec_first_w = first_code[dec_tree_q][dec_idx_q];
    wire  [8:0] dec_base_w  = base_idx[dec_tree_q][dec_idx_q];
    wire [15:0] dec_diff    = dec_peek_q - dec_first_w;
    wire  [4:0] dec_shamt   = 5'd16 - dec_bl_q;
    wire [15:0] dec_shifted = dec_diff >> dec_shamt[3:0];
    wire  [9:0] dec_sym_adr = tree_base_fn(dec_tree_q) + {1'b0, dec_base_w} + {1'b0, dec_shifted[8:0]};
    assign      sym_raddr   = dec_sym_adr;

    // Helper: output stall check (only blocks when holding a valid output not yet accepted)
    wire out_stall = out_valid && !out_ready;

    // ------------------------------------------------------------------------
    // Combinational bit-consumption control (applied on posedge clk)
    // ------------------------------------------------------------------------
    always @(*) begin
        bb_consume = 1'b0;
        bb_cons_n  = 5'd0;
        bb_align   = 1'b0;
        case (st)
            ST_HDR: begin
                if (bitcnt >= 6'd8) begin
                    bb_consume = 1'b1;
                    bb_cons_n  = 5'd8;
                end
            end
            ST_RAW_Y0, ST_RAW_CB, ST_RAW_Y1: begin
                if (bitcnt >= 6'd8) begin
                    bb_consume = 1'b1;
                    bb_cons_n  = 5'd8;
                end
            end
            ST_RAW_CR: begin
                if (!out_stall && bitcnt >= 6'd8) begin
                    bb_consume = 1'b1;
                    bb_cons_n  = 5'd8;
                end
            end
            ST_RLE_NB1: begin
                if (cur_node < 9'd272 && bitcnt >= 6'd5) begin
                    bb_consume = 1'b1;
                    bb_cons_n  = 5'd5;
                end
            end
            ST_RLE_NB2, ST_RLE_RC: begin
                if (bitcnt >= 6'd5) begin
                    bb_consume = 1'b1;
                    bb_cons_n  = 5'd5;
                end
            end
            ST_TREE_ALIGN: begin
                bb_align = 1'b1;
            end
            ST_DEC_ADDR: begin
                bb_consume = 1'b1;
                bb_cons_n  = dec_invalid_q ? 5'd1 : dec_bl_q;
            end
            default: ;
        endcase
    end

    // ------------------------------------------------------------------------
    // Main sequential FSM
    // ------------------------------------------------------------------------
    wire [19:0] expected_raw_len = {cfg_width, 1'b0} * {10'd0, cfg_height};

    integer i;
    always @(posedge clk) begin
        if (reset || abort) begin
            st         <= ST_IDLE;
            busy       <= 1'b0;
            done       <= 1'b0;
            err        <= 1'b0;
            out_valid  <= 1'b0;
            bitbuf     <= 48'd0;
            bitcnt     <= 6'd0;
            bytes_rem  <= 20'd0;
            eof_seen   <= 1'b0;
            len_we     <= 1'b0;
            sym_we     <= 1'b0;
        end else begin
            // Default single-cycle pulses
            done   <= 1'b0;
            len_we <= 1'b0;
            sym_we <= 1'b0;

            if (out_valid && out_ready)
                out_valid <= 1'b0;

            // Left-aligned bit buffer update (consumption + refill in the same cycle)
            if (!start) begin
                reg  [5:0] next_cnt;
                reg [47:0] next_buf;
                reg  [2:0] align_drop;
                next_cnt = bitcnt;
                next_buf = bitbuf;

                if (bb_align) begin
                    align_drop = next_cnt[2:0];
                    next_buf   = next_buf << align_drop;
                    next_cnt   = {next_cnt[5:3], 3'b000};
                end else if (bb_consume) begin
                    next_buf   = next_buf << bb_cons_n;
                    next_cnt   = next_cnt - {1'b0, bb_cons_n};
                end

                if (refill_fire) begin
                    next_buf = next_buf | ({40'd0, refill_byte} << (6'd40 - next_cnt));
                    next_cnt = next_cnt + 6'd8;
                    if (refill_real)
                        bytes_rem <= bytes_rem - 20'd1;
                    else
                        eof_seen <= 1'b1;
                end

                bitbuf <= next_buf;
                bitcnt <= next_cnt;
            end

            // Start overrides everything cleanly (guarantees recovery on next field)
            if (start) begin
                f_width    <= cfg_width;
                f_half_w   <= cfg_width[10:1];
                f_height   <= cfg_height;
                bytes_rem  <= cfg_vlen;
                eof_seen   <= 1'b0;
                bitbuf     <= 48'd0;
                bitcnt     <= 6'd0;
                err        <= 1'b0;
                out_valid  <= 1'b0;
                py         <= 8'd0;
                pcb        <= 8'd0;
                pcr        <= 8'd0;
                yr         <= 11'd0;
                cbr        <= 10'd0;
                crr        <= 10'd0;
                hx         <= 10'd0;
                hy         <= 9'd0;
                comp       <= 2'd0;
                cur_tree   <= 2'd0;

                if (cfg_width == 11'd0 || cfg_width[0] == 1'b1 || cfg_height == 10'd0 || cfg_vlen == 20'd0) begin
                    busy <= 1'b0;
                    err  <= 1'b1;
                    done <= 1'b1;
                    st   <= ST_IDLE;
                end else if (cfg_vlen == expected_raw_len) begin
                    busy <= 1'b1;
                    st   <= ST_RAW_Y0;
                end else begin
                    busy <= 1'b1;
                    st   <= ST_HDR;
                end
            end else begin
                case (st)
                    ST_IDLE: begin
                        busy <= 1'b0;
                    end

                    // --------------------------------------------------------
                    // Uncompressed raw YUY2 pass-through
                    // --------------------------------------------------------
                    ST_RAW_Y0: begin
                        if (bitcnt >= 6'd8) begin
                            pair_y0 <= peek8;
                            st      <= ST_RAW_CB;
                        end
                    end
                    ST_RAW_CB: begin
                        if (bitcnt >= 6'd8) begin
                            pair_cb <= peek8;
                            st      <= ST_RAW_Y1;
                        end
                    end
                    ST_RAW_Y1: begin
                        if (bitcnt >= 6'd8) begin
                            pair_y1 <= peek8;
                            st      <= ST_RAW_CR;
                        end
                    end
                    ST_RAW_CR: begin
                        if (!out_stall && bitcnt >= 6'd8) begin
                            out_y0     <= pair_y0;
                            out_cb     <= pair_cb;
                            out_y1     <= pair_y1;
                            out_cr     <= peek8;
                            out_x_pair <= hx;
                            out_y      <= hy;
                            out_valid  <= 1'b1;
                            if (hx + 10'd1 >= f_half_w) begin
                                hx <= 10'd0;
                                if ({1'b0, hy} + 10'd1 >= f_height) begin
                                    st <= ST_DONE;
                                end else begin
                                    hy <= hy + 9'd1;
                                    st <= ST_RAW_Y0;
                                end
                            end else begin
                                hx <= hx + 10'd1;
                                st <= ST_RAW_Y0;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Compressed 'avhu' header byte (must have bit 7 set: 0x80)
                    // --------------------------------------------------------
                    ST_HDR: begin
                        if (bitcnt >= 6'd8) begin
                            if (peek8[7] == 1'b0) begin
                                err <= 1'b1;
                                st  <= ST_DONE;
                            end else begin
                                cur_tree <= 2'd0;
                                st       <= ST_TREE_INIT;
                            end
                        end
                    end

                    // --------------------------------------------------------
                    // Initialize counts for cur_tree (0=Y, 1=Cb, 2=Cr)
                    // --------------------------------------------------------
                    ST_TREE_INIT: begin
                        for (i = 0; i < 16; i = i + 1) begin
                            bl_cnt[i] <= 9'd0;
                        end
                        cur_node <= 9'd0;
                        st       <= ST_RLE_NB1;
                    end

                    // --------------------------------------------------------
                    // 5-bit RLE tree length import (272 symbols)
                    // --------------------------------------------------------
                    ST_RLE_NB1: begin
                        if (cur_node >= 9'd272) begin
                            st <= ST_TREE_ALIGN;
                        end else if (bitcnt >= 6'd5) begin
                            if (peek5 != 5'd1) begin
                                // Direct length
                                if (peek5 > 5'd16) begin
                                    err       <= 1'b1;
                                    len_we    <= 1'b1;
                                    len_waddr <= cur_node;
                                    len_wdata <= 5'd0;
                                end else begin
                                    len_we    <= 1'b1;
                                    len_waddr <= cur_node;
                                    len_wdata <= peek5;
                                    if (peek5 != 5'd0)
                                        bl_cnt[peek5 - 5'd1] <= bl_cnt[peek5 - 5'd1] + 9'd1;
                                end
                                cur_node <= cur_node + 9'd1;
                            end else begin
                                st <= ST_RLE_NB2;
                            end
                        end
                    end

                    ST_RLE_NB2: begin
                        if (bitcnt >= 6'd5) begin
                            if (peek5 == 5'd1) begin
                                // Literal length 1
                                len_we    <= 1'b1;
                                len_waddr <= cur_node;
                                len_wdata <= 5'd1;
                                bl_cnt[0] <= bl_cnt[0] + 9'd1;
                                cur_node  <= cur_node + 9'd1;
                                st        <= ST_RLE_NB1;
                            end else begin
                                fill_val <= peek5;
                                st       <= ST_RLE_RC;
                            end
                        end
                    end

                    ST_RLE_RC: begin
                        if (bitcnt >= 6'd5) begin
                            fill_rem <= {1'b0, peek5} + 6'd3;
                            st       <= ST_RLE_FILL;
                        end
                    end

                    ST_RLE_FILL: begin
                        if (fill_rem == 6'd0 || cur_node >= 9'd272) begin
                            if (fill_rem != 6'd0)
                                err <= 1'b1; // Damaged RLE run overflowed 272 symbols
                            st <= ST_RLE_NB1;
                        end else begin
                            if (fill_val > 5'd16) begin
                                err       <= 1'b1;
                                len_we    <= 1'b1;
                                len_waddr <= cur_node;
                                len_wdata <= 5'd0;
                            end else begin
                                len_we    <= 1'b1;
                                len_waddr <= cur_node;
                                len_wdata <= fill_val;
                                if (fill_val != 5'd0)
                                    bl_cnt[fill_val - 5'd1] <= bl_cnt[fill_val - 5'd1] + 9'd1;
                            end
                            cur_node <= cur_node + 9'd1;
                            fill_rem <= fill_rem - 6'd1;
                        end
                    end

                    // Byte-align bitreader after each tree, then start prefix sums (bl=16..1)
                    ST_TREE_ALIGN: begin
                        pfx_bl      <= 5'd16;
                        pfx_start   <= 17'd0;
                        pfx_sym_tot <= 9'd0;
                        st          <= ST_BLD_PFX;
                    end

                    // --------------------------------------------------------
                    // Build longest-first canonical prefix bounds (16 cycles)
                    // --------------------------------------------------------
                    ST_BLD_PFX: begin
                        reg [3:0] bidx;
                        reg [16:0] step_span;
                        reg [16:0] next_start;
                        bidx       = pfx_bl - 5'd1;
                        step_span  = {8'd0, bl_cnt[bidx]} << (5'd16 - pfx_bl);
                        next_start = pfx_start + step_span;

                        first_code[cur_tree][bidx] <= pfx_start[15:0];
                        end_code[cur_tree][bidx]   <= next_start;
                        base_idx[cur_tree][bidx]   <= pfx_sym_tot;
                        bl_wr_ptr[bidx]            <= pfx_sym_tot;

                        pfx_start   <= next_start;
                        pfx_sym_tot <= pfx_sym_tot + bl_cnt[bidx];

                        if (pfx_bl == 5'd1) begin
                            if (next_start != 17'd65536 && next_start != 17'd0)
                                err <= 1'b1; // Malformed / incomplete canonical tree
                            cur_node  <= 9'd0;
                            len_raddr <= 9'd0;
                            st        <= ST_BLD_RD;
                        end else begin
                            pfx_bl <= pfx_bl - 5'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // Scatter symbols 0..271 into sym_ram in canonical order
                    // --------------------------------------------------------
                    ST_BLD_RD: begin
                        // len_rdata will be valid on next cycle
                        st <= ST_BLD_WR;
                    end

                    ST_BLD_WR: begin
                        if (len_rdata >= 5'd1 && len_rdata <= 5'd16) begin
                            reg [3:0] bidx_w;
                            bidx_w    = len_rdata - 5'd1;
                            sym_we    <= 1'b1;
                            sym_waddr <= tree_base_fn(cur_tree) + {1'b0, bl_wr_ptr[bidx_w]};
                            sym_wdata <= cur_node;
                            bl_wr_ptr[bidx_w] <= bl_wr_ptr[bidx_w] + 9'd1;
                        end

                        if (cur_node == 9'd271) begin
                            if (cur_tree == 2'd2) begin
                                // All 3 trees built — start pixel decoding!
                                hx   <= 10'd0;
                                hy   <= 9'd0;
                                comp <= 2'd0;
                                yr   <= 11'd0;
                                cbr  <= 10'd0;
                                crr  <= 10'd0;
                                st   <= ST_DEC_STEP;
                            end else begin
                                cur_tree <= cur_tree + 2'd1;
                                st       <= ST_TREE_INIT;
                            end
                        end else begin
                            cur_node  <= cur_node + 9'd1;
                            len_raddr <= cur_node + 9'd1;
                            st        <= ST_BLD_RD;
                        end
                    end

                    // --------------------------------------------------------
                    // Pixel component dispatch: fast 1-cycle RLE or 3-cycle Huffman
                    // --------------------------------------------------------
                    ST_DEC_STEP: begin
                        // Check if current component is covered by an active RLE run
                        if ((comp == 2'd0 || comp == 2'd2) && (yr != 11'd0)) begin
                            yr <= yr - 11'd1;
                            if (comp == 2'd0) begin
                                pair_y0 <= py;
                                comp    <= 2'd1;
                            end else begin
                                pair_y1 <= py;
                                comp    <= 2'd3;
                            end
                        end else if ((comp == 2'd1) && (cbr != 10'd0)) begin
                            cbr     <= cbr - 10'd1;
                            pair_cb <= pcb;
                            comp    <= 2'd2;
                        end else if ((comp == 2'd3) && (crr != 10'd0)) begin
                            if (!out_stall) begin
                                crr        <= crr - 10'd1;
                                out_y0     <= pair_y0;
                                out_cb     <= pair_cb;
                                out_y1     <= pair_y1;
                                out_cr     <= pcr;
                                out_x_pair <= hx;
                                out_y      <= hy;
                                out_valid  <= 1'b1;
                                comp       <= 2'd0;
                                if (hx + 10'd1 >= f_half_w) begin
                                    hx  <= 10'd0;
                                    yr  <= 11'd0;
                                    cbr <= 10'd0;
                                    crr <= 10'd0;
                                    if ({1'b0, hy} + 10'd1 >= f_height)
                                        st <= ST_DONE;
                                    else
                                        hy <= hy + 9'd1;
                                end else begin
                                    hx <= hx + 10'd1;
                                end
                            end
                        end else if (bitcnt >= 6'd16) begin
                            // Stage 1: 16-way parallel canonical bound compare (peek16 = direct wires!)
                            dec_peek_q    <= peek16;
                            dec_tree_q    <= active_tree;
                            if (cmp_found) begin
                                dec_idx_q     <= cmp_idx;
                                dec_bl_q      <= {1'b0, cmp_idx} + 5'd1;
                                dec_invalid_q <= 1'b0;
                            end else begin
                                dec_idx_q     <= 4'd0;
                                dec_bl_q      <= 5'd1;
                                dec_invalid_q <= 1'b1;
                                err           <= 1'b1;
                            end
                            st <= ST_DEC_ADDR;
                        end
                    end

                    // Stage 2: sym_ram reads at dec_sym_adr & bitbuf consumes dec_bl_q bits
                    ST_DEC_ADDR: begin
                        st <= ST_DEC_USE;
                    end

                    // Stage 3: apply decoded symbol (delta or RLE) and advance component
                    ST_DEC_USE: begin
                        reg [8:0] sym;
                        reg [7:0] next_p;
                        if (comp == 2'd3 && out_stall) begin
                            // Hold until downstream accepts previous pixel pair
                        end else begin
                            sym = dec_invalid_q ? 9'd0 : sym_rdata;
                            case (comp)
                                2'd0: begin // Y0
                                    if (sym < 9'd256) begin
                                        next_p  = py + sym[7:0];
                                        py      <= next_p;
                                        pair_y0 <= next_p;
                                    end else begin
                                        pair_y0 <= py;
                                        if (sym == 9'd271)
                                            yr <= f_width - {hx, 1'b0} - 11'd1;
                                        else
                                            yr <= rle_len_fn(sym[3:0]) - 11'd1;
                                    end
                                    comp <= 2'd1;
                                    st   <= ST_DEC_STEP;
                                end

                                2'd1: begin // Cb
                                    if (sym < 9'd256) begin
                                        next_p  = pcb + sym[7:0];
                                        pcb     <= next_p;
                                        pair_cb <= next_p;
                                    end else begin
                                        pair_cb <= pcb;
                                        if (sym == 9'd271)
                                            cbr <= f_half_w - hx - 10'd1;
                                        else
                                            cbr <= rle_len_fn(sym[3:0]) - 10'd1;
                                    end
                                    comp <= 2'd2;
                                    st   <= ST_DEC_STEP;
                                end

                                2'd2: begin // Y1
                                    if (sym < 9'd256) begin
                                        next_p  = py + sym[7:0];
                                        py      <= next_p;
                                        pair_y1 <= next_p;
                                    end else begin
                                        pair_y1 <= py;
                                        if (sym == 9'd271)
                                            yr <= f_width - {hx, 1'b0} - 11'd2;
                                        else
                                            yr <= rle_len_fn(sym[3:0]) - 11'd1;
                                    end
                                    comp <= 2'd3;
                                    st   <= ST_DEC_STEP;
                                end

                                2'd3: begin // Cr + emit pixel pair
                                    if (sym < 9'd256) begin
                                        next_p = pcr + sym[7:0];
                                        pcr    <= next_p;
                                    end else begin
                                        next_p = pcr;
                                        if (sym == 9'd271)
                                            crr <= f_half_w - hx - 10'd1;
                                        else
                                            crr <= rle_len_fn(sym[3:0]) - 10'd1;
                                    end
                                    out_y0     <= pair_y0;
                                    out_cb     <= pair_cb;
                                    out_y1     <= pair_y1;
                                    out_cr     <= next_p;
                                    out_x_pair <= hx;
                                    out_y      <= hy;
                                    out_valid  <= 1'b1;
                                    comp       <= 2'd0;
                                    if (hx + 10'd1 >= f_half_w) begin
                                        hx  <= 10'd0;
                                        yr  <= 11'd0;
                                        cbr <= 10'd0;
                                        crr <= 10'd0;
                                        if ({1'b0, hy} + 10'd1 >= f_height)
                                            st <= ST_DONE;
                                        else begin
                                            hy <= hy + 9'd1;
                                            st <= ST_DEC_STEP;
                                        end
                                    end else begin
                                        hx <= hx + 10'd1;
                                        st <= ST_DEC_STEP;
                                    end
                                end
                            endcase
                        end
                    end

                    ST_DONE: begin
                        if (!out_valid || out_ready) begin
                            busy <= 1'b0;
                            done <= 1'b1;
                            st   <= ST_IDLE;
                        end
                    end

                    default: begin
                        st   <= ST_IDLE;
                        busy <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule

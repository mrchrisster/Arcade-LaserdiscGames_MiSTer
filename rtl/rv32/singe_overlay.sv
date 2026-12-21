// =============================================================================
// singe_overlay.sv — 360x240 8-bit indexed overlay plane for the Singe engine
// =============================================================================
// The engine (fw/singe) draws into one of two 360x240 byte buffers in DDR3 ram2
// (RV32 0x20F8_0000 and 0x20FA_0000) and flips between them. This module scans
// the front buffer out through the core's shared board-overlay path
// (rtl/video/ovl_line_cdc.sv): for each display line that path sweeps
// hraw 0..511 across the picture and takes {opaque, rgb} from the board.
//
//  - Two 360-byte line buffers (ping-pong). At each line start the buffer that
//    holds overlay line `sy` is shown and line `sy_nx` is fetched into the other
//    (45 x 64-bit beats, through the D-cache, which owns the ram2 port).
//  - Index 0 is transparent; 1..255 go through a 256 x 24-bit palette written by
//    the RV32 (MMIO).
//  - The front-buffer select is latched when line 0 is fetched, so a flip never
//    tears; `shown` / `field_cnt` let the engine wait for it.
//
// clk_rv is exactly clk_core / 2 (same PLL), as elsewhere in rv32_subsys.
// =============================================================================

module singe_overlay (
    // ---- clk_rv: RV32 MMIO + line fetch ----
    input  wire        clk_rv,
    input  wire        rst_rv,
    input  wire        enable,          // OVL_CTRL[0]
    input  wire        front,           // OVL_CTRL[1]: 0 = buffer A, 1 = buffer B
    input  wire        pal_we,
    input  wire  [7:0] pal_idx,
    input  wire [23:0] pal_rgb,
    output reg         shown,           // buffer being scanned out
    output reg   [7:0] field_cnt,       // +1 each time line 0 is fetched

    output reg         ofill_req,
    output reg  [20:0] ofill_qaddr,
    input  wire        ofill_beat,
    input  wire [63:0] ofill_data,
    input  wire        ofill_done,

    // ---- clk_core: shared overlay scan (ovl_line_cdc) ----
    input  wire        clk_core,
    input  wire  [9:0] hraw,            // 0..635, 0..511 across the picture
    input  wire        ce_pix,          // 1-cycle strobe per hraw step
    input  wire  [7:0] sy,              // overlay line being swept (0..239)
    input  wire  [7:0] sy_nx,           // the line after it
    output reg  [23:0] rgb,
    output reg         opaque
);

    localparam [20:0] BUF_A_Q = 21'h1F0000;   // 0x20F8_0000 >> 3
    localparam [20:0] BUF_B_Q = 21'h1F4000;   // 0x20FA_0000 >> 3

    // 2 x 45 qwords, written on clk_rv, read on clk_core
    reg [63:0] lram [0:127];
    reg [23:0] pal  [0:255];

    // -------------------------------------------------------------------------
    // clk_core: which line each buffer holds, what to show, what to fetch
    // -------------------------------------------------------------------------
    reg  [7:0] held0 = 8'd0, held1 = 8'd0;
    reg  [1:0] held_v = 2'b00;
    reg        rd_bank = 1'b0, rd_ok = 1'b0;
    reg        fetch_busy = 1'b0;
    reg        req_tgl = 1'b0;
    reg  [7:0] req_line = 8'd0;
    reg        req_bank = 1'b0;
    reg  [1:0] done_s = 2'b00;
    reg        done_tgl = 1'b0;         // clk_rv
    reg        en_c = 1'b0;

    reg        hraw0_d = 1'b0;
    wire line_start = (hraw == 10'd0) && !hraw0_d;
    wire hit0  = held_v[0] && (held0 == sy);
    wire hit1  = held_v[1] && (held1 == sy);
    wire nx0   = held_v[0] && (held0 == sy_nx);
    wire nx1   = held_v[1] && (held1 == sy_nx);
    wire done_edge = done_s[1] ^ done_s[0];

    always @(posedge clk_core) begin
        en_c    <= enable;
        done_s  <= {done_s[0], done_tgl};
        hraw0_d <= (hraw == 10'd0);

        if (done_edge) begin
            fetch_busy <= 1'b0;
            if (req_bank) begin held1 <= req_line; held_v[1] <= 1'b1; end
            else          begin held0 <= req_line; held_v[0] <= 1'b1; end
        end

        if (!en_c) begin
            held_v <= 2'b00;
            rd_ok  <= 1'b0;
        end else if (line_start) begin
            rd_ok   <= hit0 | hit1;
            rd_bank <= hit1;
            if (!fetch_busy && !done_edge) begin
                if (!(hit0 | hit1)) begin
                    // Line not here (start-up, mode change): get it, keep the next one if present
                    req_line <= sy;
                    req_bank <= nx0;
                    if (nx0) held_v[1] <= 1'b0; else held_v[0] <= 1'b0;
                    fetch_busy <= 1'b1;
                    req_tgl    <= ~req_tgl;
                end else if (!(nx0 | nx1)) begin
                    // Prefetch the next line into the buffer not being shown
                    req_line <= sy_nx;
                    req_bank <= ~hit1;
                    if (hit1) held_v[0] <= 1'b0; else held_v[1] <= 1'b0;
                    fetch_busy <= 1'b1;
                    req_tgl    <= ~req_tgl;
                end
            end
        end
    end

    // Pixel pipeline: hraw -> x (0..359) -> line RAM -> byte -> palette. Two clocks behind
    // hraw; ovl_line_cdc samples on the fourth clock after each hraw step.
    wire [15:0] sxm = {6'd0, hraw} * 16'd45;
    wire  [8:0] sx  = sxm[14:6];                 // hraw * 45 / 64
    reg  [63:0] lq;
    reg   [2:0] sx_lo;
    reg         pix_ok;
    wire  [7:0] pix = lq[{sx_lo, 3'b000} +: 8];

    always @(posedge clk_core) begin
        lq     <= lram[{rd_bank, sx[8:3]}];
        sx_lo  <= sx[2:0];
        pix_ok <= rd_ok && (hraw < 10'd512);
        rgb    <= pal[pix];
        opaque <= pix_ok && (pix != 8'd0);
    end

    // -------------------------------------------------------------------------
    // clk_rv: palette writes and the line fetcher
    // -------------------------------------------------------------------------
    reg [1:0] req_s = 2'b00;
    reg [1:0] f_state = 2'd0;
    reg [7:0] f_line;
    reg       f_bank;
    reg [5:0] f_beat;
    wire [13:0] f_off = {6'd0, f_line} * 14'd45;

    always @(posedge clk_rv) begin
        if (pal_we) pal[pal_idx] <= pal_rgb;
        if (f_state == 2'd3 && ofill_beat) lram[{f_bank, f_beat}] <= ofill_data;
    end

    always @(posedge clk_rv) begin
        if (rst_rv) begin
            req_s     <= 2'b00;
            f_state   <= 2'd0;
            f_line    <= 8'd0;
            f_bank    <= 1'b0;
            f_beat    <= 6'd0;
            ofill_req <= 1'b0;
            ofill_qaddr <= BUF_A_Q;
            shown     <= 1'b0;
            field_cnt <= 8'd0;
        end else begin
            req_s <= {req_s[0], req_tgl};
            case (f_state)
                2'd0: if (req_s[1] ^ req_s[0]) begin
                    f_line  <= req_line;          // stable: set with the toggle, held until done
                    f_bank  <= req_bank;
                    f_state <= 2'd1;
                end
                2'd1: begin
                    if (f_line == 8'd0) begin
                        shown     <= front;
                        field_cnt <= field_cnt + 8'd1;
                    end
                    f_state <= 2'd2;
                end
                2'd2: begin
                    ofill_qaddr <= (shown ? BUF_B_Q : BUF_A_Q) + {7'd0, f_off};
                    ofill_req   <= 1'b1;
                    f_beat      <= 6'd0;
                    f_state     <= 2'd3;
                end
                2'd3: if (ofill_beat) begin
                    ofill_req <= 1'b0;
                    f_beat    <= f_beat + 6'd1;
                    if (ofill_done) begin
                        done_tgl <= ~done_tgl;
                        f_state  <= 2'd0;
                    end
                end
            endcase
        end
    end

endmodule

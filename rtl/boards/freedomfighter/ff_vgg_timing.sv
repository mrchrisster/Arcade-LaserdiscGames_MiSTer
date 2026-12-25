//============================================================================
// ff_vgg_timing.sv - VGG sheet 3: video counters, blanking, FIELD.
//
// The counters run on ff_clocks' enables. The disc's sync clears the horizontal
// counter and, through a 57 us one-shot, steps the vertical one. Without a disc
// the board makes its own 65 us lines and 264-line fields.
// Asynchronous clears and presets of the original act on the next clk here.
//============================================================================
module ff_vgg_timing
(
    input  logic       clk,
    input  logic       reset,
    input  logic       zoom_b4,         // 1: the expander stops at line B4, as on the Star Rider board
    input  logic       ce_12m,
    input  logic [7:0] q,               // ff_clocks: 0 = E, 7 = to the 4 MHz divider
    input  logic       stopped,
    input  logic       hsync_disc,
    input  logic       vsync_disc,

    output logic [5:0] h,               // VA5..VA0, microseconds
    output logic [8:0] v,               // VA14..VA6, lines
    output logic       hblank, vblank,
    output logic       hsync, vsync,
    output logic       field,
    output logic       exp_window       // lines the expander may work on
);
    logic       m4_n, m2, dsync, hsync_vgg, vsync_vgg, midline, half, e_q, hs_q, vs_q;
    logic [7:0] hcnt, os;

    wire tick2   = ce_12m & ~m4_n & ~q[7] & ~m2;            // 2 MHz rises
    wire hload   = (&hcnt[6:3]) | (hcnt[7] & ~hcnt[0]);
    wire os_end  = (os == 8'd228);
    wire newline = os_end & (dsync | hsync_vgg);
    assign h     = hcnt[6:1];
    assign hsync = hsync_disc | hsync_vgg;
    assign vsync = vsync_disc | vsync_vgg;
    wire   us    = (h[1:0] == 2'd1);
    // Freedom Fighter's film is squeezed over its full height: go on to F4, below the picture (B-06)
    assign exp_window = (v[7:0] <= (zoom_b4 ? 8'hB4 : 8'hF4));

    always_ff @(posedge clk) begin
        e_q  <= q[0];
        hs_q <= hsync;
        vs_q <= vsync;
        if (reset) begin
            m4_n <= 1'b0;  m2 <= 1'b0;  dsync <= 1'b0;  hsync_vgg <= 1'b0;  vsync_vgg <= 1'b0;
            hcnt <= 8'd0;  os <= 8'd0;  v <= 9'd0;
            hblank <= 1'b1;  vblank <= 1'b1;  midline <= 1'b0;  half <= 1'b0;  field <= 1'b0;
        end else begin
            // U103, U104: 4 and 2 MHz; the genlock holds the 2 MHz divider while it stops the clocks
            if (ce_12m) begin
                m4_n <= ~q[7];
                if (~q[7] & ~m4_n) m2 <= ~m2;
            end
            if (stopped) m2 <= 1'b0;

            if (!hsync_disc)       dsync <= 1'b0;
            else if (q[0] & ~e_q)  dsync <= 1'b1;

            // U91, U92, U117: horizontal
            if (dsync)      hsync_vgg <= 1'b0;
            else if (tick2) hsync_vgg <= hload;
            if (dsync & ~hsync_vgg)  hcnt <= 8'd0;
            else if (tick2)          hcnt <= (hsync_vgg & ~hload) ? 8'd0 : hcnt + 8'd1;

            // U119, U106: one-shot that ignores the half-line pulses
            if (newline)                                 os <= 8'd0;
            else if (ce_12m & m4_n == 1'b0 & ~q[7] & ~os_end) os <= os + 8'd1;

            // U63, U79, U64: vertical
            if (v[8] & v[0] & v[2] & ~v[1]) vsync_vgg <= 1'b1;
            if (v[8] & v[3])                vsync_vgg <= 1'b0;
            if ((vsync_disc & ~vsync_vgg) | (v[8] & v[3])) v <= 9'd0;
            else if (newline)                              v <= v + 9'd1;

            // U110, U80, U109: blanking
            if (us & h[5:2] == 4'd1)  hblank <= 1'b0;
            if (us & h[5:2] == 4'd14) hblank <= 1'b1;
            if (us & h[5:2] == 4'd3)       midline <= 1'b1;
            else if (us & h[5:2] == 4'd11) midline <= 1'b0;
            if (v[7:1] == 7'd8) vblank <= 1'b0;
            if (v[7:1] == 7'd0) vblank <= 1'b1;

            // U123: a sync pulse in the middle of the line tells the fields apart
            if (!midline)             half <= 1'b0;
            else if (hsync & ~hs_q)   half <= ~half;
            if (vsync & ~vs_q)        field <= half;
        end
    end
endmodule

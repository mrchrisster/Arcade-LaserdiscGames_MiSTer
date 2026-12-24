// The overlay's half of CRT scale: ovl_line_cdc.sv on the real sync generator, all sizes, 480i and 240p, normal and flipped.
// The model board returns its own row and column as colour. Every dot of one frame is checked: row = the vertical scaler's
// nearest line, column = floor(x * 512 / width), nothing outside the box, and in 240p no overlay row is lost.
// vvp prints one line per case and PASS / FAIL. Run: sim/run_crt_size_ovl_sim.sh
`timescale 1ns/1ps
module crt_size_ovl_tb;
    reg core = 0, dot = 0, rst = 0;  always #6.25 core = ~core;  always #18.518 dot = ~dot;
    reg p240 = 0, flip = 0;  reg [3:0] k = 0;
    wire [11:0] h, v;  wire hb, vb, pe;
    sync_gen sg (.clk(dot), .clk_en(1'b1), .rst(rst), .horizontal_size(14'd1440), .vertical_size(p240 ? 14'd240 : 14'd480), .display_horizontal_size(14'd0), .display_vertical_size(14'd0),
        .horizontal_resolution(12'd1440), .horizontal_sync_start(12'd1470), .horizontal_sync_end(12'd1595), .horizontal_length(12'd1715),
        .vertical_resolution(p240 ? 12'd240 : 12'd480), .vertical_sync_start(12'd244), .vertical_sync_end(12'd247), .horizontal_halfline(p240 ? 12'd0 : 12'd858), .vertical_length(12'd261),
        .interlaced(~p240), .clip_display_size(1'b0), .h_pos(h), .v_pos(v), .pixel_en(pe), .h_sync(), .v_sync(), .c_sync(), .h_blank(hb), .v_blank(vb));
    wire [15:0] hraw, sy, nx;  reg [23:0] rgb;  reg op;  wire [23:0] o;  wire oo, inp;
    // opaque everywhere, except: in marks mode row r only at columns 2r, 2r+1 (does any row get lost?)
    reg marks = 0;
    always @(posedge core) begin rgb <= {sy[7:0], 7'd0, hraw[8:0]};  op <= (hraw < 512) & (~marks | hraw[8:1] == sy[7:0]); end
    ovl_line_cdc u (.clk_core(core), .rst_core(~rst), .core_hraw(hraw), .core_sx(), .core_sy(sy), .core_sy_nx(nx), .core_vrel(), .core_y192(), .core_y_in(), .core_crt_240p(), .core_ce_pix(),
        .core_vblank(), .core_ovl_rgb(rgb), .core_ovl_opaque(op), .dot_clk(dot), .dot_rst_n(rst), .dot_h_pos(h), .dot_v_pos(v), .dot_h_blank(hb), .dot_v_blank(vb), .dot_pixrep(1'b1),
        .dot_interlaced(~p240), .dot_p240(p240), .dot_act_w(12'd720), .dot_act_h(p240 ? 12'd240 : 12'd480), .dot_flip(flip), .dot_shrink(k), .dot_in_pic(inp), .dot_x_512(), .dot_y_vid(),
        .dot_ovl_rgb(o), .dot_ovl_opaque(oo));
    // the sequence a board sees must follow its own "next line" hint
    reg [15:0] nx_q = 0, sy_q = 0;  integer nxbad = 0;
    always @(posedge core) begin sy_q <= sy; nx_q <= nx; if (sy != sy_q && sy != nx_q && chk) nxbad = nxbad + 1; end
    integer i2, H, w, top, x0, bad, out, seen, i, ry, rx, es, tot = 0, fails = 0, ybad, xbad, m;  reg chk = 0;  reg [239:0] rows;
    always @(posedge dot) if (chk && ~hb && ~vb && h[0]) begin
        es = 120 - k;  ry = v - top;  rx = (h >> 1) - x0;
        if (ry < 0 || ry >= H - 2*top || rx < 0 || rx >= w) begin if (oo) out = out + 1; end
        else if (marks) begin if (oo) rows[o[23:16]] = 1'b1; end
        else begin
            i = (2 * ry * 120 + es) / (2 * es);  i2 = (200 * ry * 120 + es * ((k == 6 || k == 8) ? 110 : 90)) / (200 * es);  // the ratio table is rounded: a position within 0.05 line of the middle may go that way
            if (flip) begin i = H - 1 - i; i2 = H - 1 - i2; end  if (~p240) begin i = i >> 1; i2 = i2 >> 1; end
            m = rx * 512 / w;  if (flip) m = 511 - m;
            if (!oo || (o[23:16] != i[7:0] && o[23:16] != i2[7:0])) ybad = ybad + 1;
            if (!oo || o[8:0] != m[8:0]) xbad = xbad + 1;
        end
    end
    task frame; begin repeat (p240 ? 1 : 2) begin @(posedge vb); end end endtask
    integer a, b, c;
    initial begin
        for (a = 0; a < 2; a = a + 1) for (c = 0; c < 2; c = c + 1) for (b = 0; b < 16; b = b + 2) if ((`PART) == a * 4 + c * 2 + b[3]) begin
            rst = 0;  p240 = a;  flip = c;  k = b;  marks = 0;  repeat (20) @(posedge dot);  rst = 1;
            H = p240 ? 240 : 480;  top = p240 ? k : 2 * k;  x0 = 3 * k;  w = 720 - 6 * k;  ybad = 0;  xbad = 0;  out = 0;  rows = 0;  nxbad = 0;
            repeat (4) @(posedge vb);  chk = 1;  frame;  chk = 0;  marks = 1;  repeat (200) @(posedge dot);  @(posedge vb);  chk = 1;  frame;  chk = 0;
            seen = 0;  for (i = 0; i < 240; i = i + 1) seen = seen + rows[i];
            $display("%s %s k=%2d: wrong row %0d, wrong column %0d, outside %0d, rows shown %0d/240, wrong next-line hints %0d", p240 ? "240p" : "480i", flip ? "flipped" : "normal ", k, ybad, xbad, out, seen, nxbad);
            if (ybad || xbad || out || seen != 240 || nxbad) fails = fails + 1;
        end
        if (fails) $display("FAIL %0d cases", fails); else $display("PASS");  $finish;
    end
endmodule

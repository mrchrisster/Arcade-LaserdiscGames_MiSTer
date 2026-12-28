// Draws one frame from a memory dump of the graphics PCB (MAME) and writes the pixels with their mix, for gfx_compare.py.
`timescale 1ns/1ps
module gfx_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    logic [1:0] dv = 0; logic ce4 = 0; always @(posedge clk) begin dv <= dv + 1; ce4 <= (dv == 3); end        // 4 clks per 14 MHz tick
    wire ce2r, ce2f, v1, vbl, lhaf, lock, irq_n, gh, gvs, ce_e, ce_q, ce_a; wire [8:0] h; wire [8:1] gv; wire [9:0] x4;
    fx_sync t (.clk, .reset, .ce4, .lock_n(1'b1), .dsk_hsync(1'b0), .dsk_vsync(1'b0), .dsk_field(1'b0), .ce2r, .ce2f, .h, .v1, .gv, .vblank(vbl), .lhaf, .lock, .irq_n, .grf_h(gh), .grf_v(gvs), .x4, .ce_e, .ce_q, .ce_a);
    wire [12:0] ta; logic [7:0] td, td0; wire [14:0] ma; logic [39:0] md, md0; wire [23:0] rgb; wire [1:0] mix;
    fx_gfx dut (.clk, .reset, .ce2r, .ce2f, .h, .v1, .gv, .cs_pf(1'b0), .cs_mo(1'b0), .a(12'd0), .wr(1'b0), .din(8'd0), .q(), .tile_a(ta), .tile_d(td), .mo_a(ma), .mo_d(md), .rgb, .mix);
    logic [7:0] rom [0:'h47FFF], d [0:8192];
    always @(posedge clk) begin td <= rom['h16000 + ta]; for (int k = 0; k < 5; k++) md[8*k +: 8] <= rom['h20000 + 'h8000 * k + ma]; end
    integer fd, n, nf = 0, y = 0; logic vq = 1; logic [8:0] hq = 0;
    initial begin
        fd = $fopen("fx.bin", "rb"); n = $fread(rom, fd); $fclose(fd); fd = $fopen("dump.bin", "rb"); n = $fread(d, fd); $fclose(fd);
        if (n != 8193) begin $display("FAIL dump"); $finish; end
        for (int k = 0; k < 4096; k++) dut.pfram.mem[k] = d[1 + k];
        for (int k = 0; k < 2048; k++) dut.moram.mem[k] = d[4097 + k];
        for (int k = 0; k < 256; k++) begin
            dut.colours[0].ram.mem[k] = d[6145 + k]; dut.colours[1].ram.mem[k] = d[6401 + k]; dut.colours[2].ram.mem[k] = d[6657 + k];
            dut.colours[0].ram.mem[256 + k] = d[7169 + k]; dut.colours[1].ram.mem[256 + k] = d[7425 + k]; dut.colours[2].ram.mem[256 + k] = d[7681 + k]; end
        for (int k = 0; k < 512; k++) begin dut.buf1.mem[k] = 0; dut.buf2.mem[k] = 0; end
        repeat (9) @(posedge clk); #1 reset = 0; @(posedge clk); #1 dut.bank = d[0][1:0]; dut.sel = 0; t.vc = 12'hE08;
        fd = $fopen("pix.bin", "wb");
    end
    // h, field, gv, rgb, mix for every 7 MHz pixel outside vertical blanking
    always @(posedge clk) if (!reset && ce2r) begin
        vq <= vbl; if (!vbl) $fwrite(fd, "%c%c%c%c%c%c%c%c", {7'd0, h[8]}, h[7:0], {7'd0, v1}, gv, rgb[23:16], rgb[15:8], rgb[7:0], {6'd0, mix});
        if (vbl && !vq) begin nf = nf + 1; $display("field %0d", nf); $fflush; if (nf == 2) begin $fclose(fd); $display("PASS ran"); $finish; end end end
endmodule

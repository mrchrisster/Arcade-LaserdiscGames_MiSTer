// The boards through their ports only, so the same bench runs the RTL and the netlist Quartus makes from it.
//   +again=N  a second reset N us after the first, as MiSTer gives when it sends another file
//   +nvram=F  settings file (none = never written)   +fields=N   log.txt: one line per field, with a hash of the picture
`timescale 1ps/1ps
module gate_tb;
    logic clk = 0, reset = 1; always #41667 clk = ~clk;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, rd = 0; logic nvwe = 0; logic [9:0] nva = 0; logic [3:0] nvd = 0;
    wire [17:0] ra; wire [16:0] frame; wire [15:0] nf; wire [2:0] unmute; wire df, da, fs, ls, ce_pix, ce2, hs, vs, hb, vb, moving; wire [8:0] line; wire [9:0] px; wire [7:0] py;
    logic [23:0] disc = 0; wire [23:0] rgb; wire [15:0] l, r; wire [7:0] led; wire [3:0] nvq; wire nvw;
`ifdef MERGED
    wire [18:0] ra19, pga, pfa, sna; logic [7:0] pgd = 0, pfd = 0, snd = 0; assign ra = ra19[17:0];
    ld_boards #(.FAST(1)) dut (.star_rider(1'b0), .prg_addr(pga), .prg_data(pgd), .pif_addr(pfa), .pif_data(pfd), .snd_addr(sna), .snd_rom(snd), .rom_addr(ra19),
`else
    ff_boards `ifndef GATE #(.FAST(1)) `endif dut (.rom_addr(ra),
`endif
        .clk, .reset, .zoom_b4(1'b0), .dl_we, .dl_addr, .dl_data, .rom_data(rd), .sw_coin(8'd0), .sw_x(8'hF0), .sw_y(8'hF0),
        .mem_protect(1'b0), .wd_enable(1'b0), .led, .nv_addr(nva), .nv_we(nvwe), .nv_din(nvd), .nv_q(nvq), .nv_written(nvw), .frame, .next_frame(nf), .line_start(ls), .line, .moving, .unmute,
        .disc_field(df), .disc_active(da), .field_start(fs), .disc_px(px), .disc_py(py), .disc_rgb(disc), .ce_pix, .ce_pix2(ce2), .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb),
        .snd_left(l), .snd_right(r));
`ifdef GATE
    wire zoom = 1'b0;
`else
    wire zoom = ~dut.vgg.exp_off;      // on from power-up until the main program switches it off
`endif
    logic [7:0] img [0:'h7FFFF]; logic [3:0] nv [0:1023]; integer n, i, f, log, fields = 0, limit = 45, text = 0, nvws = 0; string s; logic [31:0] h = 0; logic vbq = 1;
`ifdef MERGED
    always @(posedge clk) begin pgd <= img[pga - 'h40001]; pfd <= img[pfa - 'h44002 + 'h8000]; snd <= img[sna - 'h48003 + 'hC000]; end
`endif
    always @(posedge clk) begin
        rd <= img['h20000 + ra]; disc <= da ? {8'd0, 8'(px >> 3), 8'd0} : 24'd0; vbq <= vb;
        if (nvw === 1) nvws = nvws + 1;
        if (ce_pix && !hb && !vb) begin h = {h[30:0], h[31]} ^ rgb; if (rgb[23:16] != 0 || rgb[7:0] != 0) text = text + 1; end   // the disc is pure green here
        if (vb === 1 && vbq === 0) begin
            fields = fields + 1; $fdisplay(log, "F %0d frame %0d.%b next %0d unmute %b led %h overlay %0d hash %h nvw %0d zoom %b", fields, frame, df, nf, unmute, led, text, h, nvws, zoom); $fflush(log); text = 0; h = 0;
        end
    end
    initial begin
        if (!$value$plusargs("image=%s", s)) s = "index0.bin"; if ($value$plusargs("fields=%d", limit)) ;
        f = $fopen(s, "rb"); n = $fread(img, f); $fclose(f); $display("image %0d bytes", n); log = $fopen("log.txt", "w");
        for (i = 0; i < 'h20000; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = i[18:0]; dl_data = img[i]; end @(negedge clk); dl_we = 0;
        if ($value$plusargs("nvram=%s", s)) begin $readmemh(s, nv); for (i = 0; i < 1024; i = i + 1) begin @(negedge clk); nvwe = 1; nva = i[9:0]; nvd = nv[i]; end @(negedge clk); nvwe = 0; end
        repeat (100) @(negedge clk); reset = 0;
        if ($value$plusargs("again=%d", n)) begin #(n * 1000000.0); @(negedge clk); reset = 1; repeat (100) @(negedge clk); reset = 0; end
        while (fields < limit) @(posedge clk);
        if ($test$plusargs("check") && (zoom || led != 8'hFF)) $display("FAIL the main program does not run: led %h zoom %b", led, zoom); else $display("PASS boards after reset"); $finish;
    end
endmodule

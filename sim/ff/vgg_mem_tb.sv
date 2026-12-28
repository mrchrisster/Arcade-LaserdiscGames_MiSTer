// ff_vgg_mem against a reference model: CPU reads and writes on every page, and random blits with all
// control bits, from ROM and from the screen. Also counts the microseconds a blit takes.
`timescale 1ns/1ps
module vgg_mem_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    wire ce_e = ph == 0, ce_a = ph == 2, ce_q = ph == 4;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0;
    logic [15:0] a = 0; logic [7:0] d = 0; logic rnw = 1, stb = 0; logic [3:0] page = 0; logic [4:0] ipage = 0; logic [5:0] xlate = 0;
    wire [7:0] mq; wire halt_n; wire [17:0] ra; logic [7:0] rd; logic [7:0] vv = 0; logic [5:0] vh = 0; wire [23:0] vq;
    logic [7:0] rom [0:'h3FFFF], u74 [0:511], u10 [0:1023], u11 [0:1023], ref_m [0:'hFFFF];
    always @(posedge clk) rd <= rom[ra];
    ff_vgg_mem dut (.clk, .star_rider(1'b0), .reset, .ce_e, .ce_q, .dl_we, .dl_addr, .dl_data, .bus_a(a), .bus_do(d), .bus_rnw(rnw), .bus_stb(stb), .page,
        .sel_blit(a[15:3] == 13'h1977), .ipage, .xlate, .mem_q(mq), .halt_n, .rom_addr(ra), .rom_data(rd), .vid_v(vv), .vid_h(vh), .vid_q(vq));

    task cycle(input [15:0] ad, input wr, input [7:0] dd, output [7:0] q);
        begin
            while (!ce_a) @(negedge clk);
            @(negedge clk); a = ad; d = dd; rnw = ~wr; stb = 1; @(negedge clk); stb = 0;
            while (!ce_e) @(negedge clk);
            q = mq; @(negedge clk); rnw = 1;
        end
    endtask
    function [7:0] rombyte(input [15:0] ad);
        logic [7:0] b;
        b = ipage <= 6 ? rom[{ipage[2:0], ad[14:0]}] : ipage == 11 ? rom[{3'd7, ad[14:0]}] : 8'hFF;
        rombyte = {u11[{xlate, b[7:4]}][3:0], u10[{xlate, b[3:0]}][3:0]};
    endfunction
    integer i, t, x, y, bad = 0, nblit = 0, us, f, nr = 0, nw = 0; logic [7:0] q, c, v, m, w, ht, sol; logic [15:0] s, g, sp, gp, ad; logic [11:0] sh; string dir;
    logic from_ram;
    initial begin
        if (!$value$plusargs("proms=%s", dir)) dir = "roms/starrider/extracted/";
        f = $fopen({dir, "SRPRU74.BIN"}, "rb"); i = $fread(u74, f); $fclose(f);
        f = $fopen({dir, "SRPRU10.BIN"}, "rb"); i = $fread(u10, f); $fclose(f);
        f = $fopen({dir, "SRPRU11.BIN"}, "rb"); i = $fread(u11, f); $fclose(f);
        if (i != 1024) $display("FAIL no PROMs");
        for (i = 0; i < 'h40000; i = i + 1) rom[i] = $urandom & ($urandom % 3 == 0 ? 8'h0F : $urandom % 3 == 0 ? 8'hF0 : 8'hFF);
        for (i = 'h6000; i < 'h6C00; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = i; dl_data = i < 'h6200 ? u74[i & 511] : i < 'h6400 ? 8'h00 : i < 'h6800 ? u10[i & 1023] : u11[i & 1023]; if (i >= 'h6200 && i < 'h6400) dl_we = 0; end
        @(negedge clk); dl_we = 0; repeat (8) @(negedge clk); reset = 0;
        page = 0; for (i = 0; i < 'hA000; i = i + 1) begin v = $urandom; ref_m[i] = v; cycle(i, 1, v, q); end
        page = 3; for (i = 'h0000; i < 'h4000; i = i + 1) begin v = $urandom; ref_m[i ^ 'h8000] = v; cycle(i, 1, v, q); end   // reaches 8000-BFFF
        // CPU access rules of sheet 1
        for (t = 0; t < 4000; t = t + 1) begin
            page = $urandom; if (page[1:0] == 0) page[1:0] = 1 + $urandom % 2; ipage = ($urandom % 3 == 0) ? 5'h1E + $urandom % 2 : $urandom % 13; xlate = $urandom;
            ad = $urandom % 'hA000; v = $urandom; g = ad;
            if ($urandom % 2) begin
                nw = nw + 1; if (page[1:0] == 3 || page[1:0] == 1 && ipage == 5'h1E) g[15] = ~g[15];
                cycle(ad, 1, v, q); if (!page[3] && !(ipage == 5'h1E && ad[15]) && g[15:14] != 3) ref_m[g] = v;
            end else begin
                nr = nr + 1; if (page[1:0] == 1 && ipage == 5'h1E) g[15] = ~g[15];
                from_ram = (page[1:0] == 1 && ipage == 5'h1E || ipage == 5'h1F || page[1:0] == 2) && g[15:14] != 3;
                cycle(ad, 0, 0, q); v = from_ram ? ref_m[g] : rombyte(g);
                if (q !== v) begin bad = bad + 1; if (bad < 10) $display("  read %04x page %0d image %02x: %02x, want %02x", ad, page, ipage, q, v); end
            end
        end
        // blits
        for (t = 0; t < 400; t = t + 1) begin
            nblit = nblit + 1; c = $urandom; sol = $urandom; w = 1 + $urandom % 24; ht = 1 + $urandom % 24; s = $urandom; g = $urandom; xlate = $urandom;
            page = 1; from_ram = 0; ipage = $urandom % 12;
            if (t % 4 == 0) begin ipage = 5'h1F; c[2] = 1; s = s % 'h8000; from_ram = 1; end
            if (t % 9 == 0) begin c[1:0] = 3; g = {8'(($urandom % 150)), 8'($urandom)}; end
            if (t == 1) begin w = 0; ht = 0; end
            sp = s; gp = g; sh = 0;
            cycle(16'hCBB9, 1, sol, q); cycle(16'hCBBA, 1, s[15:8], q); cycle(16'hCBBB, 1, s[7:0], q); cycle(16'hCBBC, 1, g[15:8], q); cycle(16'hCBBD, 1, g[7:0], q);
            cycle(16'hCBBE, 1, w, q); cycle(16'hCBBF, 1, ht, q); cycle(16'hCBB8, 1, c, q); if (w == 0) begin w = 1; ht = 1; end
            for (y = 0; y < ht; y = y + 1) begin
                s = sp; g = gp;
                for (x = 0; x < w; x = x + 1) begin
                    v = from_ram && s[15:14] != 3 ? ref_m[s] : rombyte(s);
                    sh = {sh[3:0], v}; if (c[5]) v = sh[11:4];
                    m = c[3] ? {{4{|v[7:4]}}, {4{|v[3:0]}}} : 8'hFF; if (c[7]) m[7:4] = 0; if (c[6]) m[3:0] = 0;
                    if (c[4]) v = sol;
                    if (g[15:14] != 3) ref_m[g] = ref_m[g] & ~m | v & m;
                    s = c[0] ? s + 16'h100 : s + 16'd1; g = c[1] ? g + 16'h100 : g + 16'd1;
                end
                sp = c[0] ? {sp[15:8], sp[7:0] + 8'd1} : s; gp = c[1] ? {gp[15:8], gp[7:0] + 8'd1} : g;
            end
            us = 0; cycle(16'h1234, 1, 8'h55, q);                       // the CPU cannot write now
            us = 1; while (!halt_n) begin cycle(16'h0000, 0, 0, q); us = us + 1; if (!halt_n && q !== 8'hFF) bad = bad + 1; end
            i = w * ht * (c[2] ? 2 : 1); if (us < i || us > i + 2) begin bad = bad + 1; $display("  blit %0dx%0d ctl %02x took %0d us", w, ht, c, us); end
            if (w * ht == 1 && us <= 2) ref_m['h1234] = ref_m['h1234];
        end
        page = 2; ipage = 0;
        for (i = 0; i < 'hC000; i = i + 1) if (i < 'hA000) begin cycle(i, 0, 0, q); if (q !== ref_m[i]) begin bad = bad + 1; if (bad < 20) $display("  screen %04x: %02x, want %02x", i, q, ref_m[i]); end end
        // the video port: column 4 holds the bytes 0, 1, 2
        for (i = 0; i < 2000; i = i + 1) begin
            vv = $urandom; vh = 4 + $urandom % 60; repeat (3) @(negedge clk);
            x = (vh - 4) * 3; if (vq !== {ref_m[x*256 + vv], ref_m[(x+1)*256 + vv], ref_m[(x+2)*256 + vv]}) begin bad = bad + 1; if (bad < 20) $display("  video v %0d h %0d", vv, vh); end
        end
        $display("%s ff_vgg_mem: %0d reads, %0d writes, %0d blits, %0d wrong", bad ? "FAIL" : "PASS", nr, nw, nblit, bad); $finish;
    end
endmodule

// Star Rider's boardset with the original ROMs and a synthetic disc: a plain picture with valid track codes.
//   +fields=N  run length   +from=N +every=N  write field_N.txt   +play=N  coins from field N, then turbo and throttle
//   +quick    start at E008: no screen fill (30 s), no self-test
//   +nocode    leave out the track codes   +steps=N  end after N LED changes
`timescale 1ns/1ps
module sr_boards_tb;
    logic clk = 0, reset = 1; always #41.667 clk = ~clk;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, rd = 0, pd = 0, coin = 8'h00, sw_x = 8'hF0, sw_y = 8'hF0;
    wire [18:0] ra, pa; wire [16:0] frame; wire [2:0] unmute; wire df, da, fs, ls, ce_pix, hs, vs, hb, vb, moving; wire [9:0] px; wire [7:0] py; wire [8:0] line;
    logic [23:0] disc = 0; wire [23:0] rgb; wire signed [15:0] l, r; wire [7:0] led; wire [3:0] nvq; wire nvw; wire [15:0] nf;
`ifdef MERGED
    ld_boards #(.FAST(1), .SPINUP_MS(300)) dut (.star_rider(1'b1), .zoom_b4(1'b0), .pif_addr(), .pif_data(8'h55), .snd_addr(), .snd_rom(8'h55),
`else
    sr_boards #(.FAST(1), .SPINUP_MS(300)) dut (
`endif
        .clk, .reset, .dl_we, .dl_addr, .dl_data, .rom_addr(ra), .rom_data(rd), .prg_addr(pa), .prg_data(pd),
        .sw_coin(coin), .sw_x, .sw_y, .mem_protect(1'b0), .wd_enable(1'b0), .led, .nv_addr(10'd0), .nv_we(1'b0), .nv_din(4'd0), .nv_q(nvq), .nv_written(nvw),
        .frame, .next_frame(nf), .step(), .phase(), .line_start(ls), .line, .moving, .unmute, .disc_field(df), .disc_active(da), .field_start(fs), .disc_px(px), .disc_py(py), .disc_rgb(disc),
        .ce_pix, .ce_pix2(), .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb), .snd_left(l), .snd_right(r));

    logic [7:0] img [0:'h7FFFF]; string dir; integer f, n, i, k, log, o = 0;
    always @(posedge clk) begin rd <= img['h20000 + ra]; pd <= img['h20000 + pa]; end

    //------------------------------------------------------------ the disc: 14 lines of codes in the last rows
    parameter ROW = 226;
    logic [7:0] tc [0:41]; logic [7:0] sum; integer bitn; logic [23:0] cw; logic cl;
    task codes; begin
        for (i = 0; i < 42; i = i + 1) tc[i] = 0;
        for (i = 0; i < 42; i = i + 3) tc[i] = 8'h80;
        {tc[3], tc[4]} = 16'h8000 | 16'd256; tc[5] = 8'h30;             // centre, horizon
        tc[6] = 8'h80; tc[7] = 8'h00; tc[8] = 8'h20; tc[10] = 8'h40; tc[11] = 8'h00;
        sum = 0; for (i = 0; i < 41; i = i + 1) sum = sum + tc[i]; tc[41] = 8'hAA - sum;
        for (i = 1; i < 12; i = i + 1) if (i % 3 != 0) tc[i] = tc[i] ^ 8'h80;     // sent inverted
    end endtask
    always_comb begin
        cw = (py >= ROW && py < ROW + 14) ? {tc[(py - ROW) * 3], tc[(py - ROW) * 3 + 1], tc[(py - ROW) * 3 + 2]} : 24'd0;
        bitn = (px - 40) / 27;
        cl = (px >= 40 && bitn < 24) ? (cw[23 - bitn] ^ ((px - 40) % 27 < 13)) : 1'b0;
    end
    wire strip = py >= ROW && !$test$plusargs("nocode");
    always @(posedge clk) disc <= !da ? 24'd0 : strip ? {24{cl && py < ROW + 14}} : {8'd0, 8'(px >> 3), 8'(frame << 2)};

    //------------------------------------------------------------ log
    integer fields = 0, from = 99999, every = 1, playf = 0, blits = 0; logic vbq = 1, hbq = 1, hq = 1; logic [7:0] ledq = 0; logic [2:0] uq = 0; logic [4:0] cq;
    always @(posedge clk) if (!reset) begin
        hq <= dut.vgg.halt_n; if (hq && !dut.vgg.halt_n) blits = blits + 1;
        ledq <= led; if (led != ledq) $fdisplay(log, "%0d LED %02x", fields, led);
        uq <= unmute; if (unmute != uq) $fdisplay(log, "%0d unmute %b frame %0d", fields, unmute, frame);
        if (dut.player.word) $fdisplay(log, "%0d player %b mode %0d", fields, dut.player.cmd, dut.player.mode);
        if (dut.pif.bus_stb && dut.pif.sel_rom && dut.pif.bus_rnw && dut.pif.bus_a == 16'hF07C) $fdisplay(log, "%0d PIF restarts", fields);
        if (dut.pif.bus_stb && dut.pif.sel_rom && dut.pif.bus_rnw && dut.pif.bus_a == 16'hF3DD) $fdisplay(log, "%0d PIF error %02x", fields, dut.pif.u4.a);
        if (dut.pif.bus_stb && dut.pif.sel_rom && dut.pif.bus_rnw && dut.pif.bus_a == 16'hFBD0) $fdisplay(log, "%0d PIF note %02x", fields, dut.pif.u4.a);
        if (dut.pif.bus_stb && dut.pif.sel_rom && dut.pif.bus_rnw && dut.pif.bus_a == 16'hFC22) $fdisplay(log, "%0d PIF gets %02x", fields, link);
        if (dut.cpu.bus_stb && dut.cpu.bus_rnw && dut.cpu.bus_a == 16'hE008) $fdisplay(log, "%0d main E008", fields);
        if (dut.cpu.bus_stb && !dut.cpu.bus_rnw && dut.cpu.sel_pia1 && dut.cpu.bus_a[1:0] == 2) $fdisplay(log, "%0d sound %02x", fields, dut.cpu.bus_do);
        if (dut.player.jump) $fdisplay(log, "%0d jump %b line %0d df %b", fields, dut.scan_c, line, df);
        vbq <= vb;
        if (vb && !vbq) begin
            if (o != 0) $fclose(o); o = 0; fields = fields + 1; $fflush(log);
            if (playf != 0) begin
                coin[3] = fields >= playf && fields < playf + 6 || fields >= playf + 40 && fields < playf + 46;
                sw_y = {1'b1, !(fields >= playf + 90 && (fields - playf - 90) % 60 < 8), 2'b11, 4'h8};
            end
            if (fields >= from && (fields - from) % every == 0) begin o = $fopen($sformatf("field_%0d.txt", fields), "w"); $fdisplay(o, "frame %0d.%0d mute %b pan %h ex %b", frame, df, unmute, dut.pan, dut.expand); end
        end
        if (ce_pix && o != 0 && !vb) begin
            if (!hb) $fwrite(o, "%06x", rgb); else if (!hbq) $fwrite(o, "\n");
            hbq <= hb;
        end
        if (ls && line == 60) $fdisplay(log, "F %0d frame %0d.%0d vf %b next %0d v %0d codes %h.%h.%h  %h %h cpu %h page %h pif %h", fields, frame, df, dut.vgg.field, nf, dut.vgg.v,
            dut.vgg.with_biphase.biphase.ram[0], dut.vgg.with_biphase.biphase.ram[1], dut.vgg.with_biphase.biphase.ram[2], dut.vgg.with_biphase.biphase.ram[3], dut.vgg.with_biphase.biphase.ram[44],
            dut.cpu.bus_a, dut.page, dut.pif.bus_a);
        if (ls && fields == 20 && line > 9 && line < 30 || ls && fields == 20 && line > 240) $fdisplay(log, "  line %0d py %0d v %0d", line, py, dut.vgg.v);
    end
    wire [7:0] link = dut.link;

    task load(input string name, input integer at, input integer len);
        f = $fopen({dir, name}, "rb"); n = f ? $fread(img, f, at, len) : 0; if (n != len) begin $display("FAIL %s: %0d bytes", name, n); $finish; end $fclose(f);
    endtask
    integer limit = 60, up[0:9], lo[0:8]; string nv;
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = "roms/starrider/extracted/";
        if ($value$plusargs("fields=%d", limit)) ; if ($value$plusargs("from=%d", from)) ; if ($value$plusargs("every=%d", every)) ; if ($value$plusargs("play=%d", playf)) ;
        log = $fopen("log.txt", "w"); codes;
        for (i = 0; i < 'h80000; i = i + 1) img[i] = 8'hFF;
        load("CPU35U52.bin", 'h04000, 8192); load("SRPRU74.BIN", 'h06000, 512); load("SRPRU10.BIN", 'h06400, 1024); load("SRPRU11.BIN", 'h06800, 1024);
        load("PIF26U3.bin", 'h08000, 4096); load("SND27U11.bin", 'h1A000, 8192);
        load("ROM1U4.bin", 'h20000, 16384); load("ROM2U19.bin", 'h24000, 16384); load("ROM3U5.bin", 'h28000, 16384); load("ROM4U20.bin", 'h2C000, 16384);
        load("ROM5U6.bin", 'h30000, 16384); load("ROM6U21.bin", 'h34000, 16384); load("ROM7U7.bin", 'h38000, 16384); load("ROM8U22.bin", 'h3C000, 16384);
        load("ROM9U8.bin", 'h40000, 16384); load("ROM10U23.bin", 'h44000, 16384); load("ROM11U9.bin", 'h48000, 16384); load("ROM12U24.bin", 'h4C000, 16384);
        load("ROM13U10.bin", 'h50000, 16384); load("ROM14U25.bin", 'h54000, 16384); load("ROM15U11.bin", 'h58000, 16384); load("ROM16U26.bin", 'h5C000, 16384);
        load("ROM17U12.bin", 'h60000, 16384); load("ROM18U27.bin", 'h64000, 16384); load("ROM19U13.bin", 'h68000, 16384); load("ROM25U46.bin", 'h6C000, 8192);
        load("CPU34U45.bin", 'h6E000, 8192); load("CPU30U8.bin", 'h70000, 16384); load("CPU32U26.bin", 'h74000, 16384); load("CPU31U15.bin", 'h78000, 16384);
        for (i = 0; i < 1024; i = i + 1) dut.cpu.u9.mem[i] = 0;
        if ($test$plusargs("quick")) begin
            {img['h04006], img['h04007]} = 16'hE008; img['h08AA4] = 8'h02; img['h08006] = img['h08006] + 8'h08; img['h085C6] = 8'h01; img['h08007] = img['h08007] + 8'h18;     // and 3 quiet windows of the lamp, not 10
            for (i = 0; i < 16384; i = i + 1) begin
                dut.vgg.mem.bank[0].nib[0].ram.mem[i] = 0; dut.vgg.mem.bank[1].nib[0].ram.mem[i] = 0; dut.vgg.mem.bank[2].nib[0].ram.mem[i] = 0;
                dut.vgg.mem.bank[0].nib[1].ram.mem[i] = 0; dut.vgg.mem.bank[1].nib[1].ram.mem[i] = 0; dut.vgg.mem.bank[2].nib[1].ram.mem[i] = 0;
                if (i < 8192) dut.cpu.u51_u44_u36_u25.mem[i] = 0; if (i < 2048) dut.cpu.u14.mem[i] = 0; end
        end
        if ($value$plusargs("nvram=%s", nv)) $readmemh(nv, dut.cpu.u9.mem);
        for (i = 'h4000; i < 'h1C000; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = i[18:0]; dl_data = img[i]; end
        @(negedge clk); dl_we = 0; repeat (100) @(negedge clk); reset = 0;
        while (fields < limit) @(posedge clk);
        $writememh("nvram_out.hex", dut.cpu.u9.mem);
        $display("  %0d fields, %0d blits, frame %0d", fields, blits, frame); $display("PASS sr_boards"); $finish;
    end
endmodule

// The complete boardset with the original ROMs, the player's own program and disc pictures.
//   +fields=N     run length             +nvram=F   settings; without it the setup menu comes up
//   +disc=DIR     raw fields NNNNN_f.rgb (disc_fields.py); a missing field is a dark green ramp
//   +from=N +every=N   write field_N.txt: 3 bytes per pixel in hex, one text line per scan line
//   +menu         stop at the setup menu's first question and write that field
//   +quick        shorten the opening GAME OVER page   +play=N   two coins from field N, then the trigger; +sx=H stick X (Gray, hex)
//   +attract      check the frames shown in scene 1
`timescale 1ns/1ps
module boards_tb;
    logic clk = 0, reset = 1; always #41.667 clk = ~clk;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, rd = 0, sw_x, sw_y; logic trig = 0;
    logic [7:0] coin = 0; integer playf = 0;
    logic [5:0] gx = 6'h30, gy = 6'h30;                                 // Gray code of 32
    wire [17:0] ra; wire [16:0] frame; wire [2:0] unmute; wire df, da, fs, ce_pix, hs, vs, hb, vb, moving; wire [9:0] px; wire [7:0] py;
    logic [23:0] disc = 0; wire [23:0] rgb; wire signed [15:0] l, r; wire [7:0] led; wire [3:0] nvq; wire nvw;
    assign sw_x = {1'b1, ~trig, gx}; assign sw_y = {2'b11, gy};
`ifdef MERGED                                                           // the same bench for ld_boards, whose ROMs are all outside
    wire [18:0] ra19, pga, pfa, sna; logic [7:0] pgd = 0, pfd = 0, snd = 0; assign ra = ra19[17:0];
    ld_boards #(.FAST(1)) dut (.star_rider(1'b0), .prg_addr(pga), .prg_data(pgd), .pif_addr(pfa), .pif_data(pfd), .snd_addr(sna), .snd_rom(snd), .rom_addr(ra19),
`else
    ff_boards #(.FAST(1)) dut (.rom_addr(ra),
`endif
        .clk, .reset, .zoom_b4(1'b0), .dl_we, .dl_addr, .dl_data, .rom_data(rd), .sw_coin(coin), .sw_x, .sw_y, .mem_protect(1'b0),
        .wd_enable(1'b0), .led, .nv_addr(10'd0), .nv_we(1'b0), .nv_din(4'd0), .nv_q(nvq), .nv_written(nvw), .frame, .moving, .unmute, .disc_field(df),
        .disc_active(da), .field_start(fs), .disc_px(px), .disc_py(py), .disc_rgb(disc), .ce_pix, .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb), .snd_left(l), .snd_right(r));

    logic [7:0] img [0:'h7FFFF], pic [0:518399]; logic have = 0; integer pf, n, i, f, o = 0, au, log; string dir, disc_dir, s;
`ifdef MERGED
    always @(posedge clk) begin pgd <= img[pga - 'h40001]; pfd <= img[pfa - 'h44002 + 'h8000]; snd <= img[sna - 'h48003 + 'hC000]; end
`endif
    always @(posedge clk) rd <= img['h20000 + ra];
    always @(posedge clk) disc <= !da ? 24'd0 : have ? {pic[(py * 720 + px) * 3], pic[(py * 720 + px) * 3 + 1], pic[(py * 720 + px) * 3 + 2]} : {8'd0, 8'(px >> 3), 8'd0};

    //------------------------------------------------------------ pictures
    integer fields = 0, from = 9999, every = 1, blits = 0; logic vbq = 1, hbq = 1, hq = 1;
    always @(posedge clk) begin
        hq <= dut.vgg.halt_n; if (hq && !dut.vgg.halt_n) blits = blits + 1;
        vbq <= vb;
        if (vb && !vbq) begin
            if (o != 0) $fclose(o); o = 0; fields = fields + 1;
            if (playf != 0) begin
                coin = (fields >= playf && fields < playf + 4 || fields >= playf + 30 && fields < playf + 34) ? 8'h08 : 8'h00;
                trig = fields >= playf + 44 && (fields - playf - 44) % 40 < 4;
            end
            if (fields >= from && (fields - from) % every == 0) begin o = $fopen($sformatf("field_%0d.txt", fields), "w"); $fdisplay(o, "frame %0d.%0d mute %b pan %h ex %b", frame, df, unmute, dut.pan, dut.expand); end
        end
        if (ce_pix && o != 0 && !vb) begin
            if (!hb) $fwrite(o, "%06x", rgb); else if (!hbq) $fwrite(o, "\n");
            hbq <= hb;
        end
    end
    always @(posedge clk) if (dut.line_start && dut.line == 14) begin       // the player has settled on the next frame
        pf = 0; if (disc_dir != "" && o != 0) pf = $fopen($sformatf("%s/%0d%0d%0d%0d%0d_%0d.rgb", disc_dir, frame / 10000, frame / 1000 % 10, frame / 100 % 10, frame / 10 % 10, frame % 10, df), "rb");
        have = pf != 0; if (disc_dir != "" && o != 0 && !have) $display("  no picture for %0d.%0d", frame, df); if (have) begin n = $fread(pic, pf); $fclose(pf); end
    end
    integer good = 0, wrong = 0, at = 0; wire [16:0] want = at < 24 ? 17'(1811 + at / 2) : 17'(1833 + (at - 24) / 2);
    always @(posedge clk) if (dut.line_start && dut.line == 10) begin
        $fdisplay(log, "F %0d frame %0d.%0d unmute %b next %0d main %h pif %h exoff %b irq %b dav %b dak %b", fields, frame, df, unmute, dut.next_frame, dut.cpu.bus_a, dut.pif.bus_a, dut.vgg.exp_off, dut.cpu.irq_n, dut.vp_dav, dut.vp_dak); $fflush(log);
        if (at < 28) begin
            if (at == 0) begin if (df && frame == 1811 && unmute[0]) begin at = 1; good = 1; end end
            else begin if (frame == want) good = good + 1; else wrong = wrong + 1; at = at + 1; end
        end
    end
    always @(posedge clk) if (dut.cpu.bus_stb && !dut.cpu.bus_rnw && dut.cpu.sel_pia1 && dut.cpu.bus_a[1:0] == 2) $fdisplay(log, "sound %0d %02x", fields, dut.cpu.bus_do);
    always #20833.333 if ($test$plusargs("audio") && !reset) $fdisplay(au, "%0d %0d", l, r);

    task load(input string name, input integer at, input integer len);
        f = $fopen({dir, name}, "rb"); n = f ? $fread(img, f, at, len) : 0; if (n != len) begin $display("FAIL %s: %0d bytes", name, n); $finish; end $fclose(f);
    endtask
    integer limit = 60, waits = 0, prompts = 0, stop = 0;
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = "roms/ffr_conv/extracted/"; if (!$value$plusargs("disc=%s", disc_dir)) disc_dir = "";
        if ($value$plusargs("fields=%d", limit)) ; if ($value$plusargs("from=%d", from)) ; if ($value$plusargs("every=%d", every)) ;
        log = $fopen("log.txt", "w"); au = $fopen("audio.txt", "w");
        for (i = 0; i < 'h80000; i = i + 1) img[i] = 8'hFF;
        load("FFCPUU08.BIN", 'h00000, 16384); load("FFCPUU52.BIN", 'h04000, 8192); load("../../starrider/extracted/SRPRU74.BIN", 'h06000, 512);
        load("../../starrider/extracted/SRPRU10.BIN", 'h06400, 1024); load("../../starrider/extracted/SRPRU11.BIN", 'h06800, 1024); load("FFPIFU03.BIN", 'h08000, 16384);
        load("FFSNDU08.BIN", 'h0C000, 16384); load("FFSNDU09.BIN", 'h10000, 16384); load("FFSNDU10.BIN", 'h14000, 16384); load("FFSNDU11.BIN", 'h18000, 16384);
        load("../../at-6-1_a.bin", 'h1C000, 2048);
        load("FFROMU04.BIN", 'h20000, 16384); load("FFROMU05.BIN", 'h28000, 16384); load("FFROMU20.BIN", 'h2C000, 16384); load("FFROMU06.BIN", 'h30000, 16384);
        load("FFROMU21.BIN", 'h34000, 16384); load("FFROMU07.BIN", 'h38000, 16384); load("FFROMU22.BIN", 'h3C000, 16384); load("FFROMU08.BIN", 'h40000, 16384);
        load("FFROMU23.BIN", 'h44000, 16384); load("FFROMU09.BIN", 'h48000, 16384); load("FFROMU24.BIN", 'h4C000, 16384); load("FFROMU10.BIN", 'h50000, 16384);
        load("FFROMU25.BIN", 'h54000, 16384); load("FFROMU15.BIN", 'h58000, 16384); load("FFROMU30.BIN", 'h5C000, 16384);
        if (!$test$plusargs("real")) begin                      // +real: the ROMs as they are
        img['h04EE9] = 8'h21; img['h04EEC] = 8'h21;             // setup menu's 2 s key delay
        img['h0BF86] = 8'h01;                                   // PIF's 0.5 s start-up delay
        end
        if ($test$plusargs("quick")) begin img['h0011B] = 8'h02; img['h0012C] = 8'h02; end
        if ($value$plusargs("play=%d", playf)) ; if ($value$plusargs("sx=%h", gx)) ;
        for (i = 0; i < 1024; i = i + 1) dut.cpu.u9.mem[i] = 0;
        if ($value$plusargs("nvram=%s", s)) $readmemh(s, dut.cpu.u9.mem);
        for (i = 0; i < 'h20000; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = i[18:0]; dl_data = img[i]; end
        @(negedge clk); dl_we = 0; repeat (100) @(negedge clk); reset = 0;
        while (fields < limit && stop == 0) begin
            @(posedge clk); #1;
            if (dut.cpu.bus_stb && dut.cpu.bus_rnw) case (dut.cpu.bus_a)
                16'hEEC2: if (!$test$plusargs("menu")) begin waits = waits + 1; if (waits == 40) begin prompts = prompts + 1; trig = 1; end end
                          else if (prompts == 0) begin prompts = 1; from = fields + 3; limit = fields + 5; end
                16'hEEEE: begin trig = 0; waits = 0; end
                16'hFF1F: begin $display("FAIL halt loop FF1F in field %0d", fields); stop = 1; end
                default: ;
            endcase
        end
        $display("  %0d fields, %0d blits, scene 1: %0d right, %0d wrong", fields, blits, good, wrong);
        if (stop != 0 || $test$plusargs("attract") && (good != 28 || wrong != 0) || $test$plusargs("menu") && prompts != 1) $display("FAIL boards"); else $display("PASS boards");
        $finish;
    end
endmodule

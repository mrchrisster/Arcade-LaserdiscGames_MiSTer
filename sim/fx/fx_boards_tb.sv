// The complete boardset with the real ROMs. Writes pictures (one PPM per frame of two fields), a log of player
// commands, sound writes and resets. +fields=N, +from=N first picture, +log
`timescale 1ns/1ps
module fx_boards_tb;
    logic clk = 0, reset = 1; always #13.888 clk = ~clk;
    logic dl_we = 0; logic [18:0] dl_a = 0; logic [7:0] dl_d = 0;
    logic [7:0] rdin0 = 8'hFF, opt0 = 0, opt1 = 0; logic coin_l = 1, coin_r = 1;
    wire [16:0] frame; wire ls, mv, df, da, fs; wire [8:0] ln; wire [2:0] um; wire [9:0] px; wire [7:0] py;
    wire ce, hs, vs, hb, vb, fld; wire [23:0] rgb; wire signed [15:0] sl, sr; wire [3:0] led; wire [7:0] nvq; wire nvs; wire [1:0] cc;
    // a test picture: 8 grey bars with a vertical ramp
    wire [23:0] disc = {3{px[9:7], 5'd0} } ^ {16'd0, py};
    fx_boards #(.FAST(1), .WD_SHIFT(4)) dut (.clk, .reset, .dl_we, .dl_addr(dl_a), .dl_data(dl_d), .rdin0, .opt0, .opt1, .coin_l, .coin_r, .coin_aux(1'b1), .pitch(8'h80), .roll(8'h80),
        .led, .coin_cnt(cc), .nv_addr(8'd0), .nv_we(1'b0), .nv_din(8'd0), .nv_q(nvq), .nv_stored(nvs), .frame, .line_start(ls), .line(ln), .moving(mv), .unmute(um), .disc_field(df), .disc_active(da), .field_start(fs),
        .disc_px(px), .disc_py(py), .disc_rgb(disc), .dsk_l(16'sd0), .dsk_r(16'sd0), .ce_pix(ce), .rgb, .hsync(hs), .vsync(vs), .hblank(hb), .vblank(vb), .field(fld), .snd_left(sl), .snd_right(sr));
    logic [7:0] rom [0:'h47FFF]; string f; integer fd, n, nf = 0, fields, from, test = 0; logic log;
    // pictures
    logic [23:0] pic [0:480*756-1]; integer x = 0, y = 0; logic hbq = 1, vbq = 1, vsq = 0; logic fq = 0;
    always @(posedge clk) if (ce) begin
        hbq <= hb; vbq <= vb; vsq <= vs;
        if (!hb && !vb && y < 240 && x < 756) pic[(y * 2 + fld) * 756 + x] <= rgb;
        if (hb) x <= 0; else x <= x + 1;
        if (vb) y <= 0; else if (hb && !hbq) y <= y + 1;
        if (vb && !vbq) begin nf = nf + 1; $display("field %0d (1V=%0d) lines %0d lock %0d reset %0d frame %0d mute %b t=%0t pc %04x", nf, fld, y, dut.lock, dut.main.rst, frame, um, $time, dut.main.bus_a); $fflush;
            if (nf >= from && nf[0]) begin fd = $fopen($sformatf("f%04d.ppm", nf), "wb"); $fwrite(fd, "P6\n756 480\n255\n"); for (int k = 0; k < 480*756; k++) $fwrite(fd, "%c%c%c", pic[k][23:16], pic[k][15:8], pic[k][7:0]); $fclose(fd); end
            if (nf >= fields) begin $display("PASS ran"); $finish; end end
    end
    // log
    logic rq = 1; always @(posedge clk) rq <= dut.main.rst;
    integer sc = 0, es = 0; always @(posedge clk) begin
        if (dut.main.rst && !rq) $display("RESET at %0t", $time);
        if (log) begin
            if (dut.dsk_wr) $display("%0d.%0d dsk <= %02x frame %0d", nf, ln, dut.dsk_do, frame);
            if (dut.dsk_rd) $display("%0d.%0d dsk => %02x", nf, ln, dut.dsk_di);
            if (dut.snd_wr) $display("%0d.%0d snd <= %02x", nf, ln, dut.bus_do);
            if (dut.snd_rd) $display("%0d.%0d snd => %02x", nf, ln, dut.snd_di);
            if (dut.main.lat0) $display("%0d.%0d latch0.%0d = %b", nf, ln, dut.bus_a[2:0], dut.bus_do[7]);
        end end
    // +trace: the address of every instruction, to compare with MAME (compare.py)
    integer tm = 0, ts = 0; logic trace = 0; logic sr_q = 1;
    always @(posedge clk) if (trace) begin
        if (dut.ce_e && dut.main.cpu.CpuState == 7'd4 && !dut.main.rst) begin $fwrite(tm, "%04X\n", dut.main.cpu.pc); if (tm_n % 5000 == 0) begin $fflush(tm); $fflush(ts); end tm_n = tm_n + 1; end
        if (dut.ce_q && dut.sound.cpu.sync && !dut.snd_reset) $fwrite(ts, "%04X\n", dut.sound.a);
    end
    integer tm_n = 0;
    integer af; always @(posedge clk) if (af != 0 && dut.sound.ce_f && !reset) begin sc = sc + 1; if (sc % 5 == 0) $fwrite(af, "%c%c%c%c", sl[7:0], sl[15:8], sr[7:0], sr[15:8]); end
    initial begin
        if (!$value$plusargs("fields=%d", fields)) fields = 20; if (!$value$plusargs("from=%d", from)) from = 0; log = $test$plusargs("log"); if ($test$plusargs("trace")) begin tm = $fopen("main.tr", "w"); ts = $fopen("audio.tr", "w"); trace = 1; end
        if ($test$plusargs("test")) rdin0[2] = 0;
        if (!$value$plusargs("rom=%s", f)) f = "fx.bin"; af = $fopen("snd.raw", "wb");
        fd = $fopen(f, "rb"); n = $fread(rom, fd); $fclose(fd); if (n != 'h48000) begin $display("FAIL rom %0d", n); $finish; end
        // straight into the memories: loading through the port has its own check in rom_tb
        for (int k = 0; k < 'h4000; k++) begin
            dut.main.r8bc.mem[k] = rom[k]; dut.main.r7bc.mem[k] = rom['h4000 + k]; dut.main.r6bc.mem[k] = rom['h8000 + k]; dut.main.r8a.mem[k] = rom['hC000 + k]; dut.main.r4a.mem[k] = rom['h10000 + k];
            if (k < 'h2000) begin dut.main.r3a.mem[k] = rom['h14000 + k]; dut.r6p.mem[k] = rom['h16000 + k]; dut.sound.r4m.mem[k] = rom['h18000 + k]; end
            dut.sound.r4n.mem[k] = rom['h1C000 + k]; end
        for (int k = 0; k < 'h8000; k++) begin dut.planes[0].rom.mem[k] = rom['h20000 + k]; dut.planes[1].rom.mem[k] = rom['h28000 + k]; dut.planes[2].rom.mem[k] = rom['h30000 + k]; dut.planes[3].rom.mem[k] = rom['h38000 + k]; dut.planes[4].rom.mem[k] = rom['h40000 + k]; end
        for (int k = 0; k < 2048; k++) begin @(negedge clk); dl_we = 1; dl_a = 19'('h1A000 + k); dl_d = rom['h1A000 + k]; end
        @(negedge clk); dl_we = 0; repeat (600) @(negedge clk); reset = 0;
    end
endmodule

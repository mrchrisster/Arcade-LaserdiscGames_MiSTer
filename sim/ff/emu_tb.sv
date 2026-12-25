// The MiSTer top level: ROMs and settings arrive as 16-bit words and land in the right RAMs, reset is held until then,
// settings are saved, mouse and buttons reach the switches, the operator menu holds both coin switches, the CPU starts, video runs.
//   +image=FILE  index 0 as the .mra builds it (make_mra.py)
`timescale 1ns/1ps
module emu_tb;
    logic osd = 0, rst = 0; wire [45:0] bus; wire [12:0] arx, ary; wire hs, vs, de, ce, cv, f1; wire [7:0] r, g, b;
    emu dut (.CLK_50M(1'b0), .RESET(rst), .HPS_BUS(bus), .OSD_STATUS(osd), .VIDEO_ARX(arx), .VIDEO_ARY(ary), .VGA_HS(hs), .VGA_VS(vs), .VGA_DE(de), .VGA_F1(f1),
             .CE_PIXEL(ce), .CLK_VIDEO(cv), .VGA_R(r), .VGA_G(g), .VGA_B(b), .DDRAM_BUSY(1'b0), .DDRAM_DOUT(64'd0), .DDRAM_DOUT_READY(1'b0));
    wire clk = dut.clk;
    logic [7:0] img [0:'h5FFFF], set [0:1023], sav [0:1023], up [0:1023]; string name; integer f, n, i, bad = 0, checks = 0, saves = 0, lines = 0, fields = 0, wide = 0, w = 0, early = 0;
    task ok(input string what, input logic good); begin checks = checks + 1; if (!good) begin bad = bad + 1; if (bad < 20) $display("  wrong: %s", what); end end endtask
    task word(input [26:0] a, input [15:0] d); begin
        @(negedge clk); dut.hps_io.ioctl_addr = a; dut.hps_io.ioctl_dout = d; dut.hps_io.ioctl_wr = 1; @(negedge clk); dut.hps_io.ioctl_wr = 0; repeat (3) @(negedge clk);
    end endtask
    task start(input [15:0] ix); begin @(negedge clk); dut.hps_io.ioctl_index = ix; dut.hps_io.ioctl_download = 1; repeat (4) @(negedge clk); end endtask
    task stop; begin repeat (4) @(negedge clk); dut.hps_io.ioctl_download = 0; repeat (20) @(negedge clk); end endtask
    integer since = 0, gap = 0, shift0 = 0, shift1 = 0;   // clks between line pulses, and from a line pulse to vertical sync per field
    logic loading = 1, vq = 0, hq = 0, dq = 0;
    always @(posedge clk) begin
        if (loading && !dut.reset) early = early + 1;
        if (dut.save_req) saves = saves + 1;
        vq <= vs; hq <= hs; since = since + 1; if (vs && !vq) begin fields = fields + 1; if (f1) shift1 = since; else shift0 = since; end
        if (hs && !hq) begin lines = lines + 1; if (fields > 1 && (since < 5070 || since > 5100)) gap = gap + 1; since = 0; end
        if (ce) begin dq <= de; if (de) w = w + 1; else if (dq) begin if (w > wide) wide = w; w = 0; end end
    end
    integer fetched = 0;
    always @(posedge clk) if (!dut.reset && dut.boards.cpu.bus_stb && dut.boards.cpu.bus_rnw) fetched = fetched + 1;
    initial begin
        if (!$value$plusargs("image=%s", name)) name = "index0.bin";
        f = $fopen(name, "rb"); n = $fread(img, f); $fclose(f); ok("image size", n == 'h60000);
        for (i = 0; i < 1024; i = i + 1) begin set[i] = 8'hA0 | ((i * 7) & 15); sav[i] = 8'hA0 | ((i * 5 + 3) & 15); end
        #1000 start(16'd3); for (i = 0; i < 1024; i = i + 2) word(i[26:0], {set[i+1], set[i]}); stop;
        for (i = 0; i < 1024; i = i + 1) ok("factory settings", dut.boards.cpu.u9.mem[i] === set[i][3:0]);
        start(16'd4); for (i = 0; i < 1024; i = i + 2) word(i[26:0], 16'hFFFF); stop;          // a damaged file must not get in
        for (i = 0; i < 1024; i = i + 1) ok("bad file kept out", dut.boards.cpu.u9.mem[i] === set[i][3:0]);
        start(16'd4); for (i = 0; i < 1024; i = i + 2) word(i[26:0], {sav[i+1], sav[i]}); stop;
        for (i = 0; i < 1024; i = i + 1) ok("saved settings", dut.boards.cpu.u9.mem[i] === sav[i][3:0]);
        start(16'd0); for (i = 0; i < 'h60000; i = i + 2) word(i[26:0], {img[i+1], img[i]}); loading = 0; stop;
        ok("reset held while loading", early == 0);
        for (i = 0; i < 'h4000; i = i + 1) begin
            ok("CPU U8", dut.boards.cpu.rom_u8.u8.mem[i] === img[i]); ok("PIF U3", dut.boards.pif.u3.mem[i] === img['h8000 + i]);
            ok("sound U8", dut.boards.sound.all_roms.rom[0].u8_u9_u10.mem[i] === img['hC000 + i]); ok("sound U10", dut.boards.sound.all_roms.rom[2].u8_u9_u10.mem[i] === img['h14000 + i]);
        end
        for (i = 0; i < 'h2000; i = i + 1) begin ok("CPU U52", dut.boards.cpu.u52.mem[i] === img['h4000 + i]); ok("sound U11", dut.boards.sound.u11.mem[i] === img['h1A000 + i]); end
        for (i = 0; i < 'h400; i = i + 1) begin ok("PROM U10", dut.boards.vgg.mem.u10.mem[i] === img['h6400 + i]); ok("PROM U11", dut.boards.vgg.mem.u11.mem[i] === img['h6800 + i]); end
        for (i = 0; i < 'h200; i = i + 1) ok("PROM U74", dut.boards.vgg.mem.u74.mem[i] === img['h6000 + i]);
        for (i = 0; i < 'h800; i = i + 1) ok("player ROM", dut.boards.player.rom.mem[i] === img['h1C000 + i]);
        for (i = 0; i < 'h1000; i = i + 1) begin                                                  // samples, read the way the blitter does
            force dut.rom_addr = 18'(i * 31 + (i[0] ? 'h38000 : 0)); repeat (9) @(negedge clk);
            ok("image ROM", dut.rom_data === (dut.rom_addr[17:14] == 1 ? 8'hFF : img['h20000 + dut.rom_addr])); end
        release dut.rom_addr;
        // save: the game writes, the OSD opens, the file is read back
        ok("no save yet", saves == 0); force dut.boards.nv_written = 1; @(negedge clk); release dut.boards.nv_written; @(negedge clk); osd = 1; repeat (4) @(negedge clk); osd = 0;
        repeat (4) @(negedge clk); osd = 1; repeat (4) @(negedge clk); ok("one save request", saves == 1);
        dut.hps_io.ioctl_index = 4; dut.hps_io.ioctl_upload = 1;
        for (i = 0; i < 1024; i = i + 2) begin dut.hps_io.ioctl_addr = i[26:0]; repeat (34) @(negedge clk); {up[i+1], up[i]} = dut.ioctl_din; end dut.hps_io.ioctl_upload = 0; osd = 0;
        for (i = 0; i < 1024; i = i + 1) ok("save file", up[i] === {4'hA, dut.boards.cpu.u9.mem[i]});
        wait (!dut.reset); @(negedge clk);
        // controls
        ok("idle switches", dut.sw_coin === 8'h00 && dut.fire === 0); ok("sight in the middle", dut.gun_x === 6'h30 && dut.gun_y === 6'h30);
        dut.hps_io.ps2_mouse = {1'b1, 8'd0, 8'd160, 8'b0000_1001}; repeat (6) @(negedge clk); ok("mouse moves right", dut.gun_x === (6'd42 ^ 6'd21)); ok("mouse fires", dut.boards.sw_x[6] === 0);
        dut.hps_io.ps2_mouse = {1'b0, 24'h000008}; dut.hps_io.ps2_key = {1'b1, 1'b1, 9'h02E}; repeat (6) @(negedge clk); ok("coin key", dut.sw_coin === 8'h08); ok("fire released", dut.boards.sw_x[6] === 1);
        dut.hps_io.ps2_key = {1'b0, 1'b0, 9'h02E}; repeat (6) @(negedge clk); ok("coin key up", dut.sw_coin === 8'h00);
        fetched = 0; fields = 0; lines = 0; wait (fields == 2); lines = 0; wait (fields == 4);
        ok("CPU runs", fetched > 10000); ok("lines per two fields", lines >= 524 && lines <= 526); ok("even line pulses", gap == 0);
        ok("half line between the fields", (shift1 - shift0 > 2500 && shift1 - shift0 < 2580) || (shift0 - shift1 > 2500 && shift0 - shift1 < 2580)); $display("  vertical sync %0d and %0d clks after a line pulse", shift0, shift1); $display("  %0d bus reads in 4 fields, %0d lines in 2 fields, %0d pixels wide", fetched, lines, wide);
        dut.hps_io.status[18] = 1; repeat (10) @(negedge clk); ok("menu resets", dut.rst_t == 16'hFFFF); dut.hps_io.status[18] = 0; repeat (70000) @(negedge clk);
        ok("coin switches held for the menu", dut.sw_coin === 8'h28 && !dut.reset);
        $display("%s emu: %0d checks, %0d wrong", bad ? "FAIL" : "PASS", checks, bad); $finish;
    end
endmodule

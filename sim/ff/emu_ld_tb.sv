// The top level with both games: the ROMs decide the game, every ROM is read back (a sample of its bytes) through the port the boards use,
// also when one game is loaded over the other. Then switches, menu lines, settings, CPU and video, as in emu_tb.
//   +part=1 Star Rider over Freedom Fighter, its controls   +part=2 Freedom Fighter over Star Rider, save file, its controls   +part=3 Freedom Fighter alone, CPU and video
//   +ff=FILE +sr=FILE  index 0 of each game (make_mra.py)
`timescale 1ns/1ps
module emu_ld_tb;
    logic osd = 0, rst = 0; wire [45:0] bus; wire [12:0] arx, ary; wire hs, vs, de, ce, cv, f1; wire [7:0] r, g, b;
    emu dut (.CLK_50M(1'b0), .RESET(rst), .HPS_BUS(bus), .OSD_STATUS(osd), .VIDEO_ARX(arx), .VIDEO_ARY(ary), .VGA_HS(hs), .VGA_VS(vs), .VGA_DE(de), .VGA_F1(f1),
             .CE_PIXEL(ce), .CLK_VIDEO(cv), .VGA_R(r), .VGA_G(g), .VGA_B(b), .DDRAM_BUSY(1'b0), .DDRAM_DOUT(64'd0), .DDRAM_DOUT_READY(1'b0));
    wire clk = dut.clk;
    logic [7:0] img [0:'h7C003], set [0:1023], sav [0:1023], up [0:1023]; string name; integer f, n, i, bad = 0, checks = 0, saves = 0, lines = 0, fields = 0, wide = 0, w = 0, early = 0;
    task ok(input string what, input logic good); begin checks = checks + 1; if (!good) begin bad = bad + 1; if (bad < 20) $display("  wrong: %s", what); end end endtask
    task word(input [26:0] a, input [15:0] d); begin
        @(negedge clk); dut.hps_io.ioctl_addr = a; dut.hps_io.ioctl_dout = d; dut.hps_io.ioctl_wr = 1; @(negedge clk); dut.hps_io.ioctl_wr = 0; repeat (3) @(negedge clk);
    end endtask
    task start(input [15:0] ix); begin @(negedge clk); dut.hps_io.ioctl_index = ix; dut.hps_io.ioctl_download = 1; repeat (4) @(negedge clk); end endtask
    initial if ($test$plusargs("progress")) forever #1000000 $display("  at %0t ps", $time);
    task stop; begin repeat (4) @(negedge clk); dut.hps_io.ioctl_download = 0; repeat (20) @(negedge clk); end endtask
    integer since = 0, gap = 0, shift0 = 0, shift1 = 0;   // clks between line pulses, and from a line pulse to vertical sync per field
    logic vq = 0, hq = 0, dq = 0; integer held = 0;          // clks since a download began; the core has four to go into reset
    always @(posedge clk) begin
        held = dut.hps_io.ioctl_download ? held + 1 : 0; if (held > 4 && !dut.reset) early = early + 1;
        if (dut.save_req) saves = saves + 1;
        vq <= vs; hq <= hs; since = since + 1; if (vs && !vq) begin fields = fields + 1; if (f1) shift1 = since; else shift0 = since; end
        if (hs && !hq) begin lines = lines + 1; if (fields > 1 && (since < 5070 || since > 5100)) gap = gap + 1; since = 0; end
        if (ce) begin dq <= de; if (de) w = w + 1; else if (dq) begin if (w > wide) wide = w; w = 0; end end
    end
    integer fetched = 0;
    always @(posedge clk) if (!dut.reset && dut.boards.cpu.bus_stb && dut.boards.cpu.bus_rnw) fetched = fetched + 1;
    // read a store address through one of the four ports
    logic [7:0] got; logic [18:0] a;
    task rd4(input integer port, input [18:0] ad);
        case (port) 0: force dut.rom_addr = ad; 1: force dut.prg_addr = ad; 2: force dut.pif_addr = ad; default: force dut.snd_addr = ad; endcase
        repeat (13) @(negedge clk); case (port) 0: got = dut.rom_data; 1: got = dut.prg_data; 2: got = dut.pif_data; default: got = dut.snd_rom; endcase
    endtask
    task free; begin release dut.rom_addr; release dut.prg_addr; release dut.pif_addr; release dut.snd_addr; end endtask
    task game(input string g, input integer size); begin
        if (!$value$plusargs({g, "=%s"}, name)) name = {g, ".bin"};
        f = $fopen(name, "rb"); n = $fread(img, f); $fclose(f); ok("image size", n == size);
        start(16'd0); for (i = 0; i < size; i = i + 2) word(i[26:0], {img[i+1], img[i]}); stop; ok("which game", dut.star_rider === (g == "sr"));
        for (i = 0; i < 'h2000; i = i + 1) begin ok("CPU U52", dut.boards.cpu.u52.mem[i] === img['h4000 + i]); ok("sound U11", dut.boards.sound.u11.mem[i] === img['h1A000 + i]); end
        for (i = 0; i < 'h400; i = i + 1) begin ok("PROM U10", dut.boards.vgg.mem.u10.mem[i] === img['h6400 + i]); ok("PROM U11", dut.boards.vgg.mem.u11.mem[i] === img['h6800 + i]); end
        for (i = 0; i < 'h200; i = i + 1) ok("PROM U74", dut.boards.vgg.mem.u74.mem[i] === img['h6000 + i]);
    end endtask
    task fighter_roms; begin rst = 1;           // the forced addresses must not reach a running CPU
        for (i = 0; i < 'h800; i = i + 1) ok("player ROM", dut.boards.player_ff.rom.mem[i] === img['h1C000 + i]);
        for (i = 0; i < 'h40000; i = i + 13) begin                  // all four at once, so every port is also tested with the others busy
            force dut.prg_addr = 19'h40001 + 19'(i % 'h4000); force dut.pif_addr = 19'h44002 + 19'(i % 'h4000); force dut.snd_addr = 19'h48003 + 19'(i % 'hC000);
            rd4(0, i[18:0]); ok("image ROM", got === img['h20000 + i]);
            if (i < 'h4000) begin ok("CPU U8", dut.prg_data === img[i]); ok("PIF U3", dut.pif_data === img['h8000 + i]); end
            if (i < 'hC000) ok("sound U8-U10", dut.snd_rom === img['hC000 + i]);
        end free; rst = 0;
    end endtask
    task star_roms; begin
        for (i = 0; i < 'h1000; i = i + 1) ok("PIF U3", dut.boards.pif.u3.mem[i] === img['h8000 + i]);
        for (i = 0; i < 'h5C000; i = i + 29) begin force dut.prg_addr = 19'('h5BFFF - i); rd4(0, i[18:0]); ok("image ROM", got === img['h20000 + i]); ok("program ROM", dut.prg_data === img['h7BFFF - i]); end free;
    end endtask
    integer part = 0;
    initial begin
        if (!$value$plusargs("part=%d", part)) part = 1;
        for (i = 0; i < 1024; i = i + 1) begin set[i] = 8'hA0 | ((i * 7) & 15); sav[i] = 8'hA0 | ((i * 5 + 3) & 15); end
        #1000 start(16'd3); for (i = 0; i < 1024; i = i + 2) word(i[26:0], {set[i+1], set[i]}); stop;
        for (i = 0; i < 1024; i = i + 1) ok("factory settings", dut.boards.cpu.u9.mem[i] === set[i][3:0]);
        start(16'd4); for (i = 0; i < 1024; i = i + 2) word(i[26:0], 16'hFFFF); stop;          // a damaged file must not get in
        for (i = 0; i < 1024; i = i + 1) ok("bad file kept out", dut.boards.cpu.u9.mem[i] === set[i][3:0]);
        start(16'd4); for (i = 0; i < 1024; i = i + 2) word(i[26:0], {sav[i+1], sav[i]}); stop;
        for (i = 0; i < 1024; i = i + 1) ok("saved settings", dut.boards.cpu.u9.mem[i] === sav[i][3:0]);
        $display("  %0t settings done", $time);
        if (part == 1) begin
        game("ff", 'h60000); game("sr", 'h7C004); $display("  %0t loaded", $time); star_roms; $display("  %0t read back", $time);
        wait (!dut.reset); @(negedge clk);
        ok("Star Rider's idle switches", dut.sw_coin === 8'h01 && dut.sw_x[7:6] === 2'b11 && dut.sw_y[5:4] === 2'b11); ok("sees its menu", dut.hps_io.status_menumask === 16'd1);
        dut.hps_io.ps2_key = {1'b1, 1'b1, 9'h02E}; repeat (8) @(negedge clk); ok("coin 1", dut.sw_coin === 8'h09); dut.hps_io.ps2_key = {1'b0, 1'b0, 9'h02E};
        dut.hps_io.joystick_0 = 32'h10; repeat (8) @(negedge clk); ok("turbo", dut.sw_y[6] === 0 && dut.sw_x[6] === 1); dut.hps_io.joystick_0 = 32'h80; repeat (8) @(negedge clk); ok("1P start", dut.sw_x[7:6] === 2'b10); dut.hps_io.joystick_0 = 0;
        dut.hps_io.status[18] = 1; repeat (8) @(negedge clk); dut.hps_io.status[18] = 0; ok("service advance, no reset", dut.sw_coin[1] === 1 && dut.rst_t == 0 && dut.menu_t == 0);
        ok("read-ahead", dut.disc.deep === 11'd1500 && dut.disc.field === ~dut.disc_field); fetched = 0; repeat (200000) @(negedge clk); ok("Star Rider's CPU runs", fetched > 1500 && ^dut.boards.cpu.bus_a !== 1'bx);
        end else if (part == 2) begin
        game("sr", 'h7C004); wait (!dut.reset); repeat (1000) @(negedge clk);
        early = 0; game("ff", 'h60000); ok("in reset after loading", dut.reset); fighter_roms; ok("reset held while loading", early == 0); $display("  %0t read back", $time);
        ok("sees its menu", dut.hps_io.status_menumask === 16'd0); ok("read-ahead", dut.disc.deep === 11'd62 && dut.disc.field === dut.disc_field);
        // save: the game writes, the OSD opens, the file is read back
        ok("no save yet", saves == 0); force dut.boards.nv_written = 1; @(negedge clk); release dut.boards.nv_written; @(negedge clk); osd = 1; repeat (4) @(negedge clk); osd = 0;
        repeat (4) @(negedge clk); osd = 1; repeat (4) @(negedge clk); ok("one save request", saves == 1);
        dut.hps_io.ioctl_index = 4; dut.hps_io.ioctl_upload = 1;
        for (i = 0; i < 1024; i = i + 2) begin dut.hps_io.ioctl_addr = i[26:0]; repeat (34) @(negedge clk); {up[i+1], up[i]} = dut.ioctl_din; end dut.hps_io.ioctl_upload = 0; osd = 0;
        for (i = 0; i < 1024; i = i + 1) ok("save file", up[i] === {4'hA, dut.boards.cpu.u9.mem[i]});
        wait (!dut.reset); @(negedge clk);
        // Freedom Fighter's controls
        ok("idle switches", dut.sw_coin === 8'h00 && dut.fire === 0); ok("sight in the middle", dut.gun_x === 6'h30 && dut.gun_y === 6'h30);
        dut.hps_io.ps2_mouse = {1'b1, 8'd0, 8'd160, 8'b0000_1001}; repeat (6) @(negedge clk); ok("mouse moves right", dut.gun_x === (6'd42 ^ 6'd21)); ok("mouse fires", dut.boards.sw_x[6] === 0);
        dut.hps_io.ps2_mouse = {1'b0, 24'h000008}; dut.hps_io.ps2_key = {1'b1, 1'b1, 9'h02E}; repeat (6) @(negedge clk); ok("coin key", dut.sw_coin === 8'h08); ok("fire released", dut.boards.sw_x[6] === 1);
        dut.hps_io.ps2_key = {1'b0, 1'b0, 9'h02E}; repeat (6) @(negedge clk); ok("coin key up", dut.sw_coin === 8'h00);
        dut.hps_io.status[18] = 1; repeat (10) @(negedge clk); ok("menu resets", dut.rst_t == 16'hFFFF); dut.hps_io.status[18] = 0; repeat (70000) @(negedge clk);
        ok("coin switches held for the menu", dut.sw_coin === 8'h28 && !dut.reset);
        end else begin
        game("ff", 'h60000); ok("reset held while loading", early == 0); wait (!dut.reset); $display("  %0t running", $time);
        fetched = 0; fields = 0; lines = 0; wait (fields == 2); lines = 0; wait (fields == 4);
        ok("CPU runs", fetched > 10000); ok("lines per two fields", lines >= 524 && lines <= 526); ok("even line pulses", gap == 0);
        ok("half line between the fields", (shift1 - shift0 > 2500 && shift1 - shift0 < 2580) || (shift0 - shift1 > 2500 && shift0 - shift1 < 2580)); $display("  vertical sync %0d and %0d clks after a line pulse", shift0, shift1); $display("  %0d bus reads in 4 fields, %0d lines in 2 fields, %0d pixels wide", fetched, lines, wide);
        end
        $display("%s emu_ld: %0d checks, %0d wrong", bad ? "FAIL" : "PASS", checks, bad); $finish;
    end
endmodule

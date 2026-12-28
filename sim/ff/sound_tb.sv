// Sound board running its own program: sends commands (+cmds=hex string, one byte every +gap ms) and writes every byte
// loaded into the FIFOs, and the mixed output at 48 kHz, for sound_check.py.
`timescale 1ns/1ps
module sound_tb;
    logic clk = 0, reset = 1; always #41.667 clk = ~clk;                       // 12 MHz: 6 clks per E cycle
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, cmd = 8'hFF; logic strobe = 1; wire ack; wire signed [15:0] l, r;
    ff_sound dut (.clk, .star_rider(1'b0), .rom_addr(), .rom_data(8'hFF), .reset, .ce_e(ph == 0), .ce_a(ph == 2), .ce_q(ph == 4), .dl_we, .dl_addr, .dl_data, .cmd, .strobe, .ack, .left(l), .right(r));
    logic [7:0] rom [0:'hFFFF]; logic [127:0] list; integer f, i, n, ncmd, gap = 100, over = 0, under = 0, a, w; string dir; logic [1:0] pq = 0; logic run = 0; logic [1:0] live = 0, armed = 0;
    always @(posedge clk) begin
        if (dut.wr && dut.sel_io && dut.io == 4'hF) begin $fdisplay(f, "1 %02x", dut.bus_do); if (!dut.ready1) over = over + 1; end
        if (dut.wr && dut.sel_io && dut.io == 4'hE) begin $fdisplay(f, "2 %02x", dut.bus_do); if (!dut.ready2) over = over + 1; end
        pq <= dut.o[1:0];                       // a channel that has been filled once must not run dry while it plays
        for (int c = 0; c < 2; c = c + 1) begin
            live[c] = run && dut.u12.mem[c ? 11'h62B : 11'h60B] != 8'hFF;
            if (!live[c]) armed[c] = 0; else if (c ? dut.flag2 : dut.flag1) armed[c] = 1;
            if (armed[c] && pq[c] && !dut.o[c] && (c ? dut.u22.n : dut.u23.n) < 2) under = under + 1;
        end
    end
    always #20833.333 if (run) $fdisplay(a, "%0d %0d", l, r);
    task load(input string name, input integer at); begin i = $fopen({dir, name}, "rb"); n = $fread(rom, i, at, 16384); $fclose(i); if (n != 16384) $display("FAIL %s", name); end endtask
    initial begin
        f = $fopen("fifo.txt", "w"); a = $fopen("audio.txt", "w");
        if (!$value$plusargs("roms=%s", dir)) dir = "roms/ffr_conv/extracted/";
        if (!$value$plusargs("cmds=%h", list)) list = 2; if (!$value$plusargs("ncmd=%d", ncmd)) ncmd = 1; if (!$value$plusargs("gap=%d", gap)) gap = 100;
        load("FFSNDU08.BIN", 0); load("FFSNDU09.BIN", 'h4000); load("FFSNDU10.BIN", 'h8000); load("FFSNDU11.BIN", 'hC000);
        for (i = 0; i < 65536; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = 19'h0C000 + 19'(i); dl_data = rom[i]; end
        @(negedge clk) dl_we = 0; repeat (20) @(negedge clk); reset = 0; #40_000_000; run = 1;
        for (w = 0; w < ncmd; w = w + 1) begin
            $fdisplay(f, "C %02x", 8'(list >> (8 * (ncmd - 1 - w)))); cmd = 8'(list >> (8 * (ncmd - 1 - w))); #1000 strobe = 0; #1000 strobe = 1;
            for (i = 0; i < gap; i = i + 1) #1_000_000;
        end
        $fclose(f); $fclose(a);
        $display("  overruns %0d, underruns %0d", over, under); $display("%s sound program ran", over || under ? "FAIL" : "PASS"); $finish;
    end
endmodule

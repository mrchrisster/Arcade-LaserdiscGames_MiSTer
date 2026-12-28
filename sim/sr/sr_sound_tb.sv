// Star Rider's sound board running its own program: sends each command of a list and reports what comes out of the two channels.
// A command is a packet: A5, number of bytes, the bytes (E364-E3C3).
// +one=HH: that command only, for +ms=N, with the samples written to audio.txt (48 kHz, left right).
`timescale 1ns/1ps
module sr_sound_tb;
    logic clk = 0, reset = 1; always #41.667 clk = ~clk;                       // 12 MHz: 6 clks per E cycle
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, cmd = 8'hFF; logic strobe = 1; wire ack; wire signed [15:0] l, r;
    ff_sound #(.EXT_ROM(1'b1)) dut (.clk, .star_rider(1'b1), .rom_addr(), .rom_data(8'hFF), .reset, .ce_e(ph == 0), .ce_a(ph == 2), .ce_q(ph == 4), .dl_we, .dl_addr, .dl_data, .cmd, .strobe, .ack, .left(l), .right(r));
    logic [7:0] rom [0:'h1FFF]; integer f, a, i, n, c, one = -1, len = 120, first = 0, last = 23, heard = 0, noack = 0; string dir;
    integer n1, n2, taken; integer pl, pr; logic meas = 0; logic signed [15:0] lmin, lmax, rmin, rmax;
    always @(posedge clk) begin
        if (dut.wr && dut.sel_io && dut.io == 4'hF) n1 = n1 + 1;
        if (dut.wr && dut.sel_io && dut.io == 4'hE) n2 = n2 + 1;
        if (dut.bus_stb && dut.bus_rnw && dut.sel_u34 && dut.bus_a[1:0] == 0) taken = taken + 1;      // the program reads the command
        if (l < lmin) lmin = l; if (l > lmax) lmax = l; if (r < rmin) rmin = r; if (r > rmax) rmax = r;
    end
    always #20833.333 if (meas && one >= 0) $fdisplay(a, "%0d %0d", l, r);
    task send(input logic [7:0] b); begin cmd = b; #2000 strobe = 0; #2000 strobe = 1; #200_000; end endtask
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = ""; void'($value$plusargs("one=%h", one)); void'($value$plusargs("ms=%d", len));
        void'($value$plusargs("first=%h", first)); void'($value$plusargs("last=%h", last));
        f = $fopen({dir, "SND27U11.bin"}, "rb"); n = $fread(rom, f); $fclose(f); if (n != 8192) $display("FAIL rom %0d", n);
        for (i = 0; i < 8192; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = 19'h1A000 + 19'(i); dl_data = rom[i]; end
        @(negedge clk) dl_we = 0; a = $fopen("audio.txt", "w");
        for (c = (one >= 0 ? one : first); c <= (one >= 0 ? one : last); c = c + 1) begin
            reset = 1; repeat (40) @(negedge clk); reset = 0; #40_000_000;
            n1 = 0; n2 = 0; taken = 0; lmin = 0; lmax = 0; rmin = 0; rmax = 0; @(posedge clk) begin lmin = l; lmax = l; rmin = r; rmax = r; end
            meas = 1; send(8'hA5); send(8'h01); send(8'(c)); for (i = 0; i < len; i = i + 1) #1_000_000; meas = 0;
            $display("  command %02x: read %0d times, FIFO bytes %0d + %0d, left %0d..%0d, right %0d..%0d", 8'(c), taken, n1, n2, lmin, lmax, rmin, rmax);
            if (taken == 0) noack = noack + 1; if (lmax - lmin > 2000 || rmax - rmin > 2000) heard = heard + 1;
        end
        $fclose(a); $display("%s sr_sound: %0d commands heard, %0d never read", (noack || heard == 0) ? "FAIL" : "PASS", heard, noack); $finish;
    end
endmodule

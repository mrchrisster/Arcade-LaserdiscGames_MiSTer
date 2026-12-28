// The link between the main CPU and Star Rider's sound board, both PIAs real: packets as the main program sends them (3FA4-406F,
// 4070): read and write C982, wait up to 128 turns of a loop for CB1. Also a reset of the sound board in the middle, and packets
// sent while its program is still starting.
`timescale 1ns/1ps
module sr_sound_link_tb;
    logic clk = 0, reset = 1, srst = 0; always #41.667 clk = ~clk;                       // 12 MHz: 6 clks per E cycle
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    logic [2:0] mh = 0; always @(posedge clk) mh <= mh == 7 ? 3'd0 : mh + 3'd1;          // main CPU: 1.5 MHz
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0; wire ack, strobe; wire [7:0] cmd; wire signed [15:0] l, r;
    ff_sound #(.EXT_ROM(1'b1)) dut (.clk, .star_rider(1'b1), .rom_addr(), .rom_data(8'hFF), .reset(reset | srst), .ce_e(ph == 0), .ce_a(ph == 2), .ce_q(ph == 4), .dl_we, .dl_addr, .dl_data, .cmd, .strobe, .ack, .left(l), .right(r));
    logic cs = 0, rnw = 1; logic [1:0] rs = 0; logic [7:0] di = 0; wire [7:0] dq;
    pia6821 pia1 (.clk, .reset, .ce(mh == 0), .cs, .rnw, .rs, .din(di), .dout(dq), .pa_i(8'hFF), .pa_o(), .pa_oe(), .ca1(1'b1), .ca2_i(1'b1), .ca2_o(), .ca2_oe(),
        .pb_i(8'hFF), .pb_o(cmd), .pb_oe(), .cb1(ack), .cb2_i(1'b1), .cb2_o(strobe), .cb2_oe(), .irqa_n(), .irqb_n());
    task io(input logic w, input logic [1:0] a, input logic [7:0] d, output logic [7:0] q);
        begin @(negedge clk); while (mh != 1) @(negedge clk); cs = 1; rnw = ~w; rs = a; di = d; while (mh != 0) @(negedge clk); q = dq; @(negedge clk) cs = 0; end
    endtask
    logic [7:0] q; integer n, f, i, k, fails = 0, sent = 0, taken = 0, bad = 0; logic ok; logic [7:0] rom [0:8191]; string dir;
    always @(posedge clk) if (dut.bus_stb && dut.bus_rnw && dut.sel_u34 && dut.bus_a[1:0] == 0 && !srst) taken = taken + 1;
    task put(input logic [7:0] b); begin
        io(0, 2, 0, q); io(1, 2, b, q); sent = sent + 1; ok = 0;
        for (k = 0; k < 128 && !ok; k = k + 1) begin repeat (8 * 12) @(negedge clk); io(0, 3, 0, q); ok = q[7]; end
    end endtask
    task packet(input logic [7:0] c); begin put(8'hA5); if (ok) put(1); if (ok) put(c); if (!ok) fails = fails + 1; end endtask
    task try_all(input string what, input integer times); begin
        fails = 0; sent = 0; taken = 0; for (i = 0; i < times; i = i + 1) begin packet(8'(i == 0 ? 1 : 2 + i)); #16_000_000; end
        $display("  %s %s: %0d packets, %0d not acknowledged, %0d bytes sent, %0d read, strobe %b ack %b", fails == 0 ? "ok   " : "WRONG", what, times, fails, sent, taken, strobe, ack);
        if (fails != 0) bad = bad + 1; end endtask
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = ""; f = $fopen({dir, "SND27U11.bin"}, "rb"); n = $fread(rom, f); $fclose(f);
        for (i = 0; i < 8192; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = 19'h1A000 + 19'(i); dl_data = rom[i]; end
        @(negedge clk) dl_we = 0; repeat (40) @(negedge clk); reset = 0;
        io(1, 3, 0, q); io(1, 2, 8'hFF, q); io(1, 3, 8'h2C, q);                       // E33D-E369
        #60_000_000; try_all("after start-up", 5);
        srst = 1; #40_000; srst = 0; #60_000_000; try_all("after a reset of the sound board", 4);
        io(0, 2, 0, q); io(1, 2, 8'hA5, q); srst = 1; #40_000; srst = 0; #60_000_000; try_all("reset with a byte on its way", 4);
        srst = 1; #40_000; srst = 0; #100_000; packet(1); #60_000_000; try_all("packet right after the reset", 4);
        $display("%s sr_sound_link: %0d wrong", bad ? "FAIL" : "PASS", bad); $finish;
    end
endmodule

// The main board and the disc player with its own program (at-6-1_a.bin): commands, frame codes, searches. Sound chips and
// graphics are stand-ins (fx_stubs.sv).   +rom=FILE image, +fields=N, +coin  coins and trigger from field 420 on
`timescale 1ns/1ps
module fx_link_tb;
    logic clk = 0, reset = 1; always #13.888 clk = ~clk; logic dl_we = 0; logic [18:0] dl_a = 0; logic [7:0] dl_d = 0, rdin0 = 8'hFF, rom [0:'h47FFF]; logic coin = 1; string f; integer fd, n, nf = 0, fields, codes = 0, resets = 0, cmds = 0, live = 0; logic play; logic [23:0] hello = 0;
    wire [16:0] frame; wire ls, mv, df, fs; wire [8:0] ln; wire [2:0] um; wire vb;
    fx_boards #(.FAST(1)) dut (.clk, .reset, .dl_we, .dl_addr(dl_a), .dl_data(dl_d), .rdin0, .opt0(8'd0), .opt1(8'd0), .coin_l(coin), .coin_r(1'b1), .coin_aux(1'b1), .pitch(8'h80), .roll(8'h80), .led(), .coin_cnt(),
        .nv_addr(8'd0), .nv_we(1'b0), .nv_din(8'd0), .nv_q(), .nv_stored(), .frame, .line_start(ls), .line(ln), .moving(mv), .unmute(um), .disc_field(df), .disc_active(), .field_start(fs), .disc_px(), .disc_py(), .disc_rgb(24'd0),
        .dsk_l(16'd0), .dsk_r(16'd0), .ce_pix(), .rgb(), .hsync(), .vsync(), .hblank(), .vblank(vb), .field(), .snd_left(), .snd_right());
    logic rq = 1; logic [16:0] fr_q = 0; string c = "", a = "";
    always @(posedge clk) begin
        rq <= dut.main.rst; if (dut.main.rst && !rq && nf > 0) begin resets = resets + 1; $display("%0d.%0d watchdog reset", nf, ln); end
        if (dut.dsk_wr) begin cmds = cmds + 1; if (cmds < 4) hello = {hello[15:0], dut.dsk_do}; $display("%0d.%0d command %02x at frame %0d", nf, ln, dut.dsk_do, frame); end
        if (dut.dsk_rd) begin codes = codes + 1; if (dut.dsk_di[7:3] == 5'h1F || dut.dsk_di[7:3] == 5'h15) live = live + 1; a = $sformatf("%s %02x", a, dut.dsk_di); end
        if (dut.snd_wr) $display("%0d.%0d sound %02x", nf, ln, dut.bus_do);
        if (fs) begin nf = nf + 1; if (nf % 10 == 0 || nf < 4 || (frame != fr_q && frame != fr_q + 1)) begin $display("field %0d disc field %0d frame %0d moving %b unmute %b read%s pc %04x", nf, df, frame, mv, um, a, dut.main.cpu.pc); $fflush; end
            a = ""; fr_q <= frame; if (play) begin coin = !(nf > 420 && nf < 700 && nf % 40 < 8); rdin0[7] = !(nf > 700 && nf % 20 < 8); end
            if (nf >= fields) begin $display("%0d commands, %0d codes, %0d resets, frame %0d", cmds, codes, resets, frame); $display("first command %06x, %0d frame codes", hello, live); if (resets == 0 && hello == 24'h00F001 && live > 10) $display("PASS link"); else $display("FAIL link"); $finish; end end
    end
    initial begin
        if (!$value$plusargs("fields=%d", fields)) fields = 400; play = $test$plusargs("coin"); if (!$value$plusargs("rom=%s", f)) f = "fx.bin";
        fd = $fopen(f, "rb"); n = $fread(rom, fd); $fclose(fd); if (n != 'h48000) begin $display("FAIL rom %0d", n); $finish; end
        for (int k = 0; k < 'h20000; k++) begin @(negedge clk); dl_we = 1; dl_a = k; dl_d = rom[k]; end @(negedge clk); dl_we = 0; repeat (100) @(negedge clk); reset = 0;
    end
endmodule

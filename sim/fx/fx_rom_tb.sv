// Every byte of the ROM image arrives where fx_boards_tb puts it directly, and nowhere else.
`timescale 1ns/1ps
module fx_rom_tb;
    logic clk = 0; always #5 clk = ~clk; logic we = 0; logic [18:0] a = 0; logic [7:0] d = 0; integer bad = 0, n = 0;
    fx_boards #(.FAST(1)) dut (.clk, .reset(1'b1), .dl_we(we), .dl_addr(a), .dl_data(d), .rdin0(8'hFF), .opt0(8'd0), .opt1(8'd0), .coin_l(1'b1), .coin_r(1'b1), .coin_aux(1'b1), .pitch(8'd0), .roll(8'd0), .led(), .coin_cnt(),
        .nv_addr(8'd0), .nv_we(1'b0), .nv_din(8'd0), .nv_q(), .nv_stored(), .frame(), .line_start(), .line(), .moving(), .unmute(), .disc_field(), .disc_active(), .field_start(), .disc_px(), .disc_py(), .disc_rgb(24'd0),
        .dsk_l(16'd0), .dsk_r(16'd0), .ce_pix(), .rgb(), .hsync(), .vsync(), .hblank(), .vblank(), .field(), .snd_left(), .snd_right());
    function automatic [7:0] f(input integer k); return 8'(k * 37 + (k >> 8) * 11 + (k >> 14)); endfunction
    task c(input [7:0] g, input integer k, input string t); begin n = n + 1; if (g !== f(k)) begin bad = bad + 1; if (bad < 10) $display("FAIL %s, image %05x: %02x", t, k, g); end end endtask
    initial begin
        for (int k = 0; k < 'h48000; k++) begin @(negedge clk); we = 1; a = k; d = f(k); end @(negedge clk); we = 0; repeat (3) @(negedge clk);
        for (int k = 0; k < 'h4000; k++) begin c(dut.main.r8bc.mem[k], k, "8B/C"); c(dut.main.r7bc.mem[k], 'h4000 + k, "7B/C"); c(dut.main.r6bc.mem[k], 'h8000 + k, "6B/C"); c(dut.main.r8a.mem[k], 'hC000 + k, "8A"); c(dut.main.r4a.mem[k], 'h10000 + k, "4A"); c(dut.sound.r4n.mem[k], 'h1C000 + k, "4N"); end
        for (int k = 0; k < 'h2000; k++) begin c(dut.main.r3a.mem[k], 'h14000 + k, "3A"); c(dut.r6p.mem[k], 'h16000 + k, "6P"); c(dut.sound.r4m.mem[k], 'h18000 + k, "4M"); end
        for (int k = 0; k < 'h8000; k++) begin c(dut.planes[0].rom.mem[k], 'h20000 + k, "plane 0"); c(dut.planes[1].rom.mem[k], 'h28000 + k, "plane 1"); c(dut.planes[2].rom.mem[k], 'h30000 + k, "plane 2"); c(dut.planes[3].rom.mem[k], 'h38000 + k, "plane 3"); c(dut.planes[4].rom.mem[k], 'h40000 + k, "plane 4"); end
        if (bad == 0) $display("PASS ROM image, %0d bytes", n); $finish; end
endmodule

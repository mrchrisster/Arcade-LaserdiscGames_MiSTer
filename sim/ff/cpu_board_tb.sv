// Unit test for ff_cpu_board: a small 6809 program walks the memory map and reports each value on the LED latch.
`timescale 1ns/1ps
module cpu_board_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    wire ce_e = ph == 0, ce_a = ph == 2, ce_q = ph == 4;
    logic dl_we = 0, es = 0, prot = 1, wd = 1; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0;
    wire [15:0] a; wire [7:0] d, led, snd; wire rnw, stb, sstb, srst, wrst, nvw; wire [3:0] page, nvq;
    ff_cpu_board dut (.clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we, .dl_addr, .dl_data, .bus_a(a), .bus_do(d), .bus_rnw(rnw), .bus_stb(stb), .page,
        .vgg_di(8'h77), .vgg_irq_n(1'b1), .vgg_firq_n(1'b1), .end_screen_n(es), .clk_4ms(1'b0), .sw_coin(8'h28), .sw_x(8'h6B), .sw_y(8'h9C),
        .mem_protect(prot), .snd_data(snd), .snd_strobe(sstb), .snd_ack(1'b1), .snd_reset(srst), .wd_enable(wd), .wd_reset(wrst), .led,
        .nv_addr(10'h100), .nv_we(1'b0), .nv_din(4'd0), .nv_q(nvq), .nv_written(nvw));
    logic [7:0] rom [0:'h1FFF]; integer p = 0, i, got = 0, bad = 0, resets = 0, screens = 0, pulses = 0; logic [7:0] want [0:63]; integer nw = 0;
    task b(input [7:0] v); rom[p] = v; p = p + 1; endtask
    task put(input [15:0] ad, input [7:0] v); b('h86); b(v); b('hB7); b(ad[15:8]); b(ad[7:0]); endtask         // LDA #v, STA ad
    task rep(input [15:0] ad, input [7:0] v);                                                                  // LDA ad, STA C880
        b('hB6); b(ad[15:8]); b(ad[7:0]); b('hB7); b('hC8); b('h80); want[nw] = v; nw = nw + 1; endtask
    always @(posedge clk) begin
        #1 if (stb && !rnw && a == 16'hC880 && got < nw) begin
            if (d !== want[got]) begin bad = bad + 1; $display("FAIL step %0d: %02x, want %02x", got, d, want[got]); end
            got = got + 1;
        end
    end
    always @(posedge wrst) resets = resets + 1;
    always @(negedge sstb) if (!reset) pulses = pulses + 1;
    task screen; es = 0; repeat (300) @(negedge clk); es = 1; repeat (900) @(negedge clk); screens = screens + 1; endtask
    initial begin
        for (i = 0; i < 'h2000; i = i + 1) rom[i] = 8'h12;
        put('hA000, 'h11); put('hBFFF, 'h22); put('hD000, 'h33); put('hD7FF, 'h44);
        rep('hA000, 'h11); rep('hBFFF, 'h22); rep('hD000, 'h33); rep('hD7FF, 'h44); rep('hD800, 'hFF);
        rep('h0001, 'h01); rep('h3FFE, 'hFE); rep('h4000, 'hFF); rep('h8000, 'hFF);          // page 0: U8, then empty sockets
        put('hC800, 4); rep('h0001, 'hFF);                                                    // page 4: empty
        put('hC800, 8); rep('h0001, 'h01);                                                    // page 8: U8 again
        put('hC800, 1); rep('h0001, 'h77); put('hC87F, 2); rep('h9FFF, 'h77);                 // VGG pages
        rep('hC000, 'h77); rep('hCB80, 'h77); rep('hCBA0, 'h77);
        put('hCD00, 'hA9); rep('hCD00, 'hF9); put('hCC00, 'h05); rep('hCC00, 'hF0);           // 4 bits; protected quarter
        put('hC981, 4); rep('hC980, 'h28); put('hC985, 'h34); rep('hC984, 'h6B); put('hC987, 4); rep('hC986, 'h9C);
        put('hC983, 'h38); put('hC982, 'hFF); put('hC983, 'h2E); put('hC982, 'h5E); rep('hC982, 'h5E);   // sound command
        b('h7E); b('hF0); b('h00);
        rom['h1000] = 'h86; rom['h1001] = 'h14; rom['h1002] = 'hB7; rom['h1003] = 'hC9; rom['h1004] = 'h00;   // kick the watchdog for ever
        rom['h1005] = 'h7E; rom['h1006] = 'hF0; rom['h1007] = 'h00;
        rom['h1FFE] = 'hE0; rom['h1FFF] = 'h00; dut.u9.mem[0] = 0;
        for (i = 0; i < 'h6000; i = i + 1) begin
            @(negedge clk); dl_we = 1; dl_addr = i[18:0]; dl_data = i < 'h4000 ? i[7:0] : rom[i - 'h4000]; end
        @(negedge clk); dl_we = 0; repeat (60) @(negedge clk); reset = 0;
        repeat (6 * 700) @(negedge clk);
        if (got != nw) begin bad = bad + 1; $display("FAIL %0d of %0d steps done", got, nw); end
        if (snd !== 8'h5E || pulses < 1 || srst) begin bad = bad + 1; $display("FAIL sound port %02x, %0d strobes, reset %b", snd, pulses, srst); end
        if (nvq !== 4'h9) begin bad = bad + 1; $display("FAIL NVRAM save port %x", nvq); end
        repeat (20) screen; if (resets != 0) begin bad = bad + 1; $display("FAIL watchdog fired although kicked"); end
        force dut.bus_do = 8'h00; repeat (12) screen; release dut.bus_do;                      // the kick has the wrong value now
        if (resets != 1) begin bad = bad + 1; $display("FAIL watchdog: %0d resets, want 1", resets); end
        wd = 0; force dut.bus_do = 8'h00; repeat (20) screen; if (resets != 1) begin bad = bad + 1; $display("FAIL disabled watchdog fired"); end
        $display("%s ff_cpu_board: %0d map steps, %0d wrong", bad ? "FAIL" : "PASS", nw, bad); $finish;
    end
endmodule

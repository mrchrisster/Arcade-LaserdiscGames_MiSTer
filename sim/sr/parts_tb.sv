// Unit tests: ROM store, biphase decoder with the player's code, controls, status digits.
`timescale 1ns/1ps
module parts_tb;
    logic clk = 0, reset = 1; always #6.25 clk = ~clk;
    integer bad = 0, i, k, e;
    task ok(input string w, input logic c); begin if (!c) bad = bad + 1; $display("  %s %s", c ? "ok  " : "WRONG", w); end endtask

    //------------------------------------------------ ROM store: every byte once through each port, both at different addresses
    logic wr = 0; logic [18:0] wa = 0, aa = 0, ba = 0; logic [7:0] wd = 0; wire [7:0] ad, bd;
    sr_rom rom (.clk, .wr, .wr_addr(wa), .wr_data(wd), .a_addr(aa), .a_data(ad), .b_addr(ba), .b_data(bd));
    function automatic logic [7:0] pat(input integer a); return 8'(a * 7 + (a >> 8) * 13 + (a >> 16)); endfunction

    //------------------------------------------------ player's picture code into the biphase decoder
    logic fs = 0, ls = 0, df = 0, clear = 0; logic [8:0] line = 0; wire code; wire [16:0] frame; logic [6:0] ra = 0; wire [7:0] q; logic win = 0, hb = 0;
    ldp_pr8210a #(.CLKS_PER_US(80), .SPINUP_MS(1)) player (.clk, .reset, .field_start(fs), .disc_field(df), .line_start(ls), .line, .jump_n(1'b1), .scan_c(1'b1), .jump_ctl(1'b1), .plan(3'd0), .plan_fwd(1'b0), .remote_ctl(1'b0), .remote(1'b1),
        .standby(), .squelch_n(), .vref_n(), .code, .frame, .forecast(), .moving(), .unmute(), .state());
    sr_biphase #(.CLKS_PER_US(80)) bip (.clk, .reset, .ntsc(code), .window(win), .hblank(hb), .clear, .addr(ra), .q);

    //------------------------------------------------ controls
    logic l = 0, r = 0, g = 0, b = 0; logic [15:0] st = 0; logic [24:0] mouse = 0; wire [5:0] sc; wire [3:0] gc; wire [1:0] bc;
    sr_controls #(.CLK_HZ(80_000)) ctl (.clk, .reset, .ps2_mouse(mouse), .stick(st), .left(l), .right(r), .gas(g), .brake(b), .speed(2'd0), .steer_code(sc), .gas_code(gc), .brake_code(bc));
    function automatic integer bin(input logic [5:0] c); logic [5:0] x; x = c; x = x ^ (x >> 1); x = x ^ (x >> 2); x = x ^ (x >> 4); return x; endfunction
    task ticks(input integer n); repeat (n * 80) @(negedge clk); endtask

    logic [9:0] sx = 0; logic [8:0] sy = 0; wire area, dot; integer dots = 0;
    sr_status stat (.clk, .ce(1'b1), .x(sx), .y(sy), .value(64'h1111_1111_1111_1111), .area, .dot);

    initial begin
        repeat (10) @(negedge clk); reset = 0;
        for (i = 0; i < 'h5C003; i = i + 1) begin @(negedge clk) wr = 1; wa = i; wd = pat(i); end
        @(negedge clk) wr = 0; repeat (20) @(negedge clk);
        e = 0;
        for (i = 0; i < 'h5C000; i = i + 97) begin
            aa = i; ba = 'h5BFFF - i; repeat (12) @(negedge clk); if (ad !== pat(aa) || bd !== pat(ba)) e = e + 1;
        end
        ok($sformatf("ROM store: %0d wrong reads", e), e == 0);
        e = 0; aa = 'h1234; repeat (12) @(negedge clk);
        for (i = 0; i < 2000; i = i + 1) begin ba = i * 37; @(negedge clk) if (ad !== pat('h1234)) e = e + 1; end
        ok("ROM store: one port does not disturb the other", e == 0);

        // spin up, then make the frame number 12345 and send one field's lines
        force player.word = 1'b1; force player.cmd = 5'b10100; @(negedge clk); release player.word; release player.cmd;
        wait (player.mode == 3); force player.frame = 17'd12345; clear = 1; @(negedge clk) clear = 0;
        for (line = 13; line < 19; line = line + 1) begin
            ls = 1; @(negedge clk) ls = 0; win = (line == 17); repeat (5080) @(negedge clk);
        end
        win = 0; for (i = 0; i < 3; i = i + 1) begin ra = i; repeat (3) @(negedge clk); $write(" %02x", q); k = (k << 8) | q; end $display("");
        ok("picture code F81 2345", (k & 24'hF7FFFF) == 24'hF01_2345 && k[19] == 1'b1 || (k & 24'hFFFFFF) == 24'hF92345);
        release player.frame;

        ticks(5); ok("straight on", bin(sc) == 32 && gc == 0 && bc == 2'b11);
        l = 1; ticks(400); l = 0; ok("full left is 0", bin(sc) == 0); ticks(400); ok("back to the middle", bin(sc) == 32);
        r = 1; g = 1; b = 1; ticks(400); ok("full right, open throttle, full brake", bin(sc) == 63 && gc == 4'b1000 && bc == 2'b00);
        r = 0; g = 0; b = 0; ticks(400); ok("all released", bin(sc) == 32 && gc == 0 && bc == 2'b11);
        st = {8'h80, 8'h40}; ticks(300); ok($sformatf("stick half right and up: %0d, throttle %b", bin(sc), gc), bin(sc) > 45 && bin(sc) < 54 && gc == 4'b1000);
        st = 0; ticks(400); mouse = {1'b1, 8'd0, 8'd100, 8'd0}; ticks(2); ok($sformatf("mouse moves right: %0d", bin(sc)), bin(sc) > 35);

        for (sy = 0; sy < 40; sy = sy + 1) for (sx = 0; sx < 400; sx = sx + 1) @(negedge clk) if (dot) dots = dots + 1;
        ok($sformatf("status digits: %0d dots", dots), dots == 16 * 8 * 4 * 2);
        $display("%s parts: %0d wrong", bad ? "FAIL" : "PASS", bad); $finish;
    end
endmodule

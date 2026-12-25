// The original PIF program with the PR-8210-A model: start-up, spin-up, play, search, the speeds, audio.
`timescale 1ns/1ps
module sr_pif_tb;
    logic clk = 0, reset = 1; always #41.667 clk = ~clk;
    wire hsync_disc, vsync_disc, df, fs, ls; wire [8:0] line; wire pe, pq, pa;
    ff_disc_sync #(.CLKS_PER_US(12)) sync (.clk, .reset, .hsync(hsync_disc), .vsync(vsync_disc), .field(df), .field_start(fs), .line_start(ls), .line, .active(), .px(), .py());
    ff_clocks #(.FAST(1)) clocks (.clk, .reset(1'b0), .hsync_disc, .ce_e(), .ce_q(), .ce_a(), .ce_12m(), .ce_6m(), .q(), .stopped(), .ce_pif_e(pe), .ce_pif_q(pq), .ce_pif_a(pa), .ce_snd_e(), .ce_snd_q(), .ce_snd_a());
    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0, link_m = 8'hFF; logic hand1 = 1;
    wire [7:0] lo, loe; wire hand2, jump_n, scan_c, jump_ctl, remote_ctl, remote, standby, squelch_n, vref_n; wire [16:0] frame; wire [15:0] forecast; wire [2:0] unmute; wire moving;
    wire [2:0] plan; wire plan_fwd;
    logic [8:0] v = 0; logic vs_q = 0; always @(posedge clk) begin vs_q <= vsync_disc; if (vsync_disc & ~vs_q) v <= 9'd0; else if (ls) v <= v + 9'd1; end   // as the VGG's counter: 0 at line 7
    sr_pif pif (.clk, .reset, .ce_e(pe), .ce_q(pq), .ce_a(pa), .dl_we, .dl_addr, .dl_data, .link_i((lo & loe) | (link_m & ~loe)), .link_o(lo), .link_oe(loe), .hand1, .hand2, .clk_4ms(v[5]), .field(df),
        .jump_n, .scan_c, .jump_ctl, .remote_ctl, .remote, .standby, .squelch_n, .vref_n, .status(), .note(), .plan, .plan_fwd);
    ldp_pr8210a #(.CLKS_PER_US(12), .SPINUP_MS(400)) player (.clk, .reset, .field_start(fs), .disc_field(df), .line_start(ls), .line, .jump_n, .scan_c, .jump_ctl, .remote_ctl, .remote,
        .standby, .squelch_n, .vref_n, .code(), .frame, .forecast, .moving, .unmute, .plan, .plan_fwd, .state());

    integer f, n, i, bad = 0, fields = 0, nj = 0, jl = -1, early = 0; logic [7:0] rom [0:4095]; string dir; logic h2q = 1; logic [15:0] fc261 = 0; logic [2:0] plan261 = 0; logic fwd261 = 0; integer good = 0, wrong = 0;
    always @(posedge clk) if (!reset) begin
        if (fs) fields = fields + 1;
        if (ls && line == 9'd261 && df) begin fc261 = forecast; plan261 = plan; fwd261 = plan_fwd; end              // the picture memory starts the next frame here
        if (ls && line == 9'd14 && !df && !moving && !jump_ctl) begin if (fc261 == frame[15:0]) good = good + 1; else begin wrong = wrong + 1; $display("%8.2f ms next frame %0d, expected %0d, plan %0d %s", $realtime / 1.0e6, frame, fc261, plan261, fwd261 ? "forward" : "back"); end end
        if (player.word) $display("%8.2f ms player %b mode %0d frame %0d", $realtime / 1.0e6, player.cmd, player.mode, frame);
        if (player.jump) begin nj = nj + 1; jl = line; if ($test$plusargs("jumps")) $display("%8.2f ms jump %b line %0d.%0d", $realtime / 1.0e6, scan_c, df, line); end
        if (pif.bus_stb && !pif.bus_rnw && pif.sel_ram && (pif.bus_a == 0 || pif.bus_a == 16'h16)) $display("%8.2f ms ram %02x = %02x", $realtime / 1.0e6, pif.bus_a[7:0], pif.bus_do);
        if (pif.bus_stb && !pif.bus_rnw && pif.bus_a[15:8] == 1 && pif.bus_a[7:0] != 8'hFF && pif.bus_do[7:5] == 3'b100) $display("%8.2f ms note %02x, standby %b squelch %b vref %b mode %0d", $realtime / 1.0e6, pif.bus_do, standby, squelch_n, vref_n, player.mode);
        if ($test$plusargs("plan") && pif.bus_stb && !pif.bus_rnw && (pif.bus_a == 16'h0A || pif.bus_a == 16'h0D))
            $display("%8.2f ms plan %02x = %02x at line %0d.%0d, frame %0d", $realtime / 1.0e6, pif.bus_a[7:0], pif.bus_do, df, line, frame);
        h2q <= hand2; if (h2q && !hand2) $display("%8.2f ms PIF says %02x", $realtime / 1.0e6, lo);
    end
    // While its status is 84 (ready) the program sends no answer, so the bytes are 40 ms apart: longer than one serial word
    task send(input logic [7:0] b); begin link_m = b; hand1 = 0; repeat (12) @(negedge clk); hand1 = 1; repeat (40 * 12000) @(negedge clk); end endtask
    task ms(input integer k); repeat (k) repeat (12000) @(negedge clk); endtask
    task ok(input string what, input logic c); begin if (!c) bad = bad + 1; $display("  %s %s", c ? "ok  " : "WRONG", what); end endtask
    integer part = 1, want; logic [7:0] sp; logic [16:0] fr0;
    integer d;
    task speed(input integer hundredths); begin     // command 04: running speed in hundredths, over ten turns
        send(8'h04); send(8'(hundredths >>> 8)); send(8'(hundredths)); ms(150);
        @(posedge clk iff (fs && df == 0)); ms(3); fr0 = frame; repeat (10) @(posedge clk iff (fs && df == 0)); ms(3);
        d = $signed({1'b0, frame}) - $signed({1'b0, fr0});
        ok($sformatf("speed %0d/100: %0d frames in 10 turns, jumps at line %0d", hundredths, d, jl), d * 10 >= hundredths - 10 && d * 10 <= hundredths + 10);
    end endtask
    task step(input logic [7:0] c, input integer n); begin       // commands 0D-12 move the still picture once
        @(posedge clk iff (fs && df == 0)); ms(3); fr0 = frame; send(c); ms(200);
        @(posedge clk iff (fs && df == 0)); ms(3); d = $signed({1'b0, frame}) - $signed({1'b0, fr0});
        ok($sformatf("command %02x: %0d frames, %0d expected", c, d, n), d == n);
    end endtask
    // what happened before a missed VREF
    real tv0, tv1, te; logic vq; integer irqs;
    always @(posedge clk) begin
        vq <= vref_n;
        if (vq && !vref_n) tv0 = $realtime / 1.0e6;
        if (!vq && vref_n) tv1 = $realtime / 1.0e6;
        if (pif.bus_stb && pif.bus_rnw && pif.bus_a == 16'hF960) te = $realtime / 1.0e6;
        if (pif.bus_stb && !pif.bus_rnw && pif.bus_a[15:8] == 1 && pif.bus_do == 8'h94)
            $display("%8.2f ms VREF missed: wait began %8.2f, last pulse %8.2f to %8.2f, ram 04-07 %02x %02x %02x %02x", $realtime / 1.0e6, te, tv0, tv1, pif.u2.mem[4], pif.u2.mem[5], pif.u2.mem[6], pif.u2.mem[7]);
    end
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = "roms/starrider/extracted/";
        if ($value$plusargs("part=%d", part)) ;
        f = $fopen({dir, "PIF26U3.bin"}, "rb"); n = $fread(rom, f); if (n != 4096) begin $display("FAIL ROM"); $finish; end
        rom['hAA4] = 8'h02; rom[6] = rom[6] + 8'h08; rom['h5C6] = 8'h01; rom[7] = rom[7] + 8'h18;      // F5C5: 40 ms instead of 1 s; FAA3: 3 quiet windows of the lamp are enough here, not 10
        for (i = 0; i < 4096; i = i + 1) begin @(negedge clk); dl_we = 1; dl_addr = 19'h08000 + i; dl_data = rom[i]; end
        @(negedge clk) dl_we = 0; repeat (100) @(negedge clk); reset = 0;
        for (i = 0; i < 7000 && pif.u2.mem['h16] !== 8'h04; i = i + 1) ms(1);
        ok($sformatf("ready after %0d ms, status %02x, frame %0d", i, pif.u2.mem[0], frame), i < 7000); ms(100);
        begin
                send(8'h02); ms(300); for (i = 0; i < 7000 && pif.u2.mem['h16] !== 8'h04; i = i + 1) ms(1);
                ok($sformatf("ready again after %0d ms, status %02x", i, pif.u2.mem[0]), i < 7000 && pif.u2.mem[0] == 8'h89);
            end
        if (part == 5) begin speed(-100); speed(0); end
        else if (part == 6) begin speed(100); speed(250); end
        else if (part == 2) begin speed(100); speed(250); speed(400); speed(-100); speed(0); end
        else begin
            if (part == 4) begin       // as the game does: search, play, and search again while playing
                send(8'h03); send(8'h00); send(8'h43); ms(2000); speed(100);
            end
            // the PIF has no view of the picture number: the main program corrects the last few frames itself (1B96)
            want = part == 3 ? 12345 : part == 4 ? 3839 : frame; send(8'h03); send(8'(want >> 8)); send(8'(want));
            ms(500); for (i = 0; i < 2500 && !(player.mode == 3 && !jump_ctl); i = i + 1) ms(1);
            ms(100); ok($sformatf("search for %0d ends on %0d after %0d ms, status %02x", want, frame, i, pif.u2.mem[0]), frame >= want - 10 && frame <= want + 10);
            if (part == 1) begin step(8'h0D, 1); step(8'h0E, 2); step(8'h10, 4); step(8'h11, -1); step(8'h12, -2); end else speed(100);
        end
        ok($sformatf("next frame known in time: %0d of %0d", good, good + wrong), wrong * 50 < good);
        ok("no error", pif.u2.mem[0] == 8'h84 || pif.u2.mem[0] == 8'h89 || pif.u2.mem[0][7:4] != 4'h8);
        $display("%s sr_pif: %0d wrong", bad ? "FAIL" : "PASS", bad); $finish;
    end
endmodule

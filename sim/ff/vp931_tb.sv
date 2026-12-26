// ldp_22vp931 with the real player ROM: a host that behaves like the PIF reads 6 bytes per field and sends commands.
`timescale 1ns/1ps
module vp931_tb;
    // 4 MHz clock and an 8049 without its divide by 3; +define+FULL gives 12 MHz and the divider
`ifdef FULL
    localparam int US = 12, DIV = 1;
`else
    localparam int US = 4, DIV = 0;
`endif
    localparam int LINE = 763 * US / 12;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    integer acc = 0; logic ce = 0; always @(posedge clk) begin if (acc >= 1) begin acc <= acc - 1; ce <= 1; end else begin acc <= acc + 11; ce <= 0; end end
    logic dl_we = 0; logic [10:0] dl_a = 0; logic [7:0] dl_d = 0;
    integer lc = 0, ln = 0; logic ls = 0, fs = 0, cf = 0; integer field = 0;
    always @(posedge clk) begin ls <= 0; fs <= 0;
        if (reset) begin lc <= 0; ln <= 0; end
        else if (lc == LINE - 1) begin lc <= 0; ls <= 1; if (ln == 262) begin ln <= 0; fs <= 1; cf <= ~cf; field <= field + 1; end else ln <= ln + 1; end else lc <= lc + 1; end
    logic [7:0] wd = 0; logic wr = 0, rd = 0; wire [7:0] q; wire dav, dak, moving; wire [16:0] frame; wire [2:0] unmute;
    ldp_22vp931 #(.CLKS_PER_US(US), .XTAL_DIV(DIV)) dut (.clk, .reset, .ce_11m(ce), .dl_we, .dl_addr(dl_a), .dl_data(dl_d), .field_start(fs), .code_field(cf), .line_start(ls), .line(9'(ln)),
        .wdata(wd), .wr, .rd, .rdata(q), .dav, .dak, .frame, .moving, .unmute);
    string tr; integer tf = 0; initial if ($value$plusargs("trace=%s", tr)) tf = $fopen(tr, "w");
    logic pi = 1; always @(posedge clk) if (tf != 0) begin pi <= dut.int_n;
        if (dut.rd_end && dut.sel == 2) $fdisplay(tf, "%0d.%0d read datic %02x sel %0d us %0d code %06x db_o %02x", field, ln, dut.db_i, dut.sel, dut.line_us, dut.code, dut.db_o);
        if (dut.wr_end) $fdisplay(tf, "%0d.%0d port %0d <= %02x", field, ln, dut.sel, dut.db_hold);
        if (dut.pm_a != 0 && dut.pm_a == 12'h2A2 || dut.pm_a == 12'h2D3 || dut.pm_a == 12'h200) $fdisplay(tf, "%0d.%0d pc %03x", field, ln, dut.pm_a); end
    integer steps = 0, stepl0 = 0, stepl1 = 0; always @(posedge clk) if (dut.step_up || dut.step_dn) begin if (steps == 0) stepl0 = ln; stepl1 = ln; steps = steps + 1; end
    logic [7:0] b [0:5]; integer n, i, w, bad = 0; logic [23:0] cq [$]; logic [7:0] rom [0:2047]; string dir;
    function integer dec(input [23:0] c); dec = c[18:16] * 10000 + c[15:12] * 1000 + c[11:8] * 100 + c[7:4] * 10 + c[3:0]; endfunction
    task exchange(output integer f);              // wait for the player, read its 6 bytes, send one command if queued
        logic [23:0] c; integer l0; n = 0; w = 0; f = -1;
        while (n < 6 && w < 40000 * US) begin @(negedge clk); w = w + 1; if (n > 0 && w > 2000 * US) n = 0;   // gap: a new message starts
            if (dav) begin if (n == 0) l0 = ln; b[n] = q; n = n + 1; w = 0; rd = 1; @(negedge clk); rd = 0; repeat (8 * US) @(negedge clk); end end
        if (n == 6 && b[0][7:3] == 5'h1F) f = dec({b[0], b[1], b[2]});
        if (f >= 0 && cq.size() > 0) begin c = cq.pop_front(); steps = 0;
            for (i = 0; i < 3; i = i + 1) begin while (!dak) @(negedge clk); wd = c[23:16]; c = c << 8; wr = 1; @(negedge clk); wr = 0; repeat (8 * US) @(negedge clk); end
            $display("  field %0d lines %0d-%0d: bytes %02x %02x %02x %02x %02x %02x, command sent", field, l0, ln, b[0], b[1], b[2], b[3], b[4], b[5]); end
    endtask
    integer f, last, part;
    task code(output integer v); v = -1; for (int k = 0; k < 6 && v < 0; k = k + 1) exchange(v); endtask
    task expect_jump(input [23:0] c, input integer d);
        code(last); cq.push_back(c); code(f); last = f; code(f);
        $display("  %06x: frame %0d then %0d (want %0d), %0d steps on lines %0d-%0d", c, last, f, last + 1 + d, steps, stepl0, stepl1);
        if (f != last + 1 + d) begin bad = bad + 1; $display("FAIL jump"); end
    endtask
    initial begin
        if (!$value$plusargs("part=%d", part)) part = 0;     // 1 and 4 jumps, 2 mutes and still, 3 search
        if (!$value$plusargs("rom=%s", dir)) dir = "at-6-1_a.bin";
        i = $fopen(dir, "rb"); n = $fread(rom, i); if (n != 2048) begin $display("FAIL no ROM"); $finish; end
        for (int k = 0; k < 2048; k = k + 1) begin @(negedge clk); dl_we = 1; dl_a = 11'(k); dl_d = rom[k]; end
        @(negedge clk); dl_we = 0; reset = 0;
        f = -1; for (int k = 0; k < 10 && f < 0; k = k + 1) code(f);
        $display("  first code %0d in field %0d", f, field); if (f < 0) begin $display("FAIL no code from the player"); $finish; end
        last = f; code(f); if (f != last + 1) begin bad = bad + 1; $display("FAIL play: %0d then %0d", last, f); end
        if (part == 0 || part == 1) begin expect_jump(24'h00E050, 50); expect_jump(24'h00F050, -50); expect_jump(24'h00E001, 1); end
        if (part == 0 || part == 4) begin expect_jump(24'h00E199, 199); expect_jump(24'h00F120, -120); expect_jump(24'h00E004, 4); end
        if (part == 0 || part == 2) begin
        cq.push_back(24'h020700); code(f); code(f); if (unmute != 0) begin bad = bad + 1; $display("FAIL 02 07 00: %b", unmute); end
        cq.push_back(24'h020705); code(f); code(f); if (unmute != 5) begin bad = bad + 1; $display("FAIL 02 07 05: %b", unmute); end
        cq.push_back(24'h002000); code(f); code(last); code(f); $display("  still: %0d %0d", last, f); if (f != last) begin bad = bad + 1; $display("FAIL still"); end
        cq.push_back(24'h000000); code(f); code(last); code(f); if (f != last + 1) begin bad = bad + 1; $display("FAIL play again: %0d %0d", last, f); end
        end
        if (part == 0 || part == 3) begin
        cq.push_back(24'hF02500); code(f); last = field; f = 0; n = 0;
        for (int k = 0; k < 90 && !(f >= 2500 && f < 2504); k = k + 1) code(f);
        $display("  search 2500: at %0d after %0d fields", f, field - last); if (f < 2500 || f > 2503) begin bad = bad + 1; $display("FAIL search"); end
        end
        if (part == 5) begin                                  // a search whose last distance needs a decimal carry (DA A with C set): 14100 to 14169
        cq.push_back(24'hF14169); code(f); last = field; f = 0; n = 0;
        for (int k = 0; k < 40 && !(f >= 14169 && f < 14173); k = k + 1) code(f);
        $display("  search 14169: at %0d after %0d fields", f, field - last); if (f < 14169 || f > 14172 || field - last > 12) begin bad = bad + 1; $display("FAIL search"); end
        end
        if (bad == 0) $display("PASS 22VP931 firmware"); else $display("FAIL %0d", bad); $finish;
    end
    initial begin repeat (400) #(LINE * 263 * 10); $display("FAIL timeout"); $finish; end
endmodule

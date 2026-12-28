`timescale 1ns/1ps
//============================================================================
// fx_search_tb.sv - the player's own program in the real core against the game's own
// link logic (program DF67-E1EE): searches between places near A and the frame B.
// Counts the fields until the picture is there and how often the disc turned round.
// Needs fx.bin (tools/fx/image.py). PASS: every search within MAXF fields.
//============================================================================
module fx_search_tb;
    parameter int A = 11885, B = 19141, SPAN = 90, N = 6, SEED = 1, SEND = 141, MAXF = 260;
    localparam int US = 12;                     // clk per us: the player without its divider
    logic clk = 0, reset = 1, rst_pl = 1;
    always #(500.0 / US) clk = ~clk;

    wire        field, field_start, line_start, dav, dak, moving;
    wire  [8:0] line;
    wire  [7:0] q;
    wire [16:0] frame;
    wire  [2:0] unmute;
    logic       rd = 0, wr = 0, we = 0, ce = 0;
    logic [7:0] wd = 0, d = 0;
    logic [10:0] a = 0;
    logic [6:0] x = 0;
    ff_disc_sync #(.CLKS_PER_US(US)) sync (.clk, .reset, .hsync(), .vsync(), .field, .field_start, .line_start, .line, .active(), .px(), .py());
    always @(posedge clk) if (reset) begin x <= 0; ce <= 0; end
        else begin ce <= x >= 25; x <= (x >= 25) ? x - 25 : x + 11; end        // 11/36 of 12 MHz
    ldp_22vp931 #(.CLKS_PER_US(US), .XTAL_DIV(0), .FIRST_FRAME(A)) player
        (.clk, .reset(reset | rst_pl), .ce_11m(ce), .dl_we(we), .dl_addr(a), .dl_data(d), .field_start, .code_field(field), .line_start, .line,
         .wdata(wd), .wr, .rd, .rdata(q), .dav, .dak, .frame, .moving, .unmute);

    integer n = 0, nf = 0, sent = 0, lost = 0, bytes = 0, phase = 0, k = 0, n0 = 0, turns = 0, dir = 0, lf = 0, bad = 0, seed = SEED, pause = 0, df;
    logic davq = 0, firq = 0, go = 0, fresh = 0;
    logic [7:0] m [0:5];
    // the game's variables: target, frame, field flag 6C, ages 5F and 60, last command
    integer T = A, cur = 0, ageF = 255, ageA = 255;
    logic p6c = 0;
    logic [7:0] b [0:2];
    function automatic integer un(input logic [7:0] x, y, z); return x[2:0] * 10000 + y[7:4] * 1000 + y[3:0] * 100 + z[7:4] * 10 + z[3:0]; endfunction
    task cmd(input integer f); begin b[0] = 8'hF0 | (f / 10000); b[1] = {4'((f / 1000) % 10), 4'((f / 100) % 10)}; b[2] = {4'((f / 10) % 10), 4'(f % 10)}; end endtask
    task decide; begin
        if (ageF < 255) ageF = ageF + 1;
        if (ageA < 255) ageA = ageA + 1;
        if (fresh) begin
            if (m[0][7:4] == 4'hF)      begin ageF = 0; p6c = 1; cur = un(m[0], m[1], m[2]); end
            else if (m[0][7:4] == 4'hA) begin ageA = 0; p6c = 0; cur = un(m[0], m[1], m[2]); end
            else if ({b[0], b[1]} != 0) cur = -9;
            else if (p6c) cur = cur + 1;
        end
        fresh = 0; p6c = ~p6c; b[0] = 0; b[1] = 0; b[2] = 0;
        if (~p6c) begin if (cur == T + 1) begin b[1] = 8'hF0; b[2] = 1; end else if (cur != T && ageF == 0) cmd(T + 1); end
        else      begin if (cur == T)     begin b[1] = 8'hF0; b[2] = 1; end else if (cur + 1 != T && ageA == 0) cmd(T); end
    end endtask
    always @(posedge clk) begin
        davq <= dav;
        if (dav & ~davq) firq = 1;
        if (nf >= 4 && line_start && line == 0) rst_pl <= 0;
        if (nf >= 4 && line_start && line == SEND) go = 1;
        if (field_start) begin
            nf = nf + 1; bytes = 0; df = int'(frame) - lf;
            if (df > 5 || df < -5) begin if (dir != 0 && (df > 0) != (dir > 0)) turns = turns + 1; dir = df; end
            lf = frame;
            if (phase == 0) begin if (cur > 0 && (ageF == 0 || ageA == 0) && nf > 40) begin phase = 2; pause = 10; end end
            else if (phase == 1) begin
                if (cur == T && (ageF <= 1 || ageA <= 1)) begin
                    $display("%0s to %0d from %0d: %0d fields, %0d turns", nf - n0 > MAXF ? "SLOW" : "ok", T, n, nf - n0, turns);
                    if (nf - n0 > MAXF) bad = bad + 1;
                    phase = 2; pause = 8 + $urandom(seed) % 40; seed = seed + 7; k = k + 1;
                end else if (nf - n0 > 3 * MAXF) begin $display("FAIL to %0d from %0d never arrived, frame %0d", T, n, frame); $finish; end
                else if (nf - n0 > MAXF && (nf & 3) == 0) $display("  field %0d frame %0d cmd %02x%02x%02x", nf - n0, frame, b[0], b[1], b[2]);
            end else if (pause != 0) pause = pause - 1;
            else if (k == N) begin $display("%s A %0d B %0d, %0d searches, %0d commands sent, %0d refused", bad ? "FAIL" : "PASS", A, B, k, sent, lost); $finish; end
            else begin n = frame; T = (k & 1) ? A - SPAN + $urandom(seed) % (2 * SPAN) : B; seed = seed + 13; n0 = nf; turns = 0; dir = 0; phase = 1; end
        end
    end

    task us(input integer t); repeat (t * US) @(posedge clk); endtask
    task strobe; begin @(posedge clk) #1 rd = 1; @(posedge clk) #1 rd = 0; end endtask
    integer w, i;
    logic ok;
    task poll(input logic want_dav); begin
        ok = 0; w = 0;
        while (!ok && w < 16) begin us(8); w = w + 1; ok = want_dav ? dav : dak; end
    end endtask
    logic [7:0] img [0:'h47FFF];
    integer fd, got;
    initial begin
        fd = $fopen("fx.bin", "rb"); got = $fread(img, fd); $fclose(fd);
        for (int k = 0; k < 2048; k++) begin @(negedge clk); we = 1; a = k; d = img['h1A000 + k]; end
        @(negedge clk) we = 0; reset = 0;
    end
    initial begin
        b[0] = 8'h00; b[1] = 8'hF0; b[2] = 8'h01;
        forever begin
            @(posedge clk);
            if (go) begin
                go = 0; decide; us(5); strobe; i = 0; ok = 1;
                while (i < 3 && ok) begin wd = b[i]; us(3); #1 wr = 1; @(posedge clk) #1 wr = 0; poll(0); i = i + 1; end
                if (ok) sent = sent + 1; else lost = lost + 1;
                strobe;
            end else if (firq) begin
                us(25); i = 0; ok = 1;
                while (i < 6 && ok) begin poll(1); if (ok) begin m[i] = q; strobe; i = i + 1; us(6); end end
                fresh = ok;
                strobe; us(5); firq = 0; us(20);
            end
        end
    end
endmodule

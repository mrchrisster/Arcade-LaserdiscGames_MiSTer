`timescale 1ns/1ps
//============================================================================
// fx_player_tb.sv - the player's own program against an imitation of the game's two
// interrupt handlers (three command bytes at line SEND, six status bytes at each DAV).
// Released from reset at line REL. Measures how many fields pass until the frame codes
// arrive in every field. Needs fx.bin (tools/fx/image.py). PASS: 20 fields in a row.
//============================================================================
module fx_player_tb;
    parameter int REL = 0, SEND = 129, FIRST = 1000, NF = 300;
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
    ldp_22vp931 #(.CLKS_PER_US(US), .XTAL_DIV(0), .FIRST_FRAME(FIRST)) player
        (.clk, .reset(reset | rst_pl), .ce_11m(ce), .dl_we(we), .dl_addr(a), .dl_data(d), .field_start, .code_field(field), .line_start, .line,
         .wdata(wd), .wr, .rd, .rdata(q), .dav, .dak, .frame, .moving, .unmute);

    integer nf = 0, first = -1, run = 0, sent = 0, lost = 0, bytes = 0;
    logic code = 0, davq = 0, firq = 0, go = 0;
    always @(posedge clk) begin
        davq <= dav;
        if (dav & ~davq) firq = 1;
        if (nf >= 4 && line_start && line == REL) rst_pl <= 0;
        if (nf >= 4 && line_start && line == SEND) go = 1;
        if (rd) begin
            if (bytes == 0 && (q == 8'hF8 || q == 8'hA8)) code = 1;
            bytes = bytes + 1;
        end
        if (field_start) begin
            nf = nf + 1;
            run = code ? run + 1 : 0;
            if (code && first < 0) first = nf;
            code = 0; bytes = 0;
            if (run == 20 || nf == NF) begin
                $display("%s REL %0d: first code %0d fields after the start, steady after %0d, commands %0d sent %0d refused",
                         run == 20 ? "PASS" : "FAIL", REL, first < 0 ? -1 : first - 4, nf - 24, sent, lost);
                $finish;
            end
        end
    end

    task us(input integer t); repeat (t * US) @(posedge clk); endtask
    task strobe; begin @(posedge clk) #1 rd = 1; @(posedge clk) #1 rd = 0; end endtask
    integer w, i;
    logic ok;
    logic [7:0] b [0:2];
    task poll(input logic want_dav); begin
        ok = 0; w = 0;
        while (!ok && w < 16) begin us(8); w = w + 1; ok = want_dav ? dav : dak; end
    end endtask
    logic [7:0] img [0:'h47FFF];
    integer fd, n;
    initial begin
        fd = $fopen("fx.bin", "rb"); n = $fread(img, fd); $fclose(fd);
        for (int k = 0; k < 2048; k++) begin @(negedge clk); we = 1; a = k; d = img['h1A000 + k]; end
        @(negedge clk) we = 0; reset = 0;
    end
    initial begin
        b[0] = 8'h00; b[1] = 8'hF0; b[2] = 8'h01;
        forever begin
            @(posedge clk);
            if (go) begin
                go = 0; us(700); strobe; i = 0; ok = 1;
                while (i < 3 && ok) begin wd = b[i]; us(3); #1 wr = 1; @(posedge clk) #1 wr = 0; poll(0); i = i + 1; end
                if (ok) begin sent = sent + 1; b[1] = 0; b[2] = 0; end else lost = lost + 1;
                strobe;
            end else if (firq) begin
                us(25); i = 0; ok = 1;
                while (i < 6 && ok) begin poll(1); if (ok) begin strobe; i = i + 1; us(6); end end
                strobe; us(5); firq = 0; us(20);
            end
        end
    end
endmodule

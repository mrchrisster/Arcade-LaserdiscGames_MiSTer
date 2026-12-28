// Replays register writes recorded in MAME into the four POKEYs and the TMS5220 and writes their outputs (raw, 22.4 kHz).
// regs.txt: time in 1.79 MHz cycles, P / R, address, data (hex). +cycles=N
`timescale 1ns/1ps
module chips_tb;
    logic clk = 0; always #5 clk = ~clk;                    // one clk per 1.79 MHz cycle
    logic reset = 1; integer t = 0, fd, fo, n, at, a, d, cyc; logic [7:0] k; logic have = 0;
    logic we = 0; logic [10:0] pa = 0; logic [7:0] pd = 0; wire [5:0] s [0:3];
    genvar i; generate for (i = 0; i < 4; i++) begin : p
        pokey pk (.clk, .reset, .ce(1'b1), .cs(pa[10:9] == 2'(i)), .we, .a(pa[3:0]), .din(pd), .q(), .snd(s[i])); end endgenerate
    // speech: 14.3 / 2 / 11 MHz = 4 / 11 of the CPU clock; 2.75 clks per ce are enough for the filter
    wire tclk = clk; logic [5:0] ta = 0; logic tce = 0;
    always @(posedge tclk) begin tce <= (ta >= 6'd7); ta <= (ta >= 6'd7) ? ta - 6'd7 : ta + 6'd4; end
    logic [7:0] pai = 8'hFF, pbi = 8'hFF, pao = 0, pbo = 0; wire rdy; wire signed [13:0] sp; logic [7:0] dirA = 0, dirB = 0;
    wire [7:0] A = (pao & dirA) | ~dirA, B = (pbo & dirB) | ~dirB;
    tms5220 tms (.clk(tclk), .reset(reset | A[5]), .ce(tce), .ws_n(ws), .rs_n(1'b1), .din(wb), .q(), .ready_n(rdy), .int_n(), .snd(sp));
    // like the sound program: a byte goes out when the chip is ready for it, not at MAME's moment
    logic [7:0] fq [0:4095], wb = 0; integer fh = 0, ft = 0, wt = 0; logic ws = 1, a0 = 1;
    always @(negedge clk) begin
        a0 <= A[0]; if (a0 && !A[0]) begin fq[ft % 4096] = B; ft = ft + 1; end
        if (A[5]) begin fh = ft; ws = 1; wt = 0; end
        else if (wt != 0) begin wt = wt - 1; if (wt == 20) ws = 1; end
        else if (fh != ft && !rdy) begin wb = fq[fh % 4096]; fh = fh + 1; ws = 0; wt = 40; end
    end
    initial begin
        if (!$value$plusargs("cycles=%d", cyc)) cyc = 1000; fd = $fopen("regs.txt", "r"); fo = $fopen("chips.raw", "wb"); #100 reset = 0;
    end
    logic [8:0] sum0 = 0, sum1 = 0, sum2 = 0, sum3 = 0; logic signed [15:0] spv;
    always @(negedge clk) if (!reset) begin
        t = t + 1; we = 0;
        if (!have) begin n = $fscanf(fd, "%d %c %h %h\n", at, k, a, d); have = (n == 4); end
        if (have && t >= at) begin have = 0;
            if (k == "P") begin we = 1; pa = {a[12:11], a[8:0]}; pd = d; end
            else if (a[2]) ; else case (a[1:0]) 0: pao = d; 1: dirA = d; 2: pbo = d; 3: dirB = d; endcase end
        if (t % 8 == 0) begin spv = sp; $fwrite(fo, "%c%c%c%c%c%c%c%c", (sum0 + s[0]) >> 3, (sum1 + s[1]) >> 3, (sum2 + s[2]) >> 3, (sum3 + s[3]) >> 3, spv[7:0], spv[15:8], {7'd0, rdy}, A); sum0 = 0; sum1 = 0; sum2 = 0; sum3 = 0; end
        else begin sum0 = sum0 + s[0]; sum1 = sum1 + s[1]; sum2 = sum2 + s[2]; sum3 = sum3 + s[3]; end
        if (t >= cyc) begin $fclose(fo); $display("PASS ran"); $finish; end
    end
endmodule

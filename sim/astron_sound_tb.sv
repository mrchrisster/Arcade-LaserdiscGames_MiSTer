// Renders the effects of rtl/boards/astron/astron_sound.sv. +PA=idle byte +CODE=0..5 or F +MS=length; 50 kHz raw samples.
`timescale 1ns/1ps
module astron_sound_tb;
    reg clk = 0, rst = 0; reg [7:0] pa; integer f, ms, code, idle, n = 0; wire signed [15:0] s; wire [7:0] dg;
    always #12.5 clk = ~clk;      // 40 MHz
    astron_sound #(.CLK_HZ(32'd40_000_000)) d(.clk(clk), .reset_n(rst), .pa(pa), .sound(s), .disc_gain(dg));
    always @(posedge clk) if (d.t50) begin $fwrite(f, "%c%c", s[7:0], s[15:8]); n = n + 1; if (n == ms * 50) begin $display("END code %0d disc_gain %0d", code, dg); $fclose(f); $finish; end end
    always @(posedge clk) if (rst && ^s === 1'bx) begin $display("X on sound"); $finish; end
    initial begin
        if (!$value$plusargs("MS=%d", ms)) ms = 300; if (!$value$plusargs("CODE=%d", code)) code = 0; if (!$value$plusargs("PA=%h", idle)) idle = 8'h40;
        f = $fopen("out.raw", "wb"); pa = 0; repeat (8) @(posedge clk); rst = 1; repeat (40) @(posedge clk);
        pa = idle; repeat (800000) @(posedge clk);           // 20 ms
        if (code < 15) begin pa = idle | (~code & 8'h0F); repeat (100) @(posedge clk); pa = idle; end
    end
endmodule

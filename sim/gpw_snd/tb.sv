`timescale 1ns/1ps
module tb;
  reg clk=0, rst=0; always #5 clk=~clk;
  reg da01=0, dac=0, ign=0, gear=0; reg [7:0] d=0; reg gl=1;
  wire req; wire [17:1] addr; reg valid=0; reg [15:0] rdata; wire signed [15:0] snd;
  reg [15:0] mem [0:65535]; reg nomagic=0;
  initial $readmemh("snd.hex", mem);
  gpw_sound #(.CLK_HZ(32'd2_205_000)) dut(.clk(clk),.reset_n(rst),.da01_wr(da01),.dac_wr(dac),.ign_clr(ign),
     .gear_evt(gear),.wr_data(d),.gear_low(gl),.rd_req(req),.rd_addr(addr),.rd_valid(valid),.rd_data(rdata),.sound(snd));
  // memory with 7-cycle latency
  reg [3:0] lat=0; reg [16:0] la;
  always @(posedge clk) begin valid<=0;
    if (req) begin lat<=7; la<=addr; end
    else if (lat!=0) begin lat<=lat-1; if (lat==1) begin valid<=1; rdata<= (nomagic && la==0) ? 16'h0 : mem[la]; end end
  end
  task w01(input [7:0] v); begin @(posedge clk); da01<=1; d<=v; @(posedge clk); da01<=0; repeat(3) @(posedge clk); end endtask
  task wdac(input [7:0] v); begin @(posedge clk); dac<=1; d<=v; @(posedge clk); dac<=0; repeat(3) @(posedge clk); end endtask
  // count ticks a given level is on output (100 clocks per tick at 2.205MHz/22050)
  integer ticks; integer lev;
  task measure(input integer n); integer j; begin
     ticks=0; lev=0;
     for (j=0;j<n;j=j+1) begin repeat(100) @(posedge clk); if (snd != -16'sd12288) begin ticks=ticks+1; lev=snd+12288; end end
  end endtask
  initial begin
    repeat(5) @(posedge clk); rst=1;
    // roar (k9, val 100, len 190) needs 7 writes
    repeat(6) w01(8'hF5); measure(20); $display("after 6 F5: ticks=%0d (expect 0)", ticks);
    w01(8'hF5); measure(300); $display("roar: ticks=%0d (expect ~190) level=%0d (expect 100*64=6400)", ticks, lev);
    // engine: first 10 fires silent
    repeat(70) w01(8'hFE); measure(300); $display("engine first 10 fires: ticks=%0d (expect 0)", ticks);
    repeat(7) w01(8'hFE); measure(300); $display("engine 11th fire (low gear -> eng2 k1 val 20 len 110): ticks=%0d level=%0d (expect 110, 1280)", ticks, lev);
    gl=0; repeat(7) w01(8'hFE); measure(300); $display("engine high gear -> eng1 (val 10 len 100): ticks=%0d level=%0d (expect 100, 640)", ticks, lev);
    // overlap: crash then dink -> sum
    wdac(8'h90); wdac(8'h12); measure(3); $display("crash+dink overlap level=%0d (expect (30+70)*64=6400)", lev); measure(300);
    // crash resets ign -> engine silent again
    repeat(7) w01(8'hFE); measure(300); $display("engine after crash: ticks=%0d (expect 0)", ticks);
    // flush: start roar then signal flushes it
    repeat(7) w01(8'hF5); measure(10); repeat(7) w01(8'hEC); measure(2); $display("signal after flush level=%0d (expect 50*64=3200)", lev);
    measure(300);
    // gear sample missing (len 0) -> silent
    @(posedge clk); gear<=1; @(posedge clk); gear<=0; measure(50); $display("gear (missing): ticks=%0d (expect 0)", ticks);
    // 8 voices of tires: saturate at 6 voices, check clamp
    repeat(56) w01(8'hDC); measure(3); $display("tires x8 level=%0d (6 voices x 80*64=30720 -> clamp 12287)", lev); measure(300);
    nomagic=1; repeat(7) w01(8'hF5); measure(300); $display("no magic: ticks=%0d (expect 0)", ticks);
    $finish;
  end
endmodule

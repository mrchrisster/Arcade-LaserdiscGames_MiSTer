// dl_quick_start: real program bytes around the waits, all programs, packed or not, option off and on.
`timescale 1ns/1ps
module dl_quick_start_tb;
reg clk=0;always #5 clk=~clk;
reg wr=0;reg [24:0] da=0;reg [7:0] dd=0;reg opt=0,en=1;reg m1=0;reg [15:0] a=0;reg [7:0] rq=0;wire [7:0] q;
reg [7:0] rom[0:8191];integer i,t,bad=0,diff;
dl_quick_start u(.clk(clk),.dl_wr(wr),.dl_addr(da),.dl_data(dd),.option(opt),.enable(en),.addr(a),.m1_fetch(m1),.rom_q(rq),.q(q));
always @(posedge clk) rq<=rom[a[12:0]];
task load(input integer kind,input integer packed_);   // 0 Dragon's Lair, 1 Space Ace, 2 another revision
begin
  for(i=0;i<8192;i=i+1) rom[i]=(i*7+3);
  if(kind<2) begin rom['h121A]=8'h3E;rom['h121B]=packed_?8'h00:8'hF0;rom['h121C]=8'hCD; end
  if(kind<2) begin rom['h11AF]=8'h11;rom['h11B0]=8'hFF;rom['h11B1]=8'hFF;rom['h11C7]=8'h3E;rom['h11C8]=8'h30;rom['h11C9]=8'hBA;rom['h11D1]=8'h3E;rom['h11D2]=8'h32;rom['h11D3]=8'hBA; end
  if(kind==0) begin rom['h1234]=8'h3E;rom['h1235]=packed_?8'h30:8'hF0;rom['h1236]=8'hCD;rom['h1239]=8'hE1;rom['h123A]=8'h02; end
  if(kind==1) begin rom['h1234]=8'h3E;rom['h1235]=8'h01;rom['h1236]=8'hCD;rom['h1239]=8'h3E;rom['h123A]=packed_?8'h30:8'hF0;rom['h123B]=8'hCD; end
  if(kind==2) begin rom['h121B]=8'hF0;rom['h1235]=8'hF0;rom['h123A]=8'h30; end
  for(i=0;i<8192;i=i+1) begin @(negedge clk);wr=1;da=i;dd=rom[i]; end
  @(negedge clk);wr=0;
end endtask
task check(input integer kind,input integer o,input integer e,input integer op); reg [7:0] x;
begin
  opt=o;en=e;diff=0;
  for(i=0;i<8192;i=i+1) begin
    // op: every byte is read as the operand of an opcode at i-1; otherwise as data of a checksum loop at 0200
    @(negedge clk);a=op?i-1:16'h0200;m1=1;@(negedge clk);@(negedge clk);m1=0;a=i;@(posedge clk);#1;
    x=rom[i];
    if(e && kind<2) begin if(i=='h121B) x=(o&&op)?8'h00:8'hF0; if(i==(kind?'h123A:'h1235)) x=(o&&op)?8'h04:8'hF0;
      if(o&&op) begin if(i=='h11B0) x=8'h00; if(i=='h11C8) x=8'h01; if(i=='h11D2) x=8'h03; end end
    if(q!==x) begin bad=bad+1;if(bad<9)$display("BAD kind %0d opt %0d en %0d addr %h got %h want %h",kind,o,e,i,q,x); end
    if(q!==rom[i]) diff=diff+1;
  end
  $display("kind %0d option %0d enable %0d as %0s: %0d bytes differ from the loaded program",kind,o,e,op?"operand":"data",diff);
end endtask
initial begin
  for(t=0;t<6;t=t+1) begin load(t/2,t%2);check(t/2,0,1,1);check(t/2,1,1,1);check(t/2,1,1,0);check(t/2,0,1,0);check(t/2,1,0,1); end
  if(bad==0) $display("PASS"); else $display("FAIL %0d",bad);$finish;
end
endmodule

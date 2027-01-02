// Thayer's Quest name skip: only the 24 listed bytes change, and only after 176C was fetched with the option on.
`timescale 1ns/1ps
module tq_name_skip_tb;
reg clk=0; always #5 clk=~clk;
reg rst_n=0, opt=0, tq=1, m1=0; reg [15:0] a=0; reg [7:0] rq=0; wire [7:0] q;
wire [7:0] rom = a[7:0]^a[15:8]^8'h5A;
always @(posedge clk) rq<=rom;
tq_name_skip dut(.clk(clk),.reset_n(rst_n),.option(opt),.is_thayers(tq),.addr(a),.m1_fetch(m1),.rom_q(rq),.q(q));
reg [7:0] ex [0:23]; integer i,n,err=0; reg [7:0] want; reg inp;
task scan(input patched, input [8*20:1] nm); begin
  n=0;
  for(i=0;i<65536;i=i+1) begin
    a=i; @(posedge clk); #1;
    inp = patched && ((i>=16'h8EA&&i<=16'h8EB)||(i>=16'h178B&&i<=16'h17A0));
    want = !inp ? (a[7:0]^a[15:8]^8'h5A) : i<16'h1000 ? ex[i-16'h8EA] : ex[i-16'h178B+2];
    if(inp) n=n+1;
    if(q!==want) begin err=err+1; if(err<9) $display("%0s: %h is %h, want %h",nm,a,q,want); end
  end
  $display("%0s: %0d patched bytes, %0d errors",nm,n,err);
end endtask
task fetch(input [15:0] x); begin a=x; m1=1; @(posedge clk); #1; m1=0; end endtask
initial begin
  {ex[0],ex[1]}=16'h1831;
  {ex[2],ex[3],ex[4],ex[5],ex[6],ex[7],ex[8],ex[9],ex[10],ex[11],ex[12],ex[13],ex[14],ex[15]}=112'h219917114AA6010800EDB0C3F417;
  ex[16]=7; {ex[17],ex[18],ex[19],ex[20],ex[21],ex[22],ex[23]}="TRAYDOR";
  repeat(3) @(posedge clk); #1 rst_n=1;
  scan(0,"option off");
  opt=1; scan(0,"on, not taken yet");
  fetch(16'h176C); scan(1,"taken");
  opt=0; scan(1,"off, still running");
  fetch(16'h176C); scan(0,"off, next start");
  opt=1; fetch(16'h176C); rst_n=0; @(posedge clk); #1 rst_n=1; scan(0,"after reset");
  tq=0; fetch(16'h176C); scan(0,"other game");
  if (err) $display("FAIL"); else $display("PASS"); $finish;
end
endmodule

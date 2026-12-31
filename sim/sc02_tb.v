`timescale 1ns/1ps
// plays register writes into sc02_core and writes every output sample; see run_sc02_sim.sh
module sc02_tb;
reg clk=0; always #62.5 clk=~clk;   // 8 MHz
reg xck=0; reg rst=0;
real XH=500.0;
always #(XH) xck=~xck;
reg [7:0] d=0; reg [2:0] rs=0; reg rw=1, cs=0; wire ar_n; wire signed [15:0] pcm; wire val;
sc02_core u(.clk(clk),.rst_n(rst),.d_in(d),.rs(rs),.r_w(rw),.cs0(cs),.cs1_n(1'b0),.pd_rst_n(1'b1),.xck(xck),.ar_n(ar_n),.audio_pcm(pcm),.audio_valid(val),.d7_out(),.d7_oe(),.ar_oe());
task wr(input [2:0] a,input [7:0] v); begin @(posedge clk); rs=a;d=v;rw=0;cs=1; repeat(6)@(posedge clk); cs=0; repeat(3)@(posedge clk); rw=1; repeat(6)@(posedge clk); end endtask
integer f,o,n,a,v,w; reg [1023:0] fn;
integer k; 
// when each write takes effect, in XCK cycles: the model replays these
integer xc=0, lg, lw=0; reg [2:0] la; reg [7:0] lv;
initial lg=$fopen("sim/sc02_out/writes.txt","w");
always @(posedge clk) begin if(rst&&u.xck_en) xc<=xc+1;
  if(rst&&u.u_regs.wr_stb) begin la=u.u_regs.s_rs1; lv=u.u_regs.s_d1; $fwrite(lg,"%0d %0d %h\n",xc+u.xck_en,la,lv); end end
reg vd=0; always @(posedge clk) begin vd<=val; if(vd) $fwrite(o,"%0d\n",pcm); end
initial begin if(!$value$plusargs("in=%s",fn)) $finish; f=$fopen(fn,"r"); if(!$value$plusargs("out=%s",fn))$finish; o=$fopen(fn,"w");
 #5000 rst=1; #20000;
 while($fscanf(f,"%d %d %h",w,a,v)==3) begin
   if(w) begin k=0; while(ar_n && k<1600000) begin @(posedge clk); k=k+1; end end
   wr(a,v); end
 k=0; while(ar_n && k<1600000) begin @(posedge clk); k=k+1; end
 $finish; end
endmodule

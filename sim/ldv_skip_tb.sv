`timescale 1ns/1ps
// Run from repo root with Icarus (-g2012 -Irtl/ldp). Exercise actual
// LD-V1000 PPI pins and follower. No player ROM or game assets required.
module ldv_skip_tb #(parameter integer MHZ=1);
localparam integer STEP=50*MHZ;
localparam integer WARMUP=900*MHZ;
`include "ldp_bus.svh"
reg clk=0, rst=0, tick=0, run=1;
always #5 clk=~clk;
reg [7:0] pc=2, pa=0;
wire fetch,valid,vbi_ready;
wire [16:0] frame,track;
ldv_mech #(.CLK_HZ(MHZ*1000000),.LEADIN(0)) mech(
 .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .clk(clk),.reset_n(rst),.run(run),.film(1'b0),.field_tick(tick),
 .last_frame(17'd54000),.ppi0_pa(pa),.ppi0_pc(pc),.ppi1_pb(8'h6c),
 .vbiready(vbi_ready),.vbi_consume(vbi_ready),.fetch_done(fetch),.frame_valid(valid),.frame(frame),.track(track));
wire action;
wire [3:0] op;
wire [16:0] arg;
reg [16:0] pos;
ldv_follow follower(.clk(clk),.reset_n(rst),.enable(run),.fetch_done(fetch),
 .frame_valid(valid),.frame(frame),.track(track),.video_on(1'b1),
 .aud_en1(1'b1),.aud_en2(1'b1),.t_mode(M_PLAY),.t_frame(pos),
 .fw_status(8'he4),.pic_code(17'd0),.cmd_action(action),.cmd_op(op),.cmd_arg(arg));
integer count,errors=0,cases=0,first,reads;
integer vbi_events;
reg vbi_expected;
always @(posedge clk) begin
 vbi_expected = rst && run && mech.fpos_run && mech.fpos==mech.VBI_AT;
 #1;
 if(vbi_expected) begin
   if(vbi_ready!==1'b1) $fatal(1,"VBI missed its scheduled field");
   vbi_events=vbi_events+1;
 end
end
always @(negedge clk) if (rst) begin
 if(fetch) reads=reads+1;
 if(action) begin
   if(!count) first=(op==OP_SKIP)?arg:-op;
   count=count+1;
 end
end
task cycles(input integer n);
 repeat(n) @(negedge clk);
endtask
task field_pulse;
 begin tick=1; cycles(1); tick=0; end
endtask
// Three normal field samples establish PLAY. The fourth fetch advances
// one track naturally. Vary the start of an N-track outward jump relative
// to that fetch. Model the transport at the pre-advance frame.
task check_jump(input integer n,input integer before_fetch);
 integer delay_to_tick,g;
 begin
 g=(n+36)/42;   // revolutions the disc gains during the jump (ldv_mech MJ_SPIRAL, MJ_SETTLE)
 rst=0; pc=2; pos=1; pa=n; cycles(5); rst=1;
 count=0; first=0; reads=0; vbi_events=0;
 field_pulse(); cycles(WARMUP); pos=2;
 field_pulse(); cycles(WARMUP);
 field_pulse(); cycles(WARMUP);
 pc=3; cycles(1);
 delay_to_tick=before_fetch-mech.FETCH_AT-1;
 if(delay_to_tick>=0) begin
   pc=1; cycles(delay_to_tick); field_pulse();
 end else begin
   field_pulse(); cycles(-delay_to_tick-1); pc=1;
 end
 // A paused mechanism must retain the deferred sample.
 if(before_fetch==5) begin
   cycles(mech.FETCH_AT+15); run=0; cycles(31); run=1;
 end
 cycles(n*STEP+WARMUP);
 cases=cases+1;
 if(count!==1 || first!==n+1+g || reads!==4 || frame!==n+3+g || vbi_events!==4) begin
   errors=errors+1;
   if(errors<=4 || (n==80 && before_fetch==1105*MHZ) || (n==90 && before_fetch==555*MHZ))
     $display("jump=%0d lead=%0d clocks expected=%0d first=%0d actions=%0d reads=%0d final=%0d",n,before_fetch,n+1+g,first,count,reads,frame);
 end
 // Accept the landing and check for a spurious follow-up seek, step or stop.
 pos=n+3+g;
 field_pulse(); cycles(WARMUP);
 pos=n+4+g;
 field_pulse(); cycles(WARMUP);
 if((first==n+1+g && count!==1) || reads!==6 || frame!==n+4+g || vbi_events!==6)
   $fatal(1,"playback did not stay synchronized after jump=%0d lead=%0d",n,before_fetch);
 end
endtask
integer n;
initial begin
 if(!$test$plusargs("trace_only")) for(n=10;n<=100;n=n+10) begin
   check_jump(n,n*STEP+20);
   check_jump(n,n*STEP);
   check_jump(n,n*STEP-1);
   check_jump(n,n*STEP/2);
   check_jump(n,n*STEP+1);
   check_jump(n,n*STEP-2);
   check_jump(n,n*STEP-3);
   check_jump(n,n*STEP-4);
   check_jump(n,5);
   check_jump(n,0);
 end
 // Also check jumps starting on field 0 (adv_now == 0 on the next fetch):
 // they must land the same N + 1 + g tracks ahead as field 1 jumps.
 if(!$test$plusargs("trace_only")) for(n=10;n<=100;n=n+10) begin
   rst=0; pc=2; pos=1; pa=n; cycles(5); rst=1;
   count=0; first=0; reads=0; vbi_events=0;
   field_pulse(); cycles(WARMUP); pos=2;
   field_pulse(); cycles(WARMUP);
   field_pulse(); cycles(WARMUP);
   field_pulse(); cycles(WARMUP); pos=3;
   pc=3; cycles(1); pc=1;
   cycles(n*STEP/2); field_pulse();
   cycles(n*STEP+WARMUP);
   cases=cases+1;
   if(count!==1 || first!==n+1+(n+36)/42 || reads!==5 || frame!==n+4+(n+36)/42 || vbi_events!==5) begin
     errors=errors+1;
     $display("f0 jump=%0d expected=%0d first=%0d actions=%0d reads=%0d final=%0d",
       n, n+1+(n+36)/42, first, count, reads, frame);
   end
 end
 check_jump(80,1105*MHZ);
 check_jump(90,555*MHZ);
 if(errors) $fatal(1,"%0d of %0d jumps failed",errors,cases);
 $display("PASS: %0d PPI jump/field alignments",cases);
 $finish;
end
endmodule

// Reads the line back like the Arduino board: 8N1, three bytes a message.
`timescale 1ns/1ps
module scoreboard_tx_tb;
reg clk=0; always #500 clk=~clk;                 // 1 MHz, 19200 baud = 52 clocks
reg en=0, ace=0; reg [63:0] d; reg [1:0] sk=0; wire tx;
scoreboard_tx #(.CLK_HZ(1_000_000)) u(.clk(clk),.enable(en),.ace(ace),.digits(d),.skill(sk),.tx(tx));
reg [7:0] shown[0:15]; reg [7:0] lamp=8'hFF; integer msgs=0, bad=0, n=0, i; reg [7:0] b, m[0:2];
initial forever begin
    @(negedge tx); #(52083/2); if (tx) bad=bad+1;
    for (i=0;i<8;i=i+1) begin #52083; b[i]=tx; end
    #52083; if (!tx) bad=bad+1;
    m[n]=b; n=n+1;
    if (n==3) begin n=0; msgs=msgs+1;
        if (m[0]==0 && m[1]<16) shown[m[1]]=m[2]; else if (m[0]==1) lamp=m[2]; else bad=bad+1; end
end
integer k, err=0;
task expect_text(input [127:0] s, input [255:0] what);
    begin for (k=0;k<16;k=k+1) if (shown[k]!==s[(15-k)*8 +: 8]) begin err=err+1; $display("FAIL %0s digit %0d = %h",what,k,shown[k]); end
    $display("%0s: %0d messages",what,msgs); end
endtask
integer m0;
initial begin
    for (k=0;k<16;k=k+1) shown[k]=0;
    // address order: player 1 = 012345, lives 5 and blank, player 2 = -ehlp9, credits 02
    d={4'd2,4'd0, 4'd9,4'hE,4'hD,4'hC,4'hB,4'hA, 4'hF,4'd5, 4'd5,4'd4,4'd3,4'd2,4'd1,4'd0};
    #1000000; if (tx!==1 || msgs!=0) begin err=err+1; $display("FAIL not quiet when off"); end
    en=1; #40_000_000; expect_text("012345-ehlp95 02","start");
    m0=msgs; d[3:0]=4'd7; #5_000_000; expect_text("712345-ehlp95 02","one digit"); if (msgs!=m0+1) begin err=err+1; $display("FAIL %0d messages for one digit",msgs-m0); end
    for (k=0;k<16;k=k+1) shown[k]=0;             // board unplugged and back
    #2_000_000_000; #40_000_000; expect_text("712345-ehlp95 02","plugged in later");
    if (lamp!==8'hFF) begin err=err+1; $display("FAIL lamp message in Dragon's Lair"); end
    ace=1; sk=3; d[15:12]=4'hC; d[31:28]=4'hC; #40_000_000;
    expect_text("712345-ehlp95 02","Space Ace, C not shown"); if (lamp!==1) begin err=err+1; $display("FAIL ace lamp %h",lamp); end
    sk=1; #5_000_000; if (lamp!==2) begin err=err+1; $display("FAIL cadet lamp %h",lamp); end
    sk=2; #5_000_000; if (lamp!==4) begin err=err+1; $display("FAIL captain lamp %h",lamp); end
    $display("%s, framing errors %0d", (err==0 && bad==0) ? "PASS" : "FAIL", bad); $finish;
end
endmodule

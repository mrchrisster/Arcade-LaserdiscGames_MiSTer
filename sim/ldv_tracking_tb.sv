`timescale 1ns/1ps
// LD-V1000 VRT-018-0 pp. 11-12, fig. 2-12. Exercise the player CPU
// memory interface, including both real 8255s. No ROM is needed.
module ldv_tracking_tb;
    import chip_pool_pkg::*;
    reg clk=0, reset_n=0, downloading=0, paused=0;
    always #5 clk=~clk;
    z80_o_t bus;
    wire z80_i_t cpu;
    wire [16:0] track;
    wire ready;
    ldv1000_fw #(.CLK_HZ(5000000)) dut (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .clk(clk), .reset_n(reset_n), .pause(paused), .sel(1'b1),
        .cmd_stb(1'b0), .cmd_byte(8'hff), .cmd_oe(1'b0), .f2_ack_en(1'b0), .status_rd(1'b0),
        .search_done(1'b0), .autostop_done(1'b0), .field_phase(22'd0),
        .curr_frame(17'd1), .t_mode(3'd2), .field_tick(1'b0),
        .disc_last_frame(17'd54000), .film(1'b0),
        .ioctl_download(downloading), .ioctl_index(8'd0), .ioctl_addr(25'd0),
        .ioctl_dout(8'd0), .ioctl_wr(downloading),
        .z80_o(bus), .z80_i(cpu), .z80_rst_n(ready), .dbg_track(track)
    );
    task automatic wr(input [15:0] addr, input [7:0] data);
        begin
            bus='1; bus.a=addr; bus.dout=data;
            bus.mreq_n=0; bus.wr_n=0;
            repeat(2) @(negedge clk);
            bus='1;
            repeat(2) @(negedge clk);
        end
    endtask
    task automatic rd(input [15:0] addr, output [7:0] data);
        begin
            bus='1; bus.a=addr; bus.mreq_n=0; bus.rd_n=0;
            @(negedge clk); data=cpu.di; bus='1;
            @(negedge clk);
        end
    endtask
    // Test the input the ISR checks at 0x0EDF. PC6 must not follow
    // counter!=0: a preset is not motion, and 0 means a 256-track jump.
    task automatic verify_pc6(input bit expected);
        reg [7:0] pins;
        begin
            rd(16'hc002,pins);
            if(pins[6] !== expected)
                $fatal(1,"PC6=%b expected %b at track %0d",pins[6],expected,track);
        end
    endtask
    task automatic jump(input integer n, input bit forward);
        integer origin, i;
        reg [7:0] left;
        begin
            origin=track;
            wr(16'hc005,forward ? 8'h6c : 8'h4c);
            wr(16'hc000,n[7:0]); wr(16'hc002,7); wr(16'hc002,6);
            verify_pc6(0);
            wr(16'hc002,4); wr(16'hc002,6);
            for(i=0;i<n;i=i+1) begin
                verify_pc6(1);
                rd(16'hc001,left);
                if(left !== ((n-i)&255)) $fatal(1,"unexpected count %d at step %d",left,i);
                if(i==0) begin
                    paused=1; repeat(270) @(negedge clk); verify_pc6(1);
                    if(track!==origin) $fatal(1,"motion while paused");
                    paused=0;
                end
                // 5 MHz * 50 us = 250 clocks per step. Sample well inside it.
                repeat(246) @(negedge clk);
            end
            verify_pc6(0); rd(16'hc001,left);
            if(left!==0 || track!==(forward ? origin+n : origin-n)+(n+36)/42)   // MJ_SPIRAL and MJ_SETTLE: the disc turns on
                $fatal(1,"jump %d from %d landed at %d, count %d",n,origin,track,left);
        end
    endtask
    integer n;
    initial begin
        bus='1; repeat(5) @(negedge clk);
        downloading=1; repeat(4) @(negedge clk);
        downloading=0; reset_n=1; repeat(4) @(negedge clk);
        if(ready!==1) $fatal(1,"player held in reset");
        wr(16'hc003,8'h8a); wr(16'hc007,8'h90); wr(16'hc002,6);
        // Mode-set clears the output latch, causing a startup PC1 falling edge.
        // Allow the initial zero-preset cycle to finish before testing commands.
        wr(16'hc005,8'h4c);
        repeat(65000) @(negedge clk);
        for(n=10;n<=100;n=n+10) jump(n,1);
        jump(256,1); jump(80,0);
        $display("PASS: LD-V1000 tracking input, preset, pause, reverse and zero-count wrap");
        $finish;
    end
endmodule

// Only the download handshake is used. All CPU reads target the 8255s.
module dpram_dc #(parameter widthad_a=8,width_a=8)(
    input clock_a,clock_b,wren_a,wren_b,
    input [widthad_a-1:0] address_a,address_b,
    input [width_a-1:0] data_a,data_b,
    output [width_a-1:0] q_a,q_b
);
    assign q_a='0; assign q_b='0;
endmodule

`timescale 1ns/1ps
// disc_size_tb.sv - the film reader asks for frames beyond 4 GB (Firefox: 54,002 frames, 5.3 GB) and not beyond the end.
module disc_size_tb;
    logic clk = 0, reset = 1, mount = 0;
    always #6.25 clk = ~clk;
    logic [63:0] size = 0;
    logic [15:0] forecast = 0;
    wire  [31:0] lba;
    wire         rd, mounted;
    ff_disc_stream dut
    (
        .clk, .reset, .deep(11'd62), .img_mounted(mount), .img_size(size), .sd_lba(lba), .sd_rd(rd), .sd_ack(1'b0), .sd_buff_addr(13'd0), .sd_buff_dout(16'd0), .sd_buff_wr(1'b0),
        .ddr_busy(1'b0), .ddr_burst(), .ddr_addr(), .ddr_dout(64'd0), .ddr_ready(1'b0), .ddr_rd(), .ddr_din(), .ddr_we(),
        .forecast, .step(11'd0), .phase(8'd0), .frame({1'b0, forecast}), .field(1'b0), .line_start(1'b0), .line(9'd30), .active(1'b0), .px(10'd0), .py(8'd0),
        .rgb(), .snd_l(), .snd_r(), .mounted, .ahead(), .miss(), .late()
    );
    integer bad = 0;
    // one mount per frame, since a request that is never answered stays
    task ask(input integer slots, input integer frame, input logic want); begin
        @(negedge clk); size = 64'd98304 * slots;  mount = 1;  @(negedge clk) mount = 0;
        forecast = 16'(frame);
        repeat (20000) @(posedge clk);
        if (rd !== want || (want && lba !== 32'((frame + 1) * 192))) begin
            bad = bad + 1;  $display("FAIL %0d slots, frame %0d: request %b block %0d", slots, frame, rd, lba);
        end
        forecast = 16'd0;  repeat (20000) @(posedge clk);
    end endtask
    initial begin
        repeat (10) @(posedge clk);  reset = 0;
        ask(54003, 1000, 1);   ask(54003, 10310, 1);  ask(54003, 10311, 1);  ask(54003, 23399, 1);
        ask(54003, 43690, 1);  ask(54003, 54001, 1);  ask(54003, 54002, 0);
        ask(65535, 65533, 1);  ask(65535, 65534, 0);  ask(30000, 29998, 1);  ask(30000, 29999, 0);
        if (bad == 0) $display("PASS film sizes up to 6 GB");
        $finish;
    end
endmodule

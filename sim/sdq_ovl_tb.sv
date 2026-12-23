// Super Don Quix-ote's text layer at the raster speed of rtl/video/ovl_line_cdc.sv (4 clocks a column, 512..575 blanking)
// on a dumped screen: vram.hex, chr.hex, prom.hex -> out.txt. sim/run_sdq_ovl_sim.py builds the inputs and compares.
`timescale 1ns/1ns
module sdq_ovl_tb;
    reg clk = 0;  always #6 clk = ~clk;
    reg reset = 0;  reg [15:0] hraw = 575, vpos = 0, vnext = 0;
    wire [23:0] rgb;  wire op;  wire [12:0] ca;  reg [7:0] cq;
    reg [7:0] chr [0:8191], v [0:1023];
    chip_pool_pkg::ram_i_t r1i;  chip_pool_pkg::ram_o_t r1o;
    always @(posedge clk) begin cq <= chr[ca]; r1o.b_q <= v[r1i.b_addr[9:0]]; r1o.a_q <= 8'd0; end
    SuperDon dut (.reset(reset), .clk_sys(clk), .score_download(1'b0), .score_upload(1'b0), .p1(8'd0), .cab(4'd0), .dsw(16'd0), .rom_data(8'd0),
        .chr_rom_a(ca), .chr_rom_q(cq), .ioctl_addr(25'd0), .ioctl_data(8'd0), .ioctl_wr(1'b0), .ioctl_index(8'd0),
        .pause(1'b1), .disc_hold(1'b0), .post_seek_frames(4'd0), .disc_2997(1'b1), .disc_leader(17'd0),
        .ovl_hpos(16'd0), .ovl_vpos(vpos), .ovl_hraw(hraw), .ovl_vnext(vnext), .ovl_flip(1'b0), .ovl_ce_pix(1'b1), .ovl_rgb(rgb), .ovl_opaque(op),
        .z80w_0_o('1), .ldp_0_o('0), .sn76489_0_o('0), .ram0_o('0), .ram1_i(r1i), .ram1_o(r1o));
    integer f, l, x, step, lines;
    initial begin
        $readmemh("chr.hex", chr); $readmemh("vram.hex", v); $readmemh("prom.hex", dut.u_prom.mem);
        lines = 240; step = 1; if ($test$plusargs("I480")) begin lines = 480; step = 2; end   // 480i: field lines 0,2,4.. then 1,3,5..
        f = $fopen("out.txt", "w"); repeat (20) @(posedge clk); reset = 1; repeat (300) @(posedge clk);
        for (l = 0; l < lines; l = l + 1) begin
            vpos = l % 240; vnext = (l + 1) % 240;
            for (x = 0; x < 576; x = x + 1) begin
                hraw = x; repeat (4) @(posedge clk);
                if (x < 512) $fwrite(f, "%c", op ? 8'h23 : 8'h2e);
                if (x < 512 && op && ^rgb === 1'bx) $display("X at %0d,%0d", l, x);
            end
            $fwrite(f, "\n"); repeat (240) @(posedge clk);
        end
        $fclose(f); $display("RESULT done"); $finish;
    end
endmodule

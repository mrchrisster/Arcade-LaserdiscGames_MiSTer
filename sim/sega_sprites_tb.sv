// rtl/gpworld/gpw_sprites.sv with real sprite graphics: renders 240 lines, one byte per column. See run_sega_sprites_sim.py
`timescale 1ns/1ps
module dpram_dc #(parameter widthad_a = 8, width_a = 8) (input clock_a, input [widthad_a-1:0] address_a, input [width_a-1:0] data_a, input wren_a, output reg [width_a-1:0] q_a,
    input clock_b, input [widthad_a-1:0] address_b, input [width_a-1:0] data_b, input wren_b, output reg [width_a-1:0] q_b);
    reg [width_a-1:0] m [0:(1<<widthad_a)-1];
    always @(posedge clock_a) begin q_a <= m[address_a]; if (wren_a) m[address_a] <= data_a; end
    always @(posedge clock_b) begin q_b <= m[address_b]; if (wren_b) m[address_b] <= data_b; end
endmodule
module sega_sprites_tb;
    reg clk = 0;  always #6.25 clk = ~clk;                          // 80 MHz
    reg reset = 0, astron;  integer ofs, w, fd, l, x, lat, hold = 0;
    reg [7:0] spr [0:2047];  reg [15:0] gfx [0:262143];
    wire [10:0] sa;  reg [7:0] sq;  wire rr;  wire [17:0] ra;  reg rv = 0;  reg [15:0] rd;
    reg [15:0] vpos = 16'd250;  reg [8:0] sx = 0;  wire [7:0] px;  reg [17:0] la = 0;
    always @(posedge clk) begin
        sq <= spr[sa];  rv <= 0;
        // the DDR port: a few clocks for the word next to the last one, more for a jump
        if (rr) begin hold = (ra == la + 1 || ra == la - 1) ? 4 : lat; la <= ra; end
        else if (hold != 0) begin hold = hold - 1; if (hold == 0) begin rv <= 1; rd <= gfx[la]; end end
    end
    gpw_sprites dut (.clk(clk), .reset(reset), .astron(astron), .spr_a(sa), .spr_q(sq), .rd_req(rr), .rd_addr(ra), .rd_valid(rv), .rd_data(rd),
        .vpos(vpos), .vnx(16'd0), .use_vnx(1'b0), .v_ofs(ofs[8:0]), .src_x(sx), .px(px));
    integer busy_max = 0, n;
    initial begin
        astron = $test$plusargs("ASTRON");  if (!$value$plusargs("LAT=%d", lat)) lat = 30;
        ofs = astron ? 16 : -12;  w = astron ? 256 : 360;
        $readmemh("spr.hex", spr);  $readmemh("gfx.hex", gfx);  fd = $fopen("out.bin", "wb");
        repeat (20) @(posedge clk);  reset = 1;  @(posedge clk);
        for (l = -1; l < 240; l = l + 1) begin                       // one line = 2542 clocks (480p); each source line is on screen twice
            vpos = l < 0 ? 16'd245 : l;  n = 0;
            fork
                begin repeat (5084) @(posedge clk); end
                begin repeat (3) @(posedge clk); while (dut.st != 0) begin @(posedge clk); n = n + 1; end end
                if (l >= 0) for (x = 0; x < w; x = x + 1) begin sx = x; repeat (3) @(posedge clk); $fwrite(fd, "%c", px); end
            join
            if (n > busy_max) busy_max = n;
        end
        $display("END busiest line %0d clocks", busy_max);  $fclose(fd);  $finish;
    end
endmodule

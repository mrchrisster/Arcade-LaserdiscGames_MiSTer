// ff_gun: mouse, stick and pad positions; the code must be Gray of the position. ff_image_rom: all 240 KB back, FF in the hole.
`timescale 1ns/1ps
module gun_tb;
    logic clk = 0; always #5 clk = ~clk; logic reset = 1; integer bad = 0, checks = 0, i;
    logic [24:0] m = 0; logic [15:0] st = 0; logic [3:0] pad = 0; logic [1:0] sp = 0; logic ix = 0, iy = 0; wire [5:0] cx, cy; wire f1, f2;
    ff_gun #(.CLK_HZ(15000)) dut (.clk, .reset, .ps2_mouse(m), .stick(st), .pad, .speed(sp), .inv_x(ix), .inv_y(iy), .code_x(cx), .code_y(cy), .mouse_fire(f1), .mouse_alt(f2));
    function automatic [5:0] pos(input [5:0] g); pos[5] = g[5]; for (int k = 4; k >= 0; k--) pos[k] = pos[k+1] ^ g[k]; endfunction
    task mouse(input integer dx, input integer dy, input [1:0] b); begin @(negedge clk); m = {~m[24], dy[7:0], dx[7:0], 2'b00, dy[8], dx[8], 2'b10, b}; repeat (4) @(negedge clk); end endtask
    task want(input string what, input integer x, input integer y); begin checks++; if (pos(cx) != x || pos(cy) != y) begin bad++; $display("  %s: %0d,%0d expected %0d,%0d", what, pos(cx), pos(cy), x, y); end end endtask
    logic [17:0] ea;                // unsigned: the address whose data is due
    logic wr = 0; logic [17:0] wa = 0, ra = 0; logic [7:0] wd = 0; wire [7:0] rd;
    ff_image_rom rom (.clk, .wr, .wr_addr(wa), .wr_data(wd), .rd_addr(ra), .rd_data(rd));
    function automatic [7:0] h(input integer a); return 8'((a * 167) ^ (a >> 7) ^ (a >> 13)); endfunction
    initial begin
        repeat (5) @(negedge clk); reset = 0; repeat (5) @(negedge clk); want("centre", 32, 32);
        mouse(160, 0, 0); want("right", 42, 32); mouse(0, 160, 0); want("up", 42, 22); mouse(-255, -255, 1); want("left, down", 26, 37);
        checks++; if (!f1 || f2) begin bad++; $display("  buttons"); end
        repeat (6) mouse(-255, 255, 2); want("corner", 0, 0); mouse(16, -16, 0); want("back at once", 1, 1); repeat (6) mouse(255, -255, 0); want("other corner", 63, 63);
        ix = 1; iy = 1; repeat (3) @(negedge clk); want("swapped", 0, 0); ix = 0; iy = 0;
        st = {8'sd0, -8'sd127}; repeat (4) @(negedge clk); want("stick left", 0, 32); st = {8'sd127, 8'sd127}; repeat (4) @(negedge clk); want("stick corner", 63, 63);
        st = 0; repeat (4) @(negedge clk); want("stick centre", 32, 32); mouse(16, 0, 0); want("mouse again", 33, 32);
        pad = 4'b0010; repeat (10 * 32 + 5) @(negedge clk); want("pad left", 32, 32); pad = 0;
        for (i = 0; i < 'h40000; i++) begin @(negedge clk); wr = 1; wa = i[17:0]; wd = h(i); end @(negedge clk); wr = 0; repeat (10) @(negedge clk);
        for (i = 0; i < 'h40000 + 10; i++) begin
            ra = 18'(i * 5147); ea = 18'((i - 7) * 5147); @(negedge clk);
            if (i > 10) begin checks++; if (rd !== ((ea >> 14) == 1 ? 8'hFF : h({14'd0, ea}))) begin bad++; if (bad < 5) $display("  rom %h: %h", ea, rd); end end
        end
        $display("%s gun and image ROM: %0d checks, %0d wrong", bad ? "FAIL" : "PASS", checks, bad); $finish;
    end
endmodule

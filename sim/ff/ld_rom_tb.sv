// ld_rom: four readers at once against a plain memory. The file is written with gaps of 1-3 clks, in pieces that start and end inside a word,
// and each reader changes its address at its own pace, never sooner than the 12 clks its data may take.
`timescale 1ns/1ps
module ld_rom_tb;
    localparam SIZE = 'h5C800;
    logic clk = 0; always #6.25 clk = ~clk;
    logic wr = 0; logic [18:0] wa = 0; logic [7:0] wd = 0; logic [18:0] ad [0:3]; wire [7:0] q [0:3];
    ld_rom dut (.clk, .wr, .wr_addr(wa), .wr_data(wd), .a_addr(ad[0]), .a_data(q[0]), .b_addr(ad[1]), .b_data(q[1]), .c_addr(ad[2]), .c_data(q[2]), .d_addr(ad[3]), .d_data(q[3]));
    logic [7:0] m [0:SIZE-1]; logic over = 0;     // the second game is loaded: the rest of each ROM's last word belongs to no ROM and is overwritten
    integer bad = 0, checks = 0, i, r;
    task automatic put(input integer a, input logic [7:0] d); begin @(negedge clk); wr = 1; wa = a[18:0]; wd = d; m[a] = d; @(negedge clk); wr = 0; repeat ($urandom_range(0, 2)) @(negedge clk); end endtask
    task automatic piece(input integer a, input integer n); for (int k = 0; k < n; k++) put(a + k, $urandom); endtask
    task automatic reader(input integer p); begin
        for (int k = 0; k < 60000; k++) begin
            integer a = (k & 3) == 0 ? $urandom_range(0, 'h5C003) : (ad[p] + 1) % 'h5C004;
            @(negedge clk); ad[p] = a[18:0]; repeat (12) @(negedge clk);
            checks++; if (q[p] !== m[a] && !(over && (a == 'h44001 || a == 'h48002 || (a >= 'h54003 && a <= 'h54005)))) begin bad++; if (bad < 10) $display("  wrong: port %0d address %h is %h, not %h", p, a, q[p], m[a]); end
            repeat ($urandom_range(0, 5)) @(negedge clk);
        end
    end endtask
    initial begin
        for (i = 0; i < 4; i++) ad[i] = 0;
        piece(0, 'h5C004);                                                                         // Star Rider's image part, one run
        fork reader(0); reader(1); reader(2); reader(3); join
        over = 1; piece('h40001, 'h4000); piece('h44002, 'h4000); piece('h48003, 'hC000);                    // Freedom Fighter's program ROMs over it
        fork reader(0); reader(1); reader(2); reader(3); join
        $display("%s ld_rom: %0d of %0d wrong", bad ? "FAIL" : "PASS", bad, checks); $finish;
    end
endmodule

//============================================================================
// x2212.sv - two Xicor X2212 (256 x 4 RAM with an EEPROM copy) side by side.
// recall and store act on their rising edge and copy the whole array. The copy
// takes 2 us (recall) or some ms (store) in the chip; here 256 clks each.
// The EEPROM side has a port for the save file.
//============================================================================
module x2212
(
    input  logic       clk,
    input  logic       reset,           // power-up: the chips recall by themselves
    input  logic [7:0] a,
    input  logic       we,
    input  logic [7:0] din,
    output logic [7:0] q,
    input  logic       recall, store,
    input  logic [7:0] nv_addr,
    input  logic       nv_we,
    input  logic [7:0] nv_din,
    output logic [7:0] nv_q,
    output logic       stored           // one clk: a store has finished
);
    logic [8:0] n, n1;                  // source address, then destination
    logic       busy, dir, v1, rc_q, st_q;
    logic [7:0] ram_q, ee_q;
    ff_ram #(.AW(8)) ram
    (
        .clk, .a_addr(a), .a_we(we & ~busy), .a_din(din), .a_q(q),
        .b_addr((busy & ~dir) ? n1[7:0] : n[7:0]), .b_we(v1 & ~dir), .b_din(ee_q), .b_q(ram_q)
    );
    ff_ram #(.AW(8)) eeprom
    (
        .clk, .a_addr((busy & dir) ? n1[7:0] : n[7:0]), .a_we(v1 & dir), .a_din(ram_q), .a_q(ee_q),
        .b_addr(nv_addr), .b_we(nv_we), .b_din(nv_din), .b_q(nv_q)
    );
    always_ff @(posedge clk) begin
        rc_q <= recall;  st_q <= store;  stored <= 1'b0;
        if (reset) begin
            busy <= 1'b1;  dir <= 1'b0;  n <= 9'd0;  n1 <= 9'd0;  v1 <= 1'b0;
        end else if (busy) begin
            n1 <= n;
            v1 <= ~n[8] ;
            n  <= n[8] ? n : n + 9'd1;
            if (n1[8]) begin busy <= 1'b0;  v1 <= 1'b0;  stored <= dir; end
        end else if ((store & ~st_q) | (recall & ~rc_q)) begin
            busy <= 1'b1;  dir <= store & ~st_q;  n <= 9'd0;  n1 <= 9'd0;  v1 <= 1'b0;
        end
    end
endmodule

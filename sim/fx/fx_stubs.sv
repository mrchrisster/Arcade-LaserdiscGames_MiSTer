// Small stand-ins that keep fx_link_tb inside ModelSim Starter's size limit: silent sound chips, graphics that are only memory.
module tms5220 (input logic clk, reset, ce, input logic [7:0] din, input logic ws_n, rs_n, output logic [7:0] q, output logic ready_n, int_n, output logic signed [13:0] snd);
    assign q = '0; assign int_n = 1'b1; assign ready_n = ws_n & rs_n; assign snd = '0;
endmodule
module pokey (input logic clk, reset, ce, cs, we, input logic [3:0] a, input logic [7:0] din, output logic [7:0] q, output logic [5:0] snd);
    logic [7:0] r = 8'h5A; always_ff @(posedge clk) if (ce) r <= {r[6:0], r[7] ^ r[5] ^ r[4] ^ r[3]}; assign q = a == 4'd10 ? r : 8'hFF; assign snd = '0;
endmodule
module fx_gfx
(
    input logic clk, reset, ce2r, ce2f, input logic [8:0] h, input logic v1, input logic [8:1] gv, input logic cs_pf, cs_mo, input logic [11:0] a, input logic wr, input logic [7:0] din,
    output logic [7:0] q, output logic [12:0] tile_a, input logic [7:0] tile_d, output logic [14:0] mo_a, input logic [39:0] mo_d, output logic [23:0] rgb, output logic [1:0] mix
);
    logic [7:0] mem [0:16383]; logic [1:0] bank = 0; wire [13:0] ma = cs_pf ? {2'd0, a} : a[11] ? {2'd1, a} : {1'b1, bank, a[10:0]};
    always_ff @(posedge clk) begin q <= mem[ma]; if (wr & (cs_pf | cs_mo)) mem[ma] <= din; if (wr & cs_mo & (a[11:8] == 4'hB)) bank <= din[1:0]; end
    assign tile_a = '0; assign mo_a = '0; assign rgb = '0; assign mix = '0;
endmodule

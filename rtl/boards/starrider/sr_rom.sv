//============================================================================
// sr_rom.sv - Star Rider's image, text and banked CPU ROMs, 368 KB in 296 M10K,
// five bytes per word. Two readers take turns, one address per clk each.
//
//   00000 image pages 0-9 (32K each, the last one 16K)     4C000 U46 text   4E000 U45
//   50000 U8   54000 U26   58000 U15   up to 5BFFF, then three fill bytes complete the last word
//
// Data follows an address by at most 10 clks; both boards leave it half a microsecond.
//============================================================================
module sr_rom
(
    input  logic        clk,
    input  logic        wr,                 // a few clks between writes, in order
    input  logic [18:0] wr_addr,
    input  logic  [7:0] wr_data,
    input  logic [18:0] a_addr,
    output logic  [7:0] a_data,
    input  logic [18:0] b_addr,
    output logic  [7:0] b_data
);
    localparam int BANKS = 37;
    // x / 5 = x * 419431 / 2^21, exact for 19 bits
    logic        w1, w2, w3, w4, full;
    logic  [7:0] d1, d2, d3, d4;
    logic [18:0] a1, a2, a3, r1, r2, r3;
    logic [37:0] wm, rm;
    logic [16:0] wq, rq, wa, ra, fa;
    logic  [2:0] ws, rs, rs2, rs3, rs4;
    logic  [5:0] bk1, bk2;
    logic [39:0] whole, q;
    logic  [8:0] turn = 9'd0;                      // whose address is in each stage; bit 0 = the next one in
    always_ff @(posedge clk) begin
        w1 <= wr;  a1 <= wr_addr;  d1 <= wr_data;
        w2 <= w1;  a2 <= a1;  d2 <= d1;  wm <= a1 * 19'd419431;
        w3 <= w2;  a3 <= a2;  d3 <= d2;  wq <= wm[37:21];
        w4 <= w3;  d4 <= d3;  wa <= wq;  ws <= 3'(a3 - 19'(wq) * 19'd5);
        full <= 1'b0;
        if (w4) begin
            for (int i = 0; i < 5; i++) if (ws == 3'(i)) whole[8*i +: 8] <= d4;
            full <= (ws == 3'd4);
            fa   <= wa;
        end

        turn <= {turn[7:0], ~turn[0]};
        r1  <= turn[0] ? b_addr : a_addr;
        r2  <= r1;  rm <= r1 * 19'd419431;
        r3  <= r2;  rq <= rm[37:21];
        ra  <= rq;  rs <= 3'(r3 - 19'(rq) * 19'd5);
        rs2 <= rs;  rs3 <= rs2;  rs4 <= rs3;
        bk1 <= ra[16:11];  bk2 <= bk1;
    end


    logic [39:0] bq [0:BANKS-1];
    genvar g;
    generate
        for (g = 0; g < BANKS; g = g + 1) begin : bank
`ifdef ALTERA_RESERVED_QIS
            altsyncram #(.operation_mode("DUAL_PORT"), .width_a(40), .widthad_a(11), .numwords_a(2048), .width_b(40), .widthad_b(11), .numwords_b(2048),
                .address_reg_b("CLOCK0"), .outdata_reg_b("CLOCK0"), .ram_block_type("M10K"), .read_during_write_mode_mixed_ports("DONT_CARE"),
                .intended_device_family("Cyclone V")) ram
                (.clock0(clk), .wren_a(full && fa[16:11] == 6'(g)), .address_a(fa[10:0]), .data_a(whole), .address_b(ra[10:0]), .q_b(bq[g]));
`else
            logic [39:0] mem [0:2047];
            logic [39:0] m;
            always_ff @(posedge clk) begin
                if (full && fa[16:11] == 6'(g)) mem[fa[10:0]] <= whole;
                m     <= mem[ra[10:0]];
                bq[g] <= m;
            end
`endif
        end
    endgenerate
    // r1 r2 r3 ra | m bq q | out: the address of turn bit n has reached stage n + 1
    always_ff @(posedge clk) begin
        q <= bq[bk2];
        if (turn[7]) b_data <= q[8*rs4 +: 8]; else a_data <= q[8*rs4 +: 8];
    end
endmodule

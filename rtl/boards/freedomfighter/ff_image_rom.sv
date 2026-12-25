//============================================================================
// ff_image_rom.sv - the ROM board's 240 KB in 192 M10K, five bytes per word.
//
// rd_addr = {page slot, A14:0}. The empty half of slot 0 reads FF.
// Data follows the address by 8 clks; the blitter leaves it half a microsecond.
//============================================================================
module ff_image_rom
(
    input  logic        clk,
    input  logic        wr,                 // a few clks between writes
    input  logic [17:0] wr_addr,
    input  logic  [7:0] wr_data,
    input  logic [17:0] rd_addr,
    output logic  [7:0] rd_data
);
    // without the 16 KB hole: 0..245759
    function automatic logic [17:0] pack(input logic [17:0] a);
        return (a[17:14] == 4'd0) ? a : a - 18'h04000;
    endfunction
    wire  hole = (rd_addr[17:14] == 4'd1);

    // x / 5 = x * 52429 / 2^18, exact for 18 bits
    logic        w1, w2, w3, w4, h1, h2, h3, h4, h5, h6, h7;
    logic  [7:0] d1, d2, d3, d4;
    logic [17:0] a1, a2, a3, r1, r2, r3;
    logic [33:0] wm, rm;
    logic [15:0] wq, rq, wa, ra;
    logic  [2:0] ws, rs, rs2, rs3, rs4;
    logic  [4:0] bk1, bk2;
    always_ff @(posedge clk) begin
        w1 <= wr & (wr_addr[17:14] != 4'd1);  a1 <= pack(wr_addr);  d1 <= wr_data;
        w2 <= w1;  a2 <= a1;  d2 <= d1;  wm <= a1 * 16'd52429;
        w3 <= w2;  a3 <= a2;  d3 <= d2;  wq <= wm[33:18];
        w4 <= w3;  d4 <= d3;  wa <= wq;  ws <= 3'(a3 - 18'(wq) * 18'd5);

        r1 <= pack(rd_addr);  h1 <= hole;
        r2 <= r1;  h2 <= h1;  rm <= r1 * 16'd52429;
        r3 <= r2;  h3 <= h2;  rq <= rm[33:18];
        ra <= rq;  h4 <= h3;  rs <= 3'(r3 - 18'(rq) * 18'd5);
        rs2 <= rs;  h5 <= h4;
        rs3 <= rs2; h6 <= h5;
        rs4 <= rs3; h7 <= h6;
        bk1 <= ra[15:11];  bk2 <= bk1;
    end

    logic [39:0] q;
    genvar g;
    wire [39:0] din = {5{d4}};
    logic [39:0] whole;                     // the word being collected
    logic        full;
    logic [15:0] fa;
    always_ff @(posedge clk) begin
        full <= 1'b0;
        if (w4) begin
            for (int i = 0; i < 5; i++) if (ws == 3'(i)) whole[8*i +: 8] <= din[8*i +: 8];
            full <= (ws == 3'd4);
            fa   <= wa;
        end
    end
    // 24 banks of 2048 x 40: a 10-kbit block holds 2048 x 5 with nothing wasted.
    logic [39:0] bq [0:23];
    generate
        for (g = 0; g < 24; g = g + 1) begin : bank
`ifdef ALTERA_RESERVED_QIS
            // the same RAM as below; Quartus 17 needs many minutes to infer these 24, seconds for this
            altsyncram #(.operation_mode("DUAL_PORT"), .width_a(40), .widthad_a(11), .numwords_a(2048), .width_b(40), .widthad_b(11), .numwords_b(2048),
                .address_reg_b("CLOCK0"), .outdata_reg_b("CLOCK0"), .ram_block_type("M10K"), .read_during_write_mode_mixed_ports("DONT_CARE"),
                .intended_device_family("Cyclone V")) ram
                (.clock0(clk), .wren_a(full && fa[15:11] == 5'(g)), .address_a(fa[10:0]), .data_a(whole), .address_b(ra[10:0]), .q_b(bq[g]));
`else
            logic [39:0] mem [0:2047];
            logic [39:0] m;
            always_ff @(posedge clk) begin
                if (full && fa[15:11] == 5'(g)) mem[fa[10:0]] <= whole;
                m     <= mem[ra[10:0]];
                bq[g] <= m;
            end
`endif
        end
    endgenerate
    always_ff @(posedge clk) begin
        q       <= bq[bk2];
        rd_data <= h7 ? 8'hFF : q[8*rs4 +: 8];
    end
endmodule

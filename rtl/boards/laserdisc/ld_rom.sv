//============================================================================
// ld_rom.sv - the ROMs of whichever game is loaded, 370 KB in 296 M10K, five bytes
// per word. Four readers take turns, one address per clk each.
//
// The boards say where a ROM lies (ld_boards.sv). A ROM may start at any multiple of
// five and is written in order; a word that a ROM's end leaves incomplete is stored too.
// Data follows an address by at most 12 clks; the tightest user, the sound CPU, leaves 30.
//============================================================================
module ld_rom
(
    input  logic        clk,
    input  logic        wr,                 // a few clks between writes
    input  logic [18:0] wr_addr,
    input  logic  [7:0] wr_data,
    input  logic [18:0] a_addr, b_addr, c_addr, d_addr,
    output logic  [7:0] a_data, b_data, c_data, d_data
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
    logic  [1:0] turn = 2'd0, t1, t2, t3, t4, t5, t6, t7;  // whose address is in each stage
    always_ff @(posedge clk) begin
        w1 <= wr;  a1 <= wr_addr;  d1 <= wr_data;
        w2 <= w1;  a2 <= a1;  d2 <= d1;  wm <= a1 * 19'd419431;
        w3 <= w2;  a3 <= a2;  d3 <= d2;  wq <= wm[37:21];
        w4 <= w3;  d4 <= d3;  wa <= wq;  ws <= 3'(a3 - 19'(wq) * 19'd5);
        full <= w4;
        if (w4) begin
            for (int i = 0; i < 5; i++) if (ws == 3'(i)) whole[8*i +: 8] <= d4;
            fa <= wa;
        end

        turn <= turn + 2'd1;
        case (turn)
            2'd0:    r1 <= a_addr;
            2'd1:    r1 <= b_addr;
            2'd2:    r1 <= c_addr;
            default: r1 <= d_addr;
        endcase
        t1  <= turn;
        r2  <= r1;  t2 <= t1;  rm <= r1 * 19'd419431;
        r3  <= r2;  t3 <= t2;  rq <= rm[37:21];
        ra  <= rq;  t4 <= t3;  rs <= 3'(r3 - 19'(rq) * 19'd5);
        rs2 <= rs;  t5 <= t4;  bk1 <= ra[16:11];
        rs3 <= rs2; t6 <= t5;  bk2 <= bk1;
        rs4 <= rs3; t7 <= t6;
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
    always_ff @(posedge clk) begin
        q <= bq[bk2];
        case (t7)
            2'd0:    a_data <= q[8*rs4 +: 8];
            2'd1:    b_data <= q[8*rs4 +: 8];
            2'd2:    c_data <= q[8*rs4 +: 8];
            default: d_data <= q[8*rs4 +: 8];
        endcase
    end
endmodule

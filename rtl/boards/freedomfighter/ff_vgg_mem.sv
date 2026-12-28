//============================================================================
// ff_vgg_mem.sv - VGG sheets 1 and 2: screen RAM, its two users (CPU and the
// pair of SC2 blitters), image ROM path with the colour translation PROMs.
//
// One RAM access and one ROM access fit in a cycle of E, so a blit from ROM moves
// one byte per microsecond and one from the screen needs the slow bit (2 us).
// While a blit runs (halt_n = 0) the CPU is cut off from this bus.
// Within a cycle: address after ce_e (blitter) or bus_stb (CPU), write at ce_q or
// bus_stb, CPU data stable at ce_e. rom_addr must be answered within 3/4 us.
//============================================================================
module ff_vgg_mem
(
    input  logic        clk,
    input  logic        reset,
    input  logic        star_rider,         // the image ROM map
    input  logic        ce_e,
    input  logic        ce_q,

    input  logic        dl_we,              // PROMs at MRA 06000 (U74), 06400 (U10), 06800 (U11)
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    input  logic [15:0] bus_a,
    input  logic  [7:0] bus_do,
    input  logic        bus_rnw,
    input  logic        bus_stb,
    input  logic  [3:0] page,
    input  logic        sel_blit,           // CBB8-CBBF
    input  logic  [4:0] ipage,
    input  logic  [5:0] xlate,
    output logic  [7:0] mem_q,              // for 0000-9FFF
    output logic        halt_n,

    // Freedom Fighter: {slot, A14:0}; slot 0-6 = image pages 0-6, 7 = page 0B
    // Star Rider: {page, A14:0} for pages 0-9, and U46 in the place of the empty upper half of page 9
    output logic [18:0] rom_addr,
    input  logic  [7:0] rom_data,

    input  logic  [7:0] vid_v,
    input  logic  [5:0] vid_h,
    output wire  [23:0] vid_q               // 6 pixels, leftmost on top
);
    //---------------------------------------------------------------- blitter registers and sequence
    logic  [7:0] ctl, solid, w, ht, x, y;
    logic [15:0] src0, dst0, src, dst, src_row, dst_row;
    logic        req, half2;
    logic  [3:0] carry;                     // nibble left over by the shift

    wire run   = ~halt_n;
    wire step  = run & ce_e & (~ctl[2] | half2);        // this cycle finishes a byte
    wire bwr   = run & ce_q & (~ctl[2] | half2);
    wire lastx = (x + 8'd1 >= w);
    wire lasty = (y + 8'd1 >= ht);
    function automatic logic [15:0] stepx(input logic [15:0] a, input logic by256);
        return by256 ? a + 16'h0100 : a + 16'd1;
    endfunction
    function automatic logic [15:0] stepy(input logic [15:0] row, input logic [15:0] nxt, input logic by256);
        return by256 ? {row[15:8], row[7:0] + 8'd1} : nxt;
    endfunction
    wire [15:0] src_n = stepx(src, ctl[0]), dst_n = stepx(dst, ctl[1]);
    wire [15:0] src_y = stepy(src_row, src_n, ctl[0]), dst_y = stepy(dst_row, dst_n, ctl[1]);
    logic [7:0] pix;

    always_ff @(posedge clk) begin
        if (reset) begin
            halt_n <= 1'b1;  req <= 1'b0;  half2 <= 1'b0;
            ctl <= 8'd0;  solid <= 8'd0;  src0 <= 16'd0;  dst0 <= 16'd0;  w <= 8'd0;  ht <= 8'd0;
            src <= 16'd0;  dst <= 16'd0;  src_row <= 16'd0;  dst_row <= 16'd0;  x <= 8'd0;  y <= 8'd0;  carry <= 4'd0;
        end else begin
            if (bus_stb & ~bus_rnw & sel_blit & halt_n)
                case (bus_a[2:0])
                    3'd0: begin ctl <= bus_do; req <= 1'b1; end
                    3'd1: solid      <= bus_do;
                    3'd2: src0[15:8] <= bus_do;
                    3'd3: src0[7:0]  <= bus_do;
                    3'd4: dst0[15:8] <= bus_do;
                    3'd5: dst0[7:0]  <= bus_do;
                    3'd6: w          <= bus_do;
                    default: ht      <= bus_do;
                endcase
            if (bwr) carry <= pix[3:0];                 // before the write can change the source
            if (ce_e & req) begin
                req <= 1'b0;  halt_n <= 1'b0;  half2 <= 1'b0;  x <= 8'd0;  y <= 8'd0;  carry <= 4'd0;
                src <= src0;  src_row <= src0;  dst <= dst0;  dst_row <= dst0;
            end else if (step) begin
                half2 <= 1'b0;
                if (!lastx) begin
                    x <= x + 8'd1;  src <= src_n;  dst <= dst_n;
                end else begin
                    x <= 8'd0;  y <= y + 8'd1;
                    src <= src_y;  src_row <= src_y;  dst <= dst_y;  dst_row <= dst_y;
                    if (lasty) halt_n <= 1'b1;
                end
            end else if (run & ce_e) half2 <= 1'b1;
        end
    end

    //---------------------------------------------------------------- who reads what (sheet 1)
    wire pg1e  = (page[1:0] == 2'd1) & (ipage == 5'h1E);
    wire flop  = pg1e | (~bus_rnw & (page[1:0] == 2'd3));               // CPU's A15 inverted
    wire [15:0] cpu_a = {bus_a[15] ^ flop, bus_a[14:0]};
    wire [15:0] ra    = run ? src : cpu_a;                              // read (or CPU write) address
    wire from_ram = (pg1e | (ipage == 5'h1F) | (~run & page[1:0] == 2'd2)) & (ra[15:14] != 2'b11);
    wire cpu_wr   = bus_stb & ~bus_rnw & halt_n & (bus_a[15:13] <= 3'd4) & ~page[3]
                  & ~((ipage == 5'h1E) & bus_a[15]);

    wire   text   = star_rider & (ra[15:14] == 2'b11);                  // CS TOP selects the text ROM
    wire   rom_ok = star_rider ? (text | (ipage < 5'd9) | (ipage == 5'd9 & ~ra[14])) : (ipage <= 5'd6) | (ipage == 5'h0B);
    assign rom_addr = text ? {6'b100110, ra[12:0]} : star_rider ? {ipage[3:0], ra[14:0]} : {1'b0, ipage == 5'h0B ? 3'd7 : ipage[2:0], ra[14:0]};
    wire [7:0] rom_b = rom_ok ? rom_data : 8'hFF;                       // SR1 pulls empty sockets up

    //---------------------------------------------------------------- PROMs
    logic [7:0] map_r, map_w, xl_h, xl_l;
    wire        dl_prom = dl_we & (dl_addr[18:12] == 7'd6);
    function automatic logic [8:0] map_a(input logic [15:0] a); return {a[15:13], 1'b0, a[12:8]}; endfunction
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(9)) u74
    (
        .clk, .a_addr(map_a(ra)), .a_we(1'b0), .a_din(8'd0), .a_q(map_r),
        .b_addr(dl_prom ? dl_addr[8:0] : map_a(dst)), .b_we(dl_prom & dl_addr[11:9] == 3'd0), .b_din(dl_data), .b_q(map_w)
    );
    ff_ram #(.AW(10)) u11
    (
        .clk, .a_addr({xlate, rom_b[7:4]}), .a_we(1'b0), .a_din(8'd0), .a_q(xl_h),
        .b_addr(dl_addr[9:0]), .b_we(dl_prom & dl_addr[11:10] == 2'd2), .b_din(dl_data), .b_q()
    );
    ff_ram #(.AW(10)) u10
    (
        .clk, .a_addr({xlate, rom_b[3:0]}), .a_we(1'b0), .a_din(8'd0), .a_q(xl_l),
        .b_addr(dl_addr[9:0]), .b_we(dl_prom & dl_addr[11:10] == 2'd1), .b_din(dl_data), .b_q()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- screen RAM, 3 banks of 16K x (4 + 4)
    // The CPU writes one clk after bus_stb, when the PROM has mapped its address.
    logic       cpu_wr_q;
    always_ff @(posedge clk) cpu_wr_q <= cpu_wr & ~reset;

    logic [7:0] data;                       // source byte, before the shift
    logic [7:0] wdata;
    logic [1:0] wen;                        // high, low nibble
    assign pix = data;
    wire  [7:0] sh  = ctl[5] ? {carry, data[7:4]} : data;
    wire  [1:0] vis = ctl[3] ? {|sh[7:4], |sh[3:0]} : 2'b11;
    assign wdata = run ? (ctl[4] ? solid : sh) : bus_do;
    assign wen   = run ? ({2{bwr}} & vis & ~ctl[7:6]) : {2{cpu_wr_q}};
    wire [7:0]  map  = (run & ce_q) ? map_w : map_r;
    wire [7:0]  line = (run & ce_q) ? dst[7:0] : ra[7:0];
    wire [13:0] aa   = {line, map[5:0]};

    wire  [23:0] bank_q;                    // bank 0 on top
    logic  [1:0] sel_q;
    always_ff @(posedge clk) sel_q <= map[7:6];
    genvar b, n;
    generate
        for (b = 0; b < 3; b = b + 1) begin : bank
            for (n = 0; n < 2; n = n + 1) begin : nib
                localparam int LSB = 8 * (2 - b) + 4 * n;
                logic [3:0] aq, bq;
                /* verilator lint_off PINCONNECTEMPTY */
                ff_ram #(.AW(14), .DW(4)) ram
                (
                    .clk, .a_addr(aa), .a_we(wen[n] & (map[7:6] == 2'(b))), .a_din(wdata[4*n +: 4]), .a_q(aq),
                    .b_addr({vid_v, vid_h}), .b_we(1'b0), .b_din(4'd0), .b_q(bq)
                );
                /* verilator lint_on PINCONNECTEMPTY */
                assign bank_q[LSB +: 4] = aq;
                assign vid_q[LSB +: 4]  = bq;
            end
        end
    endgenerate

    always_comb begin
        if (!from_ram)            data = {xl_h[3:0], xl_l[3:0]};
        else case (sel_q)
            2'd0:    data = bank_q[23:16];
            2'd1:    data = bank_q[15:8];
            2'd2:    data = bank_q[7:0];
            default: data = 8'hFF;
        endcase
        mem_q = halt_n ? data : 8'hFF;
    end
endmodule

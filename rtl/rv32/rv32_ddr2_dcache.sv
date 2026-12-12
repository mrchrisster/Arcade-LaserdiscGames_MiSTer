// =============================================================================
// rv32_ddr2_dcache.sv — 8 KB Direct-Mapped Write-Through D-Cache for RV32IMC
// =============================================================================
// Maps RV32 byte window 0x2000_0000..0x20FF_FFFF (16 MB) onto MiSTer DDR3 ram2
// physical byte window 0x3080_0000..0x317F_FFFF (word base 29'h0610_0000),
// 100% disjoint from ram1 (mpeg2video @ 0x3000_0000..0x305F_FFFF) and ascal.
//
// Geometry: 256 sets x 32 bytes/line (4 x 64-bit DDR3 burst beats) = 8 KB.
// Storage : data_ram (1024 x 64b = 8 M10Ks), tag_ram (256 x 11b = 1 M10K),
//           valid[255:0] (256 FFs, 1-cycle reset/invalidate).
// =============================================================================

module rv32_ddr2_dcache (
    input  wire        clk,
    input  wire        reset,
    input  wire        inv_all,

    // AHB5 address-phase lookahead (sampled when d_hready == 1)
    input  wire        aph_valid,
    input  wire        aph_write,
    input  wire [23:0] aph_addr,
    input  wire  [3:0] aph_be,

    // AHB5 data-phase interface (active while dph_active == 1)
    input  wire        dph_active,
    input  wire [31:0] dph_wdata,
    output wire        dph_ready,
    output wire [31:0] dph_rdata,

    // Dedicated DDR3 ram2 (Avalon-MM 64-bit, CLK_CORE = 80 MHz)
    output reg  [28:0] ddr2_addr,
    output reg   [7:0] ddr2_burstcnt,
    output reg         ddr2_rd,
    output reg         ddr2_we,
    output reg  [63:0] ddr2_din,
    output reg   [7:0] ddr2_be,
    input  wire [63:0] ddr2_dout,
    input  wire        ddr2_dout_ready,
    input  wire        ddr2_busy
);

    // Physical DDR3 ram2 base: byte 0x3080_0000 -> 64-bit word 29'h0610_0000
    // {7'b0011000, 1'b1, addr[23:3]}
    localparam [7:0] RAM2_BASE_HI = 8'b00110001;

    // -------------------------------------------------------------------------
    // Cache RAMs (M10K inference friendly: separate byte-enable 8x8b lanes)
    // -------------------------------------------------------------------------
    reg  [7:0] data_b0 [0:1023];
    reg  [7:0] data_b1 [0:1023];
    reg  [7:0] data_b2 [0:1023];
    reg  [7:0] data_b3 [0:1023];
    reg  [7:0] data_b4 [0:1023];
    reg  [7:0] data_b5 [0:1023];
    reg  [7:0] data_b6 [0:1023];
    reg  [7:0] data_b7 [0:1023];

    reg [10:0] tag_ram [0:255];
    reg [255:0] valid_bits;

    // -------------------------------------------------------------------------
    // Latched data-phase transaction
    // -------------------------------------------------------------------------
    reg        d_write;
    reg [23:0] d_addr;
    reg  [3:0] d_be;
    reg [31:0] d_wdata_lat;

    wire [10:0] d_tag  = d_addr[23:13];
    wire  [7:0] d_idx  = d_addr[12:5];
    wire  [1:0] d_wrd  = d_addr[4:3];
    wire        d_hi32 = d_addr[2];

    wire  [7:0] a_idx  = aph_addr[12:5];
    wire  [1:0] a_wrd  = aph_addr[4:3];

    // Synchronous read ports driven during address phase (when dph_ready == 1)
    reg [63:0] data_q;
    reg [10:0] tag_q;
    reg        val_q;

    // Write port controls (either fill beat or write-hit update)
    reg        ram_wr_en;
    reg  [9:0] ram_wr_addr;
    reg  [7:0] ram_wr_be;
    reg [63:0] ram_wr_data;
    reg        tag_wr_en;
    reg  [7:0] tag_wr_addr;
    reg [10:0] tag_wr_data;

    always @(posedge clk) begin
        if (ram_wr_en) begin
            if (ram_wr_be[0]) data_b0[ram_wr_addr] <= ram_wr_data[ 7: 0];
            if (ram_wr_be[1]) data_b1[ram_wr_addr] <= ram_wr_data[15: 8];
            if (ram_wr_be[2]) data_b2[ram_wr_addr] <= ram_wr_data[23:16];
            if (ram_wr_be[3]) data_b3[ram_wr_addr] <= ram_wr_data[31:24];
            if (ram_wr_be[4]) data_b4[ram_wr_addr] <= ram_wr_data[39:32];
            if (ram_wr_be[5]) data_b5[ram_wr_addr] <= ram_wr_data[47:40];
            if (ram_wr_be[6]) data_b6[ram_wr_addr] <= ram_wr_data[55:48];
            if (ram_wr_be[7]) data_b7[ram_wr_addr] <= ram_wr_data[63:56];
        end
        if (tag_wr_en) begin
            tag_ram[tag_wr_addr] <= tag_wr_data;
        end
    end

    // Read address mux: sample incoming address phase when bus advances
    wire [9:0] rd_data_addr = {a_idx, a_wrd};
    always @(posedge clk) begin
        if (aph_valid && dph_ready) begin
            data_q <= {data_b7[rd_data_addr], data_b6[rd_data_addr],
                       data_b5[rd_data_addr], data_b4[rd_data_addr],
                       data_b3[rd_data_addr], data_b2[rd_data_addr],
                       data_b1[rd_data_addr], data_b0[rd_data_addr]};
            tag_q  <= tag_ram[a_idx];
            val_q  <= valid_bits[a_idx];
        end
    end

    // Same-cycle write-to-read bypass for back-to-back write-then-read to same word
    reg        byp_valid;
    reg  [9:0] byp_addr;
    reg  [7:0] byp_be;
    reg [63:0] byp_data;

    wire [63:0] data_eff = {
        (byp_valid && byp_be[7]) ? byp_data[63:56] : data_q[63:56],
        (byp_valid && byp_be[6]) ? byp_data[55:48] : data_q[55:48],
        (byp_valid && byp_be[5]) ? byp_data[47:40] : data_q[47:40],
        (byp_valid && byp_be[4]) ? byp_data[39:32] : data_q[39:32],
        (byp_valid && byp_be[3]) ? byp_data[31:24] : data_q[31:24],
        (byp_valid && byp_be[2]) ? byp_data[23:16] : data_q[23:16],
        (byp_valid && byp_be[1]) ? byp_data[15: 8] : data_q[15: 8],
        (byp_valid && byp_be[0]) ? byp_data[ 7: 0] : data_q[ 7: 0]
    };

    // -------------------------------------------------------------------------
    // FSM
    // -------------------------------------------------------------------------
    localparam [2:0] S_IDLE      = 3'd0;
    localparam [2:0] S_FILL_REQ  = 3'd1;
    localparam [2:0] S_FILL_WAIT = 3'd2;
    localparam [2:0] S_WR_WAIT   = 3'd3;
    localparam [2:0] S_DONE      = 3'd4;

    reg  [2:0] state;
    reg  [1:0] fill_beat;
    reg [31:0] miss_rdata;
    reg        use_miss_rdata;

    wire tag_hit = val_q && (tag_q == d_tag);

    // Zero-wait read hit in S_IDLE, or registered S_DONE completion
    assign dph_ready = (state == S_DONE) ||
                       ((state == S_IDLE) && (!dph_active || (!d_write && tag_hit)));

    assign dph_rdata = use_miss_rdata ? miss_rdata :
                       (d_hi32 ? data_eff[63:32] : data_eff[31:0]);

    // Combinational RAM write port
    always @* begin
        ram_wr_en   = 1'b0;
        ram_wr_addr = 10'd0;
        ram_wr_be   = 8'h00;
        ram_wr_data = 64'd0;
        tag_wr_en   = 1'b0;
        tag_wr_addr = d_idx;
        tag_wr_data = d_tag;

        if (state == S_IDLE && dph_active && d_write && tag_hit) begin
            // Write-through cache hit: update cached word immediately
            ram_wr_en   = 1'b1;
            ram_wr_addr = {d_idx, d_wrd};
            ram_wr_be   = d_hi32 ? {d_be, 4'b0000} : {4'b0000, d_be};
            ram_wr_data = {dph_wdata, dph_wdata};
        end else if (state == S_FILL_WAIT && ddr2_dout_ready) begin
            ram_wr_en   = 1'b1;
            ram_wr_addr = {d_idx, fill_beat};
            ram_wr_be   = 8'hFF;
            ram_wr_data = ddr2_dout;
            if (fill_beat == 2'd3) begin
                tag_wr_en = 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            state          <= S_IDLE;
            valid_bits     <= 256'd0;
            d_write        <= 1'b0;
            d_addr         <= 24'd0;
            d_be           <= 4'd0;
            d_wdata_lat    <= 32'd0;
            fill_beat      <= 2'd0;
            miss_rdata     <= 32'd0;
            use_miss_rdata <= 1'b0;
            ddr2_addr      <= 29'd0;
            ddr2_burstcnt  <= 8'd1;
            ddr2_rd        <= 1'b0;
            ddr2_we        <= 1'b0;
            ddr2_din       <= 64'd0;
            ddr2_be        <= 8'hFF;
            byp_valid      <= 1'b0;
            byp_addr       <= 10'd0;
            byp_be         <= 8'h00;
            byp_data       <= 64'd0;
        end else begin
            if (inv_all) begin
                valid_bits <= 256'd0;
            end

            // Capture incoming AHB address phase whenever bus advances
            if (dph_ready) begin
                if (aph_valid) begin
                    d_write        <= aph_write;
                    d_addr         <= aph_addr;
                    d_be           <= aph_be;
                    use_miss_rdata <= 1'b0;
                    // Track same-cycle write-to-read bypass if a RAM write occurs right now
                    byp_valid      <= ram_wr_en && (ram_wr_addr == {a_idx, a_wrd});
                    byp_addr       <= ram_wr_addr;
                    byp_be         <= ram_wr_be;
                    byp_data       <= ram_wr_data;
                end else begin
                    byp_valid      <= 1'b0;
                end
            end

            case (state)
                S_IDLE: begin
                    if (dph_active) begin
                        if (d_write) begin
                            // Issue 1-beat 64-bit write-through to DDR3 ram2
                            d_wdata_lat   <= dph_wdata;
                            ddr2_addr     <= {RAM2_BASE_HI, d_addr[23:3]};
                            ddr2_burstcnt <= 8'd1;
                            ddr2_din      <= {dph_wdata, dph_wdata};
                            ddr2_be       <= d_hi32 ? {d_be, 4'b0000} : {4'b0000, d_be};
                            ddr2_we       <= 1'b1;
                            ddr2_rd       <= 1'b0;
                            state         <= S_WR_WAIT;
                        end else if (!tag_hit) begin
                            // Read miss: invalidate victim line & launch 4-beat burst fill
                            valid_bits[d_idx] <= 1'b0;
                            ddr2_addr         <= {RAM2_BASE_HI, d_tag, d_idx, 2'b00};
                            ddr2_burstcnt     <= 8'd4;
                            ddr2_rd           <= 1'b1;
                            ddr2_we           <= 1'b0;
                            fill_beat         <= 2'd0;
                            state             <= S_FILL_REQ;
                        end
                    end
                end

                S_WR_WAIT: begin
                    if (!ddr2_busy) begin
                        ddr2_we        <= 1'b0;
                        use_miss_rdata <= 1'b0;
                        state          <= S_DONE;
                    end
                end

                S_FILL_REQ: begin
                    if (!ddr2_busy) begin
                        ddr2_rd <= 1'b0;
                        state   <= S_FILL_WAIT;
                    end
                end

                S_FILL_WAIT: begin
                    if (ddr2_dout_ready) begin
                        if (fill_beat == d_wrd) begin
                            miss_rdata <= d_hi32 ? ddr2_dout[63:32] : ddr2_dout[31:0];
                        end
                        if (fill_beat == 2'd3) begin
                            valid_bits[d_idx] <= 1'b1;
                            use_miss_rdata    <= 1'b1;
                            state             <= S_DONE;
                        end else begin
                            fill_beat <= fill_beat + 2'd1;
                        end
                    end
                end

                S_DONE: begin
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

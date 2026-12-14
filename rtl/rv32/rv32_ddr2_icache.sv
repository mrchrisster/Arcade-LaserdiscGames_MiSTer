// =============================================================================
// rv32_ddr2_icache.sv — Direct-Mapped Read-Only I-Cache for the Hazard3 I-port
// =============================================================================
// Lets the RV32 execute code from the DDR3 ram2 window (RV32 0x2000_0000..
// 0x20FF_FFFF), so firmware larger than the 64 KB ROM (the Singe Lua engine)
// can be loaded from the game .tar and run from DDR3.
//
// Geometry: 2^IDX_W lines x 32 bytes (4 x 64-bit DDR3 beats). IDX_W = 8 -> 8 KB:
//           data_ram 1024 x 64b (8 M10Ks), tag_ram 256 x 11b (1 M10K), valid FFs.
// Line fills do not drive DDR3 themselves: they are requested from the D-cache,
// which owns the ram2 port and only starts an I-fill once its posted-write queue
// is empty, so code the CPU just stored is what the fill reads.
// After loading code, firmware sets MMIO ICACHE_INV (inv_all) before jumping to it.
//
// AHB timing mirrors the ROM path: the address phase is sampled when i_hready
// is high; the data phase returns a hit with zero wait states, a miss holds
// i_hready low until the line is filled.
// =============================================================================

module rv32_ddr2_icache #(
    parameter integer IDX_W = 8
)(
    input  wire        clk,
    input  wire        reset,
    input  wire        inv_all,

    // Address phase (sampled when hready_out == 1)
    input  wire        aph_valid,     // fetch to the DDR window this cycle
    input  wire [23:0] aph_addr,

    // Data phase
    input  wire        dph_active,    // the registered fetch targets this cache
    output wire        dph_ready,
    output wire [31:0] dph_rdata,

    // Line-fill request to the D-cache (which owns the DDR3 ram2 port)
    output reg         fill_req,
    output reg  [23:5] fill_addr,
    input  wire        fill_beat,     // one 64-bit beat valid on fill_data
    input  wire [63:0] fill_data,
    input  wire        fill_done      // with the last beat
);

    localparam integer TAG_W = 19 - IDX_W;

    reg [63:0]      data_ram [0:(1<<(IDX_W+2))-1];
    reg [TAG_W-1:0] tag_ram  [0:(1<<IDX_W)-1];
    reg [(1<<IDX_W)-1:0] valid_bits;

    reg [23:0] d_addr;
    wire [TAG_W-1:0] d_tag = d_addr[23:IDX_W+5];
    wire [IDX_W-1:0] d_idx = d_addr[IDX_W+4:5];
    wire  [1:0]      d_wrd = d_addr[4:3];
    wire             d_hi  = d_addr[2];

    wire [IDX_W-1:0] a_idx = aph_addr[IDX_W+4:5];
    wire  [1:0]      a_wrd = aph_addr[4:3];

    reg [63:0]      data_q;
    reg [TAG_W-1:0] tag_q;
    reg             val_q;

    localparam [1:0] S_IDLE = 2'd0, S_FILL = 2'd1, S_DONE = 2'd2;
    reg [1:0]  state;
    reg [1:0]  beat;
    reg [31:0] miss_word;

    wire hit = val_q && (tag_q == d_tag);

    assign dph_ready = !dph_active || (state == S_DONE) || ((state == S_IDLE) && hit);
    assign dph_rdata = (state == S_DONE) ? miss_word : (d_hi ? data_q[63:32] : data_q[31:0]);

    // Fill writes
    always @(posedge clk) begin
        if (state == S_FILL && fill_beat)
            data_ram[{d_idx, beat}] <= fill_data;
        if (state == S_FILL && fill_beat && fill_done)
            tag_ram[d_idx] <= d_tag;
    end

    // Read ports follow the address phase
    always @(posedge clk) begin
        if (aph_valid && dph_ready) begin
            data_q <= data_ram[{a_idx, a_wrd}];
            tag_q  <= tag_ram[a_idx];
            val_q  <= valid_bits[a_idx];
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            state      <= S_IDLE;
            valid_bits <= '0;
            d_addr     <= 24'd0;
            beat       <= 2'd0;
            fill_req   <= 1'b0;
            fill_addr  <= '0;
            miss_word  <= 32'd0;
        end else begin
            if (inv_all)
                valid_bits <= '0;

            if (dph_ready && aph_valid) begin
                d_addr   <= aph_addr;
            end

            case (state)
                S_IDLE: begin
                    if (dph_active && !hit) begin
                        valid_bits[d_idx] <= 1'b0;
                        fill_req  <= 1'b1;
                        fill_addr <= {d_tag, d_idx};
                        beat      <= 2'd0;
                        state     <= S_FILL;
                    end
                end
                S_FILL: begin
                    if (fill_beat) begin
                        fill_req <= 1'b0;
                        if (beat == d_wrd)
                            miss_word <= d_hi ? fill_data[63:32] : fill_data[31:0];
                        beat <= beat + 2'd1;
                        if (fill_done) begin
                            valid_bits[d_idx] <= !inv_all;
                            state <= S_DONE;
                        end
                    end
                end
                S_DONE: begin
                    // Word handed over this cycle; the next fetch's read ports
                    // were sampled above, after the line was written.
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

// =============================================================================
// rv32_ddr2_dcache.sv — 16 KB Direct-Mapped Write-Through D-Cache for RV32IMC
// =============================================================================
// Maps RV32 byte window 0x2000_0000..0x20FF_FFFF (16 MB) onto MiSTer DDR3 ram2
// physical byte window 0x3100_0000..0x31FF_FFFF (word base 29'h0620_0000),
// 100% disjoint from ram1 (mpeg2video @ 0x3000_0000..0x305F_FFFF) and ascal.
//
// Geometry: 512 sets x 32 bytes/line (4 x 64-bit DDR3 burst beats) = 16 KB (IDX_W = 9).
// Storage : data_ram (2048 x 64b = 16 M10Ks), tag_ram (512 x 10b = 1 M10K),
//           valid bits (512 FFs, 1-cycle reset/invalidate).
// Tremor's per-channel MDCT work (2 x 8 KB) thrashed the old 8 KB cache; in the M4 sim with
// 20-cycle DDR3 reads, 16 KB plus posted stores cuts decode cycles ~21%, 32 KB only 2% more.
// Stores are posted: a 4-entry write queue takes them at once (zero wait states unless the
// queue is full) and drains to DDR3 in order. A read miss waits until the queue is empty,
// so a line fill always sees every earlier store. The stack and Tremor's buffers live in
// DDR3, and DDR3 answers slowly while the MPEG-2 decoder streams, so blocking stores
// cost the audio decoder its real-time margin.
// =============================================================================

module rv32_ddr2_dcache #(
    parameter integer IDX_W = 9   // sets = 2^IDX_W of 32 bytes: 8 -> 8 KB, 9 -> 16 KB, 10 -> 32 KB
)(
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
    input  wire        ddr2_busy,

    // I-cache line fills share this port: requested while ifill_req is high,
    // started only when the posted-write queue is empty, data beats forwarded.
    input  wire        ifill_req,
    input  wire [23:5] ifill_addr,
    output wire        ifill_beat,
    output wire [63:0] ifill_data,
    output wire        ifill_done,

    // Overlay line fetch (Singe): one OFILL_BEATS-beat read burst from ofill_qaddr, also on
    // this port. Real-time (one per display line), so it goes ahead of D and I fills, and
    // new stores wait while it is requested so the write queue drains for it.
    input  wire        ofill_req,
    input  wire [20:0] ofill_qaddr,
    output wire        ofill_beat,
    output wire        ofill_done
);
    localparam [7:0] OFILL_BEATS = 8'd45;   // 360 bytes

    // Physical DDR3 ram2 base: byte 0x3100_0000 -> 64-bit word 29'h0620_0000
    // {8'b00110001, addr[23:3]}
    localparam [7:0] RAM2_BASE_HI = 8'b00110001;

    // -------------------------------------------------------------------------
    // Cache RAMs (M10K inference friendly: separate byte-enable 8x8b lanes)
    // -------------------------------------------------------------------------
    reg  [7:0] data_b0 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b1 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b2 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b3 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b4 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b5 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b6 [0:(1<<(IDX_W+2))-1];
    reg  [7:0] data_b7 [0:(1<<(IDX_W+2))-1];

    localparam integer TAG_W = 19 - IDX_W;
    reg [TAG_W-1:0] tag_ram [0:(1<<IDX_W)-1];
    reg [(1<<IDX_W)-1:0] valid_bits;

    // -------------------------------------------------------------------------
    // Latched data-phase transaction
    // -------------------------------------------------------------------------
    reg        d_write;
    reg [23:0] d_addr;
    reg  [3:0] d_be;
    reg [31:0] d_wdata_lat;

    wire [TAG_W-1:0] d_tag = d_addr[23:IDX_W+5];
    wire [IDX_W-1:0] d_idx = d_addr[IDX_W+4:5];
    wire  [1:0] d_wrd  = d_addr[4:3];
    wire        d_hi32 = d_addr[2];

    wire [IDX_W-1:0] a_idx = aph_addr[IDX_W+4:5];
    wire  [1:0] a_wrd  = aph_addr[4:3];

    // Synchronous read ports driven during address phase (when dph_ready == 1)
    reg [63:0] data_q;
    reg [TAG_W-1:0] tag_q;
    reg        val_q;

    // Write port controls (either fill beat or write-hit update)
    reg        ram_wr_en;
    reg [IDX_W+1:0] ram_wr_addr;
    reg  [7:0] ram_wr_be;
    reg [63:0] ram_wr_data;
    reg        tag_wr_en;
    reg [IDX_W-1:0] tag_wr_addr;
    reg [TAG_W-1:0] tag_wr_data;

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
    wire [IDX_W+1:0] rd_data_addr = {a_idx, a_wrd};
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
    reg [IDX_W+1:0] byp_addr;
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
    localparam [2:0] S_DONE      = 3'd4;

    // Posted-write queue (4 entries): {qword address, data, byte enables}
    reg [20:0] wq_addr [0:3];
    reg [63:0] wq_data [0:3];
    reg  [7:0] wq_be   [0:3];
    reg  [1:0] wq_rd, wq_wr;
    reg  [2:0] wq_cnt;
    wire       wq_full  = (wq_cnt == 3'd4);
    wire       wq_empty = (wq_cnt == 3'd0);

    reg  [2:0] state;
    reg  [1:0] fill_beat;
    reg [31:0] miss_rdata;
    reg        use_miss_rdata;
    reg        fill_is_i;      // current burst fills the I-cache, not this cache
    reg        fill_is_o;      // current burst is an overlay line fetch
    reg  [5:0] ofill_cnt;
    wire       fill_ext = fill_is_i | fill_is_o;

    wire tag_hit = val_q && (tag_q == d_tag);

    // Zero-wait read hit in S_IDLE, or registered S_DONE completion
    assign dph_ready = (fill_ext && !dph_active) || (state == S_DONE) ||
                       ((state == S_IDLE) && (!dph_active || (!d_write && tag_hit) ||
                                              (d_write && !wq_full && !ofill_req)));
    wire   wq_push   = (state == S_IDLE) && dph_active && d_write && !wq_full && !ofill_req;
    // The DDR3 write port: the current write is taken this cycle, or none is presented
    wire   wr_port_free = !ddr2_we || !ddr2_busy;
    assign ifill_beat = (state == S_FILL_WAIT) && fill_is_i && ddr2_dout_ready;
    assign ifill_data = ddr2_dout;
    assign ifill_done = ifill_beat && (fill_beat == 2'd3);
    assign ofill_beat = (state == S_FILL_WAIT) && fill_is_o && ddr2_dout_ready;
    assign ofill_done = ofill_beat && (ofill_cnt == OFILL_BEATS[5:0] - 6'd1);
    wire   d_rd_miss  = dph_active && !d_write && !tag_hit;

    wire   wq_pop    = !wq_empty && wr_port_free && (state == S_IDLE) && !ddr2_rd;

    assign dph_rdata = use_miss_rdata ? miss_rdata :
                       (d_hi32 ? data_eff[63:32] : data_eff[31:0]);

    // Combinational RAM write port
    always @* begin
        ram_wr_en   = 1'b0;
        ram_wr_addr = '0;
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
        end else if (state == S_FILL_WAIT && ddr2_dout_ready && !fill_ext) begin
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
            valid_bits     <= '0;
            d_write        <= 1'b0;
            d_addr         <= 24'd0;
            d_be           <= 4'd0;
            d_wdata_lat    <= 32'd0;
            fill_beat      <= 2'd0;
            miss_rdata     <= 32'd0;
            use_miss_rdata <= 1'b0;
            fill_is_i      <= 1'b0;
            fill_is_o      <= 1'b0;
            ofill_cnt      <= 6'd0;
            ddr2_addr      <= 29'd0;
            ddr2_burstcnt  <= 8'd1;
            ddr2_rd        <= 1'b0;
            ddr2_we        <= 1'b0;
            ddr2_din       <= 64'd0;
            ddr2_be        <= 8'hFF;
            wq_rd          <= 2'd0;
            wq_wr          <= 2'd0;
            wq_cnt         <= 3'd0;
            byp_valid      <= 1'b0;
            byp_addr       <= '0;
            byp_be         <= 8'h00;
            byp_data       <= 64'd0;
        end else begin
            if (inv_all) begin
                valid_bits <= '0;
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

            // Posted-write queue: push the store, drain one entry whenever the port is free
            if (wq_push) begin
                wq_addr[wq_wr] <= d_addr[23:3];
                wq_data[wq_wr] <= {dph_wdata, dph_wdata};
                wq_be[wq_wr]   <= d_hi32 ? {d_be, 4'b0000} : {4'b0000, d_be};
                wq_wr          <= wq_wr + 2'd1;
            end
            if (wq_pop) begin
                ddr2_addr     <= {RAM2_BASE_HI, wq_addr[wq_rd]};
                ddr2_burstcnt <= 8'd1;
                ddr2_din      <= wq_data[wq_rd];
                ddr2_be       <= wq_be[wq_rd];
                ddr2_we       <= 1'b1;
                wq_rd         <= wq_rd + 2'd1;
            end else if (ddr2_we && !ddr2_busy) begin
                ddr2_we       <= 1'b0;
            end
            wq_cnt <= wq_cnt + {2'd0, wq_push} - {2'd0, wq_pop};

            case (state)
                S_IDLE: begin
                    if (ofill_req && wq_empty && !ddr2_we) begin
                        // Overlay line fetch
                        ddr2_addr     <= {RAM2_BASE_HI, ofill_qaddr};
                        ddr2_burstcnt <= OFILL_BEATS;
                        ddr2_rd       <= 1'b1;
                        ofill_cnt     <= 6'd0;
                        fill_is_o     <= 1'b1;
                        state         <= S_FILL_REQ;
                    end else if (ifill_req && !d_rd_miss && wq_empty && !ddr2_we && !wq_push) begin
                        // I-cache line fill (a pending D read miss goes first)
                        ddr2_addr     <= {RAM2_BASE_HI, ifill_addr, 2'b00};
                        ddr2_burstcnt <= 8'd4;
                        ddr2_rd       <= 1'b1;
                        fill_beat     <= 2'd0;
                        fill_is_i     <= 1'b1;
                        state         <= S_FILL_REQ;
                    end else if (dph_active) begin
                        if (d_write) begin
                            // Posted above (wq_push); dph_ready is high unless the queue is full
                        end else if (!tag_hit && wq_empty && !ddr2_we) begin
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

                S_FILL_REQ: begin
                    if (!ddr2_busy) begin
                        ddr2_rd <= 1'b0;
                        state   <= S_FILL_WAIT;
                    end
                end

                S_FILL_WAIT: begin
                    if (ddr2_dout_ready && fill_is_o) begin
                        if (ofill_done) begin
                            fill_is_o <= 1'b0;
                            state     <= S_IDLE;
                        end else begin
                            ofill_cnt <= ofill_cnt + 6'd1;
                        end
                    end else if (ddr2_dout_ready && fill_is_i) begin
                        if (fill_beat == 2'd3) begin
                            fill_is_i <= 1'b0;
                            state     <= S_IDLE;
                        end else begin
                            fill_beat <= fill_beat + 2'd1;
                        end
                    end else if (ddr2_dout_ready) begin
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

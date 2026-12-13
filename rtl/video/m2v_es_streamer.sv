//============================================================================
// rtl/video/m2v_es_streamer.sv
// ---------------------------------------------------------------------------
// High-throughput SD-sector -> MPEG-2 Elementary Stream (ES) DMA streamer
// running in CLK_CORE (80 MHz) feeding vidfeed_cdc -> mpeg2video.
//
// Features:
//   1. 8 KB (2 x 4 KB) ping-pong BRAM double-buffer so SD reads overlap byte
//      delivery into vidfeed_cdc with zero CPU copy overhead. Each fill is ONE
//      hps_io request of up to 8 sectors (sd_blk_cnt = n-1): the per-request
//      round trip through the MiSTer ARM dominates, so 512-byte requests capped
//      the stream near the bitrate of a 720x480 encode and video stuttered.
//   2. 256-byte cached Sequence Header buffer (hdr_ram): on seek (dma_start
//      with dma_inject_hdr=1), automatically replays the cached Sequence
//      Header (00 00 01 B3 ...) into vidfeed_cdc while the first target
//      sector prefetches from SD in parallel.
//   3. Sub-sector start byte offset (dma_byte_off[8:0]) and exact byte length
//      limit (dma_max_bytes[31:0]) supporting both monolithic .m2v files and
//      POSIX .tar sub-file segments (Dragon's Lair II 209 .m2v clips).
//   4. Optional 12-byte MPEG-2 SEQUENCE_END_CODE + 64-bit pad trailer
//      (00 00 01 B7 + 8x 00) at EOF (dma_append_seq_end) so vbuf_write's
//      8-byte word packer and vld/motcomp_picbuf flush the final anchor frame.
//   5. Standalone auto_linear mode (M1 bring-up): auto-starts from LBA 0 on
//      disc mount and loops cleanly across img_size.
//============================================================================

module m2v_es_streamer (
    input  wire        clk,                 // CLK_CORE (80 MHz)
    input  wire        reset,               // active-high synchronous reset

    // Mode select: 1 = standalone linear auto-play & loop (M1), 0 = DMA command driven (M2+)
    input  wire        auto_linear,

    // hps_io block device slot 0 (SC0)
    input  wire        img_mounted,
    input  wire [63:0] img_size,
    output reg  [31:0] sd_lba,
    output reg   [5:0] sd_blk_cnt,
    output reg         sd_rd,
    input  wire        sd_ack,
    input  wire  [8:0] sd_buff_addr,
    input  wire  [7:0] sd_buff_dout,
    input  wire        sd_buff_wr,

    // Sequence Header replay RAM write port (CLK_CORE, written by TB in M2 / RV32IM in M3+)
    input  wire        hdr_wr,
    input  wire  [7:0] hdr_addr,
    input  wire  [7:0] hdr_wdata,
    input  wire  [8:0] hdr_len,             // 0..256 bytes

    // DMA command interface (CLK_CORE)
    input  wire        dma_start,           // 1-cycle pulse: abort current stream & start new stream
    input  wire        dma_stop,            // 1-cycle pulse: stop streaming
    input  wire [31:0] dma_lba,             // starting 512-byte sector LBA
    input  wire  [8:0] dma_byte_off,        // starting byte offset within dma_lba (0..511)
    input  wire [31:0] dma_max_bytes,       // total bytes to stream from SD (0 = until img_size)
    input  wire        dma_inject_hdr,      // 1 = prepend hdr_ram[0..hdr_len-1] before SD data
    input  wire        dma_append_seq_end,  // 1 = append 00 00 01 B7 + 8x00 at dma_max_bytes EOF

    // Status taps
    output wire        busy,                // 1 while active (streaming or fetching)
    output wire        eof_reached,         // sticky 1 once requested transfer + trailer finishes
    output reg  [31:0] bytes_sent,          // total ES bytes pushed since last start

    // Output byte stream -> vidfeed_cdc (CLK_CORE write side)
    output reg   [7:0] es_data,
    output reg         es_valid,
    input  wire        es_ready
);

    localparam integer SECS = 8;            // sectors per bank (one hps_io request)

    // ------------------------------------------------------------------------
    // Mounted image tracking
    // ------------------------------------------------------------------------
    reg        img_present;
    reg [31:0] mounted_bytes;               // saturated to 4 GB - 1 (plenty for SD .m2v/.tar)
    reg        auto_kick;

    always @(posedge clk) begin
        auto_kick <= 1'b0;
        if (img_mounted) begin
            img_present   <= (img_size != 64'd0);
            mounted_bytes <= (|img_size[63:32]) ? 32'hFFFF_FE00 : img_size[31:0];
            if (img_size != 64'd0)
                auto_kick <= 1'b1;
        end else if (reset) begin
            // Preserve img_present across soft core reset so MRA/OSD reset replays mounted disc
            if (img_present && auto_linear)
                auto_kick <= 1'b1;
        end
    end

    // ------------------------------------------------------------------------
    // 256-byte Sequence Header RAM (inferred M10K / MLAB)
    // ------------------------------------------------------------------------
    reg [7:0] hdr_ram [0:255];
    reg [7:0] hdr_rd_q;
    reg [7:0] hdr_rd_addr;

    always @(posedge clk) begin
        if (hdr_wr)
            hdr_ram[hdr_addr] <= hdr_wdata;
        hdr_rd_q <= hdr_ram[hdr_rd_addr];
    end

    // ------------------------------------------------------------------------
    // 8 KB (2 x 4 KB) Ping-Pong Buffer RAM (8 M10K): {bank, sector 0..7, byte 0..511}
    // ------------------------------------------------------------------------
    reg [7:0]  sec_ram [0:8191];
    reg [7:0]  sec_rd_q;
    reg [12:0] sec_rd_addr;

    reg        fill_bank;
    reg  [2:0] fill_sec;                    // sector of the current multi-sector request
    wire       sd_capture_we;

    always @(posedge clk) begin
        if (sd_capture_we)
            sec_ram[{fill_bank, fill_sec, sd_buff_addr}] <= sd_buff_dout;
        sec_rd_q <= sec_ram[sec_rd_addr];
    end

    // ------------------------------------------------------------------------
    // Streamer & SD Prefetch Control
    // ------------------------------------------------------------------------
    localparam [2:0]
        F_IDLE  = 3'd0,
        F_ISSUE = 3'd1,
        F_XFER  = 3'd2,
        F_PLAN1 = 3'd3,                     // request sizing, pipelined for CLK_CORE timing
        F_PLAN2 = 3'd4;

    reg [2:0]  f_state;
    reg        f_discard;                   // 1 if dma_start/stop arrived while SD transfer in flight

    reg        bank_valid [0:1];
    reg [8:0]  bank_start [0:1];            // first valid byte index (0..511, in the bank's first sector)
    reg [12:0] bank_end   [0:1];            // one-past-last valid byte index (1..4096)

    reg        active;
    reg        eof_flag;
    reg [31:0] fetch_lba;
    reg [31:0] fetch_rem;                   // bytes remaining to schedule for SD fetch
    reg  [8:0] fetch_off;                   // sub-sector offset for first fetched sector
    reg        trail_pend;                  // 1 = emit 12-byte SEQ_END trailer after SD bytes drain
    reg        loop_mode;                   // 1 = auto_linear loop back to LBA 0

    // Drain FSM
    localparam [2:0]
        D_IDLE     = 3'd0,
        D_HDR_ADDR = 3'd1,
        D_HDR_SEND = 3'd2,
        D_SEC_ADDR = 3'd3,
        D_SEC_SEND = 3'd4,
        D_TRAIL    = 3'd5;

    reg [2:0]  d_state;
    reg        rd_bank;
    reg [8:0]  hdr_idx;
    reg [8:0]  hdr_cnt_lat;
    reg [12:0] sec_idx;
    reg [4:0]  trail_idx;

    assign sd_capture_we = (f_state == F_XFER) && sd_buff_wr && !f_discard;
    assign busy          = active || (f_state != F_IDLE) || (d_state != D_IDLE) || es_valid;
    assign eof_reached   = eof_flag;

    // 24-byte trailer: SEQUENCE_END_CODE (00 00 01 B7) + 20 zero bytes to flush vbuf_write + getbits_fifo 128-bit window
    function [7:0] trailer_byte(input [4:0] idx);
        case (idx)
            5'd0:    trailer_byte = 8'h00;
            5'd1:    trailer_byte = 8'h00;
            5'd2:    trailer_byte = 8'h01;
            5'd3:    trailer_byte = 8'hB7;
            default: trailer_byte = 8'h00;
        endcase
    endfunction

    // Effective start trigger
    wire auto_start_now = auto_linear && img_present && (mounted_bytes != 32'd0) &&
                          (auto_kick || (!active && !eof_flag && (f_state == F_IDLE) && (d_state == D_IDLE)));
    wire start_cmd      = dma_start || auto_start_now;

    wire [31:0] req_lba       = dma_start ? dma_lba : 32'd0;
    wire  [8:0] req_off       = dma_start ? dma_byte_off : 9'd0;
    wire [31:0] req_byte_pos  = {req_lba[22:0], 9'd0} + {23'd0, req_off};
    wire [31:0] default_rem   = (mounted_bytes > req_byte_pos)
                              ? (mounted_bytes - req_byte_pos)
                              : 32'd0;
    wire [31:0] req_max_bytes = (dma_start && (dma_max_bytes != 32'd0)) ? dma_max_bytes : default_rem;
    wire        req_hdr       = dma_start && dma_inject_hdr && (hdr_len != 9'd0);
    wire        req_trail     = dma_start ? dma_append_seq_end : 1'b0;
    wire        req_loop      = !dma_start && auto_linear;

    // Span of the next request: up to SECS sectors, only as many as the remaining bytes need
    // (never past the requested range). Three registered steps (F_IDLE -> F_PLAN1 -> F_PLAN2)
    // keep the 32-bit compare and the LBA add on separate cycles.
    wire [12:0] avail_in_sec  = 13'd4096 - {4'd0, fetch_off};
    wire        rem_short     = (fetch_rem[31:13] == 19'd0) && (fetch_rem[12:0] < avail_in_sec);
    reg  [12:0] plan_take;                  // F_PLAN1: bytes this request delivers
    reg  [12:0] plan_end;                   // F_PLAN2: fetch_off + plan_take (1..4096)
    wire [12:0] plan_last     = plan_end - 13'd1;                     // last byte index
    wire  [2:0] plan_secs_m1  = plan_last[11:9];                          // sectors - 1 (0..7)
    reg  [8:0]  cur_f_start;
    reg  [12:0] cur_f_end;

    always @(posedge clk) begin
        if (reset) begin
            f_state       <= F_IDLE;
            f_discard     <= 1'b0;
            sd_rd         <= 1'b0;
            sd_lba        <= 32'd0;
            fill_bank     <= 1'b0;
            bank_valid[0] <= 1'b0;
            bank_valid[1] <= 1'b0;
            bank_start[0] <= 9'd0;
            bank_start[1] <= 9'd0;
            bank_end[0]   <= 13'd4096;
            bank_end[1]   <= 13'd4096;
            cur_f_start   <= 9'd0;
            cur_f_end     <= 13'd4096;
            fill_sec      <= 3'd0;
            sd_blk_cnt    <= 6'd0;
            plan_take     <= 13'd0;
            plan_end      <= 13'd0;

            active        <= 1'b0;
            eof_flag      <= 1'b0;
            fetch_lba     <= 32'd0;
            fetch_rem     <= 32'd0;
            fetch_off     <= 9'd0;
            trail_pend    <= 1'b0;
            loop_mode     <= 1'b0;
            bytes_sent    <= 32'd0;

            d_state       <= D_IDLE;
            rd_bank       <= 1'b0;
            hdr_idx       <= 9'd0;
            hdr_cnt_lat   <= 9'd0;
            hdr_rd_addr   <= 8'd0;
            sec_idx       <= 13'd0;
            sec_rd_addr   <= 13'd0;
            trail_idx     <= 5'd0;
            es_data       <= 8'd0;
            es_valid      <= 1'b0;
        end else begin
            // Clear es_valid when downstream consumes byte
            if (es_valid && es_ready) begin
                es_valid   <= 1'b0;
                bytes_sent <= bytes_sent + 32'd1;
            end

            // ----------------------------------------------------------------
            // Command abort / start handling
            // ----------------------------------------------------------------
            if (dma_stop) begin
                active        <= 1'b0;
                trail_pend    <= 1'b0;
                loop_mode     <= 1'b0;
                bank_valid[0] <= 1'b0;
                bank_valid[1] <= 1'b0;
                d_state       <= D_IDLE;
                es_valid      <= 1'b0;
                if ((f_state == F_ISSUE && !sd_ack) || f_state == F_PLAN1 || f_state == F_PLAN2) begin
                    sd_rd   <= 1'b0;
                    f_state <= F_IDLE;
                end else if (f_state != F_IDLE) begin
                    f_discard <= 1'b1;
                end
            end else if (start_cmd) begin
                active        <= (req_max_bytes != 32'd0) || req_hdr || req_trail;
                eof_flag      <= 1'b0;
                fetch_lba     <= req_lba;
                fetch_off     <= req_off;
                fetch_rem     <= req_max_bytes;
                trail_pend    <= req_trail;
                loop_mode     <= req_loop;
                bytes_sent    <= 32'd0;

                fill_bank     <= 1'b0;
                rd_bank       <= 1'b0;
                bank_valid[0] <= 1'b0;
                bank_valid[1] <= 1'b0;
                es_valid      <= 1'b0;

                if ((f_state == F_ISSUE && !sd_ack) || f_state == F_PLAN1 || f_state == F_PLAN2) begin
                    sd_rd     <= 1'b0;
                    f_state   <= F_IDLE;
                    f_discard <= 1'b0;
                end else if (f_state != F_IDLE) begin
                    f_discard <= 1'b1;
                end

                if (req_hdr) begin
                    hdr_idx     <= 9'd0;
                    hdr_cnt_lat <= (hdr_len > 9'd256) ? 9'd256 : hdr_len;
                    hdr_rd_addr <= 8'd0;
                    d_state     <= D_HDR_ADDR;
                end else begin
                    d_state     <= D_IDLE;
                end
            end else begin
                // ------------------------------------------------------------
                // SD Sector Prefetch FSM
                // ------------------------------------------------------------
                case (f_state)
                    F_IDLE: begin
                        f_discard <= 1'b0;
                        if (active && (fetch_rem != 32'd0) && !bank_valid[fill_bank]) begin
                            plan_take   <= rem_short ? fetch_rem[12:0] : avail_in_sec;
                            f_state     <= F_PLAN1;
                        end else if (active && (fetch_rem == 32'd0) && loop_mode && (mounted_bytes != 32'd0)) begin
                            // Seamless loop wrap in auto_linear mode
                            fetch_lba   <= 32'd0;
                            fetch_off   <= 9'd0;
                            fetch_rem   <= mounted_bytes;
                        end
                    end

                    F_PLAN1: begin
                        plan_end    <= {4'd0, fetch_off} + plan_take;
                        fetch_rem   <= fetch_rem - {19'd0, plan_take};
                        f_state     <= F_PLAN2;
                    end

                    F_PLAN2: begin
                        sd_lba      <= fetch_lba;
                        sd_blk_cnt  <= {3'd0, plan_secs_m1};
                        sd_rd       <= 1'b1;
                        fill_sec    <= 3'd0;
                        cur_f_start <= fetch_off;
                        cur_f_end   <= plan_end;
                        fetch_lba   <= fetch_lba + {29'd0, plan_secs_m1} + 32'd1;
                        fetch_off   <= 9'd0;
                        f_state     <= F_ISSUE;
                    end

                    F_ISSUE: begin
                        if (sd_ack) begin
                            sd_rd   <= 1'b0;
                            f_state <= F_XFER;
                        end
                    end

                    F_XFER: begin
                        if (sd_buff_wr && (sd_buff_addr == 9'h1FF))
                            fill_sec <= fill_sec + 3'd1;
                        if (!sd_ack) begin
                            if (!f_discard) begin
                                bank_start[fill_bank] <= cur_f_start;
                                bank_end[fill_bank]   <= cur_f_end;
                                bank_valid[fill_bank] <= 1'b1;
                                fill_bank             <= ~fill_bank;
                            end
                            f_discard <= 1'b0;
                            f_state   <= F_IDLE;
                        end
                    end

                    default: f_state <= F_IDLE;
                endcase

                // ------------------------------------------------------------
                // ES Byte Drain FSM (-> vidfeed_cdc)
                // ------------------------------------------------------------
                case (d_state)
                    D_IDLE: begin
                        if (bank_valid[rd_bank]) begin
                            sec_idx     <= {4'd0, bank_start[rd_bank]};
                            sec_rd_addr <= {rd_bank, 3'd0, bank_start[rd_bank]};
                            d_state     <= D_SEC_ADDR;
                        end else if (active && (fetch_rem == 32'd0) && (f_state == F_IDLE) &&
                                     !bank_valid[0] && !bank_valid[1] && !loop_mode) begin
                            if (trail_pend) begin
                                trail_pend <= 1'b0;
                                trail_idx  <= 5'd0;
                                d_state    <= D_TRAIL;
                            end else if (!es_valid) begin
                                active   <= 1'b0;
                                eof_flag <= 1'b1;
                            end
                        end
                    end

                    D_HDR_ADDR: begin
                        // 1-cycle BRAM read latency for hdr_ram[hdr_rd_addr]
                        d_state <= D_HDR_SEND;
                    end

                    D_HDR_SEND: begin
                        if (!es_valid || es_ready) begin
                            es_data  <= hdr_rd_q;
                            es_valid <= 1'b1;
                            if (hdr_idx + 9'd1 >= hdr_cnt_lat) begin
                                d_state <= D_IDLE;
                            end else begin
                                hdr_idx     <= hdr_idx + 9'd1;
                                hdr_rd_addr <= hdr_idx[7:0] + 8'd1;
                                d_state     <= D_HDR_ADDR;
                            end
                        end
                    end

                    D_SEC_ADDR: begin
                        // 1-cycle BRAM read latency for sec_ram[sec_rd_addr]
                        d_state <= D_SEC_SEND;
                    end

                    D_SEC_SEND: begin
                        if (!es_valid || es_ready) begin
                            es_data  <= sec_rd_q;
                            es_valid <= 1'b1;
                            if (sec_idx + 13'd1 >= bank_end[rd_bank]) begin
                                bank_valid[rd_bank] <= 1'b0;
                                rd_bank             <= ~rd_bank;
                                d_state             <= D_IDLE;
                            end else begin
                                sec_idx     <= sec_idx + 13'd1;
                                sec_rd_addr <= {rd_bank, sec_idx[11:0] + 12'd1};
                                d_state     <= D_SEC_ADDR;
                            end
                        end
                    end

                    D_TRAIL: begin
                        if (!es_valid || es_ready) begin
                            es_data  <= trailer_byte(trail_idx);
                            es_valid <= 1'b1;
                            if (trail_idx == 5'd23) begin
                                d_state <= D_IDLE;
                            end else begin
                                trail_idx <= trail_idx + 5'd1;
                            end
                        end
                    end

                    default: d_state <= D_IDLE;
                endcase
            end
        end
    end

endmodule

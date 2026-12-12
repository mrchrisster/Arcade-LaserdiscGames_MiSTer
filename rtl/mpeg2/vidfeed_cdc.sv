// =============================================================================
// rtl/mpeg2/vidfeed_cdc.sv — elementary-stream byte CDC: CLK_CORE (80 MHz) ->
// mpeg2video decoder (clk_dec 81 MHz).
// =============================================================================
// Adapted from owenb321/MiSTer_DVD dvd/vidfeed_cdc.sv (stripped 9th PTS-mark bit).
// Uses a dual-clock fifo_dc plus a 3-state pull adapter that guarantees at most
// one outstanding pop and never overwrites an unconsumed head byte under
// backpressure (~core_busy).
// =============================================================================
module vidfeed_cdc (
    input        rst_n,        // low-active (sync inside fifo_dc)

    // write side — m2v_es_streamer / CLK_CORE (80 MHz)
    input        wr_clk,
    input  [7:0] wr_data,
    input        wr_valid,
    output       wr_ready,

    // read side — decoder / clk_dec (81 MHz)
    input        rd_clk,
    output [7:0] rd_data,      // -> mpeg2video.stream_data
    output       rd_valid,     // -> mpeg2video.stream_valid (byte consumed this cycle)
    input        rd_ready      // <- ~core_busy
);
    wire        full, empty, fifo_valid;
    wire [7:0]  fifo_dout;

    assign wr_ready = ~full;

    localparam [1:0] S_IDLE = 2'd0,
                     S_WAIT = 2'd1,
                     S_FULL = 2'd2;
    reg [1:0] st;
    reg [7:0] head;

    wire take  = (st == S_FULL) & rd_ready;
    wire rd_en = (st == S_IDLE) & ~empty;

    always @(posedge rd_clk or negedge rst_n) begin
        if (!rst_n) begin
            st   <= S_IDLE;
            head <= 8'd0;
        end else begin
            case (st)
            S_IDLE: if (~empty)      st <= S_WAIT;
            S_WAIT: if (fifo_valid) begin head <= fifo_dout; st <= S_FULL; end
            S_FULL: if (take)        st <= S_IDLE;
            default:                 st <= S_IDLE;
            endcase
        end
    end

    assign rd_data  = head;
    assign rd_valid = take;

    fifo_dc #(.dta_width(9'd8), .addr_width(9'd6)) u_fifo (
        .rst       (rst_n),
        .wr_clk    (wr_clk),
        .din       (wr_data),
        .wr_en     (wr_valid & ~full),
        .full      (full),
        .wr_ack    (), .overflow(), .prog_full(),
        .rd_clk    (rd_clk),
        .dout      (fifo_dout),
        .rd_en     (rd_en),
        .empty     (empty),
        .valid     (fifo_valid),
        .underflow (), .prog_empty()
    );
endmodule

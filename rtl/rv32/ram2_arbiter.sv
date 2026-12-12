// =============================================================================
// ram2_arbiter.sv — 2-Master DDR3 ram2 Arbiter (RV32IMC + GP World Sprite ROM)
// =============================================================================
// Shares DDR3 ram2 (DDRAM2_*, clk_rv = 40 MHz) between:
//   - Master 0: rv32_subsys (Hazard3 D-cache, 1- or 4-beat 64-bit Avalon-MM)
//   - Master 1: gpw_spr_mem (GP World sprite ROM toggle-handshake @ 0x30C8_0000+)
// Keeps DDR3 ram1 (DDRAM_*, 90 MHz) 100% exclusively owned by mpeg2video.
// =============================================================================

module ram2_arbiter (
    input  wire        clk_rv,        // 40 MHz (exact /2 of CLK_CORE)
    input  wire        reset,

    // Master 0: RV32IMC D-Cache (Avalon-MM 64-bit, clk_rv)
    input  wire [28:0] rv_addr,
    input  wire  [7:0] rv_burstcnt,
    input  wire        rv_rd,
    input  wire        rv_we,
    input  wire [63:0] rv_din,
    input  wire  [7:0] rv_be,
    output wire [63:0] rv_dout,
    output wire        rv_dout_ready,
    output wire        rv_busy,

    // Master 1: gpw_spr_mem (toggle-handshake, synchronous CLK_CORE)
    input  wire [27:1] gp_mem_addr,
    input  wire [15:0] gp_mem_din,
    input  wire  [1:0] gp_mem_be,
    input  wire        gp_mem_we,
    input  wire        gp_mem_req,
    output reg         gp_mem_ack,
    output reg  [15:0] gp_mem_dout,

    // Downstream DDR3 ram2 (Avalon-MM 64-bit, DDRAM2_CLK = clk_rv)
    output wire        DDRAM2_CLK,
    output wire [28:0] DDRAM2_ADDR,
    output wire  [7:0] DDRAM2_BURSTCNT,
    output wire        DDRAM2_RD,
    output wire        DDRAM2_WE,
    output wire [63:0] DDRAM2_DIN,
    output wire  [7:0] DDRAM2_BE,
    input  wire [63:0] DDRAM2_DOUT,
    input  wire        DDRAM2_DOUT_READY,
    input  wire        DDRAM2_BUSY
);

    assign DDRAM2_CLK = clk_rv;

    localparam [2:0]
        S_IDLE    = 3'd0,
        S_RV_RD   = 3'd1,
        S_GP_REQ  = 3'd2,
        S_GP_WAIT = 3'd3;

    reg  [2:0] state;
    reg  [7:0] rv_rem;
    reg [28:0] gp_ddr_addr;
    reg [63:0] gp_ddr_din;
    reg  [7:0] gp_ddr_be;
    reg        gp_ddr_we;
    reg  [1:0] gp_lane;

    wire gp_pend = (gp_mem_req != gp_mem_ack);
    wire rv_act  = rv_rd || rv_we;

    // When idle and RV requests (or during RV read burst), RV owns DDRAM2 directly
    wire rv_grant = (state == S_IDLE && rv_act) || (state == S_RV_RD);
    wire gp_grant = (state == S_GP_REQ);

    assign DDRAM2_ADDR     = gp_grant ? gp_ddr_addr : rv_addr;
    assign DDRAM2_BURSTCNT = gp_grant ? 8'd1        : rv_burstcnt;
    assign DDRAM2_RD       = gp_grant ? (~gp_ddr_we) : ((state == S_IDLE) ? rv_rd : 1'b0);
    assign DDRAM2_WE       = gp_grant ? gp_ddr_we    : ((state == S_IDLE) ? rv_we : 1'b0);
    assign DDRAM2_DIN      = gp_grant ? gp_ddr_din   : rv_din;
    assign DDRAM2_BE       = gp_grant ? gp_ddr_be    : rv_be;

    assign rv_dout       = DDRAM2_DOUT;
    assign rv_dout_ready = (state == S_RV_RD) ? DDRAM2_DOUT_READY : 1'b0;
    assign rv_busy       = (state == S_IDLE)  ? DDRAM2_BUSY : 1'b1;

    // Physical DDR3 ram2 address for GP World: 0x3000_0000 + gp_mem_addr[24:0]
    // With gpw_spr_mem BASE = 28'h0C80000, this lands at 0x30C8_0000..0x30CF_FFFF
    wire [28:0] gp_word_addr = {7'b0011000, gp_mem_addr[24:3]};

    always @(posedge clk_rv) begin
        if (reset) begin
            state       <= S_IDLE;
            rv_rem      <= 8'd0;
            gp_mem_ack  <= 1'b0;
            gp_mem_dout <= 16'd0;
            gp_ddr_addr <= 29'd0;
            gp_ddr_din  <= 64'd0;
            gp_ddr_be   <= 8'd0;
            gp_ddr_we   <= 1'b0;
            gp_lane     <= 2'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (rv_rd && !DDRAM2_BUSY) begin
                        rv_rem <= rv_burstcnt;
                        state  <= S_RV_RD;
                    end else if (!rv_act && gp_pend) begin
                        gp_ddr_addr <= gp_word_addr;
                        gp_ddr_we   <= gp_mem_we;
                        gp_lane     <= gp_mem_addr[2:1];
                        gp_ddr_din  <= {4{gp_mem_din}};
                        case (gp_mem_addr[2:1])
                            2'd0: gp_ddr_be <= {6'b0, gp_mem_be};
                            2'd1: gp_ddr_be <= {4'b0, gp_mem_be, 2'b0};
                            2'd2: gp_ddr_be <= {2'b0, gp_mem_be, 4'b0};
                            2'd3: gp_ddr_be <= {gp_mem_be, 6'b0};
                        endcase
                        state <= S_GP_REQ;
                    end
                end

                S_RV_RD: begin
                    if (DDRAM2_DOUT_READY) begin
                        if (rv_rem <= 8'd1) begin
                            state <= S_IDLE;
                        end else begin
                            rv_rem <= rv_rem - 8'd1;
                        end
                    end
                end

                S_GP_REQ: begin
                    if (!DDRAM2_BUSY) begin
                        if (gp_ddr_we) begin
                            gp_mem_ack <= gp_mem_req;
                            state      <= S_IDLE;
                        end else begin
                            state <= S_GP_WAIT;
                        end
                    end
                end

                S_GP_WAIT: begin
                    if (DDRAM2_DOUT_READY) begin
                        case (gp_lane)
                            2'd0: gp_mem_dout <= DDRAM2_DOUT[15: 0];
                            2'd1: gp_mem_dout <= DDRAM2_DOUT[31:16];
                            2'd2: gp_mem_dout <= DDRAM2_DOUT[47:32];
                            2'd3: gp_mem_dout <= DDRAM2_DOUT[63:48];
                        endcase
                        gp_mem_ack <= gp_mem_req;
                        state      <= S_IDLE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

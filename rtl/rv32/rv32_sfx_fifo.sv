// =============================================================================
// rv32_sfx_fifo.sv — sound-effect PCM FIFO for the Singe engine (clk_rv)
// =============================================================================
// The Singe engine mixes its one-shot sounds (gunshot, reload, coin...) in software
// and pushes 44.1 kHz stereo samples here (MMIO SFX_DATA). Unlike the disc-audio FIFO
// this one plays whether or not the disc is moving -- games fire over still frames --
// and is kept shallow (the engine fills it to ~30 ms) so a shot is heard at once.
// An empty FIFO plays silence. The output is summed with the disc audio in rv32_subsys.
// 2048 x 32 bits = 8 M10Ks.
// =============================================================================

module rv32_sfx_fifo #(
    parameter integer CLK_HZ    = 40_000_000,
    parameter integer SAMPLE_HZ = 44_100
)(
    input  wire               clk,
    input  wire               reset,
    input  wire               wr_en,
    input  wire        [31:0] wr_data,   // [31:16] R, [15:0] L, signed
    input  wire               pause,     // OSD pause: hold
    output wire        [11:0] level,
    output reg  signed [15:0] pcm_l,
    output reg  signed [15:0] pcm_r
);
    reg [31:0] mem [0:2047];
    reg [11:0] wr_ptr, rd_ptr;
    assign level = wr_ptr - rd_ptr;
    wire full  = (level >= 12'd2047);
    wire empty = (wr_ptr == rd_ptr);

    reg  [31:0] phase;
    wire [31:0] phase_next = phase + SAMPLE_HZ;
    wire        tick = (phase_next >= CLK_HZ);
    wire        do_rd = tick && !pause && !empty;

    reg [31:0] rd_word;
    reg        rd_valid;

    always @(posedge clk) begin
        if (wr_en && !full) mem[wr_ptr[10:0]] <= wr_data;
        rd_word <= mem[rd_ptr[10:0]];
    end

    always @(posedge clk) begin
        if (reset) begin
            wr_ptr   <= 12'd0;
            rd_ptr   <= 12'd0;
            phase    <= 32'd0;
            rd_valid <= 1'b0;
            pcm_l    <= 16'sd0;
            pcm_r    <= 16'sd0;
        end else begin
            phase <= tick ? (phase_next - CLK_HZ) : phase_next;
            if (wr_en && !full) wr_ptr <= wr_ptr + 12'd1;
            if (do_rd) rd_ptr <= rd_ptr + 12'd1;
            rd_valid <= do_rd;
            if (rd_valid) begin
                pcm_l <= $signed(rd_word[15:0]);
                pcm_r <= $signed(rd_word[31:16]);
            end else if (tick && (empty || pause)) begin
                pcm_l <= 16'sd0;
                pcm_r <= 16'sd0;
            end
        end
    end
endmodule

// =============================================================================
// rv32_audio_fifo.sv — 4096-word (16 KB, ~93 ms) 44.1 kHz Stereo PCM Ring
// =============================================================================
// Fed by RV32IMC (Tremor Ogg Vorbis decoder) via MMIO writes {pcm_r[15:0], pcm_l[15:0]}.
// Drains at exact 44,100 Hz from CLK_CORE (80 MHz) via Bresenham accumulator,
// respecting ch_en[1:0], ld_playing, fb_seek_hold, and pause_cpu.
// =============================================================================

module rv32_audio_fifo #(
    parameter integer CORE_CLK_HZ = 80_000_000,
    parameter integer SAMPLE_HZ   = 44_100,
    parameter integer PRIME_LVL   = 3072
)(
    input  wire               clk,
    input  wire               reset,

    // RV32IMC MMIO write port
    input  wire               wr_en,
    input  wire        [31:0] wr_data,   // [31:16]=R, [15:0]=L (signed 16-bit)
    input  wire               flush,
    input  wire               clr_underrun,

    output wire        [12:0] level,
    output wire               full,
    output wire               primed,
    output reg                underrun,

    // LaserDisc playback gating
    input  wire               play_en,   // ld_playing && !fb_seek_hold && !pause_cpu
    input  wire         [1:0] ch_en,     // [0]=L enable, [1]=R enable

    // Stereo 16-bit signed PCM out to Arcade-LaserdiscGames.sv AY mixer
    output reg  signed [15:0] pcm_l,
    output reg  signed [15:0] pcm_r
);

    reg [31:0] mem [0:4095];
    reg [12:0] wr_ptr;
    reg [12:0] rd_ptr;

    assign level  = wr_ptr - rd_ptr;
    assign full   = (level >= 13'd4095);
    assign primed = (level >= PRIME_LVL[12:0]);
    wire   empty  = (wr_ptr == rd_ptr);

    // Exact 44,100 Hz tick generator using Bresenham error accumulator
    reg [31:0] phase_acc;
    wire [31:0] phase_next = phase_acc + SAMPLE_HZ;
    wire        sample_tick = (phase_next >= CORE_CLK_HZ);

    wire do_wr = wr_en && !full && !flush;
    wire do_rd = sample_tick && play_en && !empty && !flush;

    reg [31:0] rd_word;

    always @(posedge clk) begin
        if (do_wr) begin
            mem[wr_ptr[11:0]] <= wr_data;
        end
        rd_word <= mem[rd_ptr[11:0]];
    end

    reg rd_valid_q;

    always @(posedge clk) begin
        if (reset) begin
            wr_ptr     <= 13'd0;
            rd_ptr     <= 13'd0;
            phase_acc  <= 32'd0;
            underrun   <= 1'b0;
            rd_valid_q <= 1'b0;
            pcm_l      <= 16'sd0;
            pcm_r      <= 16'sd0;
        end else begin
            if (clr_underrun) underrun <= 1'b0;

            if (flush) begin
                wr_ptr     <= 13'd0;
                rd_ptr     <= 13'd0;
                phase_acc  <= 32'd0;
                rd_valid_q <= 1'b0;
                pcm_l      <= 16'sd0;
                pcm_r      <= 16'sd0;
            end else begin
                if (sample_tick) phase_acc <= phase_next - CORE_CLK_HZ;
                else             phase_acc <= phase_next;

                if (do_wr) wr_ptr <= wr_ptr + 13'd1;
                if (do_rd) rd_ptr <= rd_ptr + 13'd1;

                if (sample_tick && play_en && empty) begin
                    underrun <= 1'b1;
                    pcm_l    <= 16'sd0;
                    pcm_r    <= 16'sd0;
                end else if (!play_en) begin
                    pcm_l    <= 16'sd0;
                    pcm_r    <= 16'sd0;
                end

                rd_valid_q <= do_rd;
                if (rd_valid_q && play_en) begin
                    pcm_l <= ch_en[0] ? $signed(rd_word[15:0])  : 16'sd0;
                    pcm_r <= ch_en[1] ? $signed(rd_word[31:16]) : 16'sd0;
                end
            end
        end
    end

endmodule

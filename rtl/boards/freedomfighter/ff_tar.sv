//============================================================================
// ff_tar.sv - one .tar per game: ROMs and disc in one file, like the other
// laserdisc cores. Sits between the card and the disc reader.
//
// The tar's first member is rom/idx0.bin, the ROMs as the .mra's index 0 lays them
// out; the second is the .ffd disc. When a file is mounted its first block shows
// what it is: a tar's ROMs are sent out as 16-bit words, then the disc reader sees
// only the second member. A plain .ffd passes through.
//============================================================================
module ff_tar
(
    input  logic        clk,
    input  logic        reset,

    // hps_io, 16-bit data, 32 blocks of 512 bytes per request
    input  logic        img_mounted,
    input  logic [63:0] img_size,
    output logic [31:0] sd_lba,
    output logic        sd_rd,
    input  logic        sd_ack,
    input  logic [12:0] sd_buff_addr,
    input  logic [15:0] sd_buff_dout,
    input  logic        sd_buff_wr,

    // disc reader
    output logic        d_mounted,
    output logic [63:0] d_size,
    input  logic [31:0] d_lba,
    input  logic        d_rd,
    output logic        d_ack,
    output logic        d_wr,

    // ROMs
    output logic        busy,               // reading ROMs: hold the boards in reset
    output logic        done,               // one clk: ROMs are complete
    output logic        rom_wr,
    output logic [26:0] rom_addr,
    output logic [15:0] rom_data
);
    typedef enum logic [2:0] {PASS, ASK, READ, NEXT, OPEN} state_t;
    state_t      st;
    logic [63:0] size;
    logic [26:0] len;                       // ROM bytes
    logic [31:0] lba, base;
    logic  [2:0] magic;
    logic        ack_q, first;
    wire         tar   = &magic;
    wire  [27:0] pos   = {lba[18:0], 9'd0} + {14'd0, sd_buff_addr, 1'b0};       // byte in the file
    wire  [27:0] at    = pos - 28'd512;                                         // byte in the ROMs
    wire         in_rom = (pos >= 28'd512) && (at < {1'b0, len});
    wire  [31:0] rom_blocks = 32'((28'(len) + 28'd511) >> 9);

    assign sd_lba = (st == PASS) ? d_lba + base : lba;
    assign sd_rd  = (st == PASS) ? d_rd : (st == ASK);
    assign d_ack  = sd_ack & (st == PASS);
    assign d_wr   = sd_buff_wr & (st == PASS);
    assign busy   = (st != PASS);

    always_ff @(posedge clk) begin
        ack_q     <= sd_ack;
        d_mounted <= 1'b0;
        done      <= 1'b0;
        rom_wr    <= 1'b0;
        if (reset) begin
            st <= PASS;  base <= 32'd0;  lba <= 32'd0;  magic <= 3'd0;  first <= 1'b0;  len <= 27'd0;
        end else if (img_mounted) begin
            size <= img_size;  base <= 32'd0;  lba <= 32'd0;  magic <= 3'd0;  len <= 27'd0;  first <= 1'b1;
            st   <= (img_size == 64'd0) ? OPEN : ASK;
        end else begin
            if (st == READ && sd_buff_wr) begin
                if (first && sd_buff_addr >= 13'd62 && sd_buff_addr < 13'd68) begin       // size: 11 octal digits from byte 124
                    if (sd_buff_addr == 13'd67) len <= {len[23:0], sd_buff_dout[2:0]};
                    else                        len <= {len[20:0], sd_buff_dout[2:0], sd_buff_dout[10:8]};
                end
                if (first && sd_buff_addr == 13'd128) magic[0] <= (sd_buff_dout[15:8] == "u");
                if (first && sd_buff_addr == 13'd129) magic[1] <= (sd_buff_dout == {"t", "s"});
                if (first && sd_buff_addr == 13'd130) magic[2] <= (sd_buff_dout == {"r", "a"});
                if (tar && in_rom) begin
                    rom_wr <= 1'b1;  rom_addr <= at[26:0];  rom_data <= sd_buff_dout;
                end
            end
            case (st)
                ASK:  if (sd_ack) st <= READ;
                READ: if (ack_q & ~sd_ack) st <= NEXT;
                NEXT: begin
                    first <= 1'b0;
                    if (!tar) st <= OPEN;
                    else if (lba + 32'd32 >= rom_blocks + 32'd1) begin
                        base <= rom_blocks + 32'd2;  done <= 1'b1;  st <= OPEN;
                    end else begin
                        lba <= lba + 32'd32;  st <= ASK;
                    end
                end
                OPEN: begin
                    d_mounted <= 1'b1;  d_size <= size - {23'd0, base, 9'd0};  st <= PASS;
                end
                default: ;
            endcase
        end
    end
endmodule

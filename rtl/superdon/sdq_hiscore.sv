// Super Don Quix-ote (sdq-prog.bin 96b931e2). Work RAM is cleared at
// 0220, then 18E7 builds the defaults. 1908 is its final RET. 1AFF
// displays ten rows of three BCD bytes and three initials, stride eight.
// Keep the padding and the rest of the work RAM on the normal RAM path.
module sdq_hiscore #(
    parameter integer QUIET_CYCLES = 800000  // 10 ms at 80 MHz
)(
    input wire clk, run,
    input wire [15:0] addr,
    input wire [7:0] data,
    input wire mem_write, fetch,
    output reg score_read,
    output reg [7:0] score_q,
    input wire download, upload, file_wr,
    input wire [24:0] file_addr,
    input wire [7:0] file_data,
    output reg [7:0] file_q,
    output reg request = 0
);
    // A 64-byte file contains 60 payload bytes, "SD1", and their
    // payload sum modulo 256. Never treat an empty file as a score table.
    reg [479:0] live;
    reg [479:0] saved;
    reg [7:0] saved_sum;
    reg valid = 0, initialized = 0;
    wire in_table = addr[15:7] == 9'h084 && addr[6:3] < 10 && addr[2:0] < 6;
    wire [5:0] slot = {addr[6:3],2'b00} + {1'b0,addr[6:3],1'b0} + {3'b0,addr[2:0]};
    wire write_score = run && mem_write && in_table;
    wire init_done = run && fetch && addr == 16'h1908;
    reg [6:0] received = 0;
    reg [7:0] load_sum = 0;
    reg loading = 0, good = 0;

    // The game's CPU bus is stable for multiple core clocks. Match the
    // registered work-RAM read. Both CPU writes and restores update live.
    always @(posedge clk) begin
        score_read <= run && initialized && in_table;
        score_q <= live[slot*8 +: 8];
        if (!run) initialized <= 0;
        else if (init_done) initialized <= 1;

        loading <= download;
        if (download) begin
            if (!loading) begin
                valid <= 0;
                received <= 0;
                good <= 0;
            end
            if (file_wr) begin
                if (file_addr == 0) begin
                    received <= 1;
                    load_sum <= file_data;
                    good <= 1;
                    valid <= 0;
                end else if (file_addr != {18'd0,received} || received >= 64)
                    good <= 0;
                else begin
                    received <= received + 1'b1;
                    if (file_addr < 60) load_sum <= load_sum + file_data;
                    else case (file_addr[1:0])
                        0: if (file_data != "S") good <= 0;
                        1: if (file_data != "D") good <= 0;
                        2: if (file_data != "1") good <= 0;
                        3: if (file_data != load_sum) good <= 0;
                    endcase
                end
                if (file_addr < 60) live[file_addr[5:0]*8 +: 8] <= file_data;
            end
        end else if (loading) begin
            valid <= good && received == 64;
        end else if (write_score && (initialized || !valid)) begin
            live[slot*8 +: 8] <= data;
        end else if (init_done) valid <= 1;
    end

    // Publish only complete snapshots. A table shift writes many bytes;
    // wait for writes to settle and restart the checksum if another arrives.
    localparam integer CW = $clog2(QUIET_CYCLES+1);
    reg [CW-1:0] quiet = 0;
    reg dirty = 0;
    reg [5:0] scan = 0;
    reg [7:0] sum = 0;
    reg publish = 0;
    reg snapshot_valid = 0;
    always @(posedge clk) begin
        request <= 0;
        if (download) begin
            dirty <= 0;
            publish <= 0;
            snapshot_valid <= 0;
            quiet <= 0;
            scan <= 0;
            sum <= 0;
        end else if (loading && good && received == 64) begin
            saved <= live;
            saved_sum <= load_sum;
            snapshot_valid <= 1;
        end else if ((init_done && !initialized && !valid) || (write_score && initialized)) begin
            if (initialized) dirty <= 1;
            quiet <= QUIET_CYCLES;
            scan <= 0;
            sum <= 0;
            publish <= 1;
        end else if (publish && !upload) begin
            if (quiet != 0) quiet <= quiet - 1'b1;
            else if (scan < 60) begin
                sum <= sum + live[scan*8 +: 8];
                scan <= scan + 1'b1;
            end else begin
                saved <= live;
                saved_sum <= sum;
                snapshot_valid <= 1;
                publish <= 0;
                request <= dirty;
                dirty <= 0;
            end
        end
        if (!snapshot_valid || file_addr >= 64) file_q <= 0;
        else if (file_addr < 60) file_q <= saved[file_addr[5:0]*8 +: 8];
        else case (file_addr[1:0])
            0: file_q <= "S";
            1: file_q <= "D";
            2: file_q <= "1";
            3: file_q <= saved_sum;
        endcase
    end
endmodule

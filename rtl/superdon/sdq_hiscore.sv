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
    output wire [7:0] score_q,
    input wire download, upload, file_wr,
    input wire [24:0] file_addr,
    input wire [7:0] file_data,
    output wire [7:0] file_q,
    output reg request = 0
);
    // A 64-byte file contains 60 payload bytes, "SD1", and their
    // payload sum modulo 256. Never treat an empty file as a score table.
    // The table sits in small memory blocks: live (one copy per reader) and saved (two halves; the finished half is the one
    // that is read, the next snapshot is written to the other half).
    reg bank = 0;
    reg [7:0] saved_sum;
    reg valid = 0, initialized = 0;
    wire in_table = addr[15:7] == 9'h084 && addr[6:3] < 10 && addr[2:0] < 6;
    wire [5:0] slot = {addr[6:3],2'b00} + {1'b0,addr[6:3],1'b0} + {3'b0,addr[2:0]};
    wire write_score = run && mem_write && in_table;
    wire init_done = run && fetch && addr == 16'h1908;
    reg [6:0] received = 0;
    reg [7:0] load_sum = 0;
    reg loading = 0, good = 0;

    wire file_load = download && file_wr && file_addr < 60;
    wire live_we = file_load || (!download && !loading && write_score && (initialized || !valid));
    wire [5:0] live_wa = file_load ? file_addr[5:0] : slot;
    wire [7:0] live_wd = file_load ? file_data : data;
    wire [7:0] scan_q;
    reg [5:0] scan = 0;
    sdq_hiscore_ram #(6) live_cpu (.clk(clk), .we(live_we), .wa(live_wa), .wd(live_wd), .ra(slot), .q(score_q));
    sdq_hiscore_ram #(6) live_scan (.clk(clk), .we(live_we), .wa(live_wa), .wd(live_wd), .ra(scan), .q(scan_q));

    // The game's CPU bus is stable for multiple core clocks. Match the
    // registered work-RAM read. Both CPU writes and restores update live.
    always @(posedge clk) begin
        score_read <= run && initialized && in_table;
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
            end
        end else if (loading) begin
            valid <= good && received == 64;
        end else if (!live_we && init_done) valid <= 1;
    end

    // Publish only complete snapshots. A table shift writes many bytes;
    // wait for writes to settle and restart the checksum if another arrives.
    localparam integer CW = $clog2(QUIET_CYCLES+1);
    reg [CW-1:0] quiet = 0;
    reg dirty = 0;
    reg [7:0] sum = 0;
    reg publish = 0;
    reg snapshot_valid = 0;
    // scan_q holds the byte asked for one step earlier, so steps 1 to 60 add and copy bytes 0 to 59
    wire scan_step = !download && !loading && publish && !upload && quiet == 0 && scan != 0 && scan <= 60;
    wire [5:0] scan_prev = scan - 1'b1;
    wire [7:0] saved_q;
    reg [2:0] tail = 0;          // {file byte exists, which of bytes 60 to 63}
    reg tail_on = 0;
    sdq_hiscore_ram #(7) saved (.clk(clk), .we(file_load || scan_step), .wa({~bank, file_load ? file_addr[5:0] : scan_prev}),
                                .wd(file_load ? file_data : scan_q), .ra({bank, file_addr[5:0]}), .q(saved_q));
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
            bank <= ~bank;
            saved_sum <= load_sum;
            snapshot_valid <= 1;
        end else if ((init_done && !initialized && !valid) || (write_score && initialized)) begin
            if (initialized) dirty <= 1;
            quiet <= QUIET_CYCLES;
            scan <= 0;
            sum <= 0;
            publish <= 1;
        end else if (publish && upload) begin
            scan <= 0;           // the snapshot being read stays; copy again afterwards
            sum <= 0;
        end else if (publish) begin
            if (quiet != 0) quiet <= quiet - 1'b1;
            else if (scan <= 60) begin
                if (scan != 0) sum <= sum + scan_q;
                scan <= scan + 1'b1;
            end else begin
                bank <= ~bank;
                saved_sum <= sum;
                snapshot_valid <= 1;
                publish <= 0;
                request <= dirty;
                dirty <= 0;
            end
        end
        tail <= {snapshot_valid && file_addr < 64, file_addr[1:0]};
        tail_on <= file_addr[5:2] == 4'd15;
    end
    assign file_q = !tail[2] ? 8'd0 : !tail_on ? saved_q :
                    tail[1:0] == 0 ? "S" : tail[1:0] == 1 ? "D" : tail[1:0] == 2 ? "1" : saved_sum;
endmodule

// One write port, one registered read port, in logic-cell memory (MLAB)
module sdq_hiscore_ram #(parameter AW = 6) (
    input wire clk, we,
    input wire [AW-1:0] wa, ra,
    input wire [7:0] wd,
    output reg [7:0] q
);
    (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] mem [0:(1<<AW)-1];
    always @(posedge clk) begin
        if (we) mem[wa] <= wd;
        q <= mem[ra];
    end
endmodule

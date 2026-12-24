//============================================================================
//  score_keeper - keeps a high-score table that the original board lost at power-off
//
//  The table (N bytes at WORK) and its saved copy (at VAULT) live in the same 16K RAM block, which the board's CPU
//  uses only below 2000. The saved copy is also the file in config/nvram: N bytes, "H", "S", ID, sum of the N bytes.
//
//  - The file is written into the copy while the board is in reset.
//  - trap: the program has just written its default table. The CPU is held, and a valid copy replaces the defaults.
//  - touch: the program writes to the table. One second after the last write the CPU is held for some microseconds,
//    the table goes into the copy, and request asks MiSTer to save it.
//
//  Some programs restart by themselves: the copy, not the table, is what survives.
//  XTRA: the program also keeps the best score at XA (its low byte, copy byte 9) and XA+1 (high byte, copy byte 8).
//============================================================================
module score_keeper #(
    parameter  [9:0] N     = 10'd50,
    parameter  [7:0] ID    = 8'd0,
    parameter [13:0] WORK  = 14'h0270,
    parameter        XTRA  = 1'b0,
    parameter [13:0] XA    = 14'h0000,
    // the board's other game (alt = 1), without XTRA
    parameter  [9:0] N2    = N,
    parameter  [7:0] ID2   = ID,
    parameter [13:0] WORK2 = WORK,
    parameter [27:0] QUIET = 28'd80_000_000
)(
    input             clk,
    input             run,             // board out of reset
    input             alt,
    input             en,              // this board is running the game the keeper is for
    input             trap,
    input             touch,
    output reg        hold,            // freeze the CPU
    // RAM port A while own is high; the board's own signals otherwise
    output            own,
    output     [13:0] addr,
    output            we,
    output      [7:0] din,
    input       [7:0] q,
    // file side
    input             nv_download, nv_wr,
    input       [9:0] nv_addr,
    input       [7:0] nv_din,
    output     [13:0] nv_raddr,        // RAM port B
    output reg        request
);
    localparam [13:0] VAULT = 14'h2000;
    localparam [2:0] IDLE = 3'd0, SETTLE = 3'd1, CHECK = 3'd2, LOAD = 3'd3, STORE = 3'd4, RELEASE = 3'd5;

    reg  [2:0] st;
    reg  [3:0] w;
    reg  [9:0] i;
    reg  [1:0] t;                      // four clocks a byte: address, address, take, write
    reg  [7:0] d, sum;
    reg        bad, store, ready, dirty, touch_q, trap_q;
    reg [27:0] quiet;

    // header bytes at n .. n+3
    wire [9:0] n   = alt ? N2 : N;
    wire [9:0] hi  = i - n;
    wire       hdr = (i >= n);
    wire [7:0] hd  = (hi[1:0] == 2'd0) ? "H" : (hi[1:0] == 2'd1) ? "S" : (hi[1:0] == 2'd2) ? (alt ? ID2 : ID) : sum;
    wire       act = (st == CHECK) | (st == LOAD) | (st == STORE);

    wire [13:0] va = VAULT + {4'd0, i};
    wire [13:0] wa = (alt ? WORK2 : WORK) + {4'd0, i};
    wire [13:0] load_src = hdr ? VAULT + (hi[0] ? 14'd8 : 14'd9) : va;
    wire [13:0] load_dst = hdr ? XA + {13'd0, hi[0]} : wa;

    wire dl = ~run & en & nv_download;
    assign own  = dl | act;
    assign addr = dl ? VAULT + {4'd0, nv_addr} :
                  (st == LOAD)  ? ((t == 2'd3) ? load_dst : load_src) :
                  (st == STORE) ? ((t == 2'd3) ? va : wa) : va;
    assign we   = dl ? nv_wr : (t == 2'd3) & ((st == LOAD) | (st == STORE));
    assign din  = dl ? nv_din : (st == STORE && hdr) ? hd : d;
    assign nv_raddr = VAULT + {4'd0, nv_addr};

    always @(posedge clk) begin
        request <= 1'b0;  touch_q <= touch;  trap_q <= trap;
        if (!run || !en) begin
            st <= IDLE; hold <= 1'b0; ready <= 1'b0; dirty <= 1'b0; quiet <= 28'd0; touch_q <= 1'b0; trap_q <= 1'b0;
            w <= 4'd0; i <= 10'd0; t <= 2'd0; d <= 8'd0; sum <= 8'd0; bad <= 1'b0; store <= 1'b0;
        end else case (st)
            IDLE: begin
                i <= 10'd0; t <= 2'd0; sum <= 8'd0; bad <= 1'b0; w <= 4'd0;
                if (trap && !trap_q) begin hold <= 1'b1; store <= 1'b0; st <= SETTLE; end
                else if (ready && touch && !touch_q) begin dirty <= 1'b1; quiet <= QUIET; end
                else if (dirty) begin
                    if (quiet != 28'd0) quiet <= quiet - 28'd1;
                    else begin hold <= 1'b1; store <= 1'b1; st <= SETTLE; end
                end
            end
            // The CPU finishes what it had started.
            SETTLE: begin w <= w + 4'd1; if (&w) st <= store ? STORE : CHECK; end
            CHECK: begin
                t <= t + 2'd1;
                if (t == 2'd2) d <= q;
                if (t == 2'd3) begin
                    i <= i + 10'd1;
                    if (!hdr) sum <= sum + d; else if (d != hd) bad <= 1'b1;
                    if (hdr && hi[1:0] == 2'd3) begin i <= 10'd0; st <= (bad || d != hd) ? RELEASE : LOAD; end
                end
            end
            LOAD: begin
                t <= t + 2'd1;
                if (t == 2'd2) d <= q;
                if (t == 2'd3) begin
                    i <= i + 10'd1;
                    if (i == n - 10'd1 + ((XTRA && !alt) ? 10'd2 : 10'd0)) st <= RELEASE;
                end
            end
            STORE: begin
                t <= t + 2'd1;
                if (t == 2'd2) d <= q;
                if (t == 2'd3) begin
                    i <= i + 10'd1;
                    if (!hdr) sum <= sum + d;
                    else if (hi[1:0] == 2'd3) begin st <= RELEASE; request <= 1'b1; end
                end
            end
            // The RAM output is the CPU's again before the CPU moves.
            RELEASE: begin
                w <= w + 4'd1; ready <= 1'b1; dirty <= 1'b0;
                if (&w) begin hold <= 1'b0; st <= IDLE; end
            end
            default: st <= IDLE;
        endcase
    end
endmodule

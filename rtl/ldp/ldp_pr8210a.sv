//============================================================================
// ldp_pr8210a.sv - Pioneer PR-8210-A with the external control connector, as
// Williams used it: serial commands plus direct track jumps.
//
// A model of the behaviour, not of the player's circuit: its firmware is not
// available here. Timing guesses are listed in docs/StarRider.md.
//
// Serial word: 11 pulses, 1.05 ms apart for 0 and 2.1 ms for 1: 001 ccccc 00.
// The same command within 100 ms counts once. A jump moves one track, which is one
// frame. While jump_ctl is low the player's own still picture has no effect: the
// disc plays, and the other board holds the picture by jumping back every turn.
//============================================================================
module ldp_pr8210a
#(
    parameter int CLKS_PER_US = 80,
    parameter int SPINUP_MS   = 6000,
    parameter int SEEK_MS     = 600,        // shortest search: the PIF looks for the lamp until 450 ms after the last key
    parameter int SEEK_SHIFT  = 4,          // plus the distance / 2^n in ms
    parameter bit FIRST_FIELD = 1'b0        // disc_field in which a new frame starts
)
(
    input  logic        clk,
    input  logic        reset,

    // the disc's sync (ff_disc_sync)
    input  logic        field_start,
    input  logic        disc_field,
    input  logic        line_start,
    input  logic  [8:0] line,

    input  logic        jump_n, scan_c, jump_ctl, remote_ctl, remote,
    output logic        standby,            // the lamp: flashes while the disc is not up to speed or is searching
    output logic        squelch_n,          // low = no picture
    output logic        vref_n,
    output logic        code,               // biphase picture number on the lines before the picture

    output logic [16:0] frame,
    output logic [15:0] forecast,           // the next frame if the speed stays
    input  logic  [2:0] plan,               // jumps to come before the next frame, for the forecast only
    input  logic        plan_fwd,
    output logic        moving,
    output logic  [2:0] unmute,             // sound 2, sound 1, picture
    output logic  [8:0] state               // for tests: new command, mode, command
);
    //---------------------------------------------------------------- milliseconds
    localparam int MS = CLKS_PER_US * 1000;
    logic [16:0] pre;
    logic        ms;
    always_ff @(posedge clk)
        if (reset || pre == 17'(MS - 1)) begin pre <= 17'd0;  ms <= ~reset; end
        else begin pre <= pre + 17'd1;  ms <= 1'b0; end

    //---------------------------------------------------------------- serial commands
    localparam int GAP_ONE = CLKS_PER_US * 1500;
    localparam int GAP_END = CLKS_PER_US * 4000;
    logic [18:0] gap;
    logic  [9:0] sr;
    logic  [3:0] nb;
    logic        low_q, word;
    logic  [4:0] cmd, last_cmd;
    logic  [6:0] rep;                       // ms left in which last_cmd is a repeat
    wire         low = ~remote & ~remote_ctl;
    wire   [9:0] sr_n = {sr[8:0], gap >= 19'(GAP_ONE)};
    always_ff @(posedge clk) begin
        word  <= 1'b0;
        low_q <= low;
        if (reset) begin
            gap <= 19'(GAP_END);  nb <= 4'd0;  sr <= 10'd0;  low_q <= 1'b1;  cmd <= 5'd0;  last_cmd <= 5'd0;  rep <= 7'd0;
        end else begin
            if (ms && rep != 7'd0) rep <= rep - 7'd1;
            if (low & ~low_q) begin
                gap <= 19'd0;
                if (gap >= 19'(GAP_END)) nb <= 4'd0;        // first pulse of a word
                else begin
                    sr <= sr_n;
                    nb <= (nb == 4'd9) ? 4'd0 : nb + 4'd1;
                    if (nb == 4'd9 && sr_n[9:7] == 3'b001 && sr_n[1:0] == 2'b00) begin
                        cmd      <= sr_n[6:2];
                        last_cmd <= sr_n[6:2];
                        if (sr_n[6:2] != last_cmd || rep == 7'd0) begin word <= 1'b1;  rep <= 7'd100; end
                    end
                end
            end else if (gap < 19'(GAP_END)) gap <= gap + 19'd1;
        end
    end
    // first bit sent on the left
    localparam logic [4:0] PLAY = 5'b10100, PAUSE = 5'b01010, STEP_F = 5'b00100, STEP_R = 5'b10010, SOUND1 = 5'b01110, SOUND2 = 5'b10110,
                           SEARCH = 5'b11010, REJECT = 5'b11110;
    function automatic logic [4:0] digit(input logic [4:0] c);  // {is a digit, value}
        case (c)
            5'h01: digit = 5'h10;  5'h11: digit = 5'h11;  5'h09: digit = 5'h12;  5'h19: digit = 5'h13;  5'h05: digit = 5'h14;
            5'h15: digit = 5'h15;  5'h0D: digit = 5'h16;  5'h1D: digit = 5'h17;  5'h03: digit = 5'h18;  5'h13: digit = 5'h19;
            default: digit = 5'h00;
        endcase
    endfunction
    wire [4:0] dig = digit(cmd);

    //---------------------------------------------------------------- transport
    typedef enum logic [2:0] {PARKED, SPINUP, STILL, RUN, SEEK} mode_t;
    mode_t       mode;
    logic [16:0] num;
    logic        entry, jump_q;
    logic [13:0] timer;
    logic  [6:0] blink;
    logic  [1:0] snd;
    wire         up    = (mode == STILL) || (mode == RUN);
    wire         turn  = field_start & (disc_field == FIRST_FIELD);
    wire         jump  = jump_q & ~jump_n & ~jump_ctl;
    localparam logic [16:0] LAST = 17'd54000;
    function automatic logic [16:0] go(input logic [16:0] f, input logic fwd);
        return fwd ? ((f >= LAST) ? LAST : f + 17'd1) : ((f <= 17'd1) ? 17'd1 : f - 17'd1);
    endfunction
    wire [16:0] tgt = (num > LAST) ? LAST : (num == 17'd0) ? 17'd1 : num;

    always_ff @(posedge clk) begin
        jump_q <= jump_n;
        if (reset) begin
            mode <= PARKED;  frame <= 17'd1;  num <= 17'd0;  entry <= 1'b0;  timer <= 14'd0;  blink <= 7'd0;  standby <= 1'b0;
            snd <= 2'b11;  jump_q <= 1'b1;
        end else begin
            if (ms && timer != 14'd0) timer <= timer - 14'd1;
            if (up || mode == PARKED) begin
                standby <= 1'b0;  blink <= 7'd0;
            end else if (ms) begin                          // 4 flashes a second
                blink <= (blink == 7'd124) ? 7'd0 : blink + 7'd1;
                if (blink == 7'd0) standby <= ~standby;
            end

            if (up) begin
                if (jump)                                        frame <= go(frame, scan_c);
                else if (turn && (mode == RUN || !jump_ctl))     frame <= go(frame, 1'b1);
            end
            if (mode == SPINUP && timer == 14'd0) begin mode <= RUN;  frame <= 17'd1; end
            if (mode == SEEK) begin
                if (timer == 14'd0) begin mode <= STILL;  frame <= tgt; end
            end

            if (word)
                case (cmd)
                    REJECT: begin mode <= PARKED;  entry <= 1'b0; end
                    PLAY:
                        if (mode == PARKED) begin
                            mode <= SPINUP;  timer <= 14'(SPINUP_MS);  snd <= 2'b11;
                        end else if (up) begin mode <= RUN;  entry <= 1'b0; end
                    PAUSE:  if (up) mode <= STILL;
                    STEP_F: if (up) begin mode <= STILL;  if (jump_ctl) frame <= go(frame, 1'b1); end
                    STEP_R: if (up) begin mode <= STILL;  if (jump_ctl) frame <= go(frame, 1'b0); end
                    SOUND1: if (up) snd[0] <= ~snd[0];
                    SOUND2: if (up) snd[1] <= ~snd[1];
                    SEARCH:
                        if (up && !entry) begin entry <= 1'b1;  num <= 17'd0; end
                        else if (up) begin
                            entry <= 1'b0;  mode <= SEEK;
                            timer <= 14'(SEEK_MS) + 14'(((tgt > frame) ? tgt - frame : frame - tgt) >> SEEK_SHIFT);
                        end
                    default: if (dig[4] && entry) num <= 17'(num * 17'd10) + 17'(dig[3:0]);
                endcase
        end
    end
    assign state     = {word, mode, cmd};
    assign moving    = (mode == SEEK) || (mode == SPINUP);
    assign squelch_n = up;
    assign unmute    = up ? {snd, 1'b1} : 3'b000;
    // The vertical blanking. The PIF's timer interrupt that ends in a jump keeps it busy until about line 12, and right after
    // the pulse it reads FIELD, which the VGG settles at line 8. A pulse that ends before line 14 is missed.
    assign vref_n    = ~(line >= 9'd1 && line < 9'd21);

    // The next frame: one further, and the jumps the other board has planned. That plan stands 4 ms after the turn began, so the
    // forecast is made in the middle of the first field, and once more in the last lines before the frame.
    wire signed [17:0] fc = $signed({1'b0, frame}) + ((mode == STILL && jump_ctl) ? 18'sd0 : 18'sd1)
                          + (plan_fwd ? $signed({15'd0, plan}) : -$signed({15'd0, plan}));
    always_ff @(posedge clk)
        if (reset) forecast <= 16'd1;
        else if (mode == SEEK) forecast <= tgt[15:0];
        else if (line_start && line == ((disc_field == FIRST_FIELD) ? 9'd150 : 9'd245))
            forecast <= (fc < 18'sd1) ? 16'd1 : (fc > 18'sd54000) ? 16'(LAST) : fc[15:0];

    //---------------------------------------------------------------- picture number: F8 0000 + five digits, lines 17 and 18 of the field
    logic [19:0] bcd;
    logic [16:0] bin;
    logic  [4:0] bn;
    logic [23:0] cs;
    logic [12:0] ct;
    logic  [5:0] half;
    function automatic logic [19:0] add3(input logic [19:0] b);
        for (int i = 0; i < 5; i++) add3[4*i +: 4] = (b[4*i +: 4] >= 4'd5) ? b[4*i +: 4] + 4'd3 : b[4*i +: 4];
    endfunction
    wire [19:0] b3 = add3(bcd);
    localparam int US12 = CLKS_PER_US * 12;
    always_ff @(posedge clk) begin
        if (reset) begin
            bn <= 5'd0;  code <= 1'b0;  ct <= 13'd0;  half <= 6'd48;  cs <= 24'd0;  bcd <= 20'd0;  bin <= 17'd0;
        end else begin
            if (line_start && line == 9'd14) begin
                bin <= frame;  bcd <= 20'd0;  bn <= 5'd17;
            end else if (bn != 5'd0) begin
                {bcd, bin} <= {b3[18:0], bin, 1'b0};  bn <= bn - 5'd1;
            end
            if (line_start && (line == 9'd16 || line == 9'd17) && up) begin
                cs <= 24'hF80000 | {4'd0, bcd};  ct <= 13'(US12);  half <= 6'd0;
            end else if (half < 6'd48) begin
                if (ct != 13'd0) ct <= ct - 13'd1;
                else begin
                    ct   <= 13'(CLKS_PER_US - 1);
                    code <= cs[23] ~^ half[0];      // 1: low, then high
                    half <= half + 6'd1;
                    if (half[0]) cs <= {cs[22:0], 1'b0};
                end
            end else if (ct != 13'd0) ct <= ct - 13'd1;
            else code <= 1'b0;
        end
    end
endmodule

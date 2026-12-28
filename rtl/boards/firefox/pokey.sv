//============================================================================
// pokey.sv - Atari POKEY (C012294): the four sound channels, random numbers and the
// registers a board without keyboard, paddles and serial port can see.
//
// ce is the 1.79 MHz clock and ends a bus cycle. Pots are grounded: a scan always
// runs to 228. Serial port, keyboard and interrupts are not here.
//============================================================================
module pokey
(
    input  logic       clk,
    input  logic       reset,           // power-up; the chip has no reset pin
    input  logic       ce,
    input  logic       cs,
    input  logic       we,
    input  logic [3:0] a,
    input  logic [7:0] din,
    output logic [7:0] q,
    output logic [5:0] snd              // sum of the channels, 0-60
);
    logic [7:0] f [1:4], c [1:4], ctl, irqen;
    logic [1:0] sk;
    logic       stimer;
    logic [7:0] potc;
    logic       scan;

    //---------------------------------------------------------------- clocks and noise; SKCTL 1:0 = 0 holds them
    logic  [4:0] d28;
    logic  [6:0] d114;
    logic        t64, t15;
    logic  [3:0] p4;
    logic  [4:0] p5;
    logic [16:0] p17;
    logic  [8:0] p9;
    logic  [3:1] p4d, p5d, p17d;        // each channel sees the noise one clock later than the one before
    wire         run = (sk != 2'd0);
    wire         n17 = ctl[7] ? p9[0] : p17[0];
    always_ff @(posedge clk)
        if (reset | (ce & ~run)) begin
            d28 <= 5'd0;  d114 <= 7'd0;  t64 <= 1'b0;  t15 <= 1'b0;
            p4 <= 4'hF;  p5 <= 5'h1F;  p9 <= 9'h1FF;  p17 <= 17'h1FFFF;  p4d <= 3'd0;  p5d <= 3'd0;  p17d <= 3'd0;
        end else if (ce) begin
            t64  <= (d28 == 5'd27);     d28  <= (d28 == 5'd27)   ? 5'd0 : d28 + 5'd1;
            t15  <= (d114 == 7'd113);   d114 <= (d114 == 7'd113) ? 7'd0 : d114 + 7'd1;
            p4   <= {p4[0] ^ p4[1], p4[3:1]};
            p5   <= {p5[0] ^ p5[2], p5[4:1]};
            p9   <= {p9[0] ^ p9[5], p9[8:1]};
            p17  <= {p17[0] ^ p17[5], p17[16:1]};
            p4d  <= {p4d[2:1], p4[0]};
            p5d  <= {p5d[2:1], p5[0]};
            p17d <= {p17d[2:1], n17};
        end
    wire base = ctl[0] ? t15 : t64;

    //---------------------------------------------------------------- timers. A fast timer needs 4 clocks to reload, a fast pair 7.
    logic [7:0] n [1:4];
    logic [2:0] w1, w3;                 // reload delay of 1.79 MHz timers
    logic [4:1] tick;
    wire        fast1 = ctl[6], fast3 = ctl[5], j12 = ctl[4], j34 = ctl[3];
    wire        en1 = fast1 | base, en3 = fast3 | base;
    wire        z1 = (n[1] == 8'd0), z2 = (n[2] == 8'd0), z3 = (n[3] == 8'd0), z4 = (n[4] == 8'd0);
    always_comb begin
        // a pair counts as one 16-bit timer: the low half borrows from the high half
        tick[1] = en1 & z1 & (w1 == 3'd0);
        tick[2] = j12 ? (en1 & z1 & z2 & (w1 == 3'd0)) : (base & z2);
        tick[3] = en3 & z3 & (w3 == 3'd0);
        tick[4] = j34 ? (en3 & z3 & z4 & (w3 == 3'd0)) : (base & z4);
    end
    always_ff @(posedge clk)
        if (reset) begin
            n[1] <= 8'd0;  n[2] <= 8'd0;  n[3] <= 8'd0;  n[4] <= 8'd0;  w1 <= 3'd0;  w3 <= 3'd0;
        end else if (ce) begin
            if (stimer) begin
                n[1] <= f[1];  n[2] <= f[2];  n[3] <= f[3];  n[4] <= f[4];  w1 <= 3'd0;  w3 <= 3'd0;
            end else begin
                if (en1) begin
                    if (~z1)             n[1] <= n[1] - 8'd1;
                    else if (w1 != 3'd0) w1 <= w1 - 3'd1;
                    if (tick[1]) begin
                        n[1] <= (j12 & ~z2) ? 8'hFF : f[1];
                        if (fast1 & (~j12 | z2)) w1 <= j12 ? 3'd6 : 3'd3;
                    end
                end
                if (j12) begin
                    if (tick[1]) n[2] <= z2 ? f[2] : n[2] - 8'd1;
                end else if (base) n[2] <= z2 ? f[2] : n[2] - 8'd1;
                if (en3) begin
                    if (~z3)             n[3] <= n[3] - 8'd1;
                    else if (w3 != 3'd0) w3 <= w3 - 3'd1;
                    if (tick[3]) begin
                        n[3] <= (j34 & ~z4) ? 8'hFF : f[3];
                        if (fast3 & (~j34 | z4)) w3 <= j34 ? 3'd6 : 3'd3;
                    end
                end
                if (j34) begin
                    if (tick[3]) n[4] <= z4 ? f[4] : n[4] - 8'd1;
                end else if (base) n[4] <= z4 ? f[4] : n[4] - 8'd1;
            end
        end

    //---------------------------------------------------------------- channels
    logic [4:1] o, x;
    logic       hp1, hp2;
    wire  [4:1] v4 = {p4d, p4[0]}, v5 = {p5d, p5[0]}, v17 = {p17d, n17};
    genvar i;
    generate for (i = 1; i <= 4; i = i + 1) begin : ch
        always_ff @(posedge clk)
            if (reset) o[i] <= 1'b0;
            else if (ce) begin
                if (stimer) o[i] <= (i < 3);
                else if (tick[i] & (c[i][7] | v5[i]))
                    o[i] <= c[i][5] ? ~o[i] : c[i][6] ? v4[i] : v17[i];
            end
    end endgenerate
    always_ff @(posedge clk) if (ce) begin
        if (tick[3]) hp1 <= o[1];
        if (tick[4]) hp2 <= o[2];
    end
    assign x = {o[4], o[3], o[2] ^ (ctl[1] & hp2), o[1] ^ (ctl[2] & hp1)};
    function automatic logic [5:0] vol(input logic [7:0] ac, input logic on);
        return (ac[4] | on) ? {2'b00, ac[3:0]} : 6'd0;
    endfunction
    always_ff @(posedge clk) if (ce) snd <= vol(c[1], x[1]) + vol(c[2], x[2]) + vol(c[3], x[3]) + vol(c[4], x[4]);

    //---------------------------------------------------------------- registers
    always_ff @(posedge clk)
        if (reset) begin
            for (int k = 1; k <= 4; k++) begin f[k] <= 8'd0;  c[k] <= 8'd0; end
            ctl <= 8'd0;  sk <= 2'd0;  irqen <= 8'd0;  stimer <= 1'b0;  potc <= 8'd228;  scan <= 1'b0;
        end else if (ce) begin
            stimer <= cs & we & (a == 4'd9);
            if (scan & t15) begin
                if (potc == 8'd228) scan <= 1'b0; else potc <= potc + 8'd1;
            end
            if (cs & we) begin
                if (~a[3]) begin
                    if (a[0]) c[{1'b0, a[2:1]} + 3'd1] <= din;
                    else      f[{1'b0, a[2:1]} + 3'd1] <= din;
                end
                case (a)
                    4'd8:    ctl <= din;
                    4'd11:   begin potc <= 8'd0;  scan <= 1'b1; end
                    4'd14:   irqen <= din;
                    4'd15:   sk <= din[1:0];
                    default: ;
                endcase
            end
        end
    always_comb
        if (~a[3]) q = potc;
        else
            case (a)
                4'd8:    q = {8{scan}};
                4'd10:   q = ~(ctl[7] ? p9[7:0] : p17[15:8]);
                default: q = 8'hFF;                 // no key, no serial data, no interrupt
            endcase
endmodule

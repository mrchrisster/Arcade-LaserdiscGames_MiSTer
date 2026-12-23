//============================================================================
// astron_sound.sv — Astron Belt's analog sound board, Sega 834-5195, after its
// circuit diagram (Bally Midway drawing M051-00A30-A044).
//
// 8255 port A through an inverting LS240:
//   PA3-0  ~code into a 74LS145: 0-3 alarms, 4 player shot, 5 enemy shot. The game
//          pulses the code; the falling edge starts a 74123 one-shot.
//   PA4    flying sound   PA5 disc sound   PA6 all sound on   PA7 body sonic (seat, unused)
//
// Alarms:  555 with 12K + 56K and .022 / .01 / .0068 / .0047 uF, on for 43 ms (47K, 3.3 uF),
//          the capacitor's voltage is the sound. The drawing says 680 PF for alarm 2, which would
//          be 17 kHz; recordings of a real board have 1691 Hz, so it is 6800 pF.
// Enemy:   a triangle VCO swept by a 19 Hz 555 (6.8K + 22K, 1.5 uF) through 10K / 1 uF, running
//          all the time and switched through for 267 ms (47K, 20 uF). The op amps' slew rate
//          bends the sweep: 3.8 kHz at the top, not the 8 kHz the parts alone give.
// Flying:  MM5837 noise through a 350 Hz band-pass, Q 5 (51K, 4.7K, 470K, 2 x .01 uF), faded.
// Shot:    a square VCO with noise on its control voltage. The drawing leaves out the values of
//          its sweep (R72, R73, C54), so pitch and fade follow the recording, not the parts.
// Levels:  mixing resistors 56K / 220K / 56K / 100K, checked against the recordings.
//============================================================================
module astron_sound
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000
)
(
    input                    clk,
    input                    reset_n,
    input              [7:0] pa,
    output reg signed [15:0] sound,        // centred on 0
    output reg         [7:0] disc_gain     // 255 = full disc sound, 0 = faded out
);
    //------------------------------------------------- 1 MHz and 50 kHz ticks --
    reg [31:0] acc; reg t1; reg [4:0] div; reg t50;
    wire [32:0] nxt = {1'b0, acc} + 33'd1_000_000;
    always @(posedge clk) begin
        t1 <= 1'b0; t50 <= 1'b0;
        if (!reset_n) begin acc <= 0; div <= 0; end
        else if (nxt >= {1'b0, CLK_HZ}) begin
            acc <= nxt[31:0] - CLK_HZ; t1 <= 1'b1;
            if (div == 5'd19) begin div <= 0; t50 <= 1'b1; end else div <= div + 5'd1;
        end else acc <= nxt[31:0];
    end

    //------------------------------------------------- one-shots ---------------
    wire [3:0] code = ~pa[3:0];
    reg  [3:0] code_d;
    reg [18:0] al_t [0:3];
    reg [18:0] en_t;
    wire       new_code = code != code_d;
    wire       shot     = new_code && code == 4'd4;
    integer i;
    always @(posedge clk) begin
        code_d <= code;
        if (!reset_n) begin code_d <= 4'hF; en_t <= 0; for (i = 0; i < 4; i = i + 1) al_t[i] <= 0; end
        else begin
            if (t1) begin
                if (en_t != 0) en_t <= en_t - 19'd1;
                for (i = 0; i < 4; i = i + 1) if (al_t[i] != 0) al_t[i] <= al_t[i] - 19'd1;
            end
            if (new_code && code[3:2] == 2'd0) al_t[code[1:0]] <= 19'd43_400;
            if (new_code && code == 4'd5)      en_t            <= 19'd267_000;
        end
    end

    //------------------------------------------------- alarms: 555 capacitors --
    // One after the other on one multiplier, once per microsecond. 5 V = 2^22.
    localparam [21:0] V13 = 22'd1398101, V23 = 22'd2796202;
    reg [21:0] cv [0:3];
    reg  [3:0] chg;
    reg  [2:0] ph; reg [1:0] an;
    reg [17:0] m_a; reg [11:0] m_k; reg [29:0] m_p;
    // 2^20 * 1 us / RC: charge through 68K, discharge through 56K
    function [11:0] kc(input [1:0] n); case (n) 0: kc = 12'd701;  1: kc = 12'd1542; 2: kc = 12'd2268; default: kc = 12'd3281; endcase endfunction
    function [11:0] kd(input [1:0] n); case (n) 0: kd = 12'd851;  1: kd = 12'd1872; 2: kd = 12'd2754; default: kd = 12'd3984; endcase endfunction
    wire        on  = al_t[an] != 0;
    wire [21:0] up  = 22'h3FFFFF - cv[an];
    always @(posedge clk) begin
        m_p <= m_a * m_k;
        if (!reset_n) begin ph <= 0; an <= 0; chg <= 4'hF; for (i = 0; i < 4; i = i + 1) cv[i] <= 0; end
        else case (ph)
            3'd0: if (t1) begin an <= 0; ph <= 3'd1; end
            3'd1: begin
                if (!on) chg[an] <= 1'b0; else if (cv[an] < V13) chg[an] <= 1'b1; else if (cv[an] > V23) chg[an] <= 1'b0;
                ph <= 3'd2;
            end
            3'd2: begin m_a <= chg[an] ? up[21:4] : cv[an][21:4]; m_k <= chg[an] ? kc(an) : kd(an); ph <= 3'd3; end
            3'd3: ph <= 3'd4;
            3'd4: begin
                cv[an] <= chg[an] ? cv[an] + {8'd0, m_p[29:16]} : cv[an] - {8'd0, m_p[29:16]};
                an <= an + 2'd1; ph <= (an == 2'd3) ? 3'd0 : 3'd1;
            end
            default: ph <= 0;
        endcase
    end
    wire [23:0] al_sum = {2'd0, cv[0]} + cv[1] + cv[2] + cv[3];

    //------------------------------------------------- noise: MM5837 ------------
    reg [16:0] lfsr; reg [3:0] nd;
    always @(posedge clk)
        if (!reset_n) begin lfsr <= 17'h1ACE5; nd <= 0; end
        else if (t1) begin if (nd == 4'd9) begin nd <= 0; lfsr <= {lfsr[15:0], lfsr[16] ^ lfsr[13]}; end else nd <= nd + 4'd1; end
    wire noise = lfsr[16];

    //------------------------------------------------- enemy shot --------------
    // The 555 is high for 30.0 ms, low for 22.9 ms. u = control voltage, 1.0 = 2^20.
    reg [15:0] lfo; reg [19:0] u; reg [23:0] en_ph; reg [15:0] en_inc;
    wire       lfo_hi = lfo < 16'd29_950;
    wire [19:0] nu  = ~u;                                  // 1 - u
    reg  [17:0] nu2;                                       // (1 - u)^2
    reg  [31:0] en_m;
    always @(posedge clk) begin
        nu2  <= (nu[19:11] * nu[19:11]);
        en_m <= (18'h3FFFF - nu2) * 14'd15820 >> 4;        // 3770 Hz above the lowest pitch, 2^24 per 1 MHz step
        if (!reset_n) begin lfo <= 0; u <= 0; en_ph <= 0; en_inc <= 0; end
        else begin
            if (t1) begin
                lfo   <= (lfo == 16'd52_829) ? 16'd0 : lfo + 16'd1;
                en_ph <= en_ph + en_inc;
            end
            if (t50) begin
                u      <= lfo_hi ? u + (nu >> 9) + (nu >> 11) : u - (u >> 9) - (u >> 11);
                en_inc <= en_m[29:14] * 4 + 16'd800;
            end
        end
    end
    wire [12:0] tri_u = en_ph[23] ? ~en_ph[22:10] : en_ph[22:10];
    wire signed [14:0] en_o = (en_t != 0) ? $signed({2'b00, tri_u}) - 15'sd4096 : 15'sd0;

    //------------------------------------------------- player shot -------------
    // Two rises of 40 ms, then the long fall (time constant 164 ms); held for 330 ms, then faded.
    reg [18:0] sh_t; reg sh_on; reg [23:0] sh_f;           // sh_f: phase step * 256
    reg [23:0] sh_ph; reg [19:0] sh_g;
    localparam [23:0] F600 = 24'd2_576_980, F1400 = 24'd6_012_954;
    wire [16:0] sh_step = {1'b0, sh_f[23:8]} + (noise ? {2'b00, sh_f[23:9]} : -{2'b00, sh_f[23:9]});   // noise: +-50 %
    wire sh_restart = sh_t == 19'd40_000;
    always @(posedge clk)
        if (!reset_n) begin sh_on <= 0; sh_t <= 0; sh_f <= 0; sh_ph <= 0; sh_g <= 0; end
        else if (shot) begin sh_on <= 1; sh_t <= 0; sh_f <= F600; sh_g <= 20'hFFFFF; end
        else if (sh_on) begin
            if (t1) begin
                if (sh_t != 19'h7FFFF) sh_t <= sh_t + 19'd1;
                sh_ph <= sh_ph + {7'd0, sh_step};
                if (sh_restart) sh_f <= F600; else if (sh_t == 19'd80_000) sh_f <= F1400;
            end
            if (t50) begin
                if (sh_t < 19'd80_000) sh_f <= sh_f + 24'd2362;              // to 1700 Hz in 40 ms
                else sh_f <= sh_f - (sh_f >> 13);
                if (sh_t > 19'd330_000) sh_g <= sh_g - (sh_g >> 13);
                if (sh_g < 20'd16384) sh_on <= 0;
            end
        end
    wire signed [14:0] sh_o = !sh_on ? 15'sd0 : sh_ph[23] ? $signed({2'b00, sh_g[19:7]}) : -$signed({2'b00, sh_g[19:7]});

    //------------------------------------------------- flying sound ------------
    reg signed [21:0] bp, lp; reg [15:0] fl_g; reg n_d;
    wire signed [21:0] fl_in = (noise & n_d) ? 22'sd131072 : (noise | n_d) ? 22'sd0 : -22'sd131072;
    wire signed [21:0] hp    = fl_in - lp - (bp >>> 3) - (bp >>> 4);                               // Q 5.3
    reg  signed [31:0] fl_m;
    always @(posedge clk) begin
        fl_m <= $signed(bp[21:6]) * $signed({1'b0, fl_g[15:1]});
        if (!reset_n) begin bp <= 0; lp <= 0; fl_g <= 0; n_d <= 0; end
        else begin
            if (t1 && nd == 4'd9) n_d <= noise;
            if (t50) begin
                bp <= bp + (hp >>> 5) + (hp >>> 7) + (hp >>> 8);                                   // 342 Hz
                lp <= lp + (bp >>> 5) + (bp >>> 7) + (bp >>> 8);
                fl_g <= pa[4] ? fl_g + ((16'hFFFF - fl_g) >> 11) : fl_g - (fl_g >> 12) - (fl_g != 0);
            end
        end
    end
    wire signed [15:0] fl_o = fl_m[31:16];

    //------------------------------------------------- mix ---------------------
    // Summed every microsecond over one 50 kHz sample, then the coupling capacitors' high-pass (56 ms).
    // The one-shot thump of the alarms comes from that high-pass, as on the board.
    // Levels of the four sources: from recordings of a real board, alarms 0.21 of full scale.
    reg signed [22:0] sum; reg signed [29:0] dc;                          // dc = offset * 2^11
    // Three registered steps; the sources only move once per microsecond (80 clocks), so nothing changes in the sum.
    reg signed [23:0] al_q; reg signed [14:0] en_q, sh_q; reg signed [15:0] fl_q;
    reg signed [17:0] mx_a, mx_b, mix;
    always @(posedge clk) begin
        al_q <= al_sum; en_q <= en_o; sh_q <= sh_o; fl_q <= fl_o;
        mx_a <= $signed({2'b00, al_q[23:8]}) + $signed({4'b0000, al_q[23:10]}) + (en_q - (en_q >>> 2));
        mx_b <= ((sh_q >>> 2) + (sh_q >>> 4)) + (fl_q + (fl_q >>> 1) + (fl_q >>> 2));
        mix  <= pa[6] ? mx_a + mx_b : 18'sd0;
    end
    // sum of 20 / 16: the 1.25 is part of the level
    wire signed [18:0] x = sum[22:4];
    wire signed [19:0] y = x - $signed(dc[29:11]);
    always @(posedge clk)
        if (!reset_n) begin sum <= 0; dc <= 0; sound <= 0; disc_gain <= 8'd255; end
        else if (t50) begin
            sum   <= {{5{mix[17]}}, mix};
            dc    <= dc + y - (y >>> 2);                                 // 55 ms at 50 kHz
            sound <= (y > 20'sd32767) ? 16'sd32767 : (y < -20'sd32768) ? -16'sd32768 : y[15:0];
        end else begin
            if (t1) sum <= sum + mix;
            // disc sound fades in within about 70 ms and out within about 330 ms
            if (t1 && lfo[7:0] == 8'd0 && (pa[5] & pa[6]) && disc_gain != 8'd255) disc_gain <= disc_gain + 8'd1;
            if (t1 && lfo[9:0] == 10'd0 && !(pa[5] & pa[6]) && disc_gain != 8'd0) disc_gain <= disc_gain - 8'd1;
        end
endmodule

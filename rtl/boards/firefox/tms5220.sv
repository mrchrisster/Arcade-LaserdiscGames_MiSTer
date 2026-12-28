//============================================================================
// tms5220.sv - TI TMS5220 speech synthesizer, fed by the CPU (no speech ROM).
//
// ce is the RC/oscillator clock (nominally 640 kHz); 80 of them make a sample, 200
// samples a frame. The lattice filter is computed with one multiplier in the clks
// between samples. Tables as published with the chip's decapped ROM.
//============================================================================
module tms5220
(
    input  logic               clk,
    input  logic               reset,       // power off
    input  logic               ce,
    input  logic               ws_n, rs_n,
    input  logic         [7:0] din,
    output logic         [7:0] q,           // status
    output logic               ready_n,
    output logic               int_n,
    output logic signed [13:0] snd          // before the 8-bit DAC's cut: use bits 11:4
);
    //---------------------------------------------------------------- host side
    logic [7:0] fifo [0:15];
    logic [7:0] wlat;
    logic [3:0] head, tail;
    logic [4:0] cnt;
    logic       ws_q, rs_q, busy, is_wr, io_wait;
    logic [4:0] io_t;
    logic       ddis, spen, talkd, talkst;  // speak external, talk request, a frame is playing
    logic       int_f, ts_q, bl_q, be_q;
    wire        ts = spen | talkd;
    wire        bl = (cnt <= 5'd8), be = (cnt == 5'd0);
    assign      ready_n = busy;
    assign      int_n   = ~int_f;

    //---------------------------------------------------------------- timing
    logic [6:0] t80;
    logic [4:0] s25;
    logic [2:0] ip;                         // 0..7: the shifts below; period 7 ends at the target
    wire        samp = ce & (t80 == 7'd79);

    //---------------------------------------------------------------- tables
    function automatic logic [7:0] energy(input logic [3:0] i);
        case (i)
            0: return 0;  1: return 1;  2: return 2;  3: return 3;  4: return 4;  5: return 6;  6: return 8;  7: return 11;
            8: return 16; 9: return 23; 10: return 33; 11: return 47; 12: return 63; 13: return 85; 14: return 114; default: return 0;
        endcase
    endfunction
    // K1 at 0, K2 at 32, K3 to K10 at 64 + 16 n
    function automatic logic [7:0] pitch_t(input logic [5:0] i);
        case (i)
            6'd1: return 8'd15; 6'd2: return 8'd16; 6'd3: return 8'd17; 6'd4: return 8'd18; 6'd5: return 8'd19; 6'd6: return 8'd20;
            6'd7: return 8'd21; 6'd8: return 8'd22; 6'd9: return 8'd23; 6'd10: return 8'd24; 6'd11: return 8'd25; 6'd12: return 8'd26;
            6'd13: return 8'd27; 6'd14: return 8'd28; 6'd15: return 8'd29; 6'd16: return 8'd30; 6'd17: return 8'd31; 6'd18: return 8'd32;
            6'd19: return 8'd33; 6'd20: return 8'd34; 6'd21: return 8'd35; 6'd22: return 8'd36; 6'd23: return 8'd37; 6'd24: return 8'd38;
            6'd25: return 8'd39; 6'd26: return 8'd40; 6'd27: return 8'd41; 6'd28: return 8'd42; 6'd29: return 8'd44; 6'd30: return 8'd46;
            6'd31: return 8'd48; 6'd32: return 8'd50; 6'd33: return 8'd52; 6'd34: return 8'd53; 6'd35: return 8'd56; 6'd36: return 8'd58;
            6'd37: return 8'd60; 6'd38: return 8'd62; 6'd39: return 8'd65; 6'd40: return 8'd68; 6'd41: return 8'd70; 6'd42: return 8'd72;
            6'd43: return 8'd76; 6'd44: return 8'd78; 6'd45: return 8'd80; 6'd46: return 8'd84; 6'd47: return 8'd86; 6'd48: return 8'd91;
            6'd49: return 8'd94; 6'd50: return 8'd98; 6'd51: return 8'd101; 6'd52: return 8'd105; 6'd53: return 8'd109; 6'd54: return 8'd114;
            6'd55: return 8'd118; 6'd56: return 8'd122; 6'd57: return 8'd127; 6'd58: return 8'd132; 6'd59: return 8'd137; 6'd60: return 8'd142;
            6'd61: return 8'd148; 6'd62: return 8'd153; 6'd63: return 8'd159;
            default: return 8'd0;
        endcase
    endfunction
    function automatic logic [7:0] chirp_t(input logic [5:0] i);
        case (i)
            6'd1: return 8'd3; 6'd2: return 8'd15; 6'd3: return 8'd40; 6'd4: return 8'd76; 6'd5: return 8'd108; 6'd6: return 8'd113;
            6'd7: return 8'd80; 6'd8: return 8'd37; 6'd9: return 8'd38; 6'd10: return 8'd76; 6'd11: return 8'd68; 6'd12: return 8'd26;
            6'd13: return 8'd50; 6'd14: return 8'd59; 6'd15: return 8'd19; 6'd16: return 8'd55; 6'd17: return 8'd26; 6'd18: return 8'd37;
            6'd19: return 8'd31; 6'd20: return 8'd29;
            default: return 8'd0;
        endcase
    endfunction
    function automatic logic signed [9:0] k_t(input logic [7:0] i);
        case (i)
            8'd0: return -10'sd501; 8'd1: return -10'sd498; 8'd2: return -10'sd497; 8'd3: return -10'sd495; 8'd4: return -10'sd493; 8'd5: return -10'sd491;
            8'd6: return -10'sd488; 8'd7: return -10'sd482; 8'd8: return -10'sd478; 8'd9: return -10'sd474; 8'd10: return -10'sd469; 8'd11: return -10'sd464;
            8'd12: return -10'sd459; 8'd13: return -10'sd452; 8'd14: return -10'sd445; 8'd15: return -10'sd437; 8'd16: return -10'sd412; 8'd17: return -10'sd380;
            8'd18: return -10'sd339; 8'd19: return -10'sd288; 8'd20: return -10'sd227; 8'd21: return -10'sd158; 8'd22: return -10'sd81; 8'd23: return -10'sd1;
            8'd24: return 10'sd80; 8'd25: return 10'sd157; 8'd26: return 10'sd226; 8'd27: return 10'sd287; 8'd28: return 10'sd337; 8'd29: return 10'sd379;
            8'd30: return 10'sd411; 8'd31: return 10'sd436; 8'd32: return -10'sd328; 8'd33: return -10'sd303; 8'd34: return -10'sd274; 8'd35: return -10'sd244;
            8'd36: return -10'sd211; 8'd37: return -10'sd175; 8'd38: return -10'sd138; 8'd39: return -10'sd99; 8'd40: return -10'sd59; 8'd41: return -10'sd18;
            8'd42: return 10'sd24; 8'd43: return 10'sd64; 8'd44: return 10'sd105; 8'd45: return 10'sd143; 8'd46: return 10'sd180; 8'd47: return 10'sd215;
            8'd48: return 10'sd248; 8'd49: return 10'sd278; 8'd50: return 10'sd306; 8'd51: return 10'sd331; 8'd52: return 10'sd354; 8'd53: return 10'sd374;
            8'd54: return 10'sd392; 8'd55: return 10'sd408; 8'd56: return 10'sd422; 8'd57: return 10'sd435; 8'd58: return 10'sd445; 8'd59: return 10'sd455;
            8'd60: return 10'sd463; 8'd61: return 10'sd470; 8'd62: return 10'sd476; 8'd63: return 10'sd506; 8'd64: return -10'sd441; 8'd65: return -10'sd387;
            8'd66: return -10'sd333; 8'd67: return -10'sd279; 8'd68: return -10'sd225; 8'd69: return -10'sd171; 8'd70: return -10'sd117; 8'd71: return -10'sd63;
            8'd72: return -10'sd9; 8'd73: return 10'sd45; 8'd74: return 10'sd98; 8'd75: return 10'sd152; 8'd76: return 10'sd206; 8'd77: return 10'sd260;
            8'd78: return 10'sd314; 8'd79: return 10'sd368; 8'd80: return -10'sd328; 8'd81: return -10'sd273; 8'd82: return -10'sd217; 8'd83: return -10'sd161;
            8'd84: return -10'sd106; 8'd85: return -10'sd50; 8'd86: return 10'sd5; 8'd87: return 10'sd61; 8'd88: return 10'sd116; 8'd89: return 10'sd172;
            8'd90: return 10'sd228; 8'd91: return 10'sd283; 8'd92: return 10'sd339; 8'd93: return 10'sd394; 8'd94: return 10'sd450; 8'd95: return 10'sd506;
            8'd96: return -10'sd328; 8'd97: return -10'sd282; 8'd98: return -10'sd235; 8'd99: return -10'sd189; 8'd100: return -10'sd142; 8'd101: return -10'sd96;
            8'd102: return -10'sd50; 8'd103: return -10'sd3; 8'd104: return 10'sd43; 8'd105: return 10'sd90; 8'd106: return 10'sd136; 8'd107: return 10'sd182;
            8'd108: return 10'sd229; 8'd109: return 10'sd275; 8'd110: return 10'sd322; 8'd111: return 10'sd368; 8'd112: return -10'sd256; 8'd113: return -10'sd212;
            8'd114: return -10'sd168; 8'd115: return -10'sd123; 8'd116: return -10'sd79; 8'd117: return -10'sd35; 8'd118: return 10'sd10; 8'd119: return 10'sd54;
            8'd120: return 10'sd98; 8'd121: return 10'sd143; 8'd122: return 10'sd187; 8'd123: return 10'sd232; 8'd124: return 10'sd276; 8'd125: return 10'sd320;
            8'd126: return 10'sd365; 8'd127: return 10'sd409; 8'd128: return -10'sd308; 8'd129: return -10'sd260; 8'd130: return -10'sd212; 8'd131: return -10'sd164;
            8'd132: return -10'sd117; 8'd133: return -10'sd69; 8'd134: return -10'sd21; 8'd135: return 10'sd27; 8'd136: return 10'sd75; 8'd137: return 10'sd122;
            8'd138: return 10'sd170; 8'd139: return 10'sd218; 8'd140: return 10'sd266; 8'd141: return 10'sd314; 8'd142: return 10'sd361; 8'd143: return 10'sd409;
            8'd144: return -10'sd256; 8'd145: return -10'sd161; 8'd146: return -10'sd66; 8'd147: return 10'sd29; 8'd148: return 10'sd124; 8'd149: return 10'sd219;
            8'd150: return 10'sd314; 8'd151: return 10'sd409; 8'd160: return -10'sd256; 8'd161: return -10'sd176; 8'd162: return -10'sd96; 8'd163: return -10'sd15;
            8'd164: return 10'sd65; 8'd165: return 10'sd146; 8'd166: return 10'sd226; 8'd167: return 10'sd307; 8'd176: return -10'sd205; 8'd177: return -10'sd132;
            8'd178: return -10'sd59; 8'd179: return 10'sd14; 8'd180: return 10'sd87; 8'd181: return 10'sd160; 8'd182: return 10'sd234; 8'd183: return 10'sd307;
            default: return 10'd0;
        endcase
    endfunction

    //---------------------------------------------------------------- frame reader: one bit per ce from the FIFO
    typedef enum logic [2:0] {R_IDLE, R_ENERGY, R_REP, R_PITCH, R_K, R_LOOK, R_DONE} rd_t;
    rd_t        rs;
    logic [2:0] bitn;                       // next bit of the FIFO's first byte
    logic [5:0] val;
    logic [2:0] need;
    logic [3:0] kn;
    logic       pop, ran_dry, stop_now;
    logic [3:0] n_en;
    logic       rep, zpar;                  // K5-K10 cleared for an unvoiced frame
    logic [5:0] n_p;
    logic [7:0] te, tp, ce_v, cp_v;         // target and current energy, pitch
    logic signed [9:0] tk [0:9], ck [0:9];
    logic       old_e0, old_p0, inhibit;    // the frame that ends now was silent / unvoiced
    logic       start_frame;
    wire        cur_bit = fifo[head][bitn];
    logic [7:0] ka;
    logic signed [9:0] kq;
    logic [7:0] pq;
    always_ff @(posedge clk) begin kq <= k_t(ka);  pq <= pitch_t(val); end
    function automatic logic [2:0] kbits(input logic [3:0] i);
        return (i < 4'd2) ? 3'd5 : (i < 4'd7) ? 3'd4 : 3'd3;
    endfunction

    //---------------------------------------------------------------- interpolation and lattice
    typedef enum logic [2:0] {L_IDLE, L_INT, L_U, L_X, L_END} lat_t;
    lat_t       ls;
    logic [3:0] li;
    logic [1:0] lp;
    logic signed [14:0] u [0:10], x [0:9];
    logic signed [9:0]  ma;
    logic signed [14:0] mb;
    logic signed [24:0] mp;
    always_ff @(posedge clk) mp <= ma * mb;
    wire signed [14:0]  mr = 15'(mp >>> 9);
    logic [12:0] rng;
    logic [7:0]  pc;                        // pitch counter
    logic [7:0]  chq;
    always_ff @(posedge clk) chq <= chirp_t((pc > 8'd51) ? 6'd51 : pc[5:0]);
    logic signed [7:0]  exc;
    logic [7:0]  e_prev;
    logic [1:0]  sh;
    always_comb
        case (ip)
            3'd0, 3'd1, 3'd2: sh = 2'd3;
            3'd3, 3'd4:       sh = 2'd2;
            3'd5, 3'd6:       sh = 2'd1;
            default:          sh = 2'd0;
        endcase
    wire hold = inhibit & (ip != 3'd7);
    function automatic logic [7:0] step8(input logic [7:0] c, input logic [7:0] t, input logic [1:0] s);
        logic signed [8:0] d;
        d = $signed({1'b0, t}) - $signed({1'b0, c});
        d = d >>> s;
        return c + d[7:0];
    endfunction
    function automatic logic signed [9:0] step10(input logic signed [9:0] c, input logic signed [9:0] t, input logic [1:0] s);
        logic signed [10:0] d;
        d = 11'(t) - 11'(c);
        d = d >>> s;
        return c + d[9:0];
    endfunction
    wire unvoiced = old_p0;

    integer i;
    always_ff @(posedge clk) begin
        pop <= 1'b0;  start_frame <= 1'b0;  stop_now <= 1'b0;
        if (reset) begin
            head <= 0; tail <= 0; cnt <= 0; ws_q <= 1; rs_q <= 1; busy <= 0; io_wait <= 0; io_t <= 0; is_wr <= 0; q <= 8'h60;
            ddis <= 0; spen <= 0; talkd <= 0; talkst <= 0; int_f <= 0; ts_q <= 0; bl_q <= 1; be_q <= 1;
            t80 <= 0; s25 <= 0; ip <= 0; rs <= R_IDLE; bitn <= 0; te <= 0; tp <= 0; ce_v <= 0; cp_v <= 0; old_e0 <= 1; old_p0 <= 1; inhibit <= 1;
            ls <= L_IDLE; rng <= 13'h1FFF; pc <= 0; snd <= 0; e_prev <= 0; zpar <= 0; rep <= 0; exc <= 0;
            for (i = 0; i < 10; i = i + 1) begin tk[i] <= 0; ck[i] <= 0; x[i] <= 0; end
        end else begin
            //---- host: a strobe's falling edge starts a transfer of 16 clocks; a full FIFO keeps the CPU waiting
            ws_q <= ws_n;  rs_q <= rs_n;
            if (~busy & ws_q & ~ws_n) begin busy <= 1;  is_wr <= 1;  io_t <= 5'd16;  wlat <= din; end
            else if (~busy & rs_q & ~rs_n) begin busy <= 1;  is_wr <= 0;  io_t <= 5'd16;  q <= {ts, bl, be, 5'd0};  int_f <= 0; end
            else if (busy & ce) begin
                if (io_t != 0) io_t <= io_t - 5'd1;
                else if (~is_wr) busy <= 0;
                else if (ddis) begin
                    if (cnt < 5'd16 & ~pop) begin
                        fifo[tail] <= wlat;  tail <= tail + 4'd1;  busy <= 0;
                        cnt <= cnt + 5'd1;
                        if (cnt == 5'd8 & ~spen) begin      // more than half full: speech starts
                            spen <= 1;  old_e0 <= 1;  old_p0 <= 1;  te <= 0;  tp <= 0;
                        end
                    end
                end else begin
                    busy <= 0;
                    case (wlat[6:4])
                        3'b110: begin ddis <= 1;  head <= 0;  tail <= 0;  cnt <= 0;  bitn <= 0; end     // speak external
                        3'b111: begin ddis <= 0;  spen <= 0;  talkd <= 0;  talkst <= 0;  head <= 0;  tail <= 0;  cnt <= 0;  bitn <= 0;  int_f <= 0;
                                      te <= 0;  tp <= 0;  ce_v <= 0;  cp_v <= 0; end                      // reset
                        default: ;                                                                       // the speech ROM's commands: no ROM
                    endcase
                end
            end
            if (pop) begin head <= head + 4'd1;  cnt <= cnt - 5'd1; end

            // interrupt: end of speech, FIFO half empty or empty while speaking
            ts_q <= ts;  bl_q <= bl;  be_q <= be;
            if ((ts_q & ~ts) | (ddis & ts & ((bl & ~bl_q) | (be & ~be_q)))) int_f <= 1;

            //---- frame bits
            if (ran_dry | stop_now) begin spen <= 0;  ddis <= 0;  talkd <= 0; end
            if (rs == R_LOOK) begin                             // one clk after kq and pq settled
                rs <= (kn == 4'd15) ? R_PITCH : R_K;
            end
            if (ce & (rs == R_ENERGY | rs == R_REP | rs == R_PITCH | rs == R_K) & need != 0 & ~pop) begin
                if (cnt == 0) begin                             // ran dry
                    rs <= R_IDLE;  spen <= 0;  ddis <= 0;  talkd <= 0;  te <= 0;
                end else begin
                    val  <= {val[4:0], cur_bit};
                    need <= need - 3'd1;
                    bitn <= bitn + 3'd1;
                    if (bitn == 3'd7) pop <= 1;
                end
            end else if (ce & need == 0)
                case (rs)
                    R_ENERGY: begin
                        n_en <= val[3:0];
                        if (val[3:0] == 4'd15) begin stop_now <= 1;  te <= 0;  rs <= R_IDLE; end
                        else if (val[3:0] == 4'd0) begin te <= 0;  inhibit <= 0;  rs <= R_IDLE; end
                        else begin
                            te <= energy(val[3:0]);  need <= 3'd1;  val <= 0;  rs <= R_REP;
                        end
                    end
                    R_REP: begin rep <= val[0];  need <= 3'd6;  val <= 0;  rs <= R_PITCH; end
                    R_PITCH: begin
                        tp      <= pq;
                        inhibit <= old_e0 | (old_p0 != (val == 0));
                        zpar    <= (val == 0);
                        val     <= 0;  kn <= 0;  need <= 3'd5;
                        rs      <= rep ? R_IDLE : R_K;
                        if (val == 0) for (i = 4; i < 10; i = i + 1) tk[i] <= 0;
                    end
                    R_K: begin
                        tk[kn] <= kq;  val <= 0;
                        if (kn == (zpar ? 4'd3 : 4'd9)) rs <= R_IDLE;
                        else begin kn <= kn + 4'd1;  need <= kbits(kn + 4'd1); end
                    end
                    default: ;
                endcase

            //---- samples
            if (ce) t80 <= (t80 == 7'd79) ? 7'd0 : t80 + 7'd1;
            if (ce & t80[1:0] == 2'd0) rng <= {rng[11:0], rng[12] ^ rng[3] ^ rng[2] ^ rng[0]};     // 20 steps a sample on the chip
            case (ls)
                L_IDLE: if (samp) begin
                    li <= 0;
                    if (s25 == 5'd0) ls <= L_INT; else begin ls <= L_U;  li <= 4'd10;  lp <= 0; end
                end
                L_INT: begin                                    // parameters move at the start of each period
                    if (~hold) begin
                        ck[li] <= step10(ck[li], tk[li], sh);
                        if (li == 0) begin ce_v <= step8(ce_v, te, sh);  cp_v <= step8(cp_v, tp, sh); end
                    end
                    li <= li + 4'd1;
                    if (li == 4'd9) begin ls <= L_U;  li <= 4'd10;  lp <= 0; end
                end
                L_U: begin                                      // u10 = energy * excitation, then u9..u0
                    lp <= lp + 2'd1;
                    if (lp == 0) begin
                        if (li == 4'd10) begin ma <= {2'b00, ce_v};  mb <= {exc[7], exc, 6'd0}; end
                        else begin ma <= ck[li];  mb <= x[li]; end
                    end
                    if (lp == 2'd3) begin
                        u[li] <= (li == 4'd10) ? mr : u[li + 1] - mr;
                        if (li == 0) begin ls <= L_X;  li <= 4'd9; end
                        else li <= li - 4'd1;
                    end
                end
                L_X: begin                                      // x9..x1, then x0 = u0
                    lp <= lp + 2'd1;
                    if (lp == 0 & li != 0) begin ma <= ck[li - 1];  mb <= u[li - 1]; end
                    if (lp == 2'd3) begin
                        if (li == 0) begin x[0] <= u[0];  ls <= L_END; end
                        else begin x[li] <= x[li - 1] + mr;  li <= li - 4'd1; end
                    end
                end
                L_END: begin
                    ls  <= L_IDLE;
                    snd <= ~talkst ? 14'sd0 : (u[0] > 15'sd2047) ? 14'sd2047 : (u[0] < -15'sd2048) ? -14'sd2048 : u[0][13:0];
                    exc <= unvoiced ? (rng[0] ? -8'sd64 : 8'sd64) : $signed(chq);
                    if (pc >= cp_v | unvoiced) pc <= 0; else pc <= pc + 8'd1;
                    s25 <= (s25 == 5'd24) ? 5'd0 : s25 + 5'd1;
                    if (s25 == 5'd24) begin
                        ip <= ip + 3'd1;
                        if (ip == 3'd7) start_frame <= 1;
                    end
                end
                default: ls <= L_IDLE;
            endcase

            //---- a new frame begins: what was the target is now the starting point
            if (start_frame) begin
                old_e0 <= (te == 0);  old_p0 <= (tp == 0);
                talkst <= talkd;
                talkd  <= spen;
                if (spen) begin rs <= R_ENERGY;  need <= 3'd4;  val <= 0; end
                else begin te <= 0;  inhibit <= 0; end
            end
        end
    end
    // K1 is 32 entries, K2 32, the others 16 each
    always_comb
        case (kn)
            4'd0:    ka = {3'b000, val[4:0]};
            4'd1:    ka = {3'b001, val[4:0]};
            default: ka = {4'd2 + kn, val[3:0]};
        endcase
    assign ran_dry = 1'b0;
endmodule

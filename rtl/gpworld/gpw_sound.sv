//============================================================================
// gpw_sound.sv — GP World race sound effects from samples, after Hypseus.
//
// The cabinet's sound board is discrete analog and undocumented; no recording or
// schematic is known. Hypseus (2.11.1+, src/game/gpworld.cpp) plays its own
// "non authentic" samples on the values the Z80 writes to the 8255 port B
// (0xDA01) and to 0xDAC0/0xDAE0. This module copies those trigger rules:
//
//   0xDA01 value V != FF: per-value count; on its 7th write since the last fire:
//     DC/DE tires   EC/EE signal (stop all first)   F4 count (stop all first)
//     F5 roar       F9/FB coin
//     FE engine: ign counter, silent for the first 10 fires, then every fire,
//        engine 2 in LOW gear, engine 1 in HIGH (Hypseus banks[2]).
//   0xDAC0/0xDAE0 write: 90 = crash (stop all first, ign = 0); else dink.
//   OUT 01 = 00 clears ign.  The gear lever plays the gear sample.
//
// Samples (laserdisc_setup.sh builds gpwsound.bin from the user's Hypseus sound
// folder; the firmware copies it from the .tar into DDR):
//   bytes 0-3  "GPWS"
//   4 + 4*k    entry k = {u16 off4 (byte offset / 4), u16 length in samples} LE
//   data       8-bit signed mono, 22050 Hz
//   k: 0 eng1 1 eng2 2 crash 3 count 4 signal 5 coin 6 dink 7 tires 8 gear 9 roar
// No "GPWS" (file absent) = silence.
//
// Hypseus starts a new voice on every trigger and never loops. Six voices here;
// a trigger with none free takes the oldest.
//
// Output: AY-board convention of the top-level mixer (silence = -12288, swing
// around it), so the Beep Volume / Beep Speaker options apply.
//============================================================================
module gpw_sound
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000
)
(
    input             clk,
    input             reset_n,

    input             da01_wr,          // 1-clock pulse per CPU write
    input             dac_wr,           // write to 0xDAC0 / 0xDAE0
    input             ign_clr,          // OUT 01 = 00
    input             gear_evt,         // gear lever moved
    input       [7:0] wr_data,
    input             gear_low,

    // ---- sample memory (gpw_spr_mem second reader) ----
    output reg        rd_req,           // 1-cycle
    output reg [17:1] rd_addr,          // byte offset in gpwsound.bin, word aligned
    input             rd_valid,
    input      [15:0] rd_data,

    output reg signed [15:0] sound
);
    localparam NV = 6;

    //------------------------------------------------------------ triggers ----
    // Per-value counters of the values Hypseus reacts to.
    reg [2:0] cnt [0:8];
    reg [7:0] ign;
    reg [9:0] trig_pend;
    reg       flush_pend;
    reg       flush_ack, trig_take;
    reg [3:0] trig_k;

    function [3:0] vslot(input [7:0] v);
        case (v)
            8'hDC, 8'hDE: vslot = 4'd0;
            8'hEC, 8'hEE: vslot = 4'd1;
            8'hF4:        vslot = 4'd2;
            8'hF5:        vslot = 4'd3;
            8'hF9, 8'hFB: vslot = 4'd4;
            8'hFE:        vslot = 4'd5;
            default:      vslot = 4'd15;
        endcase
    endfunction
    // Hypseus counts each byte value separately (DC and DE apart).
    function [3:0] vcnt(input [7:0] v);
        case (v)
            8'hDC: vcnt = 4'd0;  8'hDE: vcnt = 4'd1;
            8'hEC: vcnt = 4'd2;  8'hEE: vcnt = 4'd3;
            8'hF4: vcnt = 4'd4;  8'hF5: vcnt = 4'd5;
            8'hF9: vcnt = 4'd6;  8'hFB: vcnt = 4'd7;
            8'hFE: vcnt = 4'd8;
            default: vcnt = 4'd15;
        endcase
    endfunction

    wire [3:0] ci   = vcnt(wr_data);
    wire [3:0] si   = vslot(wr_data);
    wire       fire = da01_wr && (ci != 4'd15) && (cnt[ci] == 3'd6);

    integer c;
    always @(posedge clk) begin
        if (!reset_n) begin
            for (c = 0; c < 9; c = c + 1) cnt[c] <= 3'd0;
            ign <= 8'd0; trig_pend <= 10'd0; flush_pend <= 1'b0;
        end else begin
            if (flush_ack) flush_pend <= 1'b0;
            if (trig_take) trig_pend[trig_k] <= 1'b0;

            if (da01_wr && ci != 4'd15) begin
                cnt[ci] <= fire ? 3'd0 : cnt[ci] + 3'd1;
                if (fire) case (si)
                    4'd0: trig_pend[7] <= 1'b1;                                  // tires
                    4'd1: begin flush_pend <= 1'b1; trig_pend <= 10'b00000_10000; end // signal
                    4'd2: begin flush_pend <= 1'b1; trig_pend <= 10'b00000_01000; end // count
                    4'd3: trig_pend[9] <= 1'b1;                                  // roar
                    4'd4: trig_pend[5] <= 1'b1;                                  // coin
                    4'd5: if (ign >= 8'd10) trig_pend[gear_low ? 1 : 0] <= 1'b1; // engine
                          else ign <= ign + 8'd1;
                    default: ;
                endcase
            end
            if (dac_wr) begin
                if (wr_data == 8'h90) begin
                    ign <= 8'd0; flush_pend <= 1'b1; trig_pend <= 10'b00000_00100;    // crash
                end else
                    trig_pend[6] <= 1'b1;                                         // dink
            end
            if (ign_clr) ign <= 8'd0;
            if (gear_evt) trig_pend[8] <= 1'b1;
        end
    end

    //------------------------------------------------------------ 22050 Hz ----
    reg [31:0] tacc;
    reg        tick_pend, tick_take;
    wire [32:0] tnext = {1'b0, tacc} + 33'd22050;
    always @(posedge clk) begin
        if (!reset_n) begin tacc <= 32'd0; tick_pend <= 1'b0; end
        else begin
            if (tick_take) tick_pend <= 1'b0;
            if (tnext >= {1'b0, CLK_HZ}) begin tacc <= tnext[31:0] - CLK_HZ; tick_pend <= 1'b1; end
            else tacc <= tnext[31:0];
        end
    end

    //------------------------------------------------------------ voices ------
    reg        v_on   [0:NV-1];
    reg [15:0] v_rem  [0:NV-1];     // samples still to play
    reg [17:1] v_fa   [0:NV-1];     // next word to fetch
    reg [16:0] v_fw   [0:NV-1];     // words still to fetch
    reg [31:0] v_buf  [0:NV-1];     // fetched bytes, oldest in [7:0]
    reg  [2:0] v_cnt  [0:NV-1];     // bytes in v_buf (0..4)
    reg  [2:0] v_age  [0:NV-1];     // 0 = newest

    localparam S_IDLE = 3'd0, S_MIX = 3'd1, S_HDR = 3'd2, S_HWAIT = 3'd3, S_FWAIT = 3'd4, S_START = 3'd5;
    reg  [2:0] st;
    reg  [2:0] vi;                  // voice loop index
    reg  [2:0] fv;                  // fetch scan index
    reg  [1:0] hw;                  // header word index
    reg [15:0] h_magic0;
    reg [15:0] h_off4, h_len;
    reg [3:0]  cur_k;
    reg signed [19:0] acc;

    // lowest pending trigger
    reg [3:0] pk;
    integer p;
    always @(*) begin
        pk = 4'd0;
        for (p = 9; p >= 0; p = p - 1) if (trig_pend[p]) pk = p[3:0];
    end

    // voice to (re)use: a free one, else the oldest
    reg [2:0] nv_free, nv_old;
    reg       any_free;
    integer a;
    always @(*) begin
        any_free = 1'b0; nv_free = 3'd0; nv_old = 3'd0;
        for (a = NV-1; a >= 0; a = a - 1) begin
            if (!v_on[a]) begin any_free = 1'b1; nv_free = a[2:0]; end
            if (v_age[a] == NV-1) nv_old = a[2:0];
        end
    end
    integer i;
    wire [2:0] nv = any_free ? nv_free : nv_old;

    // next byte of voice vi, x64 (one voice = +/-8192)
    wire signed [19:0] smp = $signed({{6{v_buf[vi][7]}}, v_buf[vi][7:0], 6'd0});

    wire fetch_need = v_on[fv] && (v_cnt[fv] <= 3'd2) && (v_fw[fv] != 17'd0);

    always @(posedge clk) begin
        rd_req <= 1'b0; flush_ack <= 1'b0; trig_take <= 1'b0; tick_take <= 1'b0;
        if (!reset_n) begin
            st <= S_IDLE; vi <= 3'd0; fv <= 3'd0; sound <= -16'sd12288;
            for (i = 0; i < NV; i = i + 1) begin
                v_on[i] <= 1'b0; v_cnt[i] <= 3'd0; v_age[i] <= i[2:0]; v_rem[i] <= 16'd0;
                v_fw[i] <= 17'd0; v_fa[i] <= 17'd0; v_buf[i] <= 32'd0;
            end
        end else case (st)
            S_IDLE: begin
                if (tick_pend && !tick_take) begin
                    tick_take <= 1'b1; vi <= 3'd0; acc <= 20'sd0; st <= S_MIX;
                end else if (flush_pend && !flush_ack) begin
                    flush_ack <= 1'b1;
                    for (i = 0; i < NV; i = i + 1) v_on[i] <= 1'b0;
                end else if (trig_pend != 10'd0 && !trig_take) begin
                    trig_take <= 1'b1; trig_k <= pk; cur_k <= pk; hw <= 2'd0; st <= S_HDR;
                end else if (fetch_need) begin
                    rd_addr <= v_fa[fv]; rd_req <= 1'b1; st <= S_FWAIT;
                end else
                    fv <= (fv == NV-1) ? 3'd0 : fv + 3'd1;
            end

            // One voice per clock: take its next byte.
            S_MIX: begin
                if (v_on[vi]) begin
                    if (v_cnt[vi] != 3'd0) begin
                        acc       <= acc + smp;
                        v_buf[vi] <= v_buf[vi] >> 8;
                        v_cnt[vi] <= v_cnt[vi] - 3'd1;
                    end
                    v_rem[vi] <= v_rem[vi] - 16'd1;
                    if (v_rem[vi] == 16'd1) v_on[vi] <= 1'b0;
                end
                if (vi == NV-1) begin
                    st <= S_START;      // reuse as "output" step
                end
                vi <= vi + 3'd1;
            end

            // Header: words 0,1 = "GPWS", then entry k (off4, len).
            S_HDR: begin
                rd_addr <= (hw == 2'd0) ? 17'd0 : (hw == 2'd1) ? 17'd1 :
                           {12'd0, cur_k, 1'b0} + 17'd2 + {16'd0, hw[0]};
                rd_req  <= 1'b1;
                st      <= S_HWAIT;
            end
            S_HWAIT: if (rd_valid) begin
                case (hw)
                    2'd0: h_magic0 <= rd_data;
                    2'd1: ;
                    2'd2: h_off4 <= rd_data;
                    2'd3: h_len  <= rd_data;
                endcase
                if (hw == 2'd1 && !(h_magic0 == 16'h5047 && rd_data == 16'h5357))
                    st <= S_IDLE;                           // no sample file
                else if (hw == 2'd3) begin
                    if (rd_data != 16'd0) begin
                        v_on[nv]  <= 1'b1;
                        v_rem[nv] <= rd_data;
                        v_fa[nv]  <= {h_off4[15:0], 1'b0};
                        v_fw[nv]  <= ({1'b0, rd_data} + 17'd1) >> 1;
                        v_cnt[nv] <= 3'd0;
                        v_buf[nv] <= 32'd0;
                        for (i = 0; i < NV; i = i + 1)
                            if (i[2:0] == nv) v_age[i] <= 3'd0;
                            else if (v_age[i] < v_age[nv]) v_age[i] <= v_age[i] + 3'd1;
                    end
                    st <= S_IDLE;
                end else begin
                    hw <= hw + 2'd1; st <= S_HDR;
                end
            end

            S_FWAIT: if (rd_valid) begin
                v_buf[fv] <= v_buf[fv] | ({16'd0, rd_data} << {v_cnt[fv], 3'b000});
                v_cnt[fv] <= v_cnt[fv] + 3'd2;
                v_fa[fv]  <= v_fa[fv] + 17'd1;
                v_fw[fv]  <= v_fw[fv] - 17'd1;
                fv <= (fv == NV-1) ? 3'd0 : fv + 3'd1;
                st <= S_IDLE;
            end

            // End of a mix pass: saturate around the AY bias.
            S_START: begin
                if (acc > 20'sd12287)       sound <= -16'sd1;
                else if (acc < -20'sd12288) sound <= -16'sd24576;
                else                        sound <= acc[15:0] - 16'sd12288;
                st <= S_IDLE;
            end
            default: st <= S_IDLE;
        endcase
    end
endmodule

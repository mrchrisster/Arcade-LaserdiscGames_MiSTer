//============================================================================
// ff_disc_stream.sv - the laserdisc's pictures and sound from a file on the card.
//
// The file (tools/ff/make_disc.py) has one 48 KB slot per disc frame. Slots are
// kept in 256 MB of DDR3: frame D always goes to place D mod 4096. The loader
// starts at the frame the PIF will show next and follows the "usual next frame"
// numbers in the slots, so it reads ahead across the game's jumps.
//
// At the end of every field the next one is started from that forecast. Line 14,
// when the player has settled, corrects it if the forecast was wrong.
//============================================================================
module ff_disc_stream
#(
    parameter int CLK_HZ = 80_000_000
)
(
    input  logic        clk,
    input  logic        reset,

    // card, through hps_io with 16-bit data and 512-byte blocks
    input  logic        img_mounted,
    input  logic [63:0] img_size,
    output logic [31:0] sd_lba,
    output logic        sd_rd,
    input  logic        sd_ack,
    input  logic [12:0] sd_buff_addr,
    input  logic [15:0] sd_buff_dout,
    input  logic        sd_buff_wr,

    // DDR3
    input  logic        ddr_busy,
    output logic  [7:0] ddr_burst,
    output logic [28:0] ddr_addr,
    input  logic [63:0] ddr_dout,
    input  logic        ddr_ready,
    output logic        ddr_rd,
    output logic [63:0] ddr_din,
    output logic        ddr_we,

    // player and disc timing
    input  logic [15:0] forecast,           // the PIF's next frame
    input  logic [16:0] frame,
    input  logic        field,              // 1 = first field of a frame
    input  logic        line_start,
    input  logic  [8:0] line,
    input  logic        active,
    input  logic  [9:0] px,
    input  logic  [7:0] py,

    output logic [23:0] rgb,
    output logic signed [15:0] snd_l, snd_r,
    output logic        mounted,
    output logic  [5:0] ahead,              // frames in memory after the one shown
    output logic        miss,               // one clk: a field was not there in time
    output logic        late                // one clk: the decoder was behind the picture
);
    localparam logic [3:0]  BASE = 4'h3;    // 30000000-3FFFFFFF
    localparam logic [31:0] MAGIC = 32'h56444646;

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = &{1'b0, img_size[63:41], img_size[13:0], frame[16]};
    /* verilator lint_on UNUSEDSIGNAL */
    logic [15:0] frames;                    // in the file
    always_ff @(posedge clk)
        if (img_mounted) begin
            // slots = size / 49152; one is the header
            mounted <= (img_size[40:14] >= 27'd6);
            frames  <= third(img_size[31:14]);
        end
    function automatic logic [15:0] third(input logic [17:0] n);        // n / 3 - 1
        logic [35:0] p;
        p = n * 18'd87382;
        return p[33:18] - 16'd1;
    endfunction

    //---------------------------------------------------------------- which frames are in memory
    // {valid, frame bits 15:12, following frame}
    logic [11:0] ta, tb;
    logic        twe;
    logic [20:0] tdin, tqa, tqb;
    ff_ram #(.AW(12), .DW(21)) tags
    (
        .clk, .a_addr(ta), .a_we(twe), .a_din(tdin), .a_q(tqa), .b_addr(tb), .b_we(1'b0), .b_din(21'd0), .b_q(tqb)
    );

    //---------------------------------------------------------------- loader
    typedef enum logic [3:0] {CLEAR, IDLE, LOOK, WAIT, CHECK, ASK, DATA, FLUSH, NEXT, PEEK, PEEK1, PEEK2, STORE} load_t;
    load_t       ls;
    logic [15:0] fc, fc_seen, p, follow, tried;
    logic [12:0] settle, endw;
    logic  [5:0] depth;
    logic  [1:0] chunk, last;
    logic  [3:0] drain;
    logic        good, single, steady;
    logic [11:0] clr_a;
    logic [15:0] fc_q;
    logic        w_empty;
    wire         in_file = mounted && (p < frames) && (p != 16'd0);
    wire         a_hit   = tqa[20] && (tqa[19:16] == p[15:12]);
    wire         fc_hit  = tqa[20] && (tqa[19:16] == fc[15:12]);
    wire         more    = (depth < 6'd62) && !single;

    // the PIF writes the forecast as two bytes: take it when it has been quiet for 100 us
    always_ff @(posedge clk) begin
        fc_q <= forecast;
        if (reset) begin
            settle <= 13'd0;  fc <= 16'd0;
        end else if (fc_q != forecast) settle <= 13'h1FFF;
        else if (settle != 13'd0)      settle <= settle - 13'd1;
        else                           fc <= fc_q;
    end

    always_ff @(posedge clk) begin
        twe <= 1'b0;
        if (reset | img_mounted) begin
            ls <= CLEAR;  clr_a <= 12'd0;  sd_rd <= 1'b0;  sd_lba <= 32'd0;  ta <= 12'd0;  tdin <= 21'd0;
            fc_seen <= 16'd0;  p <= 16'd0;  depth <= 6'd0;  ahead <= 6'd0;  single <= 1'b0;  tried <= 16'd0;
            chunk <= 2'd0;  last <= 2'd0;  good <= 1'b0;  follow <= 16'd0;  drain <= 4'd0;  endw <= 13'd0;
        end else case (ls)
            CLEAR: begin
                ta <= clr_a;  tdin <= 21'd0;  twe <= 1'b1;
                clr_a <= clr_a + 12'd1;
                if (&clr_a) ls <= IDLE;
            end
            IDLE:                           // everything ahead is loaded
                if (fc != fc_seen) begin
                    fc_seen <= fc;  p <= fc;  depth <= 6'd0;  single <= 1'b0;  ls <= LOOK;
                end else if (steady && frame[15:0] != tried) begin      // where a search or a still has ended
                    tried <= frame[15:0];  p <= frame[15:0];  single <= 1'b1;  ls <= LOOK;
                end
            LOOK:
                if (fc != fc_seen) begin
                    fc_seen <= fc;  p <= fc;  depth <= 6'd0;  single <= 1'b0;
                end else begin
                    ta <= p[11:0];  ls <= WAIT;
                end
            WAIT: ls <= CHECK;
            CHECK:
                if (!in_file) begin
                    ls <= IDLE;
                    if (!single) ahead <= depth;
                end
                else if (a_hit) begin
                    p     <= tqa[15:0];
                    depth <= depth + 6'd1;
                    ls    <= more ? LOOK : IDLE;
                    if (!more && !single) ahead <= 6'd63;
                end else begin              // remove the old frame before its place is overwritten
                    if (!single) ahead <= depth;
                    tdin  <= 21'd0;  twe <= 1'b1;
                    chunk <= 2'd0;  last <= 2'd0;  good <= 1'b0;  follow <= p + 16'd1;
                    ls    <= ASK;
                end
            ASK: begin
                sd_lba <= (32'(p) + 32'd1) * 32'd96 + {25'd0, chunk, 5'd0};
                sd_rd  <= 1'b1;
                if (sd_rd & sd_ack) begin
                    sd_rd <= 1'b0;  ls <= DATA;
                end
            end
            DATA: begin
                drain <= 4'd15;
                if (sd_buff_wr && chunk == 2'd0)
                    case (sd_buff_addr)
                        13'd0: good <= (sd_buff_dout == MAGIC[15:0]);
                        13'd1: if (sd_buff_dout != MAGIC[31:16]) good <= 1'b0;
                        13'd2: if (sd_buff_dout != p) good <= 1'b0;
                        13'd3: if (good) follow <= sd_buff_dout;
                        13'd6: endw <= sd_buff_dout[12:0];
                        13'd7: endw <= endw + sd_buff_dout[12:0] + 13'd2047;
                        13'd8: last <= (endw[12:11] == 2'd0) ? 2'd0 : endw[12:11] - 2'd1;
                        default: ;
                    endcase
                if (!sd_ack) ls <= FLUSH;
            end
            FLUSH:
                if (drain != 4'd0) drain <= drain - 4'd1;
                else if (w_empty) ls <= NEXT;
            NEXT:
                if (chunk == last || !good) ls <= STORE;
                else begin
                    chunk <= chunk + 2'd1;
                    ls    <= (fc != fc_seen && fc != p) ? PEEK : ASK;
                end
            // The game has moved on. If its next frame is not here, go for that first.
            PEEK:  begin ta <= fc[11:0];  ls <= PEEK1; end
            PEEK1: ls <= PEEK2;
            PEEK2: ls <= fc_hit ? ASK : LOOK;
            STORE: begin
                ta    <= p[11:0];  tdin <= {good, p[15:12], follow};  twe <= 1'b1;
                p     <= follow;
                depth <= depth + 6'd1;
                ls    <= more ? LOOK : IDLE;
            end
            default: ls <= IDLE;
        endcase
    end

    //---------------------------------------------------------------- card data to DDR3
    logic [47:0] part;
    logic [76:0] wf [0:63];                 // {word in the slot, data}
    logic  [6:0] wwp, wrp;
    logic [76:0] wq;
    wire         w_take;
    assign w_empty = (wwp == wrp);
    always_ff @(posedge clk) begin
        if (reset) wwp <= 7'd0;
        else if (sd_buff_wr && sd_ack) begin
            case (sd_buff_addr[1:0])
                2'd0: part[15:0]  <= sd_buff_dout;
                2'd1: part[31:16] <= sd_buff_dout;
                2'd2: part[47:32] <= sd_buff_dout;
                2'd3: begin
                    wf[wwp[5:0]] <= {chunk, sd_buff_addr[12:2], sd_buff_dout, part};
                    wwp <= wwp + 7'd1;
                end
            endcase
        end
        wq <= wf[wrp[5:0]];
        if (reset) wrp <= 7'd0;
        else if (w_take) wrp <= wrp + 7'd1;
    end

    //---------------------------------------------------------------- which field to decode
    typedef enum logic [2:0] {D_IDLE, D_T1, D_T2, D_T3, D_HOLD} disp_t;
    disp_t       ds;
    logic [15:0] tgt, held, seen14;
    logic        tf, started, sure, hold, have, nf;
    logic        clr;                       // decoder in reset, tables loading
    logic  [6:0] clr_cnt;
    logic        hdr_req, hdr_got;
    logic  [5:0] hdr_n;
    logic [11:0] vslot;
    logic [12:0] vword, vleft;
    logic        a_start, a_stop, showing;
    wire         b_hit = tqb[20] && (tqb[19:16] == tgt[15:12]);

    always_ff @(posedge clk) begin
        a_start <= 1'b0;  a_stop <= 1'b0;  miss <= 1'b0;
        if (reset | img_mounted) begin
            ds <= D_IDLE;  started <= 1'b0;  sure <= 1'b0;  hold <= 1'b0;  have <= 1'b0;  nf <= 1'b0;  tf <= 1'b0;
            tgt <= 16'd0;  held <= 16'd0;  seen14 <= 16'd0;  steady <= 1'b0;  tb <= 12'd0;
            clr <= 1'b1;  clr_cnt <= 7'd0;  hdr_req <= 1'b0;  vslot <= 12'd0;  showing <= 1'b0;
        end else begin
            // the decoder stays in reset for at least 80 clks and until its tables are there
            if (clr && have && !(&clr_cnt)) clr_cnt <= clr_cnt + 7'd1;
            if (clr && have && clr_cnt >= 7'd80 && hdr_got) clr <= 1'b0;
            if (hdr_req && hdr_n != 6'd0) hdr_req <= 1'b0;

            if (active && line >= 9'd21 && line < 9'd261) showing <= 1'b1;
            if (line_start && line == 9'd261) showing <= 1'b0;

            case (ds)
                D_IDLE: if (line_start) begin
                    if (line == 9'd14) begin
                        steady <= (seen14 == frame[15:0]);
                        seen14 <= frame[15:0];
                        if (started && tgt == frame[15:0] && tf == field) begin
                            held <= tgt;
                            a_start <= field;
                        end else begin
                            tgt <= frame[15:0];  tf <= field;  sure <= 1'b1;  ds <= D_T1;
                        end
                    end else if (line >= 9'd261 || line < 9'd14) begin
                        if (line == 9'd261 || !started) begin
                            // the second field belongs to the same frame, a first field to the next one
                            tgt     <= ((line == 9'd261) ? ~field : nf) ? fc : frame[15:0];
                            tf      <= (line == 9'd261) ? ~field : nf;
                            if (line == 9'd261) nf <= ~field;
                            started <= 1'b0;  sure <= 1'b0;  ds <= D_T1;
                        end
                    end
                end
                D_T1: begin tb <= tgt[11:0];  ds <= D_T2; end
                D_T2: ds <= D_T3;
                D_T3: begin
                    ds <= D_IDLE;
                    if (b_hit) begin
                        started <= 1'b1;  have <= 1'b1;  hold <= 1'b0;
                        clr     <= 1'b1;  clr_cnt <= 7'd0;  hdr_req <= 1'b1;  vslot <= tgt[11:0];
                        if (sure && !hold) begin
                            held <= tgt;  a_start <= tf;
                        end
                    end else if (sure && !hold) begin
                        // not loaded: show the last good frame again
                        miss <= mounted;  a_stop <= 1'b1;
                        if (have) begin
                            hold <= 1'b1;  tgt <= held;  ds <= D_T1;
                        end
                    end else
                        hold <= 1'b0;
                end
                default: ds <= D_IDLE;
            endcase
        end
    end

    //---------------------------------------------------------------- DDR3: one transfer at a time
    typedef enum logic [2:0] {M_IDLE, M_WGET, M_WRITE, M_ASK, M_DATA} mem_t;
    typedef enum logic [1:0] {HEAD, VIDEO, SOUND} owner_t;
    mem_t        ms;
    owner_t      own;
    logic  [5:0] beats;
    logic        vf_room, a_want, a_drop, w_ok;
    logic        h_old;                     // the header being read belongs to a field given up meanwhile
    logic [11:0] aslot;
    logic [12:0] a_addr;
    wire   [5:0] vburst = (vleft >= 13'd32) ? 6'd32 : vleft[5:0];
    wire         got    = (ms == M_DATA) & ddr_ready;
    wire         h_got  = got & (own == HEAD) & ~h_old & (ds != D_T3);
    assign w_take = (ms == M_WRITE) & ddr_we & ~ddr_busy;
    always_ff @(posedge clk) begin
        if (reset) begin
            ms <= M_IDLE;  own <= HEAD;  beats <= 6'd0;  ddr_rd <= 1'b0;  ddr_we <= 1'b0;  ddr_burst <= 8'd1;  ddr_addr <= 29'd0;  ddr_din <= 64'd0;
            hdr_n <= 6'd0;  hdr_got <= 1'b0;  vword <= 13'd0;  vleft <= 13'd0;  h_old <= 1'b0;
        end else begin
            if (ds == D_T3) begin
                hdr_got <= 1'b0;  hdr_n <= 6'd0;
                if (own == HEAD && (ms == M_ASK || ms == M_DATA)) h_old <= 1'b1;
            end
            if (got && beats == 6'd1) h_old <= 1'b0;
            case (ms)
                M_IDLE:
                    if (a_want) begin
                        own <= SOUND;  ddr_addr <= {BASE, aslot, a_addr};  ddr_burst <= 8'd1;  beats <= 6'd1;  ddr_rd <= 1'b1;  ms <= M_ASK;
                    end else if (!w_empty) ms <= M_WGET;
                    else if (hdr_req && hdr_n == 6'd0 && ds != D_T3) begin
                        own <= HEAD;  ddr_addr <= {BASE, vslot, 13'd0};  ddr_burst <= 8'd24;  beats <= 6'd24;  ddr_rd <= 1'b1;  ms <= M_ASK;
                    end else if (!clr && vleft != 13'd0 && vf_room) begin
                        own <= VIDEO;  ddr_addr <= {BASE, vslot, vword};  ddr_burst <= {2'd0, vburst};  beats <= vburst;  ddr_rd <= 1'b1;  ms <= M_ASK;
                        vword <= vword + 13'(vburst);  vleft <= vleft - 13'(vburst);
                    end
                M_WGET: begin
                    ddr_addr <= {BASE, p[11:0], wq[76:64]};  ddr_din <= wq[63:0];  ddr_burst <= 8'd1;
                    // the entry read last clk is right only if the pointer has been still
                    if (w_ok) begin ddr_we <= 1'b1;  ms <= M_WRITE; end
                end
                M_WRITE: if (!ddr_busy) begin ddr_we <= 1'b0;  ms <= M_IDLE; end
                M_ASK:   if (!ddr_busy) begin ddr_rd <= 1'b0;  ms <= M_DATA; end
                M_DATA:
                    if (ddr_ready) begin
                        beats <= beats - 6'd1;
                        if (beats == 6'd1) ms <= M_IDLE;
                        if (h_got) begin
                            hdr_n <= hdr_n + 6'd1;
                            if (hdr_n == 6'd1) begin
                                vword <= tf ? ddr_dout[12:0]  : ddr_dout[44:32];
                                vleft <= tf ? ddr_dout[28:16] : ddr_dout[60:48];
                            end
                            if (beats == 6'd1) hdr_got <= 1'b1;
                        end
                    end
                default: ms <= M_IDLE;
            endcase
        end
    end
    always_ff @(posedge clk) w_ok <= (ms == M_WGET) & ~w_ok;

    //---------------------------------------------------------------- picture
    logic [63:0] vf [0:63];
    logic  [6:0] vwp, vrp;
    logic        take;
    logic  [3:0] rows_done;
    logic [23:0] pic;
    wire   [6:0] vlevel = vwp - vrp;
    assign vf_room = (vlevel <= 7'd32);
    always_ff @(posedge clk)
        if (clr) begin
            vwp <= 7'd0;  vrp <= 7'd0;
        end else begin
            if (got && own == VIDEO) begin
                vf[vwp[5:0]] <= ddr_dout;  vwp <= vwp + 7'd1;
            end
            if (take) vrp <= vrp + 7'd1;
        end
    // tables: words 8-15 for the first field, 16-23 for the second
    wire qt_we = h_got & (hdr_n[5:3] == (tf ? 3'd1 : 3'd2));
    ff_field_decoder decoder
    (
        .clk, .clr, .qt_we, .qt_addr(hdr_n[2:0]), .qt_data(ddr_dout),
        .in_valid(vlevel != 7'd0), .in_data(vf[vrp[5:0]]), .in_take(take),
        .show_row(showing ? py[7:4] : 4'd0), .rows_done, .px, .py, .rgb(pic)
    );
    assign rgb = have ? pic : 24'd0;
    logic act_q;
    always_ff @(posedge clk) begin
        act_q <= active;
        late  <= active & ~act_q & have & (rows_done <= py[7:4]);
    end

    //---------------------------------------------------------------- sound: 48 kHz, two samples per word
    logic [26:0] s_acc;
    logic        s_tick, a_on, a_have;
    logic [10:0] a_idx;
    logic [31:0] a_hi;
    logic [63:0] a_next;
    localparam logic [10:0] SAMPLES = 11'd1602;
    assign a_addr = 13'd24 + 13'(a_idx[10:1]) + 13'(a_idx[0]);
    always_ff @(posedge clk) begin
        s_tick <= 1'b0;
        if (reset) begin
            s_acc <= 27'd0;  a_on <= 1'b0;  a_have <= 1'b0;  a_want <= 1'b0;  a_idx <= 11'd0;  aslot <= 12'd0;  a_drop <= 1'b0;
            snd_l <= 16'sd0;  snd_r <= 16'sd0;
        end else begin
            if (s_acc >= 27'(CLK_HZ - 48000)) begin s_acc <= s_acc - 27'(CLK_HZ - 48000);  s_tick <= 1'b1; end
            else s_acc <= s_acc + 27'd48000;
            if (ms == M_IDLE && a_want) a_want <= 1'b0;
            if (got && own == SOUND) begin
                if (!a_drop) begin a_next <= ddr_dout;  a_have <= 1'b1; end
                else a_drop <= 1'b0;
                if (a_drop) a_want <= 1'b1;
            end
            if (s_tick) begin
                if (!a_on || a_idx == SAMPLES) begin
                    snd_l <= snd_l - (snd_l >>> 4);  snd_r <= snd_r - (snd_r >>> 4);    // fade out, no click
                end else if (a_idx[0]) begin
                    {snd_r, snd_l} <= a_hi;  a_idx <= a_idx + 11'd1;
                end else if (a_have) begin
                    {a_hi, snd_r, snd_l} <= a_next;  a_idx <= a_idx + 11'd1;
                    a_have <= 1'b0;  a_want <= 1'b1;
                end
            end
            if (a_start) begin
                a_on <= 1'b1;  a_idx <= 11'd0;  a_have <= 1'b0;  aslot <= tgt[11:0];
                // a word still on its way belongs to the frame before
                if (own == SOUND && (ms == M_ASK || ms == M_DATA)) a_drop <= 1'b1; else a_want <= 1'b1;
            end
            if (a_stop) a_on <= 1'b0;
        end
    end
endmodule

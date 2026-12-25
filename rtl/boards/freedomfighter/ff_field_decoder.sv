//============================================================================
// ff_field_decoder.sv - decodes one disc field while it is being shown.
//
// Input: JPEG entropy data without byte stuffing, 720x240, 4:2:0, standard Huffman
// tables, 64-bit words with the first byte in bits 7:0 (tools/ff/make_disc.py).
// The picture goes into a ring of two block rows (32 lines). The decoder waits
// before it would overwrite a row that is still on screen.
//
// One bit per clk and two clks per coefficient; its scaling overlaps with the next
// code. A block's transform takes about 160 clks and overlaps with the next block.
// A row of blocks has 81,000 clks (16 lines) at 80 MHz. Star Rider's fullest rows
// need about 62,000 at 40 KB per field.
//============================================================================
module ff_field_decoder
(
    input  logic        clk,
    input  logic        clr,                // hold while the tables load; starts a new field when released

    input  logic        qt_we,
    input  logic  [2:0] qt_addr,
    input  logic [63:0] qt_data,

    input  logic        in_valid,
    input  logic [63:0] in_data,
    output logic        in_take,

    input  logic  [3:0] show_row,           // block row on screen, 0 before the picture starts
    output logic  [3:0] rows_done,          // finished block rows, 15 = complete

    input  logic  [9:0] px,
    input  logic  [7:0] py,
    output logic [23:0] rgb                 // 6 clks after px, py
);
    //---------------------------------------------------------------- tables
    localparam logic [2591:0] SYMS = {
        384'hFAF9F8F7F6F5F4F3F2EAE9E8E7E6E5E4E3E2DAD9D8D7D6D5D4D3D2CAC9C8C7C6C5C4C3C2BAB9B8B7B6B5B4B3B2AAA9A8,
        384'hA7A6A5A4A3A29A99989796959493928A89888786858483827A797877767574736A696867666564635A59585756555453,
        384'h4A494847464544433A39383736352A292827261A191817F125E13424160AD1726215F052332309C1B1A1914214088132,
        384'h221371610751411206312105041103020100FAF9F8F7F6F5F4F3F2F1EAE9E8E7E6E5E4E3E2E1DAD9D8D7D6D5D4D3D2CA,
        384'hC9C8C7C6C5C4C3C2BAB9B8B7B6B5B4B3B2AAA9A8A7A6A5A4A3A29A99989796959493928A898887868584837A79787776,
        384'h7574736A696867666564635A595857565554534A494847464544433A3938373635342A29282726251A191817160A0982,
        288'h72623324F0D15215C1B1422308A191813214712207615113064131211205110400030201
    };
    localparam logic [511:0] ZZ = 512'h3F3E372F363D3C352E271F262D343B3A332C251E170F161D242B323938312A231C150E07060D141B22293028211A130C05040B12192018110A03020910080100;
    localparam logic [511:0] COUNTS = 512'h770201000404050704030404020102007D0100000404050503040203030102000000000000010101010101010101030000000000000000010101010101050100;     // DC luma, DC chroma, AC luma, AC chroma
    (* ramstyle = "M10K" *) logic [7:0] sym_rom [0:511];
    initial for (int i = 0; i < 512; i = i + 1) sym_rom[i] = (i < 324) ? SYMS[8*i +: 8] : 8'd0;

    logic [63:0] qt [0:7];
    always_ff @(posedge clk) if (qt_we) qt[qt_addr] <= qt_data;

    //---------------------------------------------------------------- bits
    logic [63:0] sh;
    logic  [6:0] left;
    logic        use_bit;
    wire         have = (left != 7'd0);
    assign in_take = in_valid & ~clr & (~have | (use_bit & left == 7'd1));
    function automatic logic [63:0] swap(input logic [63:0] d);
        for (int i = 0; i < 8; i = i + 1) swap[8*i +: 8] = d[8*(7-i) +: 8];
    endfunction
    always_ff @(posedge clk)
        if (clr) left <= 7'd0;
        else if (in_take) begin
            sh <= swap(in_data);  left <= 7'd64;
        end else if (use_bit) begin
            sh <= {sh[62:0], 1'b0};  left <= left - 7'd1;
        end

    //---------------------------------------------------------------- entropy decoder
    typedef enum logic [3:0] {ROW, CODE, SYM1, SYM2, VAL, END1, END2, END3, NEXT, STOP} state_t;
    state_t      st;
    logic  [2:0] blk;                       // 0-3 Y, 4 Cb, 5 Cr
    logic  [5:0] mcu;                       // 0-44
    logic  [3:0] row;                       // 0-14
    logic  [6:0] k;
    logic [15:0] code, first;
    logic  [8:0] index, sym_a;
    logic  [3:0] len;
    logic  [7:0] sym;
    logic  [3:0] size, togo;
    logic [11:0] val;
    logic signed [12:0] dc_y, dc_cb, dc_cr, coeff;
    logic signed [21:0] prod;
    logic  [7:0] q;
    logic        wb, rb;                    // coefficient banks
    logic  [1:0] full;
    logic        blk_done;
    // a coefficient on its way to the bank: scaled while the next code is read
    logic        c1, c2, c3, c_ac;
    logic  [2:0] c_blk;
    logic  [5:0] c_k;

    wire       chroma = blk[2];
    wire       is_ac  = (k != 7'd0);
    wire [7:0] cnt    = COUNTS[{is_ac, chroma, len, 3'b000} +: 8];
    wire [15:0] code_b = {code[14:0], sh[63]};
    wire [15:0] diff   = code_b - first;
    wire [3:0]  s_size = is_ac ? sym[3:0] : sym_a[3:0];
    assign use_bit = have & ((st == CODE) | (st == VAL));
    wire signed [12:0] ext  = (val[size - 4'd1] || size == 4'd0) ? $signed({1'b0, val}) : $signed({1'b0, val}) - 13'((14'd1 << size) - 14'd1);
    wire signed [12:0] pred = (c_blk == 3'd5) ? dc_cr : (c_blk == 3'd4) ? dc_cb : dc_y;
    wire signed [15:0] put_d = prod[15:0];
    wire        [5:0]  put_a = ZZ[{c_k, 3'b000} +: 6];

    always_ff @(posedge clk) begin
        sym      <= sym_rom[sym_a];
        blk_done <= 1'b0;
        c1 <= 1'b0;  c2 <= c1 & ~clr;  c3 <= c2 & ~clr;
        if (c1) begin
            coeff <= c_ac ? ext : pred + ext;
            q     <= qt[c_k[5:3]][{c_k[2:0], 3'b000} +: 8];
        end
        if (c2) prod <= coeff * $signed({1'b0, q});
        if (clr) begin
            st <= ROW;  blk <= 3'd0;  mcu <= 6'd0;  row <= 4'd0;  k <= 7'd0;  wb <= 1'b0;
            dc_y <= 13'sd0;  dc_cb <= 13'sd0;  dc_cr <= 13'sd0;
            code <= 16'd0;  first <= 16'd0;  index <= 9'd0;  len <= 4'd0;  val <= 12'd0;
        end else case (st)
            ROW:                            // room for this row, and a free bank
                if (row <= show_row + 4'd1 && !full[wb]) st <= CODE;
            CODE: if (have) begin
                code <= code_b;
                if (diff < {8'd0, cnt}) begin
                    sym_a <= index + 9'(diff) + ((is_ac & chroma) ? 9'd162 : 9'd0);
                    st    <= SYM1;
                end else begin
                    index <= index + {1'b0, cnt};
                    first <= {first[14:0] + 15'(cnt), 1'b0};
                    len   <= len + 4'd1;
                    if (len == 4'd15) st <= STOP;       // damaged data
                end
            end
            SYM1: st <= SYM2;
            SYM2: begin
                code <= 16'd0;  first <= 16'd0;  index <= 9'd0;  len <= 4'd0;  val <= 12'd0;
                size <= s_size;  togo <= s_size;
                if (is_ac) begin
                    if (sym == 8'h00) st <= NEXT;
                    else if (sym == 8'hF0) begin
                        k  <= k + 7'd16;
                        st <= (k + 7'd16 > 7'd63) ? NEXT : CODE;
                    end else begin
                        k  <= k + {3'd0, sym[7:4]};
                        st <= (k + {3'd0, sym[7:4]} > 7'd63) ? STOP : VAL;
                    end
                end else
                    if (s_size == 4'd0) begin
                        c1 <= 1'b1;  c_ac <= 1'b0;  c_k <= 6'd0;  c_blk <= blk;
                        k  <= 7'd1;  st <= CODE;
                    end else
                        st <= VAL;
            end
            VAL: if (have) begin
                val  <= {val[10:0], sh[63]};
                togo <= togo - 4'd1;
                if (togo == 4'd1) begin
                    c1 <= 1'b1;  c_ac <= is_ac;  c_k <= k[5:0];  c_blk <= blk;
                    k  <= k + 7'd1;
                    st <= (k == 7'd63) ? END1 : CODE;
                end
            end
            // the last coefficient must be in the bank before the banks change; an end code takes longer than this
            END1: st <= END2;
            END2: st <= END3;
            END3: st <= NEXT;
            NEXT: begin
                blk_done <= 1'b1;
                k  <= 7'd0;
                wb <= ~wb;
                st <= ROW;
                if (blk == 3'd5) begin
                    blk <= 3'd0;
                    if (mcu == 6'd44) begin
                        mcu <= 6'd0;  row <= row + 4'd1;
                        if (row == 4'd14) st <= STOP;
                    end else
                        mcu <= mcu + 6'd1;
                end else
                    blk <= blk + 3'd1;
            end
            default: ;
        endcase
        if (c2 && !c_ac && !clr) case (c_blk)
            3'd4:    dc_cb <= coeff;
            3'd5:    dc_cr <= coeff;
            default: dc_y  <= coeff;
        endcase
    end

    // what each bank holds
    logic [12:0] meta [0:1];                // {row, mcu, blk}
    always_ff @(posedge clk) if (st == NEXT) meta[wb] <= {row, mcu, blk};

    //---------------------------------------------------------------- inverse transform
    logic        busy, pass;
    logic  [6:0] t;                         // 0-63 reads, then the pipeline drains
    logic        tr_done;
    logic [12:0] m;
    wire         start = ~busy & full[rb];
    always_ff @(posedge clk) begin
        tr_done <= 1'b0;
        if (clr) begin
            busy <= 1'b0;  pass <= 1'b0;  t <= 7'd0;  rb <= 1'b0;  full <= 2'b00;
        end else begin
            if (blk_done) full[~wb] <= 1'b1;
            if (start) begin
                busy <= 1'b1;  pass <= 1'b0;  t <= 7'd0;  m <= meta[rb];
            end else if (busy) begin
                t <= t + 7'd1;
                if (t == 7'd79) begin
                    t <= 7'd0;  pass <= 1'b1;
                    if (~pass) begin
                        full[rb] <= 1'b0;  rb <= ~rb;       // read and cleared
                    end else begin
                        busy <= 1'b0;  tr_done <= 1'b1;
                    end
                end
            end
        end
    end
    always_ff @(posedge clk)
        if (clr)                                                                   rows_done <= 4'd0;
        else if (tr_done && m[2:0] == 3'd5 && m[8:3] == 6'd44)                     rows_done <= m[12:9] + 4'd1;

    // coefficient banks: written by the entropy decoder, read and cleared by pass 0
    logic        rd, rd_q, clr_q;
    logic  [5:0] ra, ra_q, sweep;
    assign rd = busy & ~t[6];
    assign ra = {t[2:0], t[5:3]};           // both passes read a column of the stored block
    always_ff @(posedge clk) begin
        rd_q <= rd;  ra_q <= ra;  clr_q <= clr;
        sweep <= clr ? sweep + 6'd1 : 6'd0;
    end
    logic signed [15:0] cq [0:1];
    genvar g;
    generate
        for (g = 0; g < 2; g = g + 1) begin : bank
            (* ramstyle = "MLAB, no_rw_check" *) logic signed [15:0] mem [0:63];
            wire mine = (wb == g[0]) & c3;
            wire wipe = rd_q & ~pass & (rb == g[0]);
            always_ff @(posedge clk) begin
                if (clr)              mem[sweep] <= 16'sd0;     // clr lasts at least 64 clks
                else if (mine | wipe) mem[mine ? put_a : ra_q] <= mine ? put_d : 16'sd0;
                cq[g] <= mem[ra];
            end
        end
    endgenerate

    // between the passes, stored transposed so that both passes read alike
    (* ramstyle = "MLAB, no_rw_check" *) logic signed [17:0] tmem [0:63];
    logic signed [17:0] tq;
    logic               pass_q;
    logic signed [17:0] x [0:6];
    logic signed [17:0] p [0:7];
    wire  signed [17:0] xin = pass_q ? tq : 18'(cq[rb]);
    logic  [2:0] n0, n1, n2, n3, l0, l1, l2, l3;    // output index, line index
    logic        v0, v1, v2, v3;
    function automatic logic signed [13:0] coef(input logic [1:0] mm, input logic [2:0] k);
        case (mm)
            2'd0: case (k) 3'd0: coef = 14'sd2896; 3'd1: coef = 14'sd4017; 3'd2: coef = 14'sd3784; 3'd3: coef = 14'sd3406; 3'd4: coef = 14'sd2896; 3'd5: coef = 14'sd2276; 3'd6: coef = 14'sd1567; 3'd7: coef = 14'sd799; default: coef = 14'sd0; endcase
            2'd1: case (k) 3'd0: coef = 14'sd2896; 3'd1: coef = 14'sd3406; 3'd2: coef = 14'sd1567; 3'd3: coef = -14'sd799; 3'd4: coef = -14'sd2896; 3'd5: coef = -14'sd4017; 3'd6: coef = -14'sd3784; 3'd7: coef = -14'sd2276; default: coef = 14'sd0; endcase
            2'd2: case (k) 3'd0: coef = 14'sd2896; 3'd1: coef = 14'sd2276; 3'd2: coef = -14'sd1567; 3'd3: coef = -14'sd4017; 3'd4: coef = -14'sd2896; 3'd5: coef = 14'sd799; 3'd6: coef = 14'sd3784; 3'd7: coef = 14'sd3406; default: coef = 14'sd0; endcase
            2'd3: case (k) 3'd0: coef = 14'sd2896; 3'd1: coef = 14'sd799; 3'd2: coef = -14'sd3784; 3'd3: coef = -14'sd2276; 3'd4: coef = 14'sd2896; 3'd5: coef = 14'sd3406; 3'd6: coef = -14'sd1567; 3'd7: coef = -14'sd4017; default: coef = 14'sd0; endcase
        endcase
    endfunction
    logic signed [31:0] pr [0:7];
    logic signed [33:0] ev, od, res;
    wire          [1:0] mi  = n0[2] ? ~n0[1:0] : n0[1:0];
    always_ff @(posedge clk) begin
        pass_q <= pass;
        tq     <= tmem[ra];
        if (rd_q) begin
            if (ra_q[5:3] != 3'd7) x[ra_q[5:3]] <= xin;
            else begin
                for (int i = 0; i < 7; i++) p[i] <= x[i];
                p[7] <= xin;
                l0   <= ra_q[2:0];
            end
        end
        // eight outputs, one per clk, while the next line loads
        if (rd_q && ra_q[5:3] == 3'd7) begin n0 <= 3'd0; v0 <= 1'b1; end
        else if (v0) begin n0 <= n0 + 3'd1; if (n0 == 3'd7) v0 <= 1'b0; end
        if (clr) v0 <= 1'b0;
        for (int i = 0; i < 8; i++) pr[i] <= p[i] * coef(mi, 3'(i));
        n1 <= n0;  l1 <= l0;  v1 <= v0 & ~clr;
        ev <= 34'(pr[0]) + 34'(pr[2]) + 34'(pr[4]) + 34'(pr[6]);
        od <= 34'(pr[1]) + 34'(pr[3]) + 34'(pr[5]) + 34'(pr[7]);
        n2 <= n1;  l2 <= l1;  v2 <= v1 & ~clr;
        res <= (n2[2] ? ev - od : ev + od) + (pass ? 34'sd32768 : 34'sd512);
        n3 <= n2;  l3 <= l2;  v3 <= v2 & ~clr;
    end
    wire signed [17:0] res0 = res[27:10];           // 3 fraction bits after pass 0
    wire signed [17:0] res1 = res[33:16];
    wire signed [17:0] lift = res1 + 18'sd128;
    wire         [7:0] pix  = (lift < 0) ? 8'd0 : (lift > 18'sd255) ? 8'd255 : lift[7:0];
    // pass 0 works on column l and gives rows n; pass 1 then reads row l as its "column"
    always_ff @(posedge clk) if (v3 & ~pass) tmem[{l3, n3}] <= res0;

    //---------------------------------------------------------------- picture rows
    logic [14:0] ywa, yra;
    logic [12:0] cwa, cra;
    logic        ywe, cbwe, crwe;
    logic  [7:0] wd, yq, cbq, crq, yq0, cbq0, crq0;
    wire   [4:0] wl  = {m[9], m[1], l3};                        // line in the ring
    wire   [3:0] wlc = {m[9], l3};
    function automatic logic [14:0] line720(input logic [4:0] l);
        return (15'(l) << 9) + (15'(l) << 7) + (15'(l) << 6) + (15'(l) << 4);
    endfunction
    function automatic logic [12:0] line360(input logic [3:0] l);
        return (13'(l) << 8) + (13'(l) << 6) + (13'(l) << 5) + (13'(l) << 3);
    endfunction
    always_ff @(posedge clk) begin
        ywe  <= v3 & pass & ~m[2];
        cbwe <= v3 & pass & (m[2:0] == 3'd4);
        crwe <= v3 & pass & (m[2:0] == 3'd5);
        ywa  <= line720(wl) + {5'd0, m[8:3], m[0], n3};
        cwa  <= line360(wlc) + {4'd0, m[8:3], n3};
        wd   <= pix;
        yra  <= line720(py[4:0]) + {5'd0, px};
        cra  <= line360(py[4:1]) + {4'd0, px[9:1]};
    end
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] ybuf  [0:23039];
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] cbbuf [0:5759];
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] crbuf [0:5759];
    always_ff @(posedge clk) begin if (ywe)  ybuf[ywa]  <= wd;  yq0  <= ybuf[yra];  end
    always_ff @(posedge clk) begin if (cbwe) cbbuf[cwa] <= wd;  cbq0 <= cbbuf[cra]; end
    always_ff @(posedge clk) begin if (crwe) crbuf[cwa] <= wd;  crq0 <= crbuf[cra]; end

    //---------------------------------------------------------------- colour: full range BT.601
    logic signed [18:0] rcr, gcb, gcr, bcb, y1;
    logic signed [19:0] r2, g2, b2;
    wire signed [8:0] cb = $signed({1'b0, cbq}) - 9'sd128;
    wire signed [8:0] cr = $signed({1'b0, crq}) - 9'sd128;
    function automatic logic [7:0] clip(input logic signed [19:0] v);
        return (v < 0) ? 8'd0 : (v[19:8] > 12'sd255) ? 8'd255 : v[15:8];
    endfunction
    always_ff @(posedge clk) begin
        yq  <= yq0;  cbq <= cbq0;  crq <= crq0;
        y1  <= $signed({3'b000, yq, 8'h80});
        rcr <= cr * 10'sd359;
        gcb <= cb * 10'sd88;
        gcr <= cr * 10'sd183;
        bcb <= cb * 10'sd454;
        r2  <= 20'(y1) + 20'(rcr);
        g2  <= 20'(y1) - 20'(gcb) - 20'(gcr);
        b2  <= 20'(y1) + 20'(bcb);
        rgb <= {clip(r2), clip(g2), clip(b2)};
    end
endmodule

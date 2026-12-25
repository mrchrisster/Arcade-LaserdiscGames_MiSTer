//============================================================================
// ldp_22vp931.sv - Philips 22VP931 player running its own control program.
//
// 8049 (T48) with the dumped mask ROM at-6-1_a.bin. The parts around it follow
// MAME's ldvp931.cpp by Aaron Giles (BSD-3-Clause): code reader (DATIC), port
// latches, host handshake and the track counter. Nothing here is specific to
// one game.
//
// The disc is a track counter: one track per revolution (two fields) plus the
// steps the program orders. Track step times are MAME's estimates.
//============================================================================
module ldp_22vp931
#(
    parameter int CLKS_PER_US = 80,
    parameter int XTAL_DIV    = 1,          // 0: ce_11m is 11/3 MHz (faster simulation)
    parameter int HALF_SLOW   = 60,         // us per half track while the program counts the last tracks
    parameter int HALF_FAST   = 10,
    parameter int FIRST_FRAME = 1000        // position after reset
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic        ce_11m,

    input  logic        dl_we,              // ROM download, 2 KB
    input  logic [10:0] dl_addr,
    input  logic  [7:0] dl_data,

    // video timing of the disc
    input  logic        field_start,        // one clk, start of vertical blanking
    input  logic        code_field,         // first field of a track: code F8-FF; second field: A8-AF
    input  logic        line_start,
    input  logic  [8:0] line,

    // host port
    input  logic  [7:0] wdata,
    input  logic        wr,
    input  logic        rd,
    output logic  [7:0] rdata,
    output logic        dav,                // a byte for the host is waiting
    output logic        dak,                // the host may write

    // disc
    output logic [16:0] frame,
    output logic        moving,             // the head is between tracks
    output logic  [2:0] unmute              // audio 2, audio 1, video
);
    //---------------------------------------------------------------- 8049
    logic        ale, rd_n, wr_n, t0, t1, int_n;
    logic  [7:0] db_o, db_i, p1_o, p2_o, p1_i, p2_i;
    logic  [7:0] dm_a, dm_d, dm_q, pm_q;
    logic [11:0] pm_a;
    logic        dm_we, xtal3;

    /* verilator lint_off PINCONNECTEMPTY */
    t48_core #(.xtal_div_3_g(XTAL_DIV), .register_mnemonic_g(1), .include_port1_g(1), .include_port2_g(1),
               .include_bus_g(1), .include_timer_g(1), .sample_t1_state_g(4)) cpu
    (
        .xtal_i(clk), .xtal_en_i(ce_11m), .reset_i(~reset),
        .t0_i(t0), .t0_o(), .t0_dir_o(), .int_n_i(int_n), .ea_i(1'b0),
        .rd_n_o(rd_n), .psen_n_o(), .wr_n_o(wr_n), .ale_o(ale), .db_i(db_i), .db_o(db_o), .db_dir_o(),
        .t1_i(t1), .p2_i(p2_i & p2_o), .p2_o(p2_o), .p2l_low_imp_o(), .p2h_low_imp_o(),
        .p1_i(p1_i & p1_o), .p1_o(p1_o), .p1_low_imp_o(), .prog_n_o(),
        .clk_i(clk), .en_clk_i(xtal3), .xtal3_o(xtal3),
        .dmem_addr_o(dm_a), .dmem_we_o(dm_we), .dmem_data_i(dm_q), .dmem_data_o(dm_d),
        .pmem_addr_o(pm_a), .pmem_data_i(pm_q)
    );
    ff_ram #(.AW(7)) ram
    (
        .clk, .a_addr(dm_a[6:0]), .a_we(dm_we), .a_din(dm_d), .a_q(dm_q),
        .b_addr(7'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    ff_ram #(.AW(11)) rom
    (
        .clk, .a_addr(pm_a[10:0]), .a_we(1'b0), .a_din(8'd0), .a_q(pm_q),
        .b_addr(dl_addr), .b_we(dl_we), .b_din(dl_data), .b_q()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- external bus: address bits 5:4 pick the port
    logic [1:0] sel;
    logic       rd_q, wr_q;
    logic [7:0] out0, out1, from_host, to_host, datic;
    logic       from_full, to_full;
    wire        rd_end = ~rd_q & rd_n;
    wire        wr_end = ~wr_q & wr_n;
    logic [7:0] db_hold;

    assign rdata  = to_host;
    assign dav    = to_full;
    assign dak    = ~from_full;
    assign unmute = out0[2:0];

    always_comb
        case (sel)
            2'd2:    db_i = datic;
            2'd3:    db_i = from_host;
            default: db_i = 8'h00;          // keypad and spare input: not fitted
        endcase

    always_ff @(posedge clk) begin
        if (ale)   sel     <= db_o[5:4];
        if (~wr_n) db_hold <= db_o;
        rd_q <= rd_n;
        wr_q <= wr_n;
        if (reset) begin
            out0 <= 8'h00; out1 <= 8'hFF; from_host <= 8'h00; to_host <= 8'h00;
            from_full <= 1'b0; to_full <= 1'b0; rd_q <= 1'b1; wr_q <= 1'b1;
        end else begin
            if (rd) to_full <= 1'b0;
            if (wr_end)
                case (sel)
                    2'd0:    out0 <= db_hold;
                    2'd1:    out1 <= db_hold;
                    2'd3:    begin to_host <= db_hold; to_full <= 1'b1; end
                    default: ;              // frame display: not fitted
                endcase
            if (rd_end && sel == 2'd3) from_full <= 1'b0;
            if (wr) begin from_host <= wdata; from_full <= 1'b1; end
        end
    end

    //---------------------------------------------------------------- microseconds
    logic [$clog2(CLKS_PER_US)-1:0] us_cnt;
    wire us = (us_cnt == ($bits(us_cnt))'(CLKS_PER_US - 1));
    always_ff @(posedge clk)
        if (reset | us) us_cnt <= '0;
        else            us_cnt <= us_cnt + 1'b1;

    //---------------------------------------------------------------- code reader: lines 16 to 19 interrupt, 17 and 18 carry the code
    // The bits start about 12 us into a line and last 2 us, so the first byte cannot be complete before about 28 us. The
    // program needs 23 us from the interrupt until it waits for the first strobe (MAME's 16 us is too early here).
    // Exact strobe times are a guess that satisfies both.
    typedef enum logic [1:0] {IDLE, FWD, BACK} dir_t;
    dir_t       dir;
    logic [23:0] code;
    logic  [5:0] line_us;
    logic        erp;                       // high from field start to line 15
    logic        in_code;
    wire         has_code = in_code & (line == 9'd17 || line == 9'd18) & (dir == IDLE);   // readable during a scan: the search needs it

    always_ff @(posedge clk) begin
        if (reset) begin
            line_us <= 6'd63; erp <= 1'b0; in_code <= 1'b0; datic <= 8'h00;
        end else begin
            if (field_start)                         erp <= 1'b1;
            else if (line_start && line == 9'd15)    erp <= 1'b0;
            if (line_start) begin
                line_us <= 6'd0;
                in_code <= (line >= 9'd16) && (line <= 9'd19);
            end else if (us && line_us != 6'd63)     line_us <= line_us + 6'd1;
            if (has_code)
                case (line_us)
                    6'd24:   datic <= code[23:16];
                    6'd40:   datic <= code[15:8];
                    6'd55:   datic <= code[7:0];
                    default: ;
                endcase
        end
    end
    assign int_n = ~(in_code & (line_us < 6'd6));
    assign t0    = has_code & ((line_us >= 6'd25 && line_us < 6'd30) || (line_us >= 6'd41 && line_us < 6'd46) || (line_us >= 6'd56 && line_us < 6'd61));

    assign p1_i = {1'b1, ~erp, 6'h3F};
    assign p2_i = {2'b11, ~to_full, ~from_full, 4'hF};

    //---------------------------------------------------------------- track stepping: P10 low = step, P11 low = forward, P12 low = back, P14 = slow
    logic [6:0] half_cnt;
    logic       slow_q, step_up, step_dn;
    logic [6:0] half_len;
    assign half_len = p1_o[4] ? 7'(HALF_SLOW - 1) : 7'(HALF_FAST - 1);
    assign moving   = (dir != IDLE) | ~out1[1];

    always_ff @(posedge clk) begin
        step_up <= 1'b0;
        step_dn <= 1'b0;
        slow_q  <= p1_o[4];
        if (reset | p1_o[0]) begin
            dir <= IDLE;
            if (reset) t1 <= 1'b0;
        end else if (dir == IDLE) begin
            if      (~p1_o[2]) begin dir <= BACK; t1 <= 1'b1; half_cnt <= 7'd99; end
            else if (~p1_o[1]) begin dir <= FWD;  t1 <= 1'b0; half_cnt <= 7'd99; end
        end else if (slow_q != p1_o[4])
            half_cnt <= 7'd99;
        else if (us) begin
            if (half_cnt != 7'd0) half_cnt <= half_cnt - 7'd1;
            else begin
                half_cnt <= half_len;
                t1       <= ~t1;
                step_up  <= (dir == FWD)  & ~t1;
                step_dn  <= (dir == BACK) &  t1;
            end
        end
    end

    //---------------------------------------------------------------- position
    localparam logic [16:0] LAST = 17'd53999;
    logic signed [18:0] add;
    logic signed [18:0] sum;
    always_comb begin
        add = 19'sd0;
        if (step_up) add = 19'sd1;
        if (step_dn) add = -19'sd1;
        if (field_start) begin
            if (code_field) add = add + 19'sd1;
            if (~out1[1]) begin             // scan: tracks per field, MAME's estimate
                if (out1[0]) add = add - (out1[2] ? 19'sd133 : 19'sd67);
                else         add = add + (out1[2] ? 19'sd133 : 19'sd67);
            end
        end
        sum = $signed({2'b00, frame}) + add;
    end
    always_ff @(posedge clk)
        if (reset)                               frame <= 17'(FIRST_FRAME);
        else if (sum < 19'sd1)                   frame <= 17'd1;
        else if (sum > $signed({2'b00, LAST}))   frame <= LAST;
        else                                     frame <= sum[16:0];

    // binary to BCD, once per field on line 10
    logic [36:0] dd;
    logic  [4:0] dd_n;
    logic [36:0] dd_adj;
    always_comb begin
        dd_adj = dd;
        for (int i = 0; i < 5; i++)
            if (dd[17 + 4*i +: 4] >= 4'd5) dd_adj[17 + 4*i +: 4] = dd[17 + 4*i +: 4] + 4'd3;
    end
    always_ff @(posedge clk) begin
        if (reset) begin dd <= '0; dd_n <= 5'd0; code <= 24'h0; end
        else if (line_start && line == 9'd12) begin dd <= {20'd0, frame}; dd_n <= 5'd17; end
        else if (dd_n != 5'd0) begin dd <= dd_adj << 1; dd_n <= dd_n - 5'd1; end
        else code <= {code_field ? 4'hF : 4'hA, 1'b1, dd[35:17]};
    end
endmodule

// The switches at the player's sound outputs (service manual, diagram B, 6221-2B and 6222-2B): a muted channel's output takes
// the other channel. Freedom Fighter needs it: its film is mono, and the program changes between the two tracks at every jump,
// because the last frames of a run carry the sound of two different scenes.
module ldp_22vp931_audio
(
    input  logic               on1, on2,        // sound 1 (left), sound 2 (right)
    input  logic signed [15:0] in1, in2,
    output logic signed [15:0] out_l, out_r
);
    assign out_l = on1 ? in1 : on2 ? in2 : 16'sd0;
    assign out_r = on2 ? in2 : on1 ? in1 : 16'sd0;
endmodule

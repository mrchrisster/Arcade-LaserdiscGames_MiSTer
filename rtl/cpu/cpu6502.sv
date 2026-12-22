//============================================================================
// cpu6502.sv — NMOS 6502, documented opcodes, decimal mode, one bus cycle per ce.
//
// Written for this core (Road Blaster needs two). a / we / dout are registered and hold for a whole
// bus cycle; di is taken at the next ce. di and the ALU are registered in between, so ce must be at
// least 5 clocks apart and nothing long hangs off the RAM outputs at CLK_CORE.
// Undocumented opcodes run as 2-cycle NOPs. RDY and SO are not implemented.
//============================================================================
module cpu6502
(
    input             clk,
    input             reset_n,
    input             ce,
    input             irq_n,       // level
    input             nmi_n,       // falling edge
    input       [7:0] di,
    output reg [15:0] a,
    output reg  [7:0] dout,
    output reg        we,
    output            sync,        // opcode fetch cycle
    output     [55:0] dbg          // {pc, a, x, y, s, p}
);
    localparam [4:0] FETCH=0, OPER=1, ZPX=2, ABSH=3, IDX1=4, IDX2=5, IDY1=6, FIX=7, DATA=8, RMW1=9, RMW2=10,
                     STORE=11, BR1=12, BR2=13, PUSH=14, PULL1=15, PULL2=16, JSR1=17, JSR2=18, JSR3=19, JSR4=20,
                     RT1=21, RT2=22, RT3=23, RT4=24, INT2=26, INT3=27, INT4=28, INT5=29, JMI1=30, JMI2=31;
    reg  [4:0] st;
    reg [15:0] pc, ea;
    reg  [7:0] ra, rx, ry, rs, ir, tmp, dl;
    reg        fn, fv, fd, fi, fz, fc;
    reg        carry_fix, int_hw, int_nmi, nmi_q, nmi_pend, nmi_ack;
    wire [7:0] p_b0 = {fn, fv, 1'b1, 1'b0, fd, fi, fz, fc};
    assign sync = (st == FETCH);
    assign dbg  = {pc, ra, rx, ry, rs, p_b0};

    always @(posedge clk) dl <= di;

    //---------------------------------------------------------------- decode --
    wire [2:0] aaa = ir[7:5], bbb = ir[4:2];
    wire [1:0] cc  = ir[1:0];
    wire g1 = (cc == 2'b01), g2 = (cc == 2'b10), g0 = (cc == 2'b00);
    wire is_store = (g1 && aaa == 3'd4) || (g2 && aaa == 3'd4 && bbb[0]) || (g0 && aaa == 3'd4 && bbb[0] && bbb != 3'd7);
    wire is_rmw   = g2 && bbb[0] && (aaa[2:1] != 2'b10);
    wire is_br    = (ir[4:0] == 5'h10);
    wire idx_y    = (g1 && bbb == 3'd6) || (g2 && aaa[2:1] == 2'b10 && bbb[2]);     // abs,Y / zp,Y
    wire [7:0] idx = idx_y ? ry : rx;
    wire is_ldx = g2 && aaa == 3'd5, is_ldy = g0 && aaa == 3'd5;
    wire is_imm = (g1 && bbb == 3'd2) || ir == 8'hA2 || ir == 8'hA0 || ir == 8'hC0 || ir == 8'hE0;
    wire is_zp  = (bbb == 3'd1) && cc != 2'b11, is_zpx = (bbb == 3'd5) && cc != 2'b11;
    wire is_abs = (bbb == 3'd3) && cc != 2'b11;
    wire is_abx = ((bbb == 3'd7) && cc != 2'b11) || (g1 && bbb == 3'd6);
    // Undocumented holes in the groups above
    wire hole = (cc == 2'b11) || ir == 8'h89 || ir == 8'h9C || ir == 8'h9E || ir == 8'h04 || ir == 8'h44 || ir == 8'h64 ||
                ir == 8'h0C || (g0 && bbb == 3'd5 && aaa != 3'd4 && aaa != 3'd5) || (g0 && bbb == 3'd7 && aaa != 3'd5) ||
                ir == 8'h80 || (g2 && bbb == 3'd0 && ir != 8'hA2) || (g2 && bbb == 3'd4) ||
                (g2 && bbb == 3'd6 && ir != 8'h9A && ir != 8'hBA);

    //---------------------------------------------------------------- ALU ------
    // One operand is dl (or A for accumulator shifts); results registered every clock.
    wire       is_cmp = (g1 && aaa == 3'd6) || (g0 && aaa[2:1] == 2'b11 && (is_imm || bbb == 3'd1 || bbb == 3'd3));
    wire [7:0] cmp_l  = g1 ? ra : (aaa[0] ? rx : ry);
    wire [8:0] cmp_d  = {1'b1, cmp_l} - {1'b0, dl};
    wire       sub    = (aaa == 3'd7);
    wire [7:0] adm    = sub ? ~dl : dl;
    wire [8:0] bsum   = {1'b0, ra} + {1'b0, adm} + {8'd0, fc};
    wire       bovf   = (ra[7] == adm[7]) && (bsum[7] != ra[7]);
    wire [5:0] alo0   = {2'b00, ra[3:0]} + {2'b00, dl[3:0]} + {5'd0, fc};
    wire       ahc    = (alo0 > 6'd9);
    wire [3:0] alo    = ahc ? (alo0[3:0] + 4'd6) : alo0[3:0];
    wire [5:0] ahi0   = {2'b00, ra[7:4]} + {2'b00, dl[7:4]} + {5'd0, ahc};
    wire       acy    = (ahi0 > 6'd9);
    wire [3:0] ahi    = acy ? (ahi0[3:0] + 4'd6) : ahi0[3:0];
    wire       dovf   = (ra[7] == dl[7]) && (ahi0[3] != ra[7]);
    wire [5:0] slo0   = {2'b00, ra[3:0]} - {2'b00, dl[3:0]} - {5'd0, ~fc};
    wire [3:0] slo    = slo0[5] ? (slo0[3:0] - 4'd6) : slo0[3:0];
    wire [5:0] shi0   = {2'b00, ra[7:4]} - {2'b00, dl[7:4]} - {5'd0, slo0[5]};
    wire [3:0] shi    = shi0[5] ? (shi0[3:0] - 4'd6) : shi0[3:0];
    reg  [7:0] ar;  reg arc, arv, arn, arz;
    always @(posedge clk) begin
        arc <= fc; arv <= fv;
        case (aaa)
            3'd0: begin ar <= ra | dl; arn <= ra[7] | dl[7]; arz <= ((ra | dl) == 8'd0); end
            3'd1: begin ar <= ra & dl; arn <= ra[7] & dl[7]; arz <= ((ra & dl) == 8'd0); end
            3'd2: begin ar <= ra ^ dl; arn <= ra[7] ^ dl[7]; arz <= (ra == dl); end
            3'd5: begin ar <= dl;      arn <= dl[7];         arz <= (dl == 8'd0); end
            default: begin             // ADC / SBC. NMOS: Z from the binary sum, N/V from the half-adjusted one
                ar  <= !fd ? bsum[7:0] : sub ? {shi, slo} : {ahi, alo};
                arc <= (fd && !sub) ? acy : bsum[8];
                arv <= (fd && !sub) ? dovf : bovf;
                arn <= (fd && !sub) ? ahi0[3] : bsum[7];
                arz <= (bsum[7:0] == 8'd0);
            end
        endcase
    end
    reg  [7:0] cr;  reg crc;                       // compare
    always @(posedge clk) begin cr <= cmp_d[7:0]; crc <= cmp_d[8]; end
    wire [7:0] shs = (st == RMW1 || st == RMW2) ? tmp : ra;    // shift / inc / dec source
    reg  [7:0] sr;  reg src;
    always @(posedge clk) begin
        src <= fc;
        case (aaa)
            3'd0: begin sr <= {shs[6:0], 1'b0}; src <= shs[7]; end
            3'd1: begin sr <= {shs[6:0], fc};   src <= shs[7]; end
            3'd2: begin sr <= {1'b0, shs[7:1]}; src <= shs[0]; end
            3'd3: begin sr <= {fc, shs[7:1]};   src <= shs[0]; end
            3'd6: sr <= shs - 8'd1;
            default: sr <= shs + 8'd1;
        endcase
    end
    wire [7:0] st_data = g1 ? ra : g2 ? rx : ry;
    reg  [8:0] lo_x;                                // operand low byte + index
    always @(posedge clk) lo_x <= {1'b0, dl} + {1'b0, idx};
    reg [8:0]  lo_y;
    always @(posedge clk) lo_y <= {1'b0, dl} + {1'b0, ry};
    wire [15:0] pc1 = pc + 16'd1;
    reg  [15:0] brt;                                // branch target
    always @(posedge clk) brt <= pc1 + {{8{dl[7]}}, dl};
    reg br_take;
    always @(*) case (ir[7:6]) 2'd0: br_take = (fn == ir[5]); 2'd1: br_take = (fv == ir[5]);
                               2'd2: br_take = (fc == ir[5]); default: br_take = (fz == ir[5]); endcase

    `define NZ(v) begin fn <= v[7]; fz <= (v == 8'd0); end
    task go_fetch(input [15:0] na); begin a <= na; pc <= na; st <= FETCH; end endtask
    // Read data is in dl: load, compare, BIT or ALU
    task exec_read; begin
        if (is_ldx)      begin rx <= dl; `NZ(dl) end
        else if (is_ldy) begin ry <= dl; `NZ(dl) end
        else if (is_cmp) begin `NZ(cr) fc <= crc; end
        else if (g0)     begin fn <= dl[7]; fv <= dl[6]; fz <= ((ra & dl) == 8'd0); end   // BIT
        else             begin ra <= ar; fn <= arn; fz <= arz; fc <= arc; fv <= arv; end
    end endtask
    // Address is known: start the data cycle (read, or write for a store)
    task go_data(input [15:0] na); begin
        a <= na; ea <= na;
        if (is_store) begin we <= 1'b1; dout <= st_data; st <= STORE; end else st <= DATA;
    end endtask

    always @(posedge clk) begin
        nmi_q <= nmi_n;
        if (nmi_q && !nmi_n) nmi_pend <= 1'b1; else if (nmi_ack) nmi_pend <= 1'b0;
        nmi_ack <= 1'b0;
        if (!reset_n) begin
            st <= INT4; a <= 16'hFFFC; we <= 1'b0; dout <= 8'd0; pc <= 16'd0; ea <= 16'hFFFC;
            ra <= 8'd0; rx <= 8'd0; ry <= 8'd0; rs <= 8'hFD; ir <= 8'd0; tmp <= 8'd0;
            fn <= 1'b0; fv <= 1'b0; fd <= 1'b0; fi <= 1'b1; fz <= 1'b0; fc <= 1'b0;
            carry_fix <= 1'b0; int_hw <= 1'b0; int_nmi <= 1'b0; nmi_pend <= 1'b0; nmi_q <= 1'b1;
        end else if (ce) begin
            we <= 1'b0;
            case (st)
            FETCH: begin
                if (nmi_pend || (!irq_n && !fi)) begin
                    ir <= 8'h00; int_hw <= 1'b1; st <= OPER;                 // forced BRK; pc stays
                end else begin
                    ir <= dl; int_hw <= 1'b0; pc <= pc1; a <= pc1; st <= OPER;
                end
            end
            OPER: begin                                                      // dl = byte after the opcode
                if (ir == 8'h00) begin                                       // BRK / IRQ / NMI
                    a <= {8'h01, rs}; dout <= int_hw ? pc[15:8] : pc1[15:8]; we <= 1'b1; rs <= rs - 8'd1;
                    if (!int_hw) pc <= pc1;
                    st <= INT2;
                end
                else if (ir == 8'h20) begin tmp <= dl; pc <= pc1; a <= {8'h01, rs}; st <= JSR1; end
                else if (ir == 8'h40 || ir == 8'h60) begin a <= {8'h01, rs}; st <= RT1; end
                else if (hole) go_fetch(pc);
                else if (is_br) begin
                    pc <= pc1; a <= pc1;
                    if (br_take) begin ea <= brt; st <= BR1; end else st <= FETCH;
                end
                else if (is_imm) begin exec_read; go_fetch(pc1); end
                else if (is_zp)  begin pc <= pc1; go_data({8'h00, dl}); end
                else if (is_zpx) begin pc <= pc1; a <= {8'h00, dl}; ea <= {8'h00, lo_x[7:0]}; st <= ZPX; end
                else if (is_abs || is_abx) begin tmp <= dl; ea[7:0] <= lo_x[7:0]; carry_fix <= lo_x[8]; pc <= pc1; a <= pc1; st <= ABSH; end
                else if (g1 && bbb == 3'd0) begin pc <= pc1; a <= {8'h00, dl}; tmp <= lo_x[7:0]; st <= ZPX; end   // (zp,X)
                else if (g1) begin pc <= pc1; a <= {8'h00, dl}; tmp <= dl + 8'd1; st <= IDY1; end                    // (zp),Y
                else begin                                                   // implied / accumulator / stack
                    go_fetch(pc);
                    case (ir)
                        8'h0A, 8'h2A, 8'h4A, 8'h6A: begin ra <= sr; `NZ(sr) fc <= src; end
                        8'h08: begin a <= {8'h01, rs}; dout <= p_b0 | 8'h10; we <= 1'b1; rs <= rs - 8'd1; st <= PUSH; end
                        8'h48: begin a <= {8'h01, rs}; dout <= ra;           we <= 1'b1; rs <= rs - 8'd1; st <= PUSH; end
                        8'h28, 8'h68: begin a <= {8'h01, rs}; rs <= rs + 8'd1; st <= PULL1; end
                        8'h18: fc <= 1'b0;   8'h38: fc <= 1'b1;   8'h58: fi <= 1'b0;   8'h78: fi <= 1'b1;
                        8'hB8: fv <= 1'b0;   8'hD8: fd <= 1'b0;   8'hF8: fd <= 1'b1;
                        8'h88: begin ry <= ry - 8'd1; fn <= ry[7] ^ (ry[6:0] == 7'd0); fz <= (ry == 8'h01); end
                        8'hC8: begin ry <= ry + 8'd1; fn <= ry[7] ^ (ry[6:0] == 7'h7F); fz <= (ry == 8'hFF); end
                        8'hCA: begin rx <= rx - 8'd1; fn <= rx[7] ^ (rx[6:0] == 7'd0); fz <= (rx == 8'h01); end
                        8'hE8: begin rx <= rx + 8'd1; fn <= rx[7] ^ (rx[6:0] == 7'h7F); fz <= (rx == 8'hFF); end
                        8'hA8: begin ry <= ra; `NZ(ra) end   8'h98: begin ra <= ry; `NZ(ry) end
                        8'hAA: begin rx <= ra; `NZ(ra) end   8'h8A: begin ra <= rx; `NZ(rx) end
                        8'hBA: begin rx <= rs; `NZ(rs) end   8'h9A: rs <= rx;
                        default: ;                                           // NOP
                    endcase
                end
            end
            ZPX: if (g1 && bbb == 3'd0) begin a <= {8'h00, tmp}; tmp <= tmp + 8'd1; st <= IDX1; end
                 else go_data(ea);
            IDX1: begin ea[7:0] <= dl; a <= {8'h00, tmp}; st <= IDX2; end
            IDX2: go_data({dl, ea[7:0]});
            IDY1: begin ea[7:0] <= lo_y[7:0]; carry_fix <= lo_y[8]; a <= {8'h00, tmp}; st <= JMI1; end
            JMI1: begin                                                      // (zp),Y high byte
                ea[15:8] <= dl; a <= {dl, ea[7:0]};
                st <= (carry_fix || is_store) ? FIX : DATA;
            end
            ABSH: begin                                                      // dl = address high byte
                pc <= pc1;
                if (ir == 8'h4C) go_fetch({dl, tmp});
                else if (ir == 8'h6C) begin a <= {dl, tmp}; ea <= {dl, tmp + 8'd1}; st <= JMI2; end
                else if (is_abs) go_data({dl, tmp});
                else begin
                    ea[15:8] <= dl; a <= {dl, ea[7:0]};
                    st <= (carry_fix || is_store || is_rmw) ? FIX : DATA;
                end
            end
            JMI2: begin tmp <= dl; a <= ea; int_hw <= 1'b0; st <= INT5; end
            FIX:  go_data({ea[15:8] + {7'd0, carry_fix}, ea[7:0]});
            DATA: if (is_rmw) begin tmp <= dl; dout <= dl; we <= 1'b1; st <= RMW1; end
                  else begin exec_read; go_fetch(pc); end
            RMW1: begin dout <= sr; we <= 1'b1; `NZ(sr) if (!aaa[2]) fc <= src; st <= RMW2; end
            RMW2, STORE, PUSH: go_fetch(pc);
            BR1:  if (ea[15:8] != pc[15:8]) st <= BR2; else go_fetch(ea);
            BR2:  go_fetch(ea);
            PULL1: begin a <= {8'h01, rs}; st <= PULL2; end
            PULL2: begin
                if (ir[6]) begin ra <= dl; `NZ(dl) end
                else {fn, fv, fd, fi, fz, fc} <= {dl[7:6], dl[3:0]};
                go_fetch(pc);
            end
            JSR1: begin a <= {8'h01, rs}; dout <= pc[15:8]; we <= 1'b1; rs <= rs - 8'd1; st <= JSR2; end
            JSR2: begin a <= {8'h01, rs}; dout <= pc[7:0];  we <= 1'b1; rs <= rs - 8'd1; st <= JSR3; end
            JSR3: begin a <= pc; st <= JSR4; end
            JSR4: go_fetch({dl, tmp});
            RT1:  begin rs <= rs + 8'd1; a <= {8'h01, rs + 8'd1}; st <= ir[5] ? RT3 : RT2; end
            RT2:  begin {fn, fv, fd, fi, fz, fc} <= {dl[7:6], dl[3:0]}; rs <= rs + 8'd1; a <= {8'h01, rs + 8'd1}; st <= RT3; end
            RT3:  begin tmp <= dl; rs <= rs + 8'd1; a <= {8'h01, rs + 8'd1}; st <= RT4; end
            RT4:  if (ir[5]) begin ea <= {dl, tmp} + 16'd1; st <= BR2; end else go_fetch({dl, tmp});
            INT2: begin a <= {8'h01, rs}; dout <= pc[7:0];  we <= 1'b1; rs <= rs - 8'd1; st <= INT3; end
            INT3: begin
                a <= {8'h01, rs}; dout <= p_b0 | {3'd0, ~int_hw, 4'd0}; we <= 1'b1; rs <= rs - 8'd1;
                int_nmi <= nmi_pend; nmi_ack <= nmi_pend; st <= INT4; ea <= nmi_pend ? 16'hFFFA : 16'hFFFE;
                tmp <= 8'h01;                                                // marks "push still on the bus"
            end
            INT4: begin                                                      // reset enters here with tmp = 0
                fi <= 1'b1;
                if (tmp[0]) begin a <= ea; tmp <= 8'h00; end
                else begin tmp <= dl; a <= {ea[15:1], 1'b1}; st <= INT5; end
            end
            INT5: go_fetch({dl, tmp});                                       // also the end of JMP (ind)
            default: st <= FETCH;
            endcase
        end
    end
    `undef NZ
endmodule

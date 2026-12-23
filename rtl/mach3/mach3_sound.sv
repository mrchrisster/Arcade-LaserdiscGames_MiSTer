//============================================================================
// mach3_sound.sv — Mylstar / Gottlieb "SB2" sound board (MA-495) of M.A.C.H. 3, Us vs Them and Cobra Command.
//
// Runs the board's own two programs. Written from the schematic (Useful Information/schematics/mach3_s.pdf,
// "Sound board assy. (A6)"); part names below are the ones printed there.
//
//   T3  6502, 1 MHz: music (2x AY-3-8913, 2 MHz) and speech (SP0250, 3.12 MHz)
//       0000 RAM 1K   2000 w speech data   4000 w control (G3)   6000 r {SP0250 ready, test button, DIPs, P5}
//       8000 w AY data (N4)   A000 w NMI rate (S5)   A800 r sound code   B000 any access: NMI to N1   E000 ROM 8K
//       control: 0 NMI on, 1 LED, 2 AY BDIR, 3 AY select (1 = H4), 4 AY BC1, 5 SP0250 direct data (not modelled),
//                6 SP0250 data present, 7 SP0250 reset (low)
//   N1  6502, 1 MHz: explosions, engines, guns on an AD7528 used as a volume times data converter
//       0000 RAM 1K   4000 w volume   4001 w data   8000 r sound code   C000 ROM 8K, mirrored
//
// Sound port: a NAND over the eight lines raises both interrupts when the byte LEAVES FF, and the latch is
// transparent until it is FF again. The games write FF, then the code.
// Mixer: volts from the schematic's resistors and capacitors, see the filter table. Not on the schematic: the
// swing of an AY channel into 68 ohms (AY_SWING, an estimate) and its volume steps (measured AY-3-8910 curve).
//============================================================================
module mach3_sound
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000
)
(
    input                clk,
    input                reset_n,
    input                pause,           // stops the board's clocks
    input                n1_off,          // Cobra Command conversion: the effects CPU (N1) is not running
    input          [7:0] cmd,             // byte written by the 8088 to 5802
    input                cmd_stb,
    // ---- sound ROMs: 0000 N1, 2000 T3 (8K each). Data within 3 clocks of the address. ----
    output reg    [13:0] rom_addr,
    input          [7:0] rom_data,
    output reg signed [15:0] audio,       // mono, silence = 0

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::m6502_i_t cpu_0_i,     // T3
    input  chip_pool_pkg::m6502_o_t cpu_0_o,
    output chip_pool_pkg::m6502_i_t cpu_1_i,     // N1
    input  chip_pool_pkg::m6502_o_t cpu_1_o,
    output chip_pool_pkg::ay_i_t    ay_0_i,      // H4
    input  chip_pool_pkg::ay_o_t    ay_0_o,
    output chip_pool_pkg::jt49_i_t  jt49_0_i,    // K4
    input  chip_pool_pkg::jt49_o_t  jt49_0_o,
    output chip_pool_pkg::ram_i_t   ram_i,       // 0000 T3 (H3), 0400 N1 (H2)
    input  chip_pool_pkg::ram_o_t   ram_o
);
    //--------------------------------------------------------- clocks --------
    // XTAL1 4 MHz: 1 MHz CPUs, 2 MHz AYs, 250 kHz tempo timer. The CPUs run half a cycle apart to share the memories.
    localparam [31:0] CDIV32 = CLK_HZ / 32'd1_000_000;
    localparam  [7:0] CDIV = CDIV32[7:0], HALF = {1'b0, CDIV[7:1]};
    reg [7:0] cdiv;
    reg [1:0] q4;
    reg       ce_t, ce_n, ce_ay, ce_250;
    always @(posedge clk) begin
        ce_t <= 1'b0; ce_n <= 1'b0; ce_ay <= 1'b0; ce_250 <= 1'b0;
        if (!reset_n) begin cdiv <= 8'd0; q4 <= 2'd0; end
        else if (!pause) begin
            cdiv <= (cdiv == CDIV - 8'd1) ? 8'd0 : cdiv + 8'd1;
            if (cdiv == CDIV - 8'd1) begin ce_t <= 1'b1; q4 <= q4 + 2'd1; ce_250 <= &q4; end
            if (cdiv == HALF - 8'd1) ce_n <= 1'b1;
            ce_ay <= (cdiv == CDIV - 8'd1) || (cdiv == HALF - 8'd1);
        end
    end
    // XTAL2 3.12 MHz / 2 = 1.56 MHz, 40 kHz units
    localparam [31:0] SPM32 = CLK_HZ / 32'd40_000;
    reg [12:0] spa;
    reg        ce_sp;
    always @(posedge clk)
        if (!reset_n) begin spa <= 13'd0; ce_sp <= 1'b0; end
        else if (pause) ce_sp <= 1'b0;
        else if (spa >= SPM32[12:0] - 13'd39) begin spa <= spa + 13'd39 - SPM32[12:0]; ce_sp <= 1'b1; end
        else begin spa <= spa + 13'd39; ce_sp <= 1'b0; end

    //--------------------------------------------------------- CPUs ----------
    wire [15:0] ta = cpu_0_o.a, na = cpu_1_o.a;
    wire  [7:0] tdo = cpu_0_o.dout, ndo = cpu_1_o.dout;
    reg   [7:0] tdi, ndi, t_rom, t_ram, n_rom, n_ram;
    reg         t_irq, n_irq, t_nmi_n, n_nmi_n;
    assign cpu_0_i.reset_n = reset_n;  assign cpu_0_i.ce = ce_t;  assign cpu_0_i.irq_n = ~t_irq;
    assign cpu_0_i.nmi_n = t_nmi_n;    assign cpu_0_i.di = tdi;
    assign cpu_1_i.reset_n = reset_n & ~n1_off;  assign cpu_1_i.ce = ce_n;  assign cpu_1_i.irq_n = ~n_irq;
    assign cpu_1_i.nmi_n = n_nmi_n;    assign cpu_1_i.di = ndi;
    wire t_wr = ce_t & cpu_0_o.we, t_rd = ce_t & ~cpu_0_o.we;       // one clock, at the end of the bus cycle
    wire n_wr = ce_n & cpu_1_o.we, n_rd = ce_n & ~cpu_1_o.we;

    // One ROM and one RAM port, by turns: address one clock after the CPU moved, data three clocks later.
    // The RAM write lands at the end of the bus cycle, while the port still holds that CPU's address.
    reg [4:0] tp, np;
    reg       ram_n;
    reg [3:0] vec = 4'd0;
    always @(posedge clk) begin
        tp <= {tp[3:0], ce_t};  np <= {np[3:0], ce_n};
        if (tp[0]) begin rom_addr <= {1'b1, ta[12:0]}; ram_n <= 1'b0; end
        if (np[0]) begin rom_addr <= {1'b0, na[12:0]}; ram_n <= 1'b1; end
        if (tp[4]) begin t_rom <= rom_data; t_ram <= ram_o.a_q; end
        if (np[4]) begin n_rom <= rom_data; n_ram <= ram_o.a_q; end
        if (!reset_n) begin                                         // vectors ready before either CPU starts
            tp <= 5'd0; np <= 5'd0; vec <= vec + 4'd1;
            rom_addr <= vec[3] ? {1'b1, ta[12:0]} : {1'b0, na[12:0]};
            if (vec == 4'd7)  n_rom <= rom_data;
            if (vec == 4'd15) t_rom <= rom_data;
        end
    end
    wire t_ramw = tp[4] & cpu_0_o.we & (ta[15:13] == 3'd0);         // a / dout / we hold for the whole cycle
    wire n_ramw = np[4] & cpu_1_o.we & (na[15:14] == 2'd0);
    assign ram_i.a_addr = {3'd0, ram_n, ram_n ? na[9:0] : ta[9:0]};
    assign ram_i.a_din  = ram_n ? ndo : tdo;
    assign ram_i.a_we   = t_ramw | n_ramw;
    assign ram_i.b_addr = 14'd0;

    //--------------------------------------------------------- sound port ----
    reg  [7:0] code;
    reg        idle;
    wire       t_code = (ta[15:13] == 3'd5) && (ta[12:11] == 2'd1);
    wire       n_code = (na[15:14] == 2'd2);
    always @(posedge clk)
        if (!reset_n) begin code <= 8'hFF; idle <= 1'b1; t_irq <= 1'b0; n_irq <= 1'b0; end
        else begin
            if (t_rd && t_code) t_irq <= 1'b0;
            if (n_rd && n_code) n_irq <= 1'b0;
            if (cmd_stb) begin
                idle <= &cmd;
                if (~&cmd) begin
                    code <= cmd;
                    if (idle) begin t_irq <= 1'b1; n_irq <= 1'b1; end
                end
            end
        end

    //--------------------------------------------------------- T3 bus --------
    wire      drq;
    reg [7:0] ctl, ay_d, sp_d, rate;
    reg       ay_new, sp_wr;
    reg [2:0] ay_st;
    always @(*)
        case (ta[15:13])
            3'd0:    tdi = t_ram;
            3'd3:    tdi = {drq, 7'h7F};
            3'd5:    tdi = t_code ? code : 8'hFF;
            3'd7:    tdi = t_rom;
            default: tdi = 8'hFF;
        endcase
    always @(posedge clk) begin
        ay_new <= 1'b0; sp_wr <= 1'b0;  ay_st <= ctl[4:2];
        if (!reset_n) begin ctl <= 8'd0; ay_d <= 8'd0; sp_d <= 8'd0; rate <= 8'd0; end
        else if (t_wr)
            case (ta[15:13])
                3'd1: sp_d <= tdo;
                3'd2: begin
                    ctl   <= tdo;
                    sp_wr <= ~ctl[6] & tdo[6];
                end
                3'd4: begin ay_d <= tdo; ay_new <= 1'b1; end
                3'd5: if (ta[12:11] == 2'd0) rate <= tdo;
                default: ;
            endcase
    end
    // The AY bus is level controlled: while BDIR is high the chip follows the data latch, as address (BC1) or data.
    // One pulse per change does the same. Cobra Command keeps BDIR high and only moves BC1, so watching BDIR's
    // edge is not enough.
    wire ay_wr = ctl[2] & (ay_new | (ay_st != ctl[4:2])), ay_sel = ctl[3], ay_bc1 = ctl[4];

    // N1's NMI: the B000 select itself, so a read does it too (Us vs Them reads).
    always @(posedge clk)
        if (!reset_n) n_nmi_n <= 1'b1;
        else if (ce_t) n_nmi_n <= ~((ta[15:13] == 3'd5) && (ta[12:11] == 2'd2));

    // Tempo: 250 kHz / 256 (H5, K5) / (256 - rate) (N5, T5); NMI is the counter's carry gated by control bit 0.
    reg [7:0] pre, tcnt;
    always @(posedge clk)
        if (!reset_n) begin pre <= 8'd0; tcnt <= 8'd0; t_nmi_n <= 1'b1; end
        else begin
            if (ce_250) begin
                pre <= pre + 8'd1;
                if (&pre) tcnt <= (&tcnt) ? rate : tcnt + 8'd1;
            end
            t_nmi_n <= ~(ctl[0] & (&pre) & (&tcnt));
        end

    //--------------------------------------------------------- N1 bus --------
    reg [7:0] dac_v, dac_d;
    always @(*)
        case (na[15:14])
            2'd0:    ndi = n_ram;
            2'd2:    ndi = code;
            2'd3:    ndi = n_rom;
            default: ndi = 8'hFF;
        endcase
    always @(posedge clk)
        if (!reset_n) begin dac_v <= 8'd0; dac_d <= 8'd0; end
        else if (n_wr && na[15:14] == 2'd1) begin if (na[0]) dac_d <= ndo; else dac_v <= ndo; end

    //--------------------------------------------------------- AYs -----------
    reg [3:0] k4_a;
    always @(posedge clk) if (!reset_n) k4_a <= 4'd0; else if (ay_wr & ~ay_sel & ay_bc1) k4_a <= ay_d[3:0];
    assign ay_0_i.ce = ce_ay;  assign ay_0_i.bdir = ay_wr & ay_sel;  assign ay_0_i.bc1 = ay_wr & ay_sel & ay_bc1;
    assign ay_0_i.din = ay_d;  assign ay_0_i.ioa_in = 8'hFF;  assign ay_0_i.iob_in = 8'hFF;
    wire k4_w = ay_wr & ~ay_sel & ~ay_bc1;
    assign jt49_0_i.rst_n = reset_n;  assign jt49_0_i.ce = ce_ay;  assign jt49_0_i.addr = k4_a;
    assign jt49_0_i.cs_n = ~k4_w;  assign jt49_0_i.wr_n = ~k4_w;  assign jt49_0_i.din = ay_d;

    //--------------------------------------------------------- speech --------
    reg sp_rst_n;
    always @(posedge clk) sp_rst_n <= reset_n & ctl[7];
    wire signed [13:0] sp_out;
    sp0250 u_sp0250 (.clk(clk), .reset_n(sp_rst_n), .ce_3_12m(1'b0), .ce_rom_1_56m(ce_sp), .data_in(sp_d), .wr(sp_wr),
                     .drq(drq), .audio_out(sp_out), .audio_valid());

    //--------------------------------------------------------- mixer ---------
    // Every 4 us, one multiplier, by turns. 1 V at the board's output = 2560.
    // The shared AYs have a flattened volume curve: their 32 output values go back to the chip's 16 steps here.
    function [7:0] ay_lin(input [7:0] v);
        case (v)
            8'd20,  8'd22:  ay_lin = 8'd3;
            8'd24,  8'd26:  ay_lin = 8'd4;
            8'd29,  8'd31:  ay_lin = 8'd5;
            8'd34,  8'd37:  ay_lin = 8'd8;
            8'd41,  8'd45:  ay_lin = 8'd12;
            8'd49,  8'd53:  ay_lin = 8'd16;
            8'd58,  8'd63:  ay_lin = 8'd27;
            8'd69,  8'd75:  ay_lin = 8'd32;
            8'd82,  8'd90:  ay_lin = 8'd52;
            8'd98,  8'd107: ay_lin = 8'd75;
            8'd116, 8'd127: ay_lin = 8'd95;
            8'd139, 8'd151: ay_lin = 8'd126;
            8'd165, 8'd180: ay_lin = 8'd162;
            8'd196, 8'd214: ay_lin = 8'd205;
            8'd233, 8'd255: ay_lin = 8'd255;
            default:        ay_lin = 8'd0;
        endcase
    endfunction
    // Volts x 2560 per step, 4 fraction bits: 0.4 V swing x 33/10 x 10/6.8 (H4) or 10/4.7 (K4) / 255
    localparam [11:0] AY_H4 = 12'd312, AY_K4 = 12'd451;
    // 5 V x (volume x data / 65536) x 10/10; speech +-2.5 V x 10/1.2 / 64
    localparam [11:0] DAC_G = 12'd400, SP_G = 12'd833;
    // First-order sections, k = 65536 x (1 - exp(-4 us / RC)). Low pass: y += k (x - y); high pass out = x - y.
    localparam [11:0] K_LP_K4 = 12'd2570,   // R37 C5, R40 C6: 10K x 0.01u, 1592 Hz, twice
                      K_LP_SP = 12'd262,    // R26 C3: 10K x 0.1u, 159 Hz
                      K_HP_SP = 12'd218,    // C17 R15: 1u x 1.2K, 133 Hz
                      K_HP_K4 = 12'd56,     // C7  R13: 1u x 4.7K, 34 Hz
                      K_HP_H4 = 12'd39,     // C23 R14: 1u x 6.8K, 23 Hz
                      K_HP_DA = 12'd26;     // C13 R16: 1u x 10K, 16 Hz
    reg   [5:0] ms;                                         // {step, clock}
    reg         mrun;
    reg   [7:0] lv;
    reg   [9:0] sum_h, sum_k;
    reg  [15:0] dacp;
    reg signed [26:0] y [0:6];                              // 18.9
    reg signed [26:0] y_q, ma;
    reg signed [17:0] x;                                    // section input / its output for the next one
    reg signed [12:0] mb;
    reg signed [39:0] mp;
    reg signed [27:0] yn;
    reg signed [20:0] mix;
    wire signed [17:0] y_i = yn[26:9];
    wire signed [17:0] hpo = x - y_i;
    wire         [3:0] step = ms[5:2];
    reg          [2:0] yi;                                  // section of this step
    reg         [11:0] kk;
    reg                hp, neg, last;                       // high pass; inverted at the output; goes to the mix
    always @(*) begin
        yi = 3'd0; kk = 12'd0; hp = 1'b0; neg = 1'b0; last = 1'b0;
        case (step)
            4'd4:  begin yi = 3'd0; kk = K_HP_H4; hp = 1'b1; last = 1'b1; end
            4'd6:  begin yi = 3'd1; kk = K_LP_K4; end
            4'd7:  begin yi = 3'd2; kk = K_LP_K4; end
            4'd8:  begin yi = 3'd3; kk = K_HP_K4; hp = 1'b1; last = 1'b1; end
            4'd10: begin yi = 3'd4; kk = K_LP_SP; end
            4'd11: begin yi = 3'd5; kk = K_HP_SP; hp = 1'b1; last = 1'b1; neg = 1'b1; end
            4'd13: begin yi = 3'd6; kk = K_HP_DA; hp = 1'b1; last = 1'b1; neg = 1'b1; end
            default: ;
        endcase
    end
    wire is_gain = (step == 4'd3) || (step == 4'd5) || (step == 4'd9) || (step == 4'd12);
    integer i;
    always @(posedge clk) begin
        y_q <= y[yi];
        mp  <= ma * mb;
        if (!reset_n) begin
            mrun <= 1'b0; ms <= 6'd0; mix <= 21'sd0; audio <= 16'sd0;
            for (i = 0; i < 7; i = i + 1) y[i] <= 27'sd0;
        end else if (!mrun) begin
            if (ce_250) begin mrun <= 1'b1; ms <= 6'd0; mix <= 21'sd0; sum_h <= 10'd0; sum_k <= 10'd0; end
        end else begin
            ms <= ms + 6'd1;
            if (step < 4'd3) begin                          // three channels of each AY
                case (ms[1:0])
                    2'd0: lv <= ay_lin(step == 4'd0 ? ay_0_o.a : step == 4'd1 ? ay_0_o.b : ay_0_o.c);
                    2'd1: sum_h <= sum_h + {2'd0, lv};
                    2'd2: lv <= ay_lin(step == 4'd0 ? jt49_0_o.a : step == 4'd1 ? jt49_0_o.b : jt49_0_o.c);
                    2'd3: sum_k <= sum_k + {2'd0, lv};
                endcase
                dacp <= dac_v * dac_d;
            end else if (is_gain) begin
                case (ms[1:0])
                    2'd0: case (step)
                        4'd3:    begin ma <= {17'd0, sum_h}; mb <= {1'b0, AY_H4}; end
                        4'd5:    begin ma <= {17'd0, sum_k}; mb <= {1'b0, AY_K4}; end
                        4'd9:    begin ma <= {{20{sp_out[13]}}, sp_out[13:7]}; mb <= {1'b0, SP_G}; end
                        default: begin ma <= {11'd0, dacp};  mb <= {1'b0, DAC_G}; end
                    endcase
                    2'd3: x <= (step == 4'd9) ? mp[17:0] : (step == 4'd12) ? mp[28:11] : mp[21:4];
                    default: ;
                endcase
            end else if (step < 4'd14) begin                // filter section
                case (ms[1:0])
                    2'd0: ;                                 // y_q
                    2'd1: begin ma <= $signed({x, 9'd0}) - y_q; mb <= {1'b0, kk}; end
                    2'd2: ;                                 // mp
                    2'd3: begin
                        y[yi] <= yn[26:0];
                        x     <= hp ? hpo : y_i;
                        if (last) mix <= neg ? mix - {{3{hpo[17]}}, hpo} : mix + {{3{hpo[17]}}, hpo};
                    end
                endcase
            end else begin
                mrun  <= 1'b0;                              // the LM324 clips; so does this
                audio <= (mix > 21'sd32767) ? 16'sd32767 : (mix < -21'sd32768) ? -16'sd32768 : mix[15:0];
            end
        end
    end
    always @(*) yn = {y_q[26], y_q} + 28'(mp >>> 16);
endmodule

//============================================================================
// ff_sound.sv - Williams 16-8890 sound board (Freedom Fighter).
//
// 68B09E at 2 MHz that feeds samples into two FIFOs; timer outputs clock them to
// the DACs. The third channel and the speech chip are not fitted, and the program
// does not use them. The rear attenuators always get the front values, so only the
// front pair is mixed. A command (U34) drives FIRQ and an empty FIFO (U15) IRQ: Star
// Rider's program has its handlers there (E34E, E2D5), Freedom Fighter's only polls.
// Channel 1 plays on the right, channel 2 on the left (sheet 3).
//============================================================================
module ff_sound
#(
    parameter bit EXT_ROM = 1'b0            // U8, U9 and U10 are outside, on rom_addr
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic        star_rider,         // the rear speakers have their own level
    input  logic        ce_e, ce_q, ce_a,

    input  logic        dl_we,              // MRA offsets 0C000-1BFFF: U8, U9, U10, U11
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    output logic [15:0] rom_addr,           // EXT_ROM: {U8/U9/U10, A13:0}, data within 300 ns
    input  logic  [7:0] rom_data,

    input  logic  [7:0] cmd,
    input  logic        strobe,
    output logic        ack,

    output logic signed [15:0] left, right
);
    logic  [7:0] cpu_di, cpu_do, bus_do;
    logic [15:0] cpu_a, bus_a;
    logic        cpu_rnw, bus_rnw, bus_stb;
    logic        irqa_n, irqb_n, irq2a_n, irq2b_n;

    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is u6
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw),
        .BS(), .BA(), .nIRQ(irq2a_n & irq2b_n), .nFIRQ(irqa_n & irqb_n), .nNMI(1'b1),
        .AVMA(), .BUSY(), .LIC(),
        .nHALT(1'b1), .nRESET(~reset), .nDMABREQ(1'b1), .RegData()
    );

    always_ff @(posedge clk) begin
        bus_stb <= ce_a & ~reset;
        if (ce_a) begin
            bus_a   <= cpu_a;
            bus_do  <= cpu_do;
            bus_rnw <= cpu_rnw;
        end
    end

    //---------------------------------------------------------------- decode (U25, U42)
    wire       wr      = bus_stb & ~bus_rnw;
    wire       sel_io  = (bus_a[15:11] == 5'b11000);        // C000-C7FF in steps of 80
    wire [3:0] io      = bus_a[10:7];
    wire       sel_ptm = sel_io & (io == 4'h0);
    wire       sel_u34 = sel_io & (io == 4'h1);
    wire       sel_u15 = sel_io & (io == 4'hB);
    wire       sel_ram = (bus_a[15:11] == 5'b11010);        // D000-D7FF
    wire       sel_lo  = (bus_a[15:14] != 2'd3);
    wire       sel_hi  = (bus_a[15:13] == 3'd7);

    //---------------------------------------------------------------- memories
    logic [7:0] rom_q [0:2];
    logic [7:0] u11_q, ram_q;
    wire [18:0] dl_o = dl_addr - 19'h0C000;
    assign rom_addr = bus_a;
    genvar i;
    generate
        if (EXT_ROM) begin : u11_only
            assign rom_q[0] = rom_data;
            assign rom_q[1] = rom_data;
            assign rom_q[2] = rom_data;
        end else begin : all_roms
            for (i = 0; i < 3; i = i + 1) begin : rom
                ff_ram #(.AW(14)) u8_u9_u10
                (
                    .clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(rom_q[i]),
                    .b_addr(dl_o[13:0]), .b_we(dl_we & (dl_o[18:14] == 5'(i))), .b_din(dl_data), .b_q()
                );
            end
        end
    endgenerate
    ff_ram #(.AW(13)) u11
    (
        .clk, .a_addr(bus_a[12:0]), .a_we(1'b0), .a_din(8'd0), .a_q(u11_q),
        .b_addr(dl_o[12:0]), .b_we(dl_we & (dl_o[18:13] == 6'd7)), .b_din(dl_data), .b_q()
    );
    ff_ram #(.AW(11)) u12
    (
        .clk, .a_addr(bus_a[10:0]), .a_we(wr & sel_ram), .a_din(bus_do), .a_q(ram_q),
        .b_addr(11'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );

    //---------------------------------------------------------------- PIAs, timer, FIFOs
    logic [7:0] u34_q, u15_q, ptm_q, mask_o, mask_oe, dac1, dac2;
    logic       ack_o, ack_oe, flag1, flag2, ready1, ready2;
    logic [2:0] o;
    wire  [7:0] mask = mask_o | ~mask_oe;
    pia6821 u34
    (
        .clk, .reset, .ce(ce_e), .cs(sel_u34), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(u34_q),
        .pa_i(cmd), .pa_o(), .pa_oe(), .ca1(strobe), .ca2_i(1'b1), .ca2_o(ack_o), .ca2_oe(ack_oe),
        .pb_i(8'hFF), .pb_o(), .pb_oe(), .cb1(1'b1), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n, .irqb_n
    );
    assign ack = ack_o | ~ack_oe;

    wire [1:0] flags = {flag2, flag1} | mask[1:0];          // U26
    pia6821 u15
    (
        .clk, .reset, .ce(ce_e), .cs(sel_u15), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(u15_q),
        .pa_i({4'hF, 1'b1, 3'h7}), .pa_o(mask_o), .pa_oe(mask_oe), .ca1(&flags), .ca2_i(1'b1), .ca2_o(), .ca2_oe(),
        .pb_i({6'h3F, flags}), .pb_o(), .pb_oe(), .cb1(1'b1), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n(irq2a_n), .irqb_n(irq2b_n)
    );
    ptm6840 u14
    (
        .clk, .reset, .ce(ce_e), .cs(sel_ptm), .rnw(bus_rnw), .rs(bus_a[2:0]), .din(bus_do), .dout(ptm_q), .o(o)
    );
    // Writing a full FIFO would stretch E on the real board. The program never does it.
    fifo2812 u23 (.clk, .reset, .wr(wr & sel_io & (io == 4'hF)), .din(bus_do), .pd(o[0]), .q(dac1), .flag(flag1), .ready(ready1));
    fifo2812 u22 (.clk, .reset, .wr(wr & sel_io & (io == 4'hE)), .din(bus_do), .pd(o[1]), .q(dac2), .flag(flag2), .ready(ready2));
    /* verilator lint_on PINCONNECTEMPTY */

    always_comb begin
        if      (sel_lo)  cpu_di = rom_q[bus_a[15:14]];
        else if (sel_hi)  cpu_di = u11_q;
        else if (sel_ram) cpu_di = ram_q;
        else if (sel_ptm) cpu_di = ptm_q;
        else if (sel_u34) cpu_di = u34_q;
        else if (sel_u15) cpu_di = u15_q;
        else              cpu_di = 8'hFF;
    end

    //---------------------------------------------------------------- attenuators and output
    // EF1 C380 and ER1 C400: channel 1 front and rear; EF2 C480 and ER2 C500: channel 2
    logic [5:0] att1, att2, att1r, att2r;
    logic [7:0] g1, g2, g1r, g2r;
    always_ff @(posedge clk)
        if (reset) begin
            att1 <= 6'd0;  att2 <= 6'd0;  att1r <= 6'd0;  att2r <= 6'd0;
        end else if (wr & sel_io) begin
            if (io == 4'h7) att1 <= bus_do[5:0];
            if (io == 4'h9) att2 <= bus_do[5:0];
            if (io == 4'h8) att1r <= bus_do[5:0];
            if (io == 4'hA) att2r <= bus_do[5:0];
        end
    // Gain 255 = 3F. Node: 4.7K source, 39K + 39K bias, 5.8K load, and per 0 bit a pair of resistors.
    // Generated by tools/ff/attenuator.py
    function automatic logic [7:0] gain(input logic [5:0] a);
        case (a)
            6'h00: gain = 8'd13;
            6'h01: gain = 8'd14;
            6'h02: gain = 8'd14;
            6'h03: gain = 8'd14;
            6'h04: gain = 8'd14;
            6'h05: gain = 8'd14;
            6'h06: gain = 8'd14;
            6'h07: gain = 8'd15;
            6'h08: gain = 8'd15;
            6'h09: gain = 8'd15;
            6'h0A: gain = 8'd15;
            6'h0B: gain = 8'd16;
            6'h0C: gain = 8'd16;
            6'h0D: gain = 8'd16;
            6'h0E: gain = 8'd16;
            6'h0F: gain = 8'd17;
            6'h10: gain = 8'd18;
            6'h11: gain = 8'd18;
            6'h12: gain = 8'd18;
            6'h13: gain = 8'd18;
            6'h14: gain = 8'd19;
            6'h15: gain = 8'd19;
            6'h16: gain = 8'd20;
            6'h17: gain = 8'd20;
            6'h18: gain = 8'd21;
            6'h19: gain = 8'd21;
            6'h1A: gain = 8'd21;
            6'h1B: gain = 8'd22;
            6'h1C: gain = 8'd22;
            6'h1D: gain = 8'd23;
            6'h1E: gain = 8'd23;
            6'h1F: gain = 8'd24;
            6'h20: gain = 8'd27;
            6'h21: gain = 8'd28;
            6'h22: gain = 8'd29;
            6'h23: gain = 8'd30;
            6'h24: gain = 8'd31;
            6'h25: gain = 8'd31;
            6'h26: gain = 8'd32;
            6'h27: gain = 8'd33;
            6'h28: gain = 8'd35;
            6'h29: gain = 8'd36;
            6'h2A: gain = 8'd38;
            6'h2B: gain = 8'd39;
            6'h2C: gain = 8'd41;
            6'h2D: gain = 8'd42;
            6'h2E: gain = 8'd44;
            6'h2F: gain = 8'd46;
            6'h30: gain = 8'd54;
            6'h31: gain = 8'd56;
            6'h32: gain = 8'd59;
            6'h33: gain = 8'd63;
            6'h34: gain = 8'd68;
            6'h35: gain = 8'd72;
            6'h36: gain = 8'd77;
            6'h37: gain = 8'd83;
            6'h38: gain = 8'd96;
            6'h39: gain = 8'd105;
            6'h3A: gain = 8'd116;
            6'h3B: gain = 8'd129;
            6'h3C: gain = 8'd151;
            6'h3D: gain = 8'd175;
            6'h3E: gain = 8'd207;
            default: gain = 8'd255;
        endcase
    endfunction
    logic [8:0] m1, m2;                     // front + rear
    logic signed [15:0] raw_l, raw_r;
    always_ff @(posedge clk) begin
        g1    <= gain(att1);
        g2    <= gain(att2);
        g1r   <= gain(star_rider ? att1r : att1);
        g2r   <= gain(star_rider ? att2r : att2);
        m1    <= 9'(g1) + 9'(g1r);
        m2    <= 9'(g2) + 9'(g2r);
        raw_r <= $signed({~dac1[7], dac1[6:0]}) * $signed({1'b0, m1[8:1]});
        raw_l <= $signed({~dac2[7], dac2[6:0]}) * $signed({1'b0, m2[8:1]});
    end

    // The amplifier is coupled through capacitors: a DAC that rests at 0 is silence, not full negative level, which would
    // clip the disc's sound in the mixer. High-pass at 19 Hz (2 MHz / 2^14 / 2 pi).
    ff_dc_block dc_l (.clk, .reset, .ce(ce_e), .x(raw_l), .y(left));
    ff_dc_block dc_r (.clk, .reset, .ce(ce_e), .x(raw_r), .y(right));
endmodule

module ff_dc_block
(
    input  logic               clk, reset, ce,
    input  logic signed [15:0] x,
    output logic signed [15:0] y
);
    logic signed [29:0] mean;               // 14 bits after the point
    wire  signed [16:0] d = 17'(x) - 17'(mean >>> 14);
    always_ff @(posedge clk)
        if (reset) begin
            mean <= -(30'sd32640 <<< 14);  y <= 16'sd0;     // the DACs start at 0
        end else if (ce) begin
            mean <= mean + 30'(d);
            y    <= (d > 17'sd32767) ? 16'sd32767 : (d < -17'sd32768) ? -16'sd32768 : d[15:0];
        end
endmodule

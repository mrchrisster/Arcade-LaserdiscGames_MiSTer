//============================================================================
// ld_pif.sv - processor interface (PIF) board, for either game.
//
// Star Rider: Williams 16-8887. 6809E at 1 MHz, 2K RAM, 4K ROM U3, a 6821 between the
// VGG board and the player, and an interrupt from the 4 ms signal. Schematic page 23.
// Freedom Fighter: its own board. 68A09E at 1 MHz, 2K RAM, 16K ROM U3 with swapped data
// lines (outside, on rom_addr), the 6821 only for the link, no interrupts, and the
// parallel port of the 22VP931. Source: docs/netlist/pif.net.
//============================================================================
module ld_pif
(
    input  logic        clk,
    input  logic        reset,
    input  logic        star_rider,
    input  logic        ce_e,
    input  logic        ce_q,
    input  logic        ce_a,

    input  logic        dl_we,              // ROM at MRA 08000-08FFF
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    output logic [13:0] rom_addr,           // Freedom Fighter's U3, data half a microsecond later
    input  logic  [7:0] rom_data,

    // VGG board
    input  logic  [7:0] link_i,
    output logic  [7:0] link_o, link_oe,
    input  logic        hand1,
    output logic        hand2,
    input  logic        clk_4ms,
    input  logic        field,

    // player's 26-pin connector
    output logic        jump_n,             // JMP TRIG
    output logic        scan_c,             // direction, 1 = forward
    output logic        jump_ctl,           // JMP TRIG & SCAN C CONTROL, 0 = this board has them
    output logic        remote_ctl,         // CONTROL REMOTE CONTROL, 0 = this board has the remote line
    output logic        remote,             // REMOTE CONTROL, the serial commands
    input  logic        standby,
    input  logic        squelch_n,
    input  logic        vref_n,
    output logic  [7:0] status,             // for tests: the program's status byte
    output logic  [7:0] note,               // and the last fault it noted at 0100-01FE
    // For the read-ahead only: the jumps the program has planned for the end of this turn (0A), and their direction (0D);
    // none if the player is to keep control (0D bit 2)
    output logic  [2:0] plan,
    output logic        plan_fwd,

    // 22VP931
    output logic  [7:0] vp_do,
    output logic        vp_wr,              // one clk: vp_do is valid
    input  logic  [7:0] vp_di,
    output logic        vp_rd,              // one clk: the CPU has taken vp_di
    input  logic        vp_dav,             // high: a byte for the CPU is waiting
    input  logic        vp_dak,             // high: the player can take a byte
    output logic [15:0] next_frame          // copy of RAM 000C/000D: the disc frame Freedom Fighter's program wants next
);
    logic  [7:0] cpu_di, cpu_do, bus_do;
    logic [15:0] cpu_a, bus_a;
    logic        cpu_rnw, bus_rnw, bus_stb, firq_n, nmi_n, irq_n, irq_on, ms_q;

    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is u4
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw),
        .BS(), .BA(), .nIRQ(irq_n), .nFIRQ(firq_n | ~star_rider), .nNMI(nmi_n | ~star_rider),
        .AVMA(), .BUSY(), .LIC(),
        .nHALT(1'b1), .nRESET(~reset), .nDMABREQ(1'b1), .RegData()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_ff @(posedge clk) begin
        bus_stb <= ce_a & ~reset;
        if (ce_a) begin
            bus_a   <= cpu_a;
            bus_do  <= cpu_do;
            bus_rnw <= cpu_rnw;
        end
    end

    // 8K blocks: U9 (Star Rider), U11 (Freedom Fighter)
    wire sel_ram = (bus_a[15:13] == 3'd0);
    wire sel_con = (bus_a[15:13] == 3'd1) &  star_rider;    // CONTROL: D0 allows the interrupt
    wire sel_ack = (bus_a[15:13] == 3'd2) &  star_rider;    // ENABLE: takes it back
    wire sel_dav = (bus_a[15:13] == 3'd1) & ~star_rider;
    wire sel_vp  = (bus_a[15:13] == 3'd3) & ~star_rider;
    wire sel_pia = (bus_a[15:13] == 3'd4);
    wire sel_rom = (bus_a[15:14] == 2'd3) & (bus_a[13] | ~star_rider);
    assign rom_addr = bus_a[13:0];

    // U6. A reset leaves it alone on the board; here it starts idle.
    always_ff @(posedge clk) begin
        ms_q <= clk_4ms;
        if (reset) begin
            irq_on <= 1'b0;  irq_n <= 1'b1;
        end else begin
            if (bus_stb & sel_con) irq_on <= bus_do[0];
            if (bus_stb & sel_ack) irq_n <= 1'b1;
            else if (clk_4ms & ~ms_q) irq_n <= ~irq_on;
        end
    end

    logic [2:0] plan_n;
    logic       plan_off;
    assign plan = plan_off ? 3'd0 : plan_n;
    always_ff @(posedge clk)
        if (reset) begin
            next_frame <= 16'd0;
            status <= 8'd0;  note <= 8'd0;  plan_n <= 3'd0;  plan_fwd <= 1'b0;  plan_off <= 1'b1;
        end else if (bus_stb & ~bus_rnw) begin
            if (sel_ram && bus_a[10:0] == 11'h00C) next_frame[15:8] <= bus_do;
            if (sel_ram && bus_a[10:0] == 11'h00D) next_frame[7:0]  <= bus_do;
            if (bus_a == 16'h000A) plan_n <= bus_do[2:0];
            if (bus_a == 16'h000D) begin plan_fwd <= bus_do[1];  plan_off <= bus_do[2]; end
            if (bus_a == 16'h0000) status <= bus_do;
            // 84, 89, 8E and 93 are normal events
            if (bus_a[15:8] == 8'h01 && bus_a[7:0] != 8'hFF && bus_do[7:5] == 3'b100 && bus_do != 8'h84 && bus_do != 8'h89 && bus_do != 8'h8E && bus_do != 8'h93) note <= bus_do;
        end

    logic [7:0] ram_q, rom_q, pia_q, pb_o, pb_oe;
    logic       hand2_o, hand2_oe;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(11)) u2
    (
        .clk, .a_addr(bus_a[10:0]), .a_we(bus_stb & ~bus_rnw & sel_ram), .a_din(bus_do), .a_q(ram_q),
        .b_addr(11'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    ff_ram #(.AW(12)) u3
    (
        .clk, .a_addr(bus_a[11:0]), .a_we(1'b0), .a_din(8'd0), .a_q(rom_q),
        .b_addr(dl_addr[11:0]), .b_we(dl_we & (dl_addr[18:12] == 7'h08)), .b_din(dl_data), .b_q()
    );
    // PB6 is FIELD through an inverter, PB7 the player's VREF through another
    pia6821 u1
    (
        .clk, .reset, .ce(ce_e), .cs(sel_pia), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(pia_q),
        .pa_i(link_i), .pa_o(link_o), .pa_oe(link_oe), .ca1(hand1), .ca2_i(1'b1), .ca2_o(hand2_o), .ca2_oe(hand2_oe),
        .pb_i(star_rider ? {~vref_n, ~field, standby, pb_o[4:0] | ~pb_oe[4:0]} : 8'hFF), .pb_o(pb_o), .pb_oe(pb_oe), .cb1(squelch_n | ~star_rider), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n(firq_n), .irqb_n(nmi_n)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign hand2 = hand2_o | ~hand2_oe;         // R2 pulls it up
    assign {remote, remote_ctl, jump_ctl, scan_c, jump_n} = pb_o[4:0] | ~pb_oe[4:0];

    // Freedom Fighter's U7: write strobe W & Q, so data ends at Q falling; read strobe R & E ends at E falling
    assign vp_do = bus_do;
    assign vp_wr = ce_q & sel_vp & ~bus_rnw & ~reset;
    assign vp_rd = ce_e & sel_vp &  bus_rnw & ~reset;
    wire [7:0] ext_q = {rom_data[5], rom_data[1], rom_data[2], rom_data[3], rom_data[4], rom_data[0], rom_data[6], rom_data[7]};

    always_comb begin
        if      (sel_rom) cpu_di = star_rider ? rom_q : ext_q;
        else if (sel_ram) cpu_di = ram_q;
        else if (sel_dav) cpu_di = {vp_dak, vp_dav, 6'h3F};
        else if (sel_vp)  cpu_di = vp_di;
        else if (sel_pia) cpu_di = pia_q;
        else              cpu_di = 8'hFF;
    end
endmodule

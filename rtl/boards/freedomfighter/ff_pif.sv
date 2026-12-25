//============================================================================
// ff_pif.sv - Freedom Fighter player interface (PIF) board.
//
// 68A09E at 1 MHz, 2K RAM, ROM U3 with swapped data lines, 6821 link to the
// main CPU and the parallel port of the 22VP931. Source: docs/netlist/pif.net.
//
// Bus cycle as in ff_cpu_board: ce_a latches address and data, memories write
// one clk later, reads are sampled at ce_e.
//============================================================================
module ff_pif
(
    input  logic        clk,
    input  logic        reset,
    input  logic        ce_e,
    input  logic        ce_q,
    input  logic        ce_a,

    // ROM download, MRA offsets 08000-0BFFF
    input  logic        dl_we,
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    // link to the VGG board: PIF PA to VGG PB, HAND1 from VGG CB2, HAND2 to VGG CB1
    input  logic  [7:0] link_i,
    output logic  [7:0] link_o,
    output logic  [7:0] link_oe,
    input  logic        hand1,
    output logic        hand2,

    // 22VP931
    output logic  [7:0] vp_do,
    output logic        vp_wr,          // one clk: vp_do is valid
    input  logic  [7:0] vp_di,
    output logic        vp_rd,          // one clk: the CPU has taken vp_di
    input  logic        vp_dav,         // high: a byte for the CPU is waiting
    input  logic        vp_dak,         // high: the player can take a byte

    output logic [15:0] next_frame      // copy of RAM 000C/000D: the disc frame this program wants next
);
    logic  [7:0] cpu_di, cpu_do, bus_do;
    logic [15:0] cpu_a, bus_a;
    logic        cpu_rnw, bus_rnw, bus_stb;

    // All interrupt lines are pulled up and unused.
    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is u4
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw),
        .BS(), .BA(), .nIRQ(1'b1), .nFIRQ(1'b1), .nNMI(1'b1),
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

    // U11: 8K blocks
    wire sel_ram  = (bus_a[15:13] == 3'd0);
    wire sel_dav  = (bus_a[15:13] == 3'd1);
    wire sel_vp   = (bus_a[15:13] == 3'd3);
    wire sel_pia  = (bus_a[15:13] == 3'd4);
    wire sel_rom  = (bus_a[15:14] == 2'd3);

    always_ff @(posedge clk)
        if (reset) next_frame <= 16'd0;
        else if (bus_stb & ~bus_rnw & sel_ram & (bus_a[10:1] == 10'h006)) begin
            if (bus_a[0]) next_frame[7:0] <= bus_do; else next_frame[15:8] <= bus_do;
        end

    logic [7:0] ram_q, rom_q, pia_q;
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(11)) u2
    (
        .clk, .a_addr(bus_a[10:0]), .a_we(bus_stb & ~bus_rnw & sel_ram), .a_din(bus_do), .a_q(ram_q),
        .b_addr(11'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    ff_ram #(.AW(14)) u3
    (
        .clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(rom_q),
        .b_addr(dl_addr[13:0]), .b_we(dl_we & (dl_addr[18:14] == 5'd2)), .b_din(dl_data), .b_q()
    );
    logic hand2_o, hand2_oe;
    pia6821 u1
    (
        .clk, .reset, .ce(ce_e), .cs(sel_pia), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(pia_q),
        .pa_i(link_i), .pa_o(link_o), .pa_oe(link_oe), .ca1(hand1), .ca2_i(1'b1), .ca2_o(hand2_o), .ca2_oe(hand2_oe),
        .pb_i(8'hFF), .pb_o(), .pb_oe(), .cb1(1'b1), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n(), .irqb_n()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign hand2 = hand2_o | ~hand2_oe;     // R2 pulls it up

    // U7: write strobe W & Q, so data ends at Q falling; read strobe R & E ends at E falling
    assign vp_do = bus_do;
    assign vp_wr = ce_q & sel_vp & ~bus_rnw & ~reset;
    assign vp_rd = ce_e & sel_vp &  bus_rnw & ~reset;

    always_comb begin
        if      (sel_rom) cpu_di = {rom_q[5], rom_q[1], rom_q[2], rom_q[3], rom_q[4], rom_q[0], rom_q[6], rom_q[7]};
        else if (sel_ram) cpu_di = ram_q;
        else if (sel_dav) cpu_di = {vp_dak, vp_dav, 6'h3F};
        else if (sel_vp)  cpu_di = vp_di;
        else if (sel_pia) cpu_di = pia_q;
        else              cpu_di = 8'hFF;
    end
endmodule

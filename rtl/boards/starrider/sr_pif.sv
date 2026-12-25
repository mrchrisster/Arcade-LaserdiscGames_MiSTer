//============================================================================
// sr_pif.sv - Williams 16-8887 processor interface (PIF) board of Star Rider.
//
// 6809E at 1 MHz, 2K RAM, 4K ROM U3, a 6821 between the VGG board and the player,
// and an interrupt from the 4 ms signal. Schematic page 23.
//============================================================================
module sr_pif
(
    input  logic        clk,
    input  logic        reset,
    input  logic        ce_e,
    input  logic        ce_q,
    input  logic        ce_a,

    input  logic        dl_we,              // ROM at MRA 08000-08FFF
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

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
    output logic        plan_fwd
);
    logic  [7:0] cpu_di, cpu_do, bus_do;
    logic [15:0] cpu_a, bus_a;
    logic        cpu_rnw, bus_rnw, bus_stb, firq_n, nmi_n, irq_n, irq_on, ms_q;

    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is u4
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw),
        .BS(), .BA(), .nIRQ(irq_n), .nFIRQ(firq_n), .nNMI(nmi_n),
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

    // U9: 8K blocks
    wire sel_ram = (bus_a[15:13] == 3'd0);
    wire sel_con = (bus_a[15:13] == 3'd1);      // CONTROL: D0 allows the interrupt
    wire sel_ack = (bus_a[15:13] == 3'd2);      // ENABLE: takes it back
    wire sel_pia = (bus_a[15:13] == 3'd4);
    wire sel_rom = (bus_a[15:13] == 3'd7);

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
            status <= 8'd0;  note <= 8'd0;  plan_n <= 3'd0;  plan_fwd <= 1'b0;  plan_off <= 1'b1;
        end else if (bus_stb & ~bus_rnw) begin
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
        .pb_i({~vref_n, ~field, standby, pb_o[4:0] | ~pb_oe[4:0]}), .pb_o(pb_o), .pb_oe(pb_oe), .cb1(squelch_n), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n(firq_n), .irqb_n(nmi_n)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign hand2 = hand2_o | ~hand2_oe;         // R2 pulls it up
    assign {remote, remote_ctl, jump_ctl, scan_c, jump_n} = pb_o[4:0] | ~pb_oe[4:0];

    always_comb begin
        if      (sel_rom) cpu_di = rom_q;
        else if (sel_ram) cpu_di = ram_q;
        else if (sel_pia) cpu_di = pia_q;
        else              cpu_di = 8'hFF;
    end
endmodule

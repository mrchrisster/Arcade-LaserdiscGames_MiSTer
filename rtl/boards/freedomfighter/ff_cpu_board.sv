//============================================================================
// ff_cpu_board.sv - Williams 16-8884 CPU board. As fitted for Freedom Fighter, or with
// EXT_ROM = 1 for Star Rider: then U8, U26, U45 (page 0) and U15 (page 4) are outside.
//
// MC6809E, ROMs U8 and U52, work RAM, 4-bit NVRAM, page latch, LED, watchdog
// and two PIAs. The VGG board hangs on the bus_* port. See ARCHITECTURE.md 3.
//
// Bus cycle: ce_a (Q rises) latches the CPU's address and data. One clk later
// bus_stb marks the cycle; memories write there. Read data must be stable at
// ce_e (E falls), when the CPU samples it and the PIAs act.
//============================================================================
module ff_cpu_board
#(
    parameter bit EXT_ROM = 1'b0
)
(
    input  logic        clk,
    input  logic        reset,
    input  logic        ce_e,
    input  logic        ce_q,
    input  logic        ce_a,

    // ROM download, MRA offsets 00000-05FFF
    input  logic        dl_we,
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    // banked ROMs outside: bus_a and page select, data half a microsecond later
    input  logic  [7:0] prg_data,

    // bus to the VGG board
    output logic [15:0] bus_a,
    output logic  [7:0] bus_do,
    output logic        bus_rnw,
    output logic        bus_stb,
    output logic  [3:0] page,
    input  logic  [7:0] vgg_di,
    input  logic        vgg_irq_n,
    input  logic        vgg_firq_n,
    input  logic        end_screen_n,
    input  logic        clk_4ms,

    // switches, at PIA level (see ARCHITECTURE.md 3.2)
    input  logic  [7:0] sw_coin,        // PIA1 PA
    input  logic  [7:0] sw_x,           // PIA2 PA
    input  logic  [7:0] sw_y,           // PIA2 PB
    input  logic        mem_protect,    // coin door closed: first quarter of the NVRAM is read-only

    // sound board
    output logic  [7:0] snd_data,
    output logic        snd_strobe,
    input  logic        snd_ack,
    output logic        snd_reset,

    input  logic        wd_enable,
    output logic        wd_reset,
    output logic  [7:0] led,

    // NVRAM save and load
    input  logic  [9:0] nv_addr,
    input  logic        nv_we,
    input  logic  [3:0] nv_din,
    output logic  [3:0] nv_q,
    output logic        nv_written      // pulse: the game wrote the NVRAM
);
    wire rst = reset | wd_reset;

    //---------------------------------------------------------------- CPU
    logic  [7:0] cpu_di, cpu_do;
    logic [15:0] cpu_a;
    logic        cpu_rnw, irq_n;

    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is u46
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(cpu_di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw),
        .BS(), .BA(), .nIRQ(irq_n), .nFIRQ(vgg_firq_n), .nNMI(1'b1),
        .AVMA(), .BUSY(), .LIC(),
        .nHALT(1'b1), .nRESET(~rst), .nDMABREQ(1'b1), .RegData()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_ff @(posedge clk) begin
        bus_stb <= ce_a & ~rst;
        if (ce_a) begin
            bus_a   <= cpu_a;
            bus_do  <= cpu_do;
            bus_rnw <= cpu_rnw;
        end
    end

    //---------------------------------------------------------------- decode
    wire wr       = bus_stb & ~bus_rnw;
    wire sel_bank = (bus_a[15:13] <= 3'd4);             // 0000-9FFF
    wire sel_ramA = (bus_a[15:13] == 3'd5);             // A000-BFFF
    wire sel_c8   = (bus_a[15:11] == 5'b11001);         // C800-CFFF
    wire sel_nv   = sel_c8 & bus_a[10];                 // CC00-CFFF
    wire sel_misc = sel_c8 & (bus_a[10:9] == 2'b00);    // C800-C9FF
    wire sel_page = sel_misc & (bus_a[8:7] == 2'd0);
    wire sel_led  = sel_misc & (bus_a[8:7] == 2'd1);
    wire sel_wd   = sel_misc & (bus_a[8:7] == 2'd2);
    wire sel_pia1 = sel_misc & (bus_a[8:7] == 2'd3) & ~bus_a[3] & ~bus_a[2];
    wire sel_pia2 = sel_misc & (bus_a[8:7] == 2'd3) & ~bus_a[3] &  bus_a[2];
    wire sel_ramD = (bus_a[15:11] == 5'b11010);         // D000-D7FF
    wire sel_rom  = (bus_a[15:13] == 3'd7);             // E000-FFFF
    wire sel_u8   = sel_bank & (page[2:0] == 3'd0) & (bus_a[15:14] == 2'd0);
    wire sel_prg  = EXT_ROM & sel_bank & (page[1:0] == 2'd0);
    wire sel_vgg  = (sel_bank & (page[1:0] != 2'd0))    // C000-C7FF, CA00-CBFF and VGG pages
                  | (bus_a[15:11] == 5'b11000) | (sel_c8 & (bus_a[10:9] == 2'b01));

    //---------------------------------------------------------------- memories
    logic [7:0] u8_q, u52_q, ramA_q, ramD_q;
    logic [3:0] nv_cpu_q;
    wire        nv_wr = wr & sel_nv & ~(mem_protect & (bus_a[9:8] == 2'd0));

    /* verilator lint_off PINCONNECTEMPTY */
    generate if (!EXT_ROM) begin : rom_u8
        ff_ram #(.AW(14)) u8
        (
            .clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(u8_q),
            .b_addr(dl_addr[13:0]), .b_we(dl_we & (dl_addr[18:14] == 5'd0)), .b_din(dl_data), .b_q()
        );
    end else begin : no_u8
        assign u8_q = 8'hFF;
    end endgenerate
    ff_ram #(.AW(13)) u52
    (
        .clk, .a_addr(bus_a[12:0]), .a_we(1'b0), .a_din(8'd0), .a_q(u52_q),
        .b_addr(dl_addr[12:0]), .b_we(dl_we & (dl_addr[18:13] == 6'd2)), .b_din(dl_data), .b_q()
    );
    ff_ram #(.AW(13)) u51_u44_u36_u25
    (
        .clk, .a_addr(bus_a[12:0]), .a_we(wr & sel_ramA), .a_din(bus_do), .a_q(ramA_q),
        .b_addr(13'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    ff_ram #(.AW(11)) u14
    (
        .clk, .a_addr(bus_a[10:0]), .a_we(wr & sel_ramD), .a_din(bus_do), .a_q(ramD_q),
        .b_addr(11'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    ff_ram #(.AW(10), .DW(4)) u9
    (
        .clk, .a_addr(bus_a[9:0]), .a_we(nv_wr), .a_din(bus_do[3:0]), .a_q(nv_cpu_q),
        .b_addr(nv_addr), .b_we(nv_we), .b_din(nv_din), .b_q(nv_q)
    );

    //---------------------------------------------------------------- latches and watchdog
    logic [3:0] wd_cnt;
    logic       es_q;
    assign wd_reset = wd_cnt[3] & wd_enable;

    always_ff @(posedge clk) begin
        nv_written <= nv_wr;
        es_q       <= end_screen_n;
        if (rst) begin
            page   <= 4'd0;
            led    <= 8'd0;
            wd_cnt <= 4'd0;
        end else begin
            if (wr & sel_page) page <= bus_do[3:0];
            if (wr & sel_led)  led  <= bus_do;
            if (wr & sel_wd & ((bus_do & 8'h3E) == 8'h14)) wd_cnt <= 4'd0;
            else if (end_screen_n & ~es_q)                 wd_cnt <= wd_cnt + 4'd1;
        end
    end

    //---------------------------------------------------------------- PIAs
    logic [7:0] pia1_q, pia2_q;
    logic       irq1a_n, irq1b_n;

    /* verilator lint_off PINCONNECTEMPTY */
    pia6821 u10
    (
        .clk, .reset(rst), .ce(ce_e), .cs(sel_pia1), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(pia1_q),
        .pa_i(sw_coin), .pa_o(), .pa_oe(), .ca1(end_screen_n), .ca2_i(clk_4ms), .ca2_o(), .ca2_oe(),
        .pb_i(8'hFF), .pb_o(snd_data), .pb_oe(), .cb1(snd_ack), .cb2_i(1'b1), .cb2_o(snd_strobe), .cb2_oe(),
        .irqa_n(irq1a_n), .irqb_n(irq1b_n)
    );
    logic snd_rst_o, snd_rst_oe;
    pia6821 u20
    (
        .clk, .reset(rst), .ce(ce_e), .cs(sel_pia2), .rnw(bus_rnw), .rs(bus_a[1:0]), .din(bus_do), .dout(pia2_q),
        .pa_i(sw_x), .pa_o(), .pa_oe(), .ca1(1'b0), .ca2_i(1'b1), .ca2_o(snd_rst_o), .ca2_oe(snd_rst_oe),
        .pb_i(sw_y), .pb_o(), .pb_oe(), .cb1(1'b0), .cb2_i(1'b1), .cb2_o(), .cb2_oe(),
        .irqa_n(), .irqb_n()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    assign snd_reset = rst | snd_rst_o | ~snd_rst_oe;   // U4: an undriven CA2 floats high
    assign irq_n     = irq1a_n & irq1b_n & vgg_irq_n;

    //---------------------------------------------------------------- read mux
    always_comb begin
        if      (sel_rom)  cpu_di = u52_q;
        else if (sel_ramA) cpu_di = ramA_q;
        else if (sel_prg)  cpu_di = prg_data;
        else if (sel_u8)   cpu_di = u8_q;
        else if (sel_ramD) cpu_di = ramD_q;
        else if (sel_nv)   cpu_di = {4'hF, nv_cpu_q};
        else if (sel_pia1) cpu_di = pia1_q;
        else if (sel_pia2) cpu_di = pia2_q;
        else if (sel_vgg)  cpu_di = vgg_di;
        else               cpu_di = 8'hFF;              // empty sockets
    end
endmodule

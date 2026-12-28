//============================================================================
// fx_main.sv - Firefox main PCB without its sound half (SP-253 sheets 5A to 7B):
// 68B09E, RAM, program and table ROMs, NOVRAM, switches, ADC, watchdog, the port to
// the 22VP931 and the two sound latches' main side. Graphics PCB: cs_*, bus_*.
//============================================================================
module fx_main
#(
    parameter int WD_SHIFT = 0              // simulation only: watchdog and reset shorter by this power of 2
)
(
    input  logic        clk,
    input  logic        reset,              // power-up
    input  logic        ce_e, ce_q, ce_a,   // E falls, Q falls, Q rises

    input  logic        dl_we,              // ROM image, see docs/Firefox.md
    input  logic [18:0] dl_addr,
    input  logic  [7:0] dl_data,

    // graphics PCB
    output logic [15:0] bus_a,
    output logic  [7:0] bus_do,
    output logic        bus_wr,             // one clk: write
    output logic        cs_pf, cs_mo,
    input  logic  [7:0] gfx_di,
    input  logic        irq_n,              // falling edge
    input  logic        vblank,
    output logic        lock_n,

    // cabinet: all active low, as the inputs are read
    input  logic  [7:0] rdin0, opt0, opt1,
    input  logic        coin_l, coin_r, coin_aux,
    input  logic  [7:0] pitch, roll,        // 0-5 V
    output logic  [3:0] led,                // high = lit
    output logic  [1:0] coin_cnt,

    // player
    output logic  [7:0] dsk_do,
    output logic        dsk_wr,             // one clk
    output logic        dsk_rd,             // one clk
    output logic        dsk_reset,
    input  logic  [7:0] dsk_di,
    input  logic        dsk_dav,            // a byte is waiting
    input  logic        dsk_full,           // the last byte was not taken yet
    output logic        sw_dskl, sw_dskr,   // disc sound on

    // sound half
    output logic        snd_reset,
    output logic        snd_wr,             // one clk: bus_do to the sound latch
    input  logic  [7:0] snd_di,             // the sound CPU's answer
    output logic        snd_rd,             // one clk: answer read
    input  logic        mainflag, soundflag,

    input  logic  [7:0] nv_addr,
    input  logic        nv_we,
    input  logic  [7:0] nv_din,
    output logic  [7:0] nv_q,
    output logic        nv_stored
);
    //---------------------------------------------------------------- CPU
    logic        rst;                       // 2F
    logic  [7:0] di, cpu_do;
    logic [15:0] cpu_a;
    logic        cpu_rnw, irq, firq, stb;
    /* verilator lint_off PINCONNECTEMPTY */
    mc6809is cpu
    (
        .CLK(clk), .fallE_en(ce_e), .fallQ_en(ce_q),
        .D(di), .DOut(cpu_do), .ADDR(cpu_a), .RnW(cpu_rnw), .BS(), .BA(), .nIRQ(~irq), .nFIRQ(~firq), .nNMI(1'b1),
        .AVMA(), .BUSY(), .LIC(), .nHALT(1'b1), .nRESET(~rst), .nDMABREQ(1'b1), .RegData()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ce_a latches the cycle; stb one clk later is the write strobe; act marks the cycle until E falls
    logic rnw, act;
    always_ff @(posedge clk) begin
        stb <= ce_a & ~rst;
        if (ce_a) begin
            bus_a <= cpu_a;  bus_do <= cpu_do;  rnw <= cpu_rnw;
        end
        if (rst | ce_e)  act <= 1'b0;
        else if (ce_a)   act <= 1'b1;
    end
    assign bus_wr = stb & ~rnw;
    wire   rd_end = ce_e & act & rnw;

    //---------------------------------------------------------------- decode (sheet 5B)
    wire       sel_ram = (bus_a[15:12] == 4'h0);
    assign     cs_pf   = act & (bus_a[15:12] == 4'h1);
    assign     cs_mo   = act & (bus_a[15:12] == 4'h2);
    wire       sel_tab = (bus_a[15:12] == 4'h3);
    wire       sel_io  = (bus_a[15:10] == 6'b010000);
    wire       sel_nv  = sel_io & (bus_a[9:8] == 2'd0);
    wire       sel_in  = sel_io & (bus_a[9:8] == 2'd1);
    wire       out     = bus_wr & sel_io & (bus_a[9:8] == 2'd2);
    wire [3:0] on      = {bus_a[7], bus_a[5:3]};
    wire       rstirq  = out & (on == 4'd0);
    wire       rstfirq = out & (on == 4'd1);
    wire       wdclr   = out & (on == 4'd2);
    wire       dskread = out & (on == 4'd3);
    wire       adcst   = out & (on == 4'd4);
    wire       amuck   = out & (on == 4'd6);
    wire       lat0    = out & (on == 4'd8);
    wire       lat1    = out & (on == 4'd9);
    wire       wrtreg  = out & (on == 4'd10);
    wire       wrsound = out & (on == 4'd11);
    wire       dsklat  = out & (on == 4'd12);

    //---------------------------------------------------------------- memories
    logic [7:0] ram_q, p8_q, p7_q, p6_q, t0_q, t4_q, t5_q, nvram_q;
    logic [4:0] tab;                        // 3:2 of WRTREG are the chip select's low bits
    /* verilator lint_off PINCONNECTEMPTY */
    ff_ram #(.AW(12)) ram
    (
        .clk, .a_addr(bus_a[11:0]), .a_we(bus_wr & sel_ram), .a_din(bus_do), .a_q(ram_q),
        .b_addr(12'd0), .b_we(1'b0), .b_din(8'd0), .b_q()
    );
    // image 00000: 8B/C, 04000: 7B/C, 08000: 6B/C, 0C000: T0 (8A), 10000: T4 (4A), 14000: T5 (3A, 8 KB)
    ff_ram #(.AW(14)) r8bc (.clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(p8_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd0), .b_din(dl_data), .b_q());
    ff_ram #(.AW(14)) r7bc (.clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(p7_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd1), .b_din(dl_data), .b_q());
    ff_ram #(.AW(14)) r6bc (.clk, .a_addr(bus_a[13:0]), .a_we(1'b0), .a_din(8'd0), .a_q(p6_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd2), .b_din(dl_data), .b_q());
    ff_ram #(.AW(14)) r8a  (.clk, .a_addr({tab[1:0], bus_a[11:0]}), .a_we(1'b0), .a_din(8'd0), .a_q(t0_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd3), .b_din(dl_data), .b_q());
    ff_ram #(.AW(14)) r4a  (.clk, .a_addr({tab[1:0], bus_a[11:0]}), .a_we(1'b0), .a_din(8'd0), .a_q(t4_q), .b_addr(dl_addr[13:0]), .b_we(dl_we & dl_addr[18:14] == 5'd4), .b_din(dl_data), .b_q());
    ff_ram #(.AW(13)) r3a  (.clk, .a_addr({tab[0], bus_a[11:0]}), .a_we(1'b0), .a_din(8'd0), .a_q(t5_q), .b_addr(dl_addr[12:0]), .b_we(dl_we & dl_addr[18:13] == 6'd10), .b_din(dl_data), .b_q());
    /* verilator lint_on PINCONNECTEMPTY */

    //---------------------------------------------------------------- latches 7F, 1F, 6H and the sound latch's strobe
    logic [7:0] q0, q1, dsk;
    logic       wrdsk_q;
    x2212 novram
    (
        .clk, .reset, .a(bus_a[7:0]), .we(bus_wr & sel_nv), .din(bus_do), .q(nvram_q),
        .recall(q0[0]), .store(q0[2] & ~rst), .nv_addr, .nv_we, .nv_din, .nv_q, .stored(nv_stored)
    );
    assign lock_n    = q0[3];
    assign sw_dskr   = ~q0[4];
    assign sw_dskl   = ~q0[5];
    assign dsk_reset = ~q0[6];
    assign snd_reset = q0[1] | rst;
    assign coin_cnt  = q1[1:0];
    assign led       = ~q1[7:4];
    assign dsk_do    = dsk;
    assign snd_wr    = wrsound;
    assign dsk_rd    = dskread;
    always_ff @(posedge clk) begin
        // the player takes the byte when the strobe is released: after a reset it is low, so the first byte has no falling edge
        dsk_wr  <= ~wrdsk_q & q0[7] & ~rst;
        wrdsk_q <= q0[7];
        if (rst) begin
            q0 <= 8'd0;  q1 <= 8'd0;  wrdsk_q <= 1'b0;
        end else begin
            if (lat0) q0[bus_a[2:0]] <= bus_do[7];
            if (lat1) q1[bus_a[2:0]] <= bus_do[7];
        end
        if (wrtreg) tab <= bus_do[4:0];
        if (dsklat) dsk <= bus_do;
    end

    //---------------------------------------------------------------- interrupts
    logic irq_q, dav_q;
    always_ff @(posedge clk) begin
        irq_q <= irq_n;
        dav_q <= dsk_dav;
        if (rst | rstirq)        irq <= 1'b0;
        else if (irq_q & ~irq_n) irq <= 1'b1;
        if (rst | rstfirq)         firq <= 1'b0;
        else if (dsk_dav & ~dav_q) firq <= 1'b1;
    end

    //---------------------------------------------------------------- watchdog (sheet 6B): 1L runs free, 1K is cleared by WDCLR
    logic [7:0] wl, wk;
    localparam logic [7:0] WL_END = 8'hFF >> WD_SHIFT;
    always_ff @(posedge clk) begin
        if (reset) begin
            wl <= 8'd0;  wk <= 8'd0;  rst <= 1'b1;
        end else begin
            if (ce_q) wl <= (wl == WL_END) ? 8'd0 : wl + 8'd1;
            if (wdclr) wk <= 8'd0;
            else if (ce_q & wl == WL_END) begin
                wk <= wk + 8'd1;
                if (wk == 8'h7F) rst <= ~rst;
            end
            if (amuck) rst <= 1'b1;
        end
    end

    //---------------------------------------------------------------- ADC0809, 895 kHz: 8 bits of 8 clocks each
    logic [6:0] adc_t;
    logic [1:0] adc_ch;
    logic       adc_ck;
    logic [7:0] adc_v, adc_q;
    always_ff @(posedge clk) begin
        if (ce_q) adc_ck <= ~adc_ck;
        if (adcst) begin adc_t <= 7'd72;  adc_ch <= bus_a[1:0]; end
        else if (ce_q & adc_ck & adc_t != 7'd0) begin
            adc_t <= adc_t - 7'd1;
            if (adc_t == 7'd64) adc_v <= (adc_ch == 2'd0) ? pitch : (adc_ch == 2'd1) ? roll : 8'd0;
            if (adc_t == 7'd1)  adc_q <= adc_v;
        end
        if (reset) begin adc_t <= 7'd0;  adc_q <= 8'd0;  adc_ck <= 1'b0; end
    end

    //---------------------------------------------------------------- reading
    logic [7:0] in_q;
    always_comb
        case (bus_a[2:0])
            3'd0:    in_q = rdin0;
            3'd1:    in_q = {mainflag, soundflag, vblank, 1'b1, 1'b1, coin_aux, coin_l, coin_r};
            3'd2:    in_q = {~dsk_dav, ~dsk_full, 1'b0, 5'h1F};
            3'd3:    in_q = opt0;
            3'd4:    in_q = opt1;
            3'd5:    in_q = dsk_di;
            3'd6:    in_q = snd_di;
            default: in_q = adc_q;
        endcase
    assign snd_rd = rd_end & sel_in & (bus_a[2:0] == 3'd6);

    always_ff @(posedge clk)
        if      (sel_ram)               di <= ram_q;
        else if (cs_pf | cs_mo)         di <= gfx_di;
        else if (sel_tab)
            case (tab[4:2])
                3'd0:    di <= t0_q;
                3'd4:    di <= t4_q;
                3'd5:    di <= t5_q;
                default: di <= 8'hFF;       // empty sockets
            endcase
        else if (sel_nv)                di <= nvram_q;
        else if (sel_in)                di <= in_q;
        else if (sel_io)                di <= 8'hFF;
        else if (bus_a[15:14] == 2'd1)  di <= p8_q;
        else if (bus_a[15:14] == 2'd2)  di <= p7_q;
        else                            di <= p6_q;
endmodule

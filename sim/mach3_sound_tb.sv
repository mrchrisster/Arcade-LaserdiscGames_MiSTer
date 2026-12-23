// M.A.C.H. 3 sound board with its original programs: one sound code, the mix to a raw 16-bit file. See run_mach3_sound_sim.py
`timescale 1ns/1ps
module mach3_sound_tb;
    localparam HZ = 16_000_000;                  // fewer clocks per cycle than the core, same 1 MHz bus cycles
    reg clk = 0;  always #31.25 clk = ~clk;
    reg reset = 0;  wire n1off = $test$plusargs("N1OFF");  reg [7:0] cmd = 8'hFF;  reg stb = 0;
    reg pause = 0;  wire pz = $test$plusargs("PAUSE");       // +PAUSE: stops the board at random moments; nothing it does may change
    reg [7:0] rom [0:16383];  wire [13:0] ra;  reg [7:0] rq;
    chip_pool_pkg::m6502_i_t c0i, c1i;  chip_pool_pkg::m6502_o_t c0o, c1o;  chip_pool_pkg::ay_i_t ai;  chip_pool_pkg::ay_o_t ao;
    chip_pool_pkg::jt49_i_t ji;  chip_pool_pkg::jt49_o_t jo;  chip_pool_pkg::ram_i_t ri;  chip_pool_pkg::ram_o_t ro;
    reg [7:0] ram [0:2047];
    always @(posedge clk) begin rq <= rom[ra]; ro.a_q <= ram[ri.a_addr[10:0]]; if (ri.a_we) ram[ri.a_addr[10:0]] <= ri.a_din; end
    wire signed [15:0] au;
    mach3_sound #(.CLK_HZ(HZ)) dut (.clk(clk), .reset_n(reset), .pause(pause), .n1_off(n1off), .cmd(cmd), .cmd_stb(stb), .rom_addr(ra), .rom_data(rq), .audio(au),
        .cpu_0_i(c0i), .cpu_0_o(c0o), .cpu_1_i(c1i), .cpu_1_o(c1o), .ay_0_i(ai), .ay_0_o(ao), .jt49_0_i(ji), .jt49_0_o(jo), .ram_i(ri), .ram_o(ro));
    cpu6502 u_t (.clk(clk), .reset_n(c0i.reset_n), .ce(c0i.ce), .irq_n(c0i.irq_n), .nmi_n(c0i.nmi_n), .di(c0i.di), .a(c0o.a), .dout(c0o.dout), .we(c0o.we), .sync(), .dbg());
    cpu6502 u_n (.clk(clk), .reset_n(c1i.reset_n), .ce(c1i.ce), .irq_n(c1i.irq_n), .nmi_n(c1i.nmi_n), .di(c1i.di), .a(c1o.a), .dout(c1o.dout), .we(c1o.we), .sync(), .dbg());
    jt49_bus #(.COMP(3'b010)) ay1 (.rst_n(reset), .clk(clk), .clk_en(ai.ce), .bdir(ai.bdir), .bc1(ai.bc1), .din(ai.din), .sel(1'b1),
        .dout(), .sound(), .A(ao.a), .B(ao.b), .C(ao.c), .sample(), .IOA_in(8'hFF), .IOA_out(), .IOB_in(8'hFF), .IOB_out());
    jt49 #(.COMP(3'b010)) ay2 (.rst_n(ji.rst_n), .clk(clk), .clk_en(ji.ce), .addr(ji.addr), .cs_n(ji.cs_n), .wr_n(ji.wr_n), .din(ji.din),
        .sel(1'b1), .dout(), .sound(), .sample(), .A(jo.a), .B(jo.b), .C(jo.c), .IOA_in(8'hFF), .IOA_out(), .IOB_in(8'hFF), .IOB_out());
    integer fd, i, ms, code, n = 0, nh = 0, nk = 0, nsp = 0, nda = 0, nnm = 0, ntn = 0;
    integer lg, bus = 0, lg_on = 0;                // every chip write with its bus cycle, for comparing with another model
    always @(posedge clk) if (lg_on && c0i.ce) begin bus = bus + 1; end
    always @(posedge clk) if (lg_on) begin
        if (dut.ay_wr) $fdisplay(lg, "%0d %s%s %02h", bus, dut.ay_sel ? "H" : "K", dut.ay_bc1 ? "A" : "D", dut.ay_d);
        if (dut.sp_wr) $fdisplay(lg, "%0d SP %02h", bus, dut.sp_d);
        if (dut.n_wr && c1o.a[15:14] == 1) $fdisplay(lg, "%0d D%s %02h", bus, c1o.a[0] ? "D" : "V", c1o.dout);
    end
    integer ph = 0, pk = 0, ps = 0, pd = 0;      // peak of each source after its filters
    reg lt = 1, ln = 1;
    function integer mag(input integer v); mag = v < 0 ? -v : v; endfunction
    always @(posedge clk) begin
        n = n + 1;
        if (n % 500 == 0) $fwrite(fd, "%c%c", au[7:0], au[15:8]);    // 32 kHz
        if (dut.ay_wr && !dut.ay_bc1) if (dut.ay_sel) nh = nh + 1; else nk = nk + 1;
        if (dut.sp_wr) nsp = nsp + 1;
        if (dut.n_wr && c1o.a[15:14] == 1) nda = nda + 1;
        lt <= dut.t_nmi_n; ln <= dut.n_nmi_n; if (lt && !dut.t_nmi_n) ntn = ntn + 1; if (ln && !dut.n_nmi_n) nnm = nnm + 1;
        if (dut.last && dut.ms[1:0] == 3 && dut.mrun) case (dut.yi)
            0: if (mag(dut.hpo) > ph) ph = mag(dut.hpo); 3: if (mag(dut.hpo) > pk) pk = mag(dut.hpo);
            5: if (mag(dut.hpo) > ps) ps = mag(dut.hpo); 6: if (mag(dut.hpo) > pd) pd = mag(dut.hpo); endcase
        if (^c0o.a === 1'bx || ^c1o.a === 1'bx) if (reset && n > 2000) begin $display("X on a CPU bus at %0d", n); $finish; end
    end
    always @(posedge clk) if (pz && lg_on) begin if ($urandom_range(0, 40000) == 0) begin pause <= 1; repeat ($urandom_range(1, 6000)) @(posedge clk); pause <= 0; end end
    // +SCRIPT: "bus cycle, code" lines from cmds.txt instead of one code. At the end every AY voice has to be silent.
    integer sf, st, sc, loud = 0, lq = 0;
    always @(posedge clk) if (lg_on && c0i.ce && bus > lq) loud <= loud + ((ao.a | ao.b | ao.c | jo.a | jo.b | jo.c) != 0);
    task send(input [7:0] c); begin @(posedge clk); cmd <= c; stb <= 1; @(posedge clk); stb <= 0; repeat (HZ/500000) @(posedge clk); end endtask
    initial begin
        if (!$value$plusargs("MS=%d", ms)) ms = 1500; if (!$value$plusargs("CODE=%h", code)) code = 1;
        $readmemh("rom.hex", rom); for (i = 0; i < 2048; i = i + 1) ram[i] = 8'hFF;
        fd = $fopen("out.raw", "wb"); repeat (100) @(posedge clk); reset = 1;
        repeat (HZ/1000*60) @(posedge clk); send(8'hFF); send(8'h2C); repeat (HZ/1000*40) @(posedge clk);
        n = 0; nh = 0; nk = 0; nsp = 0; nda = 0; ph = 0; pk = 0; ps = 0; pd = 0; $fclose(fd); fd = $fopen("out.raw", "wb");
        lg = $fopen("writes.txt", "w"); send(8'hFF); lg_on = 1; send(code[7:0]);
        if ($test$plusargs("SCRIPT")) begin
            sf = $fopen("cmds.txt", "r"); lq = ms * 1000;
            while ($fscanf(sf, "%d %h", st, sc) == 2) begin while (bus < st) @(posedge clk); while (!c0i.ce) @(posedge clk); send(8'hFF); send(sc[7:0]); end
            while (bus < ms * 1000 + 200000) @(posedge clk); $display("END script: bus cycles with sound in the last 200 ms: %0d", loud);
        end else
        repeat (ms) repeat (HZ/1000) @(posedge clk);
        $display("END code %02h H4 %0d K4 %0d speech %0d dac %0d t_nmi %0d n_nmi %0d | peaks H4 %0d K4 %0d speech %0d dac %0d", code[7:0], nh, nk, nsp, nda, ntn, nnm, ph, pk, ps, pd);
        $fclose(fd); $fclose(lg); $finish;
    end
endmodule

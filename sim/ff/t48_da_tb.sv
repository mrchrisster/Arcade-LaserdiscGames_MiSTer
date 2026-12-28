`timescale 1ns/1ps
// DA A of the T48 core for every value, C and AC (1024 cases) against the rule in the MCS-48 manual:
// low digit above 9 or AC: add 06, a carry sets C; then high digit above 9 or C: add 60 and set C.
module t48_da_tb;
    logic clk = 0, res = 0; always #10 clk = ~clk;
    wire xtal3; wire [7:0] p1, p2, dm_a, dm_d, q; wire dm_we; wire [11:0] pc;
    logic [7:0] ram [0:255], dm_q, pm_q;
    // R7 = value, R6 = flags: PSW = R6, A = R7, DA A, out P1, PSW out P2, next value, next flags, stop at 15h
    logic [7:0] rom [0:22] = '{8'hBF, 8'h00, 8'hBE, 8'h00, 8'hFE, 8'hD7, 8'hFF, 8'h57, 8'h39, 8'hC7, 8'h3A, 8'h1F, 8'hFF, 8'h96, 8'h04,
        8'hFE, 8'h03, 8'h40, 8'hAE, 8'h96, 8'h04, 8'h04, 8'h15};
    always @(posedge clk) begin if (dm_we) ram[dm_a] <= dm_d; dm_q <= ram[dm_a]; pm_q <= rom[pc[4:0]]; end
    t48_core #(.xtal_div_3_g(0), .register_mnemonic_g(1), .include_port1_g(1), .include_port2_g(1), .include_bus_g(1), .include_timer_g(1), .sample_t1_state_g(4)) cpu
        (.xtal_i(clk), .xtal_en_i(1'b1), .reset_i(res), .t0_i(1'b0), .t0_o(), .t0_dir_o(), .int_n_i(1'b1), .ea_i(1'b0), .rd_n_o(), .psen_n_o(), .wr_n_o(), .ale_o(),
         .db_i(8'hFF), .db_o(), .db_dir_o(), .t1_i(1'b0), .p2_i(p2), .p2_o(p2), .p2l_low_imp_o(), .p2h_low_imp_o(), .p1_i(p1), .p1_o(p1), .p1_low_imp_o(), .prog_n_o(),
         .clk_i(clk), .en_clk_i(xtal3), .xtal3_o(xtal3), .dmem_addr_o(dm_a), .dmem_we_o(dm_we), .dmem_data_i(dm_q), .dmem_data_o(dm_d), .pmem_addr_o(pc), .pmem_data_i(pm_q));
    integer n = 0, bad = 0; logic [11:0] pq = 0; logic [8:0] v; logic c, ac;
    always @(posedge clk) begin
        pq <= pc;
        if (pc == 12'h00D && pq != 12'h00D) begin               // both ports written
            {c, ac} = n[9:8]; v = {1'b0, n[7:0]};
            if (v[3:0] > 9 || ac) begin v = v + 9'd6; if (v[8]) c = 1; end
            if (v[7:4] > 9 || c) begin v = v + 9'h60; c = 1; end
            if (p1 !== v[7:0] || p2[7] !== c) begin bad = bad + 1; if (bad < 9) $display("A %02x C %b AC %b: %02x C %b, expected %02x C %b", n[7:0], n[9], n[8], p1, p2[7], v[7:0], c); end
            n = n + 1;
        end
        if (pc == 12'h016 && n > 1000) begin $display("%s DA A, %0d cases, %0d wrong", (n == 1024 && bad == 0) ? "PASS" : "FAIL", n, bad); $finish; end
    end
    initial begin for (int i = 0; i < 256; i++) ram[i] = 0; #400 res = 1; #20000000 $display("FAIL no end, n %0d", n); $finish; end
endmodule

// ff_clocks against the transcribed schematic (vgg3.net): E cycles per line for several sync widths.
`timescale 1ns/1ps
module clocks_tb;
    logic clk = 0, ck24 = 0, reset = 1, hs = 0;
    always #6.25 clk = ~clk;
    always #20.8333 ck24 = ~ck24;
    wire ce_e, ce_q, ce_a, ce_12m, ce_6m, stopped, pe, pq, pa, se, sq, sa; wire [7:0] q;
    ff_clocks dut (.clk, .reset, .hsync_disc(hs), .ce_e, .ce_q, .ce_a, .ce_12m, .ce_6m, .q, .stopped,
                   .ce_pif_e(pe), .ce_pif_q(pq), .ce_pif_a(pa), .ce_snd_e(se), .ce_snd_q(sq), .ce_snd_a(sa));
    vgg3 u (.n_CLK24(ck24), .n_HSYNC_DISK_n(~hs), .n_VERT_SYNC_n(1'b0), .n_EXPAND_DISABLE(1'b0));
    integer ref_e = 0, my_e = 0, my_6 = 0, npe = 0, nse = 0, ref_6 = 0, bad = 0, w, l, r0, m0, c0, d0, p0, s0, order = 0, seqbad = 0;
    always @(negedge u.n_E) ref_e = ref_e + 1;
    always @(posedge u.n_6MHZ) ref_6 = ref_6 + 1;
    always @(posedge clk) begin
        if (ce_e) begin my_e = my_e + 1; if (order != 2 && my_e > 2) seqbad = seqbad + 1; order = 0; end
        if (ce_a) begin if (order != 0) seqbad = seqbad + 1; order = 1; end
        if (ce_q) begin if (order != 1) seqbad = seqbad + 1; order = 2; end
        if (ce_6m) my_6 = my_6 + 1;
        if (pe) npe = npe + 1;
        if (se) nse = nse + 1;
    end
    real width[0:3];
    initial begin
        width[0] = 2500.0; width[1] = 3500.0; width[2] = 4700.0; width[3] = 0.0;
        #200 reset = 0;
        for (w = 0; w < 4; w = w + 1) begin
            for (l = 0; l < 104; l = l + 1) begin
                if (l == 4) begin r0 = ref_e; m0 = my_e; c0 = my_6; d0 = ref_6; p0 = npe; s0 = nse; end
                if (width[w] > 0) begin hs = 1; #(width[w]); hs = 0; end
                #(63555.6 - width[w]);
            end
            $display("  sync %4.0f ns: E cycles in 100 lines: rtl %0d, schematic %0d; pixels %0d, %0d; PIF %0d, sound %0d",
                     width[w], my_e - m0, ref_e - r0, my_6 - c0, ref_6 - d0, npe - p0, nse - s0);
            if (my_e - m0 > ref_e - r0 + 1 || my_e - m0 < ref_e - r0 - 1) bad = bad + 1;
            if (my_6 - c0 > ref_6 - d0 + 6 || my_6 - c0 < ref_6 - d0 - 6) bad = bad + 1;
            if (npe - p0 < 6355 || npe - p0 > 6356 || nse - s0 < 12710 || nse - s0 > 12712) bad = bad + 1;
        end
        if (seqbad) bad = bad + 1;
        $display("%s ff_clocks: %0d wrong, %0d enables out of order", bad ? "FAIL" : "PASS", bad, seqbad); $finish;
    end
endmodule

// LOCK switched as the game does it: where do the main CPU's interrupts fall, counted in lines of the disc? The player's
// program accepts commands only until about line 160, so a shift matters. +seed=N picks the moments.
`timescale 1ns/1ps
module lock_tb;
    parameter integer FIELDS = 26;
    logic clk = 0, reset = 1; always #13.888 clk = ~clk;                // 36 MHz as in FAST mode
    logic [8:0] acc = 0; logic ce4 = 0; always @(posedge clk) begin ce4 <= acc >= 53; acc <= acc >= 53 ? acc - 53 : acc + 35; end
    wire hd, df, fs, ls, da; wire [8:0] ln; wire lhs, lvs, lfr; logic lock_n = 1;
    ff_disc_sync #(.CLKS_PER_US(36)) sync (.clk, .reset, .hsync(hd), .vsync(), .field(df), .field_start(fs), .line_start(ls), .line(ln), .active(da), .px(), .py());
    fx_sepsync #(.CLKS_PER_US(36)) sep (.clk, .reset, .csync(hd), .line(ln), .disc_field(df), .hsync(lhs), .vsync(lvs), .frame(lfr));
    wire v1, vbl, lock, irq_n; wire [8:1] gv;
    fx_sync t (.clk, .reset, .ce4, .lock_n, .dsk_hsync(lhs), .dsk_vsync(lvs), .dsk_field(lfr), .ce2r(), .ce2f(), .h(), .v1, .gv, .vblank(vbl), .lhaf(), .lock, .irq_n, .grf_h(), .grf_v(), .x4(), .ce_e(), .ce_q(), .ce_a());
    integer sd, seed = 1, nf = 0, i = 0, w; logic iq = 1, fq = 0; integer at [0:7]; logic vb [0:7];
    always @(posedge clk) begin
        iq <= irq_n;
        if (iq && !irq_n && i < 8) begin at[i] = ln; vb[i] = vbl; i = i + 1; end
        if (fs) begin
            nf = nf + 1; $write("seed %0d field %0d lock %b 1V %0d disc field %0d irq", seed, nf, lock, v1, df);
            for (w = 0; w < i; w = w + 1) if (vb[w]) $write(" %0dv", at[w]); else $write(" %0d", at[w]); $write("\n"); $fflush; i = 0;
            if (nf == FIELDS) $finish;
        end
    end
    // the game unlocks and locks a little after line 141; now and then it happens elsewhere
    initial begin
        if ($value$plusargs("seed=%d", seed)) sd = seed; else sd = 1;
        #2000 reset = 0; $fflush;
        forever begin
            repeat (1 + ($random(sd) & 3)) @(posedge fs);
            #(($random(sd) & 1) ? 141 * 63556 + ($random(sd) & 262143) : ($random(sd) & 16777215) * 0.98) lock_n = ~lock_n;
            $display("seed %0d   lock_n %b at line %0d", seed, lock_n, ln);
        end
    end
endmodule

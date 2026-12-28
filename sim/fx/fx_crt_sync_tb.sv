// What a CRT on MiSTer's composite sync sees: where the vertical sync starts against the lines, with the board's own sync
// (RAW) and after fx_crt_sync. sys_csync.v is the csync module cut out of sys/sys_top.v by run.py.
`timescale 1ns/1ps
module fx_crt_sync_tb;
    logic clk = 0, reset = 1; always #6.25 clk = ~clk;
    logic [8:0] acc = 0; logic ce4 = 0; always @(posedge clk) begin ce4 <= acc >= 289; acc <= acc >= 289 ? acc - 289 : acc + 63; end
    wire hd, df, da; wire [8:0] ln; wire lhs, lvs, lfr;
    ff_disc_sync #(.CLKS_PER_US(80)) sync (.clk, .reset, .hsync(hd), .vsync(), .field(df), .field_start(), .line_start(), .line(ln), .active(da), .px(), .py());
    fx_sepsync #(.CLKS_PER_US(80)) sep (.clk, .reset, .csync(hd), .line(ln), .disc_field(df), .hsync(lhs), .vsync(lvs), .frame(lfr));
    wire v1, lock, gh, gvs;
    fx_sync t (.clk, .reset, .ce4, .lock_n(1'b0), .dsk_hsync(lhs), .dsk_vsync(lvs), .dsk_field(lfr), .ce2r(), .ce2f(), .h(), .v1, .gv(), .vblank(), .lhaf(), .lock, .irq_n(), .grf_h(gh), .grf_v(gvs), .x4(), .ce_e(), .ce_q(), .ce_a());
    wire oh, ov, c_raw, c_out;
    fx_crt_sync dut (.clk, .ce(ce4), .hs_in(gh), .vs_in(gvs), .hs_out(oh), .vs_out(ov));
    csync raw (.clk, .hsync(gh), .vsync(gvs), .csync(c_raw));
    csync cs  (.clk, .hsync(oh), .vsync(ov), .csync(c_out));
    // a CRT starts the field after about 15 us of sync without a break
    localparam real LINE = 63555.6;
    real hs_t = 0, up [0:1], at [0:1][0:1], w; logic [1:0] cq = 0, seen = 0, c; logic ohq = 0; integer nf = 0, bad = 0, i; logic daq = 0;
    assign c = {c_out, c_raw};
    always @(posedge clk) begin
        cq <= c; daq <= da; ohq <= oh;
        for (i = 0; i < 2; i = i + 1) begin
            if (c[i] && !cq[i]) up[i] = $realtime;
            if (c[i] && !seen[i] && $realtime - up[i] > 15000 && ln < 21) begin seen[i] = 1; at[i][df] = up[i]; end
        end
        if (oh && !ohq) hs_t = $realtime;
        if (!oh && ohq && nf > 3) begin w = $realtime - hs_t; if (w < 4500 || w > 4900) begin bad = bad + 1; $display("horizontal pulse of %0.0f ns", w); end end
        if (da && !daq && ln == 21) begin
            // from the start of the vertical sync to the film's first line, in lines
            at[0][df] = ($realtime - at[0][df]) / LINE; at[1][df] = ($realtime - at[1][df]) / LINE; nf = nf + 1;
            $display("field %0d disc field %0d 1V %0d: film's first line %0.3f lines after the sync, board alone %0.3f", nf, df, v1, at[1][df], at[0][df]);
            if (nf == 8) begin
                $display("board alone: disc field 1 lies %0.3f lines below field 0", at[0][1] - at[0][0]);
                w = at[1][1] - at[1][0];
                if (bad == 0 && lock && w > 0.45 && w < 0.55) $display("PASS fx_crt_sync, disc field 1 lies %0.3f lines below field 0", w);
                else $display("FAIL fx_crt_sync %0.3f, %0d bad pulses, lock %b", w, bad, lock);
                $finish;
            end
            seen = 0;
        end
    end
    initial begin #2000 reset = 0; end
endmodule

// Drives the VGG sheet 3 netlist with NTSC disc sync and measures the video timing it produces.
`timescale 1ns/1ps
module vgg3_tb;
  reg ck = 0, hs_n = 1, vs = 0, disc = 1;
  always #20.833 ck = !ck;
  vgg3 u (.n_CLK24(ck), .n_HSYNC_DISK_n(hs_n), .n_VERT_SYNC_n(vs), .n_EXPAND_DISABLE(1'b0));
  // one frame = 1050 half lines; half-line pulses during the 9 lines around each vertical sync
  integer h; real t0;
  initial begin
    #3000;
    for (h = 0; h < 1050 * 2 + 20; h = h + 1) begin
      t0 = $realtime;
      if (disc && (h % 2 == 0 && h % 1050 < 525 || h % 2 == 0 || h % 525 < 18)) hs_n = 0;
      if (h % 525 == 8) vs = 1;            // separator output lags the first serrated pulse
      if (h % 525 == 13) vs = 0;
      #3500 hs_n = 1;
      #(31777.78 - 3500);
    end
    disc = 0; vs = 0;                      // no disc: free running
    #36_000_000 $finish;
  end
  integer e = 0, line = 0, n = 0, fields = 0; real tl = 0, tv = 0, tb = 0, te = 0, emin = 1e9, emax = 0;
  always @(posedge u.n_E) begin
    if (te > 0 && n > 20) begin if ($realtime-te < emin) emin = $realtime-te; if ($realtime-te > emax) emax = $realtime-te; end
    te = $realtime; e = e + 1;
  end
  always @(posedge u.n_HORZ_BLANK_n) tb = $realtime;
  always @(negedge u.n_HORZ_BLANK_n) if (n % 400 == 100) $display("  visible %.3f us", ($realtime - tb)/1000);
  always @(posedge u.n_INC_VERT_B) begin
    n = n + 1; line = line + 1;
    if (n % 400 == 100) $display("t=%.2f ms disc=%0d line period %.3f us, E cycles %0d", $realtime/1e6, disc, ($realtime-tl)/1000, e);
    tl = $realtime; e = 0;
  end
  integer lb = 0;
  always @(negedge u.n_VERT_BLANK_n) begin
    $display("t=%.2f ms disc=%0d field %0d: %0d lines, period %.4f ms, FIELD=%b", $realtime/1e6, disc, fields, line, ($realtime-tv)/1e6, u.n_FIELD);
    tv = $realtime; line = 0; fields = fields + 1;
  end
  always @(posedge u.n_VERT_BLANK_n) if (fields == 2 || fields == 3) $display("  blank ends at count %0d", {u.n_VA13,u.n_VA12,u.n_VA11,u.n_VA10,u.n_VA9,u.n_VA8,u.n_VA7,u.n_VA6});
  final $display("E period min %.1f ns max %.1f ns", emin, emax);
endmodule

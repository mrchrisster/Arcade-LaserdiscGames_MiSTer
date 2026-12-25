// ff_tar: a tar with 40,000 bytes of ROM, then a plain disc file.
`timescale 1ns/1ps
module tar_tb;
    logic clk = 0, reset = 1; always #6.25 clk = ~clk;
    logic mnt = 0, ack = 0, wr = 0, drd = 0; logic [63:0] size = 0; logic [12:0] ba = 0; logic [15:0] bd = 0; logic [31:0] dlba = 0;
    wire [31:0] lba; wire rd, dm, dack, dwr, busy, done, rw; wire [63:0] ds; wire [26:0] ra; wire [15:0] rdat;
    ff_tar dut (.clk, .reset, .img_mounted(mnt), .img_size(size), .sd_lba(lba), .sd_rd(rd), .sd_ack(ack), .sd_buff_addr(ba), .sd_buff_dout(bd), .sd_buff_wr(wr),
        .d_mounted(dm), .d_size(ds), .d_lba(dlba), .d_rd(drd), .d_ack(dack), .d_wr(dwr), .busy, .done, .rom_wr(rw), .rom_addr(ra), .rom_data(rdat));
    logic [7:0] file [0:262143]; string p; integer f, n, i, bad = 0, words = 0, opens = 0, dwords = 0, want, k; logic [7:0] rom [0:65535];
    always @(posedge clk) begin
        if (rw) begin words = words + 1; rom[ra] = rdat[7:0]; rom[ra + 1] = rdat[15:8]; end
        if (dm) opens = opens + 1; if (dwr) dwords = dwords + 1;
    end
    initial forever begin                   // the card
        @(posedge clk); if (rd) begin
            repeat (50) @(negedge clk); ack = 1; i = lba * 512;
            for (n = 0; n < 8192; n = n + 1) begin @(negedge clk) ba = n; bd = {file[(i + 2*n + 1) & 'h3FFFF], file[(i + 2*n) & 'h3FFFF]}; wr = 1; @(negedge clk) wr = 0; end
            @(negedge clk) ack = 0; repeat (5) @(negedge clk);
        end end
    task ok(input string w, input logic c); begin if (!c) bad = bad + 1; $display("  %s %s", c ? "ok  " : "WRONG", w); end endtask
    task mount(input string name); begin
        for (k = 0; k < 262144; k = k + 1) file[k] = 0;
        f = $fopen(name, "rb"); size = $fread(file, f); $fclose(f); @(negedge clk) mnt = 1; @(negedge clk) mnt = 0; repeat (5) @(negedge clk); wait (!busy); repeat (5) @(negedge clk);
    end endtask
    initial begin
        repeat (5) @(negedge clk); reset = 0;
        if (!$value$plusargs("tar=%s", p)) $finish; mount(p);
        want = 40000; k = 0; for (n = 0; n < want; n = n + 1) if (rom[n] !== file[512 + n]) k = k + 1;
        ok($sformatf("%0d words of ROM, %0d wrong bytes", words, k), words == want / 2 && k == 0); ok("disc opened once", opens == 1);
        ok($sformatf("disc size %0d", ds), ds == size - 81 * 512); dlba = 3; drd = 1; @(posedge clk); #1 ok("disc block 3 is behind the ROMs", lba == 3 + 81);
        wait (ack); drd = 0; wait (!ack); ok("disc data passes", dwords == 8192);
        words = 0; if ($value$plusargs("ffd=%s", p)) mount(p); dlba = 7; #1 ok("a plain disc file passes", words == 0 && opens == 2 && lba == 7 && ds == size);
        $display("%s tar: %0d wrong", bad ? "FAIL" : "PASS", bad); $finish;
    end
endmodule

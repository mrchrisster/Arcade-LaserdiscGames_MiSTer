// The whole core with card and DDR3 models, from the ROM download on: the attract mode as on a MiSTer, without patches.
//   +image=FILE index 0   +ffd=FILE disc file   +ms=N run time   +clicks=N coins from ms N, then the trigger   +move  mouse moves
// Prints one line per field and stops when the picture, the player, the game or the loader stands still.
`timescale 1ns/1ps
module emu_long_tb;
    logic osd = 0; wire [45:0] bus; wire hs, vs, de, ce; wire [7:0] r, g, b;
    logic busy = 0, rdy = 0; logic [63:0] dq = 0; wire [7:0] bc; wire [28:0] da; wire dr, dw; wire [63:0] dd;
    emu dut (.CLK_50M(1'b0), .RESET(1'b0), .HPS_BUS(bus), .OSD_STATUS(osd), .VGA_HS(hs), .VGA_VS(vs), .VGA_DE(de), .CE_PIXEL(ce), .VGA_R(r), .VGA_G(g), .VGA_B(b),
             .DDRAM_BUSY(busy), .DDRAM_DOUT(dq), .DDRAM_DOUT_READY(rdy), .DDRAM_BURSTCNT(bc), .DDRAM_ADDR(da), .DDRAM_RD(dr), .DDRAM_WE(dw), .DDRAM_DIN(dd));
    wire clk = dut.clk;
    logic [7:0] img [0:'h5FFFF], sec [0:16383]; logic [15:0] nv [0:511]; string name; integer f, ff, n, i, j, ms = 1000, clicks = 0, reads = 0, lat;
    initial begin
        if (!$value$plusargs("image=%s", name)) name = "index0.bin"; f = $fopen(name, "rb"); n = $fread(img, f); $fclose(f);
        if (!$value$plusargs("ffd=%s", name)) name = "disc.ffd"; ff = $fopen(name, "rb"); if (ff == 0) begin $display("FAIL no disc"); $finish; end
        if ($value$plusargs("ms=%d", ms)) ; if ($value$plusargs("clicks=%d", clicks)) ;
        $readmemh("nv16.hex", nv);
        #1000 dl(16'd3); for (i = 0; i < 512; i = i + 1) word(i * 2, nv[i]); dle; dl(16'd0); for (i = 0; i < 'h60000; i = i + 2) word(i, {img[i+1], img[i]}); dle;
        @(negedge clk); dut.hps_io.img_size = 64'd1980088320; dut.hps_io.img_mounted = 1; @(negedge clk); dut.hps_io.img_mounted = 0;
        forever begin                                                   // the card: the program polls, then sends 16 KB; the next block may be ready at once
            @(posedge clk);
            if (dut.hps_io.sd_rd) begin
                lat = 4000 + $urandom % 160000; repeat (lat) @(posedge clk);
                n = $fseek(ff, longint'(dut.hps_io.sd_lba[0]) * 512, 0); n = $fread(sec, ff); reads = reads + 1;
                #1 dut.hps_io.sd_ack = 1; repeat (100) @(posedge clk);
                for (j = 0; j < 8192; j = j + 1) begin
                    #1 dut.hps_io.sd_buff_addr = j[12:0]; dut.hps_io.sd_buff_dout = {sec[2*j+1], sec[2*j]}; dut.hps_io.sd_buff_wr = 1; @(posedge clk); #1 dut.hps_io.sd_buff_wr = 0; repeat (9) @(posedge clk);
                end
                #1 dut.hps_io.sd_ack = 0;
            end
        end
    end
    task dl(input [15:0] ix); begin @(negedge clk); dut.hps_io.ioctl_index = ix; dut.hps_io.ioctl_download = 1; repeat (4) @(negedge clk); end endtask
    task dle; begin repeat (4) @(negedge clk); dut.hps_io.ioctl_download = 0; repeat (20) @(negedge clk); end endtask
    task word(input integer a, input [15:0] d); begin @(negedge clk); dut.hps_io.ioctl_addr = a[26:0]; dut.hps_io.ioctl_dout = d; dut.hps_io.ioctl_wr = 1; @(negedge clk); dut.hps_io.ioctl_wr = 0; repeat (2) @(negedge clk); end endtask
    // DDR3 with the bridge's rules checked: burst length, nothing new while a read is open, command held while busy
    logic [63:0] mem [longint]; logic [28:0] ra; integer rc, w; logic dr_q = 0, dw_q = 0, bz_q = 0; logic [28:0] da_q; logic [63:0] dd_q; logic [7:0] bc_q; integer rules = 0;
    initial forever begin
        @(posedge clk);
        if (dw && !busy) mem[da] = dd;
        if (dr && !busy) begin
            ra = da; rc = bc; #1 busy = 1; w = 20 + $urandom % 120; if ($urandom % 50 == 0) w = 1500; repeat (w) @(posedge clk);
            while (rc != 0) begin #1 rdy = ($urandom % 4 != 0); dq = rdy ? (mem.exists(ra) ? mem[ra] : 64'h5555AAAA12345678) : 64'hX; if (rdy) begin ra = ra + 1; rc = rc - 1; end @(posedge clk); end
            #1 rdy = 0; dq = 64'hX; busy = 0;
        end else #1 busy = ($urandom % 6 == 0);
    end
    always @(posedge clk) begin
        dr_q <= dr; dw_q <= dw; bz_q <= busy; da_q <= da; dd_q <= dd; bc_q <= bc;
        if ((dr || dw) && (bc == 0 || bc > 128 || da[28:25] != 3 || (dr && dw))) begin rules = rules + 1; if (rules < 5) $display("  RULE command: rd %b wr %b burst %0d addr %h", dr, dw, bc, da); end
        if (bz_q && (dr_q || dw_q) && ({dr, dw, da, bc} !== {dr_q, dw_q, da_q, bc_q} || (dw && dd !== dd_q))) begin rules = rules + 1; if (rules < 5) $display("  RULE command changed while busy at %0t", $time); end
    end
    // log
    integer fields = 0, lf, cpu = 0, pcpu = 0, still = 0, misses = 0, maxstill = 0, bad = 0; logic vq = 0; logic [16:0] fr_q = 0; integer rd_q = 0; real t0;
    initial lf = $fopen("long.txt", "w");
    always @(posedge clk) begin
        vq <= vs;
        if (dut.boards.cpu.bus_stb) cpu = cpu + 1; if (dut.boards.pif.bus_stb) pcpu = pcpu + 1; if (dut.miss) misses = misses + 1;
        if (vs && !vq) begin
            fields = fields + 1;
            $fdisplay(lf, "field %0d t %0d ms frame %0d next %0d fc %0d p %0d ls %0d ms %0d ds %0d reads %0d ahead %0d miss %0d unmute %b cpu %0d pif %0d reset %b expand %b coin %h", fields, $time / 1000000, dut.frame, dut.next_frame, dut.disc.fc, dut.disc.p,
                dut.disc.ls, dut.disc.ms, dut.disc.ds, reads, dut.ahead, misses, dut.unmute, cpu, pcpu, dut.reset, dut.boards.expand, dut.sw_coin); $fflush(lf);
            if (dut.disc.ls != 1 && reads == rd_q) still = still + 1; else still = 0; if (still > maxstill) maxstill = still;
            if (fields > 3 && (cpu < 500 || pcpu < 500)) bad = bad + 1;
            cpu = 0; pcpu = 0; rd_q = reads;
            if ($test$plusargs("move")) dut.hps_io.ps2_mouse = {~dut.hps_io.ps2_mouse[24], 8'(fields * 3), 8'(fields * 7), 3'b000, fields[4], 1'b0, 1'b1, 2'b00};
            if (clicks != 0) dut.hps_io.ps2_key = {fields[0], (fields % 30) < 4, 9'h02E};
        end
    end
    time last_vs = 0; always @(posedge vs) last_vs = $time;
    always begin
        #1000000; if (fields > 1 && $time - last_vs > 40000000) begin $display("FAIL video stopped at %0t", $time); $finish; end
        if ($time > longint'(ms) * 1000000) begin
            $display("  %0d fields, %0d reads, %0d misses, longest loader stand-still %0d fields, %0d DDR rule breaks, frame %0d", fields, reads, misses, maxstill, rules, dut.frame);
            if (maxstill > 6 || rules != 0 || bad != 0) $display("FAIL long run"); else $display("PASS long run"); $finish;
        end
    end
endmodule

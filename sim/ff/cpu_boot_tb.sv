// Boots the original Freedom Fighter ROMs on ff_cpu_board.
//
// Blank NVRAM leads to the operator setup menu. The test answers every prompt with the trigger, then
// expects a saved NVRAM with a correct checksum and the main loop's wait at E247. The VGG board is a
// behavioural model (instant blitter, no picture timing) around a real pia6821; it is a stand-in, not RTL.
//
//   +fast     skips the menu's 2 s key delay by patching three ROM bytes (EEE9, EEEC: BNE to BRN)
//   +nvram=F  start with this NVRAM (hex) instead of a blank one; +expect=N prompts then (default 0)
//   WITH_PIF defined: adds ff_pif and ld_mock_player, runs +fields=N fields and writes discs.txt
//   +delay    stop at the limit: pass if the unpatched delay ended and a second prompt came up
`timescale 1ns/1ps
module cpu_boot_tb;
    logic clk = 0, reset = 1; always #5 clk = ~clk;
    logic [2:0] ph = 0; always @(posedge clk) ph <= ph == 5 ? 3'd0 : ph + 3'd1;
    wire ce_e = ph == 0, ce_a = ph == 2, ce_q = ph == 4;

    logic dl_we = 0; logic [18:0] dl_addr = 0; logic [7:0] dl_data = 0;
    wire [15:0] a; wire [7:0] d; wire rnw, stb; wire [3:0] page; logic [7:0] vdi;
    wire virqa_n, virqb_n, end_screen_n, clk_4ms, snd_strobe, snd_reset, wd_reset, nv_written; wire [7:0] snd_data, led;
    logic [7:0] sw_x, sw_y; logic trig = 0;
    logic [7:0] coin = 0;                       // +play=N: coins in fields N and N + 30, trigger 14 fields later and then every 40 fields
    logic [9:0] nv_addr = 0; logic nv_we = 0; logic [3:0] nv_din = 0; wire [3:0] nv_q;
    ff_cpu_board dut (.clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we, .dl_addr, .dl_data, .bus_a(a), .bus_do(d), .bus_rnw(rnw), .bus_stb(stb),
        .page, .vgg_di(vdi), .vgg_irq_n(virqb_n), .vgg_firq_n(virqa_n), .end_screen_n, .clk_4ms, .sw_coin(coin), .sw_x, .sw_y,
        .mem_protect(1'b0), .snd_data, .snd_strobe, .snd_ack(1'b1), .snd_reset, .wd_enable(1'b0), .wd_reset, .led,
        .nv_addr, .nv_we, .nv_din, .nv_q, .nv_written);
    assign sw_x = {1'b1, ~trig, 6'h30};         // Gray code of 32: stick centred
    assign sw_y = {2'b11, 6'h30};

    //------------------------------------------------------------ VGG stand-in
    logic [7:0] img [0:'h3FFFF], vram [0:'hFFFF], pal [0:'h7FF], xl [0:1023], u8r [0:'h3FFF], u52r [0:'h1FFF], pifr [0:'h3FFF];
    logic [4:0] ipage = 0; logic [5:0] xlate = 0, bank = 0; logic [1:0] dis = 0;
    logic [7:0] bl [0:7]; logic halt_n = 1; integer busy = 0, blits = 0;
    integer cyc = 0; wire [8:0] line = (cyc / 62) % 263;
    assign end_screen_n = line >= 16; assign clk_4ms = line[5];
    wire [7:0] pq, vb_o, vb_oe; wire vcb2, vcb2_oe; logic fld = 0; integer fields = 0; logic last0 = 0;
`ifdef WITH_PIF
    wire [7:0] pa_o, pa_oe, vpd, vpq; wire vpw, vpr, dav, dak, hand2, cstb, playing; wire [16:0] frame; wire [23:0] cmd; wire [2:0] unmute;
    wire [7:0] link = vb_o & vb_oe | pa_o & pa_oe | ~vb_oe & ~pa_oe;      // RN1 pulls up
    wire fs = ce_e && line == 0 && !last0 && !reset;
    wire cf = fs ? ~fld : fld;                  // field 1 carries the F code and starts a frame; fld changes one clk after fs
    ff_pif pif (.clk, .reset, .ce_e, .ce_q, .ce_a, .dl_we, .dl_addr, .dl_data, .link_i(link), .link_o(pa_o), .link_oe(pa_oe),
        .hand1(vcb2 | ~vcb2_oe), .hand2, .vp_do(vpd), .vp_wr(vpw), .vp_di(vpq), .vp_rd(vpr), .vp_dav(dav), .vp_dak(dak));
`ifdef WITH_LD
    // the player with its own ROM; 6 clocks per microsecond, 8049 without its divide by 3
    integer xa = 0, kf, kn; logic xce = 0, lwe = 0; logic [10:0] la = 0; logic [7:0] ld_d = 0; logic [8:0] ln_q = 0; logic [7:0] lrom [0:2047];
    always @(posedge clk) begin xce <= xa >= 7; xa <= xa >= 7 ? xa - 7 : xa + 11; ln_q <= 9'(line); end
    string lname;
    initial begin if (!$value$plusargs("ldrom=%s", lname)) lname = "at-6-1_a.bin"; kf = $fopen(lname, "rb"); kn = $fread(lrom, kf); if (kn != 2048) $display("FAIL no player ROM");
        for (int k = 0; k < 2048; k = k + 1) begin @(negedge clk); lwe = 1; la = 11'(k); ld_d = lrom[k]; end @(negedge clk); lwe = 0; end
    ldp_22vp931 #(.CLKS_PER_US(6), .XTAL_DIV(0)) ld (.clk, .reset, .ce_11m(xce), .dl_we(lwe), .dl_addr(la), .dl_data(ld_d), .field_start(fs), .code_field(cf),
        .line_start(ln_q != 9'(line)), .line(9'(line)), .wdata(vpd), .wr(vpw), .rd(vpr), .rdata(vpq), .dav, .dak, .frame, .moving(playing), .unmute);
    logic [23:0] csh = 0; integer cn = 0; logic cst = 0; assign cmd = csh; assign cstb = cst;
    always @(posedge clk) begin cst <= vpw && cn == 2; if (fs || reset) cn <= 0; else if (vpw) begin cn <= cn == 2 ? 0 : cn + 1; csh <= {csh[15:0], vpd}; end end
`else
    ld_mock_player ld (.clk, .reset, .field_start(fs), .field_odd(cf), .wdata(vpd), .wr(vpw), .rd(vpr), .rdata(vpq), .dav, .dak,
        .frame, .playing, .unmute, .cmd_stb(cstb), .cmd);
`endif
    integer playf = 0; initial if ($value$plusargs("play=%d", playf)) ;
    integer lf; initial lf = $fopen("discs.txt", "w");
    integer fgood = 0, fbad = 0; logic [15:0] fcast = 0;
    // Scene 1 of the table: 12 frames from 1811, then 12 from 1833, all whole. Checked with +attract.
    integer good = 0, wrong = 0, at = 0; wire [16:0] want_f = at < 24 ? 17'(1811 + at / 2) : 17'(1833 + (at - 24) / 2);
    always @(posedge clk) if (ph == 3 && line == 10 && (cyc % 62) == 5 && at < 28)
        if (at == 0) begin if (fld == 1 && frame == 1811 && unmute[2]) begin at <= 1; good <= 1; end end
        else begin at <= at + 1; if (frame == want_f) good <= good + 1; else begin wrong <= wrong + 1; $display("  field %0d of the scene: frame %0d, want %0d", at, frame, want_f); end end
    always @(posedge clk) begin
        if (ce_e) last0 <= line == 0;
        if (fs) begin fld <= ~fld; fields <= fields + 1; end
        if (ph == 3 && line == 10 && (cyc % 62) == 5) $fdisplay(lf, "F %0d %0d %0d %0d", fields, fld, frame, unmute);
        // the forecast ff_disc_stream uses at line 261 must be the frame the player stands on in the next first field
        if (ph == 3 && line == 261 && (cyc % 62) == 5) fcast <= pif.next_frame;
        if (at > 0 && at < 28 && line == 10 && (cyc % 62) == 5 && fld == 1) begin
            if (fcast == frame) fgood <= fgood + 1; else begin fbad <= fbad + 1; $display("  field %0d: forecast %0d, shown %0d", fields, fcast, frame); end end
        if (stb && a[15:1] == 15'h65C1 && $test$plusargs("linktrace")) $fdisplay(lf, "M %0d.%0d %s %04x %02x", fields, line, rnw ? "r" : "w", a, d);
        if (pif.bus_stb && pif.sel_pia && $test$plusargs("linktrace")) $fdisplay(lf, "P %0d.%0d %s %0d %02x", fields, line, pif.bus_rnw ? "r" : "w", pif.bus_a[1:0], pif.bus_do);
        if (pif.bus_stb && !pif.bus_rnw && pif.sel_ram && (pif.bus_a[10:1] == 10'h006 || pif.bus_a[10:1] == 10'h008 || pif.bus_a[10:1] == 10'h014) && $test$plusargs("linktrace"))
            $fdisplay(lf, "R %0d.%0d %02x %02x", fields, line, pif.bus_a[7:0], pif.bus_do);     // target frame, command, scene
        if (vpw && $test$plusargs("linktrace")) $fdisplay(lf, "W %0d.%0d %02x", fields, line, vpd);
        if (vpr && $test$plusargs("linktrace")) $fdisplay(lf, "V %0d.%0d %02x dav %b", fields, line, vpq, dav);
        if (stb && a == 16'hA101 && !rnw) $fdisplay(lf, "A101 %0d.%0d <= %02x", fields, line, d);
        if (stb && !rnw && $test$plusargs("vartrace") && (a == 16'hBFFA || a[15:11] == 5'h1A && (a[7:0] == 8'h66 || a[7:0] == 8'h67 || a[7:0] == 8'h4D || a[7:0] == 8'h13 || a[7:0] == 8'h14 || a[7:0] == 8'h5C || a[7:0] == 8'h09)))
            $fdisplay(lf, "X %0d.%0d %04x %02x", fields, line, a, d);
        if (stb && a == 16'hCBD0 && !rnw && d[1:0] != dis) begin $fdisplay(lf, "BG %0d.%0d %0d, frame %0d", fields, line, d[1:0], frame); $fflush(lf); end
        if (fs && playf != 0) begin coin <= (fields >= playf && fields < playf + 4 || fields >= playf + 30 && fields < playf + 34) ? 8'h08 : 8'h00; trig <= fields >= playf + 44 && (fields - playf - 44) % 40 < 4; end
        if (cstb) $fdisplay(lf, "C %0d %06x", fields, cmd);
    end
`else
    wire [7:0] link = 8'hFF; wire hand2 = 1;
`endif
    pia6821 u7 (.clk, .reset, .ce(ce_e), .cs(a[15:4] == 12'hCB8), .rnw, .rs(a[1:0]), .din(d), .dout(pq),
        .pa_i(8'hFF), .pa_o(), .pa_oe(), .ca1(halt_n), .ca2_i(1'b1), .ca2_o(), .ca2_oe(),
        .pb_i(link), .pb_o(vb_o), .pb_oe(vb_oe), .cb1(hand2), .cb2_i(1'b1), .cb2_o(vcb2), .cb2_oe(vcb2_oe), .irqa_n(virqa_n), .irqb_n(virqb_n));
    function [7:0] vread(input [15:0] ad, input ram); // image page 0B is stored at slot 7
        vread = ram ? vram[ad] : ipage <= 6 || ipage == 11 ? img[{ipage == 11 ? 3'd7 : ipage[2:0], ad[14:0]}] : 8'hFF;
    endfunction
    wire [15:0] am = {a[15] ^ (page[1:0] == 3 || page[1:0] == 1 && ipage == 'h1E), a[14:0]};
    wire ramsel = page[1:0] == 1 && ipage == 'h1E || ipage == 'h1F || page[1:0] == 2;
    logic [7:0] vq = 0; assign vdi = a[15:4] == 12'hCB8 ? pq : vq;
    always @(posedge clk) if (stb)      // clocked, so the simulator does not watch the whole arrays
        if (a < 16'hA000)             vq <= vread(am, ramsel);
        else if (a[15:11] == 5'h18)   vq <= pal[a[10:0]];
        else if (a[15:4] == 12'hCBA)  vq <= line[7:0];
        else                          vq <= 8'hFF;
    task blit;
        integer x, y; logic [15:0] s, t, sp, tp; logic [7:0] c, v, m, old; logic [11:0] sh;
        c = bl[0]; sp = {bl[2], bl[3]}; tp = {bl[4], bl[5]}; blits = blits + 1; sh = 0;
        for (y = 0; y < bl[7]; y = y + 1) begin
            s = sp; t = tp;
            for (x = 0; x < bl[6]; x = x + 1) begin
                v = vread(s, ipage == 'h1F); v = {xl[{xlate, v[7:4]}][3:0], xl[{xlate, v[3:0]}][3:0]};
                sh = {sh[3:0], v}; if (c[5]) v = sh[11:4];
                m = c[3] ? {{4{|v[7:4]}}, {4{|v[3:0]}}} : 8'hFF;
                if (c[7]) m[7:4] = 0;
                if (c[6]) m[3:0] = 0;
                if (c[4]) v = bl[1];
                if (t[15:14] != 3) begin old = vram[t]; vram[t] = v & m | old & ~m; end
                s = c[0] ? s + 16'h100 : s + 16'd1; t = c[1] ? t + 16'h100 : t + 16'd1;
            end
            sp = c[0] ? {sp[15:8], sp[7:0] + 8'd1} : s; tp = c[1] ? {tp[15:8], tp[7:0] + 8'd1} : t;
        end
        busy = bl[6] * bl[7]; halt_n = 0;
    endtask
    always @(posedge clk) begin
        if (ce_e) begin
            cyc <= cyc + 1;
            if (busy > 0) busy <= busy - 1; else halt_n <= 1;
        end
        if (stb && !rnw) begin
            if (a < 16'hA000 && !page[3]) vram[am] = d;
            else if (a[15:11] == 5'h18) pal[a[10:0]] = d;
            else if (a[15:3] == 13'h1977) begin bl[a[2:0]] = d; if (a[2:0] == 0) blit; end
            else if (a[15:4] == 12'hCBC) begin if (a[0]) xlate = d[5:0]; else ipage = d[4:0]; end
            else if (a[15:4] == 12'hCBD) dis = d[1:0];
            else if (a[15:4] == 12'hCBE) bank = d[5:0];
        end
    end

    //------------------------------------------------------------ files
    integer f, i, n, page_n; string dir, s;
    task load(input string name, input integer at);
        logic [7:0] b [0:'h3FFF];
        f = $fopen({dir, name}, "rb"); if (f == 0) begin $display("FAIL cannot open %s", name); $finish; end
        n = $fread(b, f); $fclose(f);
        for (i = 0; i < 'h4000; i = i + 1) img[at + i] = b[i];
    endtask
    task dump(input string name);
        f = $fopen(name, "w"); $fwrite(f, "%0d %0d\n", bank, dis);
        for (i = 0; i < 2048; i = i + 1) $fwrite(f, "%02x\n", pal[i]);
        for (i = 0; i < 'hA000; i = i + 1) $fwrite(f, "%02x\n", vram[i]);
        $fclose(f);
    endtask

    //------------------------------------------------------------ run
    integer prompts = 0, waits = 0, limit, done = 0, k; logic [15:0] sum, want; integer expected = 7;
    task sum_nvram;
        sum = 16'h5AA5;
        for (k = 0; k < 'h3E; k = k + 1) sum = sum + {dut.u9.mem[2*k], dut.u9.mem[2*k+1]};
        want = {dut.u9.mem['h7C], dut.u9.mem['h7D], dut.u9.mem['h7E], dut.u9.mem['h7F]};
    endtask
    initial begin
        if (!$value$plusargs("roms=%s", dir)) dir = "roms/ffr_conv/extracted/";
        for (i = 0; i < 'h40000; i = i + 1) img[i] = 8'hFF;
        for (i = 0; i < 65536; i = i + 1) vram[i] = 0;
        for (i = 0; i < 1024; i = i + 1) dut.u9.mem[i] = 0;
        if ($value$plusargs("nvram=%s", s)) begin $readmemh(s, dut.u9.mem); expected = 0; end
        if ($value$plusargs("expect=%d", k)) expected = k;
        load("FFROMU04.BIN", 'h00000); load("FFROMU05.BIN", 'h08000); load("FFROMU20.BIN", 'h0C000); load("FFROMU06.BIN", 'h10000);
        load("FFROMU21.BIN", 'h14000); load("FFROMU07.BIN", 'h18000); load("FFROMU22.BIN", 'h1C000); load("FFROMU08.BIN", 'h20000);
        load("FFROMU23.BIN", 'h24000); load("FFROMU09.BIN", 'h28000); load("FFROMU24.BIN", 'h2C000); load("FFROMU10.BIN", 'h30000);
        load("FFROMU25.BIN", 'h34000); load("FFROMU15.BIN", 'h38000); load("FFROMU30.BIN", 'h3C000);
        f = $fopen({dir, "../../starrider/extracted/SRPRU10.BIN"}, "rb"); n = $fread(xl, f); $fclose(f);
        f = $fopen({dir, "FFCPUU08.BIN"}, "rb"); n = $fread(u8r, f); $fclose(f);
        f = $fopen({dir, "FFCPUU52.BIN"}, "rb"); n = $fread(u52r, f); $fclose(f);
        f = $fopen({dir, "FFPIFU03.BIN"}, "rb"); n = $fread(pifr, f); $fclose(f);
        if ($test$plusargs("fast")) pifr['h3F86] = 8'h01;        // PIF start-up delay FF85: LDX #0400 instead of #0000 (0.5 s)
        if ($test$plusargs("quick")) begin u8r['h011B] = 8'h02; u8r['h012C] = 8'h02; end     // GAME OVER page: 2 ticks instead of 180 and 240
        if ($test$plusargs("fast")) begin u52r['h0EE9] = 8'h21; u52r['h0EEC] = 8'h21; end
        if (!$value$plusargs("limit=%d", limit)) limit = 3_000_000;
        if ($value$plusargs("fields=%d", k)) limit = k * 62 * 263;
        for (i = 0; i < 'hC000; i = i + 1) begin
            @(negedge clk); dl_we = 1; dl_addr = i[18:0]; dl_data = i < 'h4000 ? u8r[i] : i < 'h6000 ? u52r[i - 'h4000] : i >= 'h8000 ? pifr[i - 'h8000] : 8'hFF;
        end
        @(negedge clk); dl_we = 0; repeat (60) @(negedge clk); reset = 0; cyc = 0;
        while (!done && cyc < limit) begin
            @(posedge clk); #1;
            if (stb && rnw) case (a)
                16'hEEC2: begin waits = waits + 1; if (waits == 40) begin
                              prompts = prompts + 1; if (prompts <= 2) dump($sformatf("menu%0d.txt", prompts)); trig = 1; end end
                16'hEEEE: begin trig = 0; waits = 0; end
                16'hFF1F: begin $display("FAIL halt loop FF1F after %0d cycles", cyc); done = 2; end
                16'hE247: `ifdef WITH_PIF ; `else done = 1; `endif
                default: ;
            endcase
        end
`ifdef WITH_PIF
        $fclose(lf); $display("  scene 1: %0d fields right, %0d wrong", good, wrong); $display("  forecast: %0d frames right, %0d wrong", fgood, fbad);
        if (done != 0 || $test$plusargs("attract") && (good != 28 || wrong != 0 || fbad != 0 || fgood < 12)) $display("FAIL attract"); else $display("PASS ran %0d fields", fields);
        $display("  %0d fields, %0d blits, page %0d, CBD0 %0d", fields, blits, page, dis); dump("main.txt"); $finish;
`endif
        sum_nvram; dump("main.txt");
        $writememh("nvram.hex", dut.u9.mem);
        $display("  %0d CPU cycles (%0.2f s), %0d prompts, %0d blits, NVRAM sum %04x, stored %04x, page %0d, CBD0 %0d, sound reset %0d, last address %04x",
                 cyc, cyc * 63.5556e-6 / 61, prompts, blits, sum, want, page, dis, snd_reset, a);
        if ($test$plusargs("delay")) begin if (prompts == 2 && done == 0) $display("PASS real key delay"); else $display("FAIL real key delay"); end
        else if (done == 1 && sum == want && prompts == expected && !snd_reset) $display("PASS boot reaches the main loop"); else $display("FAIL boot");
        $finish;
    end
endmodule

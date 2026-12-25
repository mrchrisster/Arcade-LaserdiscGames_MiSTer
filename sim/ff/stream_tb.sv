// The disc streamer and field decoder at full speed, with models of the card and of DDR3.
//   +first=N +count=N  part of the frame list below
//   +ffd=FILE  disc file with frames 1800-1900   +lat=N  card answer time in us   +hw=N clks per 16-bit word
// Writes shown_N.raw (720x240 RGB) for every field, fields.txt and sound.txt; stream_check.py compares them.
`timescale 1ns/1ps
module stream_tb;
    logic clk = 0, reset = 1; always #6.25 clk = ~clk;
    wire hs, vs, field, fs, ls, act; wire [8:0] line; wire [9:0] px; wire [7:0] py;
    ff_disc_sync sync (.clk, .reset, .hsync(hs), .vsync(vs), .field, .field_start(fs), .line_start(ls), .line, .active(act), .px, .py);
    logic im = 0; logic [63:0] isz = 0; wire [31:0] lba; wire rd; logic ack = 0, bw = 0; logic [12:0] ba = 0; logic [15:0] bd = 0;
    logic busy = 0, rdy = 0; wire [7:0] bc; wire [28:0] da; logic [63:0] dq = 0; wire dr, dw; wire [63:0] dd;
    logic [15:0] fc = 0; logic [16:0] frame = 0; wire [23:0] rgb; wire signed [15:0] l, r; wire mnt, miss, late; wire [5:0] ahead;
    ff_disc_stream dut (.clk, .reset, .img_mounted(im), .img_size(isz), .sd_lba(lba), .sd_rd(rd), .sd_ack(ack), .sd_buff_addr(ba), .sd_buff_dout(bd), .sd_buff_wr(bw),
        .ddr_busy(busy), .ddr_burst(bc), .ddr_addr(da), .ddr_dout(dq), .ddr_ready(rdy), .ddr_rd(dr), .ddr_din(dd), .ddr_we(dw),
        .forecast(fc), .frame, .field, .line_start(ls), .line, .active(act), .px, .py, .rgb, .snd_l(l), .snd_r(r), .mounted(mnt), .ahead, .miss, .late);

    //------------------------------------------------------------ card
    integer f, n, i, lat = 1000, hw = 12, reads = 0; string name; logic [7:0] sec [0:16383];
    initial begin
        if (!$value$plusargs("ffd=%s", name)) name = "test.ffd"; if ($value$plusargs("lat=%d", lat)) ; if ($value$plusargs("hw=%d", hw)) ;
        f = $fopen(name, "rb");
        forever begin
            @(posedge clk);
            if (rd && !ack) begin
                repeat (lat * 80) @(posedge clk);
                n = $fseek(f, lba * 512, 0); n = $fread(sec, f); reads = reads + 1;
                #1 ack = 1; repeat (40) @(posedge clk);
                for (i = 0; i < 8192; i = i + 1) begin
                    #1 ba = i[12:0]; bd = {sec[2*i+1], sec[2*i]}; bw = 1; @(posedge clk); #1 bw = 0; repeat (hw - 1) @(posedge clk);
                end
                #1 ack = 0;
            end
        end
    end
    //------------------------------------------------------------ DDR3: 64 places of 64 KB, random waits
    logic [63:0] mem [0:'h7FFFF]; integer w; logic [28:0] ra; logic [7:0] rc;
    initial forever begin
        @(posedge clk);
        if (dw && !busy) mem[{da[18:0]}] = dd;
        if (dr && !busy) begin
            ra = da; rc = bc; #1 busy = 1; w = 20 + $urandom % 60; repeat (w) @(posedge clk);
            while (rc != 0) begin
                #1 rdy = ($urandom % 4 != 0); dq = rdy ? mem[ra[18:0]] : 64'hX; if (rdy) begin ra = ra + 1; rc = rc - 1; end @(posedge clk);
            end
            #1 rdy = 0; dq = 64'hX; busy = 0;
        end else begin #1 busy = ($urandom % 8 == 0); end
    end
    always @(posedge clk) if ((dr || dw) && !busy && da[28:25] != 4'h3) begin $display("FAIL address %h", da); $finish; end

    //------------------------------------------------------------ player: a frame every two fields, forecast on line 16 of the first field
    localparam int N = 13;
    integer seq [0:N-1] = '{1820, 1821, 1822, 1833, 1834, 1835, 1836, 1880, 1881, 1857, 1858, 1859, 1860}; // the 1880 jump is not forecast
    integer i2, at = 0, stop_at = N, count = 0, fields = 0, misses = 0, lates = 0, o = 0, lg, au;
    logic [9:0] pq [0:6]; logic [7:0] yq [0:6]; logic aq [0:6];
    always @(posedge clk) begin
        if (miss) begin misses = misses + 1; $fdisplay(lg, "miss field %0d frame %0d", fields, frame); end
        if (late) lates = lates + 1;
        if (fs && !reset) begin
            if (o != 0) $fclose(o);
            fields = fields + 1;
        end
        if (ls && line == 1 && !reset && field && fields > 2 && at < stop_at) begin frame = seq[at]; at = at + 1; end
        if (ls && line == 16 && field && at < N && fields > 2 && !(at == stop_at)) begin fc = {8'(seq[at] >> 8), fc[7:0]}; #100 fc = (seq[at] == 1880) ? 16'd1837 : 16'(seq[at]); end
        if (ls && line == 20 && !reset) begin
            o = $fopen($sformatf("shown_%0d.raw", fields), "wb");
            $fdisplay(lg, "field %0d frame %0d half %b ahead %0d misses %0d late %0d reads %0d", fields, frame, field, ahead, misses, lates, reads);
            $fflush(lg);
        end
        pq[0] <= px; yq[0] <= py; aq[0] <= act; for (i2 = 1; i2 < 7; i2 = i2 + 1) begin pq[i2] <= pq[i2-1]; yq[i2] <= yq[i2-1]; aq[i2] <= aq[i2-1]; end
        if (aq[5] && !aq[6] || aq[5] && pq[5] != pq[6]) $fwrite(o, "%c%c%c", rgb[23:16], rgb[15:8], rgb[7:0]);
    end
    always #20833.333 if (!reset) $fdisplay(au, "%0d %0d %0d", fields, l, r);
    initial begin
        lg = $fopen("fields.txt", "w"); au = $fopen("sound.txt", "w");
        if ($value$plusargs("first=%d", at)) ; if ($value$plusargs("count=%d", count)) stop_at = at + count; else count = N - at;
        fc = 16'(seq[at]);
        repeat (100) @(posedge clk); reset = 0; repeat (20) @(posedge clk); #1 isz = 64'd1901 * 49152; im = 1; @(posedge clk); #1 im = 0;
        wait (fields == 2 * count + 3); $display("  %0d fields, %0d reads, %0d misses, %0d late lines", fields, reads, misses, lates); $display("PASS stream ran"); $finish;
    end
endmodule

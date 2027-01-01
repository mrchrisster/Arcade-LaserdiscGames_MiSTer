// monitor_look on one film picture through a real raster, 120 lines of it (131 with blanking, odd like 525); called by run_monitor_look_sim.py, which checks the output.
// +img=<yuv444 720x120 file> +out=<file> +rep=0/1 +sel=0..3 +comp=0/1
`timescale 1ns/1ps
module monitor_look_tb;
    reg clk = 0; always #5 clk = ~clk;
    reg [7:0] img [0:259199]; reg [1023:0] fi, fo; integer f, r, sel, comp, rep, bad = 0, chk = 0;
    reg [11:0] h = 0, v = 0; reg [7:0] y, u, w; reg [25:0] pd [0:3]; reg [3:0] dd; integer k;
    wire [7:0] yo, uo, vo; wire hso, vso, deo; wire [25:0] po;
    wire [11:0] hmax = rep ? 1715 : 857;
    wire [11:0] sx = rep ? pd[3][25:15] : pd[3][25:14], sy = pd[3][13:2];
    wire de = (sx < 720) && (sy < 120);
    wire [19:0] ad = sy * 720 + sx;
    monitor_look dut (.clk, .clk_en(1'b1), .sel(sel[1:0]), .comp(comp[0]), .rep(rep[0]), .phase(h[0]),
        .y_in(de ? img[ad] : 8'd16), .u_in(de ? img[ad+86400] : 8'd128), .v_in(de ? img[ad+172800] : 8'd128),
        .hs_in(sx == 12'd730), .vs_in(sy == 12'd125), .de_in(de), .pos_in({h, v, 1'b0, 1'b0}),
        .y_out(yo), .u_out(uo), .v_out(vo), .hs_out(hso), .vs_out(vso), .de_out(deo), .pos_out(po));
    integer fr = 0; reg hx = 0; always @(posedge clk) hx <= deo ? ~hx : 1'b0;
    wire [11:0] ox = rep ? po[25:15] : po[25:14];
    initial begin
        r = $value$plusargs("img=%s", fi); r = $value$plusargs("out=%s", fo); r = $value$plusargs("rep=%d", rep);
        r = $value$plusargs("sel=%d", sel); r = $value$plusargs("comp=%d", comp);
        f = $fopen(fi, "rb"); r = $fread(img, f); $fclose(f); f = $fopen(fo, "wb");
        for (k = 0; k < 4; k++) pd[k] = {12'd2000, 12'd500, 2'b00}; dd = 0;
    end
    // interlaced order on the 15 kHz raster (v counts 0,2,4.. then 1,3,5..), straight on the other
    always @(posedge clk) begin
        pd[0] <= {h, v, 2'b00}; for (k = 1; k < 4; k++) pd[k] <= pd[k-1];
        if (h != hmax) h <= h + 1;
        else begin
            h <= 0;
            if (!rep) begin if (v == 130) begin v <= 0; fr <= fr + 1; end else v <= v + 1; end
            else if (v == 130) v <= 1; else if (v == 129) begin v <= 0; fr <= fr + 1; end else v <= v + 2;
        end
        if (fr == 0) begin
            if (deo && (!rep || !hx)) $fwrite(f, "%c%c%c", yo, uo, vo);
        end
        else begin $fclose(f); $display("pos %0s", bad ? "FAIL" : "PASS"); $finish; end
        // the raster position must come out 4 clocks after the picture (the RGB converter takes those 4)
        dd <= {dd[2:0], deo};
        if (v > 2 && h == 400) chk <= chk + 1;
        if (v > 2) if (dd[3] !== ((ox < 720) && (po[13:2] < 120))) bad <= bad + 1;
    end
endmodule

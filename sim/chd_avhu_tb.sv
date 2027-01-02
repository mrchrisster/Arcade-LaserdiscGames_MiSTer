`timescale 1ns/1ps

module chd_avhu_tb;
    reg         clk = 1'b0;
    always #6.17 clk = ~clk; // ~81 MHz

    reg         reset      = 1'b1;
    reg         start      = 1'b0;
    reg         abort      = 1'b0;
    reg  [10:0] cfg_width  = 11'd0;
    reg   [9:0] cfg_height = 10'd0;
    reg  [19:0] cfg_vlen   = 20'd0;

    reg   [7:0] in_data    = 8'd0;
    reg         in_valid   = 1'b0;
    wire        in_ready;

    wire  [7:0] out_y0, out_cb, out_y1, out_cr;
    wire  [9:0] out_x_pair;
    wire  [8:0] out_y;
    wire        out_valid;
    reg         out_ready  = 1'b1;

    wire        busy;
    wire        done;
    wire        err;

    avhu_video_dec dut (
        .clk        (clk),
        .reset      (reset),
        .start      (start),
        .abort      (abort),
        .cfg_width  (cfg_width),
        .cfg_height (cfg_height),
        .cfg_vlen   (cfg_vlen),
        .in_data    (in_data),
        .in_valid   (in_valid),
        .in_ready   (in_ready),
        .out_y0     (out_y0),
        .out_cb     (out_cb),
        .out_y1     (out_y1),
        .out_cr     (out_cr),
        .out_x_pair (out_x_pair),
        .out_y      (out_y),
        .out_valid  (out_valid),
        .out_ready  (out_ready),
        .busy       (busy),
        .done       (done),
        .err        (err)
    );

    // Input and expected buffers (up to 400 KB)
    localparam integer MAX_IN  = 450000;
    localparam integer MAX_OUT = 450000;
    reg [7:0] in_mem  [0:MAX_IN-1];
    reg [7:0] exp_mem [0:MAX_OUT-1];

    integer in_pos;
    integer in_len;
    integer out_pos;
    integer exp_len;
    integer diffs;
    integer cyc;
    integer stall_mode;
    reg [31:0] lfsr = 32'h12345678;

    task automatic step_lfsr;
        begin
            lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
        end
    endtask

    task automatic run_field(
        input [8*128-1:0] label,
        input [8*256-1:0] in_file,
        input [8*256-1:0] exp_file,
        input integer     w,
        input integer     h,
        input integer     vlen,
        input integer     check_exact,
        input integer     expect_err,
        input integer     enable_stalls
    );
        integer fd, nread, max_cyc;
        begin
            fd = $fopen(in_file, "rb");
            if (fd == 0) begin
                $display("FAIL [%0s]: cannot open %0s", label, in_file);
                $finish(1);
            end
            nread = $fread(in_mem, fd, 0, vlen);
            $fclose(fd);

            if (check_exact) begin
                fd = $fopen(exp_file, "rb");
                if (fd == 0) begin
                    $display("FAIL [%0s]: cannot open %0s", label, exp_file);
                    $finish(1);
                end
                nread = $fread(exp_mem, fd, 0, w * h * 2);
                $fclose(fd);
            end

            in_pos     = 0;
            in_len     = vlen;
            out_pos    = 0;
            exp_len    = w * h * 2;
            diffs      = 0;
            cyc        = 0;
            stall_mode = enable_stalls;
            max_cyc    = 3000000;

            @(negedge clk);
            cfg_width  = w[10:0];
            cfg_height = h[9:0];
            cfg_vlen   = vlen[19:0];
            start      = 1'b1;
            in_valid   = 1'b0;
            out_ready  = 1'b1;
            @(posedge clk);
            @(negedge clk);
            start      = 1'b0;

            while (!done && cyc < max_cyc) begin
                step_lfsr();
                // Drive input stream
                if (in_pos < in_len && (!stall_mode || (lfsr[2:0] != 3'd0))) begin
                    in_valid = 1'b1;
                    in_data  = in_mem[in_pos];
                end else begin
                    in_valid = 1'b0;
                    in_data  = 8'd0;
                end

                // Drive output ready
                out_ready = (!stall_mode || (lfsr[5:4] != 2'd0));

                @(posedge clk);
                cyc = cyc + 1;

                if (in_valid && in_ready)
                    in_pos = in_pos + 1;

                if (out_valid && out_ready) begin
                    if (check_exact) begin
                        if (out_pos + 3 < exp_len) begin
                            if (out_y0 !== exp_mem[out_pos + 0]) begin
                                if (diffs < 5) $display("  DIFF [%0s] @%0d (y=%0d x=%0d Y0): got %02x exp %02x", label, out_pos, out_y, out_x_pair*2, out_y0, exp_mem[out_pos+0]);
                                diffs = diffs + 1;
                            end
                            if (out_cb !== exp_mem[out_pos + 1]) begin
                                if (diffs < 5) $display("  DIFF [%0s] @%0d (y=%0d x=%0d Cb): got %02x exp %02x", label, out_pos+1, out_y, out_x_pair*2, out_cb, exp_mem[out_pos+1]);
                                diffs = diffs + 1;
                            end
                            if (out_y1 !== exp_mem[out_pos + 2]) begin
                                if (diffs < 5) $display("  DIFF [%0s] @%0d (y=%0d x=%0d Y1): got %02x exp %02x", label, out_pos+2, out_y, out_x_pair*2+1, out_y1, exp_mem[out_pos+2]);
                                diffs = diffs + 1;
                            end
                            if (out_cr !== exp_mem[out_pos + 3]) begin
                                if (diffs < 5) $display("  DIFF [%0s] @%0d (y=%0d x=%0d Cr): got %02x exp %02x", label, out_pos+3, out_y, out_x_pair*2+1, out_cr, exp_mem[out_pos+3]);
                                diffs = diffs + 1;
                            end
                        end
                    end
                    out_pos = out_pos + 4;
                end

                @(negedge clk);
            end

            in_valid  = 1'b0;
            out_ready = 1'b1;

            if (!done) begin
                $display("FAIL [%0s]: HUNG (timeout after %0d cycles, out_pos=%0d/%0d, err=%0d)", label, cyc, out_pos, exp_len, err);
                $finish(1);
            end

            if (check_exact) begin
                if (out_pos != exp_len || diffs != 0 || err != 1'b0) begin
                    $display("FAIL [%0s]: out_pos=%0d/%0d diffs=%0d err=%0d cycles=%0d", label, out_pos, exp_len, diffs, err, cyc);
                    $finish(1);
                end else begin
                    $display("PASS [%0s]: %0dx%0d BIT-EXACT (%0d bytes, %0d cycles, %.1f%% of 81MHz field)",
                             label, w, h, out_pos, cyc, (cyc * 100.0) / 1351351.0);
                end
            end else begin
                if (expect_err && !err) begin
                    $display("FAIL [%0s]: expected err=1 on damaged data, got err=0 (cycles=%0d)", label, cyc);
                    $finish(1);
                end else begin
                    $display("PASS [%0s]: recovered cleanly (done=1, err=%0d, out=%0d bytes, %0d cycles)", label, err, out_pos, cyc);
                end
            end

            repeat (4) @(posedge clk);
        end
    endtask

    // Manifest driven from Python via plusargs or fixed scratch paths
    reg [8*256-1:0] vec_dir;
    integer vlen_t1_0, vlen_t1_104, vlen_t1_105, vlen_is_1000, vlen_sr_1000, vlen_awk, vlen_raw, vlen_trunc, vlen_badhdr, vlen_badtree;

    initial begin
        if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "sim_vec";
        if (!$value$plusargs("VLEN_T1_0=%d", vlen_t1_0)) vlen_t1_0 = 0;
        if (!$value$plusargs("VLEN_T1_104=%d", vlen_t1_104)) vlen_t1_104 = 0;
        if (!$value$plusargs("VLEN_T1_105=%d", vlen_t1_105)) vlen_t1_105 = 0;
        if (!$value$plusargs("VLEN_IS_1000=%d", vlen_is_1000)) vlen_is_1000 = 0;
        if (!$value$plusargs("VLEN_SR_1000=%d", vlen_sr_1000)) vlen_sr_1000 = 0;
        if (!$value$plusargs("VLEN_AWK=%d", vlen_awk)) vlen_awk = 0;
        if (!$value$plusargs("VLEN_RAW=%d", vlen_raw)) vlen_raw = 0;
        if (!$value$plusargs("VLEN_TRUNC=%d", vlen_trunc)) vlen_trunc = 0;
        if (!$value$plusargs("VLEN_BADHDR=%d", vlen_badhdr)) vlen_badhdr = 0;
        if (!$value$plusargs("VLEN_BADTREE=%d", vlen_badtree)) vlen_badtree = 0;

        reset = 1'b1;
        repeat (5) @(posedge clk);
        reset = 1'b0;
        repeat (2) @(posedge clk);

        // 1. Real fields from all 3 CHDs
        run_field("t1.chd field 0 (720x262)",         {vec_dir, "/t1_0.in"},     {vec_dir, "/t1_0.exp"},     720, 262, vlen_t1_0,    1, 0, 0);
        run_field("t1.chd field 104 + stalls",        {vec_dir, "/t1_104.in"},   {vec_dir, "/t1_104.exp"},   720, 262, vlen_t1_104,  1, 0, 1);
        run_field("istellar2.chd field 1000 (720x240)", {vec_dir, "/is_1000.in"}, {vec_dir, "/is_1000.exp"}, 720, 240, vlen_is_1000, 1, 0, 0);
        run_field("starrider.chd field 1000 (760x244)", {vec_dir, "/sr_1000.in"}, {vec_dir, "/sr_1000.exp"}, 760, 244, vlen_sr_1000, 1, 0, 0);

        // 2. Awkward 16-bit max-depth tree + RLE-271 + raw uncompressed
        run_field("awkward 16-bit tree + RLE",        {vec_dir, "/awk.in"},      {vec_dir, "/awk.exp"},      64,  16,  vlen_awk,     1, 0, 1);
        run_field("raw uncompressed YUY2",            {vec_dir, "/raw.in"},      {vec_dir, "/raw.exp"},      64,  16,  vlen_raw,     1, 0, 1);

        // 3. Damaged streams (must never hang!)
        run_field("damaged: bad header byte",         {vec_dir, "/badhdr.in"},   "",                         720, 262, vlen_badhdr,  0, 1, 0);
        run_field("damaged: corrupt tree RLE",        {vec_dir, "/badtree.in"},  "",                         64,  16,  vlen_badtree, 0, 1, 0);
        run_field("damaged: truncated 50% field",     {vec_dir, "/trunc.in"},    "",                         720, 262, vlen_trunc,   0, 0, 0);

        // 4. Recovery check: valid real field immediately after damaged fields!
        run_field("recovery: t1.chd field 105",       {vec_dir, "/t1_105.in"},   {vec_dir, "/t1_105.exp"},   720, 262, vlen_t1_105,  1, 0, 0);

        $display("ALL GATE 3 AVHU VIDEO DECODER TESTS PASSED!");
        $finish(0);
    end
endmodule

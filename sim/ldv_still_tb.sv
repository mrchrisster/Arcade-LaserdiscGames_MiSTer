`timescale 1ns/1ps
// Regression test for still-frame seek loop (Bug A, core 20261227c):
// When ldv_follow issues OP_SEARCH during a still (to correct a 1-frame lag),
// search_cmd_o asserts disc_hold, freezing ldv1000_fw. If ldv1000_fw's
// field_tick is not frozen alongside it, releasing disc_hold shortly before
// frame_tick chops the field short before VBI / jump-back, making ldv_follow
// classify C_PLAY -> STEP_FWD + PLAY -> STOP -> SEARCH forever.
module ldv_still_tb;
    import chip_pool_pkg::*;
`include "ldp_bus.svh"

    localparam [31:0] HZ = 32'd1_000_000;
    reg clk = 0, reset_n = 0, dl = 0, dlw = 0, disc_hold = 0;
    always #500 clk = ~clk; // 1 MHz

    z80_o_t z80_o;
    wire z80_i_t z80_i;
    wire z80_rst_n, search_cmd_o;
    wire [16:0] curr_frame, seek_target_o;
    wire [31:0] dbg_op;

    ldp_top #(.CLK_HZ(HZ)) dut (
        .avld_en(1'b0), .avld_valid(1'b0), .avld_line1718(24'd0), .avld_pic_bin(17'd0), .ext_field_tick(1'b0), .chd_pal_mode(1'b0), .fast_search(1'b0), .clk(clk), .reset_n(reset_n), .player_sel(4'd0),
        .dir_act(1'b0), .dir_op(4'd0), .dir_arg(17'd0), .pr8210_555(1'b0),
        .cmd_stb(1'b0), .cmd_byte(8'hFF), .blip(1'b0),
        .status(), .status_strobe(), .command_strobe(), .ready_n(),
        .frame_valid(), .tx_valid(), .tx_byte(), .tx_pop(1'b0),
        .search_cmd_o(search_cmd_o), .seek_target_o(seek_target_o),
        .play_end_o(), .curr_frame(curr_frame),
        .pause(1'b0), .disc_hold(disc_hold), .playing(), .disc_moving(),
        .spd_q4(), .adv_cnt(), .audio_en(), .dbg_seek_frame(), .dbg_end_frame(), .dbg_flags(),
        .post_seek_frames(4'd3), .stop_tail_frames(4'd0), .clip_end_frame(17'd0),
        .disc_2997(1'b1), .park_frame(17'd1), .status_rd(1'b0),
        .txt_we(), .txt_line(), .txt_col(), .txt_glyph(), .txt_on(), .txt_x(), .txt_y(),
        .ldv_fw_en(1'b1), .cmd_oe(1'b0), .ldv_f2_ack(1'b0), .ldv_f2_mode(1'b0),
        .ldv_fw(), .ldv_squelch(), .dbg_op(dbg_op), .dbg_host(),
        .ioctl_download(dl), .ioctl_index(8'd5), .ioctl_addr(25'd0), .ioctl_dout(8'd0), .ioctl_wr(dlw),
        .z80_i(z80_i), .z80_o(z80_o), .z80_rst_n(z80_rst_n)
    );

    task automatic wr_mem(input [15:0] addr, input [7:0] data);
        begin
            z80_o = '1; z80_o.a = addr; z80_o.dout = data;
            z80_o.mreq_n = 1'b0; z80_o.wr_n = 1'b0;
            repeat (2) @(negedge clk);
            z80_o = '1;
            repeat (2) @(negedge clk);
        end
    endtask

    task automatic wr_io(input [15:0] addr, input [7:0] data);
        begin
            z80_o = '1; z80_o.a = addr; z80_o.dout = data;
            z80_o.iorq_n = 1'b0; z80_o.wr_n = 1'b0;
            repeat (2) @(negedge clk);
            z80_o = '1;
            repeat (2) @(negedge clk);
        end
    endtask

    // Model firmware still: after VBI on field 0, pulse PPI1 PB2 low with dir_out=0 (-1 track)
    reg in_still = 0;
    reg [16:0] still_tgt = 0;
    reg [7:0] jump_dly = 0;
    wire fw_run = reset_n && !disc_hold;
    wire vbi_evt = dut.u_ldv1000_fw.u_mech.fpos_run &&
                   (dut.u_ldv1000_fw.u_mech.fpos == dut.u_ldv1000_fw.u_mech.VBI_AT);
    wire fld_num = dut.u_ldv1000_fw.u_mech.fieldnum;
    wire [16:0] trk = dut.u_ldv1000_fw.u_mech.track;

    always @(posedge clk) begin
        if (!reset_n) begin
            jump_dly <= 8'd0;
        end else if (fw_run) begin
            if (in_still && vbi_evt && !fld_num && trk > still_tgt && jump_dly == 8'd0)
                jump_dly <= 8'd30;
            else if (jump_dly != 8'd0) begin
                if (jump_dly == 8'd1 && trk > still_tgt)
                    jump_dly <= 8'd25; // step back again if track drifted > 1 past still_tgt
                else
                    jump_dly <= jump_dly - 8'd1;
            end
        end
    end

    // Drive PPI1 PB over Z80 memory bus when jump_dly triggers
    always @(posedge clk) begin
        if (fw_run && jump_dly == 8'd20) begin
            z80_o <= '1; z80_o.a <= 16'hC005; z80_o.dout <= 8'h48; // dir_out=0, PB2=0 (-1)
            z80_o.mreq_n <= 1'b0; z80_o.wr_n <= 1'b0;
        end else if (fw_run && jump_dly == 8'd17) begin
            z80_o <= '1;
        end else if (fw_run && jump_dly == 8'd10) begin
            z80_o <= '1; z80_o.a <= 16'hC005; z80_o.dout <= 8'h6C; // idle
            z80_o.mreq_n <= 1'b0; z80_o.wr_n <= 1'b0;
        end else if (fw_run && jump_dly == 8'd7) begin
            z80_o <= '1;
        end
    end

    // Model disc_hold on search_cmd_o: hold ~310 ms, release 100 us before transport frame_tick
    integer hold_cnt = 0;
    always @(posedge clk) begin
        if (!reset_n) begin
            disc_hold <= 1'b0; hold_cnt <= 0;
        end else if (search_cmd_o) begin
            disc_hold <= 1'b1;
            hold_cnt <= 310_000;
        end else if (hold_cnt > 1) begin
            hold_cnt <= hold_cnt - 1;
        end else if (hold_cnt == 1 && dut.u_transport.fcnt == 22'd16580) begin
            hold_cnt <= 0;
            disc_hold <= 1'b0;
        end
    end

    reg [7:0] op_seq = 8'd0;
    integer still_searches = 0, post_search_ops = 0;
    always @(posedge clk) begin
        if (reset_n && dbg_op[31:24] !== op_seq) begin
            op_seq <= dbg_op[31:24];
            if (in_still) begin
                if (still_searches >= 1)
                    post_search_ops = post_search_ops + 1;
                if (dbg_op[20:17] == OP_SEARCH)
                    still_searches = still_searches + 1;
            end
        end
    end

    initial begin
        z80_o = '1;
        repeat (5) @(negedge clk);
        // Download 1 dummy byte to set fw_ready
        dl = 1'b1; dlw = 1'b1; repeat (2) @(negedge clk);
        dlw = 1'b0; dl = 1'b0; repeat (2) @(negedge clk);
        reset_n = 1'b1;
        repeat (5) @(negedge clk);
        // Configure PPI1: all outputs on B and C; PB = 6C (focus+laser on), PC = 0F (video+audio on)
        wr_mem(16'hC007, 8'h90);
        wr_mem(16'hC005, 8'h6C);
        wr_mem(16'hC006, 8'h0F);
        wr_io(16'h0080, 8'hE4); // PLAY status

        // Place head in program area (track 920 = frame 20) and transport playing 1 frame behind
        dut.u_ldv1000_fw.u_mech.track = 17'd920;
        dut.u_transport.curr_frame = 17'd19;
        dut.u_transport.mode = M_PLAY;
        repeat (200_000) @(posedge clk);

        // Enter STILL with transport 2 frames behind head (within TOL=3 -> OP_STOP then OP_SEARCH)
        dut.u_transport.curr_frame = dut.u_ldv1000_fw.u_mech.frame - 17'd2;
        still_tgt = dut.u_ldv1000_fw.u_mech.track;
        in_still = 1'b1;
        wr_io(16'h0080, 8'hE5); // STILL status

        repeat (1_000_000) @(posedge clk);
        if (still_searches !== 1 || post_search_ops !== 0)
            $fatal(1, "FAIL: still frame did not settle (searches=%0d, post_search_ops=%0d)", still_searches, post_search_ops);
        $display("PASS: still settled cleanly (%0d corrective search, 0 follow-up ops)", still_searches);
        $finish;
    end
endmodule

module dpram_dc #(parameter widthad_a=8, width_a=8)(
    input clock_a, clock_b, wren_a, wren_b,
    input [widthad_a-1:0] address_a, address_b,
    input [width_a-1:0] data_a, data_b,
    output [width_a-1:0] q_a, q_b
);
    assign q_a = '0; assign q_b = '0;
endmodule

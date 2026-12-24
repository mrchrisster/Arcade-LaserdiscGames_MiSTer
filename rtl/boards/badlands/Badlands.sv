//============================================================================
// Badlands (Konami / Centuri, 1984) — MC68B09E, SN76489AN, one 64x32 tile plane genlocked to a Pioneer LD-V1000.
//
// Facts come from the board schematics (Centuri 905-4917, 3-30-84) and the game program (disassembly);
// what is still a guess is listed in docs/badlands_board.md.
//
//   0000 R DIP SW2             W sound data latch (LS374, bits wired in reverse order to the SN76489)
//   0800 R DIP SW1             W command latch to the player
//   1000 R player status latch W 1000-1007 LS259 (A0-A2, D0): 0 shoot lamp, 1-2 coin counters, 3 DSPON,
//                                4 NMI-ON, 5 MUT, 6 IRQ-ON, 7 FIRQ-ON
//   1800 R controls            W sound chip write strobe
//   4000-47FF video RAM (2128)  4800-4BFF work RAM (2x 2114, repeated at 4C00)
//   5800 W watchdog             8000-9FFF optional ROM (empty)   C000-FFFF program
//
// Interrupts are LS74s: set by an edge, held off and cleared while their enable is 0.
//   NMI = player command strobe, IRQ = player status strobe, FIRQ = 16V, every 32 lines (music tick).
//============================================================================
module Badlands
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000,
    parameter [31:0] CPU_HZ = 32'd1_789_773,     // 14.31818 MHz / 8 = 2H: CPU E and the sound chip's clock
    parameter  [6:0] P_ADDR = 7'd8,              // clocks after E falls: address taken / read data handed over
    parameter  [6:0] P_DATA = 7'd13              // (smaller in the test bench, whose clock is slow)
)
(
    input                reset,        // active LOW
    input                clk_sys,

    input          [5:0] ctl,          // {shoot, pass (no dialogue), start, service, coin2, coin1} active HIGH
    input         [15:0] dsw,          // dsw[7:0] = SW1 ($0800), dsw[15:8] = SW2 ($0000); active low

    output signed [15:0] sound_l,
    output signed [15:0] sound_r,

    output reg    [15:0] rom_addr,     // shared program ROM: C000-FFFF at 0
    input          [7:0] rom_data,
    output reg    [15:0] gfx_addr,     // shared graphics ROM: tiles 0000-1FFF, colour PROM 2000-201F
    input          [7:0] gfx_data,

    input                pause,
    input                disc_hold,
    input          [3:0] post_seek_frames,
    input                disc_2997,
    input         [16:0] disc_leader,

    output               ld_search_cmd_o,
    output               ld_play_end_o,
    output        [16:0] ld_frame_o,
    output               ld_playing_o,

    // ---- overlay ----
    input         [15:0] ovl_hraw,     // 512-wide raster column
    input         [15:0] ovl_vpos,
    input         [15:0] ovl_vnext,    // ovl_vpos of the next raster line
    output reg    [23:0] ovl_rgb,
    output reg           ovl_opaque,

    output               dbg_led,      // solid once the program has written its control latch

    // ---- high-score file (config/nvram), see rtl/score_keeper.sv ----
    input                nv_download, nv_wr,
    input          [9:0] nv_addr,
    input          [7:0] nv_din,
    output         [7:0] nv_q,
    output               nv_request,

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::ldp_i_t     ldp_0_i,
    input  chip_pool_pkg::ldp_o_t     ldp_0_o,
    output chip_pool_pkg::sn76489_i_t sn76489_0_i,
    input  chip_pool_pkg::sn76489_o_t sn76489_0_o,
    output chip_pool_pkg::ram_i_t     ram0_i,   // video RAM
    input  chip_pool_pkg::ram_o_t     ram0_o,
    output chip_pool_pkg::ram_i_t     ram1_i,   // work RAM
    input  chip_pool_pkg::ram_o_t     ram1_o
);
    //--------------------------------------------------------- clocking ------
    // One bus cycle is CLK_HZ / CPU_HZ clocks (44 or 45). ph counts them; the 6809 gets Q falling at 3/4 and E
    // falling at the end. Everything the CPU sees or drives is registered at fixed counts, so its own long
    // paths have at least 6 clocks (multicycle in sys/sys_top.sdc).
    localparam [31:0] QUARTER = CLK_HZ / CPU_HZ * 32'd3 / 32'd4;
    wire       sk_hold;                                         // score_keeper is copying
    wire       frozen = pause | sk_hold | (disc_hold & ldp_0_o.ldv_fw);   // freeze with the firmware player
    reg [31:0] acc;
    reg  [6:0] ph;
    reg        e_fall, q_fall;
    always @(posedge clk_sys) begin
        e_fall <= 1'b0; q_fall <= 1'b0;
        if (!reset) begin acc <= 32'd0; ph <= 7'd0; end
        else if (!frozen) begin
            ph <= ph + 7'd1;
            q_fall <= (ph == QUARTER[6:0]);
            if (acc + CPU_HZ >= CLK_HZ) begin acc <= acc + CPU_HZ - CLK_HZ; e_fall <= 1'b1; ph <= 7'd0; end
            else acc <= acc + CPU_HZ;
        end
    end

    //--------------------------------------------------------- CPU -----------
    wire [15:0] a_c;  wire [7:0] do_c;  wire rw_c;
    reg  [15:0] a;    reg  [7:0] dq, di;  reg rw;
    reg         stb;                              // one clock per bus cycle, address and data settled
    reg         irq_n, firq_n, nmi_n;
    // Reset is stretched past a few bus cycles: the core samples it on E.
    reg   [7:0] rst_c;  reg cpu_rst_n;
    always @(posedge clk_sys)
        if (!reset) begin rst_c <= 8'd0; cpu_rst_n <= 1'b0; end
        else if (e_fall && !cpu_rst_n) begin rst_c <= rst_c + 8'd1; cpu_rst_n <= (rst_c == 8'd15); end
    mc6809is u_cpu (.CLK(clk_sys), .fallE_en(e_fall), .fallQ_en(q_fall), .D(di), .DOut(do_c), .ADDR(a_c), .RnW(rw_c),
                    .BS(), .BA(), .nIRQ(irq_n), .nFIRQ(firq_n), .nNMI(nmi_n), .AVMA(), .BUSY(), .LIC(),
                    .nHALT(1'b1), .nRESET(cpu_rst_n), .nDMABREQ(1'b1), .RegData());

    reg p8, p13;
    always @(posedge clk_sys) begin
        p8 <= (ph == P_ADDR - 7'd1) & ~frozen;  p13 <= (ph == P_DATA - 7'd1) & ~frozen;
        if (p8) begin a <= a_c; dq <= do_c; rw <= rw_c; rom_addr <= {2'b00, a_c[13:0]}; end
        stb <= p8 & cpu_rst_n;
    end
    wire wr = stb & ~rw;

    //--------------------------------------------------------- decode --------
    wire io     = (a[15:13] == 3'b000);
    wire cs_v   = (a[15:11] == 5'b01000);
    wire cs_r   = (a[15:11] == 5'b01001);
    assign ram0_i.a_addr = {3'd0, a[10:0]};  assign ram0_i.a_we = wr & cs_v;  assign ram0_i.a_din = dq;
    wire        sk_own, sk_we;
    wire [13:0] sk_addr, sk_raddr;
    wire  [7:0] sk_din;
    // Sixteen ranks: 4920-499F, score (3), name (3) and rank (2) each. The loop that copies the defaults ends at E9E6;
    // the program restarts, clears its RAM and copies them again by itself when the player does not answer in time.
    reg  sk_last;
    always @(posedge clk_sys)
        if (!reset) sk_last <= 1'b0;
        else if (wr && cs_r) sk_last <= (a[9:0] == 10'h19F);
    wire sk_trap  = sk_last & rw & (a == 16'hE9E6);
    wire sk_touch = wr & cs_r & (a[9:0] >= 10'h120) & (a[9:0] < 10'h1A0);
    assign ram1_i.a_addr = sk_own ? sk_addr : {4'd0, a[9:0]};  assign ram1_i.a_we = sk_own ? sk_we : wr & cs_r;
    assign ram1_i.a_din  = sk_own ? sk_din : dq;               assign ram1_i.b_addr = sk_raddr;
    assign nv_q = ram1_o.b_q;
    score_keeper #(.N(10'd128), .ID(8'h13), .WORK(14'h0120), .QUIET(CLK_HZ[27:0])) u_scores (
        .clk(clk_sys), .run(reset), .alt(1'b0), .en(1'b1), .trap(sk_trap), .touch(sk_touch), .hold(sk_hold),
        .own(sk_own), .addr(sk_addr), .we(sk_we), .din(sk_din), .q(ram1_o.a_q),
        .nv_download(nv_download), .nv_wr(nv_wr), .nv_addr(nv_addr), .nv_din(nv_din), .nv_raddr(sk_raddr), .request(nv_request)
    );

    reg [7:0] ld_in, io_q;
    always @(posedge clk_sys) begin
        case (a[12:11])
            2'd0: io_q <= dsw[15:8];
            2'd1: io_q <= dsw[7:0];
            2'd2: io_q <= ld_in;
            2'd3: io_q <= {2'b11, ~ctl};
        endcase
        if (p13) di <= a[15:14] == 2'b11 ? rom_data : cs_v ? ram0_o.a_q : cs_r ? ram1_o.a_q : io ? io_q : 8'hFF;
    end

    reg [7:0] snd_lat, ld_cmd;
    reg [7:0] q259;
    reg       seen;
    always @(posedge clk_sys)
        if (!reset) begin snd_lat <= 8'd0; ld_cmd <= 8'hFF; q259 <= 8'd0; seen <= 1'b0; end
        else if (wr && io) case (a[12:11])
            2'd0: snd_lat <= {dq[0], dq[1], dq[2], dq[3], dq[4], dq[5], dq[6], dq[7]};
            2'd1: ld_cmd  <= dq;
            2'd2: begin q259[a[2:0]] <= dq[0]; seen <= 1'b1; end
            default: ;
        endcase
    wire dspon = q259[3], nmi_on = q259[4], mut = q259[5], irq_on = q259[6], firq_on = q259[7];
    assign dbg_led = seen;

    //--------------------------------------------------------- interrupts ----
    wire sstb = ldp_0_o.status_strobe, cstb = ldp_0_o.command_strobe;     // idle high
    reg  sstb_q, cstb_q, v16_q;
    localparam [31:0] LINE_CLKS = CLK_HZ / 32'd15734;
    reg [12:0] lt;  reg [7:0] v;                  // line counter, cleared once per field like the board's
    always @(posedge clk_sys) begin
        sstb_q <= sstb; cstb_q <= cstb; v16_q <= v[4];
        if (!reset) begin
            sstb_q <= 1'b1; cstb_q <= 1'b1; v16_q <= 1'b0; lt <= 13'd0; v <= 8'd0;
            irq_n <= 1'b1; firq_n <= 1'b1; nmi_n <= 1'b1; ld_in <= 8'hFC;
        end else begin
            if (sstb_q & ~sstb) begin lt <= 13'd0; v <= 8'd0; ld_in <= ldp_0_o.status; end
            else if (!frozen) begin
                if (lt == LINE_CLKS[12:0] - 13'd1) begin lt <= 13'd0; v <= v + 8'd1; end else lt <= lt + 13'd1;
            end
            if (!irq_on)  irq_n  <= 1'b1; else if (sstb_q & ~sstb) irq_n  <= 1'b0;
            if (!nmi_on)  nmi_n  <= 1'b1; else if (cstb_q & ~cstb) nmi_n  <= 1'b0;
            if (!firq_on) firq_n <= 1'b1; else if (v[4] & ~v16_q)  firq_n <= 1'b0;
        end
    end

    //--------------------------------------------------------- LD-V1000 ------
    assign ldp_0_i.player_sel = 4'd0;             // PLAYER_LDV1000
    assign ldp_0_i.pr8210_555 = 1'b0;
    assign ldp_0_i.cmd_stb = cstb_q & ~cstb;      // built-in player: the latch as it stands at the strobe
    assign ldp_0_i.cmd_byte = ld_cmd;
    assign ldp_0_i.blip = 1'b0;       assign ldp_0_i.tx_pop = 1'b0;
    assign ldp_0_i.pause = pause;     assign ldp_0_i.disc_hold = disc_hold;
    assign ldp_0_i.post_seek_frames = post_seek_frames;  assign ldp_0_i.disc_2997 = disc_2997;
    assign ldp_0_i.park_frame = disc_leader;  assign ldp_0_i.status_rd = sstb_q & ~sstb;
    assign ldp_0_i.cmd_oe = ~cstb;                // the LS374's output enable is the command strobe
    assign ld_search_cmd_o = ldp_0_o.search_cmd;  assign ld_play_end_o = ldp_0_o.play_end;
    assign ld_frame_o = ldp_0_o.curr_frame;       assign ld_playing_o = ldp_0_o.playing;

    //--------------------------------------------------------- sound ---------
    // $1800 pulls CE low; READY then holds CE and WE for 32 chip clocks. The program writes the data latch
    // ($0000) right after the strobe, inside that window, so the chip takes the new byte.
    reg [4:0] sn_t;  reg sn_go;
    always @(posedge clk_sys)
        if (!reset) begin sn_t <= 5'd0; sn_go <= 1'b0; end
        else begin
            if (wr && io && a[12:11] == 2'd3) sn_t <= 5'd20;
            else if (e_fall && sn_t != 5'd0) sn_t <= sn_t - 5'd1;
            sn_go <= (sn_t == 5'd1) & e_fall;
        end
    assign sn76489_0_i.rst = ~reset;  assign sn76489_0_i.ce = e_fall;
    assign sn76489_0_i.wr_n = ~sn_go; assign sn76489_0_i.cs_n = ~sn_go;  assign sn76489_0_i.din = snd_lat;

    // 1K / 0.033 uF output filter (4.8 kHz): one pole, 1/16 step at CLK/165. MUT = 1 lets the amplifier play.
    localparam [31:0] FDIV = CLK_HZ / 32'd484_850;
    reg [7:0] fd;
    reg signed [20:0] lp;
    wire signed [15:0] sn_x = mut ? {sn76489_0_o.sound, 5'd0} : 16'sd0;
    wire signed [20:0] sn_e = $signed({sn_x[15], sn_x, 4'd0}) - lp;
    always @(posedge clk_sys)
        if (!reset) begin fd <= 8'd0; lp <= 21'sd0; end
        else if (fd != FDIV[7:0] - 8'd1) fd <= fd + 8'd1;
        else begin fd <= 8'd0; lp <= lp + (sn_e >>> 4); end
    assign sound_l = lp[19:4];
    assign sound_r = lp[19:4];

    //--------------------------------------------------------- overlay -------
    // The board counts 7.16 MHz pixels from the end of the disc's sync. Counted from there, the 720-sample
    // picture starts at pixel 21 and the 512-column raster steps 0.746 pixels (3/4 here); line 0 of the
    // picture is tile line 16.
    localparam [8:0] H_OFS = 9'd21;
    localparam [7:0] V_OFS = 8'd16;
    (* ramstyle = "M10K, no_rw_check" *) reg [3:0] lbuf [0:1023];
    reg  [9:0] lb_wa;  reg [3:0] lb_wd;  reg lb_we;
    wire [10:0] h3   = {1'b0, ovl_hraw[8:0], 1'b0} + {2'b00, ovl_hraw[8:0]};
    wire [9:0] lb_ra = {ovl_vpos[0], h3[10:2] + H_OFS};
    reg  [3:0] lb_q;
    always @(posedge clk_sys) begin
        if (lb_we) lbuf[lb_wa] <= lb_wd;
        lb_q <= lbuf[lb_ra];
    end

    // registers, not a RAM: Quartus would move lb_q into its address port and then build lbuf from logic
    (* ramstyle = "logic" *) reg [7:0] pal [0:15];
    localparam [3:0] R_PAL=0, R_PALW=1, R_IDLE=2, R_CODE=3, R_ROM=4, R_GET=5, R_P0=6, R_P1=7;
    reg  [3:0] rs;
    reg  [1:0] rw_t;                              // RAM / ROM wait
    reg [15:0] line_q;
    reg  [7:0] y;
    reg        half;
    reg  [5:0] col;  reg [1:0] bn;
    reg  [3:0] pn;
    reg  [7:0] g;
    reg [10:0] vr_a;
    assign ram0_i.b_addr = {3'd0, vr_a};
    always @(posedge clk_sys) begin
        lb_we <= 1'b0;
        if (!reset) begin rs <= R_PAL; pn <= 4'd0; rw_t <= 2'd0; line_q <= 16'hFFFF; end
        else if (rw_t != 2'd0) rw_t <= rw_t - 2'd1;
        else case (rs)
            R_PAL:  begin gfx_addr <= {12'h200, pn}; rw_t <= 2'd2; rs <= R_PALW; end
            R_PALW: begin pal[pn] <= gfx_data; pn <= pn + 4'd1; rs <= (pn == 4'd15) ? R_IDLE : R_PAL; end
            R_IDLE: if (ovl_vnext != line_q) begin
                line_q <= ovl_vnext; y <= ovl_vnext[7:0] + V_OFS; half <= ovl_vnext[0];
                col <= 6'd0; bn <= 2'd0; rs <= R_CODE;
            end
            R_CODE: begin vr_a <= {y[7:3], col}; rw_t <= 2'd2; rs <= R_ROM; end
            R_ROM:  begin gfx_addr <= {3'b000, ram0_o.b_q, y[2:0], bn}; rw_t <= 2'd2; rs <= R_GET; end
            R_GET:  begin g <= gfx_data; rs <= R_P0; end
            R_P0:   begin lb_we <= 1'b1; lb_wa <= {half, col, bn, 1'b0}; lb_wd <= g[7:4]; rs <= R_P1; end
            R_P1:   begin
                lb_we <= 1'b1; lb_wa <= {half, col, bn, 1'b1}; lb_wd <= g[3:0];
                bn <= bn + 2'd1; rs <= R_ROM;
                if (bn == 2'd3) begin col <= col + 6'd1; rs <= (col == 6'd63) ? R_IDLE : R_CODE; end
            end
            default: rs <= R_IDLE;
        endcase
    end

    wire [7:0] c = pal[lb_q];
    function [7:0] dac(input [2:0] n); dac = (n[0] ? 8'h21 : 8'h00) + (n[1] ? 8'h47 : 8'h00) + (n[2] ? 8'h97 : 8'h00); endfunction
    always @(posedge clk_sys) begin
        ovl_rgb    <= {dac(c[2:0]), dac(c[5:3]), (c[6] ? 8'h51 : 8'h00) + (c[7] ? 8'hAE : 8'h00)};
        ovl_opaque <= (ovl_vpos < 16'd240) && (ovl_hraw < 16'd512) && (dspon || lb_q != 4'd0);  // DSPON hides the disc
    end
endmodule

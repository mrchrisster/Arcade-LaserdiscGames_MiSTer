//============================================================================
// Esh's Aurunmilla (Funai / Gakken, 1984) — Z80, one 32x32 tile plane, a tone, Pioneer LD-V1000.
//
// Facts come from the schematics Matt Ownby reverse engineered from Antonio Nati's board with help from Warren Ondras
// (rev 3, 2021) and from the game program; docs/eshs_aurunmilla_board.md lists what differs from MAME and Daphne.
//
//   0000-3FFF program   E000-E7FF work RAM (battery)   F000-F3FF tile numbers   F400-F7FF attributes
//   IN  F0 coins, starts, test   F1 stick, buttons   F2/F3 nothing fitted   F4 player status latch
//   OUT F4 player command latch
//       F5 misc: 1 tone, 2 hide disc (colour table A7 = 0), 3 hide disc (A7 = 1), 4-7 colour table A8, one per blink rate
//       F8-FF LS259: F8-FD lamps, FE.0 = 0 clears INT, FF.0 = 0 clears NMI
//
// NMI is the player's status strobe, INT the vertical PROM's line F8. Tile attribute: 0-3 colour, 4 tile bit 8,
// 6-7 which of misc bits 4-7 drives A8 (A8 = 0 is the see-through half of the colour PROM: that is how tiles blink).
// Colour PROM: 0-2 red (1K, 470, 220), 3-4 green, 5-6 blue (470, 220), 7 = show the disc.
//============================================================================
module EshsAurunmilla
#(
    parameter [31:0] CLK_HZ = 32'd80_000_000,
    parameter [31:0] CPU_HZ = 32'd3_072_000      // 18.432 MHz / 6
)
(
    input                reset,        // active LOW
    input                clk_sys,

    input          [4:0] in0,          // {test, start2, start1, coin2, coin1} active HIGH
    input          [5:0] in1,          // {action2, action, right, left, down, up} active HIGH
    input                stage7_org,   // 1 = keep the program's wrong frame number (see rom_d)

    output signed [15:0] sound_l,
    output signed [15:0] sound_r,

    output        [15:0] rom_addr,     // shared program ROM, 16K at 0
    input          [7:0] rom_data,
    output reg    [15:0] gfx_addr,     // shared graphics ROM: planes A, B, C at 0000, 1000, 2000, colour PROM 3000-31FF
    input          [7:0] gfx_data,

    // ---- battery RAM file: E400-E7FF, "ESH1" in the last four bytes ----
    input                nv_download, nv_wr,
    input          [9:0] nv_addr,
    input          [7:0] nv_din,
    output         [7:0] nv_q,
    output reg           nv_request,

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

    output               dbg_led,      // solid once the program has written the misc latch

    // ---- shared chip pool (Arcade-LaserdiscGames.sv) ----
    output chip_pool_pkg::z80w_i_t    z80w_0_i,
    input  chip_pool_pkg::z80w_o_t    z80w_0_o,
    output chip_pool_pkg::ldp_i_t     ldp_0_i,
    input  chip_pool_pkg::ldp_o_t     ldp_0_o,
    output chip_pool_pkg::ram_i_t     ram0_i,   // work RAM
    input  chip_pool_pkg::ram_o_t     ram0_o,
    output chip_pool_pkg::ram_i_t     ram1_i,   // video RAM
    input  chip_pool_pkg::ram_o_t     ram1_o
);
    //--------------------------------------------------------- clocking ------
    wire       frozen = pause | (disc_hold & ldp_0_o.ldv_fw);   // freeze with the firmware player
    reg        run;                                             // battery RAM is ready
    reg [31:0] acc;
    reg        ce;
    reg  [1:0] slot;
    always @(posedge clk_sys) begin
        ce <= 1'b0;
        if (!reset) begin acc <= 32'd0; slot <= 2'd0; end
        else if (!frozen && run) begin
            if (acc + CPU_HZ >= CLK_HZ) begin acc <= acc + CPU_HZ - CLK_HZ; ce <= 1'b1; slot <= slot + 2'd1; end
            else acc <= acc + CPU_HZ;
        end
    end

    //--------------------------------------------------------- CPU (shared T80)
    reg         int_n, nmi_n;
    reg   [7:0] din;
    wire [15:0] a    = z80w_0_o.a;
    wire  [7:0] dq   = z80w_0_o.dout;
    wire        mem  = ~z80w_0_o.mreq_n & z80w_0_o.rfsh_n;
    wire        io   = ~z80w_0_o.iorq_n & z80w_0_o.m1_n & (a[7:4] == 4'hF);
    wire        rd   = ~z80w_0_o.rd_n;
    wire        wr   = ~z80w_0_o.wr_n;
    wire        cs_w = mem & (a[15:11] == 5'b11100);
    wire        cs_v = mem & (a[15:11] == 5'b11110);

    // Video RAM is free for the CPU in one window every 8 pixels (4 clocks): WAIT holds it until then.
    reg v_ok;
    always @(posedge clk_sys) if (!reset || !cs_v) v_ok <= 1'b0; else if (ce && slot == 2'd3) v_ok <= 1'b1;

    assign z80w_0_i.ce = ce;        assign z80w_0_i.wait_n = ~cs_v | v_ok;
    assign z80w_0_i.int_n = int_n;  assign z80w_0_i.nmi_n = nmi_n;  assign z80w_0_i.di = din;

    assign rom_addr = {2'b00, a[13:0]};
    // The "game over" clip of stage 7 is stored as pictures 23253 to 23247: it ends before it starts, so the player never
    // plays it. The end should be 23437 (184 pictures, like the others), as in the replacement ROM published in 2017.
    wire [7:0] rom_d = (!stage7_org && a[13:1] == 13'h10AF) ? (a[0] ? 8'h5B : 8'h8D) : rom_data;

    reg  [7:0] ld_in, ld_cmd, misc;
    reg        seen, int_en, nmi_en;
    always @(posedge clk_sys) begin
        din <= 8'hFF;
        if (io) case (a[3:0])
            4'h0: din <= {3'b111, ~in0};
            4'h1: din <= {2'b11, ~in1};
            4'h4: din <= ld_in;
            default: ;
        endcase
        else if (mem) din <= (a[15:14] == 2'b00) ? rom_d : cs_w ? ram0_o.a_q : cs_v ? ram1_o.a_q : 8'hFF;
    end
    always @(posedge clk_sys)
        if (!reset) begin ld_cmd <= 8'hFF; misc <= 8'd0; seen <= 1'b0; int_en <= 1'b0; nmi_en <= 1'b0; end
        else if (io && wr) case (a[3:0])
            4'h4: ld_cmd <= dq;
            4'h5: begin misc <= dq; seen <= 1'b1; end
            4'hE: int_en <= dq[0];
            4'hF: nmi_en <= dq[0];
            default: ;
        endcase
    assign dbg_led = seen;
    wire   hide = misc[2] | misc[3];

    assign ram1_i.a_addr = {3'd0, a[10:0]};  assign ram1_i.a_we = cs_v & wr & run;  assign ram1_i.a_din = dq;

    //--------------------------------------------------------- battery RAM ---
    // A saved file is written here while the core is still in reset. The Z80 waits until the last four bytes have been read
    // back: "ESH1" means this game's own RAM (a saved file, or a reset during play). Otherwise it is set up as
    // 1 coin = 1 credit, 5 lives, attract sound on, no scores; the operator menu changes them (hold TEST at power-on).
    reg  [9:0] ini;
    reg        ini_w;                             // 0 = looking for "ESH1", 1 = filling
    reg  [1:0] iw;
    wire [7:0] ini_d = (ini >= 10'h05F && ini <= 10'h062) ? 8'd1 : (ini == 10'h063) ? 8'd5 : (ini == 10'h065) ? 8'd1 :
                       (ini == 10'h3FC) ? "E" : (ini == 10'h3FD) ? "S" : (ini == 10'h3FE) ? "H" : (ini == 10'h3FF) ? "1" : 8'd0;
    always @(posedge clk_sys) begin
        if (!reset) begin run <= 1'b0; ini <= 10'h3FC; ini_w <= 1'b0; iw <= 2'd0; end
        else if (!run) begin
            if (ini_w) begin ini <= ini + 10'd1; if (&ini) run <= 1'b1; end
            else begin
                iw <= iw + 2'd1;                  // four clocks a byte
                if (iw == 2'd3) begin
                    if (ram0_o.a_q != ini_d) begin ini_w <= 1'b1; ini <= 10'd0; end
                    else begin ini <= ini + 10'd1; if (&ini) run <= 1'b1; end
                end
            end
        end
    end
    wire   cpu_w = cs_w & wr & run;
    assign ram0_i.a_addr = !reset ? {4'd1, nv_addr} : !run ? {4'd1, ini} : {3'd0, a[10:0]};
    assign ram0_i.a_we   = !reset ? (nv_download & nv_wr) : ((ini_w & ~run) | cpu_w);
    assign ram0_i.a_din  = !reset ? nv_din : !run ? ini_d : dq;
    assign ram0_i.b_addr = {4'd1, nv_addr};
    assign nv_q = ram0_o.b_q;

    // Ask for a save one second after the last change to the settings, coin counters or scores (E45F-E5FF).
    localparam [27:0] QUIET = CLK_HZ[27:0];
    reg        w_q, dirty;
    reg [27:0] quiet;
    always @(posedge clk_sys) begin
        nv_request <= 1'b0;  w_q <= cpu_w;
        if (!reset) begin dirty <= 1'b0; quiet <= 28'd0; w_q <= 1'b0; end
        else if (cpu_w && !w_q && a[10:0] >= 11'h45F && a[10:0] < 11'h600 && ram0_o.a_q != dq) begin dirty <= 1'b1; quiet <= QUIET; end
        else if (dirty) begin quiet <= quiet - 28'd1; if (quiet == 28'd0) begin dirty <= 1'b0; nv_request <= 1'b1; end end
    end

    //--------------------------------------------------------- interrupts ----
    // The line counter is loaded at the disc's vertical sync (F1, or F5 while the disc is hidden) and wraps by itself.
    wire sstb = ldp_0_o.status_strobe, cstb = ldp_0_o.command_strobe;     // idle high
    localparam [31:0] LINE_CLKS = CLK_HZ / 32'd15734;
    reg         sstb_q, cstb_q, vint_q;
    reg  [12:0] lt;
    reg   [8:0] v;
    wire        vint = (v[8:1] == 8'hF8);
    wire  [8:0] v_ld = hide ? 9'h0F5 : 9'h0F1;
    always @(posedge clk_sys) begin
        sstb_q <= sstb; cstb_q <= cstb; vint_q <= vint;
        if (!reset) begin
            sstb_q <= 1'b1; cstb_q <= 1'b1; vint_q <= 1'b0; lt <= 13'd0; v <= 9'h0F1;
            int_n <= 1'b1; nmi_n <= 1'b1; ld_in <= 8'hFC;
        end else begin
            if (!sstb) ld_in <= ldp_0_o.status;          // LS373, open while the strobe is low
            if (sstb_q & ~sstb) begin lt <= 13'd0; v <= v_ld; end
            else if (!frozen) begin
                if (lt == LINE_CLKS[12:0] - 13'd1) begin lt <= 13'd0; v <= (v == 9'h1FF) ? v_ld : v + 9'd1; end
                else lt <= lt + 13'd1;
            end
            if (!int_en) int_n <= 1'b1; else if (vint & ~vint_q) int_n <= 1'b0;
            if (!nmi_en) nmi_n <= 1'b1; else if (sstb_q & ~sstb) nmi_n <= 1'b0;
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
    assign ldp_0_i.cmd_oe = ~cstb;                // the latch's output enable is the command strobe
    assign ld_search_cmd_o = ldp_0_o.search_cmd;  assign ld_play_end_o = ldp_0_o.play_end;
    assign ld_frame_o = ldp_0_o.curr_frame;       assign ld_playing_o = ldp_0_o.playing;

    //--------------------------------------------------------- sound ---------
    // Line counter bit 4 (492 Hz) gated by misc bit 1, through 10K / 1.2K and 10 uF.
    reg signed [15:0] tone;
    always @(posedge clk_sys) tone <= (!reset || !misc[1] || frozen) ? 16'sd0 : v[4] ? 16'sd3500 : -16'sd3500;
    assign sound_l = tone;
    assign sound_r = tone;

    //--------------------------------------------------------- overlay -------
    // 6.144 MHz pixels, counted from the leading edge of the disc's horizontal sync (counter loaded with B0). The colour
    // PROM is on from EC to 225, tile column 0 starts at 108. The 512-column raster starts at 231.5 and steps 0.64.
    // Line 0 of the picture is counter line 103.
    localparam [7:0] V_OFS = 8'd3;
    // pixel from tile column 0, 10 fraction bits
    wire [17:0] hp = {ovl_hraw[8:0], 9'd0} + {2'b00, ovl_hraw[8:0], 7'd0} + {5'd0, ovl_hraw[8:0], 4'd0} - 18'd33280;
    wire on_tiles = ovl_hraw >= 16'd51 && ovl_hraw < 16'd451;
    wire on_prom  = ovl_hraw >= 16'd7 && ovl_hraw < 16'd497;

    (* ramstyle = "M10K, no_rw_check" *) reg [7:0] lbuf [0:511];
    reg  [8:0] lb_wa;  reg [7:0] lb_wd, lb_q;  reg lb_we;
    always @(posedge clk_sys) begin
        if (lb_we) lbuf[lb_wa] <= lb_wd;
        lb_q <= lbuf[{ovl_vpos[0], hp[17:10]}];
    end

    localparam [2:0] R_IDLE=0, R_BORD=1, R_CODE=2, R_ATTR=3, R_A=4, R_B=5, R_C=6, R_PIX=7;
    reg  [2:0] rs;
    reg  [1:0] rw_t;                              // RAM / ROM wait
    reg [15:0] line_q;
    reg  [7:0] y, code, at, pa, pb, pc, border;
    reg        half;
    reg  [4:0] col;  reg [2:0] pn;
    reg [10:0] vr_a;
    reg  [7:0] ms;                                // misc latch, held for the line
    assign ram1_i.b_addr = {3'd0, vr_a};
    wire [11:0] ta  = {at[4], code, y[2:0]};
    wire        a8  = ms[{1'b1, at[7:6]}];
    always @(posedge clk_sys) begin
        lb_we <= 1'b0;
        if (!reset) begin rs <= R_IDLE; rw_t <= 2'd0; line_q <= 16'hFFFF; border <= 8'h80; end
        else if (rw_t != 2'd0) rw_t <= rw_t - 2'd1;
        else case (rs)
            R_IDLE: if (ovl_vnext != line_q) begin
                line_q <= ovl_vnext; y <= ovl_vnext[7:0] + V_OFS; half <= ovl_vnext[0]; ms <= misc;
                gfx_addr <= {7'b0011000, 1'b1, misc[3], 7'd0}; rw_t <= 2'd2;      // colour 0: what the empty shift registers show
                col <= 5'd0; rs <= R_BORD;
            end
            R_BORD: begin border <= gfx_data; rs <= R_CODE; vr_a <= {1'b0, y[7:3], col}; rw_t <= 2'd2; end
            R_CODE: begin code <= ram1_o.b_q; vr_a[10] <= 1'b1; rw_t <= 2'd2; rs <= R_ATTR; end
            R_ATTR: begin at <= ram1_o.b_q; gfx_addr <= {4'h0, ram1_o.b_q[4], code, y[2:0]}; rw_t <= 2'd2; rs <= R_A; end
            R_A:    begin pa <= gfx_data; gfx_addr <= {4'h1, ta}; rw_t <= 2'd2; rs <= R_B; end
            R_B:    begin pb <= gfx_data; gfx_addr <= {4'h2, ta}; rw_t <= 2'd2; rs <= R_C; end
            R_C:    begin
                pa <= pa << 1; pb <= pb << 1; pc <= gfx_data << 1; pn <= 3'd0;
                gfx_addr <= {7'b0011000, a8, ms[3], at[3:0], gfx_data[7], pb[7], pa[7]}; rw_t <= 2'd2; rs <= R_PIX;
            end
            R_PIX:  begin
                lb_we <= 1'b1; lb_wa <= {half, col, pn}; lb_wd <= gfx_data;
                pa <= pa << 1; pb <= pb << 1; pc <= pc << 1; pn <= pn + 3'd1;
                gfx_addr[2:0] <= {pc[7], pb[7], pa[7]}; rw_t <= 2'd2;
                if (pn == 3'd7) begin
                    col <= col + 5'd1; vr_a <= {1'b0, y[7:3], col + 5'd1}; rs <= (col == 5'd31) ? R_IDLE : R_CODE;
                end
            end
        endcase
    end

    // Resistors into the video board's terminated input: full red FF, full green and blue E9.
    reg        tq, pq;
    wire [7:0] c = tq ? lb_q : pq ? border : 8'h80;
    function [7:0] dac(input [1:0] n); dac = (n[0] ? 8'h4A : 8'h00) + (n[1] ? 8'h9F : 8'h00); endfunction
    always @(posedge clk_sys) begin
        tq <= on_tiles; pq <= on_prom;
        ovl_rgb    <= {(c[0] ? 8'h21 : 8'h00) + (c[1] ? 8'h47 : 8'h00) + (c[2] ? 8'h97 : 8'h00), dac(c[4:3]), dac(c[6:5])};
        ovl_opaque <= (ovl_vpos < 16'd240) && (ovl_hraw < 16'd512) && (hide || !c[7]);
    end
endmodule

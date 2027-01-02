// =============================================================================
// rv32_subsys.sv — RV32IMC (Hazard3) VLDP Seek + Tremor Audio Subsystem
// =============================================================================
// CPU, Firmware ROM, TCM, D-Cache, and DDR3 ram2 run on clk_rv (40 MHz, exact
// phase-aligned /2 of clk_core = 80 MHz from the same PLL VCO), enabling full
// RV32IMC + single-cycle MUL + single-cycle MULH + branch predictor with huge
// timing margin (~60 MHz Fmax vs 40 MHz target) while keeping CLK_CORE >= 85 MHz.
//
// hps_io SD arbiter, m2v_es_streamer handoff, fb_seek_edge capture, and 44.1 kHz
// audio PCM FIFO run on clk_core (80 MHz) with clean synchronous toggle-pulse
// bridges to/from clk_rv.
// =============================================================================

module rv32_subsys #(
    parameter         FW_HEX      = "rtl/rv32/fw_rom.hex",
    parameter integer CORE_CLK_HZ = 80_000_000
)(
    input  wire        clk_core,       // 80 MHz arcade/hps_io/streamer domain
    input  wire        clk_rv,         // 40 MHz phase-aligned /2 of clk_core
    input  wire        reset,          // core reset (resets CPU + peripherals)
    input  wire        clk_dec,        // 81 MHz mpeg2video domain
    input  wire        mpeg_rst_n,     // active-low reset in clk_dec domain

    // ---- Dedicated DDR3 ram2 (clk_rv = 40 MHz, 320 MB/s peak) ----
    output wire        DDRAM2_CLK,
    output wire [28:0] DDRAM2_ADDR,
    output wire  [7:0] DDRAM2_BURSTCNT,
    output wire        DDRAM2_RD,
    output wire        DDRAM2_WE,
    output wire [63:0] DDRAM2_DIN,
    output wire  [7:0] DDRAM2_BE,
    input  wire [63:0] DDRAM2_DOUT,
    input  wire        DDRAM2_DOUT_READY,
    input  wire        DDRAM2_BUSY,

    // ---- hps_io SD block interface (CLK_CORE, VDNUM = 3) ----
    input  wire  [2:0] img_mounted,
    input  wire [63:0] img_size,
    output wire [31:0] sd_lba_0,
    output wire [31:0] sd_lba_1,
    output wire [31:0] sd_lba_2,
    output wire  [5:0] sd_blk_cnt_0,
    output wire  [5:0] sd_blk_cnt_1,
    output wire  [5:0] sd_blk_cnt_2,
    output wire  [2:0] sd_rd,
    input  wire  [2:0] sd_ack,
    input  wire  [8:0] sd_buff_addr,
    input  wire  [7:0] sd_buff_dout,
    input  wire        sd_buff_wr,

    // ---- m2v_es_streamer DMA interface (CLK_CORE) ----
    output wire        dma_sd_ack,
    output wire        dma_sd_buff_wr,
    input  wire [31:0] dma_sd_lba,
    input  wire  [5:0] dma_sd_blk_cnt,
    input  wire        dma_sd_rd,

    output reg         hdr_wr,
    output reg   [7:0] hdr_addr,
    output reg   [7:0] hdr_wdata,
    output reg   [8:0] hdr_len,
    output reg         dma_start,
    output reg         dma_stop,
    output reg  [31:0] dma_lba,
    output reg   [8:0] dma_byte_off,
    output reg  [31:0] dma_max_bytes,
    output reg         dma_inject_hdr,
    output reg         dma_append_seq_end,
    output reg         cdc_flush,
    output reg         fw_auto_linear,
    input  wire        dma_busy,
    input  wire        dma_eof,

    // ---- mpeg2video control & status (clk_dec domain) ----
    output wire        mpeg_soft_flush_dec,
    output wire        mpeg_vbuf_flush_dec,
    output wire        mpeg_preroll_load_dec,
    output wire  [5:0] mpeg_preroll_cnt_dec,
    output wire        mpeg_fw_pause_dec,
    output wire        mpeg_disp_quiesce_dec,   // LD-FORK (seek hold): MPEG_PAUSE_CTRL[2]
    output wire        mpeg_disp_keep_dec,      // LD-FORK (seek hold): MPEG_PAUSE_CTRL[3]
    input  wire        mpeg_disp_quiesced_dec,  // -> MPEG_STAT[6]
    input  wire        mpeg_preroll_done_dec,
    input  wire        mpeg_preroll_active_dec,
    input  wire        mpeg_busy_dec,
    input  wire        mpeg_video_live_dec,
    input  wire  [5:0] mpeg_dbg_preroll_cnt_dec,
    input  wire [31:0] mpeg_dbg_seek_dec,        // decoder state for a preroll timeout -> MMIO 0x021C

    // ---- Arcade board / LaserDisc transport interface (CLK_CORE) ----
    input  wire [16:0] ld_curr_frame,
    input  wire [16:0] ld_seek_target,   // commanded seek target from ldp_transport, valid with fb_seek_edge
    input  wire [16:0] ld_leader_ovr,    // MRA disc-offset override: [16]=valid, [15:0]=first .m2v frame
    input  wire        fb_seek_edge,
    input  wire        ld_playing,
    input  wire        pause_cpu,
    input  wire        fb_seek_hold,
    input  wire  [7:0] game_mod,
    // Singe save area (MiSTer arcade NVRAM, MRA <nvram index="4" size="4096"/>), clk_core side:
    // Main loads config/nvram/<setname>.nvm here at start and uploads it when it saves.
    input  wire        nv_ioctl_download,
    input  wire        nv_ioctl_upload,
    input  wire  [7:0] nv_ioctl_index,
    input  wire [24:0] nv_ioctl_addr,
    input  wire  [7:0] nv_ioctl_dout,
    input  wire        nv_ioctl_wr,
    output wire  [7:0] nv_ioctl_din,
    output reg         nv_upload_req,   // to hps_io ioctl_upload_req: ask Main to save now
    // Singe overlay plane: scanned through the shared board-overlay path (clk_core)
    input  wire  [9:0] ovl_hraw,
    input  wire        ovl_ce_pix,
    input  wire  [7:0] ovl_sy,
    input  wire  [7:0] ovl_sy_nx,
    output wire [23:0] singe_ovl_rgb,
    output wire        singe_ovl_opaque,
    // Singe gun/mouse input (clk_core; sampled in clk_rv, bits only need to be stable per read)
    input  wire [31:0] singe_pos,   // MMIO 0x0418: mouse delta sums, [27:16] Y, [11:0] X (wrapping)
    input  wire [31:0] singe_btn,   // MMIO 0x041C: [18:16] mouse M/R/L, [15:0] MiSTer joystick 0
    input  wire [31:0] singe_ana,   // MMIO 0x0420: joystick 0 left stick, Y [15:8], X [7:0]
    input  wire  [2:0] ld_squelch,  // MMIO 0x0434: LD-V1000 firmware {video, audio[1:0]} squelch (clk_core level)
    input  wire [31:0] ld_dbg_op,   // MMIO 0x0438: last transport action {cnt, op, arg} (trace)
    input  wire [31:0] ld_dbg_host, // MMIO 0x043C: last non-FF game command byte {cnt, byte} (trace)
    // Last disc frame of the loaded clip (clk_core, quasi-static): MMIO LD_CLIP_END 0x0414
    output reg  [16:0] clip_end,
    // M.A.C.H. 3 target-data buffer (clk_rv): MMIO 0x4000_3000..37FF writes 2 KB as 512 words;
    // TGT_CTRL 0x0440 [1] bank, [0] toggle = "a new packet is in that bank"
    output reg         tgt_we,
    output reg   [8:0] tgt_waddr,
    output reg  [31:0] tgt_wdata,
    output reg         tgt_start_tgl,
    output reg         tgt_bank,
    // Direct laserdisc transport ops for Singe (clk_core): MMIO LD_DIRECT 0x0410
    output reg         ldx_act,
    output reg   [3:0] ldx_op,
    output reg  [16:0] ldx_arg,
    input  wire  [1:0] ch_en,

    output reg         video_ready,
    output reg         disc_2997,
    output reg  [15:0] disc_leader,
    output wire        aud_primed,
    output wire signed [15:0] pcm_l,
    output wire signed [15:0] pcm_r,
    output wire signed [15:0] sfx_pcm_l,
    output wire signed [15:0] sfx_pcm_r,

    // Debug scratch register (for simulation & bring-up)
    output reg  [31:0] dbg_scratch,

    // ---- RV32 -> Arcade Board ioctl_* Injector (CLK_CORE, registered) ----
    output reg         rv_ioctl_download,
    output reg   [7:0] rv_ioctl_index,
    output reg  [24:0] rv_ioctl_addr,
    output reg   [7:0] rv_ioctl_dout,
    output reg         rv_ioctl_wr,
    input  wire        ext_ioctl_wait,
    input  wire        hps_dip_valid,
    input  wire        mra_prog,            // the launcher's ROMs win over the .tar's
    input  wire        hps_ioctl_download,
    output reg         rv_self_rst
);

    assign DDRAM2_CLK = clk_rv;

    // Synchronous reset in clk_rv domain
    reg rst_rv_q = 1'b1;
    always @(posedge clk_rv) rst_rv_q <= reset;
    wire rst_rv = reset | rst_rv_q;

    // =========================================================================
    // 1. Hazard3 RV32IMC Soft-Core (clk_rv = 40 MHz, full MUL/MULH/C/BTB)
    // =========================================================================
    wire [31:0] i_haddr;
    wire        i_hwrite;
    wire  [1:0] i_htrans;
    wire  [2:0] i_hsize;
    wire  [2:0] i_hburst;
    wire  [3:0] i_hprot;
    wire        i_hmastlock;
    wire  [7:0] i_hmaster;
    wire        i_hready;
    wire        i_hresp  = 1'b0;
    wire [31:0] i_hwdata;
    wire [31:0] i_hrdata;

    wire [31:0] d_haddr;
    wire        d_hwrite;
    wire  [1:0] d_htrans;
    wire  [2:0] d_hsize;
    wire  [2:0] d_hburst;
    wire  [3:0] d_hprot;
    wire        d_hmastlock;
    wire  [7:0] d_hmaster;
    wire        d_hexcl;
    wire        d_hready;
    wire        d_hresp  = 1'b0;
    wire        d_hexokay = 1'b0;
    wire [31:0] d_hwdata;
    wire [31:0] d_hrdata;

    hazard3_cpu_2port #(
        .RESET_VECTOR       (32'h0000_0000),
        .MTVEC_INIT         (32'h0000_0000),
        .EXTENSION_A        (0),
        .EXTENSION_C        (1),
        .EXTENSION_M        (1),
        .EXTENSION_ZBA      (0),
        .EXTENSION_ZBB      (0),
        .EXTENSION_ZBC      (0),
        .EXTENSION_ZBS      (0),
        .EXTENSION_ZBKB     (0),
        .EXTENSION_ZIFENCEI (0),
        .EXTENSION_XH3BEXTM (0),
        .EXTENSION_XH3IRQ   (0),
        .EXTENSION_XH3PMPM  (0),
        .EXTENSION_XH3POWER (0),
        .CSR_M_MANDATORY    (0),
        .CSR_M_TRAP         (0),
        .CSR_COUNTER        (0),
        .U_MODE             (0),
        .PMP_REGIONS        (0),
        .DEBUG_SUPPORT      (0),
        .NUM_IRQS           (1),
        .MUL_FAST           (1),
        .MULH_FAST          (1),
        .MULDIV_UNROLL      (1),
        .BRANCH_PREDICTOR   (1),
        .REDUCED_BYPASS     (0)
    ) u_cpu (
        .clk                        (clk_rv),
        .clk_always_on              (clk_rv),
        .rst_n                      (~rst_rv),

        .pwrup_req                  (),
        .pwrup_ack                  (1'b1),
        .clk_en                     (),
        .unblock_out                (),
        .unblock_in                 (1'b0),

        .i_haddr                    (i_haddr),
        .i_hwrite                   (i_hwrite),
        .i_htrans                   (i_htrans),
        .i_hsize                    (i_hsize),
        .i_hburst                   (i_hburst),
        .i_hprot                    (i_hprot),
        .i_hmastlock                (i_hmastlock),
        .i_hmaster                  (i_hmaster),
        .i_hready                   (i_hready),
        .i_hresp                    (i_hresp),
        .i_hwdata                   (i_hwdata),
        .i_hrdata                   (i_hrdata),

        .d_haddr                    (d_haddr),
        .d_hwrite                   (d_hwrite),
        .d_htrans                   (d_htrans),
        .d_hsize                    (d_hsize),
        .d_hburst                   (d_hburst),
        .d_hprot                    (d_hprot),
        .d_hmastlock                (d_hmastlock),
        .d_hmaster                  (d_hmaster),
        .d_hexcl                    (d_hexcl),
        .d_hready                   (d_hready),
        .d_hresp                    (d_hresp),
        .d_hexokay                  (d_hexokay),
        .d_hwdata                   (d_hwdata),
        .d_hrdata                   (d_hrdata),

        .fence_i_vld                (),
        .fence_d_vld                (),
        .fence_rdy                  (1'b1),

        .dbg_req_halt               (1'b0),
        .dbg_req_halt_on_reset      (1'b0),
        .dbg_req_resume             (1'b0),
        .dbg_halted                 (),
        .dbg_running                (),
        .dbg_data0_rdata            (32'd0),
        .dbg_data0_wdata            (),
        .dbg_data0_wen              (),
        .dbg_instr_data             (32'd0),
        .dbg_instr_data_vld         (1'b0),
        .dbg_instr_data_rdy         (),
        .dbg_instr_caught_exception (),
        .dbg_instr_caught_ebreak    (),
        .dbg_sbus_addr              (32'd0),
        .dbg_sbus_write             (1'b0),
        .dbg_sbus_size              (2'd0),
        .dbg_sbus_vld               (1'b0),
        .dbg_sbus_rdy               (),
        .dbg_sbus_err               (),
        .dbg_sbus_wdata             (32'd0),
        .dbg_sbus_rdata             (),

        .mhartid_val                (32'd0),
        .eco_version                (4'd0),
        .irq                        (1'b0),
        .soft_irq                   (1'b0),
        .timer_irq                  (1'b0)
    );

    // =========================================================================
    // 2. 64 KB Dual-Port Firmware ROM (0x0000_0000..0x0000_FFFF, 64 M10Ks)
    // =========================================================================
    reg [31:0] fw_rom [0:16383];
    initial begin
        $readmemh(FW_HEX, fw_rom);
    end

    wire [13:0] d_rom_addr = d_hready ? d_haddr[15:2] : dph_addr[15:2];
    reg  [31:0] d_rom_q;
    reg  [31:0] i_rom_q;
    always @(posedge clk_rv) begin
        i_rom_q  <= fw_rom[i_haddr[15:2]];
        d_rom_q  <= fw_rom[d_rom_addr];
    end

    // =========================================================================
    // 3. AHB5 Data-Port Decode & Byte-Enable Generator (clk_rv)
    // =========================================================================
    wire d_aph_vld  = d_htrans[1];
    wire d_sel_rom  = (d_haddr[31:28] == 4'h0);
    wire d_sel_tcm  = (d_haddr[31:28] == 4'h1);
    wire d_sel_ddr  = (d_haddr[31:28] == 4'h2);
    wire d_sel_mmio = (d_haddr[31:28] == 4'h4);

    reg [3:0] d_aph_be;
    always @* begin
        case (d_hsize[1:0])
            2'b00:   d_aph_be = 4'b0001 << d_haddr[1:0];
            2'b01:   d_aph_be = d_haddr[1] ? 4'b1100 : 4'b0011;
            default: d_aph_be = 4'b1111;
        endcase
    end

    reg        dph_vld;
    reg        dph_write;
    reg [31:0] dph_addr;
    reg  [3:0] dph_be;
    reg  [3:0] dph_sel; // [0]=ROM, [1]=TCM, [2]=DDR, [3]=MMIO

    always @(posedge clk_rv) begin
        if (rst_rv) begin
            dph_vld   <= 1'b0;
            dph_write <= 1'b0;
            dph_addr  <= 32'd0;
            dph_be    <= 4'd0;
            dph_sel   <= 4'd0;
        end else if (d_hready) begin
            dph_vld   <= d_aph_vld;
            dph_write <= d_hwrite;
            dph_addr  <= d_haddr;
            dph_be    <= d_aph_be;
            dph_sel   <= {d_sel_mmio, d_sel_ddr, d_sel_tcm, d_sel_rom};
        end
    end

    // =========================================================================
    // 4. 8 KB Byte-Enabled TCM RAM (0x1000_0000..0x1000_1FFF, 8 M10Ks, clk_rv)
    // =========================================================================
    reg [7:0] tcm_b0 [0:2047];
    reg [7:0] tcm_b1 [0:2047];
    reg [7:0] tcm_b2 [0:2047];
    reg [7:0] tcm_b3 [0:2047];

    wire tcm_we = dph_vld && dph_write && dph_sel[1];
    reg [31:0] tcm_rd_q;
    reg        tcm_byp_vld;
    reg  [3:0] tcm_byp_be;
    reg [31:0] tcm_byp_data;

    always @(posedge clk_rv) begin
        if (tcm_we) begin
            if (dph_be[0]) tcm_b0[dph_addr[12:2]] <= d_hwdata[ 7: 0];
            if (dph_be[1]) tcm_b1[dph_addr[12:2]] <= d_hwdata[15: 8];
            if (dph_be[2]) tcm_b2[dph_addr[12:2]] <= d_hwdata[23:16];
            if (dph_be[3]) tcm_b3[dph_addr[12:2]] <= d_hwdata[31:24];
        end
        if (d_hready) begin
            tcm_rd_q <= {tcm_b3[d_haddr[12:2]], tcm_b2[d_haddr[12:2]],
                         tcm_b1[d_haddr[12:2]], tcm_b0[d_haddr[12:2]]};
            tcm_byp_vld  <= tcm_we && d_aph_vld && d_sel_tcm && (dph_addr[12:2] == d_haddr[12:2]);
            tcm_byp_be   <= dph_be;
            tcm_byp_data <= d_hwdata;
        end
    end

    wire [31:0] d_tcm_q = {
        (tcm_byp_vld && tcm_byp_be[3]) ? tcm_byp_data[31:24] : tcm_rd_q[31:24],
        (tcm_byp_vld && tcm_byp_be[2]) ? tcm_byp_data[23:16] : tcm_rd_q[23:16],
        (tcm_byp_vld && tcm_byp_be[1]) ? tcm_byp_data[15: 8] : tcm_rd_q[15: 8],
        (tcm_byp_vld && tcm_byp_be[0]) ? tcm_byp_data[ 7: 0] : tcm_rd_q[ 7: 0]
    };

    // =========================================================================
    // 5. 16 KB Direct-Mapped D-Cache (posted writes) -> Dedicated DDR3 ram2 (clk_rv = 40 MHz)
    // =========================================================================
    reg         dcache_inv_all;
    wire        ic_fill_req;
    wire [23:5] ic_fill_addr;
    wire        ic_fill_beat;
    wire [63:0] ic_fill_data;
    wire        ic_fill_done;
    wire        ov_fill_req;        // Singe overlay line fetch (singe_overlay, section 5c)
    wire [20:0] ov_fill_qaddr;
    wire        ov_fill_beat, ov_fill_done;
    wire        ddr_dph_ready;
    wire [31:0] ddr_dph_rdata;

    rv32_ddr2_dcache u_dcache (
        .clk             (clk_rv),
        .reset           (rst_rv),
        .inv_all         (dcache_inv_all),

        .aph_valid       (d_aph_vld && d_sel_ddr),
        .aph_write       (d_hwrite),
        .aph_addr        (d_haddr[23:0]),
        .aph_be          (d_aph_be),

        .dph_active      (dph_vld && dph_sel[2]),
        .dph_wdata       (d_hwdata),
        .dph_ready       (ddr_dph_ready),
        .dph_rdata       (ddr_dph_rdata),

        .ddr2_addr       (DDRAM2_ADDR),
        .ddr2_burstcnt   (DDRAM2_BURSTCNT),
        .ddr2_rd         (DDRAM2_RD),
        .ddr2_we         (DDRAM2_WE),
        .ddr2_din        (DDRAM2_DIN),
        .ddr2_be         (DDRAM2_BE),
        .ddr2_dout       (DDRAM2_DOUT),
        .ddr2_dout_ready (DDRAM2_DOUT_READY),
        .ddr2_busy       (DDRAM2_BUSY),

        .ifill_req       (ic_fill_req),
        .ifill_addr      (ic_fill_addr),
        .ifill_beat      (ic_fill_beat),
        .ifill_data      (ic_fill_data),
        .ifill_done      (ic_fill_done),

        .ofill_req       (ov_fill_req),
        .ofill_qaddr     (ov_fill_qaddr),
        .ofill_beat      (ov_fill_beat),
        .ofill_done      (ov_fill_done)
    );

    // =========================================================================
    // 5c. Singe overlay plane (MMIO OVL_CTRL 0x0424, OVL_PAL 0x0428)
    // =========================================================================
    reg         ovl_enable, ovl_front;
    reg         ovl_pal_we;
    reg   [7:0] ovl_pal_idx;
    reg  [23:0] ovl_pal_rgb;
    wire        ovl_shown;
    wire  [7:0] ovl_field_cnt;

    singe_overlay u_singe_ovl (
        .clk_rv      (clk_rv),
        .rst_rv      (rst_rv),
        .enable      (ovl_enable),
        .front       (ovl_front),
        .pal_we      (ovl_pal_we),
        .pal_idx     (ovl_pal_idx),
        .pal_rgb     (ovl_pal_rgb),
        .shown       (ovl_shown),
        .field_cnt   (ovl_field_cnt),
        .ofill_req   (ov_fill_req),
        .ofill_qaddr (ov_fill_qaddr),
        .ofill_beat  (ov_fill_beat),
        .ofill_data  (DDRAM2_DOUT),
        .ofill_done  (ov_fill_done),
        .clk_core    (clk_core),
        .hraw        (ovl_hraw),
        .ce_pix      (ovl_ce_pix),
        .sy          (ovl_sy),
        .sy_nx       (ovl_sy_nx),
        .rgb         (singe_ovl_rgb),
        .opaque      (singe_ovl_opaque)
    );

    assign d_hready = (dph_vld && dph_sel[2]) ? ddr_dph_ready : 1'b1;

    // =========================================================================
    // 5b. 8 KB I-Cache: instruction fetches from the DDR3 window (0x2xxx_xxxx)
    // =========================================================================
    reg         icache_inv_all;
    wire        i_aph_ddr = i_htrans[1] && (i_haddr[31:28] == 4'h2);
    reg         iph_ddr;
    wire        ic_ready;
    wire [31:0] ic_rdata;

    always @(posedge clk_rv) begin
        if (rst_rv)        iph_ddr <= 1'b0;
        else if (i_hready) iph_ddr <= i_aph_ddr;
    end

    rv32_ddr2_icache #(.IDX_W(8)) u_icache (
        .clk        (clk_rv),
        .reset      (rst_rv),
        .inv_all    (icache_inv_all),
        .aph_valid  (i_aph_ddr),
        .aph_addr   (i_haddr[23:0]),
        .dph_active (iph_ddr),
        .dph_ready  (ic_ready),
        .dph_rdata  (ic_rdata),
        .fill_req   (ic_fill_req),
        .fill_addr  (ic_fill_addr),
        .fill_beat  (ic_fill_beat),
        .fill_data  (ic_fill_data),
        .fill_done  (ic_fill_done)
    );

    assign i_hready = iph_ddr ? ic_ready : 1'b1;
    assign i_hrdata = iph_ddr ? ic_rdata : i_rom_q;

    // =========================================================================
    // 6. Dual-Clock 4 KB SD_BUF BRAM (write clk_core, read clk_rv) + SD Arbiter
    // =========================================================================
    reg [7:0] sd_buf_b0 [0:1023];
    reg [7:0] sd_buf_b1 [0:1023];
    reg [7:0] sd_buf_b2 [0:1023];
    reg [7:0] sd_buf_b3 [0:1023];

    // Registers driven in clk_rv, sampled synchronously in clk_core
    reg  [1:0] cpu_sd_slot;
    reg  [2:0] cpu_sd_blk_cnt;
    reg [31:0] cpu_sd_lba;
    reg        rv_sd_req_tgl;
    reg  [2:0] rv_sd_clr_mask;
    reg        rv_sd_clr_tgl;

    // Registers driven in clk_core, sampled synchronously in clk_rv
    reg  [2:0] sd_mounted;
    reg  [2:0] sd_mount_evt;
    reg [63:0] sd_slot_size [0:2];
    reg        cpu_sd_busy;
    reg  [3:0] cpu_sd_sec_idx;

    localparam [1:0]
        ARB_IDLE     = 2'd0,
        ARB_CPU_REQ  = 2'd1,
        ARB_CPU_XFER = 2'd2,
        ARB_DMA      = 2'd3;

    reg [1:0] sd_arb;

    wire cpu_sd_ack = (cpu_sd_slot == 2'd0) ? sd_ack[0] :
                      (cpu_sd_slot == 2'd1) ? sd_ack[1] : sd_ack[2];

    wire cpu_buf_we = (sd_arb == ARB_CPU_XFER) && sd_buff_wr;
    wire [9:0] cpu_buf_waddr = {cpu_sd_sec_idx[2:0], sd_buff_addr[8:2]};

    always @(posedge clk_core) begin
        if (cpu_buf_we) begin
            case (sd_buff_addr[1:0])
                2'd0: sd_buf_b0[cpu_buf_waddr] <= sd_buff_dout;
                2'd1: sd_buf_b1[cpu_buf_waddr] <= sd_buff_dout;
                2'd2: sd_buf_b2[cpu_buf_waddr] <= sd_buff_dout;
                2'd3: sd_buf_b3[cpu_buf_waddr] <= sd_buff_dout;
            endcase
        end
    end

    // =========================================================================
    // 6b. Singe save area: 4 KB, ioctl index 4 on clk_core, RV32 window 0x4000_2000 (clk_rv)
    // =========================================================================
    reg [7:0] nv_b0 [0:1023];
    reg [7:0] nv_b1 [0:1023];
    reg [7:0] nv_b2 [0:1023];
    reg [7:0] nv_b3 [0:1023];
    wire       nv_sel   = (nv_ioctl_index == 8'd4);
    wire       nv_dl_we = nv_ioctl_download && nv_ioctl_wr && nv_sel;
    wire [9:0] nv_a_w   = nv_ioctl_addr[11:2];
    reg  [7:0] nv_qa0, nv_qa1, nv_qa2, nv_qa3;
    reg  [1:0] nv_a_lane;
    always @(posedge clk_core) begin
        if (nv_dl_we && nv_ioctl_addr[1:0] == 2'd0) nv_b0[nv_a_w] <= nv_ioctl_dout;
        else nv_qa0 <= nv_b0[nv_a_w];
    end
    always @(posedge clk_core) begin
        if (nv_dl_we && nv_ioctl_addr[1:0] == 2'd1) nv_b1[nv_a_w] <= nv_ioctl_dout;
        else nv_qa1 <= nv_b1[nv_a_w];
    end
    always @(posedge clk_core) begin
        if (nv_dl_we && nv_ioctl_addr[1:0] == 2'd2) nv_b2[nv_a_w] <= nv_ioctl_dout;
        else nv_qa2 <= nv_b2[nv_a_w];
    end
    always @(posedge clk_core) begin
        if (nv_dl_we && nv_ioctl_addr[1:0] == 2'd3) nv_b3[nv_a_w] <= nv_ioctl_dout;
        else nv_qa3 <= nv_b3[nv_a_w];
        nv_a_lane <= nv_ioctl_addr[1:0];
    end
    assign nv_ioctl_din = (nv_a_lane == 2'd0) ? nv_qa0 : (nv_a_lane == 2'd1) ? nv_qa1 :
                          (nv_a_lane == 2'd2) ? nv_qa2 : nv_qa3;

    // Each port either writes or reads in a cycle (M10K true dual-port has no defined
    // same-port read-during-write). RV32 side: one address per cycle -- the store's
    // (data phase) while one is written, else the next load's (address phase). A load issued
    // in the same cycle as a store to this window would read the store's word; the HAL never
    // mixes them (h_save_load only reads, h_save_store only writes).
    wire       nv_we_b   = dph_vld && dph_write && dph_sel[3] && (dph_addr[15:12] == 4'h2);
    wire [9:0] nv_addr_b = nv_we_b ? dph_addr[11:2] : d_haddr[11:2];
    reg [31:0] nv_rd_q;
    always @(posedge clk_rv) begin
        if (nv_we_b && dph_be[0]) nv_b0[nv_addr_b] <= d_hwdata[ 7: 0];
        else nv_rd_q[ 7: 0] <= nv_b0[nv_addr_b];
    end
    always @(posedge clk_rv) begin
        if (nv_we_b && dph_be[1]) nv_b1[nv_addr_b] <= d_hwdata[15: 8];
        else nv_rd_q[15: 8] <= nv_b1[nv_addr_b];
    end
    always @(posedge clk_rv) begin
        if (nv_we_b && dph_be[2]) nv_b2[nv_addr_b] <= d_hwdata[23:16];
        else nv_rd_q[23:16] <= nv_b2[nv_addr_b];
    end
    always @(posedge clk_rv) begin
        if (nv_we_b && dph_be[3]) nv_b3[nv_addr_b] <= d_hwdata[31:24];
        else nv_rd_q[31:24] <= nv_b3[nv_addr_b];
    end

    // Singe press latch: every button that goes down is remembered until the RV32 reads
    // MMIO 0x0430 (read clears), so a click shorter than the engine's poll interval -- even
    // one made entirely during a blocking seek -- is still reported once.
    reg [18:0] btn_prev = 19'd0, btn_latch = 19'd0;
    wire       btn_rd_clr = dph_vld && !dph_write && dph_sel[3] && (dph_addr[15:0] == 16'h0430) && d_hready;
    always @(posedge clk_rv) begin
        btn_prev  <= singe_btn[18:0];
        btn_latch <= (btn_rd_clr ? 19'd0 : btn_latch) | (singe_btn[18:0] & ~btn_prev);
    end

    // Save request: MMIO 0x042C write -> ~1 ms high on ioctl_upload_req (Main samples the edge)
    reg        rv_save_tgl = 1'b0;
    reg  [2:0] c_save_s = 3'd0;
    reg [16:0] nv_req_cnt = 17'd0;
    always @(posedge clk_core) begin
        c_save_s <= {c_save_s[1:0], rv_save_tgl};
        if (c_save_s[2] ^ c_save_s[1]) nv_req_cnt <= 17'd80000;
        else if (nv_req_cnt != 17'd0)  nv_req_cnt <= nv_req_cnt - 17'd1;
        nv_upload_req <= (nv_req_cnt != 17'd0);
    end

    // RV32 self-reset pulse: MMIO 0x0600[16] write -> 15 clk_core cycles of rv_self_rst
    // (used when switching away from a running Singe game to a newly mounted .tar).
    // rv_self_rst_tgl is NOT reset by rst_rv so resetting RV32 cannot cause a second pulse.
    reg        rv_self_rst_tgl = 1'b0;
    reg  [2:0] c_self_rst_s    = 3'd0;
    reg  [3:0] c_self_rst_cnt  = 4'd0;
    always @(posedge clk_core) begin
        c_self_rst_s <= {c_self_rst_s[1:0], rv_self_rst_tgl};
        if (c_self_rst_s[2] ^ c_self_rst_s[1]) c_self_rst_cnt <= 4'd15;
        else if (c_self_rst_cnt != 4'd0)       c_self_rst_cnt <= c_self_rst_cnt - 4'd1;
        rv_self_rst <= (c_self_rst_cnt != 4'd0);
    end

    reg [31:0] sd_buf_rd_q;
    always @(posedge clk_rv) begin
        if (d_hready) begin
            sd_buf_rd_q <= {sd_buf_b3[d_haddr[11:2]], sd_buf_b2[d_haddr[11:2]],
                            sd_buf_b1[d_haddr[11:2]], sd_buf_b0[d_haddr[11:2]]};
        end
    end

    assign sd_lba_0     = (sd_arb == ARB_DMA) ? dma_sd_lba     : cpu_sd_lba;
    assign sd_lba_1     = cpu_sd_lba;
    assign sd_lba_2     = cpu_sd_lba;
    assign sd_blk_cnt_0 = (sd_arb == ARB_DMA) ? dma_sd_blk_cnt : {3'd0, cpu_sd_blk_cnt};
    assign sd_blk_cnt_1 = {3'd0, cpu_sd_blk_cnt};
    assign sd_blk_cnt_2 = {3'd0, cpu_sd_blk_cnt};

    assign sd_rd[0] = (sd_arb == ARB_DMA)     ? dma_sd_rd :
                      (sd_arb == ARB_CPU_REQ) ? (cpu_sd_slot == 2'd0) : 1'b0;
    assign sd_rd[1] = (sd_arb == ARB_CPU_REQ) ? (cpu_sd_slot == 2'd1) : 1'b0;
    assign sd_rd[2] = (sd_arb == ARB_CPU_REQ) ? (cpu_sd_slot == 2'd2) : 1'b0;

    assign dma_sd_ack     = (sd_arb == ARB_DMA) ? sd_ack[0]  : 1'b0;
    assign dma_sd_buff_wr = (sd_arb == ARB_DMA) ? sd_buff_wr : 1'b0;

    // =========================================================================
    // 7. Audio 44.1 kHz Stereo PCM FIFO (clk_core = 80 MHz, 4096 x 32b)
    // =========================================================================
    reg        rv_aud_wr_tgl;
    reg [31:0] rv_aud_wr_data;
    reg        rv_aud_flush_tgl;
    reg        rv_aud_clr_ur_tgl;

    reg        c_aud_wr_q, c_aud_flush_q, c_aud_clr_ur_q;
    wire       aud_wr_pulse     = (rv_aud_wr_tgl     ^ c_aud_wr_q);
    wire       aud_flush_pulse  = (rv_aud_flush_tgl  ^ c_aud_flush_q);
    wire       aud_clr_ur_pulse = (rv_aud_clr_ur_tgl ^ c_aud_clr_ur_q);

    wire [12:0] aud_level;
    wire        aud_full;
    wire        aud_underrun;

    rv32_audio_fifo #(
        .CORE_CLK_HZ (CORE_CLK_HZ),
        .SAMPLE_HZ   (44_100),
        .PRIME_LVL   (3072)
    ) u_audio_fifo (
        .clk          (clk_core),
        .reset        (reset),
        .wr_en        (aud_wr_pulse),
        .wr_data      (rv_aud_wr_data),
        .flush        (aud_flush_pulse),
        .clr_underrun (aud_clr_ur_pulse),
        .level        (aud_level),
        .full         (aud_full),
        .primed       (aud_primed),
        .underrun     (aud_underrun),
        .play_en      (ld_playing && !fb_seek_hold && !pause_cpu),
        .ch_en        (ch_en),
        .pcm_l        (disc_pcm_l),
        .pcm_r        (disc_pcm_r)
    );

    // Singe sound effects (MMIO SFX_DATA 0x050C, level in AUD_STAT2 0x0510): their own
    // FIFO, which plays over still frames too, summed with the disc audio here.
    wire signed [15:0] disc_pcm_l, disc_pcm_r, sfx_l, sfx_r;
    wire        [11:0] sfx_level;
    reg                sfx_wr;
    reg         [31:0] sfx_wr_data;

    rv32_sfx_fifo #(.CLK_HZ(CORE_CLK_HZ / 2), .SAMPLE_HZ(44_100)) u_sfx_fifo (
        .clk     (clk_rv),
        .reset   (rst_rv),
        .wr_en   (sfx_wr),
        .wr_data (sfx_wr_data),
        .pause   (pause_cpu),
        .level   (sfx_level),
        .pcm_l   (sfx_l),
        .pcm_r   (sfx_r)
    );

    assign sfx_pcm_l = sfx_l;
    assign sfx_pcm_r = sfx_r;

    wire signed [16:0] mix_l = disc_pcm_l + sfx_l;
    wire signed [16:0] mix_r = disc_pcm_r + sfx_r;
    assign pcm_l = (mix_l > 17'sd32767) ? 16'sd32767 : (mix_l < -17'sd32768) ? -16'sd32768 : mix_l[15:0];
    assign pcm_r = (mix_r > 17'sd32767) ? 16'sd32767 : (mix_r < -17'sd32768) ? -16'sd32768 : mix_r[15:0];

    // =========================================================================
    // 8. CDC: clk_rv (40 MHz) <-> clk_dec (81 MHz) for MPEG_CTRL
    // =========================================================================
    reg       t_soft_flush_c, t_vbuf_flush_c, t_preroll_load_c;
    reg [5:0] preroll_cnt_c;
    reg       fw_pause_c;
    reg       disp_quiesce_c, disp_keep_c;
    reg [1:0] disp_quiesce_d, disp_keep_d;

    reg [2:0] s_soft_flush_d, s_vbuf_flush_d;
    reg [3:0] s_preroll_load_d;
    reg [5:0] preroll_cnt_d1, preroll_cnt_d2;
    reg       fw_pause_d1, fw_pause_d2;

    always @(posedge clk_dec or negedge mpeg_rst_n) begin
        if (!mpeg_rst_n) begin
            s_soft_flush_d   <= 3'b000;
            s_vbuf_flush_d   <= 3'b000;
            s_preroll_load_d <= 4'b0000;
            preroll_cnt_d1   <= 6'd0;
            preroll_cnt_d2   <= 6'd0;
            fw_pause_d1      <= 1'b0;
            fw_pause_d2      <= 1'b0;
            disp_quiesce_d   <= 2'b00;
            disp_keep_d      <= 2'b00;
        end else begin
            disp_quiesce_d   <= {disp_quiesce_d[0], disp_quiesce_c};
            disp_keep_d      <= {disp_keep_d[0],    disp_keep_c};
            s_soft_flush_d   <= {s_soft_flush_d[1:0],   t_soft_flush_c};
            s_vbuf_flush_d   <= {s_vbuf_flush_d[1:0],   t_vbuf_flush_c};
            s_preroll_load_d <= {s_preroll_load_d[2:0], t_preroll_load_c};
            preroll_cnt_d1   <= preroll_cnt_c;
            preroll_cnt_d2   <= preroll_cnt_d1;
            fw_pause_d1      <= fw_pause_c;
            fw_pause_d2      <= fw_pause_d1;
        end
    end

    assign mpeg_soft_flush_dec   = s_soft_flush_d[2]   ^ s_soft_flush_d[1];
    assign mpeg_vbuf_flush_dec   = s_vbuf_flush_d[2]   ^ s_vbuf_flush_d[1];
    assign mpeg_preroll_load_dec = s_preroll_load_d[3] ^ s_preroll_load_d[2];
    assign mpeg_preroll_cnt_dec  = preroll_cnt_d2;
    assign mpeg_fw_pause_dec     = fw_pause_d2;
    assign mpeg_disp_quiesce_dec = disp_quiesce_d[1];
    assign mpeg_disp_keep_dec    = disp_keep_d[1];

    reg       pdone_r1, pdone_r2;
    reg       pact_r1,  pact_r2;
    reg       mbusy_r1, mbusy_r2;
    reg       vlive_r1, vlive_r2;
    reg       quies_r1, quies_r2;
    reg [5:0] pcnt_r1,  pcnt_r2;
    reg [31:0] dseek_r1, dseek_r2;

    always @(posedge clk_rv) begin
        if (rst_rv) begin
            pdone_r1 <= 1'b0; pdone_r2 <= 1'b0;
            pact_r1  <= 1'b0; pact_r2  <= 1'b0;
            mbusy_r1 <= 1'b0; mbusy_r2 <= 1'b0;
            vlive_r1 <= 1'b0; vlive_r2 <= 1'b0;
            quies_r1 <= 1'b0; quies_r2 <= 1'b0;
            pcnt_r1  <= 6'd0; pcnt_r2  <= 6'd0;
            dseek_r1 <= 32'd0; dseek_r2 <= 32'd0;
        end else begin
            pdone_r1 <= mpeg_preroll_done_dec;   pdone_r2 <= pdone_r1;
            pact_r1  <= mpeg_preroll_active_dec; pact_r2  <= pact_r1;
            mbusy_r1 <= mpeg_busy_dec;           mbusy_r2 <= mbusy_r1;
            vlive_r1 <= mpeg_video_live_dec;     vlive_r2 <= vlive_r1;
            quies_r1 <= mpeg_disp_quiesced_dec;  quies_r2 <= quies_r1;
            pcnt_r1  <= mpeg_dbg_preroll_cnt_dec; pcnt_r2 <= pcnt_r1;
            dseek_r1 <= mpeg_dbg_seek_dec; dseek_r2 <= dseek_r1;   // a debug snapshot: bits may be read mid-change
        end
    end

    // =========================================================================
    // 9. clk_core (80 MHz) Domain: SD Arbiter, Seek Latch, Pulse Bridges
    // =========================================================================
    reg        rv_hdr_wr_tgl, rv_dma_start_tgl, rv_dma_stop_tgl, rv_cdc_flush_tgl;
    reg        rv_clr_seek_tgl, rv_set_vrdy_tgl, rv_clr_vrdy_tgl;
    reg        rv_ldx_tgl = 1'b0;
    reg [20:0] rv_ldx_word = 21'd0;
    reg  [2:0] c_ldx_sync = 3'd0;
    reg [16:0] rv_clip_end = 17'd0, c_clip_end_s = 17'd0;
    always @(posedge clk_core) begin
        c_clip_end_s <= rv_clip_end;   // written seconds before it matters; two stages settle it
        clip_end     <= c_clip_end_s;
    end

    // LD_DIRECT -> clk_core: the word is written one rv cycle before the toggle flips
    // and is held until the next write, so it is stable when the synced edge arrives.
    always @(posedge clk_core) begin
        c_ldx_sync <= {c_ldx_sync[1:0], rv_ldx_tgl};
        ldx_act    <= c_ldx_sync[2] ^ c_ldx_sync[1];
        if (c_ldx_sync[2] ^ c_ldx_sync[1]) begin
            ldx_op  <= rv_ldx_word[20:17];
            ldx_arg <= rv_ldx_word[16:0];
        end
    end

    reg        c_hdr_wr_q, c_dma_start_q, c_dma_stop_q, c_cdc_flush_q;
    reg        c_sd_req_q, c_sd_clr_q, c_clr_seek_q, c_set_vrdy_q, c_clr_vrdy_q;
    reg        rv_ioctl_dl_r;
    reg  [7:0] rv_ioctl_idx_r;
    reg [24:0] rv_ioctl_addr_r;
    reg        rv_ioctl_addr_tgl;
    reg  [7:0] rv_ioctl_dout_r;
    reg        rv_ioctl_wr_tgl;
    reg        c_ioctl_addr_q, c_ioctl_wr_q;
    reg  [1:0] c_ioctl_hold;
    reg        seek_pending;
    reg [16:0] seek_frame_lat;

    always @(posedge clk_core) begin
        hdr_wr      <= 1'b0;
        dma_start   <= 1'b0;
        dma_stop    <= 1'b0;
        cdc_flush   <= 1'b0;
        rv_ioctl_wr <= 1'b0;

        if (reset) begin
            sd_mount_evt      <= sd_mounted;
            cpu_sd_busy       <= 1'b0;
            cpu_sd_sec_idx    <= 4'd0;
            sd_arb            <= ARB_IDLE;
            seek_pending      <= 1'b0;
            seek_frame_lat    <= 17'd0;
            video_ready       <= 1'b1;

            c_hdr_wr_q        <= 1'b0;
            c_dma_start_q     <= 1'b0;
            c_dma_stop_q      <= 1'b0;
            c_cdc_flush_q     <= 1'b0;
            c_sd_req_q        <= 1'b0;
            c_sd_clr_q        <= 1'b0;
            c_clr_seek_q      <= 1'b0;
            c_set_vrdy_q      <= 1'b0;
            c_clr_vrdy_q      <= 1'b0;
            c_aud_wr_q        <= 1'b0;
            c_aud_flush_q     <= 1'b0;
            c_aud_clr_ur_q    <= 1'b0;

            rv_ioctl_download <= 1'b0;
            rv_ioctl_index    <= 8'd0;
            rv_ioctl_addr     <= 25'd0;
            rv_ioctl_dout     <= 8'd0;
            c_ioctl_addr_q    <= 1'b0;
            c_ioctl_wr_q      <= 1'b0;
            c_ioctl_hold      <= 2'd0;
        end else begin
            // Synchronous 40->80 MHz toggle-to-1-cycle-pulse bridges
            c_hdr_wr_q        <= rv_hdr_wr_tgl;
            c_dma_start_q     <= rv_dma_start_tgl;
            c_dma_stop_q      <= rv_dma_stop_tgl;
            c_cdc_flush_q     <= rv_cdc_flush_tgl;
            c_sd_req_q        <= rv_sd_req_tgl;
            c_sd_clr_q        <= rv_sd_clr_tgl;
            c_clr_seek_q      <= rv_clr_seek_tgl;
            c_set_vrdy_q      <= rv_set_vrdy_tgl;
            c_clr_vrdy_q      <= rv_clr_vrdy_tgl;
            c_aud_wr_q        <= rv_aud_wr_tgl;
            c_aud_flush_q     <= rv_aud_flush_tgl;
            c_aud_clr_ur_q    <= rv_aud_clr_ur_tgl;

            // Registered RV32 -> arcade board ioctl_* injector
            rv_ioctl_download <= rv_ioctl_dl_r;
            rv_ioctl_index    <= rv_ioctl_idx_r;
            c_ioctl_addr_q    <= rv_ioctl_addr_tgl;
            c_ioctl_wr_q      <= rv_ioctl_wr_tgl;

            if (rv_ioctl_wr)
                rv_ioctl_addr <= rv_ioctl_addr + 25'd1;
            if (rv_ioctl_addr_tgl ^ c_ioctl_addr_q)
                rv_ioctl_addr <= rv_ioctl_addr_r;

            if (rv_ioctl_wr_tgl ^ c_ioctl_wr_q) begin
                rv_ioctl_wr   <= 1'b1;
                rv_ioctl_dout <= rv_ioctl_dout_r;
                c_ioctl_hold  <= 2'd2;
            end else if (c_ioctl_hold != 2'd0) begin
                c_ioctl_hold  <= c_ioctl_hold - 2'd1;
            end

            if (rv_hdr_wr_tgl    ^ c_hdr_wr_q)    hdr_wr    <= 1'b1;
            if (rv_dma_start_tgl ^ c_dma_start_q) dma_start <= 1'b1;
            if (rv_dma_stop_tgl  ^ c_dma_stop_q)  dma_stop  <= 1'b1;
            if (rv_cdc_flush_tgl ^ c_cdc_flush_q) cdc_flush <= 1'b1;

            if (rv_sd_clr_tgl ^ c_sd_clr_q)
                sd_mount_evt <= sd_mount_evt & ~rv_sd_clr_mask;
            if (rv_sd_req_tgl ^ c_sd_req_q)
                cpu_sd_busy <= 1'b1;

            if (rv_clr_seek_tgl ^ c_clr_seek_q) seek_pending <= 1'b0;
            if (rv_set_vrdy_tgl ^ c_set_vrdy_q) video_ready  <= 1'b1;
            if (rv_clr_vrdy_tgl ^ c_clr_vrdy_q) video_ready  <= 1'b0;

            // Capture hps_io mount events on slots 0..2
            if (img_mounted[0]) begin
                sd_mounted[0]   <= (img_size != 64'd0);
                sd_mount_evt[0] <= 1'b1;
                sd_slot_size[0] <= img_size;
            end
            if (img_mounted[1]) begin
                sd_mounted[1]   <= (img_size != 64'd0);
                sd_mount_evt[1] <= 1'b1;
                sd_slot_size[1] <= img_size;
            end
            if (img_mounted[2]) begin
                sd_mounted[2]   <= (img_size != 64'd0);
                sd_mount_evt[2] <= 1'b1;
                sd_slot_size[2] <= img_size;
            end

            // Capture LaserDisc seek edge atomically (overrides set_vrdy if same cycle)
            if (fb_seek_edge) begin
                seek_pending   <= 1'b1;
                // Latch the COMMANDED target (Daphne pre_search hands the video player the
                // target frame). ld_curr_frame is still the PRE-seek frame on this cycle:
                // ldp_transport lands curr_frame one clock after search_cmd_o.
                seek_frame_lat <= ld_seek_target;
                video_ready    <= 1'b0;
            end

            // SD arbiter FSM
            case (sd_arb)
                ARB_IDLE: begin
                    if (cpu_sd_busy) begin
                        cpu_sd_sec_idx <= 4'd0;
                        sd_arb         <= ARB_CPU_REQ;
                    end else if (dma_sd_rd) begin
                        sd_arb         <= ARB_DMA;
                    end
                end

                ARB_CPU_REQ: begin
                    if (cpu_sd_ack) begin
                        sd_arb <= ARB_CPU_XFER;
                    end
                end

                ARB_CPU_XFER: begin
                    if (sd_buff_wr && (sd_buff_addr == 9'h1FF)) begin
                        cpu_sd_sec_idx <= cpu_sd_sec_idx + 4'd1;
                    end
                    if (!cpu_sd_ack && (cpu_sd_sec_idx > {1'b0, cpu_sd_blk_cnt})) begin
                        cpu_sd_busy <= 1'b0;
                        sd_arb      <= ARB_IDLE;
                    end
                end

                ARB_DMA: begin
                    if (!dma_sd_rd && !sd_ack[0]) begin
                        sd_arb <= ARB_IDLE;
                    end
                end
            endcase
        end
    end

    initial begin
        sd_mounted      = 3'b000;
        sd_mount_evt    = 3'b000;
        sd_slot_size[0] = 64'd0;
        sd_slot_size[1] = 64'd0;
        sd_slot_size[2] = 64'd0;
    end

    // =========================================================================
    // 10. clk_rv (40 MHz) Domain: MMIO Writes & Reads
    // =========================================================================
    reg [63:0] mtime;
    wire       mmio_we  = dph_vld && dph_write && dph_sel[3];
    wire [15:0] mmio_off = dph_addr[15:0];

    // Track pending SD request locally in clk_rv so SD_STATUS reads busy immediately
    // on the very next instruction after writing SD_CMD!
    reg rv_sd_req_pend;
    always @(posedge clk_rv) begin
        if (rst_rv) begin
            rv_sd_req_pend <= 1'b0;
        end else if (mmio_we && mmio_off == 16'h0104 && d_hwdata[8]) begin
            rv_sd_req_pend <= 1'b1;
        end else if (cpu_sd_busy) begin
            rv_sd_req_pend <= 1'b0;
        end
    end

    // Track pending IOCTL_DATA write locally in clk_rv so IOCTL_STAT[0] (BUSY) is
    // 100% race-free on the very next instruction after writing IOCTL_DATA.
    reg rv_ioctl_wr_pend;
    always @(posedge clk_rv) begin
        if (rst_rv) begin
            rv_ioctl_wr_pend <= 1'b0;
        end else if (mmio_we && mmio_off == 16'h0608) begin
            rv_ioctl_wr_pend <= 1'b1;
        end else if (c_ioctl_hold != 2'd0) begin
            rv_ioctl_wr_pend <= 1'b0;
        end
    end

    always @(posedge clk_rv) begin
        dcache_inv_all <= 1'b0;
        icache_inv_all <= 1'b0;
        ovl_pal_we     <= 1'b0;
        sfx_wr         <= 1'b0;
        tgt_we         <= 1'b0;

        if (rst_rv) begin
            mtime              <= 64'd0;
            dbg_scratch        <= 32'd0;
            cpu_sd_slot        <= 2'd0;
            cpu_sd_blk_cnt     <= 3'd0;
            cpu_sd_lba         <= 32'd0;
            rv_sd_req_tgl      <= 1'b0;
            rv_sd_clr_mask     <= 3'd0;
            rv_sd_clr_tgl      <= 1'b0;

            hdr_addr           <= 8'd0;
            hdr_wdata          <= 8'd0;
            hdr_len            <= 9'd0;
            rv_hdr_wr_tgl      <= 1'b0;
            dma_lba            <= 32'd0;
            dma_byte_off       <= 9'd0;
            dma_max_bytes      <= 32'd0;
            dma_inject_hdr     <= 1'b0;
            dma_append_seq_end <= 1'b0;
            fw_auto_linear     <= 1'b0;
            rv_dma_start_tgl   <= 1'b0;
            rv_dma_stop_tgl    <= 1'b0;
            rv_cdc_flush_tgl   <= 1'b0;

            t_soft_flush_c     <= 1'b0;
            t_vbuf_flush_c     <= 1'b0;
            t_preroll_load_c   <= 1'b0;
            preroll_cnt_c      <= 6'd0;
            fw_pause_c         <= 1'b0;
            disp_quiesce_c     <= 1'b0;
            disp_keep_c        <= 1'b0;

            rv_clr_seek_tgl    <= 1'b0;
            rv_set_vrdy_tgl    <= 1'b0;
            rv_clr_vrdy_tgl    <= 1'b0;
            disc_2997          <= 1'b0;
            disc_leader        <= 16'd0;

            rv_aud_wr_tgl      <= 1'b0;
            rv_aud_wr_data     <= 32'd0;
            rv_aud_flush_tgl   <= 1'b0;
            rv_aud_clr_ur_tgl  <= 1'b0;
            ovl_enable         <= 1'b0;
            ovl_front          <= 1'b0;
            tgt_start_tgl      <= 1'b0;
            tgt_bank           <= 1'b0;

            rv_ioctl_dl_r      <= 1'b0;
            rv_ioctl_idx_r     <= 8'd0;
            rv_ioctl_addr_r    <= 25'd0;
            rv_ioctl_addr_tgl  <= 1'b0;
            rv_ioctl_dout_r    <= 8'd0;
            rv_ioctl_wr_tgl    <= 1'b0;
        end else begin
            mtime <= mtime + 64'd1;

            if (mmio_we) begin
                if (mmio_off[15:8] == 8'h03) begin
                    hdr_addr      <= mmio_off[7:0];
                    rv_hdr_wr_tgl <= ~rv_hdr_wr_tgl;
                    case (mmio_off[1:0])
                        2'd0: hdr_wdata <= d_hwdata[ 7: 0];
                        2'd1: hdr_wdata <= d_hwdata[15: 8];
                        2'd2: hdr_wdata <= d_hwdata[23:16];
                        2'd3: hdr_wdata <= d_hwdata[31:24];
                    endcase
                end else if (mmio_off[15:11] == 5'b0011_0) begin   // 0x3000-0x37FF: target buffer
                    tgt_we    <= 1'b1;
                    tgt_waddr <= mmio_off[10:2];
                    tgt_wdata <= d_hwdata;
                end else begin
                    case (mmio_off)
                        16'h0440: begin                             // TGT_CTRL
                            tgt_bank <= d_hwdata[1];
                            if (d_hwdata[0]) tgt_start_tgl <= ~tgt_start_tgl;
                        end
                        // SYS
                        16'h0008: dbg_scratch    <= d_hwdata;
                        16'h000C: begin
                            dcache_inv_all <= d_hwdata[0];
                            icache_inv_all <= d_hwdata[1];
                        end

                        // SD_CTRL
                        16'h0100: begin
                            rv_sd_clr_mask <= d_hwdata[5:3];
                            rv_sd_clr_tgl  <= ~rv_sd_clr_tgl;
                        end
                        16'h0104: begin
                            cpu_sd_slot    <= d_hwdata[1:0];
                            cpu_sd_blk_cnt <= d_hwdata[4:2];
                            if (d_hwdata[8]) rv_sd_req_tgl <= ~rv_sd_req_tgl;
                        end
                        16'h0108: cpu_sd_lba <= d_hwdata;

                        // MPEG_CTRL
                        16'h0204: begin
                            if (d_hwdata[0]) t_soft_flush_c   <= ~t_soft_flush_c;
                            if (d_hwdata[1]) t_vbuf_flush_c   <= ~t_vbuf_flush_c;
                            if (d_hwdata[2]) rv_cdc_flush_tgl <= ~rv_cdc_flush_tgl;
                            if (d_hwdata[3]) begin
                                preroll_cnt_c    <= d_hwdata[13:8];
                                t_preroll_load_c <= ~t_preroll_load_c;
                            end
                            if (d_hwdata[4]) begin
                                dma_inject_hdr     <= d_hwdata[14];
                                dma_append_seq_end <= d_hwdata[15];
                                rv_dma_start_tgl   <= ~rv_dma_start_tgl;
                            end
                            if (d_hwdata[5]) rv_dma_stop_tgl <= ~rv_dma_stop_tgl;
                        end
                        16'h0208: dma_lba        <= d_hwdata;
                        16'h020C: dma_byte_off   <= d_hwdata[8:0];
                        16'h0210: dma_max_bytes  <= d_hwdata;
                        16'h0214: hdr_len        <= d_hwdata[8:0];
                        16'h0218: begin
                            fw_pause_c     <= d_hwdata[0];
                            disp_quiesce_c <= d_hwdata[2];
                            disp_keep_c    <= d_hwdata[3];
                            fw_auto_linear <= d_hwdata[1];
                        end

                        // LD_BOARD_IF
                        16'h0414: rv_clip_end <= d_hwdata[16:0];   // LD_CLIP_END
                        16'h042C: rv_save_tgl <= ~rv_save_tgl;      // SAVE_REQ
                        16'h0424: begin                             // OVL_CTRL
                            ovl_enable <= d_hwdata[0];
                            ovl_front  <= d_hwdata[1];
                        end
                        16'h0428: begin                             // OVL_PAL: [31:24] index, [23:0] RGB
                            ovl_pal_we  <= 1'b1;
                            ovl_pal_idx <= d_hwdata[31:24];
                            ovl_pal_rgb <= d_hwdata[23:0];
                        end
                        16'h0410: begin   // LD_DIRECT: [20:17] op, [16:0] arg (Singe)
                            rv_ldx_word <= d_hwdata[20:0];
                            rv_ldx_tgl  <= ~rv_ldx_tgl;
                        end
                        16'h0404: begin
                            if (d_hwdata[0]) rv_clr_seek_tgl <= ~rv_clr_seek_tgl;
                            if (d_hwdata[1]) rv_set_vrdy_tgl <= ~rv_set_vrdy_tgl;
                            if (d_hwdata[2]) rv_clr_vrdy_tgl <= ~rv_clr_vrdy_tgl;
                            if (d_hwdata[3]) disc_2997       <= d_hwdata[4];
                            if (d_hwdata[5]) disc_leader     <= d_hwdata[23:8];
                        end

                        // AUDIO_PCM_FIFO
                        16'h0504: begin
                            if (d_hwdata[0]) rv_aud_flush_tgl  <= ~rv_aud_flush_tgl;
                            if (d_hwdata[1]) rv_aud_clr_ur_tgl <= ~rv_aud_clr_ur_tgl;
                        end
                        16'h0508: begin
                            rv_aud_wr_data <= d_hwdata;
                            rv_aud_wr_tgl  <= ~rv_aud_wr_tgl;
                        end
                        16'h050C: begin                             // SFX_DATA
                            sfx_wr      <= 1'b1;
                            sfx_wr_data <= d_hwdata;
                        end

                        // IOCTL Injector (0x0600..0x060C)
                        16'h0600: begin                             // IOCTL_CTRL
                            rv_ioctl_dl_r  <= d_hwdata[0];
                            rv_ioctl_idx_r <= d_hwdata[15:8];
                            if (d_hwdata[16]) rv_self_rst_tgl <= ~rv_self_rst_tgl;
                        end
                        16'h0604: begin                             // IOCTL_ADDR
                            rv_ioctl_addr_r   <= d_hwdata[24:0];
                            rv_ioctl_addr_tgl <= ~rv_ioctl_addr_tgl;
                        end
                        16'h0608: begin                             // IOCTL_DATA
                            rv_ioctl_dout_r <= d_hwdata[7:0];
                            rv_ioctl_wr_tgl <= ~rv_ioctl_wr_tgl;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    // MMIO read mux (clk_rv)
    reg [31:0] mmio_rdata;
    always @* begin
        if (mmio_off[15:12] == 4'h1) begin
            mmio_rdata = sd_buf_rd_q;
        end else if (mmio_off[15:12] == 4'h2) begin
            mmio_rdata = nv_rd_q;
        end else begin
            case (mmio_off)
                16'h0000: mmio_rdata = mtime[31:0];
                16'h0004: mmio_rdata = mtime[63:32];
                16'h0008: mmio_rdata = dbg_scratch;

                16'h0100: mmio_rdata = {22'd0, (sd_arb == ARB_DMA), (cpu_sd_busy | rv_sd_req_pend), 2'd0, sd_mount_evt, sd_mounted};
                16'h0110: mmio_rdata = sd_slot_size[0][31:0];
                16'h0114: mmio_rdata = sd_slot_size[0][63:32];
                16'h0118: mmio_rdata = sd_slot_size[1][31:0];
                16'h011C: mmio_rdata = sd_slot_size[1][63:32];
                16'h0120: mmio_rdata = sd_slot_size[2][31:0];
                16'h0124: mmio_rdata = sd_slot_size[2][63:32];

                16'h0200: mmio_rdata = {18'd0, pcnt_r2, 1'b0, quies_r2, dma_eof, vlive_r2, dma_busy, mbusy_r2, pact_r2, pdone_r2};
                16'h021C: mmio_rdata = dseek_r2;

                16'h0400: mmio_rdata = {game_mod, 3'd0, fb_seek_hold, pause_cpu, ld_playing, seek_pending, ld_curr_frame};
                16'h0408: mmio_rdata = {15'd0, seek_frame_lat};
                16'h040C: mmio_rdata = {15'd0, ld_leader_ovr};
                16'h0418: mmio_rdata = singe_pos;
                16'h041C: mmio_rdata = singe_btn;
                16'h0420: mmio_rdata = singe_ana;
                16'h0430: mmio_rdata = {13'd0, btn_latch};
                16'h0434: mmio_rdata = {29'd0, ld_squelch};
                16'h0438: mmio_rdata = ld_dbg_op;
                16'h043C: mmio_rdata = ld_dbg_host;
                16'h0424: mmio_rdata = {16'd0, ovl_field_cnt, 5'd0, ovl_shown, ovl_front, ovl_enable};

                16'h0500: mmio_rdata = {16'd0, aud_underrun, aud_primed, aud_full, aud_level};
                16'h0510: mmio_rdata = {20'd0, sfx_level};

                16'h0600: mmio_rdata = {16'd0, rv_ioctl_idx_r, 7'd0, rv_ioctl_dl_r};
                16'h0604: mmio_rdata = {7'd0, rv_ioctl_addr};
                16'h060C: mmio_rdata = {28'd0, mra_prog, hps_ioctl_download, hps_dip_valid,
                                        (rv_ioctl_wr_pend | (c_ioctl_hold != 2'd0) | ext_ioctl_wait)};

                default:  mmio_rdata = 32'd0;
            endcase
        end
    end

    assign d_hrdata = dph_sel[0] ? d_rom_q       :
                      dph_sel[1] ? d_tcm_q       :
                      dph_sel[2] ? ddr_dph_rdata :
                      dph_sel[3] ? mmio_rdata    : 32'd0;

endmodule

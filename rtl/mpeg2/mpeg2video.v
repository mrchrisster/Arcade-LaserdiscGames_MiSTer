/* 
 * mpeg2video.v
 * 
 * Copyright (c) 2007 Koen De Vleeschauwer. 
 * 
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND 
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE 
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE 
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE 
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL 
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS 
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) 
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT 
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY 
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF 
 * SUCH DAMAGE.
 */

/*
 *
 * MPEG-2 License Notice
 * 
 * Commercial implementations of MPEG-1 and MPEG-2 video, including shareware,
 * are subject to royalty fees to patent holders.  Many of these patents are
 * general enough such that they are unavoidable regardless of implementation
 * design.
 *
 * "MPEG-2 INTERMEDIATE PRODUCT. USE OF THIS PRODUCT IN ANY MANNER THAT COMPLIES
 * WITH THE MPEG-2 STANDARD IS EXPRESSLY PROHIBITED WITHOUT A LICENSE UNDER 
 * APPLICABLE PATENTS IN THE MPEG-2 PATENT PORTFOLIO, WHICH LICENSE IS AVAILABLE 
 * FROM MPEG LA, L.L.C., 250 STELLE STREET, SUITE 300, DENVER, COLORADO 80206."
 *
 */

/*
 * Stripped MPEG-2 elementary-stream video decoder for Arcade-LaserdiscGames_MiSTer.
 * Derived from mpeg2fpga + owenb321/MiSTer_DVD with DVD-only PTS/STC/CC/overscan/
 * vertical-letterbox/OSD subsystems removed for LaserDisc .m2v playback.
 */

`include "timescale.v"

`undef CHECK
`ifdef __IVERILOG__
`define CHECK 1
`endif

module mpeg2video #(
    parameter integer CAD_SIM_SHIFT = 0       // 0 in synthesis; >0 scales cadence period by 2^-N for fast short-raster sim
)(
    input            clk,                     // 81 MHz compute clock (3 * 27 MHz)
    input            mem_clk,                 // 90 MHz DDR3 burst-bridge clock
    input            dot_clk,                 // 27 MHz video dot clock
    input            dot_ce,                  // video pipeline clock enable (1'b1)
    input            rst,                     // active-low reset

    /* MPEG-2 elementary stream input (clk domain) */
    input       [7:0]stream_data,
    input            stream_valid,
    output reg       busy,

    /* Register file access (clk domain — modeline & trick control) */
    input       [3:0]reg_addr,
    input            reg_wr_en,
    input      [31:0]reg_dta_in,
    input            reg_rd_en,
    output     [31:0]reg_dta_out,

    /* Transport / seek / display control (clk domain) */
    input            pause,                   // freeze frame + cadence + suppress watchdog
    input            step_req,                // advance 1 frame while paused
    input            freeze_wd,               // suppress watchdog on still/EOF
    input            vbuf_flush,              // discard circular VBUF + arm open-GOP realign
    input            soft_flush,              // decode-pipeline soft reset (preserves regfile)
    // LD-FORK (seek hold): around a seek's soft_flush the firmware raises disp_quiesce
    // (no new display field scan starts; disp_quiesced reports no display read in flight),
    // then disp_keep, which keeps the display path out of the reset and restarts the
    // decoder on the four frame slots that are NOT on screen. The picture stays up.
    input            disp_quiesce,
    input            disp_keep,
    output           disp_quiesced,
    input            preroll_load,            // 1-cycle pulse: load preroll_cnt & arm seek landing
    input       [4:0]spd_q4,                  // LD variable speed: PLAY speed, q4 (4 = 1x), synchronised to clk
    input       [7:0]adv_cnt,                 // LD variable speed: wrapping count of disc frames PLAY advanced
    input       [5:0]preroll_cnt_in,          // number of decoded pictures to discard (0..63)
    output           preroll_active,          // 1 while preroll_cnt > 0
    output reg       preroll_done,            // 1 once target picture is decoded & latched into display
    output      [5:0]dbg_preroll_cnt,         // live preroll skip counter tap
    output      [31:0]dbg_seek,               // LD-FORK (flush-only seek): decoder state for a preroll timeout
    input            disp_hfill_en,           // 15 kHz CRT horizontal stretch (<720 -> 720)
    input       [1:0]disp_vscale_mode,        // 0 = 1:1, 2 = SIF 2x vertical line repeat, 3 = 240p decimate
    input       [2:0]mon_sel,                 // LD-FORK (monitor look): [1:0] 1 = Electrohome, 2 = Wells-Gardner, else off; [2] composite; menu only, synced inside
    input       [3:0]disp_shrink,             // LD-FORK (CRT scale): k = 0..14, picture = (120-k)/120; 0 = off. Needs a 720-dot line

    /* Status & stream geometry taps (clk domain) */
    output           error,
    output           interrupt,
    output           watchdog_rst,
    output           sync_rst_out,
    output     [13:0]horizontal_size_out,
    output     [13:0]vertical_size_out,
    output      [3:0]aspect_ratio_out,
    output      [3:0]frame_rate_code_out,
    output           video_live,
    output      [7:0]dbg_vbuf_fill,
    output     [15:0]dbg_pickups,

    /* RGB & sync output (dot_clk domain) */
    output      [7:0]r,
    output      [7:0]g,
    output      [7:0]b,
    output      [7:0]y,
    output      [7:0]u,
    output      [7:0]v,
    output           pixel_en,
    output           h_sync,
    output           v_sync,
    output           c_sync,
    output     [11:0]h_pos,                   // raw syncgen position
    output     [11:0]v_pos,                   // raw syncgen position
    output     [11:0]h_pos_aligned,           // cycle-aligned with r/g/b/pixel_en
    output     [11:0]v_pos_aligned,           // cycle-aligned with r/g/b/pixel_en
    output           h_blank_aligned,         // cycle-aligned horizontal blank
    output           v_blank_aligned,         // cycle-aligned vertical blank

    /* Memory controller interface (mem_clk domain -> mem_shim_burst) */
    output      [1:0]mem_req_rd_cmd,
    output     [21:0]mem_req_rd_addr,
    output     [63:0]mem_req_rd_dta,
    input            mem_req_rd_en,
    output           mem_req_rd_valid,
    input      [63:0]mem_res_wr_dta,
    input            mem_res_wr_en,
    output           mem_res_wr_almost_full
);

  wire             mem_res_wr_full;

  /* reset signals */
  wire             sync_rst;
  wire             mem_rst;
  wire             dot_rst;
  wire             hard_rst;

  /* watchdog timer */
  wire        [7:0]watchdog_interval;
  wire             watchdog_interval_wr;
  wire             watchdog_status_rd;
  wire             watchdog_status;

  /* vbuf_write - vbw fifo interface */
  wire  [63:0]vbw_wr_dta;
  wire        vbw_wr_en;
  wire        vbw_wr_full;
  wire        vbw_wr_almost_full;

  /* vbw fifo - framestore interface */
  wire  [63:0]vbw_rd_dta;
  wire        vbw_rd_en;
  wire        vbw_rd_valid;
  wire        vbw_rd_empty;
  wire        vbw_rd_almost_empty;

  /* framestore - vbr fifo interface */
  wire  [63:0]vbr_wr_dta;
  wire        vbr_wr_en;
  wire        vbr_wr_ack;
  wire        vbr_wr_full;
  wire        vbr_wr_almost_full;

  /* vbr fifo - getbits fifo interface */
  wire  [63:0]vbr_rd_dta;
  wire        vbr_rd_en;
  wire        vbr_rd_valid;
  wire        vbr_rd_almost_empty;
  wire        vbr_rd_empty;

  /* getbits_fifo - vld interface */
  wire  [4:0]advance;
  wire       align;
  wire [23:0]getbits;
  wire       signbit;
  wire       getbits_valid;
  wire       wait_state;
  wire       vld_en;

  /* vld - rld_fifo interface */
  wire  [5:0]dct_coeff_wr_run;
  wire [11:0]dct_coeff_wr_signed_level;
  wire       dct_coeff_wr_end;
  wire       rld_wr_almost_full;
  wire       rld_wr_en;
  wire       rld_wr_overflow;
  wire  [1:0]rld_cmd_wr;
  wire  [4:0]quantiser_scale_code;
  wire       alternate_scan;
  wire       q_scale_type;
  wire       macroblock_intra;
  wire  [1:0]intra_dc_precision;
  wire       mpeg1_es;

  wire       mpeg1_es_rd;
  wire  [7:0]quant_wr_data_wr;
  wire  [5:0]quant_wr_addr_wr;
  wire       quant_rst_wr;
  wire       quant_wr_intra_wr;
  wire       quant_wr_non_intra_wr;
  wire       quant_wr_chroma_intra_wr;
  wire       quant_wr_chroma_non_intra_wr;

  /* rld_fifo - rld interface */
  wire  [5:0]dct_coeff_rd_run;
  wire [11:0]dct_coeff_rd_signed_level;
  wire       dct_coeff_rd_end;
  wire       alternate_scan_rd;
  wire       q_scale_type_rd;
  wire       macroblock_intra_rd;
  wire  [1:0]intra_dc_precision_rd;
  wire  [4:0]quantiser_scale_code_rd;
  wire  [7:0]quant_wr_data_rd;
  wire  [5:0]quant_wr_addr_rd;
  wire       quant_rst_rd;
  wire       quant_wr_intra_rd;
  wire       quant_wr_non_intra_rd;
  wire       quant_wr_chroma_intra_rd;
  wire       quant_wr_chroma_non_intra_rd;
  wire  [1:0]rld_cmd_rd;
  wire       rld_rd_en;
  wire       rld_rd_valid;

  /* quantiser ram - rld interface */
  wire       quant_rst;
  wire  [5:0]quant_rd_addr;
  wire  [7:0]quant_rd_intra_data;
  wire  [7:0]quant_rd_non_intra_data;
  wire  [7:0]quant_wr_data;
  wire  [5:0]quant_wr_addr;
  wire       quant_wr_en_intra;
  wire       quant_wr_en_non_intra;
  wire       quant_wr_en_chroma_intra;
  wire       quant_wr_en_chroma_non_intra;
  wire       quant_alternate_scan;

  /* idct - rld interface */
  wire [11:0]iquant_level;
  wire       iquant_eob;
  wire       iquant_valid;

  /* idct - idct_fifo interface */
  wire  [8:0]idct_data;
  wire       idct_eob;
  wire       idct_valid;

  /* idct_fifo - motcomp interface */
  wire             idct_fifo_almost_full;
  wire             idct_fifo_overflow;
  wire             idct_rd_dta_valid;
  wire             idct_rd_dta_empty;
  wire             idct_rd_dta_en;
  wire       [71:0]idct_rd_dta;

  /* vld - motcomp interface */
  wire         [2:0]picture_coding_type;
  wire         [1:0]picture_structure;
  wire         [1:0]motion_type;
  wire              dct_type;
  wire        [12:0]macroblock_address;
  wire              macroblock_motion_forward;
  wire              macroblock_motion_backward;
  wire         [7:0]mb_width;
  wire         [7:0]mb_height;
  wire              motion_vert_field_select_0_0;
  wire              motion_vert_field_select_0_1;
  wire              motion_vert_field_select_1_0;
  wire              motion_vert_field_select_1_1;
  wire              second_field;
  wire              update_picture_buffers;

  wire              flags_commit;
  wire              pic_informative;
  wire              informative_commit;
  wire              output_informative;
  wire              last_frame;
  wire         [1:0]chroma_format;
  wire              motion_vector_valid;
  wire signed [12:0]pmv_0_0_0;
  wire signed [12:0]pmv_0_0_1;
  wire signed [12:0]pmv_1_0_0;
  wire signed [12:0]pmv_1_0_1;
  wire signed [12:0]pmv_0_1_0;
  wire signed [12:0]pmv_0_1_1;
  wire signed [12:0]pmv_1_1_0;
  wire signed [12:0]pmv_1_1_1;
  wire signed [12:0]dmv_0_0;
  wire signed [12:0]dmv_0_1;
  wire signed [12:0]dmv_1_0;
  wire signed [12:0]dmv_1_1;
  wire              mvec_wr_almost_full;
  wire              motcomp_busy;
  wire              motcomp_recon_idle;

  wire        [3:0]aspect_ratio_information;
  wire       [13:0]horizontal_size;
  wire       [13:0]vertical_size;
  wire       [13:0]display_horizontal_size;
  wire       [13:0]display_vertical_size;

  wire             vld_err;
  wire        [3:0]frame_rate_code;
  wire        [1:0]frame_rate_extension_n;
  wire        [4:0]frame_rate_extension_d;

  assign vertical_size_out   = vertical_size;
  assign horizontal_size_out = horizontal_size;
  assign aspect_ratio_out    = aspect_ratio_information;
  assign frame_rate_code_out = frame_rate_code;
  assign error               = vld_err;

  /* syncgen - mixer interface */
  wire             pixel_en_gen;
  wire             h_sync_gen;
  wire             v_sync_gen;
  wire             h_blank_gen;
  wire             v_blank_gen;

  /* vld - yuv2rgb interface */
  wire        [7:0]matrix_coefficients;

  /* resample - hstretch - pixel queue interface */
  wire        [7:0]y_resample;
  wire        [7:0]u_resample;
  wire        [7:0]v_resample;
  wire        [7:0]osd_resample;
  wire        [2:0]position_resample;
  wire             pixel_wr_en;
  wire             pixel_wr_almost_full;

  wire        [7:0]y_hs, u_hs, v_hs, osd_hs;
  wire        [2:0]position_hs;
  wire             pixel_wr_en_hs;
  wire             pixel_wr_almost_full_hs;
  wire             pixel_wr_full;
  wire             pixel_wr_overflow;

  /* pixel queue - mixer interface */
  wire        [7:0]y_pqueue;
  wire        [7:0]u_pqueue;
  wire        [7:0]v_pqueue;
  wire        [7:0]osd_pqueue;
  wire        [2:0]position_pqueue;
  wire             pixel_rd_en_pqueue;
  wire             pixel_rd_empty_pqueue;
  wire             pixel_rd_valid_pqueue;
  wire             pixel_rd_underflow_pqueue;

  /* mixer - yuv2rgb interface (OSD bypassed directly) */
  wire        [7:0]y_mixer;
  wire        [7:0]u_mixer;
  wire        [7:0]v_mixer;
  wire        [7:0]osd_mixer;
  wire             h_sync_mixer;
  wire             v_sync_mixer;
  wire             pixel_en_mixer;
  wire             dot_frame_top_par_err;

  /* regfile - syncgen interface */
  wire [11:0]horizontal_resolution;
  wire [11:0]horizontal_sync_start;
  wire [11:0]horizontal_sync_end;
  wire [11:0]horizontal_length;
  wire [11:0]vertical_resolution;
  wire [11:0]vertical_sync_start;
  wire [11:0]vertical_sync_end;
  wire [11:0]horizontal_halfline;
  wire [11:0]vertical_length;
  wire       interlaced;
  wire       pixel_repetition;
  wire       clip_display_size;
  wire       syncgen_rst;

  /* regfile - picbuf & resample interface */
  wire  [2:0]source_select;
  wire       deinterlace;
  wire  [4:0]repeat_frame;
  wire       persistence;

  /* motcomp - preroll / resample interface */
  wire  [2:0]output_frame;
  wire       output_frame_valid;
  wire       picbuf_output_frame_rd;
  wire       resample_output_frame_valid;
  wire       resample_output_frame_rd;
  wire       vld_realign_drop;
  wire       spd_drop_req;      // LD variable speed: ask the vld to drop the next B picture
  wire       spd_drop_ack;      // ... it did
  wire       spd_gop_req;       // LD variable speed: far behind -- drop everything up to the next I
  wire       spd_gop_skip;      // ... and the vld is still dropping on to that I
  wire       output_progressive_sequence;
  wire       output_progressive_frame;
  wire       output_top_field_first;
  wire       output_repeat_first_field;
  wire [32:0]output_pts_unused;
  wire       output_pts_valid_unused;   // LD-FORK: = output_fresh, see pic_fresh
  /* LD-FORK (flush-only seek): a seek only flushes the bitstream buffer, so pictures from
   * before it (the one in flight, the held I/P anchor) still leave picbuf afterwards. picbuf's
   * per-slot PTS-valid bit is cleared on every slot by the flush and latched from the vld at
   * each picture's STATE_UPDATE (MiSTer_DVD docs/dvd_nav.md), so feeding it this bit marks
   * exactly the post-flush pictures. Set by the vld's own update pulse (the vld is frozen at
   * each header until picbuf has taken that update), so a pre-flush update still queued in
   * the mvec FIFO when the flush lands is latched stale, never fresh. */
  reg        pic_fresh;
  wire       output_fresh = output_pts_valid_unused;
  wire       output_pts_2nd_unused;

  wire       gov_pickup_tick;
  wire       progressive_sequence;
  wire       progressive_frame;
  wire       repeat_first_field;
  wire       first_field_top;

  /* framestore FIFOs */
  wire       fwd_wr_addr_clk_en;
  wire       fwd_wr_addr_full;
  wire       fwd_wr_addr_almost_full;
  wire       fwd_wr_addr_en;
  wire       fwd_wr_addr_ack;
  wire [21:0]fwd_wr_addr;
  wire       fwd_rd_dta_clk_en;
  wire       fwd_rd_dta_almost_empty;
  wire       fwd_rd_dta_empty;
  wire       fwd_rd_dta_en;
  wire       fwd_rd_dta_valid;
  wire [63:0]fwd_rd_dta;
  wire       fwd_rd_addr_empty;
  wire       fwd_rd_addr_en;
  wire       fwd_rd_addr_valid;
  wire [21:0]fwd_rd_addr;
  wire       fwd_wr_dta_full;
  wire       fwd_wr_dta_almost_full;
  wire       fwd_wr_dta_almost_full_deep;
  wire       fwd_wr_dta_en;
  wire       fwd_wr_dta_ack;
  wire [63:0]fwd_wr_dta;

  wire       bwd_wr_addr_clk_en;
  wire       bwd_wr_addr_full;
  wire       bwd_wr_addr_almost_full;
  wire       bwd_wr_addr_en;
  wire       bwd_wr_addr_ack;
  wire [21:0]bwd_wr_addr;
  wire       bwd_rd_dta_clk_en;
  wire       bwd_rd_dta_empty;
  wire       bwd_rd_dta_almost_empty;
  wire       bwd_rd_dta_en;
  wire       bwd_rd_dta_valid;
  wire [63:0]bwd_rd_dta;
  wire       bwd_rd_addr_empty;
  wire       bwd_rd_addr_en;
  wire       bwd_rd_addr_valid;
  wire [21:0]bwd_rd_addr;
  wire       bwd_wr_dta_full;
  wire       bwd_wr_dta_almost_full;
  wire       bwd_wr_dta_almost_full_deep;
  wire       bwd_wr_dta_en;
  wire       bwd_wr_dta_ack;
  wire [63:0]bwd_wr_dta;

  wire       recon_wr_full;
  wire       recon_wr_almost_full;
  wire       recon_wr_en;
  wire       recon_wr_ack;
  wire [21:0]recon_wr_addr;
  wire [63:0]recon_wr_dta;
  wire       recon_rd_empty;
  wire       recon_rd_almost_empty;
  wire       recon_rd_en;
  wire       recon_rd_valid;
  wire [21:0]recon_rd_addr;
  wire [63:0]recon_rd_dta;

  wire       disp_wr_addr_full;
  wire       disp_wr_addr_almost_full;
  wire       disp_wr_addr_en;
  wire       disp_wr_addr_ack;
  wire [21:0]disp_wr_addr;
  wire       disp_rd_dta_empty;
  wire       disp_rd_dta_almost_empty;
  wire       disp_rd_dta_en;
  wire       disp_rd_dta_valid;
  wire [63:0]disp_rd_dta;
  wire       disp_rd_addr_empty;
  wire       disp_rd_addr_en;
  wire       disp_rd_addr_valid;
  wire [21:0]disp_rd_addr;
  wire       disp_wr_dta_full;
  wire       disp_wr_dta_almost_full;
  wire       disp_wr_dta_en;
  wire       disp_wr_dta_ack;
  wire [63:0]disp_wr_dta;

  wire       mem_req_wr_almost_full;
  wire       mem_req_wr_full;
  wire       mem_req_wr_overflow;
  wire       tag_wr_almost_full;
  wire       tag_wr_full;
  wire       tag_wr_overflow;
  wire       mem_res_wr_overflow;
  wire       vbw_wr_overflow;
  wire       vbr_wr_overflow;
  wire       dct_block_wr_overflow;
  wire       frame_idct_wr_overflow;
  wire       mvec_wr_overflow;
  wire       dst_wr_overflow;
  wire       fwd_wr_addr_overflow;
  wire       fwd_wr_dta_overflow;
  wire       bwd_wr_addr_overflow;
  wire       bwd_wr_dta_overflow;
  wire       recon_wr_overflow;
  wire       resample_wr_overflow;
  wire       disp_wr_addr_overflow;
  wire       disp_wr_dta_overflow;

`include "fifo_size.v"

  /* Power-on / soft-reset initialization holdoff for quantizer RAMs */
  reg [8:0]init_cnt;
  always @(posedge clk)
    if (~sync_rst) init_cnt <= 9'h0;
    else init_cnt <= (init_cnt == 9'h1ff) ? init_cnt : init_cnt + 9'd1;

  always @(posedge clk)
    if (~sync_rst) busy <= 1'b1;
    else busy <= vbw_wr_almost_full || ~sync_rst || (init_cnt != 9'h1ff);

  assign sync_rst_out = sync_rst;

  /* Reset signal synchronizers */
  reset reset (
    .clk(clk),
    .mem_clk(mem_clk),
    .dot_clk(dot_clk),
    .async_rst(rst),
    .watchdog_rst(watchdog_rst),
    .soft_rst_n(~soft_flush),
    .clk_rst(sync_rst),
    .mem_rst(mem_rst),
    .dot_rst(dot_rst),
    .hard_rst(hard_rst)
    );

  /* LD-FORK (seek hold): display-path resets. A seek's soft reset (disp_keep high)
   * resets the decoder and frame store but leaves resample, disp_hstretch, pixel_queue,
   * the display reader and the dot-clock side running on the picture on screen. */
  wire       disp_rst = sync_rst | disp_keep;
  reg  [1:0] dot_keep_s;
  always @(posedge dot_clk) dot_keep_s <= {dot_keep_s[0], disp_keep};
  wire       dot_disp_rst = dot_rst | dot_keep_s[1];

  /* LD-FORK (flush-only seek): the decoder works on the four slots of {0,1,2,3,5} that the
  * display is not on (slot 5 lives in the unused OSD area, mem_codes.v). Tracked while no
  * flush is under way; picbuf reloads its roles from it on every VBUF flush (and on reset),
  * so after a seek the decoder never writes the picture held on screen. */
  wire [2:0] disp_slot;
  reg [11:0] slot_init_r;

  wire       resample_quiesced;   // unused: the display keeps scanning through a seek (see below)
  /* Quiesce = the frame store stops taking display reads (it sees the display address FIFO as
   * empty); the display keeps scanning from its own FIFOs, which the seek reset spares. Once
   * every display read already issued has returned (disp_inflight == 0) the frame store can be
   * reset without dropping any. Usually microseconds, so the display never starves. */
  reg  [9:0] disp_inflight;
  reg        disp_quiesce_q;
  always @(posedge clk)
    if (~hard_rst) disp_inflight <= 10'd0;
    else if (~sync_rst & ~disp_keep) disp_inflight <= 10'd0;   // full reset: both ends cleared
    else disp_inflight <= disp_inflight + {9'd0, disp_rd_addr_valid} - {9'd0, disp_wr_dta_en};
  always @(posedge clk) disp_quiesce_q <= disp_quiesce;
  assign     disp_quiesced = disp_quiesce && disp_quiesce_q && (disp_inflight == 10'd0);
  wire       disp_rd_addr_empty_fs = disp_rd_addr_empty | disp_quiesce;

  /* Register synchronizers (clk -> dot_clk) */
  wire  [7:0]dot_matrix_coefficients;
  wire       dot_interlaced;
  wire       dot_pixel_repetition;

  sync_reg #(.width(8)) sync_matrix_coefficients (dot_clk, dot_disp_rst, matrix_coefficients, dot_matrix_coefficients);
  sync_reg #(.width(1)) sync_interlaced          (dot_clk, dot_disp_rst, interlaced, dot_interlaced);
  sync_reg #(.width(1)) sync_pixel_repetition    (dot_clk, dot_disp_rst, pixel_repetition, dot_pixel_repetition);

  /* Vertical sync synchronizer for regfile */
  wire       regfile_v_sync;
  sync_reg #(.width(1)) sync_v_sync (clk, sync_rst, v_sync_gen, regfile_v_sync);

  /* Field-parity corrector verdict (dot_clk -> clk) */
  wire       raster_par_err;
  sync_reg #(.width(1)) sync_raster_par_err (clk, sync_rst, dot_frame_top_par_err && dot_interlaced, raster_par_err);

  /* Circular video buffer flush */
  wire       flush_vbuf;
  wire       flush_vbuf_eff = flush_vbuf | vbuf_flush;
  always @(posedge clk)   // LD-FORK (flush-only seek): see pic_fresh
    if (~sync_rst)               pic_fresh <= 1'b1;
    else if (flush_vbuf_eff)     pic_fresh <= 1'b0;
    else if (update_picture_buffers) pic_fresh <= 1'b1;
  always @(posedge clk)   // LD-FORK (flush-only seek): see slot_init_r
    if (~hard_rst) slot_init_r <= {3'd3, 3'd2, 3'd1, 3'd0};
    else if (~flush_vbuf_eff)
      case (disp_slot)                            // {prev_aux, aux, backward, forward}
        3'd0:    slot_init_r <= {3'd5, 3'd3, 3'd2, 3'd1};
        3'd1:    slot_init_r <= {3'd5, 3'd3, 3'd2, 3'd0};
        3'd2:    slot_init_r <= {3'd5, 3'd3, 3'd1, 3'd0};
        3'd3:    slot_init_r <= {3'd5, 3'd2, 3'd1, 3'd0};
        default: slot_init_r <= {3'd3, 3'd2, 3'd1, 3'd0};   // on slot 5 (or none): the original four
      endcase
  wire       vbuf_rst;

  sync_reset sync_vbuf_reset (
    .clk(clk),
    .asyncrst(rst && ~flush_vbuf_eff),
    .syncrst(vbuf_rst)
    );

  /* Write elementary stream to circular buffer */
  vbuf_write vbuf_write (
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .vid_in(stream_data),
    .vid_in_wr_en(stream_valid),
    .vid_out(vbw_wr_dta),
    .vid_out_wr_en(vbw_wr_en),
    .phase()
    );

  /* vbuf write fifo */
  fifo_sc
    #(.addr_width(VBUF_WR_DEPTH),
    .dta_width(9'd64),
    .prog_thresh(VBUF_WR_THRESHOLD))
    vbuf_write_fifo (
    .rst(vbuf_rst),
    .clk(clk),
    .din(vbw_wr_dta),
    .wr_en(vbw_wr_en),
    .wr_ack(),
    .full(vbw_wr_full),
    .overflow(vbw_wr_overflow),
    .dout(vbw_rd_dta),
    .rd_en(vbw_rd_en),
    .valid(vbw_rd_valid),
    .empty(vbw_rd_empty),
    .prog_empty(vbw_rd_almost_empty),
    .prog_full(vbw_wr_almost_full),
    .underflow()
    );

  /* vbuf read fifo */
  fifo_sc
    #(.addr_width(VBUF_RD_DEPTH),
    .dta_width(9'd64),
    .prog_thresh(VBUF_RD_THRESHOLD))
    vbuf_read_fifo (
    .rst(vbuf_rst),
    .clk(clk),
    .din(vbr_wr_dta),
    .wr_en(vbr_wr_en),
    .wr_ack(vbr_wr_ack),
    .full(vbr_wr_full),
    .overflow(vbr_wr_overflow),
    .dout(vbr_rd_dta),
    .rd_en(vbr_rd_en),
    .valid(vbr_rd_valid),
    .empty(vbr_rd_empty),
    .prog_empty(vbr_rd_almost_empty),
    .prog_full(vbr_wr_almost_full),
    .underflow()
    );

  wire [31:0] vld_bitpos;
  getbits_fifo getbits_fifo (
    .clk(clk),
    .clk_en(1'b1),
    .rst(vbuf_rst),   // LD-FORK (flush-only seek), as MiSTer_DVD: a flush also empties the bit window, so no
                      // pre-flush picture header can be parsed (and marked fresh) after it
    .vid_in(vbr_rd_dta),
    .vid_in_rd_en(vbr_rd_en),
    .vid_in_rd_valid(vbr_rd_valid),
    .advance(advance),
    .align(align),
    .wait_state(wait_state),
    .rld_wr_almost_full(rld_wr_almost_full),
    .mvec_wr_almost_full(mvec_wr_almost_full),
    .motcomp_busy(motcomp_busy),
    .getbits(getbits),
    .signbit(signbit),
    .getbits_valid(getbits_valid),
    .vld_en(vld_en),
    .pos_clr(~vbuf_rst),
    .bitpos(vld_bitpos)
    );

  /* Variable-length decoder (DVD closed-caption & frame-drop tied off) */
  vld vld(
    .clk(clk),
    .clk_en(vld_en),
    .rst(sync_rst),
    .getbits(getbits),
    .signbit(signbit),
    .advance(advance),
    .align(align),
    .wait_state(wait_state),
    .quant_wr_data(quant_wr_data_wr),
    .quant_wr_addr(quant_wr_addr_wr),
    .quant_rst(quant_rst_wr),
    .wr_intra_quant(quant_wr_intra_wr),
    .wr_non_intra_quant(quant_wr_non_intra_wr),
    .wr_chroma_intra_quant(quant_wr_chroma_intra_wr),
    .wr_chroma_non_intra_quant(quant_wr_chroma_non_intra_wr),
    .rld_wr_en(rld_wr_en),
    .rld_cmd(rld_cmd_wr),
    .dct_coeff_run(dct_coeff_wr_run),
    .dct_coeff_signed_level(dct_coeff_wr_signed_level),
    .dct_coeff_end(dct_coeff_wr_end),
    .alternate_scan(alternate_scan),
    .q_scale_type(q_scale_type),
    .quantiser_scale_code(quantiser_scale_code),
    .macroblock_intra(macroblock_intra),
    .intra_dc_precision(intra_dc_precision),
    .mpeg1(mpeg1_es),
    .matrix_coefficients(matrix_coefficients),
    .horizontal_size(horizontal_size),
    .vertical_size(vertical_size),
    .display_horizontal_size(display_horizontal_size),
    .display_vertical_size(display_vertical_size),
    .aspect_ratio_information(aspect_ratio_information),
    .frame_rate_code(frame_rate_code),
    .frame_rate_extension_n(frame_rate_extension_n),
    .frame_rate_extension_d(frame_rate_extension_d),
    .picture_coding_type(picture_coding_type),
    .picture_structure(picture_structure),
    .motion_type(motion_type),
    .dct_type(dct_type),
    .macroblock_address(macroblock_address),
    .macroblock_motion_forward(macroblock_motion_forward),
    .macroblock_motion_backward(macroblock_motion_backward),
    .mb_width(mb_width),
    .mb_height(mb_height),
    .motion_vert_field_select_0_0(motion_vert_field_select_0_0),
    .motion_vert_field_select_0_1(motion_vert_field_select_0_1),
    .motion_vert_field_select_1_0(motion_vert_field_select_1_0),
    .motion_vert_field_select_1_1(motion_vert_field_select_1_1),
    .second_field(second_field),
    .update_picture_buffers(update_picture_buffers),
    .flags_commit(flags_commit),
    .pic_informative(pic_informative),
    .informative_commit(informative_commit),
    .cc_pair_valid(),
    .cc_pair(),
    .cc_pair_field(),
    .last_frame(last_frame),
    .chroma_format(chroma_format),
    .motion_vector_valid(motion_vector_valid),
    .pmv_0_0_0(pmv_0_0_0),
    .pmv_0_0_1(pmv_0_0_1),
    .pmv_1_0_0(pmv_1_0_0),
    .pmv_1_0_1(pmv_1_0_1),
    .pmv_0_1_0(pmv_0_1_0),
    .pmv_0_1_1(pmv_0_1_1),
    .pmv_1_1_0(pmv_1_1_0),
    .pmv_1_1_1(pmv_1_1_1),
    .dmv_0_0(dmv_0_0),
    .dmv_0_1(dmv_0_1),
    .dmv_1_0(dmv_1_0),
    .dmv_1_1(dmv_1_1),
    .progressive_sequence(progressive_sequence),
    .progressive_frame(progressive_frame),
    .top_field_first(),
    .repeat_first_field(repeat_first_field),
    .first_field_top(first_field_top),
    .vld_err(vld_err),
    .drop_pic_req(spd_drop_req),
    .drop_gop_req(spd_gop_req),
    .gop_skip_o(spd_gop_skip),
    .drop_pic_ack(spd_drop_ack),
    .drop_pic_rff(),
    .drop_pic_field(),
    .dbg_drop_probe(),
    .vbuf_flush(flush_vbuf_eff),
    .bitpos(vld_bitpos),
    .pic_hdr_pulse(),
    .pic_hdr_bitpos(),
    .pic_hdr_upd(),
    .pic_hdr_second(),
    .skip_ack(),
    .skip_rff(),
    .skip_field(),
    .skip_tff(),
    .skip_pf(),
    .realign_drop_pulse(vld_realign_drop)
    );

  rld_fifo rld_fifo (
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .dct_coeff_wr_run(dct_coeff_wr_run),
    .dct_coeff_wr_signed_level(dct_coeff_wr_signed_level),
    .dct_coeff_wr_end(dct_coeff_wr_end),
    .alternate_scan_wr(alternate_scan),
    .macroblock_intra_wr(macroblock_intra),
    .intra_dc_precision_wr(intra_dc_precision),
    .q_scale_type_wr(q_scale_type),
    .quantiser_scale_code_wr(quantiser_scale_code),
    .mpeg1_wr(mpeg1_es),
    .quant_wr_data_wr(quant_wr_data_wr),
    .quant_wr_addr_wr(quant_wr_addr_wr),
    .quant_rst_wr(quant_rst_wr),
    .quant_wr_intra_wr(quant_wr_intra_wr),
    .quant_wr_non_intra_wr(quant_wr_non_intra_wr),
    .quant_wr_chroma_intra_wr(quant_wr_chroma_intra_wr),
    .quant_wr_chroma_non_intra_wr(quant_wr_chroma_non_intra_wr),
    .rld_cmd_wr(rld_cmd_wr),
    .rld_wr_en(rld_wr_en),
    .rld_wr_almost_full(rld_wr_almost_full),
    .rld_wr_overflow(rld_wr_overflow),
    .dct_coeff_rd_run(dct_coeff_rd_run),
    .dct_coeff_rd_signed_level(dct_coeff_rd_signed_level),
    .dct_coeff_rd_end(dct_coeff_rd_end),
    .alternate_scan_rd(alternate_scan_rd),
    .macroblock_intra_rd(macroblock_intra_rd),
    .intra_dc_precision_rd(intra_dc_precision_rd),
    .q_scale_type_rd(q_scale_type_rd),
    .quantiser_scale_code_rd(quantiser_scale_code_rd),
    .mpeg1_rd(mpeg1_es_rd),
    .quant_wr_data_rd(quant_wr_data_rd),
    .quant_wr_addr_rd(quant_wr_addr_rd),
    .quant_rst_rd(quant_rst_rd),
    .quant_wr_intra_rd(quant_wr_intra_rd),
    .quant_wr_non_intra_rd(quant_wr_non_intra_rd),
    .quant_wr_chroma_intra_rd(quant_wr_chroma_intra_rd),
    .quant_wr_chroma_non_intra_rd(quant_wr_chroma_non_intra_rd),
    .rld_cmd_rd(rld_cmd_rd),
    .rld_rd_en(rld_rd_en),
    .rld_rd_valid(rld_rd_valid)
    );

  rld rld (
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .idct_fifo_almost_full(idct_fifo_almost_full),
    .dct_coeff_rd_run(dct_coeff_rd_run),
    .dct_coeff_rd_signed_level(dct_coeff_rd_signed_level),
    .dct_coeff_rd_end(dct_coeff_rd_end),
    .alternate_scan_rd(alternate_scan_rd),
    .q_scale_type_rd(q_scale_type_rd),
    .macroblock_intra_rd(macroblock_intra_rd),
    .intra_dc_precision_rd(intra_dc_precision_rd),
    .quantiser_scale_code_rd(quantiser_scale_code_rd),
    .mpeg1_rd(mpeg1_es_rd),
    .quant_wr_data_rd(quant_wr_data_rd),
    .quant_wr_addr_rd(quant_wr_addr_rd),
    .quant_rst_rd(quant_rst_rd),
    .quant_wr_intra_rd(quant_wr_intra_rd),
    .quant_wr_non_intra_rd(quant_wr_non_intra_rd),
    .quant_wr_chroma_intra_rd(quant_wr_chroma_intra_rd),
    .quant_wr_chroma_non_intra_rd(quant_wr_chroma_non_intra_rd),
    .rld_cmd_rd(rld_cmd_rd),
    .rld_rd_en(rld_rd_en),
    .rld_rd_valid(rld_rd_valid),
    .quant_rst(quant_rst),
    .quant_rd_addr(quant_rd_addr),
    .quant_rd_intra_data(quant_rd_intra_data),
    .quant_rd_non_intra_data(quant_rd_non_intra_data),
    .quant_wr_data(quant_wr_data),
    .quant_wr_addr(quant_wr_addr),
    .quant_wr_en_intra(quant_wr_en_intra),
    .quant_wr_en_non_intra(quant_wr_en_non_intra),
    .quant_wr_en_chroma_intra(quant_wr_en_chroma_intra),
    .quant_wr_en_chroma_non_intra(quant_wr_en_chroma_non_intra),
    .quant_alternate_scan(quant_alternate_scan),
    .iquant_level(iquant_level),
    .iquant_eob(iquant_eob),
    .iquant_valid(iquant_valid)
    );

  idct idct(
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .iquant_level(iquant_level),
    .iquant_eob(iquant_eob),
    .iquant_valid(iquant_valid),
    .idct_data(idct_data),
    .idct_eob(idct_eob),
    .idct_valid(idct_valid)
    );

  idct_fifo idct_fifo(
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .idct_data(idct_data),
    .idct_eob(idct_eob),
    .idct_valid(idct_valid),
    .idct_wr_dta_almost_full(idct_fifo_almost_full),
    .idct_wr_dta_full(),
    .idct_wr_dta_overflow(idct_fifo_overflow),
    .idct_rd_dta_empty(idct_rd_dta_empty),
    .idct_rd_dta_en(idct_rd_dta_en),
    .idct_rd_dta(idct_rd_dta),
    .idct_rd_dta_valid(idct_rd_dta_valid),
    .idct_rd_dta_almost_empty()
    );

  motcomp motcomp(
    .clk(clk),
    .clk_en(1'b1),
    .rst(sync_rst),
    .slot_init(slot_init_r),
    .busy(motcomp_busy),
    .dbg_ref_stall(),
    .dbg_picbuf_busy(),
    .recon_idle(motcomp_recon_idle),
    .picture_coding_type(picture_coding_type),
    .picture_structure(picture_structure),
    .motion_type(motion_type),
    .dct_type(dct_type),
    .macroblock_address(macroblock_address),
    .macroblock_motion_forward(macroblock_motion_forward),
    .macroblock_motion_backward(macroblock_motion_backward),
    .macroblock_intra(macroblock_intra),
    .mb_width(mb_width),
    .mb_height(mb_height),
    .horizontal_size(horizontal_size),
    .vertical_size(vertical_size),
    .motion_vert_field_select_0_0(motion_vert_field_select_0_0),
    .motion_vert_field_select_0_1(motion_vert_field_select_0_1),
    .motion_vert_field_select_1_0(motion_vert_field_select_1_0),
    .motion_vert_field_select_1_1(motion_vert_field_select_1_1),
    .second_field(second_field),
    .update_picture_buffers(update_picture_buffers),
    .flags_commit(flags_commit),
    .pic_informative(pic_informative),
    .informative_commit(informative_commit),
    .output_informative(output_informative),
    .vld_pic_pts(33'd0),
    .vld_pic_pts_valid(pic_fresh),   // LD-FORK (flush-only seek): the 'valid' bit carries 'decoded after the last flush'
    .vld_pic_pts_2nd(1'b0),
    .pts_commit(1'b0),
    .vbuf_flush(flush_vbuf_eff),
    .output_pts(output_pts_unused),
    .output_pts_valid(output_pts_valid_unused),
    .output_pts_2nd(output_pts_2nd_unused),
    .progressive_sequence(progressive_sequence),
    .progressive_frame(progressive_frame),
    .top_field_first(first_field_top),
    .repeat_first_field(repeat_first_field),
    .last_frame(last_frame),
    .chroma_format(chroma_format),
    .motion_vector_valid(motion_vector_valid),
    .pmv_0_0_0(pmv_0_0_0),
    .pmv_0_0_1(pmv_0_0_1),
    .pmv_1_0_0(pmv_1_0_0),
    .pmv_1_0_1(pmv_1_0_1),
    .pmv_0_1_0(pmv_0_1_0),
    .pmv_0_1_1(pmv_0_1_1),
    .pmv_1_1_0(pmv_1_1_0),
    .pmv_1_1_1(pmv_1_1_1),
    .dmv_0_0(dmv_0_0),
    .dmv_0_1(dmv_0_1),
    .dmv_1_0(dmv_1_0),
    .dmv_1_1(dmv_1_1),
    .idct_rd_dta_empty(idct_rd_dta_empty),
    .idct_rd_dta_en(idct_rd_dta_en),
    .idct_rd_dta(idct_rd_dta),
    .idct_rd_dta_valid(idct_rd_dta_valid),
    .dct_block_wr_overflow(dct_block_wr_overflow),
    .frame_idct_wr_overflow(frame_idct_wr_overflow),
    .source_select(source_select),
    .fwd_wr_addr_clk_en(fwd_wr_addr_clk_en),
    .fwd_wr_addr_full(fwd_wr_addr_full),
    .fwd_wr_addr_almost_full(fwd_wr_addr_almost_full),
    .fwd_wr_addr_en(fwd_wr_addr_en),
    .fwd_wr_addr_ack(fwd_wr_addr_ack),
    .fwd_wr_addr(fwd_wr_addr),
    .fwd_rd_dta_clk_en(fwd_rd_dta_clk_en),
    .fwd_rd_dta_empty(fwd_rd_dta_empty),
    .fwd_rd_dta_en(fwd_rd_dta_en),
    .fwd_rd_dta_valid(fwd_rd_dta_valid),
    .fwd_rd_dta(fwd_rd_dta),
    .bwd_wr_addr_clk_en(bwd_wr_addr_clk_en),
    .bwd_wr_addr_full(bwd_wr_addr_full),
    .bwd_wr_addr_almost_full(bwd_wr_addr_almost_full),
    .bwd_wr_addr_en(bwd_wr_addr_en),
    .bwd_wr_addr_ack(bwd_wr_addr_ack),
    .bwd_wr_addr(bwd_wr_addr),
    .bwd_rd_dta_clk_en(bwd_rd_dta_clk_en),
    .bwd_rd_dta_empty(bwd_rd_dta_empty),
    .bwd_rd_dta_en(bwd_rd_dta_en),
    .bwd_rd_dta_valid(bwd_rd_dta_valid),
    .bwd_rd_dta(bwd_rd_dta),
    .recon_wr_full(recon_wr_full),
    .recon_wr_almost_full(recon_wr_almost_full),
    .recon_wr_en(recon_wr_en),
    .recon_wr_ack(recon_wr_ack),
    .recon_wr_addr(recon_wr_addr),
    .recon_wr_dta(recon_wr_dta),
    .output_frame(output_frame),
    .output_frame_valid(output_frame_valid),
    .output_frame_rd(picbuf_output_frame_rd),
    .output_progressive_sequence(output_progressive_sequence),
    .output_progressive_frame(output_progressive_frame),
    .output_top_field_first(output_top_field_first),
    .output_repeat_first_field(output_repeat_first_field),
    .mvec_wr_almost_full(mvec_wr_almost_full),
    .mvec_wr_overflow(mvec_wr_overflow),
    .dst_wr_overflow(dst_wr_overflow)
    );

  intra_quant_matrix intra_quantiser_matrix (
    .clk(clk),
    .rst(sync_rst),
    .rd_addr(quant_rd_addr),
    .rd_clk_en(1'b1),
    .dta_out(quant_rd_intra_data),
    .wr_addr(quant_wr_addr),
    .dta_in(quant_wr_data),
    .wr_clk_en(1'b1),
    .wr_en(quant_wr_en_intra),
    .rst_values(quant_rst),
    .alternate_scan(quant_alternate_scan)
    );

  non_intra_quant_matrix non_intra_quantiser_matrix (
    .clk(clk),
    .rst(sync_rst),
    .rd_addr(quant_rd_addr),
    .rd_clk_en(1'b1),
    .dta_out(quant_rd_non_intra_data),
    .wr_addr(quant_wr_addr),
    .dta_in(quant_wr_data),
    .wr_clk_en(1'b1),
    .wr_en(quant_wr_en_non_intra),
    .rst_values(quant_rst),
    .alternate_scan(quant_alternate_scan)
    );

  /* =========================================================================
   * LaserDisc Crystal-Exact Frame Cadence Accumulator (81.000000 MHz clk_dec)
   * -------------------------------------------------------------------------
   * Replaces DVD 90 kHz PTS/STC disp_sched. Every NTSC film & video frame rate
   * divides 81,000,000 * 1001 evenly into an exact integer clk_dec period:
   *   code 1 (24000/1001 = 23.976 fps): 3,378,375 cycles (exact 3:2 on 59.94 Hz)
   *   code 2 (24.000 fps)             : 3,375,000 cycles
   *   code 3 (25.000 fps)             : 3,240,000 cycles
   *   code 4 (30000/1001 = 29.970 fps): 2,702,700 cycles (exact 2:2 on 59.94 Hz)
   *   code 5 (30.000 fps)             : 2,700,000 cycles
   *   code 7 (60000/1001 = 59.940 fps): 1,351,350 cycles
   * Phase credit is preserved across pickups (acc - period) so 23.976 fps on a
   * 59.94 Hz raster naturally alternates 3 and 2 refreshes with 0.000 ppm drift.
   * ========================================================================= */
  reg [22:0] ld_frame_period;
  always @* begin
    case (frame_rate_code)
      4'd1:    ld_frame_period = 23'd3378375;
      4'd2:    ld_frame_period = 23'd3375000;
      4'd3:    ld_frame_period = 23'd3240000;
      4'd4:    ld_frame_period = 23'd2702700;
      4'd5:    ld_frame_period = 23'd2700000;
      4'd6:    ld_frame_period = 23'd1620000;
      4'd7:    ld_frame_period = 23'd1351350;
      4'd8:    ld_frame_period = 23'd1350000;
      default: ld_frame_period = 23'd3378375;
    endcase
  end

  /* =========================================================================
   * M2 Hardware Seek Preroll Skip Controller (clk_dec = 81 MHz)
   * -------------------------------------------------------------------------
   * Reset by hard_rst (not sync_rst) so preroll_cnt & preroll_armed survive a
   * seek's soft_flush decode-pipeline reset.
   * - While preroll_cnt > 0: bypasses display/VSYNC pacing and auto-consumes
   *   motcomp_picbuf's output_frame_valid in 3 clk_dec cycles (~37 ns), also
   *   decrementing on any VLD post-flush open-GOP realign frame drops, so
   *   mpeg2video decodes at maximum 81 MHz throughput without advancing
   *   resample's displayed picture.
   * - When preroll_cnt == 0 and preroll_armed: routes the target picture's
   *   output_frame_valid into resample with immediate pickup permission
   *   (preroll_landing_allow), asserts preroll_done on gov_pickup_tick, and
   *   then re-engages pause until fb_seek_hold releases video & audio in sync.
   * ========================================================================= */
  reg  [5:0] preroll_cnt;
  reg        preroll_armed;
  reg        preroll_rd;
  reg        preroll_ack_wait;
  reg  [4:0] recon_quiet_cnt;

  always @(posedge clk) begin
    if (~sync_rst)
      recon_quiet_cnt <= 5'd0;
    else if (motcomp_recon_idle && recon_rd_empty && ~recon_wr_en && fwd_rd_addr_empty && bwd_rd_addr_empty) begin
      if (recon_quiet_cnt != 5'd31)
        recon_quiet_cnt <= recon_quiet_cnt + 5'd1;
    end else
      recon_quiet_cnt <= 5'd0;
  end

  wire       recon_drained  = (recon_quiet_cnt == 5'd31);
  /* LD-FORK (flush-only seek): a pre-flush picture at picbuf's output during a seek is
   * consumed here without being counted or shown (stale_out). */
  wire       stale_out      = preroll_armed && output_frame_valid && ~output_fresh;
  /* No recon_drained here, unlike do_picbuf_skip: a flush can leave reconstruction holding work
   * it only finishes once the vld moves on, and the vld waits (at the next picture header) for
   * picbuf, which waits for this stale picture to be read -- a deadlock seen on hardware
   * (preroll timeout with stale_out, ~recon_idle, wait_state). A stale picture is never shown;
   * its slot can only be reused by a later picture, whose writes come after its own in recon
   * order, so releasing it before its writes drain is safe. */
  wire       do_stale_skip  = sync_rst && stale_out && ~preroll_ack_wait;
  /* No recon_drained for a skip either (it guards the LANDING: a just-landed B picture's last rows
   * must be written before resample scans them, docs/AI_ARCHITECTURE_AND_DECISIONS.md 4.A). A
   * skipped picture is never shown, and after a flush-only seek reconstruction can stay non-idle
   * until the vld moves on, which waits for this very skip: a hardware deadlock (preroll timeout
   * with out_valid, out_fresh, ~recon_idle, wait_state). preroll_landing_allow keeps the check. */
  wire       do_picbuf_skip = sync_rst && (preroll_cnt != 6'd0) && output_frame_valid && ~stale_out && ~preroll_ack_wait;
  wire       do_vld_skip    = sync_rst && (preroll_cnt != 6'd0) && vld_realign_drop;
  wire [1:0] preroll_step   = (do_picbuf_skip && do_vld_skip) ? 2'd2 :
                              (do_picbuf_skip || do_vld_skip) ? 2'd1 : 2'd0;

  wire       preroll_skipping      = (preroll_cnt != 6'd0) || preroll_ack_wait || stale_out;
  wire       preroll_landing_allow = preroll_armed && ~preroll_skipping && recon_drained;

  assign     preroll_active              = (preroll_cnt != 6'd0);
  assign     dbg_preroll_cnt             = preroll_cnt;
  /* LD-FORK (flush-only seek): read by the firmware when a preroll times out (MMIO 0x21C). */
  assign dbg_seek = {pic_fresh, output_fresh, output_frame_valid, preroll_armed,          // 31:28
                     preroll_ack_wait, recon_drained, stale_out, motcomp_recon_idle,       // 27:24
                     recon_rd_empty, fwd_rd_addr_empty, bwd_rd_addr_empty, motcomp_busy,   // 23:20
                     vld_en, wait_state, getbits_valid, vld_err,                           // 19:16
                     vbr_rd_empty, vbr_wr_full, vbw_wr_full, flush_vbuf_eff,               // 15:12
                     mvec_wr_almost_full, rld_wr_almost_full, sync_rst, vbuf_rst,          // 11:8
                     2'd0, preroll_cnt};                                                   // 7:0

  /* =========================================================================
   * LD variable-speed lock (GP World's LD-V1000 A0-A7: 0, 1/4 .. 5x)
   * -------------------------------------------------------------------------
   * At 1x the cadence above paces the display, unchanged. At any other speed the
   * picture follows the transport instead: spd_owed counts disc frames PLAY has
   * advanced (adv_cnt) minus pictures consumed. A picture is picked up for display
   * only while at least one frame is owed (1/2x, 1/4x hold each picture), and while
   * two or more are owed the vld drops B pictures before decoding them (the
   * frame-drop governor), each paying one frame. With two B per reference (M=3)
   * that keeps up exactly to 3x. Decoded pictures are never thrown away at picbuf's
   * output: picbuf assumes the display holds the last picture until it takes the
   * next, so a read without a pickup frees the slot still on screen and the next B
   * paints into it (torn raster in sim/run_m8_sim.py). Daphne's VLDP shows one
   * frame and skips N-1 (ldp.cpp pre_change_speed). A seek, flush or return to 1x
   * clears the count.
   * ========================================================================= */
  reg  [7:0] spd_adv_prev;
  reg signed [8:0] spd_owed;      // display side: frames advanced - pictures shown or dropped
  reg signed [8:0] spd_dec;       // decoder side: frames advanced - pictures parsed (kept or dropped)
  reg        upb_q;
  wire       spd_kept      = update_picture_buffers && ~upb_q;   // one per kept picture header
  reg        spd_rd;
  reg        spd_ack_wait;
  wire       spd_mode      = (spd_q4 != 5'd4) && (spd_q4 != 5'd0);
  /* Still active after a return to 1x until the picture has caught up, then the cadence takes over. */
  wire       spd_active    = spd_mode || (spd_owed >= 9'sd2) || (spd_owed < 9'sd0) || spd_gop_skip;
  wire       spd_owed_pos  = (spd_owed >= 9'sd1);
  wire       spd_owed_more = (spd_owed >= 9'sd2);
  wire       spd_discard   = 1'b0;
  wire       spd_skipping  = 1'b0;
  /* Drop decisions use the decoder-side count: pictures already decoded and waiting for the
   * display are not behind, and counting them as owed made the GOP skip overshoot by the
   * pipeline depth (sim/run_m8_sim.py: I64 shown with I48 still queued). */
  assign     spd_drop_req  = spd_active && (spd_dec >= 9'sd1) && ~preroll_armed;
  /* B drops reach 3x (two B per reference). Faster, the picture falls behind: past 12 frames
   * owed the vld drops everything up to the next I (a GOP is 16), as Daphne's VLDP skips. Once a
   * P has gone the vld must drop on to the I, so the count may overshoot below zero: the picture
   * is then ahead of the disc and holds until the disc catches up. */
  assign     spd_gop_req   = spd_active && (spd_dec >= 9'sd12) && ~preroll_armed;
  wire [7:0] spd_adv_d     = adv_cnt - spd_adv_prev;
  wire signed [9:0] spd_next = $signed({spd_owed[8], spd_owed}) + $signed({2'b00, spd_adv_d})
                             - $signed({9'd0, gov_pickup_tick && ~preroll_landing_allow})
                             - $signed({9'd0, spd_discard}) - $signed({9'd0, spd_drop_ack});

  wire signed [9:0] spd_dec_next = $signed({spd_dec[8], spd_dec}) + $signed({2'b00, spd_adv_d})
                                 - $signed({9'd0, spd_kept}) - $signed({9'd0, spd_drop_ack});
  always @(posedge clk) upb_q <= update_picture_buffers;

  always @(posedge clk) begin
    if (~sync_rst || flush_vbuf_eff || preroll_load || ~spd_active) begin
      spd_adv_prev <= adv_cnt;
      spd_owed     <= 9'sd0;
      spd_dec      <= -9'sd2;   // the decoder normally runs about two pictures ahead of the display
      spd_rd       <= 1'b0;
      spd_ack_wait <= 1'b0;
    end else begin
      spd_adv_prev <= adv_cnt;
      spd_rd       <= spd_discard;
      if (spd_discard)              spd_ack_wait <= 1'b1;
      else if (~output_frame_valid) spd_ack_wait <= 1'b0;
      spd_owed <= (spd_next > 10'sd127) ? 9'sd127 : (spd_next < -10'sd64) ? -9'sd64 : spd_next[8:0];
      spd_dec  <= (spd_dec_next > 10'sd127) ? 9'sd127 : (spd_dec_next < -10'sd64) ? -9'sd64 : spd_dec_next[8:0];
    end
  end

  /* In speed mode the display waits on the decoder, so it would take a picture the moment
   * picbuf flags it -- while reconstruction is still writing its last macroblocks (the
   * same drain race the seek landing guards with recon_drained; seen in sim/run_m8_sim.py
   * as a B with luma from one picture and chroma from another). picbuf holds the vld at
   * the next update until this picture is taken, so waiting for the drain cannot deadlock. */
  assign     resample_output_frame_valid = output_frame_valid && ~preroll_skipping && (~preroll_armed || recon_drained) &&
                                           ~spd_skipping && (~spd_active || recon_drained);
  assign     picbuf_output_frame_rd      = preroll_skipping ? preroll_rd :
                                           spd_skipping     ? spd_rd     : resample_output_frame_rd;

  always @(posedge clk) begin
    if (~hard_rst) begin
      preroll_cnt      <= 6'd0;
      preroll_armed    <= 1'b0;
      preroll_done     <= 1'b0;
      preroll_rd       <= 1'b0;
      preroll_ack_wait <= 1'b0;
    end else if (preroll_load) begin
      preroll_cnt      <= preroll_cnt_in;
      preroll_armed    <= 1'b1;
      preroll_done     <= 1'b0;
      preroll_rd       <= 1'b0;
      preroll_ack_wait <= 1'b0;
    end else if (~sync_rst) begin
      preroll_rd       <= 1'b0;
      preroll_ack_wait <= 1'b0;
    end else begin
      preroll_rd <= do_picbuf_skip || do_stale_skip;
      if (do_picbuf_skip || do_stale_skip)
        preroll_ack_wait <= 1'b1;
      else if (~output_frame_valid)
        preroll_ack_wait <= 1'b0;

      if (preroll_step != 2'd0) begin
        if (preroll_cnt > {4'd0, preroll_step})
          preroll_cnt <= preroll_cnt - {4'd0, preroll_step};
        else
          preroll_cnt <= 6'd0;
      end

      if (preroll_landing_allow && gov_pickup_tick) begin
        preroll_armed <= 1'b0;
        preroll_done  <= 1'b1;
      end
    end
  end

  reg  [23:0] ld_cad_acc;
  reg         ld_cad_started;
  wire [23:0] ld_period_24 = ({1'b0, ld_frame_period} >> CAD_SIM_SHIFT);
  wire [23:0] ld_cap_24    = ({ld_frame_period, 1'b0} >> CAD_SIM_SHIFT);
  // Variable speed keeps the 1x cadence (at most one pickup per disc frame, as the display path
  // expects) and adds "a frame is owed": 1/2x and 1/4x hold, faster speeds skip by B drops.
  wire        ld_cad_due   = ~ld_cad_started || (ld_cad_acc >= ld_period_24);
  wire        ld_sched_due = (ld_cad_due && (~spd_active || spd_owed_pos)) || preroll_landing_allow;
  wire        resample_pause = pause && ~preroll_landing_allow;

  always @(posedge clk) begin
    if (~sync_rst || flush_vbuf_eff || preroll_load) begin
      ld_cad_acc     <= 24'd0;
      ld_cad_started <= 1'b0;
    end else if (gov_pickup_tick) begin
      if (~ld_cad_started || preroll_landing_allow) begin
        ld_cad_started <= 1'b1;
        ld_cad_acc     <= 24'd0;
      end else if (ld_cad_acc >= ld_period_24) begin
        ld_cad_acc     <= ld_cad_acc - ld_period_24 + (pause ? 24'd0 : 24'd1);
      end else begin
        // step_req while paused before period elapsed
        ld_cad_acc     <= 24'd0;
      end
    end else if (ld_cad_started && ~pause) begin
      if (ld_cad_acc < ld_cap_24)
        ld_cad_acc <= ld_cad_acc + 24'd1;
    end
  end

  /* Chroma resampling (still_en/blend_en/bob_en = 0 so exact H lines are emitted) */
  resample resample (
    .clk(clk),
    .rst(disp_rst),   // LD-FORK (seek hold): display path survives a seek reset
    .quiesce(1'b0),            // LD-FORK (seek hold): the display is not stalled; see disp_quiesced
    .quiesced(resample_quiesced),
    .disp_slot(disp_slot),
    .output_frame(output_frame),
    .output_frame_valid(resample_output_frame_valid),
    .output_frame_rd(resample_output_frame_rd),
    .progressive_sequence(output_progressive_sequence),
    .progressive_frame(output_progressive_frame),
    .informative(output_informative),
    .output_pts(33'd0),
    .output_pts_valid(1'b0),
    .output_pts_2nd(1'b0),
    .top_field_first(output_top_field_first),
    .repeat_first_field(output_repeat_first_field),
    .mb_width(mb_width),
    .mb_height(mb_height),
    .horizontal_size(horizontal_size),
    .vertical_size(vertical_size),
    .resample_wr_overflow(resample_wr_overflow),
    .disp_wr_addr_full(disp_wr_addr_full),
    .disp_wr_addr_almost_full(disp_wr_addr_almost_full),
    .disp_wr_addr_en(disp_wr_addr_en),
    .disp_wr_addr_ack(disp_wr_addr_ack),
    .disp_wr_addr(disp_wr_addr),
    .disp_rd_dta_empty(disp_rd_dta_empty),
    .disp_rd_dta_en(disp_rd_dta_en),
    .disp_rd_dta_valid(disp_rd_dta_valid),
    .disp_rd_dta(disp_rd_dta),
    .interlaced(interlaced),
    .deinterlace(deinterlace),
    .persistence(persistence),
    .repeat_frame(repeat_frame),
    .y(y_rs),
    .u(u_rs),
    .v(v_rs),
    .osd_out(),
    .position_out(position_rs),
    .pixel_wr_en(pixel_wr_en_rs),
    .pixel_wr_almost_full(pixel_wr_almost_full_rs),
    .frame_late(),
    .pickup_cnt(dbg_pickups),
    .video_live(video_live),
    .pickup_hold(1'b0),
    .pause(resample_pause),
    .step_req(step_req),
    .pickup_tick(gov_pickup_tick),
    .sched_due(ld_sched_due),
    .sched_next_due(1'b0),
    .film_det_ntsc(),
    .film_det_pal(),
    .raster_par_err(raster_par_err),
    .par_heal(),
    .vscale_mode(disp_vscale_mode),
    .hcrop_en(1'b0),
    .still_en(1'b0),
    .scan_start(),
    .scan_half(),
    .blend_en(1'b0),
    .scan_blend(),
    .bob_en(1'b0),
    .trick_cad(1'b0),
    .std_cad(1'b0),
    .scan_bob(),
    .scan_bob_bot()
    );

  /* LD-FORK (CRT scale): the whole picture shrunk to (120-k)/120 inside a black border, both axes, from
   * MiSTer_DVD docs/overscan.md. k is even, so the 480i borders (2k frame lines) keep the field parity.
   *   480i: 480-4k lines from line 2k      240p: 240-2k lines from line k      720-6k dots from dot 3k
   * k = 0 is the plain path: disp_vscale passes through, disp_hstretch and the mixer are fed as before. */
  reg   [3:0] shr_s1, shr_s2, shr_k;
  reg         shr_on;
  reg  [11:0] shr_hcon, shr_padl, shr_voff;
  always @(posedge clk) begin
    shr_s1 <= disp_shrink;  shr_s2 <= shr_s1;
    if (shr_s2 == shr_s1) shr_k <= shr_s2;
    shr_on   <= (shr_k != 4'd0);
    shr_hcon <= 12'd720 - {6'd0, shr_k, 2'b00} - {7'd0, shr_k, 1'b0};
    shr_padl <= {7'd0, shr_k, 1'b0} + {8'd0, shr_k};
    shr_voff <= interlaced ? {7'd0, shr_k, 1'b0} : {8'd0, shr_k};
  end
  wire  [7:0] y_rs, u_rs, v_rs;
  wire  [2:0] position_rs;
  wire        pixel_wr_en_rs, pixel_wr_almost_full_rs;
  assign osd_resample = 8'd0;

  disp_vscale disp_vscale (
    .clk(clk),
    .clk_en(1'b1),
    .rst(disp_rst),
    .vscale_en(shr_on),
    .vs_num(11'd120),
    .vs_den(11'd120 - {7'd0, shr_k}),
    .vs_bot(1'b1),
    .scan_start(1'b0),
    .scan_half(1'b0),
    .in_y(y_rs),
    .in_u(u_rs),
    .in_v(v_rs),
    .in_osd(8'd0),
    .in_pos(position_rs),
    .in_wr(pixel_wr_en_rs),
    .in_almost_full(pixel_wr_almost_full_rs),
    .out_y(y_resample),
    .out_u(u_resample),
    .out_v(v_resample),
    .out_osd(),
    .out_pos(position_resample),
    .out_wr(pixel_wr_en),
    .out_almost_full(pixel_wr_almost_full),
    .f_late(),
    .q_ovf()
    );

  /* Horizontal stretch for 15 kHz analog CRT fill (512/352/640 -> 720); pure wire when disp_hfill_en=0 */
  wire [11:0] disp_hsrc_w = {mb_width, 4'b0000};
  wire        disp_hs_en  = disp_hfill_en | shr_on;
  wire [11:0] disp_hdst_w = disp_hs_en ? 12'd720 : disp_hsrc_w;

  disp_hstretch disp_hstretch (
    .clk(clk),
    .clk_en(1'b1),
    .rst(disp_rst),   // LD-FORK (seek hold): display path survives a seek reset
    .hcrop_en(disp_hs_en),
    .hsrc_width(disp_hsrc_w),
    .hdst_width(disp_hdst_w),
    .hcon_width(shr_on ? shr_hcon : disp_hdst_w),
    .hpad_l(shr_on ? shr_padl : 12'd0),
    .in_y(y_resample),
    .in_u(u_resample),
    .in_v(v_resample),
    .in_osd(osd_resample),
    .in_pos(position_resample),
    .in_wr(pixel_wr_en),
    .in_almost_full(pixel_wr_almost_full),
    .out_y(y_hs),
    .out_u(u_hs),
    .out_v(v_hs),
    .out_osd(osd_hs),
    .out_pos(position_hs),
    .out_wr(pixel_wr_en_hs),
    .out_almost_full(pixel_wr_almost_full_hs)
    );

  /* Pixel Queue (clk -> dot_clk CDC) */
  pixel_queue pixel_queue (
    .clk_in(clk),
    .clk_in_en(1'b1),
    .rst(disp_rst),   // LD-FORK (seek hold): display path survives a seek reset
    .y_in(y_hs),
    .u_in(u_hs),
    .v_in(v_hs),
    .osd_in(osd_hs),
    .position_in(position_hs),
    .pixel_wr_en(pixel_wr_en_hs),
    .pixel_wr_almost_full(pixel_wr_almost_full_hs),
    .pixel_wr_full(pixel_wr_full),
    .pixel_wr_overflow(pixel_wr_overflow),
    .clk_out(dot_clk),
    .clk_out_en(dot_ce),
    .y_out(y_pqueue),
    .u_out(u_pqueue),
    .v_out(v_pqueue),
    .osd_out(osd_pqueue),
    .position_out(position_pqueue),
    .pixel_rd_en(pixel_rd_en_pqueue),
    .pixel_rd_empty(pixel_rd_empty_pqueue),
    .pixel_rd_valid(pixel_rd_valid_pqueue),
    .pixel_rd_underflow(pixel_rd_underflow_pqueue)
    );

  wire        sif_v2x = (disp_vscale_mode == 2'd2);
  wire        dec_v2x = (disp_vscale_mode == 2'd3);
  wire [13:0] eff_horizontal_size = disp_hfill_en ? 14'd720 : horizontal_size;
  wire [13:0] eff_vertical_size   = dec_v2x ? {1'b0, vertical_size[13:1]}
                                  : sif_v2x ? {vertical_size[12:0], 1'b0}
                                            : vertical_size;

  wire dot_hard_rst;
  sync_reset dot_hard_sreset (
    .clk(dot_clk),
    .asyncrst(hard_rst),
    .syncrst(dot_hard_rst)
    );

  syncgen_intf syncgen_intf (
    .clk(dot_clk),
    .clk_en(dot_ce),
    .rst(dot_hard_rst),
    .horizontal_size(eff_horizontal_size),
    .vertical_size(eff_vertical_size),
    .display_horizontal_size(display_horizontal_size),
    .display_vertical_size(display_vertical_size),
    .syncgen_rst(syncgen_rst),
    .horizontal_resolution(horizontal_resolution),
    .horizontal_sync_start(horizontal_sync_start),
    .horizontal_sync_end(horizontal_sync_end),
    .horizontal_length(horizontal_length),
    .vertical_resolution(vertical_resolution),
    .vertical_sync_start(vertical_sync_start),
    .vertical_sync_end(vertical_sync_end),
    .horizontal_halfline(horizontal_halfline),
    .vertical_length(vertical_length),
    .interlaced(interlaced),
    .clip_display_size(clip_display_size),
    .pixel_repetition(pixel_repetition),
    .h_pos(h_pos),
    .v_pos(v_pos),
    .pixel_en(pixel_en_gen),
    .h_sync(h_sync_gen),
    .v_sync(v_sync_gen),
    .c_sync(),
    .h_blank(h_blank_gen),
    .v_blank(v_blank_gen)
    );

  wire dot_syncgen_rst_n;
  sync_reset dot_syncgen_sreset (
    .clk(dot_clk),
    .asyncrst(syncgen_rst),
    .syncrst(dot_syncgen_rst_n)
    );

  reg [11:0] dot_shr_voff_s, dot_shr_voff;      // changes only from the menu
  always @(posedge dot_clk) begin dot_shr_voff_s <= shr_voff; dot_shr_voff <= dot_shr_voff_s; end

  /* Mixer (4 dot_clk pipeline stages) */
  mixer mixer (
    .clk(dot_clk),
    .clk_en(dot_ce),
    .rst(dot_disp_rst),
    .hard_rst(dot_hard_rst),
    .pixel_repetition(dot_pixel_repetition),
    .y_in(y_pqueue),
    .u_in(u_pqueue),
    .v_in(v_pqueue),
    .osd_in(osd_pqueue),
    .position_in(position_pqueue),
    .pixel_rd_en(pixel_rd_en_pqueue),
    .pixel_rd_valid(pixel_rd_valid_pqueue),
    .pixel_rd_underflow(pixel_rd_underflow_pqueue),
    .h_pos(h_pos),
    .v_pos(v_pos),
    .h_sync_in(h_sync_gen),
    .v_sync_in(v_sync_gen),
    .pixel_en_in(pixel_en_gen),
    .y_out(y_mixer),
    .u_out(u_mixer),
    .v_out(v_mixer),
    .osd_out(osd_mixer),
    .h_sync_out(h_sync_mixer),
    .v_sync_out(v_sync_mixer),
    .pixel_en_out(pixel_en_mixer),
    .dbg_lines_displayed(),
    .dbg_first_vpos(),
    .dbg_last_vpos(),
    .disp_v_offset(dot_shr_voff),
    .frame_top_par_err(dot_frame_top_par_err),
    .interlaced(dot_interlaced),
    .raster_restart(~dot_syncgen_rst_n),
    .strict_waits()
    );

  /* Arcade monitor look: (LD-FORK, see docs/monitor_look.md) */
  wire  [7:0] y_look, u_look, v_look;
  wire        h_sync_look, v_sync_look, pixel_en_look;
  wire [25:0] pos_look;
  monitor_look monitor_look (
    .clk(dot_clk),
    .clk_en(dot_ce),
    .sel(mon_sel[1:0]),
    .comp(mon_sel[2]),
    .rep(dot_pixel_repetition),
    .phase(h_pos[0]),
    .y_in(y_mixer), .u_in(u_mixer), .v_in(v_mixer),
    .hs_in(h_sync_mixer), .vs_in(v_sync_mixer), .de_in(pixel_en_mixer),
    .pos_in({h_pos, v_pos, h_blank_gen, v_blank_gen}),
    .y_out(y_look), .u_out(u_look), .v_out(v_look),
    .hs_out(h_sync_look), .vs_out(v_sync_look), .de_out(pixel_en_look),
    .pos_out(pos_look)
    );

  /* YUV -> RGB conversion (4 dot_clk pipeline stages; dead mpeg2_osd bypassed) */
  yuv2rgb yuv2rgb (
    .clk(dot_clk),
    .clk_en(dot_ce),
    .rst(dot_disp_rst),
    .hard_rst(dot_hard_rst),
    .matrix_coefficients(dot_matrix_coefficients),
    .y(y_look),
    .u(u_look),
    .v(v_look),
    .h_sync_in(h_sync_look),
    .v_sync_in(v_sync_look),
    .pixel_en_in(pixel_en_look),
    .r(r),
    .g(g),
    .b(b),
    .y_out(y),
    .u_out(u),
    .v_out(v),
    .h_sync_out(h_sync),
    .v_sync_out(v_sync),
    .c_sync_out(c_sync),
    .pixel_en_out(pixel_en)
    );

  /* the raster position comes out of monitor_look, delayed to match r/g/b (mixer 4 + filter + yuv2rgb 4) */
  assign {h_pos_aligned, v_pos_aligned, h_blank_aligned, v_blank_aligned} = pos_look;

  /* Register file */
  regfile regfile (
    .clk(clk),
    .clk_en(1'b1),
    .hard_rst(hard_rst),
    .rst(sync_rst),
    .reg_addr(reg_addr),
    .reg_wr_en(reg_wr_en),
    .reg_dta_in(reg_dta_in),
    .reg_rd_en(reg_rd_en),
    .reg_dta_out(reg_dta_out),
    .progressive_sequence(progressive_sequence),
    .horizontal_size(horizontal_size),
    .vertical_size(vertical_size),
    .display_horizontal_size(display_horizontal_size),
    .display_vertical_size(display_vertical_size),
    .frame_rate_code(frame_rate_code),
    .frame_rate_extension_n(frame_rate_extension_n),
    .frame_rate_extension_d(frame_rate_extension_d),
    .aspect_ratio_information(aspect_ratio_information),
    .mb_width(mb_width),
    .matrix_coefficients(matrix_coefficients),
    .update_picture_buffers(update_picture_buffers),
    .horizontal_resolution(horizontal_resolution),
    .horizontal_sync_start(horizontal_sync_start),
    .horizontal_sync_end(horizontal_sync_end),
    .horizontal_length(horizontal_length),
    .vertical_resolution(vertical_resolution),
    .vertical_sync_start(vertical_sync_start),
    .vertical_sync_end(vertical_sync_end),
    .horizontal_halfline(horizontal_halfline),
    .vertical_length(vertical_length),
    .interlaced(interlaced),
    .clip_display_size(clip_display_size),
    .pixel_repetition(pixel_repetition),
    .syncgen_rst(syncgen_rst),
    .watchdog_interval(watchdog_interval),
    .watchdog_interval_wr(watchdog_interval_wr),
    .watchdog_status_rd(watchdog_status_rd),
    .watchdog_status(watchdog_status),
    .osd_enable(),
    .osd_clt_wr_en(),
    .osd_clt_wr_addr(),
    .osd_clt_wr_dta(),
    .osd_wr_full(1'b0),
    .osd_wr_en(),
    .osd_wr_ack(1'b0),
    .osd_wr_addr(),
    .osd_wr_dta(),
    .deinterlace(deinterlace),
    .repeat_frame(repeat_frame),
    .persistence(persistence),
    .source_select(source_select),
    .flush_vbuf(flush_vbuf),
    .interrupt(interrupt),
    .error(),
    .vld_err(vld_err),
    .v_sync(regfile_v_sync),
    .testpoint_sel(),
    .testpoint(32'd0)
    );

  /* Frame store */
  framestore framestore (
    .rst(sync_rst),
    .keep_frames(disp_keep),
    .clk(clk),
    .mem_clk(mem_clk),
    .fwd_rd_addr_empty(fwd_rd_addr_empty),
    .fwd_rd_addr_en(fwd_rd_addr_en),
    .fwd_rd_addr_valid(fwd_rd_addr_valid),
    .fwd_rd_addr(fwd_rd_addr),
    .fwd_wr_dta_full(fwd_wr_dta_full),
    .fwd_wr_dta_almost_full(fwd_wr_dta_almost_full),
    .fwd_wr_dta_en(fwd_wr_dta_en),
    .fwd_wr_dta_ack(fwd_wr_dta_ack),
    .fwd_wr_dta(fwd_wr_dta),
    .fwd_rd_dta_almost_empty(fwd_rd_dta_almost_empty),
    .bwd_rd_addr_empty(bwd_rd_addr_empty),
    .bwd_rd_addr_en(bwd_rd_addr_en),
    .bwd_rd_addr_valid(bwd_rd_addr_valid),
    .bwd_rd_addr(bwd_rd_addr),
    .bwd_wr_dta_full(bwd_wr_dta_full),
    .bwd_wr_dta_almost_full(bwd_wr_dta_almost_full),
    .bwd_wr_dta_en(bwd_wr_dta_en),
    .bwd_wr_dta_ack(bwd_wr_dta_ack),
    .bwd_wr_dta(bwd_wr_dta),
    .bwd_rd_dta_almost_empty(bwd_rd_dta_almost_empty),
    .recon_rd_empty(recon_rd_empty),
    .recon_rd_almost_empty(recon_rd_almost_empty),
    .recon_rd_en(recon_rd_en),
    .recon_rd_valid(recon_rd_valid),
    .recon_rd_addr(recon_rd_addr),
    .recon_rd_dta(recon_rd_dta),
    .recon_wr_almost_full(recon_wr_almost_full),
    .disp_rd_addr_empty(disp_rd_addr_empty_fs),
    .disp_rd_addr_en(disp_rd_addr_en),
    .disp_rd_addr_valid(disp_rd_addr_valid),
    .disp_rd_addr(disp_rd_addr),
    .disp_wr_dta_full(disp_wr_dta_full),
    .disp_wr_dta_almost_full(disp_wr_dta_almost_full),
    .disp_wr_dta_en(disp_wr_dta_en),
    .disp_wr_dta_ack(disp_wr_dta_ack),
    .disp_wr_dta(disp_wr_dta),
    .disp_rd_dta_almost_empty(disp_rd_dta_almost_empty),
    .osd_rd_empty(1'b1),
    .osd_rd_almost_empty(1'b1),
    .osd_rd_en(),
    .osd_rd_valid(1'b0),
    .osd_rd_addr(22'd0),
    .osd_rd_dta(64'd0),
    .osd_wr_almost_full(),
    .vbw_rd_empty(vbw_rd_empty),
    .vbw_rd_almost_empty(vbw_rd_almost_empty),
    .vbw_rd_en(vbw_rd_en),
    .vbw_rd_valid(vbw_rd_valid),
    .vbw_rd_dta(vbw_rd_dta),
    .vbw_wr_almost_full(vbw_wr_almost_full),
    .vb_flush(flush_vbuf_eff),
    .vbr_wr_full(vbr_wr_full),
    .vbr_wr_almost_full(vbr_wr_almost_full),
    .vbr_wr_dta(vbr_wr_dta),
    .vbr_wr_en(vbr_wr_en),
    .vbr_wr_ack(vbr_wr_ack),
    .vbr_rd_almost_empty(vbr_rd_almost_empty),
    .mem_req_wr_almost_full(mem_req_wr_almost_full),
    .mem_req_wr_full(mem_req_wr_full),
    .mem_req_wr_overflow(mem_req_wr_overflow),
    .mem_req_rd_cmd(mem_req_rd_cmd),
    .mem_req_rd_addr(mem_req_rd_addr),
    .mem_req_rd_dta(mem_req_rd_dta),
    .mem_req_rd_en(mem_req_rd_en),
    .mem_req_rd_valid(mem_req_rd_valid),
    .mem_res_wr_dta(mem_res_wr_dta),
    .mem_res_wr_en(mem_res_wr_en),
    .mem_res_wr_almost_full(mem_res_wr_almost_full),
    .mem_res_wr_full(mem_res_wr_full),
    .mem_res_wr_overflow(mem_res_wr_overflow),
    .tag_wr_almost_full(tag_wr_almost_full),
    .tag_wr_full(tag_wr_full),
    .tag_wr_overflow(tag_wr_overflow),
    .dbg_vbuf_fill(dbg_vbuf_fill),
    .vbuf_wr_cnt(),
    .vbuf_wr_pulse()
    );

  framestore_reader
    #(.fifo_addr_depth(FWD_ADDR_DEPTH),
    .fifo_dta_depth(FWD_DTA_DEPTH),
    .fifo_addr_threshold(FWD_ADDR_THRESHOLD),
    .fifo_dta_threshold(FWD_DTA_THRESHOLD))
    fwd_reader (
    .rst(sync_rst),
    .clk(clk),
    .wr_addr_clk_en(fwd_wr_addr_clk_en),
    .wr_addr_full(fwd_wr_addr_full),
    .wr_addr_almost_full(fwd_wr_addr_almost_full),
    .wr_addr_en(fwd_wr_addr_en),
    .wr_addr_ack(fwd_wr_addr_ack),
    .wr_addr(fwd_wr_addr),
    .wr_addr_overflow(fwd_wr_addr_overflow),
    .rd_dta_clk_en(fwd_rd_dta_clk_en),
    .rd_dta_almost_empty(fwd_rd_dta_almost_empty),
    .rd_dta_empty(fwd_rd_dta_empty),
    .rd_dta_en(fwd_rd_dta_en),
    .rd_dta_valid(fwd_rd_dta_valid),
    .rd_dta(fwd_rd_dta),
    .rd_addr_empty(fwd_rd_addr_empty),
    .rd_addr_en(fwd_rd_addr_en),
    .rd_addr_valid(fwd_rd_addr_valid),
    .rd_addr(fwd_rd_addr),
    .wr_dta_full(fwd_wr_dta_full),
    .wr_dta_almost_full(fwd_wr_dta_almost_full_deep),
    .wr_dta_en(fwd_wr_dta_en),
    .wr_dta_ack(fwd_wr_dta_ack),
    .wr_dta(fwd_wr_dta),
    .wr_dta_overflow(fwd_wr_dta_overflow)
    );

  framestore_reader
    #(.fifo_addr_depth(BWD_ADDR_DEPTH),
    .fifo_dta_depth(BWD_DTA_DEPTH),
    .fifo_addr_threshold(BWD_ADDR_THRESHOLD),
    .fifo_dta_threshold(BWD_DTA_THRESHOLD))
    bwd_reader (
    .rst(sync_rst),
    .clk(clk),
    .wr_addr_clk_en(bwd_wr_addr_clk_en),
    .wr_addr_full(bwd_wr_addr_full),
    .wr_addr_almost_full(bwd_wr_addr_almost_full),
    .wr_addr_en(bwd_wr_addr_en),
    .wr_addr(bwd_wr_addr),
    .wr_addr_ack(bwd_wr_addr_ack),
    .wr_addr_overflow(bwd_wr_addr_overflow),
    .rd_dta_clk_en(bwd_rd_dta_clk_en),
    .rd_dta_almost_empty(bwd_rd_dta_almost_empty),
    .rd_dta_empty(bwd_rd_dta_empty),
    .rd_dta_en(bwd_rd_dta_en),
    .rd_dta_valid(bwd_rd_dta_valid),
    .rd_dta(bwd_rd_dta),
    .rd_addr_empty(bwd_rd_addr_empty),
    .rd_addr_en(bwd_rd_addr_en),
    .rd_addr_valid(bwd_rd_addr_valid),
    .rd_addr(bwd_rd_addr),
    .wr_dta_full(bwd_wr_dta_full),
    .wr_dta_almost_full(bwd_wr_dta_almost_full_deep),
    .wr_dta_en(bwd_wr_dta_en),
    .wr_dta_ack(bwd_wr_dta_ack),
    .wr_dta(bwd_wr_dta),
    .wr_dta_overflow(bwd_wr_dta_overflow)
    );

  /* Deep reference prefetch baked ON (1'b1) */
  ref_dta_gate fwd_ref_gate (
    .clk(clk), .rst_n(sync_rst),
    .wr_ack(fwd_wr_dta_ack), .rd_valid(fwd_rd_dta_valid),
    .almost_full_deep(fwd_wr_dta_almost_full_deep),
    .prefetch_en(1'b1),
    .almost_full(fwd_wr_dta_almost_full));

  ref_dta_gate bwd_ref_gate (
    .clk(clk), .rst_n(sync_rst),
    .wr_ack(bwd_wr_dta_ack), .rd_valid(bwd_rd_dta_valid),
    .almost_full_deep(bwd_wr_dta_almost_full_deep),
    .prefetch_en(1'b1),
    .almost_full(bwd_wr_dta_almost_full));

  framestore_writer
    #(.fifo_depth(RECON_DEPTH),
    .fifo_threshold(RECON_THRESHOLD))
    recon_writer (
    .rst(sync_rst),
    .clk(clk),
    .clk_en(1'b1),
    .wr_full(recon_wr_full),
    .wr_almost_full(recon_wr_almost_full),
    .wr_en(recon_wr_en),
    .wr_ack(recon_wr_ack),
    .wr_addr(recon_wr_addr),
    .wr_dta(recon_wr_dta),
    .wr_overflow(recon_wr_overflow),
    .rd_empty(recon_rd_empty),
    .rd_almost_empty(recon_rd_almost_empty),
    .rd_en(recon_rd_en),
    .rd_valid(recon_rd_valid),
    .rd_addr(recon_rd_addr),
    .rd_dta(recon_rd_dta)
    );

  framestore_reader
    #(.fifo_addr_depth(DISP_ADDR_DEPTH),
    .fifo_dta_depth(DISP_DTA_DEPTH),
    .fifo_addr_threshold(DISP_ADDR_THRESHOLD),
    .fifo_dta_threshold(DISP_DTA_THRESHOLD))
    disp_reader (
    .rst(disp_rst),   // LD-FORK (seek hold): display path survives a seek reset
    .clk(clk),
    .wr_addr_clk_en(1'b1),
    .wr_addr_full(disp_wr_addr_full),
    .wr_addr_almost_full(disp_wr_addr_almost_full),
    .wr_addr_en(disp_wr_addr_en),
    .wr_addr_ack(disp_wr_addr_ack),
    .wr_addr(disp_wr_addr),
    .wr_addr_overflow(disp_wr_addr_overflow),
    .rd_dta_clk_en(1'b1),
    .rd_dta_almost_empty(disp_rd_dta_almost_empty),
    .rd_dta_empty(disp_rd_dta_empty),
    .rd_dta_en(disp_rd_dta_en),
    .rd_dta_valid(disp_rd_dta_valid),
    .rd_dta(disp_rd_dta),
    .rd_addr_empty(disp_rd_addr_empty),
    .rd_addr_en(disp_rd_addr_en),
    .rd_addr_valid(disp_rd_addr_valid),
    .rd_addr(disp_rd_addr),
    .wr_dta_full(disp_wr_dta_full),
    .wr_dta_almost_full(disp_wr_dta_almost_full),
    .wr_dta_en(disp_wr_dta_en),
    .wr_dta_ack(disp_wr_dta_ack),
    .wr_dta(disp_wr_dta),
    .wr_dta_overflow(disp_wr_dta_overflow)
    );

  /* Watchdog timer (suppressed while paused, prerolling, or freeze_wd) */
  watchdog watchdog (
    .clk(clk),
    .hard_rst(hard_rst),
    .source_select(source_select),
    .repeat_frame((pause | freeze_wd | preroll_armed) ? 5'd31 : repeat_frame),
    .busy(busy),
    .watchdog_rst(watchdog_rst),
    .watchdog_interval(watchdog_interval),
    .watchdog_interval_wr(watchdog_interval_wr),
    .watchdog_status_rd(watchdog_status_rd),
    .watchdog_status(watchdog_status)
    );

`ifdef CHECK
  always @(posedge clk)
    if (vbw_wr_overflow) begin
      #0 $display("%m\t*** error: vbw_wr_overflow overflow. **");
      $stop;
    end
`endif

endmodule

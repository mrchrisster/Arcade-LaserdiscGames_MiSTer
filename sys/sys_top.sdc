# Specify root clocks
create_clock -period "50.0 MHz"  [get_ports FPGA_CLK1_50]
create_clock -period "50.0 MHz"  [get_ports FPGA_CLK2_50]
create_clock -period "50.0 MHz"  [get_ports FPGA_CLK3_50]
create_clock -period "100.0 MHz" [get_pins -compatibility_mode *|h2f_user0_clk] 
create_clock -period "100.0 MHz" [get_pins -compatibility_mode spi|sclk_out] -name spi_sck
create_clock -period "10.0 MHz"  [get_pins -compatibility_mode hdmi_i2c|out_clk] -name hdmi_sck

derive_pll_clocks
derive_clock_uncertainty

# Decouple different clock groups (to simplify routing)
# NOTE: emu|pll (80 MHz CLK_CORE + CLK_SDRAM) and the three emu|sys_pll outputs
# (general[0] 27 MHz dot_clk, general[1] 90 MHz clk_mem, general[3] 81 MHz clk_dec)
# cross via dual-clock Gray-pointer FIFOs (vidfeed_cdc, ovl_line_cdc,
# mem_request_fifo, mem_response_fifo, pixel_fifo), 2-FF synchronizers (sync_reg,
# dot_keep_s, dot_shr_voff_s, hsz/vsz_dot_s1), and 4-FF sync_reset chains (reset.v).
# One remaining 81 -> 90 MHz crossing is reset|sync_reset:clk_sreset_2|syncrst into
# framestore's mem_request_fifo / mem_response_fifo / mem_req_prefetch (used as
# active-low async reset and M10K write-enable gate on the 90 MHz side). This is
# harmless: reset.v holds global_rst low for >=3 cycles of all three clocks (>=10
# cycles of 90 MHz), and on release mem_shim_burst is held in reset (mem_rst_n)
# while framestore_request clears frame RAM for 491,519 cycles before traffic starts.
# Keeping general[1] (90 MHz) and general[3] (81 MHz) in one group forced TimeQuest
# and the Fitter to time impossible 1.234 ns 10:9 beat edges (-1,640 ns fake TNS).
set_clock_groups -exclusive \
   -group [get_clocks { *|pll|pll_inst|altera_pll_i|*[*].*|divclk}] \
   -group [get_clocks { *|sys_pll|altera_pll_i|general[0].*|divclk}] \
   -group [get_clocks -nowarn { *|sys_pll|altera_pll_i|general[1].*|divclk}] \
   -group [get_clocks { *|sys_pll|altera_pll_i|general[3].*|divclk}] \
   -group [get_clocks { pll_hdmi|pll_hdmi_inst|altera_pll_i|*[0].*|divclk}] \
   -group [get_clocks { pll_audio|pll_audio_inst|altera_pll_i|*[0].*|divclk}] \
   -group [get_clocks { spi_sck}] \
   -group [get_clocks { hdmi_sck}] \
   -group [get_clocks { *|h2f_user0_clk}] \
   -group [get_clocks { FPGA_CLK1_50 }] \
   -group [get_clocks { FPGA_CLK2_50 }] \
   -group [get_clocks { FPGA_CLK3_50 }]

set_false_path -from [get_ports {KEY*}]
set_false_path -from [get_ports {BTN_*}]
set_false_path -to   [get_ports {LED_*}]
set_false_path -to   [get_ports {VGA_*}]
set_false_path -from [get_ports {VGA_EN}]
set_false_path -to   [get_ports {AUDIO_SPDIF}]
set_false_path -to   [get_ports {AUDIO_L}]
set_false_path -to   [get_ports {AUDIO_R}]
set_false_path -from {get_ports {SW[*]}}
set_false_path -to   {cfg[*]}
set_false_path -from {cfg[*]}
set_false_path -from {VSET[*]}
set_false_path -to   {wcalc[*] hcalc[*]}
set_false_path -to   {hdmi_width[*] hdmi_height[*]}
set_false_path -to   {deb_* btn_en btn_up}

set_multicycle_path -to {*_osd|osd_vcnt*} -setup 2
set_multicycle_path -to {*_osd|osd_vcnt*} -hold 1

set_false_path -to   {*_osd|v_cnt*}
set_false_path -to   {*_osd|v_osd_start*}
set_false_path -to   {*_osd|v_info_start*}
set_false_path -to   {*_osd|h_osd_start*}
set_false_path -from {*_osd|v_osd_start*}
set_false_path -from {*_osd|v_info_start*}
set_false_path -from {*_osd|h_osd_start*}
set_false_path -from {*_osd|rot*}
set_false_path -from {*_osd|dsp_width*}
set_false_path -to   {*_osd|half}

set_false_path -to   {WIDTH[*] HFP[*] HS[*] HBP[*] HEIGHT[*] VFP[*] VS[*] VBP[*]}
set_false_path -from {WIDTH[*] HFP[*] HS[*] HBP[*] HEIGHT[*] VFP[*] VS[*] VBP[*]}
set_false_path -to   {FB_BASE[*] FB_BASE[*] FB_WIDTH[*] FB_HEIGHT[*] LFB_HMIN[*] LFB_HMAX[*] LFB_VMIN[*] LFB_VMAX[*]}
set_false_path -from {FB_BASE[*] FB_BASE[*] FB_WIDTH[*] FB_HEIGHT[*] LFB_HMIN[*] LFB_HMAX[*] LFB_VMIN[*] LFB_VMAX[*]}
set_false_path -to   {vol_att[*] scaler_flt[*] led_overtake[*] led_state[*]}
set_false_path -from {vol_att[*] scaler_flt[*] led_overtake[*] led_state[*]}
set_false_path -from {aflt_* acx* acy* areset* arc*}
set_false_path -from {arx* ary*}
set_false_path -from {vs_line*}
set_false_path -from {ColorBurst_Range* PhaseInc* pal_en cvbs yc_en}

set_false_path -from {ascal|o_ihsize*}
set_false_path -from {ascal|o_ivsize*}
set_false_path -from {ascal|o_format*}
set_false_path -from {ascal|o_hdown}
set_false_path -from {ascal|o_vdown}
set_false_path -from {ascal|o_hmin* ascal|o_hmax* ascal|o_vmin* ascal|o_vmax* ascal|o_vrrmax* ascal|o_vrr}
set_false_path -from {ascal|o_hdisp* ascal|o_vdisp*}
set_false_path -from {ascal|o_htotal* ascal|o_vtotal*}
set_false_path -from {ascal|o_hsstart* ascal|o_vsstart* ascal|o_hsend* ascal|o_vsend*}
set_false_path -from {ascal|o_hsize* ascal|o_vsize*}

set_false_path -from {mcp23009|flg_*}
set_false_path -to   {sysmem|fpga_interfaces|clocks_resets|f2h*}

# Pooled Z80s (z80w_0 <= 5 MHz = 1-in-16 CEN, z80_1 = 2.5 MHz = 1-in-32 CEN on 80 MHz CLK_CORE)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|T80s:*|T80:u0|*}] -to [get_keepers -nowarn {emu:emu|T80s:*|T80:u0|*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|T80s:*|T80:u0|*}] -to [get_keepers -nowarn {emu:emu|T80s:*|T80:u0|*}] -hold 1

# Overlay pixel coordinates (core_hraw advances on 10 MHz core_ce_pix = every 8 CLK_CORE cycles)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ovl_line_cdc:u_ovl_cdc|core_hraw*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ovl_line_cdc:u_ovl_cdc|core_hraw*}] -hold 1

# Super Don pixel output: the line number steps together with core_hraw = 0, whose first pixel is stored 4 clocks later
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ovl_line_cdc:u_ovl_cdc|core_sy[*]}] -to [get_keepers -nowarn {emu:emu|SuperDon:sdq_inst|pix_q[*] emu:emu|SuperDon:sdq_inst|dpram_dc:u_prom|*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ovl_line_cdc:u_ovl_cdc|core_sy[*]}] -to [get_keepers -nowarn {emu:emu|SuperDon:sdq_inst|pix_q[*] emu:emu|SuperDon:sdq_inst|dpram_dc:u_prom|*}] -hold 1

# Boot-only SDRAM phase calibration sweep (t_cur/t_first written once per sweep step, read in S_PICK)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|dl2_sdram:dl2_ram|sdram_phase_cal:phase_cal|t_*}] -to [get_keepers -nowarn {emu:emu|dl2_sdram:dl2_ram|sdram_phase_cal:phase_cal|tgt*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|dl2_sdram:dl2_ram|sdram_phase_cal:phase_cal|t_*}] -to [get_keepers -nowarn {emu:emu|dl2_sdram:dl2_ram|sdram_phase_cal:phase_cal|tgt*}] -hold 1

# LD-V1000 field-rate history classifier (ht[] updated once per 16.68 ms video field = 1.33M cycles)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ldp_top:ldp_0|ldv1000_fw:u_ldv1000_fw|ldv_follow:u_follow|ht*}] -to [get_keepers -nowarn {emu:emu|ldp_top:ldp_0|ldv1000_fw:u_ldv1000_fw|ldv_follow:u_follow|cls_r*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|ldp_top:ldp_0|ldv1000_fw:u_ldv1000_fw|ldv_follow:u_follow|ht*}] -to [get_keepers -nowarn {emu:emu|ldp_top:ldp_0|ldv1000_fw:u_ldv1000_fw|ldv_follow:u_follow|cls_r*}] -hold 1

# Cliff Hanger TMS9928A mode/base registers (written by 4 MHz Z80 <= 1 MHz, quasi-static)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|CliffHanger:cliff_inst|tms9928a_regs:u_tms|regs*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|CliffHanger:cliff_inst|tms9928a_regs:u_tms|regs*}] -hold 1

# Board select (one bit per game, written once while a game loads and its board is in reset): static in play
set_multicycle_path -from [get_keepers -nowarn {emu:emu|brd[*]*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|brd[*]*}] -hold 1
set_multicycle_path -from [get_keepers -nowarn {emu:emu|game_mod[*]*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|game_mod[*]*}] -hold 1

# Dragon's Lair II text position (written when the game places its text, still while the picture is drawn)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|d2_org_x[*]* emu:emu|d2_org_y[*]*}] -setup 2
set_multicycle_path -from [get_keepers -nowarn {emu:emu|d2_org_x[*]* emu:emu|d2_org_y[*]*}] -hold 1

# Badlands 6809 (E = 1-in-44 CEN): its registers step on E, its outputs are taken 8 clocks later, its data input
# is written 13 clocks after E and used at Q (33) and E (44)
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -setup 4
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -hold 3
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|di[*]}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -setup 4
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|di[*]}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -hold 3
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|a[*] emu:emu|Badlands:badlands_inst|dq[*] emu:emu|Badlands:badlands_inst|rw emu:emu|Badlands:badlands_inst|rom_addr[*]}] -setup 4
set_multicycle_path -from [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|mc6809is:u_cpu|*}] -to [get_keepers -nowarn {emu:emu|Badlands:badlands_inst|a[*] emu:emu|Badlands:badlands_inst|dq[*] emu:emu|Badlands:badlands_inst|rw emu:emu|Badlands:badlands_inst|rom_addr[*]}] -hold 3

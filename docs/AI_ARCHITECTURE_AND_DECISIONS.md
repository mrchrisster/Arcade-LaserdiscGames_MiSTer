# AI Engineering Guide: Architecture, Decisions & Debugging Playbook

> **Audience:** Future AI agents and maintainers debugging, extending, or modifying the native `.m2v` + `.ogg` + `.tar` pipeline in `Arcade-LaserdiscGames_MiSTer` (Cyclone V `5CSEBA6U23I7`, stock MiSTer Main).

---

## 1. Non-Negotiable Hardware Invariants ("Do Not Break")

1. **DDR3 `ram1` Must Remain 100% Exclusive to `mpeg2video`:**
   - `DDRAM_*` (`ram1`, `clk_mem = 90 MHz`) is owned solely by `u_mem_shim_burst` (`rtl/mpeg2/mem_shim_burst.sv`).
   - Per `MiSTer_DVD/docs/hw_budget_and_lessons.md §2`, sharing `ram1` with any other master causes read-arbitration occupancy stalls and dropped MPEG-2 frames even at low bandwidth.
   - **Never** connect RV32, GP World sprites, or any other master to `DDRAM_*`. Put all non-MPEG-2 DDR3 traffic on `DDRAM2_*` (`ram2`) via `rtl/rv32/ram2_arbiter.sv`.
2. **Physical DDR3 windows (`0x3000_0000 .. 0x31FF_FFFF`):**
   - `ram1` (`mpeg2video`): `0x3000_0000 .. 0x305F_FFFF` (6 MB, word address `{7'b0011000, word_addr[21:0]}`).
   - `ram2`: RV32 arena `0x3100_0000 .. 0x31FF_FFFF` (16 MB, word address `{8'b00110001, addr[23:3]}` = word base `29'h0620_0000`); GP World sprites at `0x30C8_0000`. (Before 2026-12-13 these docs wrongly said `0x3080_0000`; the RTL has always used `0x3100_0000`.)
   - `ascal` / MiSTer HDMI scaler uses `0x2000_0000+` (`vbuf`). Do not overlap any of these three regions.
3. **`sys/sys_top.v` `ram2` & `ddr_svc` Wiring:**
   - `MISTER_DISABLE_ALSA=1` is set and `MISTER_FB=1` is removed in `Arcade-LaserdiscGames.qsf`.
   - `ddr_svc` is intentionally kept instantiated with its `ram_*` inputs tied off (`svc_*`) and its `ram_bcnt` port **still named `ram2_bcnt`** because `pal_a` at `sys/sys_top.v` references `ram2_bcnt[6:0]`. Do not remove `ram2_bcnt` without also updating `pal_a`.
4. **`.qsf` `SEARCH_PATH` Ordering:**
   - `rtl/mpeg2/mem_override` **MUST** precede `rtl/mpeg2` in `Arcade-LaserdiscGames.qsf` (and `-I` flags in `iverilog`) so the MP@ML `mem_codes.v` and `fifo_size.v` overrides win over upstream defaults.
5. **Quartus `SMART_RECOMPILE` Caveat with `fw_rom.hex`:**
   - `rtl/rv32/fw_rom.hex` is loaded via `$readmemh(FW_HEX, fw_rom)` inside `rtl/rv32/rv32_subsys.sv`.
   - Quartus 17.0 `SMART_RECOMPILE ON` does **not** track `$readmemh` files as synthesis dependencies! If you rebuild `fw/build_fw.py` without modifying any `.v`/`.sv` file, Quartus may skip `quartus_map` and reuse the stale ROM image.
   - **Rule:** When rebuilding firmware-only changes for hardware, either touch `rtl/rv32/rv32_subsys.sv`, run `quartus_map` explicitly, or delete `db/` before `quartus_sh --flow compile`.
6. **Single True-Dual-Port M10K Inference on `fw_rom`:**
   - In `rtl/rv32/rv32_subsys.sv`, both Port A (`i_hrdata <= fw_rom[i_haddr[15:2]]`) and Port B (`d_rom_q <= fw_rom[d_rom_addr]`) **must read unconditionally** (matching clock enables). Wrapping Port B in `if (d_hready)` causes Quartus 17.0 to duplicate `fw_rom` into two 64-M10K ROMs (+64 M10K waste, which would blow the M10K budget!).

---

## 2. Clock Domains & CDC Architecture

| Clock | Freq | Source | Consumers | Fmax Gate (100C / -40C) |
|---|---|---|---|---|
| `clk_dec` | 81.0 MHz | `sys_pll.outclk_3` | `mpeg2video` compute | ≥ 81.0 MHz (target ≥ 86 MHz; actual ~95.4 MHz) |
| `clk_mem` | 90.0 MHz | `sys_pll.outclk_1` | `DDRAM_CLK`, `mem_shim_burst`, `mpeg2video.mem_clk` | ≥ 90.0 MHz (actual ~103.5 MHz) |
| `dot_clk` | 27.0 MHz | `sys_pll.outclk_0` | `mpeg2video` pixel/sync, `led_band`, `gamma_fast`, `ovl_line_cdc` read | ≥ 27.0 MHz (actual ~35.8 MHz) |
| `CLK_CORE` | 80.0 MHz | `pll.outclk_0` | All arcade boards, `hps_io`, `m2v_es_streamer`, `sd_arb`, `u_audio_fifo`, `ovl_line_cdc` write | ≥ 80.0 MHz (actual ~84.0 MHz) |
| `CLK_SDRAM` | 80.0 MHz | `pll.outclk_1` | Phase-steppable DL2 SDRAM (`dl2_sdram`) | ≥ 80.0 MHz |
| `CLK_RV` | 40.0 MHz | `pll.outclk_2` | `Hazard3` RV32IMC, `fw_rom`, `tcm_ram`, `u_dcache`, `ram2_arbiter`, `DDRAM2_CLK` | ≥ 40.0 MHz (+11.4 ns slack, ~73 MHz actual) |

### Why `CLK_RV = 40 MHz` (Exact Phase-Aligned `/2` of `CLK_CORE = 80 MHz`)
- Hazard3 is a 3-stage pipeline (`Fetch -> Decode+Execute -> Writeback`). At 80 MHz (`12.5 ns`) on Cyclone V speed grade 7, enabling `EXTENSION_C=1` (combinational RVC decompressor: ~5.6 ns), `MULH_FAST=1` (33×33-bit single-cycle DSP chain: ~13.8 ns), or `frontend -> decode -> alu/shifter` (~13.25 ns) fails 80 MHz timing.
- Adding `outclk_2 = 40 MHz` (`c_cnt_hi_div2=10, c_cnt_lo_div2=10` from the **same** 800 MHz VCO in `rtl/pll/pll_0002.v`) gives Hazard3 a `25.0 ns` period with **zero extra PLLs** and **synchronous phase alignment** with `CLK_CORE`:
  - Allows turning **ON** `EXTENSION_C=1`, `MUL_FAST=1`, `MULH_FAST=1`, `BRANCH_PREDICTOR=1` simultaneously.
  - Single-cycle `MULH` makes Tremor's fixed-point `MULT32` MDCT **~1.6× faster** at 40 MHz than 80 MHz with sequential `MULH` (steady-state Vorbis decode uses ~605 cycles/sample out of 907 budget = ~67% CPU @ 40 MHz).
  - `EXTENSION_C=1` shrinks firmware code size by ~28%, allowing VLDP + Tremor + `libogg` + POSIX `.tar` to fit in `58,808 / 65,536` bytes of ROM.
  - `CLK_CORE` immediately recovers to ~84–88 MHz.
- **Note on `rtl/pll/pll_0002.v`:** This file is hand-edited; regenerating it via the Quartus MegaWizard will silently revert `outclk_0`/`outclk_1`/`outclk_2`!

### CDC Boundaries
- **`CLK_CORE` (80 MHz) ↔ `CLK_RV` (40 MHz):** Synchronous `/2` from the same PLL VCO (12.5 ns window). Single-cycle commands (`hdr_wr`, `dma_start`, `dma_stop`, `cdc_flush`, `aud_wr`, `aud_flush`, `aud_clr_ur`, `sd_req`, `sd_clr`, `clr_seek`, `set_vrdy`, `clr_vrdy`) use toggle-to-1-cycle-pulse bridges (`rv_*_tgl ^ c_*_q`). `SD_BUF` (`sd_buf_b0..b3`) is a dual-clock M10K written on `clk_core` and read on `clk_rv`.
- **`CLK_RV` (40 MHz) ↔ `clk_dec` (81 MHz):** Asynchronous PLLs (`set_clock_groups -exclusive` in `sys/sys_top.sdc`).
  - `soft_flush` / `vbuf_flush`: 2-FF + edge-detect toggle synchronizers.
  - `preroll_load`: **3-FF** edge detector (`s_preroll_load_d[3] ^ s_preroll_load_d[2]`) while `preroll_cnt_c` uses a 2-FF synchronizer (`preroll_cnt_d2`). This extra 1-cycle delay guarantees all 6 bits of `preroll_cnt_d2` are 100% settled before `mpeg_preroll_load_dec` pulses.
  - Status (`preroll_done`, `preroll_active`, `mpeg_busy`, `video_live`, `dbg_preroll_cnt`): 2-FF synchronized back to `clk_rv`.
- **`CLK_CORE` (80 MHz) → `clk_dec` (81 MHz) ES Data:** `vidfeed_cdc` dual-clock FIFO. **CRITICAL:** `vidfeed_cdc.rst_n` is wired to `mpeg_rst_n && !rv_cdc_flush`. Firmware MUST pulse `MPEG_CMD_CDC_FLUSH` on every seek to purge up to 64 stale pre-seek ES bytes before starting DMA.
- **`CLK_CORE` (80 MHz) → `dot_clk` (27 MHz) Overlays:** `ovl_line_cdc` line-buffer CDC (`rtl/video/ovl_line_cdc.sv`) bridges all 6 non-LED arcade overlays (`dl2_text`, `cliff`, `sdq`, `mach3`, `gpw`, `astron`). `led_band` runs directly on `dot_clk`.

---

## 3. Memory Map & MMIO Reference

### RV32IMC Address Space (`rtl/rv32/rv32_subsys.sv`)
| RV32 Address | Size | Backing Hardware | Purpose |
|---|---|---|---|
| `0x0000_0000 .. 0x0000_FFFF` | 64 KB | Dual-port M10K ROM (`fw_rom.hex`, 64 M10Ks) | `.text`, `.rodata`, `.srodata` (0-wait I-port & D-port) |
| `0x1000_0000 .. 0x1000_1FFF` | 8 KB | Byte-enabled M10K TCM (`tcm_b0..b3`, 8 M10Ks) | `.data`, `.bss` (0-wait, includes 1-cycle RAW bypass) |
| `0x2000_0000 .. 0x20FF_FFFF` | 16 MB | 16 KB Direct-Mapped Write-Through D-Cache with a 4-entry posted-write queue (`u_dcache`) → DDR3 `ram2` | Physical `0x3100_0000 .. 0x31FF_FFFF` |
| `0x4000_0000 .. 0x4000_FFFF` | 64 KB | MMIO Peripherals + 4 KB `SD_BUF` BRAM | Control/status & sector read window |

### DDR3 `ram2` Physical Arena (`0x3100_0000 .. 0x31FF_FFFF`)
| RV32 Addr | Physical DDR3 Addr | Size | Purpose |
|---|---|---|---|
| `0x2000_0000 .. 0x2007_FFFF` | `0x3100_0000` | 512 KB | **RV32 Stack** (`_stack_top = 0x20080000`, grows downward). **CRITICAL:** Must stay in DDR3, NOT in 8 KB TCM — Tremor's `mdct_backward()` calls `alloca(4096)` on the stack, which overflows 8 KB TCM into `.bss`! |
| `0x2008_0000 .. 0x2017_FFFF` | `0x3108_0000` | 1 MB | Tremor Ogg Vorbis heap & unpacked VQ codebooks (`fw/heap.c`) |
| `0x2018_0000 .. 0x2027_FFFF` | `0x3118_0000` | 1 MB | `uint32_t frame_pos[262144]` I-frame byte-offset index |
| `0x2028_0000 .. 0x202F_FFFF` | `0x3128_0000` | 512 KB | 4 KB `.ogg` sector read-ahead cache (`vorbis_player.c`) |
| `0x2030_0000 .. 0x2031_FFFF` | `0x3130_0000` | 128 KB | POSIX `.tar` member directory (`DDR2_TAR_MEMBERS`, up to 512 members) |
| `0x2032_0000 .. 0x2033_FFFF` | `0x3132_0000` | 128 KB | Parsed Daphne `.txt` framefile segments (`DDR2_TAR_SEGS`, up to 256 segments) |
| *(Hardware only)* | `0x30C8_0000` | 512 KB | GP World sprite ROM (`gpw_spr_mem #(.BASE(28'h0C80000))` via `ram2_arbiter.sv`) |

### Key MMIO Registers (`fw/mmio.h`)
- `0x4000_0000` / `0x4000_0004`: `SYS_MTIME_LO` / `HI` (40 MHz `clk_rv` cycle counter)
- `0x4000_0008`: `SYS_DBG_SCRATCH` (diagnostic telemetry — see codes below)
- `0x4000_0100..0x4000_0124`: `SD_CTRL` (`hps_io` `VDNUM=3`: SC0=`.m2v`/`.tar`, SC1=`.ogg`, SC2=`.dat`)
- `0x4000_1000..0x4000_1FFF`: `SD_BUF` (4 KB BRAM window, 1–8 sectors per CPU read)
- `0x4000_0200..0x4000_0218`: `MPEG_CTRL` (status, flush/preroll/DMA cmd, LBA/off/max/hdr_len, pause)
- `0x4000_0300..0x4000_03FF`: `MPEG_HDR_RAM` (256-byte Sequence Header write window into `m2v_es_streamer`)
- `0x4000_0400..0x4000_040C`: `LD_BOARD_IF` (`LD_STAT`, `LD_CTRL`, `LD_SEEK_FRAME` = the commanded target latched on `fb_seek_edge`, `LD_LEADER_OVR` = MRA disc-offset override `[16]` valid / `[15:0]` frame)
- `0x4000_0500..0x4000_0508`: `AUDIO_PCM_FIFO` (4096×32b 44.1 kHz stereo ring, `aud_primed` at ≥ 3072 samples)

### `SYS_DBG_SCRATCH` Telemetry Codes (Useful in Sim & SignalTap)
- `0x11110001`: RV32IMC booted `crt0.S` and entered `main()`.
- `0x5Axxxxxx`: Standalone SC0 `.m2v` mounted & indexed (`xxxxxx` = picture count).
- `0x5B000001` / `0x5B0000EE`: SC1 `.ogg` Tremor `ov_open_callbacks()` + codebook pre-init succeeded / failed.
- `0x5Cnnxxxx`: POSIX `.tar` + `.txt` mounted (`nn` = segment count, `xxxx` = pic count in seg 0).
- `0x6Bxxxxxx`: `vldp_search()` completed and asserted `video_ready` (`bits[23:18]` = `s_frames_to_skip`, `bits[17:0]` = `disc_frame`).

### Seek trace (hardware)
Header word 4 counts audio FIFO underruns while the disc plays. Records: `MOUNT` (index load ms in `w4[31:16]`), `SEEK`, `PLAY` (`w4` = underruns so far), `JUMP`, `AOPEN` (`.ogg` open ms, setup-cache hits, rate/channels/kbps), `ASTAT` (once a second while playing: ticks inside `ov_read`, SD wait and reads, FIFO-push ticks, frames pushed, lowest FIFO level, longest decode, decode errors, EOF hits, underruns).
The firmware logs every mount, seek, play start/stop and unexplained frame jump to a 2048-record ring at RV32 `0x20F0_0000` (physical `0x31F0_0000`; the D-cache is write-through). Dump it on the MiSTer with `python3 -c "import mmap,os;f=os.open('/dev/mem',os.O_RDONLY|os.O_SYNC);m=mmap.mmap(f,0x11000,mmap.MAP_SHARED,mmap.PROT_READ,offset=0x31F00000);open('/tmp/ldtrace.bin','wb').write(m[:])"` (`dd` on `/dev/mem` fails with "Bad address") and decode it with `python tools/ldtrace_decode.py ldtrace.bin`.

### Frame mapping (matches Daphne)
- Disc rate per game, as Daphne's game classes: Dragon's Lair and Space Ace 23.976 fps, every other game (Dragon's Lair II included) 29.97 fps.
- `.m2v` frame = (disc frame − disc offset), rescaled by `.m2v fps / disc fps` when the file's sequence-header rate differs (Daphne `ldp-vldp.cpp:549-556`). Audio seeks by disc time.
- Disc offset = Daphne's framefile number. A `.tar` reads it from its `.txt`; a standalone `.m2v` takes it from the MRA (`<rom index="1">` bytes 3–4, little-endian), else Dragon's Lair 150 and others 0.
- The decoder pauses whenever the disc is not moving (STOP, PARK, still frame, SEARCH busy), as Daphne's VLDP holds the searched frame until PLAY.

---

## 4. Critical Bugs Fixed & Subtle RTL/Firmware Decisions

### A. MPEG-2 Preroll Skip & B-Frame `recon_writer` Drain Race
- **Problem:** When landing on a B-frame (Seek #1, Frame 5), `motcomp_picbuf` raises `output_frame_valid` as soon as `motcomp_addrgen` pops the next picture's `update_picture_buffers`, while the last macroblock row of the B-frame is still in `dst_fifo` / `motcomp_recon` / `recon_writer`. Because `do_disp` outranks `do_recon` in `framestore_request.v`, `resample` immediately read stale pixels from the previous frame on the bottom rows of raster 0.
- **Fix:** Exported `output recon_idle` from `rtl/mpeg2/motcomp.v` (`dst_rd_empty && dct_block_rd_empty && frame_idct_dta_empty && idct_rd_dta_empty`). In `rtl/mpeg2/mpeg2video.v`, `recon_quiet_cnt` waits 32 consecutive quiet cycles (`motcomp_recon_idle && recon_rd_empty && ~recon_wr_en && fwd_rd_addr_empty && bwd_rd_addr_empty`) before advancing preroll or releasing the target frame to `resample`.
- **Preroll Reset Domain:** `preroll_cnt` and `preroll_armed` in `mpeg2video.v` are reset by `hard_rst` (NOT `sync_rst`) so they survive `soft_flush`.
- **Open-GOP Realign Drops:** `rtl/mpeg2/vld.v` emits a 1-cycle registered `realign_drop_pulse` when post-flush open-GOP leading B-frames are dropped before `motcomp_picbuf`; `mpeg2video.v` decrements `preroll_cnt` on both `do_picbuf_skip` and `vld_realign_drop`.

### B. `m2v_es_streamer` Sequence End Trailer & `getbits_fifo`
- **Problem:** A 12-byte `SEQUENCE_END_CODE` trailer (`00 00 01 B7` + 8 zero bytes) could stall inside `vbuf_write` / `getbits_fifo`'s 128-bit read window depending on mod-8 alignment at EOF.
- **Fix:** Extended `D_TRAIL` in `rtl/video/m2v_es_streamer.sv` to **24 bytes** (`00 00 01 B7` + 20 zero pad bytes).

### C. `mem_shim_burst` Dual-Outstanding Bursts in Simulation
- `mem_shim_burst` is instantiated with `.cwf_en(1'b1)` and `.dual_en(1'b1)`. Under `dual_en=1`, it issues a 2nd Avalon-MM `ddr3_read` while beats from the 1st burst are still returning.
- **Rule for Testbenches:** Any behavioral DDR3 slave attached to `mem_shim_burst` **must** implement a multi-entry (e.g., 4-deep) Avalon-MM read-command queue (see `sim/m2_preroll_seek_tb.sv` and `sim/m3_rv32_seek_tb.sv`). A single-outstanding slave with `ddr_busy = 0` will silently drop the 2nd burst and cause `vld_err` mid-stream.
- **Flush Timing in Sim:** Under `SIMULATION_ONLY`, `framestore_request.v` (`STATE_CLEAR = 256`) > `framestore_response.v` (`STATE_FLUSH = 128`) preserves the synthesis invariant that late memory responses drain before new reads issue after `soft_flush`.

### D. `hps_io` `VDNUM=3` SD Arbiter (Zero `sd_buff_wr` Collisions)
- On MiSTer `hps_io`, `sd_buff_addr`, `sd_buff_dout`, and `sd_buff_wr` are shared across all virtual drives (`SC0`, `SC1`, `SC2`).
- `rv32_subsys.sv` enforces strict non-preemptive per-burst arbitration between `m2v_es_streamer` (SC0 DMA) and RV32 CPU (`SD_CTRL` SC0/SC1/SC2). When idle, CPU has priority so Tremor `.ogg` reads on SC1 never starve behind continuous `.m2v` video streaming.
- **Local Busy Flag:** Because `cpu_sd_busy` lives in `clk_core` and `SD_CMD` is written in `clk_rv`, `rv_sd_req_pend` in `clk_rv` is OR'd into `SD_STATUS[8]` so polling `while (SD_STATUS & SD_STAT_CPU_BUSY)` immediately after writing `SD_CMD` never sees a false 0 on the next instruction.

### E. Daphne Field-Coded Streams & Open-GOP Safeguard
- Both `libmpeg2` and `motcomp_picbuf` emit **1 display frame per field pair** on field-coded streams (`uses_fields == 1`, e.g., Thayer's Quest).
- In `fw/main.c`, `vldp_search()` walks by **frame** index `actual` and indexes `frame_pos[uses_fields ? (actual << 1) : actual]` so seeks always land on an even field index (first field of a pair) and `s_frames_to_skip` matches `preroll_cnt` 1:1.
- Exact Daphne Open-GOP Safeguard (`vldp_internal.c:978-983`): if `skipped_I < 2 && s_frames_to_skip < 3 && actual > 0`, step back one more GOP so leading open-GOP B-frames have valid reference frames.

### F. Tremor (`libvorbisidec`) Bare-Metal Optimizations & Pitfalls
- **GCC 14 Pointer Types:** In `fw/ogg/include/ogg/config_types.h`, `ogg_int32_t` MUST be `int` (not `int32_t` which is `long int` on RV32 newlib) so `sharedbook.c` compiles cleanly under GCC 14.
- **Heap Performance (`fw/heap.c`):** Tremor allocates/zeroes ~300 KB of codebook tables in DDR3 `ram2` during init. `fw/heap.c` uses an `O(1)` next-fit rover (`g_heap_rover`) and 32-bit word-aligned `memset`/`memcpy` inside `calloc`/`realloc` (4× faster than byte-wise write-through).
- **One-Time Codebook Unpack on Mount:** `vorbis_open()` calls `ov_pcm_seek(&g_vf, 0)` immediately after `ov_open_callbacks()` so `_make_decode_ready()` (`vorbis_synthesis_init()` + VQ codebook unpack, ~178 ms @ 40 MHz) executes **once on disc mount**, never during gameplay seeks.
- **`.tar` clip switches reuse the decoded setup (2026-12-13):** a Daphne bundle has one `.ogg` per clip, all from one encoder run, so their setup headers are byte-identical. `fw/tremor/info.c` keeps the last stream's `codec_setup_info` (unpacked books + `fullbooks` decode tables) and hands it to the next stream whose setup packet hash, size, channel count and block sizes match; `vorbis_info_clear` skips the cached one. `vorbis_open(..., fresh=0)` on a clip switch therefore keeps the heap (no `heap_reset()`) and skips the decode-from-zero; a failed open retries once as a fresh open. `CHUNKSIZE` in `ivorbisfile.h` is 8 KB instead of 64 KB because every 4 KB is one hps_io request. Native profiling with the firmware allocator: a switch went from ~53 SD reads + ~340 ms CPU to ~27 reads + ~110 ms CPU; 600 random switches decoded bit-identical to fresh opens.
- **Real-time audio decode on hardware (2026-12-13):** on the MiSTer, Tremor decoded lair_HD's 44.1 kHz stereo VBR `.ogg` at only ~84% of real time (`ASTAT`: `ov_read` busy 99% of every second, SD wait ~5 ms/s), giving ~36 FIFO underruns/s, choppy sound and audio drifting behind video. The M4 sim missed it: its DDR3 model answers in one cycle and it plays only 400 samples after priming (`+DDR_RLAT=n`/`+DDR_WBUSY=n` now add DDR3 latency). The fix: the D-cache went to 16 KB and posts stores through a 4-entry queue (the stack and Tremor's buffers are in DDR3, and every store used to stall), and `fw/build_fw.py` compiles the hot decode files (`bitwise`, `block`, `codebook`, `floor1`, `mapping0`, `mdct`, `res012`, `synthesis`, `window`) at `-O2`, the rest at `-Os` to fit the 64 KB ROM. M4 sim with 20-cycle DDR3 reads: 960 → 762 (cache) → ~600 (`-O2`) cycles/sample against a 907 budget. Office MiSTer, DL attract seg 1 (43 s): 0 underruns (was 1483), lowest FIFO level ~2350, `ov_read` busy ~92%, so the margin is thin. Next levers: 32 KB cache (2% more in sim), stack in a larger TCM.
- **Video ES streamer reads 8 sectors per request:** `m2v_es_streamer` fills two 4 KB banks with one hps_io request each (`sd_blk_cnt` up to 7). With one 512-byte sector per request the per-request ARM round trip capped the stream near 0.9 MB/s, which 720x480 lair_HD clips need, and video stuttered.
- **Exact NTSC Sample Timestamp:** `29.97 fps` = `frame * 147147 / 100`; `23.976 fps` = `frame * 147147 / 80` (using 64-bit integer math, zero floating point).
- **A/V Lockstep Release:** On `vldp_search()`, firmware launches MPEG-2 DMA + preroll **first**, runs `vorbis_seek_and_prime()` (flushes `AUDIO_PCM_FIFO`, seeks, primes ≥ 3072 samples) in parallel, waits for `MPEG_STAT_PREROLL_DONE`, and only then asserts `LD_CTRL_SET_VRDY` to release `fb_seek_hold`.

### G. Timing Closure Fixes (All Arcade Boards Enabled)
- `rtl/ldp/ldv1000_fw/ldv_follow.sv`: Added 1-cycle `eval_s1` pipeline stage + 2-cycle multicycle on `ht* -> cls_r*` (evaluated once per 16.68 ms field).
- `rtl/sound/sc02/sc02_filter.v`: Split state `3'd6` into `3'd6` (`res_r <= acc - mul_p`) + `3'd7` (saturate & write back) to break the DSP → 48-bit sub → saturate cone.
- `Arcade-LaserdiscGames.sv`: Registered `d2_org_x` and `d2_org_y` (9600-baud LDP-1450 text origin multiply) to break a 16.5 ns path into `dl2_text`.
- `sys/sys_top.sdc`: Added justified 2-cycle multicycles for:
  - Pooled `T80s` Z80s (1-in-16 / 1-in-32 `CEN`)
  - `u_ovl_cdc|core_hraw*` (advances on 10 MHz `core_ce_pix` = every 8 `CLK_CORE` cycles)
  - `sdram_phase_cal|t_* -> tgt*` (boot-only calibration sweep)
  - `CliffHanger|u_tms|regs*` (Z80-written TMS9928A registers, ≤ 1 MHz)

### H. Making Room (Interstellar, Dec 2026)
With Interstellar the design needed 4,196 to 4,201 LABs; the chip has 4,191. What made it fit (97 to 98% of the ALMs):
- **One 8088** (`rtl/cpu/MCL86/mcl88.sv`, `mcl88_0`) for Dragon's Lair II and the M.A.C.H. 3 family, shared at its pins; each board had a private one.
  `biu_max` takes the timing as an input (`FAST`) instead of parameters. Compared with the old pair clock by clock on random programs, bus waits, interrupts and resets.
- **Super Don Quix-ote's score table** (`sdq_hiscore.sv`) in MLAB memory instead of 960 registers.
- `OPTIMIZATION_TECHNIQUE BALANCED` instead of `SPEED` saves about 300 ALMs more. An `AREA` assignment on single instances had no effect.

### I. Picture Timing Follows MiSTer.ini (Dec 2026)
- "Video Timing" starts as Auto: `CRT 480i` if `MiSTer.ini` describes a CRT, else `HDMI 480p`. `rtl/video/vid_timing_pick.sv` decides, from the
  `cfg` word MiSTer sends. That word arrives after the core has started; until then the picture is 480i, so that a 15 kHz CRT never gets 31 kHz.
- `sys/hps_io.sv` is changed for this (`vga_scaler`, `ini_ok`, `ini_csync`, `ini_ypbpr`, `ini_sog`). Carry the outputs over when updating `sys`.
- Menu bits that change their meaning get a new place, and the module moves saved settings there. See `docs/crt_picture_settings.md`.

### J. LD-V1000 Jumps Take Time (Dec 2026)
- The model steps one track every 50 us, far faster than a real slider. `ldv_mech.sv` adds the pictures the disc gains meanwhile:
  (tracks + 36) / 42, rounded down. Without it Super Don Quix-ote shows the last picture of a wrong scene after some jumps.
- Check a landing only against a film with the disc's own picture numbers. See `docs/ldv1000_multi_jump.md` and `docs/disc_captures.md`.

---

## 5. Verification & Build Commands

| Task | Command |
|---|---|
| Rebuild RV32IMC firmware (`rtl/rv32/fw_rom.hex`) | `C:\Python314\python.exe -u fw\build_fw.py` |
| M1 Video & CRT/HDMI Bring-Up Sim | `C:\Python314\python.exe -u sim\run_m1_sim.py` |
| M2 Preroll Skip & Open-GOP Seek Sim (6 seeks) | `C:\Python314\python.exe -u sim\run_m2_sim.py` |
| M3 RV32IMC + `ram2` + Daphne `mpegscan` Seek Sim | `C:\Python314\python.exe -u sim\run_m3_sim.py` |
| M4 Tremor Real-Time Stereo Ogg Vorbis & Seek Sim | `C:\Python314\python.exe -u sim\run_m4_sim.py` |
| M5 POSIX `.tar` + Daphne `.txt` Multi-Segment Sim | `C:\Python314\python.exe -u sim\run_m5_sim.py` |
| LD-V1000 jumps and tracking (Icarus) | `python sim/run_ldv_skip_sim.py --full` |
| LD-V1000 with the player's real program (ModelSim) | `python sim/run_ldv_f2_sim.py` |
| Picture timing choice (Icarus) | `sh sim/run_vid_timing_pick_sim.sh` |
| Quartus 17.0 Two-Corner Gate + Compressed `.rbf` | `C:\Python314\python.exe -u sim\check_quartus_gate.py` |
| Full Clean Release Build & Zip (`releases/`) | `C:\Python314\python.exe -u build_release.py` |

---

## 6. Fast Troubleshooting Table for Future Agents

| Symptom | Most Likely Cause | Where to Look |
|---|---|---|
| Firmware change has no effect on hardware `.rbf` | Quartus `SMART_RECOMPILE` skipped `quartus_map` because `$readmemh("rtl/rv32/fw_rom.hex")` isn't tracked | Re-run `quartus_map` or delete `db/` before compiling |
| Dropped MPEG-2 frames or video shearing | Accidental `ram1` (`DDRAM_*`) sharing or `clk_mem` < 90 MHz | Verify `DDRAM_*` connects ONLY to `u_mem_shim_burst` in `Arcade-LaserdiscGames.sv` |
| Stale pixels on bottom rows right after a seek | `recon_quiet_cnt` bypassed or `vidfeed_cdc` not flushed before `dma_start` | `rtl/mpeg2/mpeg2video.v` (`recon_drained`), `fw/main.c` (`MPEG_CMD_CDC_FLUSH`) |
| Garbled macroblocks after seeking to open-GOP B-frame | Open-GOP safeguard skipped, Sequence Header not replayed, or field-coded odd index | `fw/main.c` (`vldp_search`), `m2v_es_streamer.sv` (`hdr_ram`) |
| Audio underruns or garbled Vorbis decode | Stack overflow (if `_stack_top` moved back into TCM), or `CLK_RV` < 40 MHz / `MULH_FAST=0`, or `.ogg` bitrate > ~192 kbps | `fw/link.ld` (`_stack_top = 0x20080000`), `rtl/rv32/rv32_subsys.sv`, `rtl/rv32/rv32_ddr2_dcache.sv`, `fw/build_fw.py` (hot files at `-O2`); read the `ASTAT` trace records first |
| Audio and video out of sync after seek | Wrong `g_disc_leader` or `g_disc_2997` for `game_mod`, or `LD_CTRL_SET_VRDY` asserted before `vorbis_seek_and_prime()` | `fw/main.c` (`configure_game_defaults`, `vldp_search`) |
| `.tar` game (e.g. DL2) doesn't mount | Archive is compressed (`.tar.gz`) or GNU/PAX format without `ustar` @ offset 257, or `> 256` segments / `> 512` members | `fw/tar_vldp.c` (`TAR_MAX_MEMBERS`, `TAR_MAX_SEGS`, `tar_try_mount`) |
| Quartus M10K overflow (> 553) | `fw_rom` duplicated into 128 M10Ks due to asymmetric port enables | `rtl/rv32/rv32_subsys.sv` (keep both `fw_rom` reads unconditional) |
| `CLK_CORE` fails 80 MHz in TimeQuest | New combinational path on `CLK_CORE`, or `CLK_RV` / `sys_pll` clock group broken | Run `quartus_sta` on `counter[0].output_counter|divclk`; check `sys/sys_top.sdc` |

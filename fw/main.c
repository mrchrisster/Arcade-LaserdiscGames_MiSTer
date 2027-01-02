/*
 * main.c — RV32IMC Daphne VLDP Seek + Tremor Ogg Vorbis + POSIX .tar Controller
 *
 * Supports:
 *   1. Standalone SC0 (.m2v) + SC1 (.ogg) + optional SC2 (.dat)
 *   2. Uncompressed POSIX .tar on SC0 containing Daphne <game>.txt framefile +
 *      multi-file .m2v / .ogg / .dat segments (e.g. Dragon's Lair II's 209 files)
 */

#include <stdint.h>
#include "mmio.h"
#include "vorbis_player.h"
#include "tar_vldp.h"
#include "singe_rom.h"

static volatile uint32_t *const frame_pos = (volatile uint32_t *)DDR2_FRAME_POS;

static uint32_t g_m2v_base    = 0;
static uint32_t g_m2v_size    = 0;
static uint32_t g_total_pics  = 0;
static uint32_t g_uses_fields = 0;
static uint32_t g_hdr_len     = 0;
static int32_t  g_disc_leader = 0;
static uint32_t g_no_picture  = 0;   /* a film is loaded, but nothing has started the video stream yet */
static uint32_t g_disc_2997   = 0;
static uint32_t g_mpeg_fpks   = 0;   /* .m2v frame rate x1000 from its sequence header; 0 = unknown */

/* MPEG-2 frame_rate_code -> frames per 1000 s (ISO 13818-2 Table 6-4) */
static const uint16_t k_mpeg_fpks[16] = {
    0, 23976, 24000, 25000, 29970, 30000, 50000, 59940, 60000, 0, 0, 0, 0, 0, 0, 0
};
static uint32_t g_indexed     = 0;
static int      g_cur_tar_seg = -1;
static int      g_singe_pending;   /* a .tar mounted: look for singe/engine.bin */
static int      g_in_singe;        /* 1 once singe_boot() has entered engine.bin */
/* M.A.C.H. 3 target data (Daphne's m3target.bin, in the disc .tar): its size once loaded into
 * DDR3, the packet last handed to the board, and the bank it went into. */
static uint32_t g_tgt_size, g_tgt_pkt, g_tgt_bank, g_tgt_inwin;
static uint32_t load_member(const char *name, uint32_t addr, uint32_t max);
/* Where the disc last stopped while the picture was left in place. A SEARCH to 0..2 frames
 * after it, in the same clip, is only the game stepping past its own stop: the decoder is
 * already there, so re-seeking would just flash a stale picture (DL dls36: stop 26777, seek
 * 26778). Cleared by every real seek and mount. */
static int      g_stop_valid;
static uint32_t g_stop_frame;
static int      g_stop_seg;

/* ---- Seek trace -------------------------------------------------------------------------
 * Ring of 32-byte records in DDR3 ram2, readable from the HPS through /dev/mem at physical
 * 0x31F00000 (RV32 0x20F00000; the D-cache is write-through, so every store lands at once).
 * Header (words 0..7): magic 'LDTR', records written (monotonic), ring size, record words,
 * w4 = audio FIFO underruns while the disc played (running count).
 * Record i lives at word 8 + (i % TRACE_N) * 8:
 *   w0 = type << 24 | seq,  w1 = SYS_MTIME_LO,  w2..w7 = payload (see TR_* below).        */
#define TRACE_BASE  0x20F00000UL
#define TRACE_N     2048U
#define TR_MOUNT    1U  /* w2 total_pics  w3 leader  w4 index ms<<16 | uses_fields<<1|dat_ok  w5 m2v_size
                         * w6 0x7A<<24|tar seg (tar only)  w7 disc_2997<<31 | .m2v fpks            */
#define TR_SEEK     2U  /* w2 target  w3 LD_STAT at entry  w4 file pos  w5 skip<<8|skipped_I
                         * w6 preroll ticks (bit31 = timed out)  w7 total ticks (bit31 = VRDY deferred) */
#define TR_PLAY     3U  /* w2 LD_STAT now  w3 LD_STAT before  w4 audio underruns so far
                         * (PLAYING bit changed)                                                  */
#define TR_JUMP     4U  /* w2 frame before  w3 frame now  w4 LD_STAT  (non-seek jump > 8 or back) */
#define TR_AOPEN    5U  /* w2 .ogg open ms  w3 ok  w4 setup-cache hits  w5 fresh  w6 tar seg
                         * w7 rate<<12 | channels<<10 | kbps                                      */
#define TR_ASTAT    6U  /* audio pump, once a second while the disc plays (40 MHz ticks):
                         * (window length = w1 minus the previous ASTAT's w1, or the PLAY edge's)
                         * w2 FIFO-push ticks  w3 ov_read ticks  w4 SD wait ticks
                         * w5 SD reads<<16 | longest read ms  w6 frames pushed<<16 | lowest FIFO level
                         * w7 EOF hits<<28 | decode errors<<24 | longest ov_read ms<<16 | underruns
                         *    (EOF hits and errors clamp at 15)                                     */
#define TR_LDOP     9U  /* w2 transport op  w3 arg  w4 curr frame  w5 LD_STAT  w6 actions since last */
#define TR_HOST    10U  /* w2 byte the game sent the player  w3 curr frame  w4 bytes since last record */
#define TR_AVLOCK  12U  /* audio re-locked to the disc: w2 disc frame  w3 samples behind  w4 underruns so far */
#define TR_SEEKDBG 11U  /* preroll timeout: w2 frame  w3 MPEG_STAT  w4 MPEG_DBG_SEEK (both at the timeout)  w5/w6 the same after the reset retry  w7 retry time */
#define TR_SQUELCH  8U  /* w2 LD-V1000 firmware squelch {video, audio[1:0]} now  w3 before  w4 LD_STAT */
#define TR_SINGE    7U  /* w2 engine.bin size (logged just before jumping to it)                  */
static uint32_t g_aud_underruns = 0;
static volatile uint32_t *const trace = (volatile uint32_t *)TRACE_BASE;
static uint32_t g_trace_seq = 0;

static void trace_init(void)
{
    trace[1] = 0U; trace[2] = TRACE_N; trace[3] = 8U; trace[4] = 0U;
    trace[0] = 0x5254444CU;  /* "LDTR" little-endian */
}

static void trace_put(uint32_t type, uint32_t a, uint32_t b, uint32_t c, uint32_t d,
                      uint32_t e, uint32_t f)
{
    volatile uint32_t *r = trace + 8U + ((g_trace_seq & (TRACE_N - 1U)) << 3);
    r[1] = SYS_MTIME_LO;
    r[2] = a; r[3] = b; r[4] = c; r[5] = d; r[6] = e; r[7] = f;
    r[0] = (type << 24) | (g_trace_seq & 0x00FFFFFFU);
    g_trace_seq++;
    trace[1] = g_trace_seq;
}

/* Wait for N clk_rv cycles (40 MHz) */
static void delay_cycles(uint32_t cycles)
{
    uint32_t start = SYS_MTIME_LO;
    while ((uint32_t)(SYS_MTIME_LO - start) < cycles) {
        /* spin */
    }
}

/* Read 1..8 sectors (512..4096 bytes) from hps_io slot (0/1/2) into SD_BUF */
static void sd_read_blocks(uint32_t slot, uint32_t lba, uint32_t nsec)
{
    if (nsec == 0U) return;
    if (nsec > 8U)  nsec = 8U;
    SD_LBA = lba;
    SD_CMD = (slot & 3U) | (((nsec - 1U) & 7U) << 2) | (1U << 8);
    while (SD_STATUS & SD_STAT_CPU_BUSY) {
        /* wait */
    }
}

/*
 * Capture MPEG-2 Sequence Header (00 00 01 B3 ... up to first 00 00 01 B8 or 00 00 01 00)
 * from (SC0, base_off, size) and load it into m2v_es_streamer's 256-byte hdr_ram.
 */
static void capture_seq_hdr_at(uint32_t base_off, uint32_t size)
{
    uint32_t lba = base_off >> 9;
    uint32_t sub = base_off & 511U;
    sd_read_blocks(0U, lba, (sub + 512U > 512U) ? 2U : 1U);

    uint32_t limit = (size < 512U) ? size : 512U;
    uint32_t start = 0xFFFFFFFFU;
    uint32_t end   = 0;

    for (uint32_t i = 0; i + 3U < limit; i++) {
        uint32_t bi = sub + i;
        if (SD_BUF_BASE[bi] == 0x00 && SD_BUF_BASE[bi + 1U] == 0x00 && SD_BUF_BASE[bi + 2U] == 0x01) {
            uint8_t code = SD_BUF_BASE[bi + 3U];
            if (start == 0xFFFFFFFFU) {
                if (code == 0xB3U) start = i;
            } else if (code == 0xB8U || code == 0x00U) {
                end = i;
                break;
            }
        }
    }

    if (start != 0xFFFFFFFFU && end > start) {
        uint32_t len = end - start;
        if (len > 256U) len = 256U;
        for (uint32_t i = 0; i < len; i++) {
            REG8(MPEG_HDR_RAM_BASE + i) = SD_BUF_BASE[sub + start + i];
        }
        g_hdr_len    = len;
        MPEG_HDR_LEN = len;
        /* byte 7 of the sequence header: aspect_ratio_information[7:4] | frame_rate_code[3:0] */
        g_mpeg_fpks  = (len > 7U) ? k_mpeg_fpks[SD_BUF_BASE[sub + start + 7U] & 0x0FU] : 0U;
    } else {
        g_hdr_len    = 0;
        MPEG_HDR_LEN = 0;
    }
}

/* Load Daphne .dat index from (slot, dat_off, dat_size). Returns 1 on success. */
static uint32_t load_dat_index_at(uint32_t slot, uint32_t dat_off, uint32_t dat_size)
{
    if (dat_size < 12U) return 0;

    uint32_t start_lba  = dat_off >> 9;
    uint32_t total_lbas = (dat_size + 511U) >> 9;
    uint32_t lba_rel    = 0;
    uint32_t out_idx    = 0;
    uint32_t first      = 1;

    while (lba_rel < total_lbas && out_idx < MAX_FRAME_POS) {
        uint32_t chunk = total_lbas - lba_rel;
        if (chunk > 8U) chunk = 8U;
        sd_read_blocks(slot, start_lba + lba_rel, chunk);

        uint32_t bytes     = chunk << 9;
        uint32_t rem_bytes = dat_size - (lba_rel << 9);
        if (bytes > rem_bytes) bytes = rem_bytes;

        uint32_t words = bytes >> 2;
        uint32_t w = 0;
        if (first) {
            if (words < 2U) return 0;
            /* Real Daphne .dat 8-byte header:
             *   byte 0: version (2), byte 1: finished (1),
             *   byte 2: uses_fields (0=progressive, 1=field-coded), byte 3: hdr_len (8),
             *   bytes 4..7: length_of_m2v (uint32 LE) */
            g_uses_fields = (SD_BUF_BASE[2] != 0U) ? 1U : 0U;
            w = 2U;
            first = 0;
        }
        for (; w < words && out_idx < MAX_FRAME_POS; w++) {
            frame_pos[out_idx++] = SD_BUF_W32[w];
        }
        lba_rel += chunk;
    }

    g_total_pics = out_idx;
    return (out_idx > 0U) ? 1U : 0U;
}

/* Scan SC0 .m2v segment at (base_off, size) into DDR3 frame_pos[] (offsets relative to base_off). */
static void run_mpegscan_at(uint32_t base_off, uint32_t size)
{
    uint32_t start_lba  = base_off >> 9;
    uint32_t total_lbas = (size + 511U) >> 9;
    uint32_t lba_rel    = 0;
    uint32_t byte_off   = 0;
    uint32_t shift      = 0xFFFFFFFFU;
    uint32_t state      = 0;
    uint32_t pic_start  = 0;
    uint32_t pic_cnt    = 0;
    uint32_t fields     = 0;

    while (lba_rel < total_lbas && pic_cnt < MAX_FRAME_POS) {
        uint32_t chunk = total_lbas - lba_rel;
        if (chunk > 8U) chunk = 8U;
        sd_read_blocks(0U, start_lba + lba_rel, chunk);

        uint32_t bytes = chunk << 9;
        uint32_t rem   = size - byte_off;
        if (bytes > rem) bytes = rem;

        for (uint32_t i = 0; i < bytes; i++) {
            uint8_t b = SD_BUF_BASE[i];
            uint32_t cur_pos = byte_off + i;

            if (state != 0U) {
                if (state == 1U) {
                    state = 2U;
                } else if (state == 2U) {
                    uint32_t pct = (b >> 3) & 7U;
                    if (pic_cnt < MAX_FRAME_POS) {
                        frame_pos[pic_cnt++] = (pct == 1U) ? pic_start : 0xFFFFFFFFU;
                    }
                    state = 0U;
                } else if (state == 3U) {
                    state = ((b >> 4) == 8U) ? 4U : 0U;
                } else if (state == 4U) {
                    state = 5U;
                } else if (state == 5U) {
                    uint32_t pstruct = b & 3U;
                    if (pstruct == 1U || pstruct == 2U) fields = 1U;
                    state = 0U;
                }
            }

            shift = (shift << 8) | b;
            if (shift == 0x00000100U) {
                pic_start = cur_pos - 3U;
                state = 1U;
            } else if (shift == 0x000001B5U) {
                state = 3U;
            }
        }

        byte_off += bytes;
        lba_rel  += chunk;
    }

    g_total_pics  = pic_cnt;
    g_uses_fields = fields;
}

static void configure_game_defaults(void)
{
    uint32_t gm  = (LD_STAT >> 24) & 0xFFU;
    uint32_t ovr = LD_LEADER_OVR;
    /* Disc frame the standalone .m2v starts at -- Daphne's framefile number. The MRA can set it
     * (<rom index="1"> bytes 3..4, little-endian); otherwise Dragon's Lair (0) starts at 150 and
     * every other game at 0. A .tar takes it from its own framefile instead. */
    if (ovr & LD_LEADER_OVR_VALID) g_disc_leader = (int32_t)(ovr & 0xFFFFU);
    else                           g_disc_leader = (gm == 0U) ? 150 : 0;
    /* Disc frame rate, as Daphne's game classes set m_disc_fps: Dragon's Lair and Space Ace
     * (lair.cpp) are 23.976; every other supported game, Dragon's Lair II included, is 29.97. */
    g_disc_2997   = (gm >= 2U) ? 1U : 0U;

    LD_CTRL = LD_CTRL_SET_FPS | (g_disc_2997 ? LD_CTRL_FPS_2997 : 0U) |
              LD_CTRL_SET_LEADER | (((uint32_t)g_disc_leader & 0xFFFFU) << LD_CTRL_LEADER_SH);
}

/* Activate a specific tar segment (video index + audio stream). */
/* Tell the transport the loaded clip's last disc frame, so its stop tail (the picture
 * running on after PLAY->STOP) never decodes past the end of the .m2v. */
static void set_clip_end(void)
{
    uint32_t frames = g_uses_fields ? (g_total_pics >> 1) : g_total_pics;
    uint32_t disc_fpks = g_disc_2997 ? 29970U : 23976U;
    if (g_mpeg_fpks != 0U && g_mpeg_fpks != disc_fpks)
        frames = (uint32_t)(((uint64_t)frames * disc_fpks) / g_mpeg_fpks);
    int32_t end = g_disc_leader + (int32_t)frames - 1;
    LD_CLIP_END = (frames != 0U && end > 0) ? ((uint32_t)end & 0x1FFFFU) : 0U;
}

static void activate_tar_segment(const tar_seg_t *seg, int seg_idx, int fresh)
{
    MPEG_CMD = MPEG_CMD_DMA_STOP;
    while (MPEG_STAT & MPEG_STAT_DMA_BUSY) { /* wait */ }

    g_cur_tar_seg = seg_idx;
    g_m2v_base    = seg->m2v_off;
    g_m2v_size    = seg->m2v_size;
    g_disc_leader = seg->start_frame;

    uint32_t t_idx = SYS_MTIME_LO;
    capture_seq_hdr_at(g_m2v_base, g_m2v_size);

    uint32_t dat_ok = 0;
    if (seg->dat_size >= 12U) {
        dat_ok = load_dat_index_at(0U, seg->dat_off, seg->dat_size);
    }
    if (!dat_ok) {
        run_mpegscan_at(g_m2v_base, g_m2v_size);
    }
    g_indexed = (g_total_pics > 0U) ? 1U : 0U;
    set_clip_end();
    uint32_t idx_ms = ((uint32_t)(SYS_MTIME_LO - t_idx) / 40000U) & 0xFFFFU;
    trace_put(TR_MOUNT, g_total_pics, (uint32_t)g_disc_leader,
              (idx_ms << 16) | (g_uses_fields << 1) | dat_ok,
              g_m2v_size, 0x7A000000U | (uint32_t)seg_idx, (g_disc_2997 << 31) | g_mpeg_fpks);

    if (seg->ogg_size > 0U) {
        uint32_t t_ao = SYS_MTIME_LO;
        int ok = vorbis_open(0U, seg->ogg_off, seg->ogg_size, fresh);
        trace_put(TR_AOPEN, (uint32_t)(SYS_MTIME_LO - t_ao) / 40000U, (uint32_t)ok,
                  (uint32_t)vorbis_setup_cache_hits(), (uint32_t)fresh, (uint32_t)seg_idx,
                  vorbis_stream_info());
    } else {
        vorbis_close();
    }
}

/* Stream a sector-aligned .tar member into the arcade board ioctl_* bus. */
static void ioctl_stream_member(const char *name, uint32_t idx)
{
    uint32_t off, size;
    if (!tar_find_member(name, &off, &size) || size == 0U || (off & 511U))
        return;
    IOCTL_CTRL = IOCTL_DL | ((idx & 0xFFU) << 8);
    IOCTL_ADDR = 0U;
    for (uint32_t done = 0; done < size; done += 4096U) {
        uint32_t rem  = size - done;
        uint32_t n    = (rem > 4096U) ? 4096U : rem;
        uint32_t nsec = (n + 511U) >> 9;
        sd_read_blocks(0U, (off + done) >> 9, nsec);
        for (uint32_t i = 0; i < n; i++) {
            uint8_t b = SD_BUF_BASE[i];
            while (IOCTL_STAT & IOCTL_BUSY) { }
            IOCTL_DATA = b;
        }
    }
    while (IOCTL_STAT & IOCTL_BUSY) { }
}

static void handle_video_mount(void)
{
    MPEG_CMD = MPEG_CMD_DMA_STOP;
    while (MPEG_STAT & MPEG_STAT_DMA_BUSY) { /* wait */ }

    uint32_t sc0_size = SD_SIZE0_LO;
    g_cur_tar_seg = -1;
    g_stop_valid  = 0;
    g_no_picture  = 0;
    if (sc0_size == 0U) {
        g_indexed = 0;
        return;
    }

    /* The CHD core announces its .chd here too, with its size. Picture and sound of a CHD do not pass
     * through this processor, so there is nothing to index and no stream to start. */
    sd_read_blocks(0U, 0U, 1U);
    static const uint8_t k_chd[8] = { 'M', 'C', 'o', 'm', 'p', 'r', 'H', 'D' };
    uint32_t m = 0U;
    while (m < 8U && SD_BUF_BASE[m] == k_chd[m]) m++;
    if (m == 8U) {
        vorbis_close();
        configure_game_defaults();
        g_m2v_size   = 0U;
        g_total_pics = 0U;
        g_indexed    = 0U;
        return;
    }
    g_no_picture  = 1;

    /* Check for uncompressed POSIX .tar with embedded Daphne .txt framefile */
    if (tar_try_mount(sc0_size)) {
        OVL_CTRL = 0U;
        uint32_t idx1_off, idx1_sz;
        int has_roms = tar_find_member("idx1.bin", &idx1_off, &idx1_sz) && (idx1_sz > 0U);
        if (has_roms) {
            while (IOCTL_STAT & IOCTL_HPS_DL) { }
            /* The launcher brings its own program (MRA index 1, byte 2 bit 3): keep it for every film of the same game. */
            if (IOCTL_STAT & IOCTL_MRA_PROG) {
                sd_read_blocks(0U, idx1_off >> 9, 1U);
                if (SD_BUF_BASE[idx1_off & 511U] == ((LD_STAT >> 24) & 0xFFU)) has_roms = 0;
            }
        }
        if (has_roms) {
            IOCTL_CTRL = IOCTL_DL | (1U << 8);        /* hold boards in reset */
            ioctl_stream_member("idx1.bin", 1U);      /* sets game_mod + brd (clears hps_dip_valid if mod changed) */
            if (!(IOCTL_STAT & IOCTL_HPS_DIP_VALID)) {
                ioctl_stream_member("dip.bin", 254U); /* factory DIPs on direct load / game switch */
            }
            ioctl_stream_member("idx0.bin", 0U);
            ioctl_stream_member("idx2.bin", 2U);
            /* Index 5: stream if present; else pulse empty so ldv1000_fw clears stale rom_ok */
            uint32_t i5_off, i5_sz;
            if (tar_find_member("idx5.bin", &i5_off, &i5_sz) && i5_sz > 0U) {
                ioctl_stream_member("idx5.bin", 5U);
            } else {
                IOCTL_CTRL = IOCTL_DL | (5U << 8);
                delay_cycles(8U);
            }
            IOCTL_CTRL = IOCTL_DL;                    /* index -> 0 so ldv1000_fw sees rom_dl falling edge */
        }
        configure_game_defaults();                    /* now reads the UPDATED game_mod! */
        int seg0_idx = 0;
        const tar_seg_t *seg0 = tar_find_segment(0, &seg0_idx);
        if (seg0) {
            activate_tar_segment(seg0, seg0_idx, 1);
        }
        uint32_t gm_t = (LD_STAT >> 24) & 0xFFU;
        g_tgt_size = (gm_t == 7U) ? load_member("m3target.bin", DDR2_M3TARGET, 0x100000U) : 0U;
        /* GP World race sound samples (gpwsound.bin, made by laserdisc_setup.sh), read by gpw_sound.sv */
        if (gm_t == 10U) (void)load_member("gpwsound.bin", DDR2_GPWSOUND, 0x40000U);
        if (has_roms) {
            IOCTL_CTRL = 0U;                          /* release board reset! */
        }
        SYS_DBG_SCRATCH = 0x5C000000U | ((tar_num_segments() & 0xFFU) << 16) | (g_total_pics & 0xFFFFU);
        g_singe_pending = (gm_t == 12U) ? 1 : 0;
        return;
    }

    /* Standalone .m2v on SC0 + optional .dat on SC2 */
    configure_game_defaults();
    g_m2v_base = 0U;
    g_m2v_size = sc0_size;
    capture_seq_hdr_at(0U, g_m2v_size);

    uint32_t dat_ok = 0;
    if (SD_STATUS & SD_STAT_MOUNTED_2) {
        dat_ok = load_dat_index_at(2U, 0U, SD_SIZE2_LO);
    }
    if (!dat_ok) {
        run_mpegscan_at(0U, g_m2v_size);
    }

    g_indexed = (g_total_pics > 0U) ? 1U : 0U;
    set_clip_end();
    trace_put(TR_MOUNT, g_total_pics, (uint32_t)g_disc_leader, (g_uses_fields << 1) | dat_ok,
              g_m2v_size, 0U, (g_disc_2997 << 31) | g_mpeg_fpks);
    SYS_DBG_SCRATCH = 0x5A000000U | (g_total_pics & 0x00FFFFFFU);
}

static void handle_audio_mount(void)
{
    if (tar_is_active()) return; /* .tar manages its own per-segment .ogg */
    uint32_t ogg_size = SD_SIZE1_LO;
    if (ogg_size == 0U) {
        vorbis_close();
        SYS_DBG_SCRATCH = 0x5B000000U;
        return;
    }
    int ok = vorbis_open(1U, 0U, ogg_size, 1);
    SYS_DBG_SCRATCH = ok ? 0x5B000001U : 0x5B0000EEU;
}

/* Stream the .m2v into the decoder from byte `pos` of the current file. */
static void mpeg_dma_from(uint32_t pos)
{
    uint32_t abs_pos = g_m2v_base + pos;
    MPEG_DMA_LBA = abs_pos >> 9;
    MPEG_DMA_OFF = abs_pos & 0x1FFU;
    MPEG_DMA_MAX = tar_is_active() ? (g_m2v_size - pos) : 0U;
    MPEG_CMD     = MPEG_CMD_DMA_START | MPEG_CMD_DMA_INJECT_HDR | MPEG_CMD_DMA_APPEND_END;
}

/* Wait until the decoder has worked its way to the target picture (40 MHz timer, starts after
 * audio priming). A 14 Mbit film needs 430-500 ms for 12 hidden pictures, so a fixed 300 ms
 * limit threw away seeks that were one picture from done and started them over (~950 ms).
 * Give up only when it is stuck: 450 ms gone and no picture counted for 200 ms (1 s at most).
 * Waits over 300 ms are traced. */
#define TR_SEEKWAIT 13U
static uint32_t wait_preroll(uint32_t frame)
{
    const uint32_t start = SYS_MTIME_LO;
    uint32_t last = start, cnt = ~0U, stat300 = 0U, dbg300 = 0U, late = 0U, ticks, status;
    for (;;) {
        status = MPEG_STAT;
        uint32_t now = SYS_MTIME_LO;
        ticks = now - start;
        if (status & MPEG_STAT_PREROLL_DONE) break;
        if (MPEG_STAT_PCNT(status) != cnt) { cnt = MPEG_STAT_PCNT(status); last = now; }
        if (!late && ticks > 12000000U) { late = 1U; stat300 = status; dbg300 = MPEG_DBG_SEEK; }
        if (ticks > 40000000U || (ticks > 18000000U && (uint32_t)(now - last) > 8000000U)) break;
    }
    if (late) trace_put(TR_SEEKWAIT, frame, stat300, dbg300, status, MPEG_DBG_SEEK, ticks);
    return ticks | ((status & MPEG_STAT_PREROLL_DONE) ? 0U : 0x80000000U);
}

static void vldp_search(uint32_t disc_frame, uint32_t ld_stat_in)
{
    uint32_t t_start      = SYS_MTIME_LO;
    uint32_t tr_pos       = 0xFFFFFFFFU;
    uint32_t tr_skipped_I = 0U;
    uint32_t tr_preroll   = 0U;

    if (g_stop_valid && disc_frame >= g_stop_frame && disc_frame <= g_stop_frame + 2U) {
        int same = 1;
        if (tar_is_active()) {
            int seg_idx = -1;
            same = tar_find_segment((int32_t)disc_frame, &seg_idx) && seg_idx == g_stop_seg;
        }
        if (same) {
            g_stop_valid = 0;
            uint32_t deferred = (LD_STAT & LD_STAT_SEEK_PEND) ? 0x80000000U : 0U;
            if (!deferred) LD_CTRL = LD_CTRL_SET_VRDY;
            trace_put(TR_SEEK, disc_frame, ld_stat_in, 0xFFFFFFFEU /* no re-seek: continued */, 0U, 0U,
                      deferred | ((SYS_MTIME_LO - t_start) & 0x7FFFFFFFU));
            return;
        }
    }
    g_stop_valid = 0;

    /* Multi-file .tar segment resolution */
    if (tar_is_active()) {
        int seg_idx = 0;
        const tar_seg_t *seg = tar_find_segment((int32_t)disc_frame, &seg_idx);
        if (seg && seg_idx != g_cur_tar_seg) {
            activate_tar_segment(seg, seg_idx, 0);
        }
    }

    int32_t rel = (int32_t)disc_frame - g_disc_leader;
    uint32_t req = (rel > 0) ? (uint32_t)rel : 0U;
    uint32_t s_frames_to_skip = 0U;

    /* .m2v frame for this disc frame. When the file's frame rate differs from the disc's,
     * rescale as Daphne does (ldp-vldp.cpp:549-556: mpegframe * uFPKS / disc_fpks), so a
     * 29.97 encode of a 23.976 disc (or the reverse) still lands on the same moment. Audio
     * keeps the disc-frame count: Tremor seeks by time, which the rescale does not change. */
    uint32_t disc_fpks = g_disc_2997 ? 29970U : 23976U;
    uint32_t mreq = req;
    if (g_mpeg_fpks != 0U && g_mpeg_fpks != disc_fpks)
        mreq = (uint32_t)(((uint64_t)req * g_mpeg_fpks) / disc_fpks);

    /* 1. Launch MPEG-2 hardware preroll in parallel with Tremor audio seek */
    if (g_indexed && g_total_pics > 0U) {
        uint32_t total_frames = g_uses_fields ? (g_total_pics >> 1) : g_total_pics;
        if (total_frames > 0U) {
            uint32_t vreq         = (mreq >= total_frames) ? (total_frames - 1U) : mreq;
            uint32_t actual       = vreq;
            uint32_t skipped_I    = 0U;
            uint32_t proposed_pos = 0xFFFFFFFFU;

            while (proposed_pos == 0xFFFFFFFFU) {
                uint32_t idx = g_uses_fields ? (actual << 1) : actual;
                uint32_t pos = frame_pos[idx];

                if (pos != 0xFFFFFFFFU) {
                    skipped_I++;
                    if (skipped_I < 2U && s_frames_to_skip < 3U && actual > 0U) {
                        proposed_pos = 0xFFFFFFFFU;
                    } else {
                        proposed_pos = pos;
                        break;
                    }
                }

                if (actual == 0U) {
                    proposed_pos = 0U;
                    s_frames_to_skip = 0U;
                    for (uint32_t k = 0; k < total_frames; k++) {
                        uint32_t p = frame_pos[g_uses_fields ? (k << 1) : k];
                        if (p != 0xFFFFFFFFU) { proposed_pos = p; break; }
                    }
                    break;
                }

                actual--;
                s_frames_to_skip++;
            }

            if (s_frames_to_skip > 63U) s_frames_to_skip = 63U;
            tr_pos       = proposed_pos;
            tr_skipped_I = skipped_I;

            MPEG_CMD = MPEG_CMD_DMA_STOP;
            /* Seek without a decoder reset (MiSTer_DVD docs/seek_realign.md): only the bitstream
             * buffer is flushed. The display keeps the picture on screen and vld.v's two-anchor
             * realign drops what cannot be decoded cleanly; the preroll counter hides the rest
             * until the target picture lands. */
            MPEG_CMD = MPEG_CMD_CDC_FLUSH | MPEG_CMD_VBUF_FLUSH |
                       MPEG_CMD_PREROLL_LOAD | ((s_frames_to_skip & 0x3FU) << MPEG_CMD_PREROLL_SHIFT);

            mpeg_dma_from(proposed_pos);
        }
    }

    /* 2. Seek & prime Tremor Ogg Vorbis audio */
    if (vorbis_is_open()) {
        vorbis_seek_and_prime(req, g_disc_2997);
    }

    /* 3. Wait for MPEG-2 preroll completion */
    if (g_indexed && g_total_pics > 0U) {
        tr_preroll = wait_preroll(disc_frame);
        /* A flush-only seek whose target never landed: trace why (MPEG_DBG_SEEK), then do the
         * seek again with a full decoder soft reset, which always restarts it cold (one blank
         * frame instead of a decoder that never shows another picture). */
        if (tr_preroll & 0x80000000U) {
            uint32_t st0 = MPEG_STAT, dbg0 = MPEG_DBG_SEEK;
            MPEG_CMD = MPEG_CMD_DMA_STOP;
            MPEG_CMD = MPEG_CMD_CDC_FLUSH | MPEG_CMD_SOFT_FLUSH | MPEG_CMD_VBUF_FLUSH |
                       MPEG_CMD_PREROLL_LOAD | ((s_frames_to_skip & 0x3FU) << MPEG_CMD_PREROLL_SHIFT);
            mpeg_dma_from(tr_pos);
            uint32_t t1 = SYS_MTIME_LO;
            while (!(MPEG_STAT & MPEG_STAT_PREROLL_DONE) && (uint32_t)(SYS_MTIME_LO - t1) <= 20000000U) { }
            trace_put(TR_SEEKDBG, disc_frame, st0, dbg0, MPEG_STAT, MPEG_DBG_SEEK, SYS_MTIME_LO - t1);
        }
    }

    /* 4. Release fb_seek_hold with video & audio tightly synchronized.
     * If a newer seek edge arrived during this search (it re-sets seek_pending and clears
     * video_ready), leave the hold armed for it: releasing here would let the disc run
     * before the newer seek's video has landed. The main loop services it next. */
    SYS_DBG_SCRATCH = 0x6B000000U | ((s_frames_to_skip & 0x3FU) << 18) | (disc_frame & 0x3FFFFU);
    uint32_t deferred = (LD_STAT & LD_STAT_SEEK_PEND) ? 0x80000000U : 0U;
    if (!deferred) LD_CTRL = LD_CTRL_SET_VRDY;
    trace_put(TR_SEEK, disc_frame, ld_stat_in, tr_pos, (s_frames_to_skip << 8) | tr_skipped_I,
              tr_preroll, deferred | ((SYS_MTIME_LO - t_start) & 0x7FFFFFFFU));
}

/* Emit a TR_ASTAT for the window since the last one (only if the pump did anything). */
static uint32_t g_astat_t  = 0;
static uint32_t g_astat_ur = 0;
static void astat_put(void)
{
    vorbis_prof_t p;
    vorbis_prof_take(&p);
    uint32_t ur = g_aud_underruns - g_astat_ur;
    g_astat_ur = g_aud_underruns;
    g_astat_t  = SYS_MTIME_LO;
    if (p.frames == 0U && p.dec_ticks == 0U && ur == 0U) return;
    uint32_t f = p.frames > 0xFFFFU ? 0xFFFFU : p.frames;
    uint32_t r = p.sd_reads > 0xFFFFU ? 0xFFFFU : p.sd_reads;
    uint32_t u = ur > 0xFFFFU ? 0xFFFFU : ur;
    trace_put(TR_ASTAT, p.push_ticks, p.dec_ticks, p.sd_ticks,
              (r << 16) | ((p.sd_max / 40000U) & 0xFFFFU),
              (f << 16) | (p.lvl_min & 0xFFFFU),
              ((p.eofs > 15U ? 15U : p.eofs) << 28) | ((p.errs > 15U ? 15U : p.errs) << 24) |
              (((p.dec_max / 40000U) & 0xFFU) << 16) | u);
}

static uint32_t prev_st, prev_frame;

/* One pass of the main loop; also what a loaded Singe engine calls every frame. */
static void service(void)
{
        uint32_t sd_st = SD_STATUS;
        if (sd_st & (SD_STAT_EVT_0 | SD_STAT_EVT_2)) {
            if (g_in_singe && (sd_st & SD_STAT_EVT_0)) {
                OVL_CTRL   = 0U;
                IOCTL_CTRL = IOCTL_SELF_RST;
                for (;;) { /* wait for rv_self_rst to reboot RV32 cleanly */ }
            }
            SD_STATUS = SD_STAT_EVT_0 | SD_STAT_EVT_2;
            if (sd_st & SD_STAT_MOUNTED_0) {
                handle_video_mount();
            }
        }
        if (sd_st & SD_STAT_EVT_1) {
            SD_STATUS = SD_STAT_EVT_1;
            handle_audio_mount();
        }

        uint32_t ld_st = LD_STAT;
        if (ld_st & LD_STAT_SEEK_PEND) {
            /* LD_SEEK_FRAME is the COMMANDED target (ldp_transport seek_target_o, latched on
             * fb_seek_edge), as Daphne's pre_search / pre_skip_forward hand the video player
             * the target frame. It used to latch curr_frame, which on that cycle still held
             * the pre-seek frame, so every in-game seek re-seeked to where the disc already was. */
            uint32_t target = LD_SEEK_FRAME & 0x1FFFFU;
            LD_CTRL = LD_CTRL_CLR_SEEK;
            g_no_picture = 0;
            vldp_search(target, ld_st);
            ld_st      = LD_STAT;
            prev_frame = ld_st & 0x1FFFFU;   /* a seek's own jump is not a TR_JUMP */
        } else if (g_no_picture && (ld_st & LD_STAT_PLAYING) && (ld_st >> 24) <= 2U) {
            /* Dragon's Lair, Space Ace and Thayer's Quest (game_mod 0 to 2) open with PLAY and no search.
             * Only a search starts the video stream, so start it here, a few pictures on for the time that
             * takes. Dragon's Lair then shows the disc's test and coin cards until its first search, as
             * original cabinets do (docs/menu_defaults.md). */
            g_no_picture = 0;
            vldp_search((ld_st & 0x1FFFFU) + 4U, ld_st);
        }

        /* Trace play-state edges and any frame jump the seek path did not make. */
        uint32_t cur_frame = ld_st & 0x1FFFFU;
        /* Audio FIFO underruns while the disc plays (sticky flag; count and clear). Not after the
         * .ogg has ended: a clip's audio often ends a few tens of ms before the game stops the
         * disc, and an empty FIFO then is silence, not starvation (it used to count thousands). */
        if ((AUD_STAT & AUD_STAT_UNDERRUN) && vorbis_is_open()) {
            AUD_CTRL = AUD_CTRL_CLR_UR;
            if ((ld_st & LD_STAT_PLAYING) && !vorbis_at_eof()) {
                g_aud_underruns++;
                trace[4] = g_aud_underruns;
            }
        }
        /* A/V lock: an underrun inserts silence and never skips ahead, so after starved updates
         * the voice trails the picture until the next seek. Twice a second while playing,
         * re-seek the audio if it is more than 4 disc frames behind (a short gap, not a lag). */
        {
            static uint32_t avlock_t;
            if ((ld_st & LD_STAT_PLAYING) && !(ld_st & LD_STAT_SEEK_PEND) && vorbis_is_open() &&
                (uint32_t)(SYS_MTIME_LO - avlock_t) >= 20000000U) {
                avlock_t = SYS_MTIME_LO;
                int32_t rel = (int32_t)cur_frame - g_disc_leader;
                if (rel > 0) {
                    int32_t lag = vorbis_lag_samples((uint32_t)rel, g_disc_2997);
                    if (lag > 4 * 1471) {
                        vorbis_seek_and_prime((uint32_t)rel, g_disc_2997);
                        trace_put(TR_AVLOCK, cur_frame, (uint32_t)lag, g_aud_underruns, 0U, 0U, 0U);
                    }
                }
            }
        }
        if ((ld_st ^ prev_st) & LD_STAT_PLAYING) {
            g_stop_valid = !(ld_st & LD_STAT_PLAYING);
            g_stop_frame = cur_frame;
            g_stop_seg   = g_cur_tar_seg;
            astat_put();   /* close the profile window at every play edge */
            trace_put(TR_PLAY, ld_st, prev_st, g_aud_underruns, 0U, 0U, 0U);
        } else if ((ld_st & LD_STAT_PLAYING) && vorbis_is_open() &&
                   (uint32_t)(SYS_MTIME_LO - g_astat_t) >= 40000000U) {
            astat_put();
        }
        {
            static uint32_t prev_op_cnt, prev_host_cnt;
            uint32_t op = LD_DBG_OP, host = LD_DBG_HOST;
            if ((op >> 24) != prev_op_cnt) {
                trace_put(TR_LDOP, (op >> 17) & 0xFU, op & 0x1FFFFU, ld_st & 0x1FFFFU, ld_st,
                          ((op >> 24) - prev_op_cnt) & 0xFFU, 0U);
                prev_op_cnt = op >> 24;
            }
            if ((host >> 24) != prev_host_cnt) {
                trace_put(TR_HOST, host & 0xFFU, ld_st & 0x1FFFFU, ((host >> 24) - prev_host_cnt) & 0xFFU,
                          0U, 0U, 0U);
                prev_host_cnt = host >> 24;
            }
        }
        {
            static uint32_t prev_sq;
            uint32_t sq = LD_SQUELCH & 7U;
            if (sq != prev_sq) {
                trace_put(TR_SQUELCH, sq, prev_sq, ld_st, 0U, 0U, 0U);
                prev_sq = sq;
            }
        }
        /* M.A.C.H. 3: as Daphne, a new 1 KB target packet every 53 frames from frame 53*44, when
         * the disc reaches a packet boundary (within 3 frames, so a slow pass cannot miss one). */
        if (g_tgt_size) {
            uint32_t p = cur_frame / 53U, in_win = (cur_frame - p * 53U) < 3U;
            if (in_win && (!g_tgt_inwin || p != g_tgt_pkt) && p >= 44U && (p - 43U) * 1024U <= g_tgt_size) {
                const volatile uint32_t *src = (const volatile uint32_t *)(DDR2_M3TARGET + (p - 44U) * 1024U);
                g_tgt_bank ^= 1U;
                for (uint32_t i = 0; i < 256U; i++) TGT_BUF[g_tgt_bank * 256U + i] = src[i];
                TGT_CTRL = (g_tgt_bank << 1) | 1U;
                g_tgt_pkt = p;
            }
            g_tgt_inwin = in_win;
        }
        if (cur_frame < prev_frame || cur_frame > prev_frame + 8U)
            trace_put(TR_JUMP, prev_frame, cur_frame, ld_st, 0U, 0U, 0U);
        prev_st    = ld_st;
        prev_frame = cur_frame;

        vorbis_pump();
}

static const struct singe_rom_api k_rom_api = {
    SINGE_ROM_MAGIC, 2U, service, tar_find_member, vorbis_pump
};

/* Copy a .tar member (sector-aligned, at most `max` bytes) into DDR3; its size, or 0. */
static uint32_t load_member(const char *name, uint32_t addr, uint32_t max)
{
    uint32_t off, size;
    if (!tar_find_member(name, &off, &size) || size > max || (off & 511U))
        return 0U;
    volatile uint32_t *dst = (volatile uint32_t *)addr;
    for (uint32_t done = 0; done < size; done += 4096U) {
        sd_read_blocks(0U, (off + done) >> 9, 8U);
        for (uint32_t i = 0; i < 1024U; i++)
            dst[(done >> 2) + i] = ((volatile uint32_t *)SD_BUF_BASE)[i];
    }
    return size;
}

/* Copy singe/engine.bin from the .tar into DDR3 and run it (never returns). */
static void singe_boot(void)
{
    uint32_t size = load_member("engine.bin", SINGE_LOAD_ADDR, SINGE_LOAD_MAX);
    if (size == 0U) return;
    SYS_DCACHE_INV = 3U;
    trace_put(TR_SINGE, size, 0U, 0U, 0U, 0U, 0U);
    g_in_singe = 1;
    ((void (*)(const struct singe_rom_api *))SINGE_LOAD_ADDR)(&k_rom_api);
}

int main(void)
{
    SYS_DBG_SCRATCH = 0x11110001U;
    MPEG_PAUSE_CTRL = 0U;
    configure_game_defaults();
    trace_init();
    prev_st    = LD_STAT;
    prev_frame = prev_st & 0x1FFFFU;

    for (;;) {
        service();
        if (g_singe_pending) {
            g_singe_pending = 0;
            singe_boot();
        }
    }
    return 0;
}

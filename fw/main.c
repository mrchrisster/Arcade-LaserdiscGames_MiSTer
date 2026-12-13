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

static volatile uint32_t *const frame_pos = (volatile uint32_t *)DDR2_FRAME_POS;

static uint32_t g_m2v_base    = 0;
static uint32_t g_m2v_size    = 0;
static uint32_t g_total_pics  = 0;
static uint32_t g_uses_fields = 0;
static uint32_t g_hdr_len     = 0;
static int32_t  g_disc_leader = 0;
static uint32_t g_disc_2997   = 0;
static uint32_t g_indexed     = 0;
static int      g_cur_tar_seg = -1;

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
    uint32_t gm = (LD_STAT >> 24) & 0xFFU;
    /* Dragon's Lair (0) standalone .m2v starts at disc frame 150; Space Ace (1) & DL2 (4) at 0 */
    g_disc_leader = (gm == 0U) ? 150 : 0;
    g_disc_2997   = (gm >= 2U && gm != 4U) ? 1U : 0U;

    LD_CTRL = LD_CTRL_SET_FPS | (g_disc_2997 ? LD_CTRL_FPS_2997 : 0U) |
              LD_CTRL_SET_LEADER | (((uint32_t)g_disc_leader & 0xFFFFU) << LD_CTRL_LEADER_SH);
}

/* Activate a specific tar segment (video index + audio stream). */
static void activate_tar_segment(const tar_seg_t *seg, int seg_idx)
{
    MPEG_CMD = MPEG_CMD_DMA_STOP;
    while (MPEG_STAT & MPEG_STAT_DMA_BUSY) { /* wait */ }

    g_cur_tar_seg = seg_idx;
    g_m2v_base    = seg->m2v_off;
    g_m2v_size    = seg->m2v_size;
    g_disc_leader = seg->start_frame;

    capture_seq_hdr_at(g_m2v_base, g_m2v_size);

    uint32_t dat_ok = 0;
    if (seg->dat_size >= 12U) {
        dat_ok = load_dat_index_at(0U, seg->dat_off, seg->dat_size);
    }
    if (!dat_ok) {
        run_mpegscan_at(g_m2v_base, g_m2v_size);
    }
    g_indexed = (g_total_pics > 0U) ? 1U : 0U;

    if (seg->ogg_size > 0U) {
        vorbis_open(0U, seg->ogg_off, seg->ogg_size);
    } else {
        vorbis_close();
    }
}

static void handle_video_mount(void)
{
    MPEG_CMD = MPEG_CMD_DMA_STOP;
    while (MPEG_STAT & MPEG_STAT_DMA_BUSY) { /* wait */ }

    uint32_t sc0_size = SD_SIZE0_LO;
    g_cur_tar_seg = -1;
    if (sc0_size == 0U) {
        g_indexed = 0;
        return;
    }

    configure_game_defaults();

    /* Check for uncompressed POSIX .tar with embedded Daphne .txt framefile */
    if (tar_try_mount(sc0_size)) {
        int seg0_idx = 0;
        const tar_seg_t *seg0 = tar_find_segment(0, &seg0_idx);
        if (seg0) {
            activate_tar_segment(seg0, seg0_idx);
        }
        SYS_DBG_SCRATCH = 0x5C000000U | ((tar_num_segments() & 0xFFU) << 16) | (g_total_pics & 0xFFFFU);
        return;
    }

    /* Standalone .m2v on SC0 + optional .dat on SC2 */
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
    int ok = vorbis_open(1U, 0U, ogg_size);
    SYS_DBG_SCRATCH = ok ? 0x5B000001U : 0x5B0000EEU;
}

static void vldp_search(uint32_t disc_frame)
{
    /* Multi-file .tar segment resolution */
    if (tar_is_active()) {
        int seg_idx = 0;
        const tar_seg_t *seg = tar_find_segment((int32_t)disc_frame, &seg_idx);
        if (seg && seg_idx != g_cur_tar_seg) {
            activate_tar_segment(seg, seg_idx);
        }
    }

    int32_t rel = (int32_t)disc_frame - g_disc_leader;
    uint32_t req = (rel > 0) ? (uint32_t)rel : 0U;
    uint32_t s_frames_to_skip = 0U;

    /* 1. Launch MPEG-2 hardware preroll in parallel with Tremor audio seek */
    if (g_indexed && g_total_pics > 0U) {
        uint32_t total_frames = g_uses_fields ? (g_total_pics >> 1) : g_total_pics;
        if (total_frames > 0U) {
            uint32_t vreq         = (req >= total_frames) ? (total_frames - 1U) : req;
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

            MPEG_CMD = MPEG_CMD_DMA_STOP;
            MPEG_CMD = MPEG_CMD_CDC_FLUSH | MPEG_CMD_SOFT_FLUSH | MPEG_CMD_VBUF_FLUSH |
                       MPEG_CMD_PREROLL_LOAD | ((s_frames_to_skip & 0x3FU) << MPEG_CMD_PREROLL_SHIFT);
            delay_cycles(20U);

            uint32_t abs_pos  = g_m2v_base + proposed_pos;
            uint32_t max_len  = tar_is_active() ? (g_m2v_size - proposed_pos) : 0U;
            MPEG_DMA_LBA = abs_pos >> 9;
            MPEG_DMA_OFF = abs_pos & 0x1FFU;
            MPEG_DMA_MAX = max_len;
            MPEG_CMD     = MPEG_CMD_DMA_START | MPEG_CMD_DMA_INJECT_HDR | MPEG_CMD_DMA_APPEND_END;
        }
    }

    /* 2. Seek & prime Tremor Ogg Vorbis audio */
    if (vorbis_is_open()) {
        vorbis_seek_and_prime(req, g_disc_2997);
    }

    /* 3. Wait for MPEG-2 preroll completion */
    if (g_indexed && g_total_pics > 0U) {
        uint32_t t0 = SYS_MTIME_LO;
        while (!(MPEG_STAT & MPEG_STAT_PREROLL_DONE)) {
            if ((uint32_t)(SYS_MTIME_LO - t0) > 20000000U) break;
        }
    }

    /* 4. Release fb_seek_hold with video & audio tightly synchronized.
     * If a newer seek edge arrived during this search (it re-sets seek_pending and clears
     * video_ready), leave the hold armed for it: releasing here would let the disc run
     * before the newer seek's video has landed. The main loop services it next. */
    if (!(LD_STAT & LD_STAT_SEEK_PEND)) LD_CTRL = LD_CTRL_SET_VRDY;
    SYS_DBG_SCRATCH = 0x6B000000U | ((s_frames_to_skip & 0x3FU) << 18) | (disc_frame & 0x3FFFFU);
}

int main(void)
{
    SYS_DBG_SCRATCH = 0x11110001U;
    MPEG_PAUSE_CTRL = 0U;
    configure_game_defaults();

    for (;;) {
        uint32_t sd_st = SD_STATUS;
        if (sd_st & (SD_STAT_EVT_0 | SD_STAT_EVT_2)) {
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
            vldp_search(target);
        }

        vorbis_pump();
    }

    return 0;
}

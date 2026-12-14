/*
 * hal_rv32.c — singe_hal for the MiSTer core's RV32, linked into engine.bin.
 *
 * Milestone A: tar access, timing and logging are real; the disc, overlay scan-out,
 * PCM mixing and input are stubs. Statistics go to a block in the trace area so they
 * can be read from the HPS at physical 0x31F30000 (RV32 0x20F30000):
 *   w0 'SGST'  w1 state (1 loading, 2 running, 0xDEAD returned)  w2 load ms
 *   w3 frames  w4 avg engine cycles/frame (last 64)  w5 max cycles  w6 max since last read
 *   w7 heap high water (bytes, if the engine reports it; else 0)  w8 log lines
 * Log text: ring of 64-byte lines at 0x20F40000 (256 lines), line n at n % 256.
 */
#include <stdint.h>
#include <string.h>
#include "../../mmio.h"
#include "../../singe_rom.h"
#include "../singe_hal.h"

#define STATS        ((volatile uint32_t *)0x20F30000UL)
#define LOGRING      ((volatile char *)0x20F40000UL)
#define LOG_LINES    256U
#define OVL_A        ((uint8_t *)0x20F80000UL)
#define OVL_B        ((uint8_t *)0x20FA0000UL)
#define HEAP_BASE    ((void *)0x20500000UL)   /* engine image + newlib sbrk below */
#define HEAP_SIZE    0x00A00000UL             /* 10 MB, up to the trace area */
#define CLK_HZ       40000000U
#define FRAME_CYC    1334668U        /* 40 MHz / 29.97 */

static const struct singe_rom_api *rom;
static uint32_t log_n, frames, t_next, t_work, cyc_sum, cyc_max, hist[64];
static int back_is_b;
static uint32_t t_start;

/* newlib's malloc (used inside snprintf/strtod for big numbers) gets the gap between
 * the engine image and the Lua heap. */
extern char _end[];
void *_sbrk(int incr)
{
    static char *brk;
    if (!brk) brk = _end;
    if (brk + incr > (char *)HEAP_BASE) return (void *)-1;
    char *p = brk;
    brk += incr;
    return p;
}

static int h_member(const char *name, uint32_t *off, uint32_t *size)
{
    const char *b = name;
    for (const char *p = name; *p; p++) if (*p == '/' || *p == '\\') b = p + 1;
    return rom->tar_member(b, off, size) ? 0 : -1;
}

static uint32_t h_read(uint32_t off, void *buf, uint32_t len)
{
    uint8_t *d = buf;
    uint32_t done = 0;
    while (done < len) {
        uint32_t pos = off + done, lba = pos >> 9, in = pos & 511U;
        uint32_t nsec = (in + (len - done) + 511U) >> 9;
        if (nsec > 8U) nsec = 8U;
        SD_LBA = lba;
        SD_CMD = (0U) | (((nsec - 1U) & 7U) << 2) | (1U << 8);
        while (SD_STATUS & SD_STAT_CPU_BUSY) { }
        uint32_t n = nsec * 512U - in;
        if (n > len - done) n = len - done;
        uint32_t i = 0;
        if (((in | (uint32_t)(uintptr_t)(d + done)) & 3U) == 0U)   /* word copy when both align */
            for (; i + 4U <= n; i += 4U)
                *(uint32_t *)(d + done + i) = SD_BUF_W32[(in + i) >> 2];
        for (; i < n; i++) d[done + i] = SD_BUF_BASE[in + i];
        done += n;
    }
    return len;
}

static void h_log(const char *s)
{
    volatile char *l = LOGRING + (log_n % LOG_LINES) * 64U;
    uint32_t i = 0;
    for (; i < 63U && s[i]; i++) l[i] = s[i];
    l[i] = 0;
    STATS[8] = ++log_n;
}

/* The disc: transport ops straight onto ldp_top's direct port (game id 12, PLAYER_DIRECT).
 * A search raises the usual seek event, which rom->service() turns into an MPEG/Ogg seek. */
static void ldx(uint32_t op, uint32_t arg) { LD_DIRECT = (op << 17) | (arg & 0x1FFFFU); }
static void h_disc_search(int32_t f) { ldx(LDX_OP_SEARCH, f < 0 ? 0U : (uint32_t)f); }
static void h_disc_play(void) { ldx(LDX_OP_PLAY, 0U); }
static void h_disc_pause(void) { ldx(LDX_OP_STOP, 0U); }
static void h_disc_stop(void) { ldx(LDX_OP_STOP, 0U); }
static int32_t h_disc_frame(void) { return (int32_t)(LD_STAT & 0x1FFFFU); }

static uint8_t *h_overlay_back(void) { return back_is_b ? OVL_B : OVL_A; }
static void h_overlay_flip(void) { back_is_b = !back_is_b; }
static void h_set_palette(const uint8_t rgb[768]) { (void)rgb; }

static void h_wait_frame(void)
{
    uint32_t now = SYS_MTIME_LO;
    uint32_t c = now - t_work;                 /* engine work since the last wait_frame */
    if (frames) {
        cyc_sum += c - hist[frames & 63U];
        hist[frames & 63U] = c;
        if (c > cyc_max) cyc_max = c;
        STATS[4] = cyc_sum / (frames < 64U ? frames : 64U);
        STATS[5] = cyc_max;
        if (c > STATS[6]) STATS[6] = c;
    }
    if (frames == 0U) {
        STATS[2] = (now - t_start) / (CLK_HZ / 1000U);
        STATS[1] = 2U;
    }
    frames++;
    STATS[3] = frames;
    do {
        rom->service();
    } while ((int32_t)(SYS_MTIME_LO - t_next) < 0);
    t_next += FRAME_CYC;
    if ((int32_t)(SYS_MTIME_LO - t_next) > (int32_t)(4U * FRAME_CYC))
        t_next = SYS_MTIME_LO + FRAME_CYC;      /* fell far behind: resync */
    t_work = SYS_MTIME_LO;
}

static int h_pcm_play(const int16_t *s, uint32_t n) { (void)s; (void)n; return 0; }
static uint32_t h_buttons(void) { return 0; }
static void h_mouse(int16_t *x, int16_t *y) { *x = SINGE_OVL_W / 2; *y = SINGE_OVL_H / 2; }
static uint32_t h_millis(void) { return SYS_MTIME_LO / (CLK_HZ / 1000U); }

static const struct singe_hal k_hal = {
    SINGE_HAL_VERSION,
    h_member, h_read,
    h_disc_search, h_disc_play, h_disc_pause, h_disc_stop, h_disc_frame,
    h_overlay_back, h_overlay_flip, h_set_palette, h_wait_frame,
    h_pcm_play, h_buttons, h_mouse, h_millis, h_log,
    HEAP_BASE, HEAP_SIZE
};

void rv32_main(const struct singe_rom_api *r)
{
    rom = r;
    for (int i = 0; i < 16; i++) STATS[i] = 0;
    STATS[0] = 0x54534753U;   /* 'SGST' */
    STATS[1] = 1U;
    if (r->magic != SINGE_ROM_MAGIC) { STATS[1] = 0xBADU; for (;;) { } }
    t_start = t_work = SYS_MTIME_LO;
    t_next = t_work + FRAME_CYC;
    h_log("singe: engine start");
    singe_main(&k_hal);
    STATS[1] = 0xDEADU;
    for (;;) r->service();
}

/*
 * hal_rv32.c — singe_hal for the MiSTer core's RV32, linked into engine.bin.
 *
 * Tar access, timing, logging, the disc, the overlay plane, input and sound effects are
 * all real. Statistics go to a block in the trace area so they
 * can be read from the HPS at physical 0x31F30000 (RV32 0x20F30000):
 *   w0 'SGST'  w1 state (1 loading, 2 running, 0xDEAD returned)  w2 load ms
 *   w3 frames  w4 avg engine cycles/frame (last 64)  w5 max cycles  w6 max since last read
 *   w7 heap high water (bytes, if the engine reports it; else 0)  w8 log lines
 *   w9 crosshair y<<16 | x  w10 raw SINGE_BTN
 *   w11 avg / w12 max engine cycles per frame WITHOUT the ROM service run inside them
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
static void sfx_pump(void);
static void btn_poll(void);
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

/* The overlay plane (rtl/rv32/singe_overlay.sv) scans one of the two buffers; a flip takes
 * effect at the top of the next field. flip only requests it and returns; the next
 * overlay_back() waits until the hardware has switched, so the engine never draws into the
 * buffer still on screen. A frame is longer than a field, so that wait is normally already
 * over (it is timed: no video sync, e.g. mid-seek, must not stall the game). */
static int flip_pending;
static uint32_t svc_in_work;    /* cycles of rom->service() run inside engine time (not wait_frame) */
static uint8_t *h_overlay_back(void)
{
    if (flip_pending) {
        uint32_t want = back_is_b ? 0U : 1U, t0 = SYS_MTIME_LO;
        while (((OVL_CTRL >> 2) & 1U) != want) {
            rom->service();
            sfx_pump();
            btn_poll();
            if ((uint32_t)(SYS_MTIME_LO - t0) > CLK_HZ / 50U) break;   /* 20 ms */
        }
        svc_in_work += SYS_MTIME_LO - t0;
        flip_pending = 0;
    }
    return back_is_b ? OVL_B : OVL_A;
}
static void h_overlay_flip(void)
{
    OVL_CTRL = 1U | ((back_is_b ? 1U : 0U) << 1);
    back_is_b = !back_is_b;
    flip_pending = 1;
}
static void h_set_palette(const uint8_t rgb[768])
{
    for (uint32_t i = 0; i < 256U; i++)
        OVL_PAL = (i << 24) | ((uint32_t)rgb[i * 3] << 16) | ((uint32_t)rgb[i * 3 + 1] << 8) | rgb[i * 3 + 2];
}

static void h_wait_frame(void)
{
    uint32_t now = SYS_MTIME_LO;
    uint32_t c = now - t_work;                 /* engine work since the last wait_frame */
    {   /* the same minus the ROM service run inside it (overlay_back's wait): Lua + drawing */
        static uint32_t pure_sum, pure_hist[64];
        uint32_t pc = c - svc_in_work;
        svc_in_work = 0;
        pure_sum += pc - pure_hist[frames & 63U];
        pure_hist[frames & 63U] = pc;
        if (frames) STATS[11] = pure_sum / (frames < 64U ? frames : 64U);
        if (frames > 1U && pc > STATS[12]) STATS[12] = pc;   /* not the script load */
    }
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
        sfx_pump();
        btn_poll();
    } while ((int32_t)(SYS_MTIME_LO - t_next) < 0);
    t_next += FRAME_CYC;
    if ((int32_t)(SYS_MTIME_LO - t_next) > (int32_t)(4U * FRAME_CYC))
        t_next = SYS_MTIME_LO + FRAME_CYC;      /* fell far behind: resync */
    t_work = SYS_MTIME_LO;
}

/* ---- sound effects -----------------------------------------------------------------------
 * Up to SFX_VOICES one-shots, mixed here and pushed into the core's effects FIFO
 * (rtl/rv32/rv32_sfx_fifo.sv), which plays over still frames too and is summed with the
 * disc audio. The FIFO is kept SFX_TARGET samples deep (~32 ms): enough to ride over the
 * engine's frame work and a Tremor decode chunk, short enough that a shot is heard at once. */
#define SFX_VOICES 4
#define SFX_TARGET 1400U
static struct { const int16_t *p; uint32_t left; } voice[SFX_VOICES];

static void sfx_pump(void)
{
    uint32_t lvl = SFX_LEVEL & 0xFFFU;
    if (lvl >= SFX_TARGET) return;
    for (uint32_t n = SFX_TARGET - lvl; n; n--) {
        int32_t l = 0, r = 0, any = 0;
        for (int v = 0; v < SFX_VOICES; v++) {
            if (!voice[v].left) continue;
            l += voice[v].p[0];
            r += voice[v].p[1];
            voice[v].p += 2;
            voice[v].left--;
            any = 1;
        }
        if (!any) return;                       /* nothing playing: let the FIFO drain to silence */
        if (l > 32767) l = 32767; else if (l < -32768) l = -32768;
        if (r > 32767) r = 32767; else if (r < -32768) r = -32768;
        SFX_DATA = ((uint32_t)(uint16_t)r << 16) | (uint16_t)l;
    }
}

static int h_pcm_play(const int16_t *s, uint32_t n)
{
    int best = -1;
    for (int v = 0; v < SFX_VOICES; v++)
        if (!voice[v].left) { best = v; break; }
    if (best < 0) {                             /* all busy: replace the one nearest its end */
        best = 0;
        for (int v = 1; v < SFX_VOICES; v++)
            if (voice[v].left < voice[best].left) best = v;
    }
    voice[best].p = s;
    voice[best].left = n;
    sfx_pump();
    return best;
}
/* ---- input ---------------------------------------------------------------------------
 * MiSTer joystick 0 bits follow the core's J1 list: 0 right, 1 left, 2 down, 3 up,
 * 4 Button1, 5 Button2, 6 Button3, 7 Button4, 8 Coin, 9 Start 1P, 10 Start 2P, 11 Pause.
 * In the ALG Singe scripts SWITCH_BUTTON3 fires (Daphne's left mouse button) and
 * SWITCH_BUTTON1 reloads (right mouse button); SWITCH_SERVICE opens the options menu,
 * where "Reload: On Borders" suits a lightgun (aim off screen to reload).              */
#define SW(n) (1U << (n))
/* Presses seen while the engine waits (wait_frame, overlay_back): a click shorter than one
 * pass of the engine's main loop (33 ms or more) would otherwise be missed entirely.
 * btn_poll() ORs every pressed bit in; h_buttons() reports it once, then clears it. */
static uint32_t btn_seen;
static void btn_poll(void) { btn_seen |= SINGE_BTN | SINGE_BTN_LATCH; }
static uint32_t h_buttons(void)
{
    uint32_t b = SINGE_BTN | SINGE_BTN_LATCH | btn_seen, j = b & 0xFFFFU, m = (b >> 16) & 7U, s = 0;
    btn_seen = 0;
    if (j & SW(3))  s |= SW(SINGE_SW_UP);
    if (j & SW(1))  s |= SW(SINGE_SW_LEFT);
    if (j & SW(2))  s |= SW(SINGE_SW_DOWN);
    if (j & SW(0))  s |= SW(SINGE_SW_RIGHT);
    if ((j & SW(4)) || (m & 1U)) s |= SW(SINGE_SW_BUTTON3);   /* fire:   Button1 / mouse left  */
    if ((j & SW(5)) || (m & 2U)) s |= SW(SINGE_SW_BUTTON1);   /* reload: Button2 / mouse right */
    if ((j & SW(6)) || (m & 4U)) s |= SW(SINGE_SW_BUTTON2);   /* Button3 / mouse middle        */
    if (j & SW(7))  s |= SW(SINGE_SW_SERVICE);
    if (j & SW(8))  s |= SW(SINGE_SW_COIN1);
    if (j & SW(9))  s |= SW(SINGE_SW_START1);
    if (j & SW(10)) s |= SW(SINGE_SW_START2);
    if (j & SW(11)) s |= SW(SINGE_SW_PAUSE);
    return s;
}

/* Crosshair position, 24.8 fixed point, from three sources; the one that moved last wins:
 *  - mouse: relative, MOUSE_Q8/256 pixels per count;
 *  - left analog stick: ABSOLUTE, -127..127 across the screen. This is how MiSTer delivers
 *    lightguns (GunCon 2, Sinden, Wiimote...), already calibrated; a gamepad stick works
 *    the same way (centre = screen centre);
 *  - D-pad: relative, slow for the first frames of a press, then fast.                  */
#define MOUSE_Q8   128
#define PAD_SLOW   (2 << 8)
#define PAD_FAST   (5 << 8)
#define PAD_RAMP   6U
static int32_t  pos_x = (SINGE_OVL_W / 2) << 8, pos_y = (SINGE_OVL_H / 2) << 8;
static uint32_t in_mouse, in_ana, in_init, pad_held;

static int32_t sext12(uint32_t v) { return ((int32_t)(v << 20)) >> 20; }

static void h_mouse(int16_t *x, int16_t *y)
{
    uint32_t m = SINGE_MOUSE, a = SINGE_ANALOG & 0xFFFFU, j = SINGE_BTN & 0xFU;
    if (!in_init) { in_mouse = m; in_ana = a; in_init = 1U; }

    pos_x += sext12((m & 0xFFFU) - (in_mouse & 0xFFFU)) * MOUSE_Q8;
    pos_y -= sext12(((m >> 16) & 0xFFFU) - ((in_mouse >> 16) & 0xFFFU)) * MOUSE_Q8;
    in_mouse = m;

    if (a != in_ana) {
        in_ana = a;
        /* a gun aims at the whole raster; with CRT scale the picture is (120-k)/120 of it */
        int32_t d = 120 - (int32_t)((SINGE_BTN >> 19) & 15U);
        int32_t gx = (int32_t)(int8_t)(a & 0xFFU) * 1920 / d, gy = (int32_t)(int8_t)(a >> 8) * 1920 / d;   /* 28.4 */
        pos_x = ((gx + 2032) * ((SINGE_OVL_W - 1) << 4)) / 254;
        pos_y = ((gy + 2032) * ((SINGE_OVL_H - 1) << 4)) / 254;
    }

    if (j) {
        int32_t step = (pad_held++ < PAD_RAMP) ? PAD_SLOW : PAD_FAST;
        if (j & SW(0)) pos_x += step;
        if (j & SW(1)) pos_x -= step;
        if (j & SW(2)) pos_y += step;
        if (j & SW(3)) pos_y -= step;
    } else {
        pad_held = 0U;
    }

    if (pos_x < 0) pos_x = 0;
    if (pos_y < 0) pos_y = 0;
    if (pos_x > ((SINGE_OVL_W - 1) << 8)) pos_x = (SINGE_OVL_W - 1) << 8;
    if (pos_y > ((SINGE_OVL_H - 1) << 8)) pos_y = (SINGE_OVL_H - 1) << 8;
    *x = (int16_t)(pos_x >> 8);
    *y = (int16_t)(pos_y >> 8);
    STATS[9]  = ((uint32_t)(pos_y >> 8) << 16) | (uint32_t)(pos_x >> 8);   /* for bring-up */
    STATS[10] = SINGE_BTN;
}
/* ---- saves -------------------------------------------------------------------------------
 * The core's 4 KB save area is MiSTer's arcade NVRAM (MRA <nvram index="4" size="4096"/>):
 * Main fills it from config/nvram/<setname>.nvm when the game starts and writes it back when
 * it saves (opening the OSD; save_store also asks for a save at once). The engine owns the
 * format and treats an all-zero area as empty. */
#define NV_BYTES 4096U
static uint32_t h_save_load(void *buf, uint32_t max)
{
    uint32_t n = max < NV_BYTES ? max : NV_BYTES;
    uint8_t *d = buf;
    for (uint32_t i = 0; i < n; i += 4U) {
        uint32_t w = SINGE_NVRAM[i >> 2];
        for (uint32_t k = 0; k < 4U && i + k < n; k++) d[i + k] = (uint8_t)(w >> (8U * k));
    }
    return n;
}
static void h_save_store(const void *buf, uint32_t len)
{
    const uint8_t *s = buf;
    if (len > NV_BYTES) len = NV_BYTES;
    for (uint32_t i = 0; i < NV_BYTES; i += 4U) {
        uint32_t w = 0;
        for (uint32_t k = 0; k < 4U; k++)
            if (i + k < len) w |= (uint32_t)s[i + k] << (8U * k);
        SINGE_NVRAM[i >> 2] = w;
    }
    SAVE_REQ = 1U;
}

/* Milliseconds since the engine started. The cycle counter wraps every 107 s; dividing it directly
 * made os.clock() jump back to 0 there, and a script timer running across the jump never ended
 * (the name entry of the Karis games ignores the stick until its 0.2 s timer is over). Called many
 * times per frame, so no wrap can be missed. */
static uint32_t h_millis(void)
{
    static uint32_t last, rest, ms;
    uint32_t now = SYS_MTIME_LO;
    rest += now - last;                     /* first call: whatever the counter holds, harmless */
    last = now;
    uint32_t n = rest / (CLK_HZ / 1000U);
    rest -= n * (CLK_HZ / 1000U);
    ms += n;
    return ms;
}

/* Disc audio (ROM API v2) and effects, from the engine's Lua hook during long updates. */
static void h_pump(void)
{
    if (rom->version >= 2U) rom->pump();
    sfx_pump();
    btn_poll();
}

static const struct singe_hal k_hal = {
    SINGE_HAL_VERSION,
    h_member, h_read,
    h_disc_search, h_disc_play, h_disc_pause, h_disc_stop, h_disc_frame,
    h_overlay_back, h_overlay_flip, h_set_palette, h_wait_frame,
    h_pcm_play, h_buttons, h_mouse, h_millis, h_log,
    HEAP_BASE, HEAP_SIZE,
    h_save_load, h_save_store,
    h_pump
};

void rv32_main(const struct singe_rom_api *r)
{
    rom = r;
    for (int i = 0; i < 16; i++) STATS[i] = 0;
    STATS[0] = 0x54534753U;   /* 'SGST' */
    STATS[1] = 1U;
    if (r->magic != SINGE_ROM_MAGIC) { STATS[1] = 0xBADU; for (;;) { } }
    memset(OVL_A, 0, SINGE_OVL_W * SINGE_OVL_H);
    memset(OVL_B, 0, SINGE_OVL_W * SINGE_OVL_H);
    back_is_b = 1;                 /* A is shown first (all transparent) */
    OVL_CTRL  = 1U;
    t_start = t_work = SYS_MTIME_LO;
    t_next = t_work + FRAME_CYC;
    h_log("singe: engine start");
    singe_main(&k_hal);
    STATS[1] = 0xDEADU;
    for (;;) r->service();
}

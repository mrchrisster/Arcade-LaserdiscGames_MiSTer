/*
 * PC test harness for the Singe engine: runs a packed game .tar with a simulated disc,
 * scripted input and a PNG dump of the overlay.
 *
 *   singe_host <game.tar> <out dir> [seconds]
 * env: ATTRACT=seconds of attract before coin+start (default 60)
 *      PNG_EVERY=n   write the overlay every n-th update (default 150; 0 = never)
 *      KEYS="sw first last,..."  hold switch sw while the disc shows pictures first..last
 *      PRESS="sw seconds,..."  press switch sw for 3 updates at that time
 *      SHOOT=1       random aim with a shot every 9 updates after start (default 1)
 *
 * Writes <out>/log.txt (engine log, disc commands, sounds) and <out>/ovl_<update>.png
 * (index 0 drawn dark grey so transparent areas are visible).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <zlib.h>
#include "../singe_hal.h"

void singe_heap_stats(uint32_t *used, uint32_t *peak);
uint32_t singe_caught_up(void);

static FILE *tarf, *logf;
static const char *outdir;
static struct { char name[256]; uint32_t off, size; } *mem;
static int nmem;

static uint32_t tick;                  /* updates so far */
static int32_t frame;
static int playing, stopped;
static uint8_t buf[2][SINGE_OVL_W * SINGE_OVL_H];
static int back;
static uint8_t palette[768];
static uint32_t limit_ticks, attract_ticks, png_every;
static int shoot = 1;
static int16_t mx = SINGE_OVL_W / 2, my = SINGE_OVL_H / 2;
static uint32_t nsounds, nflips;

#define FPS 29.97

static void lg(const char *fmt, const char *s, long v)
{
    fprintf(logf, "%8.2fs  f%-6d  ", tick / FPS, frame);
    fprintf(logf, fmt, s, v);
    fputc('\n', logf);
}

static void tar_index(void)
{
    uint8_t h[512];
    uint32_t pos = 0;
    while (fread(h, 1, 512, tarf) == 512) {
        if (!h[0]) break;
        char size_s[13] = {0};
        memcpy(size_s, h + 124, 12);
        uint32_t size = (uint32_t)strtoul(size_s, NULL, 8);
        mem = realloc(mem, sizeof *mem * (nmem + 1));
        char name[256] = {0};
        if (h[345]) { memcpy(name, h + 345, 155); strcat(name, "/"); }
        strncat(name, (char *)h, 100);
        snprintf(mem[nmem].name, sizeof mem[nmem].name, "%s", name);
        mem[nmem].off = pos + 512;
        mem[nmem].size = size;
        nmem++;
        pos += 512 + (size + 511) / 512 * 512;
        fseek(tarf, pos, SEEK_SET);
    }
}

static int h_member(const char *name, uint32_t *off, uint32_t *size)
{
    for (int i = 0; i < nmem; i++)
        if (!strcmp(mem[i].name, name)) { *off = mem[i].off; *size = mem[i].size; return 0; }
    return -1;
}
static uint32_t h_read(uint32_t off, void *b, uint32_t len)
{
    fseek(tarf, off, SEEK_SET);
    return (uint32_t)fread(b, 1, len, tarf);
}
static void h_search(int32_t f) { frame = f; playing = 0; stopped = 0; lg("discSearch %s%ld", "", f); }
static void h_play(void) { playing = 1; stopped = 0; lg("discPlay%s", "", 0L); }
static void h_pause(void) { playing = 0; lg("discPause%s", "", 0); }
static void h_stop(void) { playing = 0; stopped = 1; lg("discStop%s", "", 0); }
static int32_t h_frame(void) { return frame; }
static uint8_t *h_back(void) { return buf[back]; }

static void png_write(const char *path, const uint8_t *px)
{
    const int w = SINGE_OVL_W, h = SINGE_OVL_H;
    uLong rawlen = (uLong)(w + 1) * h, zlen = compressBound(rawlen);
    uint8_t *raw = malloc(rawlen), *z = malloc(zlen);
    for (int y = 0; y < h; y++) { raw[y * (w + 1)] = 0; memcpy(raw + y * (w + 1) + 1, px + y * w, w); }
    compress(z, &zlen, raw, rawlen);
    FILE *f = fopen(path, "wb");
    if (!f) { free(raw); free(z); return; }
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    fwrite(sig, 1, 8, f);
    #define CHUNK(type, data, len) do { uint8_t hd[8]; uint32_t L_ = (uint32_t)(len); \
        hd[0]=L_>>24; hd[1]=L_>>16; hd[2]=L_>>8; hd[3]=L_; memcpy(hd+4, type, 4); fwrite(hd,1,8,f); \
        fwrite(data,1,L_,f); uLong c = crc32(0, (const Bytef*)type, 4); c = crc32(c, (const Bytef*)(data), L_); \
        uint8_t cb[4] = {c>>24, c>>16, c>>8, c}; fwrite(cb,1,4,f); } while (0)
    uint8_t ihdr[13] = {0, 0, w >> 8, w & 255, 0, 0, h >> 8, h & 255, 8, 3, 0, 0, 0};
    CHUNK("IHDR", ihdr, 13);
    uint8_t pl[768];
    memcpy(pl, palette, 768);
    pl[0] = pl[1] = pl[2] = 48;                /* transparent index shown dark grey */
    CHUNK("PLTE", pl, 768);
    CHUNK("IDAT", z, zlen);
    CHUNK("IEND", "", 0);
    fclose(f);
    free(raw); free(z);
}

static void h_flip(void)
{
    nflips++;
    if (png_every && tick % png_every == 0) {
        char p[512];
        snprintf(p, sizeof p, "%s/ovl_%06u.png", outdir, tick);
        png_write(p, buf[back]);
    }
    back ^= 1;
}
static void h_palette(const uint8_t rgb[768]) { memcpy(palette, rgb, 768); }

static uint32_t cur_buttons;
static void h_wait(void)
{
    /* SKIP=n: every n-th tick the disc moves JUMP frames (default 2), as on hardware when an
     * update runs long (JUMP=10 is the third-of-a-second stall seen in Mad Dog's tutorial) */
    static int skip_every = -1, jump = 2;
    if (skip_every < 0) {
        skip_every = getenv("SKIP") ? atoi(getenv("SKIP")) : 0;
        if (getenv("JUMP")) jump = atoi(getenv("JUMP"));
    }
    if (tick) { if (playing) frame += (skip_every && tick % skip_every == 0) ? jump : 1; }
    tick++;
    if (tick >= limit_ticks) {
        uint32_t used, peak;
        singe_heap_stats(&used, &peak);
        fprintf(logf, "end: %u updates, %u flips, %u sounds, heap %u KB in use, peak %u KB, %u frames caught up\n",
                tick, nflips, nsounds, used >> 10, peak >> 10, singe_caught_up());
        fclose(logf);
        printf("done: %u updates, %u flips, heap peak %u KB\n", tick, nflips, peak >> 10);
        exit(0);
    }
    /* scripted input */
    uint32_t t = tick - attract_ticks;
    cur_buttons = 0;
    /* SERVICE_AT=seconds: hold the service (options) switch for 3 updates at that time. */
    const char *sv = getenv("SERVICE_AT");
    if (sv) { uint32_t st = (uint32_t)(atof(sv) * FPS); if (tick >= st && tick < st + 3) cur_buttons |= 1u << SINGE_SW_SERVICE; }
    /* KEYS="sw first last,...": hold switch number sw (singe_hal.h) while the disc shows pictures first..last */
    for (const char *k = getenv("KEYS"); k && *k; k = strchr(k, ',') ? strchr(k, ',') + 1 : NULL) {
        int sw, f0, f1;
        if (sscanf(k, "%d %d %d", &sw, &f0, &f1) == 3 && tick >= attract_ticks && frame >= f0 && frame <= f1) cur_buttons |= 1u << sw;
    }
    /* PRESS="sw seconds,...": hold switch sw for 3 updates at that time (menus: the disc stands still there). */
    for (const char *k = getenv("PRESS"); k && *k; k = strchr(k, ',') ? strchr(k, ',') + 1 : NULL) {
        int sw; double at;
        if (sscanf(k, "%d %lf", &sw, &at) == 2 && tick >= (uint32_t)(at * FPS) && tick < (uint32_t)(at * FPS) + 3) cur_buttons |= 1u << sw;
    }
    if (tick >= attract_ticks) {
        if (t < 3) cur_buttons |= 1u << SINGE_SW_COIN1;
        else if (t >= 30 && t < 33) cur_buttons |= 1u << SINGE_SW_START1;
        else if (shoot && t > 60) {
            mx += (int16_t)(rand() % 25 - 12); my += (int16_t)(rand() % 19 - 9);
            if (mx < 0) mx = 0; if (mx >= SINGE_OVL_W) mx = SINGE_OVL_W - 1;
            if (my < 0) my = 0; if (my >= SINGE_OVL_H) my = SINGE_OVL_H - 1;
            if (t % 9 < 2) cur_buttons |= 1u << SINGE_SW_BUTTON1;
        }
    }
}
static int h_pcm(const int16_t *s, uint32_t frames) { (void)s; nsounds++; lg("sound %s%ld frames", "", (long)frames); return 0; }
static uint32_t h_buttons(void) { return cur_buttons; }
static void h_mouse(int16_t *x, int16_t *y) { *x = mx; *y = my; }
static uint32_t h_millis(void) { return (uint32_t)(tick * 1000.0 / FPS); }
/* SAVE=path: keep the engine's save area in that file across runs. */
static uint32_t h_save_load(void *buf, uint32_t max)
{
    const char *p = getenv("SAVE"); FILE *f = p ? fopen(p, "rb") : NULL;
    if (!f) return 0;
    uint32_t n = (uint32_t)fread(buf, 1, max, f); fclose(f); return n;
}
static void h_save_store(const void *buf, uint32_t len)
{
    const char *p = getenv("SAVE"); FILE *f = p ? fopen(p, "wb") : NULL;
    if (!f) return;
    fwrite(buf, 1, len, f); fclose(f);
}
static void h_log(const char *s) { fprintf(logf, "%8.2fs  f%-6d  log: %s\n", tick / FPS, frame, s); }

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "usage: singe_host <game.tar> <out dir> [seconds]\n"); return 2; }
    tarf = fopen(argv[1], "rb");
    if (!tarf) { perror(argv[1]); return 1; }
    outdir = argv[2];
    char lp[512];
    snprintf(lp, sizeof lp, "%s/log.txt", outdir);
    logf = fopen(lp, "w");
    if (!logf) { perror(lp); return 1; }
    setvbuf(logf, NULL, _IOLBF, 0);
    double secs = argc > 3 ? atof(argv[3]) : 120;
    limit_ticks = (uint32_t)(secs * FPS);
    attract_ticks = (uint32_t)((getenv("ATTRACT") ? atof(getenv("ATTRACT")) : 60) * FPS);
    png_every = getenv("PNG_EVERY") ? (uint32_t)atoi(getenv("PNG_EVERY")) : 150;
    shoot = getenv("SHOOT") ? atoi(getenv("SHOOT")) : 1;
    srand(7);
    tar_index();

    static struct singe_hal hal;
    hal.version = SINGE_HAL_VERSION;
    hal.member = h_member; hal.read = h_read;
    hal.disc_search = h_search; hal.disc_play = h_play; hal.disc_pause = h_pause;
    hal.disc_stop = h_stop; hal.disc_frame = h_frame;
    hal.overlay_back = h_back; hal.overlay_flip = h_flip; hal.set_palette = h_palette; hal.wait_frame = h_wait;
    hal.pcm_play = h_pcm; hal.buttons = h_buttons; hal.mouse = h_mouse;
    hal.millis = h_millis; hal.log = h_log;
    hal.save_load = h_save_load; hal.save_store = h_save_store;
    hal.heap_size = 12u << 20;
    hal.heap = malloc(hal.heap_size);
    { const char *f = getenv("HEAP_FILL"); if (f && hal.heap) memset(hal.heap, (int)strtol(f, NULL, 0), hal.heap_size); }   /* HW heap is not zeroed */
    singe_main(&hal);
    fprintf(logf, "singe_main returned\n");
    fclose(logf);
    printf("singe_main returned (see log)\n");
    return 1;
}

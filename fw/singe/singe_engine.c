/*
 * Singe 1 engine for the LaserdiscGames core.
 *
 * Runs a Singe game (Lua 5.1 scripts + converted sprites, fonts and sounds) on top of the
 * core's existing m2v/ogg disc player. Everything hardware-specific goes through the
 * singe_hal table (singe_hal.h), so the same file runs on the core's RV32 and on a PC
 * (fw/singe/host).
 *
 * Game data comes from the .tar that laserdisc_setup.sh packs, in the layout written by
 * releases/scripts/convert_singe.py:
 *   singe/manifest.txt   entry=, overlay=, sprite=, font=, sound= lines
 *   singe/pal.bin        256 x RGB888, index 0 transparent
 *   singe/spr/X.spr      "SPR1" u16 w, u16 h, w*h u8 palette indices
 *   singe/fnt/X.fnt      "FNT1" u8 line_height, u8 ascent, u16 0, 95 x 12-byte glyph records
 *                        (u8 w, u8 h, s8 xoff, s8 yoff, u8 advance, u8 0, u16 0, u32 offset),
 *                        then 1-bpp bitmaps, rows padded to a byte, MSB = leftmost pixel
 *   singe/snd/X.pcm      "PCM1" u32 rate, u32 frames, s16 stereo interleaved
 *   singe/lua/X.singe    the scripts, verbatim
 * Scripts name files by their full Daphne path ("singe/ALG/maddog/x.png"); everything is
 * matched by basename, case-insensitive.
 */
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "singe_hal.h"

#define OVW SINGE_OVL_W
#define OVH SINGE_OVL_H

static const struct singe_hal *H;
static lua_State *L;

static void logf_(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#include <stdarg.h>
static void logf_(const char *fmt, ...)
{
    char buf[200];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    H->log(buf);
}

/* ============================================================================================
 * Heap: a boundary-tag allocator with segregated free lists over hal->heap.
 * Lua allocates and frees small blocks all the time, so malloc/free must be O(1)-ish and
 * coalesce. Blocks are 8-byte aligned; each has an 8-byte header (size|used, prev size).
 * ==========================================================================================*/
typedef struct blk {
    uint32_t size;          /* bytes including header; bit0 = in use */
    uint32_t prev;          /* size of the previous block in memory (0 = first) */
    struct blk *next, *pprev;  /* free-list links (only while free) */
} blk_t;

#define HDR 8u
#define MINBLK ((uint32_t)((sizeof(blk_t) + 7) & ~7u))  /* room for the free-list links */
#define NBINS 26
static blk_t *bins[NBINS];
static uint8_t *heap_lo, *heap_hi;
static uint32_t heap_used, heap_peak;

static int bin_of(uint32_t sz)
{
    int b = 0;
    sz >>= 4;
    while (sz > 1 && b < NBINS - 1) { sz >>= 1; b++; }
    return b;
}
static blk_t *nextblk(blk_t *b) { return (blk_t *)((uint8_t *)b + (b->size & ~1u)); }
static blk_t *prevblk(blk_t *b) { return (blk_t *)((uint8_t *)b - b->prev); }
static void bin_remove(blk_t *b)
{
    int i = bin_of(b->size & ~1u);
    if (b->pprev) b->pprev->next = b->next; else bins[i] = b->next;
    if (b->next) b->next->pprev = b->pprev;
}
static void bin_insert(blk_t *b)
{
    int i = bin_of(b->size);
    b->pprev = NULL;
    b->next = bins[i];
    if (b->next) b->next->pprev = b;
    bins[i] = b;
}
static void heap_init(void *mem, uint32_t size)
{
    uint8_t *p = (uint8_t *)(((uintptr_t)mem + 7) & ~(uintptr_t)7);
    size -= (uint32_t)(p - (uint8_t *)mem);
    size &= ~7u;
    heap_lo = p;
    heap_hi = p + size - HDR;               /* end sentinel: a used block of size 0 */
    blk_t *b = (blk_t *)p;
    b->size = size - HDR;
    b->prev = 0;
    blk_t *end = (blk_t *)heap_hi;
    end->size = 1;                           /* used, size 0 */
    end->prev = b->size;
    memset(bins, 0, sizeof bins);
    bin_insert(b);
}
static void *h_malloc(uint32_t n)
{
    uint32_t need = (n + HDR + 7) & ~7u;
    if (need < MINBLK) need = MINBLK;
    for (int i = bin_of(need); i < NBINS; i++) {
        for (blk_t *b = bins[i]; b; b = b->next) {
            if (b->size < need) continue;
            bin_remove(b);
            uint32_t rest = b->size - need;
            if (rest >= MINBLK) {
                blk_t *r = (blk_t *)((uint8_t *)b + need);
                r->size = rest;
                r->prev = need;
                nextblk(r)->prev = rest;
                b->size = need;
                bin_insert(r);
            }
            b->size |= 1u;
            heap_used += b->size & ~1u;
            if (heap_used > heap_peak) heap_peak = heap_used;
            return (uint8_t *)b + HDR;
        }
    }
    return NULL;
}
static void h_free(void *p)
{
    if (!p) return;
    blk_t *b = (blk_t *)((uint8_t *)p - HDR);
    b->size &= ~1u;
    heap_used -= b->size;
    blk_t *n = nextblk(b);
    if (!(n->size & 1u)) {                   /* merge with the next block */
        bin_remove(n);
        b->size += n->size;
        nextblk(b)->prev = b->size;
    }
    if (b->prev) {
        blk_t *pv = prevblk(b);
        if (!(pv->size & 1u)) {              /* merge into the previous block */
            bin_remove(pv);
            pv->size += b->size;
            nextblk(pv)->prev = pv->size;
            b = pv;
        }
    }
    bin_insert(b);
}
static void *h_realloc(void *p, uint32_t n)
{
    if (!p) return h_malloc(n);
    blk_t *b = (blk_t *)((uint8_t *)p - HDR);
    uint32_t have = (b->size & ~1u) - HDR;
    if (n <= have) return p;                 /* shrinking in place is fine for Lua */
    void *q = h_malloc(n);
    if (!q) return NULL;
    memcpy(q, p, have);
    h_free(p);
    return q;
}
static void *lua_alloc(void *ud, void *ptr, size_t osize, size_t nsize)
{
    (void)ud; (void)osize;
    if (nsize == 0) { h_free(ptr); return NULL; }
    return h_realloc(ptr, (uint32_t)nsize);
}

/* ============================================================================================
 * Tar members and names
 * ==========================================================================================*/
static const char *basename_of(const char *p)
{
    const char *b = p;
    for (; *p; p++) if (*p == '/' || *p == '\\') b = p + 1;
    return b;
}
static int ieq(const char *a, const char *b)
{
    for (; *a && *b; a++, b++) {
        int x = *a, y = *b;
        if (x >= 'A' && x <= 'Z') x += 32;
        if (y >= 'A' && y <= 'Z') y += 32;
        if (x != y) return 0;
    }
    return *a == *b;
}
/* Load a whole member into a new heap buffer (NUL-terminated). */
static uint8_t *load_member(const char *name, uint32_t *size_out)
{
    uint32_t off, size;
    if (H->member(name, &off, &size)) return NULL;
    uint8_t *buf = h_malloc(size + 1);
    if (!buf) { logf_("singe: out of memory loading %s (%lu bytes)", name, (unsigned long)size); return NULL; }
    if (H->read(off, buf, size) != size) { h_free(buf); return NULL; }
    buf[size] = 0;
    if (size_out) *size_out = size;
    return buf;
}

/* ============================================================================================
 * Manifest: maps the scripts' file names to converted members
 * ==========================================================================================*/
#define MAXMAP 512
static struct mapent { char kind; int16_t size; char orig[48]; char conv[48]; } map[MAXMAP];
static int nmap;
static char entry_script[64] = "main.singe";

static void manifest_load(void)
{
    char *m = (char *)load_member("singe/manifest.txt", NULL);
    if (!m) { logf_("singe: no singe/manifest.txt in the tar"); return; }
    for (char *line = m; line && *line;) {
        char *nl = strchr(line, '\n');
        if (nl) *nl = 0;
        size_t len = strlen(line);
        if (len && line[len - 1] == '\r') line[len - 1] = 0;
        char *eq = strchr(line, '=');
        if (eq) {
            *eq = 0;
            char *v = eq + 1;
            if (!strcmp(line, "entry")) {
                snprintf(entry_script, sizeof entry_script, "%s", v);
            } else if (nmap < MAXMAP && (!strcmp(line, "sprite") || !strcmp(line, "sound") || !strcmp(line, "font"))) {
                struct mapent *e = &map[nmap];
                char *c1 = strchr(v, ':');
                if (c1) {
                    *c1 = 0;
                    e->kind = !strcmp(line, "sprite") ? 's' : !strcmp(line, "sound") ? 'o' : 'f';
                    snprintf(e->orig, sizeof e->orig, "%s", v);
                    char *rest = c1 + 1;
                    e->size = 0;
                    if (e->kind == 'f') {
                        char *c2 = strchr(rest, ':');
                        if (c2) { *c2 = 0; e->size = (int16_t)atoi(rest); rest = c2 + 1; }
                    }
                    snprintf(e->conv, sizeof e->conv, "%s", rest);
                    nmap++;
                }
            }
        }
        line = nl ? nl + 1 : NULL;
    }
    h_free(m);
}
static const char *map_find(char kind, const char *path, int size)
{
    const char *b = basename_of(path);
    for (int i = 0; i < nmap; i++)
        if (map[i].kind == kind && (kind != 'f' || map[i].size == size) && ieq(map[i].orig, b))
            return map[i].conv;
    return NULL;
}

/* ============================================================================================
 * Overlay, palette, drawing
 * ==========================================================================================*/
static uint8_t pal[768];
static uint8_t *ovl;            /* back buffer for this update */
static uint8_t *ovl_front;      /* last buffer shown (for scripts that do not clear) */
static int ovl_fresh;           /* back buffer prepared (cleared or copied) this update */
/* Set while catch-up runs the updates for frames the disc already passed: only the LAST
 * update's drawing is ever shown, so the drawing calls of the others are skipped. Without
 * this, a heavy level (Mad Dog's Bank) spent as long catching up N frames as N frames take,
 * fell behind again, and starved the audio for seconds. */
static int drawing_off;
static uint8_t fg_index = 255, bg_index = 0;

/* Dirty rectangles per overlay buffer. On the core the buffers live in DDR behind a
 * write-through cache, where clearing all 86 KB every update cost over 40% of a frame;
 * overlayClear now clears only what was drawn into that buffer since its last clear. */
#define MAXDIRTY 160    /* the Karis name entry prints 50 separate letters: 48 meant a full clear each time */
typedef struct { uint8_t *buf; int n, full; int16_t r[MAXDIRTY][4]; } dirty_t;
static dirty_t dirt[2];
static dirty_t *dirty_of(uint8_t *b)
{
    for (int i = 0; i < 2; i++) if (dirt[i].buf == b) return &dirt[i];
    for (int i = 0; i < 2; i++) if (!dirt[i].buf) { dirt[i].buf = b; return &dirt[i]; }
    dirt[0].buf = b; dirt[0].full = 1;   /* a third buffer: forget, clear it all next time */
    return &dirt[0];
}
static void dirty_mark(int x0, int y0, int x1, int y1)   /* half-open */
{
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > OVW) x1 = OVW;
    if (y1 > OVH) y1 = OVH;
    if (x0 >= x1 || y0 >= y1) return;
    dirty_t *d = dirty_of(ovl);
    if (d->full) return;
    if (d->n == MAXDIRTY) { d->full = 1; return; }
    d->r[d->n][0] = (int16_t)x0; d->r[d->n][1] = (int16_t)y0;
    d->r[d->n][2] = (int16_t)x1; d->r[d->n][3] = (int16_t)y1;
    d->n++;
}

static void ovl_prepare(void)
{
    if (ovl_fresh) return;
    if (ovl_front && ovl_front != ovl) {
        memcpy(ovl, ovl_front, OVW * OVH);
        dirty_of(ovl)->full = 1;
    }
    ovl_fresh = 1;
}
/* Palette entry for a colour. The scripts set the colour again for every single letter, in the
 * undrawn catch-up updates too; the search costs ~0.2 ms, so the last colours asked for are kept
 * (the palette is fixed after loading). */
static uint8_t nearest_search(int r, int g, int b);
static uint8_t nearest(int r, int g, int b)
{
    static struct { uint32_t rgb; uint8_t idx, used; } memo[16];
    static uint32_t next;
    uint32_t rgb = (uint32_t)(r & 0x3FF) << 20 | (uint32_t)(g & 0x3FF) << 10 | (uint32_t)(b & 0x3FF);
    for (int i = 0; i < 16; i++)
        if (memo[i].used && memo[i].rgb == rgb) return memo[i].idx;
    uint32_t k = next++ & 15u;
    memo[k].rgb = rgb; memo[k].used = 1;
    return memo[k].idx = nearest_search(r, g, b);
}
static uint8_t nearest_search(int r, int g, int b)
{
    int best = 1, bd = 1 << 30;
    for (int i = 1; i < 256; i++) {
        int dr = pal[i * 3] - r, dg = pal[i * 3 + 1] - g, db = pal[i * 3 + 2] - b;
        int d = dr * dr * 3 + dg * dg * 4 + db * db * 2;
        if (d < bd) { bd = d; best = i; }
    }
    return (uint8_t)best;
}

typedef struct { uint16_t w, h; uint8_t *px; } sprite_t;
#define MAXSPR 1024
static sprite_t spr[MAXSPR];
static int nspr;

static void blit(const sprite_t *s, int x, int y)
{
    ovl_prepare();
    int x0 = x < 0 ? -x : 0, y0 = y < 0 ? -y : 0;
    int x1 = s->w, y1 = s->h;
    if (x + x1 > OVW) x1 = OVW - x;
    if (y + y1 > OVH) y1 = OVH - y;
    dirty_mark(x + x0, y + y0, x + x1, y + y1);
    for (int r = y0; r < y1; r++) {
        const uint8_t *src = s->px + r * s->w;
        uint8_t *dst = ovl + (y + r) * OVW + x;
        for (int c = x0; c < x1; c++)
            if (src[c]) dst[c] = src[c];
    }
}

typedef struct { uint8_t w, h; int8_t xoff, yoff; uint8_t adv; uint32_t off; } glyph_t;
typedef struct { uint8_t line_h, ascent; glyph_t g[95]; const uint8_t *bits; uint8_t *blob; } font_t;
#define MAXFONT 32
static font_t fonts[MAXFONT];
static const char *font_conv[MAXFONT];   /* the manifest entry each one came from */
static int nfont, curfont = -1;

static int font_parse(font_t *f, uint8_t *d, uint32_t n)
{
    if (n < 8 + 95 * 12 || memcmp(d, "FNT1", 4)) return -1;
    f->line_h = d[4];
    f->ascent = d[5];
    const uint8_t *r = d + 8;
    for (int i = 0; i < 95; i++, r += 12) {
        f->g[i].w = r[0]; f->g[i].h = r[1];
        f->g[i].xoff = (int8_t)r[2]; f->g[i].yoff = (int8_t)r[3];
        f->g[i].adv = r[4];
        f->g[i].off = r[8] | r[9] << 8 | (uint32_t)r[10] << 16 | (uint32_t)r[11] << 24;
    }
    f->bits = d + 8 + 95 * 12;
    f->blob = d;
    return 0;
}
/* Draw text with its top-left at (x, y) into dst (dw x dh), colour index c. Returns width. */
static int text_draw(const font_t *f, const char *s, int x, int y, uint8_t *dst, int dw, int dh, uint8_t c)
{
    int pen = x;
    for (; *s; s++) {
        int ch = (uint8_t)*s;
        if (ch < 0x20 || ch > 0x7e) ch = '?';
        const glyph_t *g = &f->g[ch - 0x20];
        if (dst && g->w && g->h) {
            int stride = (g->w + 7) >> 3;
            const uint8_t *b = f->bits + g->off;
            for (int r = 0; r < g->h; r++) {
                int py = y + g->yoff + r;
                if (py < 0 || py >= dh) continue;
                const uint8_t *row = b + r * stride;
                uint8_t *line = dst + py * dw;
                int px = pen + g->xoff;
                for (int left = g->w; left > 0; left -= 8, px += 8) {   /* a byte of glyph at a time */
                    unsigned m = *row++;
                    if (left < 8) m &= 0xFF00u >> left;
                    for (int x1 = px; m & 0xFFu; m <<= 1, x1++)
                        if ((m & 0x80u) && x1 >= 0 && x1 < dw) line[x1] = c;
                }
            }
        }
        pen += g->adv;
    }
    return pen - x;
}

/* ============================================================================================
 * Sounds
 * ==========================================================================================*/
typedef struct { const int16_t *pcm; uint32_t frames; } sound_t;
#define MAXSND 128
static sound_t snd[MAXSND];
static int nsnd;

/* ============================================================================================
 * Disc state as the scripts see it
 * ==========================================================================================*/
static int disc_paused_flag;
/* Disc commands issued so far, and the frame discGetFrame reports while the main loop catches up
 * on frames it missed (-1 = none). The ALG scripts test currentFrame == N exactly; when one update
 * takes longer than a film frame the disc moves two frames and that test never fires, the clip
 * plays to its end and the game stalls on black. So the loop runs one update per frame passed. */
static uint32_t disc_cmds;
static int32_t frame_override = -1;
static uint32_t override_cmds;   /* disc_cmds when frame_override was set: a newer command reads live */
#define CATCHUP_MAX 60      /* frames: two seconds of disc */
static uint32_t caught_up;     /* frames caught up so far (host harness statistic) */

/* ============================================================================================
 * Lua API (Singe 1)
 * ==========================================================================================*/
static int ret_int(lua_State *l, int v) { lua_pushnumber(l, (lua_Number)v); return 1; }
static int argi(lua_State *l, int i) { return (int)luaL_checknumber(l, i); }
/* Singe 1 ignores calls whose arguments are not numbers (e.g. Mad Dog selects a font through a
 * misspelt, nil variable); do the same instead of raising a Lua error. */
static int nums(lua_State *l, int n)
{
    for (int i = 1; i <= n; i++) if (!lua_isnumber(l, i)) return 0;
    return 1;
}

static int l_discSearch(lua_State *l) { disc_cmds++; if (!nums(l, 1)) return 0; H->disc_search(argi(l, 1)); disc_paused_flag = 1; return 0; }
static int l_discSkipToFrame(lua_State *l) { disc_cmds++; if (!nums(l, 1)) return 0; H->disc_search(argi(l, 1)); H->disc_play(); disc_paused_flag = 0; return 0; }
static int l_discPlay(lua_State *l) { disc_cmds++; (void)l; H->disc_play(); disc_paused_flag = 0; return 0; }
static int l_discPause(lua_State *l)
{
    (void)l;
    if (!disc_paused_flag) { H->disc_pause(); disc_paused_flag = 1; disc_cmds++; }   /* scripts call this every frame */
    return 0;
}
static int l_discStop(lua_State *l) { disc_cmds++; (void)l; H->disc_stop(); disc_paused_flag = 1; return 0; }
static int l_discGetFrame(lua_State *l)
{
    if (frame_override >= 0 && disc_cmds == override_cmds) return ret_int(l, frame_override);
    return ret_int(l, (int)H->disc_frame());
}
static int l_discSkipForward(lua_State *l) { disc_cmds++; if (!nums(l, 1)) return 0; H->disc_search(H->disc_frame() + argi(l, 1)); H->disc_play(); disc_paused_flag = 0; return 0; }
static int l_discSkipBackward(lua_State *l) { disc_cmds++; if (!nums(l, 1)) return 0; H->disc_search(H->disc_frame() - argi(l, 1)); H->disc_play(); disc_paused_flag = 0; return 0; }
static int l_discStepForward(lua_State *l) { disc_cmds++; (void)l; H->disc_search(H->disc_frame() + 1); disc_paused_flag = 1; return 0; }
static int l_discStepBackward(lua_State *l) { disc_cmds++; (void)l; H->disc_search(H->disc_frame() - 1); disc_paused_flag = 1; return 0; }
static int l_noop(lua_State *l) { (void)l; return 0; }

static int l_overlayClear(lua_State *l)
{
    (void)l;
    if (drawing_off) return 0;
    dirty_t *d = dirty_of(ovl);
    if (bg_index != 0 || d->full) {
        memset(ovl, bg_index, OVW * OVH);
        d->full = (bg_index != 0);      /* all of it is non-transparent now */
    } else {
        for (int i = 0; i < d->n; i++)
            for (int y = d->r[i][1]; y < d->r[i][3]; y++)
                memset(ovl + y * OVW + d->r[i][0], 0, (size_t)(d->r[i][2] - d->r[i][0]));
    }
    d->n = 0;
    ovl_fresh = 1;
    return 0;
}
static int l_drawing_off(lua_State *l) { lua_pushboolean(l, drawing_off); return 1; }
static int l_overlayGetWidth(lua_State *l) { return ret_int(l, OVW); }
static int l_overlayGetHeight(lua_State *l) { return ret_int(l, OVH); }

static int l_colorForeground(lua_State *l)
{
    if (!nums(l, 3)) return 0;
    fg_index = nearest(argi(l, 1), argi(l, 2), argi(l, 3));
    return 0;
}
static int l_colorBackground(lua_State *l)
{
    if (!nums(l, 3)) return 0;
    int a = lua_gettop(l) >= 4 ? argi(l, 4) : 255;
    bg_index = a == 0 ? 0 : nearest(argi(l, 1), argi(l, 2), argi(l, 3));
    return 0;
}

static int sprite_new(lua_State *l, int w, int h, uint8_t *px)
{
    if (nspr >= MAXSPR) return luaL_error(l, "too many sprites");
    spr[nspr].w = (uint16_t)w; spr[nspr].h = (uint16_t)h; spr[nspr].px = px;
    return nspr++;
}
static int l_spriteLoad(lua_State *l)
{
    const char *path = luaL_checkstring(l, 1);
    const char *conv = map_find('s', path, 0);
    char name[96];
    if (!conv) return luaL_error(l, "spriteLoad: %s is not in the manifest", path);
    /* The Karis scripts load the same picture again on every frame of a HOLD or MASH move (their
     * drawing code calls spriteLoad). Each load read the card and used up a sprite slot for good:
     * about 1000 such frames ended the game with "too many sprites". Pictures are never changed
     * or freed, so a second load is the first one's number. (conv points into the manifest.) */
    static struct { const char *conv; int id; } loaded[256];
    static int nloaded;
    for (int i = 0; i < nloaded; i++)
        if (loaded[i].conv == conv) return ret_int(l, loaded[i].id);
    snprintf(name, sizeof name, "singe/spr/%s", conv);
    uint32_t n;
    uint8_t *d = load_member(name, &n);
    if (!d || n < 8 || memcmp(d, "SPR1", 4)) return luaL_error(l, "spriteLoad: bad %s", name);
    int w = d[4] | d[5] << 8, h = d[6] | d[7] << 8;
    memmove(d, d + 8, (size_t)w * h);       /* keep the pixels at the start of the block */
    int id = sprite_new(l, w, h, d);
    if (nloaded < 256) { loaded[nloaded].conv = conv; loaded[nloaded++].id = id; }
    return ret_int(l, id);
}
/* fontToSprite sprites are Lua userdata (a sprite_t plus its pixels) that the GC frees: the ALG
 * scripts re-render their score text into a new sprite every time it changes and drop the old
 * one, which would otherwise fill the sprite table and the heap within minutes. */
#define TXTSPR_MT "singe.textsprite"
static int luaL_testudata_(lua_State *l, int i, const char *mt)
{
    if (lua_type(l, i) != LUA_TUSERDATA || !lua_getmetatable(l, i)) return 0;
    luaL_getmetatable(l, mt);
    int eq = lua_rawequal(l, -1, -2);
    lua_pop(l, 2);
    return eq;
}
static int is_sprite(lua_State *l, int i)
{
    return lua_isnumber(l, i) || luaL_testudata_(l, i, TXTSPR_MT);
}
static const sprite_t *sprite_arg(lua_State *l, int i)
{
    if (lua_type(l, i) == LUA_TUSERDATA) return (const sprite_t *)luaL_checkudata(l, i, TXTSPR_MT);
    int id = argi(l, i);
    if (id < 0 || id >= nspr) luaL_error(l, "bad sprite %d", id);
    return &spr[id];
}
static int l_spriteDraw(lua_State *l)
{
    if (drawing_off || !nums(l, 2) || !is_sprite(l, 3)) return 0;
    if (H->pump) H->pump();          /* keep the audio fed through a long draw */
    blit(sprite_arg(l, 3), argi(l, 1), argi(l, 2));
    return 0;
}
static int l_spriteGetWidth(lua_State *l) { if (!is_sprite(l, 1)) return 0; return ret_int(l, sprite_arg(l, 1)->w); }
static int l_spriteGetHeight(lua_State *l) { if (!is_sprite(l, 1)) return 0; return ret_int(l, sprite_arg(l, 1)->h); }

static int l_fontLoad(lua_State *l)
{
    const char *path = luaL_checkstring(l, 1);
    int size = argi(l, 2);
    const char *conv = map_find('f', path, size);
    char name[96];
    if (!conv) return luaL_error(l, "fontLoad: %s size %d is not in the manifest", path, size);
    /* The Karis framework loads its four fonts again on every visit to its options: hand out the
     * loaded one, or the eighth visit ends in "too many fonts". */
    for (int i = 0; i < nfont; i++)
        if (font_conv[i] == conv) { curfont = i; return ret_int(l, i); }
    if (nfont >= MAXFONT) return luaL_error(l, "too many fonts");
    snprintf(name, sizeof name, "singe/fnt/%s", conv);
    uint32_t n;
    uint8_t *d = load_member(name, &n);
    if (!d || font_parse(&fonts[nfont], d, n)) return luaL_error(l, "fontLoad: bad %s", name);
    font_conv[nfont] = conv;
    curfont = nfont;
    return ret_int(l, nfont++);
}
static int l_fontSelect(lua_State *l)
{
    if (!nums(l, 1)) return 0;
    int id = argi(l, 1);
    if (id >= 0 && id < nfont) curfont = id;
    return 0;
}
static int l_fontPrint(lua_State *l)
{
    if (drawing_off || curfont < 0 || !nums(l, 2) || !lua_isstring(l, 3)) return 0;
    if (H->pump) H->pump();
    ovl_prepare();
    int tx = argi(l, 1), ty = argi(l, 2);
    int tw = text_draw(&fonts[curfont], luaL_checkstring(l, 3), tx, ty, ovl, OVW, OVH, fg_index);
    dirty_mark(tx - 8, ty - 8, tx + tw + 8, ty + fonts[curfont].line_h + 8);   /* glyph offsets */
    return 0;
}
static int l_fontToSprite(lua_State *l)
{
    if (curfont < 0) return luaL_error(l, "fontToSprite before fontLoad");
    const char *s = luaL_checkstring(l, 1);
    const font_t *f = &fonts[curfont];
    int w = text_draw(f, s, 0, 0, NULL, 0, 0, 0);
    int h = f->line_h;
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    /* one userdata holds the header and the pixels, so the GC sees the whole size */
    sprite_t *t = (sprite_t *)lua_newuserdata(l, sizeof *t + (size_t)w * h);
    t->w = (uint16_t)w; t->h = (uint16_t)h; t->px = (uint8_t *)(t + 1);
    memset(t->px, 0, (size_t)w * h);
    text_draw(f, s, 0, 0, t->px, w, h, fg_index);
    luaL_newmetatable(l, TXTSPR_MT);
    lua_setmetatable(l, -2);
    return 1;
}

static int l_soundLoad(lua_State *l)
{
    const char *path = luaL_checkstring(l, 1);
    const char *conv = map_find('o', path, 0);
    char name[96];
    if (!conv) return luaL_error(l, "soundLoad: %s is not in the manifest", path);
    if (nsnd >= MAXSND) return luaL_error(l, "too many sounds");
    snprintf(name, sizeof name, "singe/snd/%s", conv);
    uint32_t n;
    uint8_t *d = load_member(name, &n);
    if (!d || n < 12 || memcmp(d, "PCM1", 4)) return luaL_error(l, "soundLoad: bad %s", name);
    uint32_t frames = d[8] | d[9] << 8 | (uint32_t)d[10] << 16 | (uint32_t)d[11] << 24;
    if (12 + frames * 4 > n) frames = (n - 12) / 4;
    memmove(d, d + 12, frames * 4);          /* align the samples to the block start */
    snd[nsnd].pcm = (const int16_t *)d;
    snd[nsnd].frames = frames;
    return ret_int(l, nsnd++);
}
static int l_soundPlay(lua_State *l)
{
    if (!nums(l, 1)) return ret_int(l, -1);
    int id = argi(l, 1);
    if (id < 0 || id >= nsnd) return ret_int(l, -1);
    return ret_int(l, H->pcm_play(snd[id].pcm, snd[id].frames));
}

static int l_debugPrint(lua_State *l) { H->log(luaL_checkstring(l, 1)); return 0; }
static int l_singeRandomize(lua_State *l) { (void)l; srand(H->millis()); return 0; }
static int l_singeVersion(lua_State *l) { return ret_int(l, 1); }

/* os.clock / os.time from the platform clock */
static int l_osclock(lua_State *l) { lua_pushnumber(l, (lua_Number)H->millis() / (lua_Number)1000); return 1; }
static int l_ostime(lua_State *l) { lua_pushnumber(l, (lua_Number)(H->millis() / 1000)); return 1; }

/* io: just enough for scripts that read and write a settings file (the ALG games keep their
 * options and high scores in one). Files the script wrote live in a small save area, which the
 * HAL keeps on the SD card if it can (save_load/save_store); reads look there first, then for a
 * tar member with that basename.
 * Save area: "SGS1", u32 total length, then entries of u8 name length, name, u16 data length,
 * data; then u32 sum of all preceding bytes. */
#define SAVE_MAX 4096
static uint8_t save_buf[SAVE_MAX];
static uint32_t save_len;                    /* 0 = empty */
static char *io_in, *io_in_pos;
static char io_out[2048];
static size_t io_out_len;
static char io_out_name[64];                 /* basename being written; "" = none */

static uint32_t rd32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static void wr32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24); }
static uint32_t save_sum(const uint8_t *p, uint32_t n) { uint32_t s = 0; while (n--) s += *p++; return s; }

static void save_init(void)
{
    save_len = 0;
    if (!H->save_load) return;
    uint32_t got = H->save_load(save_buf, SAVE_MAX), n = got >= 8 ? rd32(save_buf + 4) : 0;
    /* The HAL may hand back the whole NVRAM: the header says how much of it is ours. */
    if (got > SAVE_MAX) got = SAVE_MAX;
    if (n < 12 || n > got || memcmp(save_buf, "SGS1", 4) ||
        rd32(save_buf + n - 4) != save_sum(save_buf, n - 4)) {
        if (got && memcmp(save_buf, "\0\0\0\0", 4)) logf_("singe: save area invalid, ignored");
        return;
    }
    save_len = n;
    logf_("singe: save area loaded, %lu bytes", (unsigned long)n);
}
/* Find a file in the save area: returns its data and sets *len, or NULL. */
static const uint8_t *save_find(const char *name, uint32_t *len, uint32_t *entry_off, uint32_t *entry_len)
{
    if (!save_len) return NULL;
    size_t nl = strlen(name);
    uint32_t p = 8, end = save_len - 4;
    while (p + 3 <= end) {
        uint32_t k = save_buf[p], d;
        if (p + 1 + k + 2 > end) break;
        d = save_buf[p + 1 + k] | save_buf[p + 2 + k] << 8;
        if (p + 3 + k + d > end) break;
        if (k == nl && !memcmp(save_buf + p + 1, name, nl)) {
            *len = d;
            if (entry_off) *entry_off = p;
            if (entry_len) *entry_len = 3 + k + d;
            return save_buf + p + 3 + k;
        }
        p += 3 + k + d;
    }
    return NULL;
}
/* Replace (or add) a file in the save area and hand it to the HAL if it changed. */
static void save_put(const char *name, const char *data, uint32_t len)
{
    uint32_t old_len, off, elen;
    const uint8_t *old = save_find(name, &old_len, &off, &elen);
    if (old && old_len == len && !memcmp(old, data, len)) return;      /* unchanged */
    if (!save_len) { memcpy(save_buf, "SGS1", 4); save_len = 12; }
    uint32_t body = save_len - 4;                                       /* without the sum */
    if (old) { memmove(save_buf + off, save_buf + off + elen, body - off - elen); body -= elen; }
    size_t nl = strlen(name);
    if (nl > 255 || len > 0xFFFF || body + 3 + nl + len + 4 > SAVE_MAX) {
        logf_("singe: save area full, %s not kept", name);
        save_len = body + 4; wr32(save_buf + 4, save_len); wr32(save_buf + body, save_sum(save_buf, body));
        return;
    }
    save_buf[body] = (uint8_t)nl; memcpy(save_buf + body + 1, name, nl);
    save_buf[body + 1 + nl] = (uint8_t)len; save_buf[body + 2 + nl] = (uint8_t)(len >> 8);
    memcpy(save_buf + body + 3 + nl, data, len);
    body += 3 + (uint32_t)nl + len;
    save_len = body + 4;
    wr32(save_buf + 4, save_len);
    wr32(save_buf + body, save_sum(save_buf, body));
    if (H->save_store) H->save_store(save_buf, save_len);
    logf_("singe: saved %s (%lu bytes)", name, (unsigned long)len);
}

static int l_ioinput(lua_State *l)
{
    const char *path = luaL_optstring(l, 1, "");
    const char *base = basename_of(path);
    char name[96];
    uint32_t len;
    if (io_in) { h_free(io_in); io_in = NULL; }
    const uint8_t *saved = save_find(base, &len, NULL, NULL);
    if (saved) {
        io_in = h_malloc(len + 1);
        if (io_in) { memcpy(io_in, saved, len); io_in[len] = 0; }
    } else {
        snprintf(name, sizeof name, "singe/lua/%s", base);
        io_in = (char *)load_member(name, NULL);
    }
    io_in_pos = io_in;
    lua_newtable(l);
    return 1;
}
static int l_ioread(lua_State *l)
{
    const char *fmt = luaL_optstring(l, 1, "*l");
    if (!io_in_pos || !*io_in_pos) { lua_pushnil(l); return 1; }
    if (fmt[0] == '*' && fmt[1] == 'a') {
        lua_pushstring(l, io_in_pos);
        io_in_pos += strlen(io_in_pos);
        return 1;
    }
    if (fmt[0] == '*' && fmt[1] == 'n') {
        char *end;
        double v = strtod(io_in_pos, &end);
        if (end == io_in_pos) { lua_pushnil(l); return 1; }
        io_in_pos = end;
        lua_pushnumber(l, (lua_Number)v);
        return 1;
    }
    char *nl = strchr(io_in_pos, '\n');
    size_t len = nl ? (size_t)(nl - io_in_pos) : strlen(io_in_pos);
    size_t keep = len && io_in_pos[len - 1] == '\r' ? len - 1 : len;
    lua_pushlstring(l, io_in_pos, keep);
    io_in_pos += len + (nl ? 1 : 0);
    return 1;
}
static int l_iooutput(lua_State *l)
{
    snprintf(io_out_name, sizeof io_out_name, "%s", basename_of(luaL_optstring(l, 1, "")));
    io_out_len = 0;
    lua_newtable(l);
    return 1;
}
static int l_iowrite(lua_State *l)
{
    int n = lua_gettop(l);
    for (int i = 1; i <= n; i++) {
        size_t len;
        const char *s = luaL_checklstring(l, i, &len);
        if (io_out_len + len < sizeof io_out) { memcpy(io_out + io_out_len, s, len); io_out_len += len; }
    }
    return 0;
}
static int l_ioclose(lua_State *l)
{
    (void)l;
    if (io_out_name[0]) { save_put(io_out_name, io_out, (uint32_t)io_out_len); io_out_name[0] = 0; }
    return 0;
}

static int l_print(lua_State *l)
{
    char line[200];
    size_t pos = 0;
    int n = lua_gettop(l);
    lua_getglobal(l, "tostring");
    for (int i = 1; i <= n && pos < sizeof line - 1; i++) {
        lua_pushvalue(l, -1);
        lua_pushvalue(l, i);
        lua_call(l, 1, 1);
        const char *s = lua_tostring(l, -1);
        pos += (size_t)snprintf(line + pos, sizeof line - pos, "%s%s", i > 1 ? "\t" : "", s ? s : "");
        lua_pop(l, 1);
    }
    H->log(line);
    return 0;
}

/* dofile("singe/ALG/maddog/x.singe") -> member singe/lua/x.singe */
static int run_script(lua_State *l, const char *path)
{
    char name[96], chunk[64];
    snprintf(name, sizeof name, "singe/lua/%s", basename_of(path));
    uint32_t n;
    char *src = (char *)load_member(name, &n);
    if (!src) return luaL_error(l, "dofile: %s is not in the tar", path);
    snprintf(chunk, sizeof chunk, "@%s", basename_of(path));
    int rc = luaL_loadbuffer(l, src, n, chunk);
    h_free(src);
    if (rc) return lua_error(l);
    lua_call(l, 0, LUA_MULTRET);
    return 0;
}
static int l_dofile(lua_State *l)
{
    int top = lua_gettop(l);
    run_script(l, luaL_checkstring(l, 1));
    return lua_gettop(l) - top;
}

/* random: Singe 1 ships lrandom (random.new(seed) -> r; r:value() in [0,1), r:value(n) in
 * [1,n], r:value(a,b) in [a,b]; r:seed(n)). The ALG scripts use it for easter eggs. The
 * generator here is xorshift32, not lrandom's Mersenne Twister: only the distribution matters. */
#define RNG_MT "singe.random"
static uint32_t rng_next(uint32_t *st)
{
    uint32_t x = *st;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return *st = x;
}
static void rng_seed(uint32_t *st, lua_Number n)
{
    uint32_t v = (uint32_t)(int32_t)n;
    *st = v ? v : 0x9E3779B9u;
}
static int l_rnd_new(lua_State *l)
{
    uint32_t *st = (uint32_t *)lua_newuserdata(l, sizeof *st);
    rng_seed(st, luaL_optnumber(l, 1, 0));
    luaL_getmetatable(l, RNG_MT);
    lua_setmetatable(l, -2);
    return 1;
}
static int l_rnd_seed(lua_State *l)
{
    rng_seed((uint32_t *)luaL_checkudata(l, 1, RNG_MT), luaL_optnumber(l, 2, 0));
    return 0;
}
static int l_rnd_value(lua_State *l)
{
    uint32_t *st = (uint32_t *)luaL_checkudata(l, 1, RNG_MT);
    uint32_t r = rng_next(st);
    if (lua_isnoneornil(l, 2)) {
        lua_pushnumber(l, (lua_Number)(r >> 8) / (lua_Number)(1u << 24));
        return 1;
    }
    int a = 1, b = (int)luaL_checknumber(l, 2);
    if (!lua_isnoneornil(l, 3)) { a = b; b = (int)luaL_checknumber(l, 3); }
    if (b < a) { int t = a; a = b; b = t; }
    lua_pushnumber(l, (lua_Number)(a + (int)(r % (uint32_t)(b - a + 1))));
    return 1;
}
static void open_random(lua_State *l)
{
    static const luaL_Reg m[] = {{"value", l_rnd_value}, {"seed", l_rnd_seed}, {NULL, NULL}};
    static const luaL_Reg f[] = {{"new", l_rnd_new}, {NULL, NULL}};
    luaL_newmetatable(l, RNG_MT);
    lua_pushvalue(l, -1);
    lua_setfield(l, -2, "__index");
    luaL_register(l, NULL, m);
    lua_pop(l, 1);
    luaL_register(l, "random", f);
    lua_pop(l, 1);
}

static const luaL_Reg api[] = {
    {"discSearch", l_discSearch}, {"discSkipToFrame", l_discSkipToFrame}, {"discPlay", l_discPlay},
    {"discPause", l_discPause}, {"discStop", l_discStop}, {"discGetFrame", l_discGetFrame},
    {"discSkipForward", l_discSkipForward}, {"discSkipBackward", l_discSkipBackward},
    {"discStepForward", l_discStepForward}, {"discStepBackward", l_discStepBackward},
    {"discSetFPS", l_noop}, {"discChangeSpeed", l_noop}, {"discAudio", l_noop}, {"discSkipBlanking", l_noop},
    {"overlayClear", l_overlayClear}, {"overlayGetWidth", l_overlayGetWidth}, {"overlayGetHeight", l_overlayGetHeight},
    {"colorForeground", l_colorForeground}, {"colorBackground", l_colorBackground},
    {"spriteLoad", l_spriteLoad}, {"spriteDraw", l_spriteDraw},
    {"spriteGetWidth", l_spriteGetWidth}, {"spriteGetHeight", l_spriteGetHeight},
    {"fontLoad", l_fontLoad}, {"fontSelect", l_fontSelect}, {"fontPrint", l_fontPrint},
    {"fontToSprite", l_fontToSprite}, {"fontQuality", l_noop},
    {"soundLoad", l_soundLoad}, {"soundPlay", l_soundPlay},
    {"debugPrint", l_debugPrint}, {"singeRandomize", l_singeRandomize}, {"singeVersion", l_singeVersion},
    {"dofile", l_dofile}, {"print", l_print}, {"_drawing_off", l_drawing_off},
    {NULL, NULL}
};

/* ============================================================================================
 * Main loop
 * ==========================================================================================*/
/* Error handler for callbacks: logs where in the scripts the error happened, innermost call
 * first (a message such as "attempt to call a nil value" names no function). */
static int err_where(lua_State *l)
{
    lua_Debug ar;
    for (int lvl = 0, n = 0; n < 6 && lua_getstack(l, lvl, &ar); lvl++) {
        if (!lua_getinfo(l, "Sln", &ar) || ar.currentline <= 0) continue;
        const char *src = ar.short_src, *slash = strrchr(src, '/');
        logf_("  at %s:%d %s", slash ? slash + 1 : src, ar.currentline, ar.name ? ar.name : "");
        n++;
    }
    return 1;   /* the message, unchanged */
}

/* Profiler, sampled from the same hook: which script function was running, by source and
 * the line it is defined at. Every 5 s the busiest are logged ("prof:"), then the counts reset.
 * Finds the Lua work behind long updates on hardware, where the harness is too fast to show it. */
#define PROF_N 48
static struct { const char *src; int line; uint32_t n; } prof[PROF_N];
static uint32_t prof_t, prof_total;
static void prof_sample(lua_State *l)
{
    lua_Debug d;
    if (!lua_getstack(l, 0, &d) || !lua_getinfo(l, "S", &d)) return;
    prof_total++;
    int i, free_i = -1;
    for (i = 0; i < PROF_N; i++) {
        if (prof[i].n && prof[i].line == d.linedefined && prof[i].src == d.source) { prof[i].n++; break; }
        if (!prof[i].n && free_i < 0) free_i = i;
    }
    if (i == PROF_N && free_i >= 0) { prof[free_i].src = d.source; prof[free_i].line = d.linedefined; prof[free_i].n = 1; }
    uint32_t now = H->millis();
    if (now - prof_t < 5000u) return;
    prof_t = now;
    for (int k = 0; k < 4; k++) {            /* the four busiest, then forget */
        int b = -1;
        for (i = 0; i < PROF_N; i++) if (prof[i].n && (b < 0 || prof[i].n > prof[b].n)) b = i;
        if (b < 0) break;
        const char *s = prof[b].src, *sl = strrchr(s, '/');
        logf_("prof: %s:%d %lu%% of %lu", sl ? sl + 1 : s, prof[b].line,
              (unsigned long)(prof[b].n * 100u / (prof_total ? prof_total : 1)), (unsigned long)prof_total);
        prof[b].n = 0;
    }
    memset(prof, 0, sizeof prof);
    prof_total = 0;
}
static void pump_hook(lua_State *l, lua_Debug *ar) { (void)ar; H->pump(); prof_sample(l); }

static int call_cb(const char *fn, int nargs, int *result)
{
    /* the function and its arguments are already pushed: fn below them */
    int base = lua_gettop(L) - nargs;          /* the function's slot */
    lua_pushcfunction(L, err_where);
    lua_insert(L, base);                       /* handler below the function */
    if (lua_pcall(L, nargs, 1, base)) {
        logf_("singe: error in %s: %s", fn, lua_tostring(L, -1));
        lua_pop(L, 2);                         /* message, handler */
        return -1;
    }
    if (result) *result = lua_isnumber(L, -1) ? (int)lua_tonumber(L, -1) : 1;
    lua_pop(L, 2);                             /* result, handler */
    return 0;
}
/* _karis_step, already pushed: true when another update should follow at once */
static int call_step(int *again)
{
    if (lua_pcall(L, 0, 1, 0)) {
        logf_("singe: error in _karis_step: %s", lua_tostring(L, -1));
        lua_pop(L, 1);
        return -1;
    }
    *again = lua_toboolean(L, -1);
    lua_pop(L, 1);
    return 0;
}
static int has_fn(const char *fn)
{
    lua_getglobal(L, fn);
    if (lua_isfunction(L, -1)) return 1;
    lua_pop(L, 1);
    return 0;
}

void singe_main(const struct singe_hal *hal)
{
    H = hal;
    if (hal->version != SINGE_HAL_VERSION) { hal->log("singe: HAL version mismatch"); return; }
    heap_init(hal->heap, hal->heap_size);

    manifest_load();
    uint32_t n;
    uint8_t *p = load_member("singe/pal.bin", &n);
    if (p && n >= 768) memcpy(pal, p, 768);
    if (p) h_free(p);
    H->set_palette(pal);

    ovl = H->overlay_back();
    memset(ovl, 0, OVW * OVH);
    ovl_front = NULL;

    L = lua_newstate(lua_alloc, NULL);
    /* Feed the audio every 4000 Lua instructions (~0.1 ms of script): a long update would
     * otherwise drain the 81 ms audio FIFO and leave the voice trailing the picture. */
    if (L && H->pump) lua_sethook(L, pump_hook, LUA_MASKCOUNT, 4000);
    if (!L) { H->log("singe: cannot create the Lua state"); return; }
    lua_pushcfunction(L, luaopen_base);   lua_call(L, 0, 0);
    lua_pushcfunction(L, luaopen_table);  lua_call(L, 0, 0);
    lua_pushcfunction(L, luaopen_string); lua_call(L, 0, 0);
    lua_pushcfunction(L, luaopen_math);   lua_call(L, 0, 0);
    for (const luaL_Reg *r = api; r->name; r++) lua_register(L, r->name, r->func);
    static const luaL_Reg oslib[] = {{"clock", l_osclock}, {"time", l_ostime}, {NULL, NULL}};
    static const luaL_Reg iolib[] = {{"input", l_ioinput}, {"output", l_iooutput}, {"read", l_ioread},
                                     {"write", l_iowrite}, {"close", l_ioclose}, {NULL, NULL}};
    luaL_register(L, "os", oslib);
    luaL_register(L, "io", iolib);
    open_random(L);
    /* Collect continuously (pause 100%; Lua's default is 200%), so the
     * games that re-render text sprites every frame stay inside the fixed heap. */
    lua_gc(L, LUA_GCSETPAUSE, 100);
    lua_pop(L, 2);
    lua_pushnil(L); lua_setglobal(L, "loadfile");
    lua_pushnil(L); lua_setglobal(L, "require");

    save_init();
    logf_("singe: running %s (%d manifest entries)", entry_script, nmap);
    lua_pushcfunction(L, l_dofile);
    lua_pushstring(L, entry_script);
    if (lua_pcall(L, 1, 0, 0)) {
        logf_("singe: error loading %s: %s", entry_script, lua_tostring(L, -1));
        return;
    }
    /* HOLD moves of the Karis framework (main.singe): once the hold is long enough the prompt goes away and the
     * chime plays, but RELEASE appears ~7 frames later, and a button already up on its first frame
     * was a death: letting go when the game says "done" killed the player. Up is what RELEASE asks
     * for, so it no longer fails. And the hold had to cover all but 13 frames of the move, 0.4 s to
     * notice a new kind of prompt; half the move's length is enough now. */
    static const char karis_hold[] =
        "if checkHold and checkLet and drawLetters and inputFrmEnd then "
        "local hold, let = checkHold, checkLet "
        "checkHold = function(p, c) local m = move[currentMove] "
        "if m and lenCounter then local h = math.floor((m[inputFrmEnd] - m[inputFrmStart]) / 2) "
        "if lenCounter > h then lenCounter = h end end "
        "return hold(p, c) end "
        "checkLet = function(p, c) local r = let(p, c) "
        "if r == MOVEFAIL and p == NOMOVE then return MOVEPENDING end return r end "
        "end";
    if (luaL_loadbuffer(L, karis_hold, sizeof karis_hold - 1, "karis_hold") || lua_pcall(L, 0, 0, 0)) {
        logf_("singe: %s", lua_tostring(L, -1));
        lua_pop(L, 1);
    }
    /* The same framework (hscore.singe) works out the place and colour of every letter of its name
     * entry and rankings in Lua: 14 ms per update. In catch-up nothing of it is shown, yet the
     * work alone nearly filled a frame, so the engine fell further behind: one update per second,
     * stuttering music and no time to pick a letter. These functions only draw: leave them out then. */
    static const char skip_draw[] =
        "if drawLetters and drawHS and joyDelayDue then "
        "for _, n in ipairs{'drawLetters','drawHSAll','drawHS','drawHSLB','drawHSS','drawPercent',"
        "'drawTrophy','drawTrophyLB','drawLives','drawSpriteNumber'} do "
        "local f, off = _G[n], _drawing_off "
        "if type(f) == 'function' then _G[n] = function(...) if off() then return end return f(...) end end "
        "end end";
    if (luaL_loadbuffer(L, skip_draw, sizeof skip_draw - 1, "skip_draw") || lua_pcall(L, 0, 0, 0)) {
        logf_("singe: %s", lua_tostring(L, -1));
        lua_pop(L, 1);
    }
    /* The same framework ends a scene in steps, one per update (last input frame, end of the move,
     * end of the scene, set up the next one), 5 to 7 film frames in all. Films made for it go
     * black one to three frames after the scene's last frame, so the jump started on a black
     * picture, and the player holds that picture until the next scene is there: 0.2 to 0.3 s of
     * black after every decision (Brain Dead 13). Two changes: scenes and death clips end five
     * script frames earlier, and _karis_step tells the main loop to run the steps at once. */
    static const char karis_cut[] =
        "if setupFramesMoves and setupDeathClip and lvlEnd and lvlSetup and moveFrmEnd then "
        "local frames, death = setupFramesMoves, setupDeathClip "
        "setupFramesMoves = function(...) local m = move[totalMoves] "
        "if sceneEnd and sceneStart and sceneEnd - sceneStart > 20 and m and m[2] and m[1] and m[2] - m[1] > 10 then "
        "sceneEnd = sceneEnd - 5 if m[2] >= sceneEnd then m[2] = sceneEnd - 1 end end "
        "return frames(...) end "
        "setupDeathClip = function(...) local r = death(...) "
        "if lvlState == lvlPlayDeath and iFrameEnd and iFrameEnd - iFrameStart > 10 then iFrameEnd = iFrameEnd - 5 end "
        "return r end "
        "local last "
        "_karis_step = function() local s, was = lvlState, last last = s "
        "if currentLevel == nil or currentLevel >= 100 then return false end "
        "return s == lvlEnd or s == lvlSetup or s == branch12 or (s == lvlPlayRest and was == lvlRunning) end "
        "end";
    if (luaL_loadbuffer(L, karis_cut, sizeof karis_cut - 1, "karis_cut") || lua_pcall(L, 0, 0, 0)) {
        logf_("singe: %s", lua_tostring(L, -1));
        lua_pop(L, 1);
    }
    /* Its option screens print in the game's own, often ornamental, font at 6 to 8 pixels: not
     * readable on a CRT. Use the framework's plain font there, and for the small texts over the
     * film (FREE PLAY, INSERT COIN, SKIP, SCENE, the death count and the numbers), which also
     * sat 3 pixels from the edge of the picture: 12 now. The rankings keep the game's font, their
     * lines are too long for the wider one. */
    static const char karis_font[] =
        "if getFont and getRes and theMiddle and doServiceMenu and doServiceMenuG and doServiceMenuP then "
        "local orig, plain, small, res = getFont, false, false, getRes "
        "local function pf() local ok, f = pcall(fontLoad, 'fontul.ttf', 8) return ok and f or nil end "
        "getFont = function() orig() if (plain or small) and dip_Res == 0 then "
        "local f = pf() if f then fontGame = f if plain then fontLCD = f end end end end "
        "getRes = function(...) small = true res(...) small = false "
        "if dip_Res == 0 and OVLH == 240 then "
        "if CoinPos ~= 1 then ycoinpos = OVLH - TEXTH - 12 end "
        "if yscopos and yscopos < 12 then yscopos = 12 elseif yscopos then yscopos = OVLH - NUMH - 12 end "
        "if ylvlpos and ylvlpos < 12 then ylvlpos = 12 elseif ylvlpos then ylvlpos = OVLH - RENDH - 12 end end "
        "getFont() theMiddle() fontSelect(fontGame) end "
        "local skip = drawSkip "
        "if skip then drawSkip = function(...) local h = LINEH if dip_Res == 0 then LINEH = 12 end skip(...) LINEH = h end end "
        "for _, n in ipairs{'drawScore','drawLvl'} do local f = _G[n] if f then _G[n] = function(...) "
        "local g, w = fontGame, LINEW if dip_Res == 0 then fontGame = pf() or g LINEW = 12 end "
        "f(...) fontGame = g LINEW = w end end end "
        "local function set(on) if plain ~= on then plain = on getFont() theMiddle() fontSelect(fontGame) end end "
        "for _, n in ipairs{'doServiceMenu','doServiceMenuG','doServiceMenuP'} do local f = _G[n] "
        "_G[n] = function(...) set(true) local lvl = currentLevel local r = f(...) "
        "if currentLevel ~= lvl and currentLevel ~= levelService and currentLevel ~= levelGraphic "
        "and currentLevel ~= levelPerf then set(false) end return r end end "
        "end";
    if (luaL_loadbuffer(L, karis_font, sizeof karis_font - 1, "karis_font") || lua_pcall(L, 0, 0, 0)) {
        logf_("singe: %s", lua_tostring(L, -1));
        lua_pop(L, 1);
    }
    logf_("singe: loaded; heap %lu KB in use", (unsigned long)(heap_used >> 10));

    uint32_t prev_buttons = 0, last_cmds = 0;
    int16_t mx = 0, my = 0, pmx = -1, pmy = -1;
    int32_t last_frame = -1;
    uint32_t still_passes = 0;
    /* The collector does its work in a per-pass slice (below), not inside the updates: with
     * pause 100 it ran continuously during every update, catch-up included, walking the big
     * hitbox tables, and that (not the script's instructions, which a profile showed at ~1%
     * of the CPU) made each Mad Dog Bank update ~20 ms. */
    lua_gc(L, LUA_GCSTOP, 0);
    uint32_t gc_ms_logged = 0;
    for (;;) {
        H->wait_frame();
        /* Catch up: one update for each frame the playing disc moved past since the last one.
         * Runs before input is delivered, so shots are tested against the newest frame,
         * the picture the player is aiming at. */
        int32_t f = (int32_t)H->disc_frame();
        uint32_t t_pass = H->millis(), n_caught = 0;
        /* Up to CATCHUP_MAX frames: a single update can stall for a third of a second on
         * hardware (10 frames seen in Mad Dog's tutorial), and a frame skipped then is a
         * missed exact-frame test. Longer gaps are logged, not caught up. */
        /* Playing with no new command, the frame should only move forward. Log it going back,
         * or standing still for half a second: an exact-frame test can never fire then. */
        if (!disc_paused_flag && disc_cmds == last_cmds && last_frame >= 0 && f < last_frame)
            logf_("singe: disc went back %ld frames while playing (%ld -> %ld)",
                  (long)(last_frame - f), (long)last_frame, (long)f);
        if (!disc_paused_flag && disc_cmds == last_cmds && last_frame >= 0 && f == last_frame) {
            if (++still_passes == 30)
                logf_("singe: disc frame stuck at %ld for 30 updates while playing", (long)f);
        } else {
            still_passes = 0;
        }
        if (!disc_paused_flag && disc_cmds == last_cmds && last_frame >= 0 && f > last_frame + 8)
            logf_("singe: disc moved %ld frames in one update (%ld -> %ld)",
                  (long)(f - last_frame), (long)last_frame, (long)f);
        if (!disc_paused_flag && disc_cmds == last_cmds && last_frame >= 0 &&
            f > last_frame + 1 && f - last_frame <= CATCHUP_MAX) {
            /* has_fn() pushes the function and call_cb() consumes it, so look it up once PER
             * call. Pushed once for the whole loop, a catch-up of two or more frames called
             * whatever was below it on the Lua stack and unbalanced it until the stack ran
             * into the next heap block ("attempt to call a nil value", hardware only: the PC
             * harness never falls behind the disc). */
            for (int32_t g = last_frame + 1; g < f && disc_cmds == last_cmds && has_fn("onOverlayUpdate"); g++) {
                frame_override = g;
                override_cmds = disc_cmds;
                ovl_fresh = 0;
                int dummy = 1;
                drawing_off = 1;
                if (call_cb("onOverlayUpdate", 0, &dummy)) return;
                drawing_off = 0;
                n_caught++;
            }
            caught_up += (uint32_t)(f - last_frame - 1);
            /* A catch-up update that jumped the disc: f is from before the jump. Passing it on made
             * the script see the old picture number once more (Ninja Hayate: clip end 39575 after
             * the jump back to 2022, far past the first move, so every retry was an instant death). */
            if (disc_cmds != last_cmds) f = (int32_t)H->disc_frame();
        }
        /* The rest of this pass (input and the update) sees frame f, and the next pass catches
         * up from f + 1. discGetFrame used to read the counter live here and last_frame was read
         * again after the update, so a disc tick during the script's work (up to ~30 ms) made
         * the script see one frame and the next catch-up start one past the frame after it: that
         * frame was never offered, and an exact-frame test on it never fired (Mad Dog: the disc ran
         * to the clip's end after a bottle or a bank move). A disc command during the pass switches
         * discGetFrame back to live, so a script that searches and then reads gets the new frame. */
        frame_override = f;
        override_cmds = disc_cmds;
        uint32_t b = H->buttons(), changed = b ^ prev_buttons;
        prev_buttons = b;
        for (int i = 0; changed && i < SINGE_SW_COUNT; i++) {
            if (!(changed & (1u << i))) continue;
            changed &= ~(1u << i);
            const char *fn = (b & (1u << i)) ? "onInputPressed" : "onInputReleased";
            if (has_fn(fn)) { lua_pushnumber(L, (lua_Number)i); if (call_cb(fn, 1, NULL)) return; }
        }
        H->mouse(&mx, &my);
        if ((mx != pmx || my != pmy) && has_fn("onMouseMoved")) {
            lua_pushnumber(L, mx); lua_pushnumber(L, my);
            lua_pushnumber(L, pmx < 0 ? 0 : mx - pmx); lua_pushnumber(L, pmy < 0 ? 0 : my - pmy);
            if (call_cb("onMouseMoved", 4, NULL)) return;
        }
        pmx = mx; pmy = my;
        ovl_fresh = 0;
        int updated = 1;
        uint32_t t_upd = H->millis();
        if (has_fn("onOverlayUpdate") && call_cb("onOverlayUpdate", 0, &updated)) return;
        /* Karis framework between two scenes (karis_cut above): the remaining steps to the jump
         * now, not one per film frame. Only the first update's drawing is kept. */
        for (int n = 0; n < 8 && !disc_paused_flag && disc_cmds == override_cmds && has_fn("_karis_step"); n++) {
            int again = 0, dummy = 1;
            if (call_step(&again)) return;
            if (!again || !has_fn("onOverlayUpdate")) break;
            drawing_off = 1;
            if (call_cb("onOverlayUpdate", 0, &dummy)) return;
            drawing_off = 0;
        }
        frame_override = -1;
        /* Garbage collection: a ~4 ms slice per pass, in small steps. If memory still runs high
         * (engine heap past 8 MB of the 10 MB), collect fully at once and say so. */
        uint32_t t_gc = H->millis();
        if (heap_used > (8u << 20)) {
            lua_gc(L, LUA_GCCOLLECT, 0);
            logf_("singe: heap past 8 MB, full collection took %lu ms (%lu KB in use now)",
                  (unsigned long)(H->millis() - t_gc), (unsigned long)(heap_used >> 10));
        } else {
            while (H->millis() - t_gc < 4u)
                if (lua_gc(L, LUA_GCSTEP, 16)) break;   /* 1: a cycle just finished */
        }
        gc_ms_logged = H->millis() - t_gc;
        {   /* a pass over 100 ms, at most once a second: where its time went */
            static uint32_t slow_logged;
            uint32_t now = H->millis();
            if (now - t_pass > 100u && now - slow_logged > 1000u) {
                slow_logged = now;
                logf_("singe: slow pass %lu ms: %lu catch-up updates in %lu ms, update %lu ms, gc %lu ms, lua %d KB",
                      (unsigned long)(now - t_pass), (unsigned long)n_caught, (unsigned long)(t_upd - t_pass),
                      (unsigned long)(t_gc - t_upd), (unsigned long)gc_ms_logged, lua_gc(L, LUA_GCCOUNT, 0));
            }
        }
        last_frame = (disc_cmds == override_cmds) ? f : (int32_t)H->disc_frame();
        last_cmds = disc_cmds;
        if (updated && ovl_fresh) {
            H->overlay_flip();
            ovl_front = ovl;
            ovl = H->overlay_back();
        }
    }
}

/* Heap statistics for the host harness. */
void singe_heap_stats(uint32_t *used, uint32_t *peak) { *used = heap_used; *peak = heap_peak; }
uint32_t singe_caught_up(void) { return caught_up; }

/*
 * ldchd.cpp — Native Main_MiSTer CHD v5 ('avhu') -> FPGA DDR3 Feeder
 *
 * Runs as a background pthread inside MiSTer_LD ONLY while a LaserdiscGames /
 * LaserdiscGamesCHD core is active (triggered via [LaserdiscGames] main=MiSTer_LD
 * in MiSTer.ini). No user-startup.sh daemon, no Main poll-loop stalls, and
 * exits cleanly via O_CLOEXEC when Main restarts for another core.
 */

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "../../file_io.h"
#include "../../shmem.h"
#include "../../user_io.h"
#include "../arcade/mra_loader.h"
#include "ldchd.h"

static_assert(sizeof(off_t) == 8, "off_t must be 64-bit for >2 GiB CHD files");

#define DDR3_PHYS_BASE  0x38000000UL
#define DDR3_MAP_SIZE   (70UL * 1024UL * 1024UL) /* 0x3800_0000 .. 0x3C60_0000 */
#define MBX_TX_OFF      0x000000UL               /* FPGA -> Linux (40 bytes) */
#define MBX_RX_OFF      0x000040UL               /* Linux -> FPGA (32 bytes) */
#define SLOT_BASE_OFF   0x100000UL               /* 128 x 512 KB slots (64 MB) */
#define SLOT_STRIDE     0x080000UL               /* 512 KB per slot (fits PAL 720x312) */
#define SLOT_PCM_OFF    0x000040UL               /* +64 B: up to 4096 B stereo PCM */
#define SLOT_VID_OFF    0x001040UL               /* +4160 B: compressed avhu video */
#define SLOT_MAX_VID    (SLOT_STRIDE - SLOT_VID_OFF)
#define AVLD_TBL_OFF    0x4500000UL              /* 0x3C50_0000: full-disc AVLD table (512 KB) */
#define AVLD_TBL_MAX    131072U
#define PIC2FLD_OFF     0x4580000UL              /* 0x3C58_0000: pic->field LUT (256 KB) */
#define PIC2FLD_MAX     65536U
#define NUM_SLOTS       128

#define MAGIC_CHD1      0x43484431U
#define MAGIC_HOST      0x484F5354U
#define MAGIC_SLOT      0x534C4F54U

#define LDCHD_LOG_PATH    "/tmp/ldchd.log"
#define LDCHD_REQLOG_PATH "/tmp/ldchd_req.log"
#define LDCHD_EVLOG_PATH  "/tmp/ldchd_events.log"
#define LDCHD_SLOW_US     80000ULL               /* log single hunk pread > 80 ms */

/* ---- Big-endian helpers ---- */
static inline uint16_t be16(const uint8_t *p) {
    return ((uint16_t)p[0] << 8) | p[1];
}
static inline uint32_t be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | p[3];
}
static inline uint64_t be48(const uint8_t *p) {
    return ((uint64_t)be16(p) << 32) | be32(p + 2);
}
static inline uint64_t be64(const uint8_t *p) {
    return ((uint64_t)be32(p) << 32) | be32(p + 4);
}

static uint64_t now_us() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000ULL);
}

static FILE *g_log = nullptr;
static void ldlog(const char *fmt, ...) {
    if (!g_log) {
        g_log = fopen(LDCHD_LOG_PATH, "ae");
        if (g_log) setvbuf(g_log, nullptr, _IOLBF, 0);
    }
    char stamp[32];
    time_t t = time(nullptr);
    struct tm tmb;
    localtime_r(&t, &tmb);
    strftime(stamp, sizeof(stamp), "%H:%M:%S", &tmb);

    va_list ap;
    if (g_log) {
        fprintf(g_log, "%s [ldchd] ", stamp);
        va_start(ap, fmt);
        vfprintf(g_log, fmt, ap);
        va_end(ap);
        fputc('\n', g_log);
    }
    printf("[ldchd] ");
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    putchar('\n');
}

/* ---- BitReader (MSB-first) ---- */
struct BitReader {
    const uint8_t *data;
    size_t         len;
    size_t         pos;
    uint64_t       buf;
    int            bits;
};

static inline void br_init(BitReader *br, const uint8_t *data, size_t len) {
    br->data = data;
    br->len  = len;
    br->pos  = 0;
    br->buf  = 0;
    br->bits = 0;
}

static inline void br_refill(BitReader *br, int need) {
    while (br->bits < need) {
        uint8_t b = (br->pos < br->len) ? br->data[br->pos++] : 0;
        br->buf = (br->buf << 8) | b;
        br->bits += 8;
    }
}

static inline uint32_t br_read(BitReader *br, int n) {
    if (n == 0) return 0;
    if (br->bits < n) br_refill(br, n);
    br->bits -= n;
    return (uint32_t)((br->buf >> br->bits) & ((1ULL << n) - 1ULL));
}

static inline int32_t br_read_signed(BitReader *br, int n) {
    uint32_t v = br_read(br, n);
    if (n > 0 && (v & (1U << (n - 1))))
        v |= ~((1U << n) - 1U);
    return (int32_t)v;
}

static inline uint32_t br_peek(BitReader *br, int n) {
    if (br->bits < n) br_refill(br, n);
    return (uint32_t)((br->buf >> (br->bits - n)) & ((1ULL << n) - 1ULL));
}

static inline void br_remove(BitReader *br, int n) {
    br->bits -= n;
}

static inline uint32_t br_read_unary_zero(BitReader *br) {
    uint32_t q = 0;
    for (;;) {
        if (br->bits == 0) br_refill(br, 8);
        br->bits--;
        if ((br->buf >> br->bits) & 1ULL) return q;
        q++;
    }
}

/* ---- MAME canonical Huffman (longest-first) for CHD v5 hunk map ---- */
struct MapHuff {
    int      numcodes;
    int      maxbits;
    uint8_t  lengths[32];
    uint16_t lookup[256];
};

static int map_huff_import_rle(MapHuff *h, BitReader *br) {
    memset(h->lengths, 0, sizeof(h->lengths));
    int curnode = 0;
    while (curnode < h->numcodes) {
        uint32_t nb = br_read(br, 4);
        if (nb != 1) {
            h->lengths[curnode++] = (uint8_t)nb;
        } else {
            nb = br_read(br, 4);
            if (nb == 1) {
                h->lengths[curnode++] = 1;
            } else {
                uint32_t rc = br_read(br, 4) + 3;
                for (uint32_t i = 0; i < rc && curnode < h->numcodes; i++)
                    h->lengths[curnode++] = (uint8_t)nb;
            }
        }
    }
    uint32_t curstart = 0;
    uint32_t size = 1U << h->maxbits;
    for (int bl = h->maxbits; bl >= 1; bl--) {
        uint32_t step = 1U << (h->maxbits - bl);
        for (int s = 0; s < h->numcodes; s++) {
            if (h->lengths[s] == bl) {
                uint16_t entry = (uint16_t)((s << 5) | bl);
                for (uint32_t k = 0; k < step; k++)
                    h->lookup[curstart + k] = entry;
                curstart += step;
            }
        }
    }
    return (curstart == size || curstart == 0) ? 0 : -1;
}

static inline int map_huff_dec(const MapHuff *h, BitReader *br) {
    uint16_t e = h->lookup[br_peek(br, h->maxbits)];
    br_remove(br, e & 31);
    return e >> 5;
}

/* ---- Mono 16-bit FLAC frame decoder (matches MAME avhu audio) ---- */
static int decode_flac_mono(const uint8_t *data, size_t len, int16_t *out, int expected_samps) {
    BitReader br;
    br_init(&br, data, len);

    uint32_t sync = br_read(&br, 16);
    if ((sync & 0xFFFEU) != 0xFFF8U) return -1;

    uint32_t bs_code = br_read(&br, 4);
    uint32_t sr_code = br_read(&br, 4);
    (void)br_read(&br, 4); /* ch_asgn */
    (void)br_read(&br, 3); /* ss_code */
    (void)br_read(&br, 1); /* reserved */

    uint32_t first = br_read(&br, 8);
    if (first & 0x80U) {
        int extra = 0;
        uint32_t m = 0x40U;
        while (first & m) { extra++; m >>= 1; }
        for (int i = 0; i < extra; i++) (void)br_read(&br, 8);
    }

    int blocksize = expected_samps;
    if (bs_code == 6) blocksize = (int)br_read(&br, 8) + 1;
    else if (bs_code == 7) blocksize = (int)br_read(&br, 16) + 1;

    if (sr_code == 12) (void)br_read(&br, 8);
    else if (sr_code == 13 || sr_code == 14) (void)br_read(&br, 16);

    (void)br_read(&br, 8); /* CRC-8 */

    (void)br_read(&br, 1); /* zero pad */
    uint32_t sf_type = br_read(&br, 6);
    uint32_t wasted = 0;
    if (br_read(&br, 1)) {
        wasted = br_read_unary_zero(&br) + 1;
    }
    int bps = 16 - (int)wasted;

    int32_t s[1024];
    if (blocksize > 1024) return -2;

    if (sf_type == 0) {
        int32_t v = br_read_signed(&br, bps);
        for (int i = 0; i < blocksize; i++) s[i] = v;
    } else if (sf_type == 1) {
        for (int i = 0; i < blocksize; i++) s[i] = br_read_signed(&br, bps);
    } else if ((sf_type >= 8 && sf_type <= 12) || (sf_type >= 32 && sf_type <= 63)) {
        int is_lpc = (sf_type >= 32);
        int order  = is_lpc ? (int)(sf_type - 31) : (int)(sf_type - 8);
        int32_t coefs[32];
        int qlp_shift = 0;

        for (int i = 0; i < order; i++)
            s[i] = br_read_signed(&br, bps);

        if (is_lpc) {
            int qlp_prec = (int)br_read(&br, 4) + 1;
            qlp_shift = br_read_signed(&br, 5);
            for (int i = 0; i < order; i++)
                coefs[i] = br_read_signed(&br, qlp_prec);
        }

        uint32_t r_method = br_read(&br, 2);
        int pbits = (r_method == 0) ? 4 : 5;
        uint32_t esc = (r_method == 0) ? 15U : 31U;
        uint32_t porder = br_read(&br, 4);
        int nparts = 1 << porder;
        int idx = order;
        for (int p = 0; p < nparts; p++) {
            int nsamp = (blocksize >> porder) - ((p == 0) ? order : 0);
            uint32_t rparam = br_read(&br, pbits);
            if (rparam == esc) {
                int rbps = (int)br_read(&br, 5);
                for (int k = 0; k < nsamp; k++)
                    s[idx++] = rbps ? br_read_signed(&br, rbps) : 0;
            } else {
                for (int k = 0; k < nsamp; k++) {
                    uint32_t q = br_read_unary_zero(&br);
                    uint32_t r = rparam ? br_read(&br, (int)rparam) : 0;
                    uint32_t u = (q << rparam) | r;
                    int32_t res = (u & 1U) ? -(int32_t)((u >> 1) + 1U) : (int32_t)(u >> 1);
                    s[idx++] = res;
                }
            }
        }

        if (!is_lpc) {
            if (order == 1) {
                for (int i = 1; i < blocksize; i++) s[i] += s[i - 1];
            } else if (order == 2) {
                for (int i = 2; i < blocksize; i++) s[i] += 2 * s[i - 1] - s[i - 2];
            } else if (order == 3) {
                for (int i = 3; i < blocksize; i++) s[i] += 3 * s[i - 1] - 3 * s[i - 2] + s[i - 3];
            } else if (order == 4) {
                for (int i = 4; i < blocksize; i++) s[i] += 4 * s[i - 1] - 6 * s[i - 2] + 4 * s[i - 3] - s[i - 4];
            }
        } else {
            for (int i = order; i < blocksize; i++) {
                int64_t sum = 0;
                for (int j = 0; j < order; j++)
                    sum += (int64_t)coefs[j] * (int64_t)s[i - j - 1];
                s[i] += (int32_t)(sum >> qlp_shift);
            }
        }
    } else {
        return -3;
    }

    int nout = (blocksize < expected_samps) ? blocksize : expected_samps;
    for (int i = 0; i < nout; i++)
        out[i] = (int16_t)(s[i] << wasted);
    for (int i = nout; i < expected_samps; i++)
        out[i] = 0;
    return 0;
}

/* ---- CHD v5 file representation ---- */
struct HunkEntry {
    uint64_t off;
    uint32_t len;
    uint8_t  comp;
};

struct ChdCtx {
    int        fd;
    uint32_t   total_hunks;
    uint32_t   hunk_bytes;
    uint32_t   width;
    uint32_t   height;
    uint32_t   fps_x100;
    uint32_t   samplerate;
    uint8_t    pal_mode;
    uint8_t    native_sr;
    HunkEntry *map;
    uint8_t   *avld;
    uint32_t   avld_count;
};

static void chd_close(ChdCtx *c) {
    if (c->fd >= 0) close(c->fd);
    c->fd = -1;
    free(c->map);  c->map = nullptr;
    free(c->avld); c->avld = nullptr;
}

static int chd_open(ChdCtx *c, const char *path) {
    memset(c, 0, sizeof(*c));
    c->fd = open(path, O_RDONLY | O_CLOEXEC);
    if (c->fd < 0) {
        ldlog("open failed '%s': %s", path, strerror(errno));
        return -1;
    }

    uint8_t hdr[124];
    if (pread(c->fd, hdr, 124, 0) != 124) {
        ldlog("short chd header '%s'", path);
        chd_close(c);
        return -1;
    }
    if (memcmp(hdr, "MComprHD", 8) != 0 || be32(hdr + 12) != 5) {
        ldlog("unsupported CHD version '%s'", path);
        chd_close(c);
        return -1;
    }
    uint64_t logical_bytes = be64(hdr + 32);
    uint64_t map_offset    = be64(hdr + 40);
    uint64_t meta_offset   = be64(hdr + 48);
    c->hunk_bytes          = be32(hdr + 56);
    c->total_hunks         = (uint32_t)((logical_bytes + c->hunk_bytes - 1) / c->hunk_bytes);

    uint64_t mo = meta_offset;
    while (mo) {
        uint8_t mhdr[16];
        if (pread(c->fd, mhdr, 16, (off_t)mo) != 16) break;
        uint32_t mlen = be32(mhdr + 4) & 0xFFFFFFU;
        uint64_t mnext = be64(mhdr + 8);
        if (memcmp(mhdr, "AVAV", 4) == 0 && mlen < 256) {
            char buf[256];
            if (pread(c->fd, buf, mlen, (off_t)(mo + 16)) == (ssize_t)mlen) {
                buf[mlen] = '\0';
                char *pw = strstr(buf, "WIDTH:");
                char *ph = strstr(buf, "HEIGHT:");
                char *pf = strstr(buf, "FPS:");
                char *pr = strstr(buf, "SAMPLERATE:");
                if (pw) c->width  = (uint32_t)atoi(pw + 6);
                if (ph) c->height = (uint32_t)atoi(ph + 7);
                if (pf) {
                    double fps = atof(pf + 4);
                    c->fps_x100 = (uint32_t)(fps * 100.0 + 0.5);
                }
                if (pr) c->samplerate = (uint32_t)atoi(pr + 11);
                c->pal_mode = (c->height >= 288U || (c->fps_x100 > 0U && c->fps_x100 <= 5100U)) ? 1U : 0U;
            }
        } else if (memcmp(mhdr, "AVLD", 4) == 0 && mlen >= 16) {
            c->avld = (uint8_t *)malloc(mlen);
            if (c->avld && pread(c->fd, c->avld, mlen, (off_t)(mo + 16)) == (ssize_t)mlen) {
                c->avld_count = mlen / 16U;
            }
        }
        mo = mnext;
    }

    uint8_t mhdr[16];
    if (pread(c->fd, mhdr, 16, (off_t)map_offset) != 16) { chd_close(c); return -1; }
    uint32_t mapbytes  = be32(mhdr + 0);
    uint64_t first_off = be48(mhdr + 4);
    uint8_t  lbits     = mhdr[12];
    uint8_t  hbits     = mhdr[13];
    uint8_t  pbits     = mhdr[14];

    uint8_t *mdata = (uint8_t *)malloc(mapbytes + 16);
    if (!mdata) { chd_close(c); return -1; }
    if (pread(c->fd, mdata, mapbytes, (off_t)(map_offset + 16)) != (ssize_t)mapbytes) {
        free(mdata); chd_close(c); return -1;
    }

    BitReader br;
    br_init(&br, mdata, mapbytes);
    MapHuff mh;
    mh.numcodes = 16;
    mh.maxbits  = 8;
    if (map_huff_import_rle(&mh, &br) != 0) { free(mdata); chd_close(c); return -1; }

    c->map = (HunkEntry *)calloc(c->total_hunks, sizeof(HunkEntry));
    uint8_t *comps = (uint8_t *)malloc(c->total_hunks);
    if (!c->map || !comps) { free(mdata); free(comps); chd_close(c); return -1; }

    int rep = 0, lastc = 0;
    for (uint32_t i = 0; i < c->total_hunks; i++) {
        if (rep > 0) {
            comps[i] = (uint8_t)lastc;
            rep--;
        } else {
            int v = map_huff_dec(&mh, &br);
            if (v == 7) {
                comps[i] = (uint8_t)lastc;
                rep = 2 + map_huff_dec(&mh, &br);
            } else if (v == 8) {
                comps[i] = (uint8_t)lastc;
                int hi = map_huff_dec(&mh, &br);
                int lo = map_huff_dec(&mh, &br);
                rep = 2 + 16 + (hi << 4) + lo;
            } else {
                comps[i] = (uint8_t)(lastc = v);
            }
        }
    }

    uint64_t curoff = first_off;
    uint32_t last_self = 0;
    for (uint32_t i = 0; i < c->total_hunks; i++) {
        uint8_t comp = comps[i];
        c->map[i].comp = comp;
        if (comp <= 3) {
            uint32_t clen = br_read(&br, lbits);
            (void)br_read(&br, 16);
            c->map[i].off = curoff;
            c->map[i].len = clen;
            curoff += clen;
        } else if (comp == 4) {
            (void)br_read(&br, 16);
            c->map[i].off = curoff;
            c->map[i].len = c->hunk_bytes;
            curoff += c->hunk_bytes;
        } else if (comp == 5) {
            uint32_t s = br_read(&br, hbits);
            last_self = s;
            c->map[i].off = s;
            c->map[i].len = 0;
        } else if (comp == 6) {
            (void)br_read(&br, pbits);
            c->map[i].off = 0;
            c->map[i].len = 0;
        } else {
            c->map[i].off = last_self;
            c->map[i].len = 0;
        }
    }
    free(comps);
    free(mdata);
    return 0;
}

static uint8_t g_hunk_buf[768 * 1024];

static inline int16_t interp_cubic(const int16_t *p, uint32_t n, uint32_t i1, float t) {
    uint32_t i0 = (i1 > 0U) ? (i1 - 1U) : 0U;
    uint32_t i2 = (i1 + 1U < n) ? (i1 + 1U) : (n - 1U);
    uint32_t i3 = (i1 + 2U < n) ? (i1 + 2U) : (n - 1U);
    float y0 = (float)p[i0], y1 = (float)p[i1], y2 = (float)p[i2], y3 = (float)p[i3];
    float a = -0.5f * y0 + 1.5f * y1 - 1.5f * y2 + 0.5f * y3;
    float b =         y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
    float c = -0.5f * y0             + 0.5f * y2;
    float v = ((a * t + b) * t + c) * t + y1;
    if (v >  32767.0f) return  32767;
    if (v < -32768.0f) return -32768;
    return (int16_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

static int load_field_to_ddr3(const ChdCtx *c, volatile uint8_t *ddr, uint32_t field_idx,
                              uint64_t *pread_us_out, uint64_t *off_out, uint32_t *len_out) {
    if (field_idx >= c->total_hunks) return -1;
    uint32_t src = field_idx;
    if (c->map[src].comp == 5) src = (uint32_t)c->map[src].off;
    uint32_t clen = c->map[src].len;
    if (clen < 14 || clen > sizeof(g_hunk_buf)) return -1;
    uint64_t foff = c->map[src].off;
    if (off_out) *off_out = foff;
    if (len_out) *len_out = clen;

    uint64_t t0 = now_us();
    ssize_t nr = pread(c->fd, g_hunk_buf, clen, (off_t)foff);
    uint64_t dt = now_us() - t0;
    if (pread_us_out) *pread_us_out = dt;
    if (nr != (ssize_t)clen) return -1;

    uint8_t  metalen = g_hunk_buf[0];
    uint8_t  chans   = g_hunk_buf[1];
    uint16_t samps   = be16(g_hunk_buf + 2);
    uint16_t width   = be16(g_hunk_buf + 4);
    uint16_t height  = be16(g_hunk_buf + 6);
    uint16_t treesz  = be16(g_hunk_buf + 8);

    size_t pos = 10 + 2U * chans + metalen;
    if (pos > clen) return -1;

    int16_t pcm_ch[2][1024];
    int16_t stereo[2048];
    if (samps > 1024) samps = 1024;
    memset(pcm_ch, 0, sizeof(pcm_ch));

    for (int ch = 0; ch < chans && ch < 2; ch++) {
        uint16_t alen = be16(g_hunk_buf + 10 + 2 * ch);
        if (pos + alen > clen) return -1;
        if (treesz == 0xFFFFU) {
            decode_flac_mono(g_hunk_buf + pos, alen, pcm_ch[ch], samps);
        } else if (treesz == 0x0000U) {
            for (int i = 0; i < samps && (size_t)(2 * i + 1) < alen; i++)
                pcm_ch[ch][i] = (int16_t)be16(g_hunk_buf + pos + 2 * i);
        }
        pos += alen;
    }
    for (int ch = 2; ch < chans; ch++) {
        pos += be16(g_hunk_buf + 10 + 2 * ch);
    }
    if (pos > clen) return -1;

    uint32_t vlen = (uint32_t)(clen - pos);
    if (vlen > SLOT_MAX_VID) return -1;

    uint16_t out_samps = samps;
    uint32_t target_sr = c->pal_mode ? 44100U : 44056U;
    /* When FPGA advertises native sample-rate NCO (tx0[5]==1), stream raw PCM untouched (0 ARM CPU).
     * Keep ARM cubic resampler as automatic fallback for older .rbf builds without native SR support. */
    int do_resample = (!c->native_sr && samps > 1U && c->samplerate > 0U &&
                       ((c->samplerate > target_sr + 100U) || (c->samplerate + 100U < target_sr)));
    if (do_resample) {
        uint32_t n_out = (uint32_t)(((uint64_t)samps * (uint64_t)target_sr + (uint64_t)(c->samplerate / 2U)) / (uint64_t)c->samplerate);
        if (n_out < 1U) n_out = 1U;
        if (n_out > 1024U) n_out = 1024U;
        out_samps = (uint16_t)n_out;
        double step = (double)samps / (double)out_samps;
        for (uint16_t i = 0; i < out_samps; i++) {
            double spos = (double)i * step;
            uint32_t i1 = (uint32_t)spos;
            if (i1 >= samps) i1 = samps - 1U;
            float frac = (float)(spos - (double)i1);
            int16_t l = interp_cubic(pcm_ch[0], samps, i1, frac);
            int16_t r = (chans >= 2) ? interp_cubic(pcm_ch[1], samps, i1, frac) : l;
            stereo[2 * i + 0] = l;
            stereo[2 * i + 1] = r;
        }
    } else {
        for (int i = 0; i < samps; i++) {
            stereo[2 * i + 0] = pcm_ch[0][i];
            stereo[2 * i + 1] = (chans >= 2) ? pcm_ch[1][i] : pcm_ch[0][i];
        }
    }

    uint32_t slot = field_idx & (NUM_SLOTS - 1);
    volatile uint8_t *sbase = ddr + SLOT_BASE_OFF + (size_t)slot * SLOT_STRIDE;

    memcpy((void *)(sbase + SLOT_PCM_OFF), stereo, (size_t)out_samps * 4U);
    memcpy((void *)(sbase + SLOT_VID_OFF), g_hunk_buf + pos, vlen);

    volatile uint64_t *sh = (volatile uint64_t *)sbase;
    sh[1] = ((uint64_t)(vlen & 0xFFFFFU)    << 44) |
            ((uint64_t)(out_samps & 0xFFFU) << 32) |
            ((uint64_t)(width & 0x7FFU)     << 21) |
            ((uint64_t)(height & 0x3FFU)    << 11);

    uint64_t av_lo = 0, av_hi = 0;
    if (c->avld && field_idx < c->avld_count) {
        const uint8_t *a = c->avld + (size_t)field_idx * 16U;
        uint32_t l1718 = ((uint32_t)a[13] << 16) | ((uint32_t)a[14] << 8) | a[15];
        uint32_t l18   = ((uint32_t)a[10] << 16) | ((uint32_t)a[11] << 8) | a[12];
        uint32_t l17   = ((uint32_t)a[7]  << 16) | ((uint32_t)a[8]  << 8) | a[9];
        uint32_t l16   = ((uint32_t)a[4]  << 16) | ((uint32_t)a[5]  << 8) | a[6];
        av_lo = ((uint64_t)a[3] << 56) | ((uint64_t)l16 << 32) | l17;
        av_hi = ((uint64_t)l1718 << 40) | ((uint64_t)l18 << 16);
    }
    sh[2] = av_lo;
    sh[3] = av_hi;

    __sync_synchronize();
    sh[0] = ((uint64_t)field_idx << 32) | (uint64_t)MAGIC_SLOT;
    return 0;
}

static int decode_philips_pic(uint32_t l1718) {
    if ((l1718 & 0xF00000U) != 0xF00000U) return -1;
    uint32_t d4 = (l1718 >> 16) & 7U;
    uint32_t d3 = (l1718 >> 12) & 0xFU;
    uint32_t d2 = (l1718 >> 8)  & 0xFU;
    uint32_t d1 = (l1718 >> 4)  & 0xFU;
    uint32_t d0 =  l1718        & 0xFU;
    if (d3 > 9U || d2 > 9U || d1 > 9U || d0 > 9U) return -1;
    return (int)(d4 * 10000U + d3 * 1000U + d2 * 100U + d1 * 10U + d0);
}

static void write_tables_to_ddr3(const ChdCtx *c, volatile uint8_t *ddr, uint8_t game_mod) {
    volatile uint64_t *tbl = (volatile uint64_t *)(ddr + AVLD_TBL_OFF);
    uint32_t n = c->total_hunks;
    if (n > AVLD_TBL_MAX) n = AVLD_TBL_MAX;
    uint32_t words = (n + 1U) >> 1;
    for (uint32_t w = 0; w < words; w++) {
        uint32_t f0 = w * 2U;
        uint32_t f1 = f0 + 1U;
        uint32_t v0 = 0, v1 = 0;
        if (c->avld && f0 < c->avld_count) {
            const uint8_t *a = c->avld + (size_t)f0 * 16U;
            v0 = ((uint32_t)a[3] << 24) | ((uint32_t)a[13] << 16) | ((uint32_t)a[14] << 8) | a[15];
        }
        if (c->avld && f1 < c->avld_count) {
            const uint8_t *a = c->avld + (size_t)f1 * 16U;
            v1 = ((uint32_t)a[3] << 24) | ((uint32_t)a[13] << 16) | ((uint32_t)a[14] << 8) | a[15];
        }
        tbl[w] = ((uint64_t)v1 << 32) | (uint64_t)v0;
    }

    static uint32_t raw_p2f[PIC2FLD_MAX];
    static uint32_t p2f[PIC2FLD_MAX];
    for (uint32_t p = 0; p < PIC2FLD_MAX; p++) raw_p2f[p] = 0xFFFFFFFFU;
    uint32_t max_safe = (c->total_hunks > 3U) ? (c->total_hunks - 3U) : 0U;
    uint32_t mapped = 0;
    if (c->avld && c->avld_count > 0) {
        for (uint32_t f = 0; f < c->avld_count && f < c->total_hunks; f++) {
            const uint8_t *a = c->avld + (size_t)f * 16U;
            uint32_t l1718 = ((uint32_t)a[13] << 16) | ((uint32_t)a[14] << 8) | a[15];
            int pic = decode_philips_pic(l1718);
            if (pic >= 0 && (uint32_t)pic < PIC2FLD_MAX && raw_p2f[pic] == 0xFFFFFFFFU) {
                raw_p2f[pic] = (f <= max_safe) ? f : max_safe;
                mapped++;
            }
        }
    }
    if (mapped > 0) {
        uint32_t first_valid = 0;
        for (uint32_t p = 0; p < PIC2FLD_MAX; p++) {
            if (raw_p2f[p] != 0xFFFFFFFFU) { first_valid = raw_p2f[p]; break; }
        }
        uint32_t last_valid = first_valid;
        for (uint32_t p = 0; p < PIC2FLD_MAX; p++) {
            if (raw_p2f[p] != 0xFFFFFFFFU) last_valid = raw_p2f[p];
            else                           raw_p2f[p] = last_valid;
        }
    } else {
        for (uint32_t p = 0; p < PIC2FLD_MAX; p++) {
            uint32_t f = (p > 0) ? ((p - 1U) * 2U) : 0U;
            raw_p2f[p] = (f <= max_safe) ? f : max_safe;
        }
    }

    if (c->pal_mode && game_mod == 12U) {
        for (uint32_t df = 0; df < PIC2FLD_MAX; df++) {
            uint32_t sf = (uint32_t)(((double)df * 25.0 / 29.970030) + 0.5);
            if (sf >= PIC2FLD_MAX) sf = PIC2FLD_MAX - 1U;
            p2f[df] = raw_p2f[sf];
        }
    } else {
        memcpy(p2f, raw_p2f, sizeof(p2f));
    }

    volatile uint64_t *ptbl = (volatile uint64_t *)(ddr + PIC2FLD_OFF);
    for (uint32_t w = 0; w < PIC2FLD_MAX / 2U; w++) {
        ptbl[w] = ((uint64_t)p2f[w * 2U + 1U] << 32) | (uint64_t)p2f[w * 2U];
    }
    __sync_synchronize();
}

/* ---- CHD path resolution (OSD/MRA mount override, else auto-resolve) ---- */
static const char *g_search_dirs[] = {
    "/media/fat/games/LaserdiscLocal",
    "/media/usb0/games/LaserdiscGames",
    "/media/usb1/games/LaserdiscGames",
    "/media/fat/games/LaserdiscCHD",
    "/media/fat/games/LaserdiscCHD/CHD_Mame",
    "/media/fat/games/LaserdiscCHD/CHD_archive",
    "/media/fat/games/LaserdiscCHD_Fermian",
    "/media/fat/games/LaserdiscCHD_Fermian/CHD_Mame",
    "/media/fat/games/LaserdiscCHD_Fermian/CHD_archive",
    "/media/fat/games/LaserdiscGames",
    "/media/fat/games/LaserdiscGames/Lightgun",
    "/tmp/cifs_mount/LaserdiscGames",
    nullptr
};

static pthread_mutex_t g_mount_mtx = PTHREAD_MUTEX_INITIALIZER;
static char g_mounted_chd[512] = "";
static char g_pending_mra[512] = "";
static char g_pending_old_s0[512] = "";
static char g_pending_chd_check[512] = "";
static volatile int g_active_mod = -1;

#define LDCHD_PENDING_PATH "/tmp/ldchd_pending_chd"

static int file_exists(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

static int detect_chd_game(const char *path, int *out_mod, const char **mra1, const char **mra2, int *out_sub) {
    if (!path || !path[0]) return 0;
    const char *base = strrchr(path, '/');
    base = base ? (base + 1) : path;
    *out_sub = 0;
    *mra1 = nullptr;
    *mra2 = nullptr;

    /* Order matters: check more specific names before shorter substrings! */
    if (strcasestr(base, "dlair2") || strcasestr(base, "time warp") || strcasestr(base, "lair ii") || strcasestr(base, "lair 2")) {
        *out_mod = 4; *mra1 = "CHD Dragon's Lair II - Time Warp (1991).mra"; return 1;
    }
    if (strcasestr(base, "dle21") || strcasestr(base, "dle11") || strcasestr(base, "dlairenh") ||
        (strcasestr(base, "lair") && strcasestr(base, "enh"))) {
        *out_mod = 0; *mra1 = "CHD Dragon's Lair Enhanced v2.1.mra"; *mra2 = "CHD Dragon's Lair Enhanced.mra"; return 1;
    }
    if (strcasestr(base, "dlair") || strcasestr(base, "dl83") || strcasestr(base, "dragon's lair") || strcasestr(base, "dragons lair")) {
        *out_mod = 0; *mra1 = "CHD Dragon's Lair (1983).mra"; return 1;
    }
    if (strcasestr(base, "spaceace") || strcasestr(base, "space ace") || !strncasecmp(base, "sace", 4)) {
        *out_mod = 1; *mra1 = "CHD Space Ace (1983).mra"; return 1;
    }
    if (strcasestr(base, "thayer") || !strcasecmp(base, "tq.chd")) {
        *out_mod = 2; *mra1 = "CHD Thayer's Quest (1984).mra"; return 1;
    }
    if (strcasestr(base, "cliff")) {
        *out_mod = 3; *mra1 = "CHD Cliff Hanger (1983).mra"; return 1;
    }
    if (!strncasecmp(base, "gtg", 3) || strcasestr(base, "goal to go")) {
        *out_mod = 5; *mra1 = "CHD Goal To Go (1983).mra"; return 1;
    }
    if (strcasestr(base, "superdq") || strcasestr(base, "quix") || !strncasecmp(base, "sdq", 3)) {
        *out_mod = 6; *mra1 = "CHD Super Don Quix-ote (1984).mra"; return 1;
    }
    if (strcasestr(base, "mach3") || strcasestr(base, "m.a.c.h")) {
        *out_mod = 7; *mra1 = "CHD M.A.C.H. 3 (1983).mra"; return 1;
    }
    if (strcasestr(base, "cobra")) {
        *out_mod = 8; *mra1 = "CHD Cobra Command (1984).mra"; return 1;
    }
    if (strcasestr(base, "usvsthem") || strcasestr(base, "us vs")) {
        *out_mod = 9; *mra1 = "CHD Us Vs Them (1984).mra"; return 1;
    }
    if (strcasestr(base, "gpworld") || strcasestr(base, "gp world")) {
        *out_mod = 10; *mra1 = "CHD GP World (1984).mra"; return 1;
    }
    if (strcasestr(base, "galaxy")) {
        *out_mod = 11; *out_sub = 1; *mra1 = "CHD Galaxy Ranger (1983).mra"; return 1;
    }
    if (strcasestr(base, "astron")) {
        *out_mod = 11; *out_sub = 0; *mra1 = "CHD Astron Belt (1983).mra"; return 1;
    }
    if (strcasestr(base, "marbella") || strcasestr(base, "marbvice") || strcasestr(base, "mavice")) {
        *out_mod = 12; *mra1 = "CHD Marbella Vice (1994).mra"; return 1;
    }
    if (strcasestr(base, "rblast") || strcasestr(base, "roadblst") || strcasestr(base, "road blaster")) {
        *out_mod = 13; *mra1 = "CHD Road Blaster (1985).mra"; return 1;
    }
    if (strcasestr(base, "badlands") || strcasestr(base, "konblands")) {
        *out_mod = 14; *mra1 = "CHD Badlands (1984).mra"; return 1;
    }
    if (!strncasecmp(base, "esh", 3) || strcasestr(base, "aurunmilla")) {
        *out_mod = 15; *mra1 = "CHD Esh's Aurunmilla (1984).mra"; return 1;
    }
    if (strcasestr(base, "bega")) {
        *out_mod = 16; *mra1 = "CHD Bega's Battle (1983).mra"; return 1;
    }
    if (strcasestr(base, "istellar2") || strcasestr(base, "zangus")) {
        *out_mod = 18; *mra1 = "CHD Inter Stellar - Zangus (1984).mra"; return 1;
    }
    if (strcasestr(base, "istellar") || strcasestr(base, "inter stellar") || strcasestr(base, "interstellar")) {
        *out_mod = 17; *mra1 = "CHD Interstellar (1983).mra"; return 1;
    }
    return 0;
}

static int find_chd_mra(const char *mra1, const char *mra2, char *out, size_t cap) {
    static const char *dirs[] = {
        "/media/fat/_Arcade/_Laserdisc Games",
        "/media/fat/_Arcade",
        nullptr
    };
    const char *names[2] = { mra1, mra2 };
    for (int i = 0; i < 2; i++) {
        if (!names[i]) continue;
        for (int d = 0; dirs[d]; d++) {
            snprintf(out, cap, "%s/%s", dirs[d], names[i]);
            if (file_exists(out)) return 1;
        }
    }
    return 0;
}

static int resolve_chd_for_game(const char *corename, uint8_t game_mod, char *out, size_t cap) {
    /* First check pending cross-game Smart Load Disc handoff */
    FILE *pf = fopen(LDCHD_PENDING_PATH, "re");
    if (pf) {
        int pmod = -1;
        char ppath[512] = "";
        if (fscanf(pf, "%d\t%511[^\r\n]", &pmod, ppath) == 2 && pmod == (int)game_mod && file_exists(ppath)) {
            fclose(pf);
            unlink(LDCHD_PENDING_PATH);
            pthread_mutex_lock(&g_mount_mtx);
            snprintf(g_mounted_chd, sizeof(g_mounted_chd), "%s", ppath);
            pthread_mutex_unlock(&g_mount_mtx);
            snprintf(out, cap, "%s", ppath);
            ldlog("Smart Load Disc: applied pending CHD '%s' for mod=%u", ppath, game_mod);
            return 1;
        }
        fclose(pf);
    }

    pthread_mutex_lock(&g_mount_mtx);
    if (g_mounted_chd[0] && file_exists(g_mounted_chd)) {
        snprintf(out, cap, "%s", g_mounted_chd);
        pthread_mutex_unlock(&g_mount_mtx);
        return 1;
    }
    pthread_mutex_unlock(&g_mount_mtx);

    const char *cands[10];
    int nc = 0;
    char cname_chd[128];
    if (corename && corename[0]) {
        snprintf(cname_chd, sizeof(cname_chd), "%s.chd", corename);
        cands[nc++] = cname_chd;
    }

    if ((corename && strstr(corename, "enh") && strstr(corename, "dl")) ||
        (corename && (strcasecmp(corename, "dlairenh") == 0 || strncasecmp(corename, "dle", 3) == 0))) {
        cands[nc++] = "Dragon's Lair Enhanced.chd";
        cands[nc++] = "dlairenh.chd";
        cands[nc++] = "Dragon's Lair (1983).chd";
        cands[nc++] = "dlair.chd";
        cands[nc++] = "dl83.chd";
        cands[nc++] = "Dragon's Lair.chd";
    } else if (corename && (strcasestr(corename, "vice") || strcasestr(corename, "marb"))) {
        cands[nc++] = "Marbella Vice (1994).chd";
        cands[nc++] = "marbvice.chd";
        cands[nc++] = "mavice.chd";
    } else if ((corename && strncasecmp(corename, "dlair", 5) == 0 && strcasecmp(corename, "dlair2") != 0) ||
               (game_mod == 0 && (!corename || !corename[0]))) {
        cands[nc++] = "dl83.chd";
        cands[nc++] = "Dragon's Lair (1983).chd";
        cands[nc++] = "dlair.chd";
        cands[nc++] = "Dragon's Lair.chd";
        cands[nc++] = "Dragon's Lair Enhanced.chd";
    } else if (game_mod == 1 || (corename && (strncasecmp(corename, "sace", 4) == 0 || strncasecmp(corename, "spaceace", 8) == 0))) {
        cands[nc++] = "Space Ace (1983).chd";
        cands[nc++] = "spaceace.chd";
        cands[nc++] = "sace.chd";
    } else if (game_mod == 2) {
        cands[nc++] = "thayers.chd";
        cands[nc++] = "tq.chd";
    } else if (game_mod == 3) {
        cands[nc++] = "cliffhgr.chd";
        cands[nc++] = "cliff.chd";
    } else if (game_mod == 4) {
        cands[nc++] = "dlair2.chd";
    } else if (game_mod == 5) {
        cands[nc++] = "gtg.chd";
    } else if (game_mod == 6) {
        cands[nc++] = "Super Don Quix-ote (1984).chd";
        cands[nc++] = "superdq.chd";
        cands[nc++] = "sdq.chd";
    } else if (game_mod == 7) {
        cands[nc++] = "mach3.chd";
    } else if (game_mod == 8) {
        cands[nc++] = "cobram3.chd";
        cands[nc++] = "cobra.chd";
    } else if (game_mod == 9) {
        cands[nc++] = "usvsthem.chd";
    } else if (game_mod == 10) {
        cands[nc++] = "gpworld.chd";
    } else if (game_mod == 11) {
        if (corename && strncasecmp(corename, "galaxy", 6) == 0) {
            cands[nc++] = "galaxyr.chd";
            cands[nc++] = "galaxyrp.chd";
        } else {
            cands[nc++] = "astron.chd";
            cands[nc++] = "astronp.chd";
        }
    } else if (game_mod == 12) {
        if (corename && (strcasestr(corename, "vice") || strcasestr(corename, "marb"))) {
            cands[nc++] = "Marbella Vice (1994).chd";
            cands[nc++] = "marbvice.chd";
            cands[nc++] = "mavice.chd";
        }
    } else if (game_mod == 13) {
        cands[nc++] = "rblaster.chd";
        cands[nc++] = "rblast.chd";
        cands[nc++] = "roadblst.chd";
    } else if (game_mod == 14) {
        cands[nc++] = "badlands.chd";
        cands[nc++] = "konblands.chd";
    } else if (game_mod == 15) {
        cands[nc++] = "esh.chd";
        cands[nc++] = "esh_ver2_en.chd";
    } else if (game_mod == 16) {
        cands[nc++] = "bega.chd";
        cands[nc++] = "begas.chd";
    } else if (game_mod == 17) {
        cands[nc++] = "INTER STELLAR (1984).chd";
        cands[nc++] = "istellar.chd";
    } else if (game_mod == 18) {
        cands[nc++] = "istellar2.chd";
        cands[nc++] = "zangus.chd";
    }

    for (int d = 0; g_search_dirs[d]; d++) {
        for (int c = 0; c < nc; c++) {
            snprintf(out, cap, "%s/%s", g_search_dirs[d], cands[c]);
            if (file_exists(out)) return 1;
        }
    }
    return 0;
}

/* ---- Background feeder pthread ---- */
static void *ldchd_thread_fn(void *arg) {
    (void)arg;
    volatile uint8_t *ddr = (volatile uint8_t *)shmem_map(fpga_mem(DDR3_PHYS_BASE), DDR3_MAP_SIZE);
    if (!ddr) {
        ldlog("shmem_map failed for 0x%08lX", (unsigned long)DDR3_PHYS_BASE);
        return nullptr;
    }

    volatile uint64_t *mbx_rx = (volatile uint64_t *)(ddr + MBX_RX_OFF);
    volatile uint64_t *mbx_tx = (volatile uint64_t *)(ddr + MBX_TX_OFF);

    ChdCtx chd;
    memset(&chd, 0, sizeof(chd));
    chd.fd = -1;
    int chd_loaded = 0;
    char cur_path[512] = "";
    uint32_t slot_loaded[NUM_SLOTS];
    for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
    uint64_t expected_rx0 = 0, expected_rx1 = 0;

    uint64_t fills = 0;
    uint64_t period_fills = 0;
    uint64_t max_pread_us = 0;
    uint64_t max_total_us = 0;
    uint32_t slow_reads = 0;
    uint64_t t_start_us = now_us();
    uint64_t last_log_us = t_start_us;
    uint64_t last_auto_chk_us = 0;
    int was_chd_core = 0;
    uint32_t prev_target = 0xFFFFFFFFU;
    uint32_t prev_seq = 0xFFFFFFFFU;
    uint32_t prev_sq = 0xFFFFFFFFU;
    uint32_t prev_miss = 0;
    int sq_stable = 0;
    int debug_en = (access("/tmp/ldchd_debug", F_OK) == 0);
    int reqlog_en = (access("/tmp/ldchd_reqlog", F_OK) == 0);
    FILE *rlog = nullptr;
    FILE *evlog = nullptr;

    ldlog("Feeder thread active (core='%s', set='%s', debug=%d, reqlog=%d). Waiting for CHD1 mailbox...",
          user_io_get_core_name(1), user_io_get_core_name(0), debug_en, reqlog_en);

    for (;;) {
        uint64_t tx0 = mbx_tx[0];
        uint64_t tx1 = mbx_tx[1];
        uint64_t tx2 = mbx_tx[2];
        uint64_t tx3 = mbx_tx[3];
        uint64_t tx4 = mbx_tx[4];
        uint32_t magic = (uint32_t)(tx0 >> 32);

        if (magic != MAGIC_CHD1) {
            was_chd_core = 0;
            usleep(50000); /* MPEG-2 core or menu: 50 ms idle poll, 0 I/O */
            continue;
        }

        uint8_t game_mod       = (uint8_t)((tx4 >> 32) & 0xFFU);
        uint8_t use_fw         = (uint8_t)((tx4 >> 40) & 1U);
        uint8_t core_native_sr = (uint8_t)((tx0 >> 5) & 1U);
        g_active_mod           = (int)game_mod;
        uint64_t t_now         = now_us();

        /* Check on CHD boot or every 500 ms if game or mounted CHD changed */
        if (!was_chd_core || !chd_loaded || (t_now - last_auto_chk_us) >= 500000ULL) {
            last_auto_chk_us = t_now;
            const char *cname = user_io_get_core_name(0);
            char want_path[512];
            if (resolve_chd_for_game(cname, game_mod, want_path, sizeof(want_path))) {
                if (!chd_loaded || strcmp(want_path, cur_path) != 0) {
                    mbx_rx[0] = 0;
                    __sync_synchronize();
                    if (chd_loaded) { chd_close(&chd); chd_loaded = 0; }
                    ldlog("Switching CHD for '%s' (mod=%u, fw=%u) -> %s",
                          cname ? cname : "", game_mod, use_fw, want_path);
                    if (chd_open(&chd, want_path) == 0) {
                        chd_loaded = 1;
                        chd.native_sr = core_native_sr;
                        snprintf(cur_path, sizeof(cur_path), "%s", want_path);
                        for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
                        write_tables_to_ddr3(&chd, ddr, game_mod);
                        uint32_t prewarm = (chd.total_hunks < 96) ? chd.total_hunks : 96;
                        for (uint32_t f = 0; f < prewarm; f++) {
                            if (load_field_to_ddr3(&chd, ddr, f, nullptr, nullptr, nullptr) == 0)
                                slot_loaded[f & (NUM_SLOTS - 1)] = f;
                        }
                        uint64_t has_avld = (chd.avld != nullptr && chd.avld_count > 0) ? 2ULL : 0ULL;
                        uint64_t pal_bit  = chd.pal_mode ? 4ULL : 0ULL;
                        uint32_t target_sr = chd.pal_mode ? 44100U : 44056U;
                        uint16_t sr_send = (chd.samplerate >= 8000U && chd.samplerate <= 65535U)
                                           ? (uint16_t)chd.samplerate : (uint16_t)target_sr;
                        expected_rx1 = ((uint64_t)sr_send << 32) | (uint64_t)chd.total_hunks;
                        expected_rx0 = ((uint64_t)MAGIC_HOST << 32) |
                                       ((uint64_t)(chd.width & 0x7FFU) << 16) |
                                       ((uint64_t)(chd.height & 0x3FFU) << 6) | pal_bit | has_avld | 1ULL;
                        mbx_rx[1] = expected_rx1;
                        __sync_synchronize();
                        mbx_rx[0] = expected_rx0;
                        was_chd_core = 1;
                        prev_target = 0xFFFFFFFFU;
                        prev_seq = 0xFFFFFFFFU;
                        sq_stable = 0;
                        int resamp = (!core_native_sr && chd.samplerate > 0U &&
                                      ((chd.samplerate > target_sr + 100U) || (chd.samplerate + 100U < target_sr)));
                        if (resamp) {
                            ldlog("Ready: %ux%u (%s %.2f Hz), audio %u->%u Hz (ARM), %u fields, %u AVLD entries",
                                  chd.width, chd.height, chd.pal_mode ? "PAL 576i" : "NTSC 480i",
                                  chd.fps_x100 / 100.0, chd.samplerate, target_sr, chd.total_hunks, chd.avld_count);
                        } else {
                            ldlog("Ready: %ux%u (%s %.2f Hz), audio %u Hz%s, %u fields, %u AVLD entries",
                                  chd.width, chd.height, chd.pal_mode ? "PAL 576i" : "NTSC 480i",
                                  chd.fps_x100 / 100.0, sr_send, core_native_sr ? " (native)" : "",
                                  chd.total_hunks, chd.avld_count);
                        }
                    }
                }
            }
            if (!chd_loaded) { usleep(100000); continue; }
        }

        if (!was_chd_core || mbx_rx[0] != expected_rx0 || mbx_rx[1] != expected_rx1) {
            was_chd_core = 1;
            chd.native_sr = core_native_sr;
            prev_target = 0xFFFFFFFFU;
            prev_seq = 0xFFFFFFFFU;
            sq_stable = 0;
            for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
            write_tables_to_ddr3(&chd, ddr, game_mod);
            mbx_rx[1] = expected_rx1;
            __sync_synchronize();
            mbx_rx[0] = expected_rx0;
            ldlog("Detected CHD core boot (mod=%u, fw=%u) - refreshed HOST mailbox & tables",
                  game_mod, use_fw);
        }

        uint32_t seq     = (uint32_t)(tx1 >> 32);
        uint32_t sq      = (uint32_t)((tx0 >> 2) & 7U);
        uint32_t play    = (uint32_t)((tx0 >> 1) & 1U);
        uint32_t missed  = (uint32_t)(tx2 & 0xFFFFFFFFU);
        uint32_t decoded = (uint32_t)(tx2 >> 32);
        uint32_t disp    = (uint32_t)(tx3 & 0xFFFFFFFFU);
        uint32_t target  = (uint32_t)(tx4 & 0xFFFFFFFFU);
        if (target >= chd.total_hunks)
            target = chd.total_hunks - 1U;

        if (debug_en) {
            if (!evlog) {
                evlog = fopen(LDCHD_EVLOG_PATH, "ae");
                if (evlog) setvbuf(evlog, nullptr, _IOLBF, 0);
            }
            if (evlog && (sq != prev_sq || missed != prev_miss ||
                (prev_target != 0xFFFFFFFFU && (target > prev_target + 4U || prev_target > target + 4U)))) {
                fprintf(evlog, "t=%" PRIu64 "ms seq=%u play=%u sq=%u->%u tgt=%u->%u disp=%u dec=%u miss=%u\n",
                        (t_now - t_start_us) / 1000ULL, seq, play, prev_sq & 7U, sq,
                        prev_target == 0xFFFFFFFFU ? target : prev_target, target, disp, decoded, missed);
            }
        }
        prev_sq = sq;
        prev_miss = missed;

        int video_sq = (int)((sq >> 2) & 1U);
        if (video_sq && use_fw) {
            if (seq != prev_seq) {
                uint32_t diff = (prev_target == 0xFFFFFFFFU) ? 999U :
                                (target > prev_target ? target - prev_target : prev_target - target);
                if (diff <= 2U) {
                    if (sq_stable < 10) sq_stable++;
                } else {
                    sq_stable = 0;
                }
                prev_target = target;
                prev_seq = seq;
            }
            if (sq_stable < 3) {
                usleep(1000);
                continue;
            }
        } else {
            prev_target = target;
            prev_seq = seq;
            sq_stable = 3;
        }

        uint32_t want = 0xFFFFFFFFU;
        uint32_t pair_lo = target & ~1U;
        if (slot_loaded[target & (NUM_SLOTS - 1)] != target) {
            want = (slot_loaded[pair_lo & (NUM_SLOTS - 1)] != pair_lo) ? pair_lo : target;
        } else if (slot_loaded[(target ^ 1U) & (NUM_SLOTS - 1)] != (target ^ 1U) && (target ^ 1U) < chd.total_hunks) {
            want = target ^ 1U;
        } else {
            for (uint32_t d = 1; d < 96; d++) {
                uint32_t f = target + d;
                if (f >= chd.total_hunks) break;
                if (slot_loaded[f & (NUM_SLOTS - 1)] != f) { want = f; break; }
            }
            if (want == 0xFFFFFFFFU) {
                for (uint32_t d = 1; d <= 16; d++) {
                    if (target < d) break;
                    uint32_t f = target - d;
                    if (slot_loaded[f & (NUM_SLOTS - 1)] != f) { want = f; break; }
                }
            }
        }

        if (want != 0xFFFFFFFFU) {
            uint64_t dt_us = 0, foff = 0;
            uint32_t flen = 0;
            uint64_t t_fill0 = now_us();
            if (load_field_to_ddr3(&chd, ddr, want, &dt_us, &foff, &flen) == 0) {
                uint64_t tot_us = now_us() - t_fill0;
                slot_loaded[want & (NUM_SLOTS - 1)] = want;
                fills++;
                period_fills++;
                if (dt_us > max_pread_us) max_pread_us = dt_us;
                if (tot_us > max_total_us) max_total_us = tot_us;
                if (reqlog_en) {
                    if (!rlog) {
                        rlog = fopen(LDCHD_REQLOG_PATH, "ae");
                        if (rlog) setvbuf(rlog, nullptr, _IOFBF, 256 << 10);
                    }
                    if (rlog) {
                        fprintf(rlog, "%llu %u %llu %u %llu %llu %u %u\n",
                                (unsigned long long)(t_fill0 - t_start_us), want,
                                (unsigned long long)foff, flen,
                                (unsigned long long)dt_us, (unsigned long long)tot_us,
                                target, missed);
                    }
                }
                if (dt_us > LDCHD_SLOW_US) {
                    slow_reads++;
                    ldlog("slow pread: %llu ms (total %llu ms, field=%u, off=%llu, %u B, target=%u)",
                          (unsigned long long)(dt_us / 1000ULL),
                          (unsigned long long)(tot_us / 1000ULL),
                          want, (unsigned long long)foff, flen, target);
                }
            } else {
                usleep(500);
            }
        } else {
            usleep(500);
        }

        uint64_t log_period = debug_en ? 5000000ULL : 30000000ULL;
        if (t_now - last_log_us >= log_period) {
            debug_en = (access("/tmp/ldchd_debug", F_OK) == 0);
            reqlog_en = (access("/tmp/ldchd_reqlog", F_OK) == 0);
            if (rlog) fflush(rlog);
            if (evlog) fflush(evlog);
            last_log_us = t_now;
            ldlog("mod=%u fw=%u target=%u dec=%u miss=%u fills=%" PRIu64 " (+%" PRIu64 ") max_pread=%llu ms max_fill=%llu ms slow=%u (dbg=%d req=%d)",
                  game_mod, use_fw, target, decoded, missed, fills, period_fills,
                  (unsigned long long)(max_pread_us / 1000ULL),
                  (unsigned long long)(max_total_us / 1000ULL),
                  slow_reads, debug_en, reqlog_en);
            period_fills = 0;
            max_pread_us = 0;
            max_total_us = 0;
            slow_reads = 0;
        }
    }

    return nullptr;
}

/* ---- Main_MiSTer hooks ---- */
char is_ldchd() {
    static int state = 0;
    if (!state) {
        const char *c1 = user_io_get_core_name(1);
        if (c1 && (!strcasecmp(c1, "LaserdiscGames") || !strcasecmp(c1, "LaserdiscCHD") || !strcasecmp(c1, "LaserdiscGamesCHD"))) {
            state = 1;
            pthread_t tid;
            pthread_attr_t attr;
            pthread_attr_init(&attr);
            pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
            if (pthread_create(&tid, &attr, ldchd_thread_fn, nullptr) != 0) {
                ldlog("pthread_create failed: %s", strerror(errno));
            }
            pthread_attr_destroy(&attr);
        } else {
            state = 2;
        }
    }
    return (state == 1);
}

int ldchd_mount_hook(int index, const char *name, fileTYPE *f, int *writable) {
    (void)index;
    (void)writable;
    if (!is_ldchd() || !name || !f || !f->filp) return 1;
    size_t nlen = strlen(name);
    if (nlen >= 4 && !strcasecmp(name + nlen - 4, ".chd")) {
        const char *full = getFullPath(name);
        const char *chd_path = full ? full : name;
        const char *cur_set = user_io_get_core_name(0);
        int cur_mod = g_active_mod;
        int picked_mod = -1, picked_sub = 0;
        const char *mra1 = nullptr, *mra2 = nullptr;

        int is_diff_game = 0;
        if (cur_mod >= 0 && detect_chd_game(chd_path, &picked_mod, &mra1, &mra2, &picked_sub)) {
            if (picked_mod != cur_mod) {
                is_diff_game = 1;
            } else if (picked_mod == 11 && cur_set) {
                int cur_is_galaxy = (strncasecmp(cur_set, "galaxy", 6) == 0);
                if (cur_is_galaxy != picked_sub) is_diff_game = 1;
            }
        }

        char target_mra[512] = "";
        if (is_diff_game && find_chd_mra(mra1, mra2, target_mra, sizeof(target_mra))) {
            FILE *pf = fopen(LDCHD_PENDING_PATH, "we");
            if (pf) {
                fprintf(pf, "%d\t%s\n", picked_mod, chd_path);
                fclose(pf);
            }
            pthread_mutex_lock(&g_mount_mtx);
            snprintf(g_pending_mra, sizeof(g_pending_mra), "%s", target_mra);
            snprintf(g_pending_chd_check, sizeof(g_pending_chd_check), "%s", name);
            if (cur_set && cur_set[0])
                snprintf(g_pending_old_s0, sizeof(g_pending_old_s0), "/media/fat/config/%s.s0", cur_set);
            else
                g_pending_old_s0[0] = '\0';
            pthread_mutex_unlock(&g_mount_mtx);
            ldlog("Smart Load Disc: '%s' (mod=%d != active %d) -> switching MRA to %s",
                  chd_path, picked_mod, cur_mod, target_mra);
            return 1;
        }

        pthread_mutex_lock(&g_mount_mtx);
        snprintf(g_mounted_chd, sizeof(g_mounted_chd), "%s", chd_path);
        pthread_mutex_unlock(&g_mount_mtx);
        ldlog("OSD/MRA mounted CHD: %s", g_mounted_chd);
    }
    return 1;
}

void ldchd_poll() {
    char mra[512] = "";
    char old_s0[512] = "";
    char chk_name[512] = "";

    pthread_mutex_lock(&g_mount_mtx);
    if (g_pending_mra[0]) {
        snprintf(mra, sizeof(mra), "%s", g_pending_mra);
        snprintf(old_s0, sizeof(old_s0), "%s", g_pending_old_s0);
        snprintf(chk_name, sizeof(chk_name), "%s", g_pending_chd_check);
        g_pending_mra[0] = '\0';
        g_pending_old_s0[0] = '\0';
        g_pending_chd_check[0] = '\0';
    }
    pthread_mutex_unlock(&g_mount_mtx);

    if (!mra[0]) return;

    /* Clean up wrong-game .s0 if menu just saved the cross-game CHD into the old game's .s0 */
    if (old_s0[0] && chk_name[0]) {
        FILE *sf = fopen(old_s0, "re");
        if (sf) {
            char buf[512] = "";
            size_t n = fread(buf, 1, sizeof(buf) - 1, sf);
            fclose(sf);
            buf[n] = '\0';
            if (strstr(buf, chk_name)) {
                unlink(old_s0);
                ldlog("Smart Load Disc: cleaned cross-game %s", old_s0);
            }
        }
    }

    ldlog("Smart Load Disc: invoking xml_load(%s)", mra);
    xml_load(mra);
}

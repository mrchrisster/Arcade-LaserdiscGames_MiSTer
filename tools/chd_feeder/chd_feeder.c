/*
 * chd_feeder.c — MiSTer Linux CHD v5 ('avhu') -> FPGA DDR3 Feeder (Gate 4)
 *
 * Reads a MAME LaserDisc CHD v5 ('avhu') file directly from USB/SD/network,
 * decodes each field's two tiny mono FLAC audio channels on the ARM CPU, and
 * writes {Slot Header, Stereo PCM, Compressed avhu Video, AVLD} into the
 * 128-slot shared DDR3 cache at physical 0x3800_0000 for chd_video_top.sv.
 *
 * Build for PC self-test:
 *   gcc -O3 -Wall -Wextra -o chd_feeder_pc chd_feeder.c
 * Build for MiSTer (ARMv7):
 *   arm-linux-gnueabihf-gcc -O3 -Wall -Wextra -static -o chd_feeder chd_feeder.c
 */

#define _FILE_OFFSET_BITS 64
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

_Static_assert(sizeof(off_t) == 8, "off_t must be 64-bit for >2 GiB CHD files");

#define DDR3_PHYS_BASE  0x38000000UL
#define DDR3_MAP_SIZE   (70UL * 1024UL * 1024UL) /* 0x3800_0000 .. 0x3C60_0000 */
#define MBX_TX_OFF      0x000000UL               /* FPGA -> Linux (40 bytes) */
#define MBX_RX_OFF      0x000040UL               /* Linux -> FPGA (32 bytes) */
#define SLOT_BASE_OFF   0x100000UL               /* 128 x 512 KB slots (64 MB) */
#define SLOT_STRIDE     0x080000UL               /* 512 KB per slot (fits PAL 720x312!) */
#define SLOT_PCM_OFF    0x000040UL               /* +64 B: up to 4096 B stereo PCM */
#define SLOT_VID_OFF    0x001040UL               /* +4160 B: compressed avhu video */
#define SLOT_MAX_VID    (SLOT_STRIDE - SLOT_VID_OFF)
#define AVLD_TBL_OFF    0x4500000UL              /* 0x3C50_0000: full-disc AVLD table (512 KB, 131072 fields) */
#define AVLD_TBL_MAX    131072U
#define PIC2FLD_OFF     0x4580000UL              /* 0x3C58_0000: pic->field LUT (256 KB, 65536 pics) */
#define PIC2FLD_MAX     65536U
#define NUM_SLOTS       128

#define MAGIC_CHD1      0x43484431U
#define MAGIC_HOST      0x484F5354U
#define MAGIC_SLOT      0x534C4F54U
#define LEADIN_TRACKS   900U

static volatile sig_atomic_t g_stop = 0;
static void on_sig(int s) { (void)s; g_stop = 1; }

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

/* ---- BitReader (MSB-first) ---- */
typedef struct {
    const uint8_t *data;
    size_t         len;
    size_t         pos;
    uint64_t       buf;
    int            bits;
} BitReader;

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

static inline void br_flush(BitReader *br) {
    br->bits -= (br->bits & 7);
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
typedef struct {
    int      numcodes;
    int      maxbits;
    uint8_t  lengths[32];
    uint16_t lookup[256]; /* maxbits <= 8 for map */
} MapHuff;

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

    /* Sync code 0x3FFE (14 bits) + reserved (1) + blocking (1) */
    uint32_t sync = br_read(&br, 16);
    if ((sync & 0xFFFEU) != 0xFFF8U) return -1;

    uint32_t bs_code = br_read(&br, 4);
    uint32_t sr_code = br_read(&br, 4);
    uint32_t ch_asgn = br_read(&br, 4);
    uint32_t ss_code = br_read(&br, 3);
    (void)br_read(&br, 1); /* reserved */
    (void)ch_asgn; (void)ss_code;

    /* UTF-8 coded frame/sample number */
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

    (void)br_read(&br, 8); /* frame header CRC-8 */

    /* Subframe header */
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
        /* CONSTANT */
        int32_t v = br_read_signed(&br, bps);
        for (int i = 0; i < blocksize; i++) s[i] = v;
    } else if (sf_type == 1) {
        /* VERBATIM */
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

        /* Residual */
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

        /* Reconstruct prediction */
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
typedef struct {
    uint64_t off;
    uint32_t len;
    uint8_t  comp;
} HunkEntry;

typedef struct {
    int        fd;
    uint32_t   total_hunks;
    uint32_t   hunk_bytes;
    uint32_t   width;
    uint32_t   height;
    uint32_t   fps_x100;    /* e.g. 5000 for PAL 50Hz, 5994 for NTSC 59.94Hz */
    uint8_t    pal_mode;    /* 1 for PAL 576i 50Hz */
    HunkEntry *map;
    uint8_t   *avld;        /* 16 bytes per field */
    uint32_t   avld_count;
} ChdCtx;

static int chd_open(ChdCtx *c, const char *path) {
    memset(c, 0, sizeof(*c));
    c->fd = open(path, O_RDONLY);
    if (c->fd < 0) { perror("open chd"); return -1; }

    uint8_t hdr[124];
    if (pread(c->fd, hdr, 124, 0) != 124) { fprintf(stderr, "short chd hdr\n"); return -1; }
    if (memcmp(hdr, "MComprHD", 8) != 0 || be32(hdr + 12) != 5) {
        fprintf(stderr, "unsupported CHD version\n");
        return -1;
    }
    uint64_t logical_bytes = be64(hdr + 32);
    uint64_t map_offset    = be64(hdr + 40);
    uint64_t meta_offset   = be64(hdr + 48);
    c->hunk_bytes          = be32(hdr + 56);
    c->total_hunks         = (uint32_t)((logical_bytes + c->hunk_bytes - 1) / c->hunk_bytes);

    /* Walk metadata for AVAV and AVLD */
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
                if (pw) c->width  = (uint32_t)atoi(pw + 6);
                if (ph) c->height = (uint32_t)atoi(ph + 7);
                if (pf) {
                    double fps = atof(pf + 4);
                    c->fps_x100 = (uint32_t)(fps * 100.0 + 0.5);
                }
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

    /* Unpack CHD v5 compressed hunk map */
    uint8_t mhdr[16];
    if (pread(c->fd, mhdr, 16, (off_t)map_offset) != 16) return -1;
    uint32_t mapbytes  = be32(mhdr + 0);
    uint64_t first_off = be48(mhdr + 4);
    uint8_t  lbits     = mhdr[12];
    uint8_t  hbits     = mhdr[13];
    uint8_t  pbits     = mhdr[14];

    uint8_t *mdata = (uint8_t *)malloc(mapbytes + 16);
    if (!mdata) return -1;
    if (pread(c->fd, mdata, mapbytes, (off_t)(map_offset + 16)) != (ssize_t)mapbytes) {
        free(mdata); return -1;
    }

    BitReader br;
    br_init(&br, mdata, mapbytes);
    MapHuff mh;
    mh.numcodes = 16;
    mh.maxbits  = 8;
    if (map_huff_import_rle(&mh, &br) != 0) { free(mdata); return -1; }

    c->map = (HunkEntry *)calloc(c->total_hunks, sizeof(HunkEntry));
    uint8_t *comps = (uint8_t *)malloc(c->total_hunks);
    if (!c->map || !comps) { free(mdata); free(comps); return -1; }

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
            (void)br_read(&br, 16); /* crc */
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

static void chd_close(ChdCtx *c) {
    if (c->fd >= 0) close(c->fd);
    free(c->map);
    free(c->avld);
}

/* Load one field into DDR3 slot (slot = field_idx & 127) */
static uint8_t g_hunk_buf[768 * 1024];

static int load_field_to_ddr3(const ChdCtx *c, volatile uint8_t *ddr, uint32_t field_idx) {
    if (field_idx >= c->total_hunks) return -1;
    uint32_t src = field_idx;
    if (c->map[src].comp == 5) src = (uint32_t)c->map[src].off;
    uint32_t clen = c->map[src].len;
    if (clen < 14 || clen > sizeof(g_hunk_buf)) return -1;
    ssize_t nr = pread(c->fd, g_hunk_buf, clen, (off_t)c->map[src].off);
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

    for (int i = 0; i < samps; i++) {
        stereo[2 * i + 0] = pcm_ch[0][i];
        stereo[2 * i + 1] = (chans >= 2) ? pcm_ch[1][i] : pcm_ch[0][i];
    }

    uint32_t slot = field_idx & (NUM_SLOTS - 1);
    volatile uint8_t *sbase = ddr + SLOT_BASE_OFF + (size_t)slot * SLOT_STRIDE;

    memcpy((void *)(sbase + SLOT_PCM_OFF), stereo, (size_t)samps * 4U);
    memcpy((void *)(sbase + SLOT_VID_OFF), g_hunk_buf + pos, vlen);

    volatile uint64_t *sh = (volatile uint64_t *)sbase;
    sh[1] = ((uint64_t)(vlen & 0xFFFFFU) << 44) |
            ((uint64_t)(samps & 0xFFFU)  << 32) |
            ((uint64_t)(width & 0x7FFU)  << 21) |
            ((uint64_t)(height & 0x3FFU) << 11);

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

static uint64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000ULL);
}

/* Decode 5-digit Philips BCD picture number (handles both 0xF8xxxx and 0xF0xxxx CHDs). Returns -1 if not a pic. */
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

/* Write full-disc AVLD table (0x3C50_0000, 512 KB) AND Picture->Field LUT (0x3C58_0000, 256 KB) to DDR3.
 * Gives <1 us instant VBI for LD-V1000 firmware AND frame-exact pic->field for all other players!
 * For PAL Singe games (game_mod==12, pal_mode==1), _shim_entry.singe maps 25 fps game frames onto
 * 29.97 fps transport frames, so we invert (df * 25 / 29.97003) -> exact PAL CHD field! */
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

    /* Build raw_p2f[0..65535] -> first CHD field index for each disc picture number */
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
        /* Singe PAL disc: transport ticks at 29.97003 fps while script & PAL CHD are 25.00 fps */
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

/* ---- Auto-switch helpers: resolve active MiSTer game (/tmp/CORENAME + game_mod) -> .chd path ---- */
static const char *g_default_dirs[] = {
    "/media/fat/games/LaserdiscLocal",
    "/media/usb0/games/LaserdiscGames",
    "/media/usb1/games/LaserdiscGames",
    "/media/fat/games/LaserdiscCHD",
    "/media/fat/games/LaserdiscCHD/CHD_Mame",
    "/media/fat/games/LaserdiscCHD/CHD_archive",
    "/media/fat/games/LaserdiscGames",
    "/media/fat/games/LaserdiscGames/Lightgun",
    "/tmp/cifs_mount/LaserdiscGames",
    NULL
};

static int read_corename(char *out, size_t cap) {
    out[0] = '\0';
    FILE *fp = fopen("/tmp/CORENAME", "r");
    if (!fp) return 0;
    size_t n = fread(out, 1, cap - 1, fp);
    fclose(fp);
    out[n] = '\0';
    while (n > 0 && (out[n - 1] == '\n' || out[n - 1] == '\r' || out[n - 1] == ' '))
        out[--n] = '\0';
    return n > 0;
}

static int file_exists(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

static int resolve_chd_for_game(const char *corename, uint8_t game_mod,
                                const char **dirs, int ndirs, char *out, size_t cap) {
    const char *cands[8];
    int nc = 0;
    char cname_chd[128];
    if (corename && corename[0]) {
        snprintf(cname_chd, sizeof(cname_chd), "%s.chd", corename);
        cands[nc++] = cname_chd;
    }
    /* Match by setname or game_mod */
    if ((corename && strstr(corename, "enh") && strstr(corename, "dl")) ||
        (corename && (strcmp(corename, "dlairenh") == 0 || strncmp(corename, "dle", 3) == 0))) {
        cands[nc++] = "Dragon's Lair Enhanced.chd";
        cands[nc++] = "dlairenh.chd";
    } else if (corename && (strstr(corename, "vice") || strstr(corename, "marb"))) {
        cands[nc++] = "Marbella Vice (1994).chd";
        cands[nc++] = "marbvice.chd";
        cands[nc++] = "mavice.chd";
    } else if ((corename && strncmp(corename, "dlair", 5) == 0 && strcmp(corename, "dlair2") != 0) ||
               (game_mod == 0 && (!corename || !corename[0]))) {
        cands[nc++] = "dl83.chd";
        cands[nc++] = "Dragon's Lair (1983).chd";
        cands[nc++] = "dlair.chd";
        cands[nc++] = "Dragon's Lair.chd";
        cands[nc++] = "Dragon's Lair Enhanced.chd";
    } else if (game_mod == 1 || (corename && (strncmp(corename, "sace", 4) == 0 || strncmp(corename, "spaceace", 8) == 0))) {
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
        if (corename && strncmp(corename, "galaxy", 6) == 0) {
            cands[nc++] = "galaxyr.chd";
            cands[nc++] = "galaxyrp.chd";
        } else {
            cands[nc++] = "astron.chd";
            cands[nc++] = "astronp.chd";
        }
    } else if (game_mod == 12) {
        /* Singe games (e.g., Marbella Vice PAL) */
        if (corename && (strstr(corename, "vice") || strstr(corename, "marb"))) {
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

    for (int d = 0; d < ndirs; d++) {
        for (int c = 0; c < nc; c++) {
            snprintf(out, cap, "%s/%s", dirs[d], cands[c]);
            if (file_exists(out)) return 1;
        }
    }
    return 0;
}

/* ---- PC self-test mode: verify FLAC audio bit-exact against reference PCM ---- */
static int run_selftest(const char *chd_path, const char *pcm_path) {
    ChdCtx c;
    if (chd_open(&c, chd_path) != 0) return 1;
    printf("[selftest] opened %s: %ux%u, %u hunks, %u AVLD entries\n",
           chd_path, c.width, c.height, c.total_hunks, c.avld_count);

    FILE *fp = fopen(pcm_path, "rb");
    if (!fp) { perror("open pcm"); chd_close(&c); return 1; }

    size_t total_bytes = 0, diffs = 0;
    for (uint32_t f = 0; f < c.total_hunks; f++) {
        uint32_t clen = c.map[f].len;
        if (pread(c.fd, g_hunk_buf, clen, (off_t)c.map[f].off) != (ssize_t)clen) return 1;
        uint8_t  metalen = g_hunk_buf[0];
        uint8_t  chans   = g_hunk_buf[1];
        uint16_t samps   = be16(g_hunk_buf + 2);
        uint16_t treesz  = be16(g_hunk_buf + 8);
        size_t pos = 10 + 2U * chans + metalen;
        int16_t ch0[1024], ch1[1024];
        for (int ch = 0; ch < 2; ch++) {
            uint16_t alen = be16(g_hunk_buf + 10 + 2 * ch);
            if (treesz == 0xFFFFU)
                decode_flac_mono(g_hunk_buf + pos, alen, ch == 0 ? ch0 : ch1, samps);
            pos += alen;
        }
        int16_t ref[2048];
        size_t n = fread(ref, 4, samps, fp);
        for (size_t i = 0; i < n; i++) {
            if (ch0[i] != ref[2 * i + 0] || ch1[i] != ref[2 * i + 1]) diffs++;
            total_bytes += 4;
        }
    }
    fclose(fp);
    chd_close(&c);
    printf("[selftest] FLAC audio checked %zu bytes: %zu sample diffs -> %s\n",
           total_bytes, diffs, diffs == 0 ? "PASS (BIT-EXACT)" : "FAIL");
    return diffs == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    if (argc == 4 && strcmp(argv[1], "--selftest") == 0)
        return run_selftest(argv[2], argv[3]);

    int auto_mode = 0;
    int debug_mode = 0;
    const char *fixed_path = NULL;
    const char *search_dirs[16];
    int n_dirs = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--auto") == 0) {
            auto_mode = 1;
        } else if (strcmp(argv[i], "--debug") == 0) {
            debug_mode = 1;
        } else if (!auto_mode && !fixed_path) {
            fixed_path = argv[i];
        } else if (auto_mode && n_dirs < 16) {
            search_dirs[n_dirs++] = argv[i];
        }
    }
    if (!auto_mode && !fixed_path) {
        fprintf(stderr, "Usage: %s [--debug] <game.chd>\n"
                        "       %s --auto [--debug] [dir1 dir2 ...]\n"
                        "       %s --selftest <t1.chd> <t1.pcm>\n", argv[0], argv[0], argv[0]);
        return 1;
    }
    if (auto_mode && n_dirs == 0) {
        for (int i = 0; g_default_dirs[i] && n_dirs < 16; i++)
            search_dirs[n_dirs++] = g_default_dirs[i];
    }

    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    int memfd = open("/dev/mem", O_RDWR | O_SYNC);
    if (memfd < 0) { perror("open /dev/mem"); return 1; }

    volatile uint8_t *ddr = (volatile uint8_t *)mmap(
        NULL, DDR3_MAP_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, memfd, DDR3_PHYS_BASE);
    if (ddr == MAP_FAILED) { perror("mmap /dev/mem"); close(memfd); return 1; }

    volatile uint64_t *mbx_rx = (volatile uint64_t *)(ddr + MBX_RX_OFF);
    volatile uint64_t *mbx_tx = (volatile uint64_t *)(ddr + MBX_TX_OFF);

    ChdCtx chd;
    memset(&chd, 0, sizeof(chd));
    int chd_loaded = 0;
    char cur_path[512] = "";
    uint32_t slot_loaded[NUM_SLOTS];
    for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
    uint64_t expected_rx0 = 0, expected_rx1 = 0;

    if (!auto_mode) {
        printf("[chd_feeder] Opening %s...\n", fixed_path);
        if (chd_open(&chd, fixed_path) != 0) { munmap((void *)ddr, DDR3_MAP_SIZE); close(memfd); return 1; }
        chd_loaded = 1;
        snprintf(cur_path, sizeof(cur_path), "%s", fixed_path);
        printf("[chd_feeder] Ready: %ux%u (%s %.2f Hz), %u fields, %u AVLD entries\n",
               chd.width, chd.height, chd.pal_mode ? "PAL 576i" : "NTSC 480i",
               chd.fps_x100 / 100.0, chd.total_hunks, chd.avld_count);
        write_tables_to_ddr3(&chd, ddr, 0U);
        uint32_t prewarm = (chd.total_hunks < 96) ? chd.total_hunks : 96;
        for (uint32_t f = 0; f < prewarm; f++) {
            if (load_field_to_ddr3(&chd, ddr, f) == 0)
                slot_loaded[f & (NUM_SLOTS - 1)] = f;
        }
        uint64_t has_avld = (chd.avld != NULL && chd.avld_count > 0) ? 2ULL : 0ULL;
        uint64_t pal_bit  = chd.pal_mode ? 4ULL : 0ULL;
        expected_rx1 = (uint64_t)chd.total_hunks;
        expected_rx0 = ((uint64_t)MAGIC_HOST << 32) |
                       ((uint64_t)(chd.width & 0x7FFU) << 16) |
                       ((uint64_t)(chd.height & 0x3FFU) << 6) | pal_bit | has_avld | 1ULL;
        mbx_rx[1] = expected_rx1;
        __sync_synchronize();
        mbx_rx[0] = expected_rx0;
        printf("[chd_feeder] Published HOST mailbox (avld=%u, pic2fld ready), pre-warmed %u fields.\n",
               chd.avld_count, prewarm);
        fflush(stdout);
    } else {
        printf("[chd_feeder] Auto-switch daemon active (%d search dirs). Waiting for CHD core...\n", n_dirs);
        fflush(stdout);
    }

    uint64_t fills = chd_loaded ? 96 : 0;
    time_t last_log = time(NULL);
    uint64_t last_auto_chk = 0;
    int was_chd_core = 0;
    uint32_t prev_target = 0xFFFFFFFFU;
    uint32_t prev_seq = 0xFFFFFFFFU;
    uint32_t prev_sq = 0xFFFFFFFFU;
    uint32_t prev_miss = 0;
    int sq_stable = 0;
    FILE *evlog = debug_mode ? fopen("/tmp/chd_events.log", "w") : NULL;

    while (!g_stop) {
        uint64_t tx0 = mbx_tx[0];
        uint64_t tx1 = mbx_tx[1];
        uint64_t tx2 = mbx_tx[2];
        uint64_t tx3 = mbx_tx[3];
        uint64_t tx4 = mbx_tx[4];
        uint32_t magic = (uint32_t)(tx0 >> 32);

        if (magic != MAGIC_CHD1) {
            was_chd_core = 0;
            usleep(20000);
            continue;
        }

        uint8_t game_mod = (uint8_t)((tx4 >> 32) & 0xFFU);
        uint8_t use_fw   = (uint8_t)((tx4 >> 40) & 1U);

        /* In --auto mode, check every 500 ms (or on boot) if the active game changed */
        if (auto_mode && (!was_chd_core || !chd_loaded || (now_ms() - last_auto_chk) >= 500ULL)) {
            last_auto_chk = now_ms();
            char cname[64], want_path[512];
            read_corename(cname, sizeof(cname));
            if (resolve_chd_for_game(cname, game_mod, search_dirs, n_dirs, want_path, sizeof(want_path))) {
                if (!chd_loaded || strcmp(want_path, cur_path) != 0) {
                    mbx_rx[0] = 0; /* briefly signal not-ready while switching CHDs */
                    __sync_synchronize();
                    if (chd_loaded) { chd_close(&chd); chd_loaded = 0; }
                    printf("[chd_feeder] Switching CHD for '%s' (mod=%u, fw=%u) -> %s\n",
                           cname, game_mod, use_fw, want_path);
                    fflush(stdout);
                    if (chd_open(&chd, want_path) == 0) {
                        chd_loaded = 1;
                        snprintf(cur_path, sizeof(cur_path), "%s", want_path);
                        for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
                        write_tables_to_ddr3(&chd, ddr, game_mod);
                        uint32_t prewarm = (chd.total_hunks < 96) ? chd.total_hunks : 96;
                        for (uint32_t f = 0; f < prewarm; f++) {
                            if (load_field_to_ddr3(&chd, ddr, f) == 0)
                                slot_loaded[f & (NUM_SLOTS - 1)] = f;
                        }
                        uint64_t has_avld = (chd.avld != NULL && chd.avld_count > 0) ? 2ULL : 0ULL;
                        uint64_t pal_bit  = chd.pal_mode ? 4ULL : 0ULL;
                        expected_rx1 = (uint64_t)chd.total_hunks;
                        expected_rx0 = ((uint64_t)MAGIC_HOST << 32) |
                                       ((uint64_t)(chd.width & 0x7FFU) << 16) |
                                       ((uint64_t)(chd.height & 0x3FFU) << 6) | pal_bit | has_avld | 1ULL;
                        mbx_rx[1] = expected_rx1;
                        __sync_synchronize();
                        mbx_rx[0] = expected_rx0;
                        was_chd_core = 1;
                        prev_target = 0xFFFFFFFFU; prev_seq = 0xFFFFFFFFU; sq_stable = 0;
                        printf("[chd_feeder] Ready: %ux%u (%s %.2f Hz), %u fields, %u AVLD entries\n",
                               chd.width, chd.height, chd.pal_mode ? "PAL 576i" : "NTSC 480i",
                               chd.fps_x100 / 100.0, chd.total_hunks, chd.avld_count);
                        fflush(stdout);
                    }
                }
            }
            if (!chd_loaded) { usleep(100000); continue; }
        }

        /* Re-publish mailbox, AVLD + PIC2FLD tables & invalidate slot cache on CHD core boot */
        if (!was_chd_core || mbx_rx[0] != expected_rx0 || mbx_rx[1] != expected_rx1) {
            was_chd_core = 1;
            prev_target = 0xFFFFFFFFU;
            prev_seq = 0xFFFFFFFFU;
            prev_sq = 0xFFFFFFFFU;
            prev_miss = 0;
            sq_stable = 0;
            for (int i = 0; i < NUM_SLOTS; i++) slot_loaded[i] = 0xFFFFFFFFU;
            write_tables_to_ddr3(&chd, ddr, game_mod);
            mbx_rx[1] = expected_rx1;
            __sync_synchronize();
            mbx_rx[0] = expected_rx0;
            printf("[chd_feeder] Detected CHD core boot (mod=%u, fw=%u) — refreshed HOST mailbox & tables\n",
                   game_mod, use_fw);
            fflush(stdout);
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

        if (evlog && (sq != prev_sq || missed != prev_miss ||
            (prev_target != 0xFFFFFFFFU && (target > prev_target + 4U || prev_target > target + 4U)))) {
            fprintf(evlog, "t=%" PRIu64 " seq=%u play=%u sq=%u->%u tgt=%u->%u disp=%u dec=%u miss=%u\n",
                    now_ms(), seq, play, prev_sq & 7U, sq,
                    prev_target == 0xFFFFFFFFU ? target : prev_target, target, disp, decoded, missed);
            fflush(evlog);
        }
        prev_sq = sq;
        prev_miss = missed;

        /* Skip throwaway mid-scan reads while LD-V1000 firmware is fast-scanning (video_sq=1).
         * In universal mode (use_fw=0), search_frame lands atomically during search_busy, so pre-fetch immediately! */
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

        /* Find highest-priority missing field in window: pair(target), +1..+95, -1..-16 */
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
            if (load_field_to_ddr3(&chd, ddr, want) == 0) {
                slot_loaded[want & (NUM_SLOTS - 1)] = want;
                fills++;
            } else {
                usleep(500);
            }
        } else {
            usleep(500); /* window 100% warm — sleep 0.5 ms */
        }

        time_t now = time(NULL);
        if (now - last_log >= (debug_mode ? 5 : 30)) {
            last_log = now;
            printf("[chd_feeder] mod=%u fw=%u target=%u decoded=%u missed=%u fills=%" PRIu64 "\n",
                   game_mod, use_fw, target, decoded, missed, fills);
            fflush(stdout);
        }
    }

    if (evlog) fclose(evlog);
    mbx_rx[0] = 0;
    munmap((void *)ddr, DDR3_MAP_SIZE);
    close(memfd);
    if (chd_loaded) chd_close(&chd);
    return 0;
}

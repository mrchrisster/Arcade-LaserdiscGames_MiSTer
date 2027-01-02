/*
 * tar_vldp.c — Uncompressed POSIX .tar + Daphne .txt Framefile Parser (Milestone M5)
 *
 * Enables multi-file LaserDisc games (e.g. Dragon's Lair II's 209 .m2v + .ogg
 * files + lair2.txt) to run directly from a single uncompressed POSIX .tar
 * mounted on SC0 with zero transcoding.
 */

#include <stdint.h>
#include <stddef.h>
#include "mmio.h"
#include "tar_vldp.h"

/* Place tar directory & segment tables in DDR3 ram2 (0x2030_0000+, 256 KB) */
#define DDR2_TAR_MEMBERS  0x20300000UL
#define DDR2_TAR_HASH     0x20318000UL
#define DDR2_TAR_SEGS     0x20320000UL

typedef struct {
    char     name[64];
    uint32_t data_off;
    uint32_t size;
} tar_member_t;

static tar_member_t *const g_members = (tar_member_t *)DDR2_TAR_MEMBERS;
static tar_seg_t    *const g_segs    = (tar_seg_t *)DDR2_TAR_SEGS;

/* One hash of the lower-case base name per member: Dragon's Lair looks up some 200 clips four times each among
 * 589 members, and comparing the names themselves in DDR3 took over 2 s at every start. */
static uint32_t     *const g_hash    = (uint32_t *)DDR2_TAR_HASH;

static uint32_t g_num_members = 0;
static uint32_t g_num_segs    = 0;
static int      g_tar_active  = 0;

static void tar_sd_read(uint32_t lba, uint32_t nsec)
{
    if (nsec == 0U) return;
    if (nsec > 8U)  nsec = 8U;
    SD_LBA = lba;
    SD_CMD = (0U) | (((nsec - 1U) & 7U) << 2) | (1U << 8);
    while (SD_STATUS & SD_STAT_CPU_BUSY) { /* wait */ }
}

static uint32_t parse_octal(const volatile uint8_t *p, uint32_t n)
{
    uint32_t val = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint8_t c = p[i];
        if (c == 0 || c == ' ') {
            if (val != 0) break;
            continue;
        }
        if (c >= '0' && c <= '7') {
            val = (val << 3) | (uint32_t)(c - '0');
        }
    }
    return val;
}

static char to_lower(char c)
{
    return (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
}

static const char *basename_of(const char *s)
{
    const char *base = s;
    for (const char *p = s; *p; p++) {
        if (*p == '/' || *p == '\\') base = p + 1;
    }
    return base;
}

static int ends_with_ci(const char *s, const char *suf)
{
    uint32_t sl = 0, fl = 0;
    while (s[sl]) sl++;
    while (suf[fl]) fl++;
    if (sl < fl) return 0;
    for (uint32_t i = 0; i < fl; i++) {
        if (to_lower(s[sl - fl + i]) != to_lower(suf[i])) return 0;
    }
    return 1;
}

static int eq_ci(const char *a, const char *b)
{
    while (*a && *b) {
        if (to_lower(*a) != to_lower(*b)) return 0;
        a++; b++;
    }
    return (*a == '\0' && *b == '\0');
}

static uint32_t name_hash(const char *s)
{
    uint32_t h = 5381U;
    while (*s) h = h * 33U + (uint8_t)to_lower(*s++);
    return h;
}

static int find_member_by_base(const char *base)
{
    uint32_t h = name_hash(base);
    for (uint32_t i = 0; i < g_num_members; i++) {
        if (g_hash[i] == h && eq_ci(basename_of(g_members[i].name), base)) {
            return (int)i;
        }
    }
    return -1;
}

static int find_member_with_ext(const char *m2v_base, const char *new_ext)
{
    char buf[64];
    uint32_t len = 0;
    while (m2v_base[len] && len < 56U) {
        buf[len] = m2v_base[len];
        len++;
    }
    buf[len] = '\0';

    /* Strip trailing .m2v if present */
    if (len >= 4U && ends_with_ci(buf, ".m2v")) {
        len -= 4U;
    }
    uint32_t el = 0;
    while (new_ext[el] && (len + el) < 63U) {
        buf[len + el] = new_ext[el];
        el++;
    }
    buf[len + el] = '\0';
    return find_member_by_base(buf);
}

static void parse_framefile_txt(uint32_t txt_off, uint32_t txt_size)
{
    if (txt_size == 0U) return;
    if (txt_size > 32768U) txt_size = 32768U;

    /* Parse line-by-line from SD sectors */
    char line[96];
    uint32_t lpos = 0;
    uint32_t pos  = 0;
    uint32_t cur_lba = 0xFFFFFFFFU;
    int first_line = 1;

    while (pos <= txt_size) {
        char ch = '\n';
        if (pos < txt_size) {
            uint32_t abs_p = txt_off + pos;
            uint32_t lba   = abs_p >> 9;
            if (lba != cur_lba) {
                tar_sd_read(lba, 1U);
                cur_lba = lba;
            }
            ch = (char)SD_BUF_BASE[abs_p & 511U];
        }
        pos++;

        if (ch == '\r') continue;
        if (ch != '\n') {
            if (lpos < 95U) line[lpos++] = ch;
            continue;
        }

        line[lpos] = '\0';
        lpos = 0;

        /* Trim leading spaces/tabs */
        uint32_t i = 0;
        while (line[i] == ' ' || line[i] == '\t') i++;
        if (line[i] == '\0' || line[i] == '#') continue;

        /* Daphne framefile line 0 is typically the relative subdir (e.g. "." or "./") */
        if (first_line) {
            first_line = 0;
            /* If first token is not a signed integer, skip this subdir header line */
            if (!((line[i] >= '0' && line[i] <= '9') || line[i] == '-')) {
                continue;
            }
        }

        /* Parse signed integer start_frame */
        int neg = 0;
        if (line[i] == '-') { neg = 1; i++; }
        if (!(line[i] >= '0' && line[i] <= '9')) continue;
        int32_t frame_num = 0;
        while (line[i] >= '0' && line[i] <= '9') {
            frame_num = frame_num * 10 + (int32_t)(line[i] - '0');
            i++;
        }
        if (neg) frame_num = -frame_num;

        while (line[i] == ' ' || line[i] == '\t') i++;
        if (line[i] == '\0') continue;

        /* Trim trailing whitespace from filename */
        uint32_t end = i;
        while (line[end] != '\0' && line[end] != ' ' && line[end] != '\t') end++;
        line[end] = '\0';

        const char *fname = basename_of(&line[i]);
        int mi = find_member_by_base(fname);
        if (mi < 0 || g_num_segs >= TAR_MAX_SEGS) continue;

        tar_seg_t *seg = &g_segs[g_num_segs++];
        /* Thayer's Quest: Daphne's framefile says -16, but in this film the picture number is the index
         * (docs/thayers_quest_voice.md): with -16 every search lands 16 pictures late. */
        if (frame_num == -16 && ((fname[0] | 32) == 't') && ((fname[1] | 32) == 'q' || (fname[1] | 32) == 'h')) frame_num = 0;   /* tq.m2v, thayers.m2v */
        seg->start_frame = frame_num;
        seg->m2v_off     = g_members[mi].data_off;
        seg->m2v_size    = g_members[mi].size;

        int oi = find_member_with_ext(fname, ".ogg");
        seg->ogg_off  = (oi >= 0) ? g_members[oi].data_off : 0U;
        seg->ogg_size = (oi >= 0) ? g_members[oi].size     : 0U;

        int di = find_member_with_ext(fname, ".m2v.dat");
        if (di < 0) di = find_member_with_ext(fname, ".dat");
        seg->dat_off  = (di >= 0) ? g_members[di].data_off : 0U;
        seg->dat_size = (di >= 0) ? g_members[di].size     : 0U;
    }

    /* Insertion-sort segments by start_frame ascending */
    for (uint32_t i = 1; i < g_num_segs; i++) {
        tar_seg_t key = g_segs[i];
        int j = (int)i - 1;
        while (j >= 0 && g_segs[j].start_frame > key.start_frame) {
            g_segs[j + 1] = g_segs[j];
            j--;
        }
        g_segs[j + 1] = key;
    }
}

/* The member table as laserdisc_setup.py writes it at the end of a film with many clips (tar_add_index there):
 * last member, its last sector right before the two zero blocks = "LDTARIDX", count, first table sector, size of
 * the .tar, sum of the table's bytes; the table = tar_member_t as it is here. Dragon's Lair has 589 members, and
 * one SD read each took 2.5 s at every start. Anything that does not fit: 0, and the headers are walked. */
static uint32_t rd32(const volatile uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint32_t load_member_table(uint32_t sc0_size)
{
    static const char magic[8] = { 'L', 'D', 'T', 'A', 'R', 'I', 'D', 'X' };
    if ((sc0_size & 511U) || sc0_size < 4096U) return 0U;
    uint32_t foot = (sc0_size >> 9) - 3U;
    tar_sd_read(foot, 1U);
    for (uint32_t i = 0; i < 8U; i++) if (SD_BUF_BASE[i] != (uint8_t)magic[i]) return 0U;
    uint32_t count = rd32(&SD_BUF_BASE[8]), lba = rd32(&SD_BUF_BASE[12]), sum = rd32(&SD_BUF_BASE[20]);
    uint32_t bytes = count * sizeof(tar_member_t);
    if (rd32(&SD_BUF_BASE[16]) != sc0_size || count == 0U || count > TAR_MAX_MEMBERS ||
        lba + ((bytes + 511U) >> 9) != foot) return 0U;

    volatile uint8_t *d = (volatile uint8_t *)g_members;
    for (uint32_t done = 0; done < bytes; lba += 8U) {
        uint32_t left = foot - lba;
        tar_sd_read(lba, left);
        for (uint32_t i = 0; i < 4096U && done < bytes; i++, done++) {
            uint8_t b = SD_BUF_BASE[i];
            d[done] = b;
            sum -= b;
        }
    }
    return sum ? 0U : count;
}

int tar_try_mount(uint32_t sc0_size)
{
    g_tar_active  = 0;
    g_num_members = 0;
    g_num_segs    = 0;

    if (sc0_size < 1024U) return 0;

    tar_sd_read(0U, 1U);
    /* Check POSIX ustar magic at offset 257 */
    if (!(SD_BUF_BASE[257] == 'u' && SD_BUF_BASE[258] == 's' &&
          SD_BUF_BASE[259] == 't' && SD_BUF_BASE[260] == 'a' &&
          SD_BUF_BASE[261] == 'r')) {
        return 0;
    }

    /* Walk tar headers across SC0 */
    uint32_t off = 0U;
    int txt_idx  = -1;

    g_num_members = load_member_table(sc0_size);
    int have_table = g_num_members != 0U;

    while (!have_table && off + 512U <= sc0_size && g_num_members < TAR_MAX_MEMBERS) {
        tar_sd_read(off >> 9, 1U);
        if (SD_BUF_BASE[0] == 0) break; /* end-of-archive zero block */

        uint32_t fsize = parse_octal(&SD_BUF_BASE[124], 12U);
        uint8_t  ftype = SD_BUF_BASE[156];

        if (ftype == 0 || ftype == '0') {
            tar_member_t *m = &g_members[g_num_members];
            uint32_t k = 0;
            for (; k < 63U && SD_BUF_BASE[k] != 0; k++) {
                m->name[k] = (char)SD_BUF_BASE[k];
            }
            m->name[k]  = '\0';
            m->data_off = off + 512U;
            m->size     = fsize;
            g_num_members++;
        }

        uint32_t padded = (fsize + 511U) & ~511U;
        off += 512U + padded;
    }

    for (uint32_t i = 0; i < g_num_members; i++) g_hash[i] = name_hash(basename_of(g_members[i].name));

    for (uint32_t i = 0; i < g_num_members && txt_idx < 0; i++) {
        if (ends_with_ci(g_members[i].name, ".txt")) txt_idx = (int)i;
    }
    if (txt_idx >= 0) {
        parse_framefile_txt(g_members[txt_idx].data_off, g_members[txt_idx].size);
    }

    if (g_num_segs > 0U) {
        g_tar_active = 1;
        return 1;
    }
    return 0;
}

int tar_is_active(void)
{
    return g_tar_active;
}

uint32_t tar_num_segments(void)
{
    return g_num_segs;
}

const tar_seg_t *tar_find_segment(int32_t disc_frame, int *out_seg_idx)
{
    if (g_num_segs == 0U) return NULL;
    uint32_t best = 0U;
    for (uint32_t i = 0; i < g_num_segs; i++) {
        if (g_segs[i].start_frame <= disc_frame) {
            best = i;
        } else {
            break;
        }
    }
    if (out_seg_idx) *out_seg_idx = (int)best;
    return &g_segs[best];
}

int tar_find_member(const char *base, uint32_t *off, uint32_t *size)
{
    int i = find_member_by_base(base);
    if (i < 0) return 0;
    *off  = g_members[i].data_off;
    *size = g_members[i].size;
    return 1;
}

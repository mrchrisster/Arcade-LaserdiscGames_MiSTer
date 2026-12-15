/*
 * vorbis_player.c — Integer Tremor (libvorbisidec) Ogg Vorbis player on RV32IMC
 *
 * Uses block-cached 4 KB SD reads via ov_callbacks (supporting both standalone
 * SC1 .ogg files and M5 .tar-embedded .ogg members at arbitrary byte offsets),
 * seeking to exact LaserDisc frame timestamps and feeding the 4096-word 44.1 kHz
 * hardware AUDIO_PCM_FIFO.
 */

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "mmio.h"
#include "vorbis_player.h"
#include "ivorbisfile.h"

extern void heap_reset(void);

typedef struct {
    uint32_t slot;
    uint32_t base_off;
    uint32_t size;
    uint32_t pos;
    /* 4 KB (8-sector) sector cache in DDR3 ram2 */
    uint32_t cache_lba;
    uint32_t cache_valid;
    uint8_t *cache_buf;
} ogg_sd_stream_t;

static ogg_sd_stream_t g_stream;
static OggVorbis_File  g_vf;
static int             g_open     = 0;
static int             g_channels = 2;
static int             g_section  = 0;
static int             g_eof      = 0;   /* ov_read hit the end of this .ogg */

/* Scratch PCM decode buffer (2048 bytes = 512 stereo 16-bit samples) in TCM */
static int16_t g_pcm_buf[1024];

/* Audio pump profile (40 MHz ticks), read and reset by vorbis_prof_take() */
static vorbis_prof_t g_prof = { .lvl_min = 0xFFFFU };

static void sd_read_blocks_local(uint32_t slot, uint32_t lba, uint32_t nsec)
{
    if (nsec == 0U) return;
    if (nsec > 8U)  nsec = 8U;
    uint32_t t0 = SYS_MTIME_LO;
    SD_LBA = lba;
    SD_CMD = (slot & 3U) | (((nsec - 1U) & 7U) << 2) | (1U << 8);
    while (SD_STATUS & SD_STAT_CPU_BUSY) {
        /* wait */
    }
    uint32_t dt = SYS_MTIME_LO - t0;
    g_prof.sd_ticks += dt;
    g_prof.sd_reads++;
    if (dt > g_prof.sd_max) g_prof.sd_max = dt;
}

uint32_t vorbis_stream_info(void)
{
    if (!g_open) return 0U;
    uint32_t k = g_prof.kbps > 1023U ? 1023U : g_prof.kbps;
    return (g_prof.sr << 12) | ((uint32_t)g_channels << 10) | k;
}

void vorbis_prof_take(vorbis_prof_t *out)
{
    *out = g_prof;
    uint32_t sr = g_prof.sr, kbps = g_prof.kbps;
    memset(&g_prof, 0, sizeof(g_prof));
    g_prof.lvl_min = 0xFFFFU;
    g_prof.sr = sr; g_prof.kbps = kbps;
}

static size_t cb_read(void *ptr, size_t size, size_t nmemb, void *datasource)
{
    ogg_sd_stream_t *st = (ogg_sd_stream_t *)datasource;
    size_t req = size * nmemb;
    if (req == 0U || st->pos >= st->size) return 0U;

    uint32_t rem = st->size - st->pos;
    if (req > rem) req = rem;

    uint8_t *out = (uint8_t *)ptr;
    size_t copied = 0U;

    while (copied < req) {
        uint32_t abs_pos = st->base_off + st->pos;
        uint32_t blk_lba = (abs_pos >> 9) & ~7U; /* 4 KB aligned (8 sectors) */
        uint32_t blk_off = abs_pos - (blk_lba << 9);

        if (!st->cache_valid || st->cache_lba != blk_lba) {
            sd_read_blocks_local(st->slot, blk_lba, 8U);
            /* Copy 4 KB from SD_BUF BRAM into DDR3 cache_buf */
            uint32_t *dst32 = (uint32_t *)st->cache_buf;
            for (uint32_t w = 0; w < 1024U; w++) {
                dst32[w] = SD_BUF_W32[w];
            }
            st->cache_lba   = blk_lba;
            st->cache_valid = 1U;
        }

        uint32_t avail = 4096U - blk_off;
        uint32_t take  = (uint32_t)(req - copied);
        if (take > avail) take = avail;

        memcpy(out + copied, st->cache_buf + blk_off, take);
        st->pos += take;
        copied  += take;
    }

    return copied / size;
}

static int cb_seek(void *datasource, ogg_int64_t offset, int whence)
{
    ogg_sd_stream_t *st = (ogg_sd_stream_t *)datasource;
    ogg_int64_t np = 0;
    if (whence == 0)      np = offset;                       /* SEEK_SET */
    else if (whence == 1) np = (ogg_int64_t)st->pos + offset;/* SEEK_CUR */
    else if (whence == 2) np = (ogg_int64_t)st->size + offset;/* SEEK_END */
    else return -1;

    if (np < 0) np = 0;
    if (np > (ogg_int64_t)st->size) np = (ogg_int64_t)st->size;
    st->pos = (uint32_t)np;
    return 0;
}

static long cb_tell(void *datasource)
{
    ogg_sd_stream_t *st = (ogg_sd_stream_t *)datasource;
    return (long)st->pos;
}

static int cb_close(void *datasource)
{
    (void)datasource;
    return 0;
}

static const ov_callbacks g_ov_cbs = {
    cb_read,
    cb_seek,
    cb_close,
    cb_tell
};

void vorbis_close(void)
{
    if (g_open) {
        ov_clear(&g_vf);
        g_open = 0;
    }
    AUD_CTRL = AUD_CTRL_FLUSH | AUD_CTRL_CLR_UR;
}

int vorbis_is_open(void)
{
    return g_open;
}

int vorbis_at_eof(void)
{
    return g_eof;
}

/*
 * fresh = 1 (a new mount): wipe the heap and the Tremor setup cache, then open, and decode from
 *   sample 0 once so the decode tables are built before the first gameplay seek.
 * fresh = 0 (the next clip of the same .tar): keep the heap and reuse the cached setup when this
 *   .ogg has the same setup header as the last one (see tremor/info.c), and skip the pre-decode,
 *   since vorbis_seek_and_prime() follows at once. If the open fails (e.g. a fragmented heap),
 *   retry once as a fresh open.
 */
int vorbis_open(uint32_t slot, uint32_t base_off, uint32_t size, int fresh)
{
    vorbis_close();

    if (size == 0U) return 0;

    for (int attempt = 0; attempt < 2; attempt++) {
        if (fresh || attempt) {
            vorbis_setup_cache_drop(0);   /* its memory goes with the heap */
            heap_reset();
        }

        g_stream.slot        = slot;
        g_stream.base_off    = base_off;
        g_stream.size        = size;
        g_stream.pos         = 0U;
        g_stream.cache_lba   = 0U;
        g_stream.cache_valid = 0U;
        g_stream.cache_buf   = (uint8_t *)DDR2_SECTOR_CACHE;

        int rc = ov_open_callbacks(&g_stream, &g_vf, NULL, 0, g_ov_cbs);
        if (rc < 0) {
            if (fresh || attempt) break;
            continue;
        }

        vorbis_info *vi = ov_info(&g_vf, -1);
        g_channels = (vi && vi->channels == 1) ? 1 : 2;
        g_prof.sr   = vi ? (uint32_t)vi->rate : 0U;
        g_prof.kbps = vi ? (uint32_t)(vi->bitrate_nominal / 1000) : 0U;
        g_section  = 0;
        g_eof      = 0;

        if (fresh || attempt) ov_pcm_seek(&g_vf, 0);

        g_open = 1;
        return 1;
    }
    g_open = 0;
    return 0;
}

static int push_pcm(long n);

/* Push decoded PCM chunk into hardware AUDIO_PCM_FIFO. Returns samples pushed. */
static int decode_and_push_chunk(void)
{
    if (!g_open) return 0;

    /* Leave headroom in 4096-word FIFO (wait if > 3584 samples buffered) */
    uint32_t lvl = AUD_STAT & 0x1FFFU;
    if (lvl > 3584U) return 0;

    if (lvl < g_prof.lvl_min) g_prof.lvl_min = lvl;
    int req_bytes = (g_channels == 1) ? 512 : 1024; /* 256 stereo frames */
    uint32_t t0 = SYS_MTIME_LO;
    long n = ov_read(&g_vf, (char *)g_pcm_buf, req_bytes, &g_section);
    uint32_t t1 = SYS_MTIME_LO;
    g_prof.dec_ticks += t1 - t0;
    if (t1 - t0 > g_prof.dec_max) g_prof.dec_max = t1 - t0;
    if (n < 0) g_prof.errs++;
    if (n == 0) { g_prof.eofs++; g_eof = 1; }
    if (n <= 0) return 0;
    int pushed = push_pcm(n);
    g_prof.push_ticks += SYS_MTIME_LO - t1;
    g_prof.frames += (uint32_t)pushed;
    return pushed;
}

static int push_pcm(long n)
{
    if (g_channels == 1) {
        int nsamp = (int)(n >> 1);
        for (int i = 0; i < nsamp; i++) {
            uint16_t s = (uint16_t)g_pcm_buf[i];
            while (AUD_STAT & AUD_STAT_FULL) { /* spin */ }
            AUD_DATA = ((uint32_t)s << 16) | (uint32_t)s;
        }
        return nsamp;
    } else {
        int nframes = (int)(n >> 2);
        for (int i = 0; i < nframes; i++) {
            uint16_t l = (uint16_t)g_pcm_buf[i * 2];
            uint16_t r = (uint16_t)g_pcm_buf[i * 2 + 1];
            while (AUD_STAT & AUD_STAT_FULL) { /* spin */ }
            AUD_DATA = ((uint32_t)r << 16) | (uint32_t)l;
        }
        return nframes;
    }
}

void vorbis_seek_and_prime(uint32_t req_frame, uint32_t disc_2997)
{
    if (!g_open) return;

    /* Compute exact 44,100 Hz target sample:
     *   29.97 fps (30000/1001): sample = frame * 44100 * 1001 / 30000 = frame * 147147 / 100
     *   23.976 fps (24000/1001): sample = frame * 44100 * 1001 / 24000 = frame * 147147 / 80
     */
    uint64_t num = (uint64_t)req_frame * 147147ULL;
    ogg_int64_t target_sample = (ogg_int64_t)(disc_2997 ? (num / 100ULL) : (num / 80ULL));

    AUD_CTRL = AUD_CTRL_FLUSH | AUD_CTRL_CLR_UR;
    g_eof = 0;
    ov_pcm_seek(&g_vf, target_sample);

    /* Prime AUDIO_PCM_FIFO until AUD_STAT_PRIMED (3072 samples) or EOF */
    int guard = 0;
    while (!(AUD_STAT & AUD_STAT_PRIMED) && guard < 64) {
        if (decode_and_push_chunk() == 0) break;
        guard++;
    }
}

int32_t vorbis_lag_samples(uint32_t req_frame, uint32_t disc_2997)
{
    if (!g_open || g_eof) return 0;
    uint64_t num = (uint64_t)req_frame * 147147ULL;
    ogg_int64_t target = (ogg_int64_t)(disc_2997 ? (num / 100ULL) : (num / 80ULL));
    ogg_int64_t played = ov_pcm_tell(&g_vf) - (ogg_int64_t)(AUD_STAT & 0x1FFFU);
    return (int32_t)(target - played);
}

void vorbis_pump(void)
{
    if (!g_open) return;
    uint32_t lvl = AUD_STAT & 0x1FFFU;
    if (lvl < 3584U) {
        decode_and_push_chunk();
    }
}

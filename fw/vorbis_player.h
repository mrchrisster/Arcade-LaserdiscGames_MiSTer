#ifndef VORBIS_PLAYER_H
#define VORBIS_PLAYER_H

#include <stdint.h>

/* Open an Ogg Vorbis stream at (slot, base_off, size). Returns 1 on success. */
int vorbis_open(uint32_t slot, uint32_t base_off, uint32_t size, int fresh);
long vorbis_setup_cache_hits(void);   /* tremor/info.c: clip switches that reused the decoded setup */

/* Close any active Ogg Vorbis stream and reset heap. */
void vorbis_close(void);

/* Returns 1 if a valid Ogg Vorbis stream is currently open. */
int vorbis_is_open(void);

/* Returns 1 once ov_read has reached the end of the open stream (cleared by open and seek). */
int vorbis_at_eof(void);

/* Seek to the PCM sample corresponding to file frame req_frame (23.976 or 29.97 fps),
 * flush AUDIO_PCM_FIFO, and prime until AUD_STAT_PRIMED (3072 samples) or EOF. */
void vorbis_seek_and_prime(uint32_t req_frame, uint32_t disc_2997);

/* Non-blocking decode pump: top up AUDIO_PCM_FIFO while not full (up to 1 packet). */
void vorbis_pump(void);
/* Audio behind the disc, in samples: where the disc is (req_frame, as vorbis_seek_and_prime
   takes it) minus what has actually played (decoded position less what is still in the FIFO).
   0 when no stream is open. */
int32_t vorbis_lag_samples(uint32_t req_frame, uint32_t disc_2997);

/* Pump profile since the last take, in 40 MHz ticks. */
typedef struct {
    uint32_t dec_ticks;   /* inside ov_read (includes SD waits) */
    uint32_t sd_ticks;    /* waiting on hps_io reads */
    uint32_t sd_reads;
    uint32_t sd_max;      /* longest single read */
    uint32_t push_ticks;  /* writing PCM to the FIFO */
    uint32_t frames;      /* stereo frames pushed */
    uint32_t dec_max;     /* longest single ov_read */
    uint32_t lvl_min;     /* lowest FIFO level seen before a decode */
    uint32_t errs;        /* ov_read < 0 (hole / bad page) */
    uint32_t eofs;        /* ov_read == 0 (end of stream) */
    uint32_t sr;          /* stream sample rate */
    uint32_t kbps;        /* nominal bitrate / 1000 */
} vorbis_prof_t;
void vorbis_prof_take(vorbis_prof_t *out);
/* Open stream: rate << 12 | channels << 10 | min(kbps, 1023); 0 when closed. */
uint32_t vorbis_stream_info(void);

#endif /* VORBIS_PLAYER_H */

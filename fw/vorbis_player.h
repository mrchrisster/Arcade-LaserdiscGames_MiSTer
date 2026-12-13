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

/* Seek to the PCM sample corresponding to file frame req_frame (23.976 or 29.97 fps),
 * flush AUDIO_PCM_FIFO, and prime until AUD_STAT_PRIMED (3072 samples) or EOF. */
void vorbis_seek_and_prime(uint32_t req_frame, uint32_t disc_2997);

/* Non-blocking decode pump: top up AUDIO_PCM_FIFO while not full (up to 1 packet). */
void vorbis_pump(void);

#endif /* VORBIS_PLAYER_H */

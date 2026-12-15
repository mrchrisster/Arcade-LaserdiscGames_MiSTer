/*
 * Singe engine <-> platform boundary.
 *
 * The engine (fw/singe/singe_engine.c + Lua 5.1) is a separate binary. On the core it is
 * linked at 0x20100000, loaded from the game's .tar into ram2 by the ROM's stage-2 loader and
 * entered as singe_main(hal). The ROM fills in this table; the engine never links against the
 * ROM. On a PC, fw/singe/host/host_main.c fills it in for testing.
 *
 * All coordinates are overlay pixels (SINGE_OVL_W x SINGE_OVL_H). The overlay is 8-bit
 * indexed: index 0 is transparent (the video shows through), 1..255 use the palette.
 */
#ifndef SINGE_HAL_H
#define SINGE_HAL_H

#include <stdint.h>

#define SINGE_HAL_VERSION 1
#define SINGE_OVL_W 360
#define SINGE_OVL_H 240

/* Singe 1 switch numbers (Daphne's SWITCH_* values, as the scripts define them).
 * hal->buttons() returns a bitmask with bit n set while switch n is held. */
enum {
    SINGE_SW_UP = 0, SINGE_SW_LEFT, SINGE_SW_DOWN, SINGE_SW_RIGHT,
    SINGE_SW_START1, SINGE_SW_START2, SINGE_SW_BUTTON1, SINGE_SW_BUTTON2, SINGE_SW_BUTTON3,
    SINGE_SW_COIN1, SINGE_SW_COIN2, SINGE_SW_SKILL1, SINGE_SW_SKILL2, SINGE_SW_SKILL3,
    SINGE_SW_SERVICE, SINGE_SW_TEST, SINGE_SW_RESET, SINGE_SW_SCREENSHOT, SINGE_SW_QUIT,
    SINGE_SW_PAUSE, SINGE_SW_CONSOLE, SINGE_SW_TILT, SINGE_SW_COUNT
};

struct singe_hal {
    uint32_t version;                 /* SINGE_HAL_VERSION */

    /* --- the game's .tar ------------------------------------------------------------------ */
    /* Find a member by its exact name (e.g. "singe/manifest.txt"). 0 = found. */
    int  (*member)(const char *name, uint32_t *offset, uint32_t *size);
    /* Read len bytes at a byte offset in the tar. Returns bytes read. */
    uint32_t (*read)(uint32_t offset, void *buf, uint32_t len);

    /* --- disc (the existing m2v/ogg player) ------------------------------------------------ */
    void (*disc_search)(int32_t frame);   /* seek, then hold (paused) on that frame */
    void (*disc_play)(void);              /* play from the current frame */
    void (*disc_pause)(void);             /* hold; called every update while paused: must be cheap */
    void (*disc_stop)(void);              /* blank the video */
    int32_t (*disc_frame)(void);          /* disc frame now on screen */

    /* --- overlay ---------------------------------------------------------------------------- */
    uint8_t *(*overlay_back)(void);       /* the buffer to draw this update into (W*H bytes) */
    void (*overlay_flip)(void);           /* show the back buffer from the next vblank */
    void (*set_palette)(const uint8_t rgb[768]);
    /* Wait until it is time for the next update (one per video frame). Returns at once on a
     * PC when running as fast as possible. */
    void (*wait_frame)(void);

    /* --- sound ------------------------------------------------------------------------------ */
    /* Mix a one-shot stereo s16 sample (44.1 kHz) into the audio output. Returns a voice
     * number >= 0, or -1 if every voice is busy. The data stays valid until it finishes. */
    int  (*pcm_play)(const int16_t *stereo, uint32_t frames);

    /* --- input ------------------------------------------------------------------------------ */
    uint32_t (*buttons)(void);            /* bit n = SINGE switch n held */
    void (*mouse)(int16_t *x, int16_t *y);/* gun / mouse position in overlay pixels */

    /* --- misc ------------------------------------------------------------------------------- */
    uint32_t (*millis)(void);             /* free-running milliseconds */
    void (*log)(const char *s);           /* debug text (trace ring / console) */

    void *heap;                           /* memory for the Lua heap, assets and buffers */
    uint32_t heap_size;

    /* --- saves (optional: leave NULL for none; appended, so older HAL tables still fit) ----- */
    /* A small persistent area, e.g. the core's NVRAM, for the scripts' settings and high
     * scores. save_load copies up to max bytes into buf and returns the length (0 = empty);
     * save_store keeps len bytes, to be written to the SD card. The engine owns the format. */
    uint32_t (*save_load)(void *buf, uint32_t max);
    void (*save_store)(const void *buf, uint32_t len);

    /* --- audio during long updates (optional: NULL for none; appended) ------------------- */
    /* Keep the disc audio and the effects fed. The engine calls it from a Lua count hook, so
     * a long script update cannot starve the audio FIFO (each underrun inserts silence). */
    void (*pump)(void);
};

/* Engine entry point. Returns only on a fatal error (after logging it). */
void singe_main(const struct singe_hal *hal);

#endif

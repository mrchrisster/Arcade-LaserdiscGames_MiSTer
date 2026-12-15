/*
 * singe_rom.h — what the ROM firmware hands a Singe engine loaded from the .tar.
 *
 * If the mounted .tar holds singe/engine.bin, the ROM copies it to SINGE_LOAD_ADDR
 * in DDR3 ram2, invalidates the I-cache and calls its first word as
 *     void entry(const struct singe_rom_api *rom);
 * which never returns. The engine must call rom->service() often (at least once a
 * video frame): it is one pass of the ROM main loop -- disc seeks, Tremor audio,
 * SD mount events. Everything else (overlay, input, PCM mixing) the engine drives
 * through MMIO itself.
 */
#ifndef SINGE_ROM_H
#define SINGE_ROM_H
#include <stdint.h>

#define SINGE_LOAD_ADDR   0x20480000UL   /* engine image, 1 MB max            */
#define SINGE_LOAD_MAX    0x00100000UL
#define SINGE_ROM_MAGIC   0x53524F31UL   /* 'SRO1'                            */

struct singe_rom_api {
    uint32_t magic;
    uint32_t version;                                   /* 1 */
    void (*service)(void);
    /* Look up a .tar member by basename (case-insensitive): byte offset in SC0 and size. */
    int  (*tar_member)(const char *base, uint32_t *off, uint32_t *size);
    /* Version 2: keep the audio FIFO fed (one Tremor chunk if it has room). Safe to call
     * any time the engine is running, e.g. from a Lua hook during a long update; it does no
     * seeks and no mount handling, unlike service(). */
    void (*pump)(void);
};

#endif

#ifndef LDCHD_H
#define LDCHD_H

#include "../../file_io.h"

// Arcade-LaserdiscGames CHD core support:
// Runs a dedicated feeder thread while a LaserdiscGames / LaserdiscGamesCHD
// core is active. Decodes mono FLAC audio + maps compressed avhu video,
// AVLD VBI table, and PIC2FLD LUT into shared DDR3 at 0x3800_0000.
// Stays completely idle (0 I/O, 0 DDR3 writes) when the MPEG-2 core is loaded.

char is_ldchd();
int  ldchd_mount_hook(int index, const char *name, fileTYPE *f, int *writable);
void ldchd_poll();

#endif

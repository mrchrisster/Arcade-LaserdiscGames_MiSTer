#ifndef TAR_VLDP_H
#define TAR_VLDP_H

#include <stdint.h>

#define TAR_MAX_MEMBERS  1024U
#define TAR_MAX_SEGS     512U

typedef struct {
    int32_t  start_frame;   /* LaserDisc start frame (signed, supports negative leader) */
    uint32_t m2v_off;       /* byte offset of .m2v inside SC0 .tar */
    uint32_t m2v_size;      /* byte size of .m2v */
    uint32_t ogg_off;       /* byte offset of matching .ogg (0 if none) */
    uint32_t ogg_size;      /* byte size of matching .ogg */
    uint32_t dat_off;       /* byte offset of optional .m2v.dat (0 if none) */
    uint32_t dat_size;      /* byte size of optional .m2v.dat */
} tar_seg_t;

/* Returns 1 if SC0 starts with a POSIX ustar .tar header and at least 1 segment
 * was parsed from its embedded Daphne .txt framefile; 0 for raw single-file .m2v. */
int tar_try_mount(uint32_t sc0_size);

/* Returns 1 if currently mounted media is a multi-file .tar archive. */
int tar_is_active(void);

/* Resolve disc_frame to a segment index (0..num_segs-1) and return pointer to tar_seg_t. */
const tar_seg_t *tar_find_segment(int32_t disc_frame, int *out_seg_idx);

/* Return number of parsed framefile segments. */
uint32_t tar_num_segments(void);

/* Look up a member by basename; 1 and its SC0 byte offset/size if found. */
int tar_find_member(const char *base, uint32_t *off, uint32_t *size);

#endif /* TAR_VLDP_H */

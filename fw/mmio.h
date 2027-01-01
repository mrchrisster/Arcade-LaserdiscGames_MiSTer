#ifndef MMIO_H
#define MMIO_H

#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(addr))
#define REG8(addr)  (*(volatile uint8_t  *)(addr))

/* DDR3 ram2 Arena (RV32 0x2000_0000 -> phys 0x3100_0000, 16 MB) */
#define DDR2_BASE           0x20000000UL
#define DDR2_VORBIS_HEAP    0x20080000UL  /* 1 MB: Tremor heap & codebooks (M4) */
#define DDR2_FRAME_POS      0x20180000UL  /* 1 MB: uint32_t frame_pos[262144] */
#define DDR2_SECTOR_CACHE   0x20280000UL  /* 2 MB: .m2v/.ogg/.tar buffers */
#define MAX_FRAME_POS       262144U
#define DDR2_M3TARGET       0x20D00000UL  /* 1 MB: M.A.C.H. 3 target data (m3target.bin, 949 KB) */
#define DDR2_GPWSOUND       0x20E00000UL  /* 256 KB: GP World sound samples (gpwsound.bin); GP DDR port byte 0x1E00000 */

/* SYS MMIO (0x4000_0000) */
#define SYS_MTIME_LO        REG32(0x40000000UL)
#define SYS_MTIME_HI        REG32(0x40000004UL)
#define SYS_DBG_SCRATCH     REG32(0x40000008UL)
#define SYS_DCACHE_INV      REG32(0x4000000CUL)  /* bit0: D-cache, bit1: I-cache invalidate */

/* SD_CTRL MMIO (0x4000_0100) */
#define SD_STATUS           REG32(0x40000100UL)
#define SD_CMD              REG32(0x40000104UL)
#define SD_LBA              REG32(0x40000108UL)
#define SD_SIZE0_LO         REG32(0x40000110UL)
#define SD_SIZE0_HI         REG32(0x40000114UL)
#define SD_SIZE1_LO         REG32(0x40000118UL)
#define SD_SIZE1_HI         REG32(0x4000011CUL)
#define SD_SIZE2_LO         REG32(0x40000120UL)
#define SD_SIZE2_HI         REG32(0x40000124UL)
#define SD_BUF_BASE         ((volatile uint8_t  *)0x40001000UL)
#define SD_BUF_W32          ((volatile uint32_t *)0x40001000UL)

#define SD_STAT_MOUNTED_0   (1U << 0)
#define SD_STAT_MOUNTED_1   (1U << 1)
#define SD_STAT_MOUNTED_2   (1U << 2)
#define SD_STAT_EVT_0       (1U << 3)
#define SD_STAT_EVT_1       (1U << 4)
#define SD_STAT_EVT_2       (1U << 5)
#define SD_STAT_CPU_BUSY    (1U << 8)
#define SD_STAT_DMA_ACTIVE  (1U << 9)

/* MPEG_CTRL MMIO (0x4000_0200) */
#define MPEG_STAT           REG32(0x40000200UL)
#define MPEG_CMD            REG32(0x40000204UL)
#define MPEG_DMA_LBA        REG32(0x40000208UL)
#define MPEG_DMA_OFF        REG32(0x4000020CUL)
#define MPEG_DMA_MAX        REG32(0x40000210UL)
#define MPEG_HDR_LEN        REG32(0x40000214UL)
#define MPEG_PAUSE_CTRL     REG32(0x40000218UL)
#define MPEG_DBG_SEEK       REG32(0x4000021CUL)  /* r: decoder state for a preroll timeout (mpeg2video dbg_seek) */
#define MPEG_HDR_RAM_BASE   0x40000300UL

#define MPEG_STAT_PCNT(s)        (((s) >> 8) & 0x3FU)   /* hidden pictures still to come */
#define MPEG_STAT_PREROLL_DONE   (1U << 0)
#define MPEG_STAT_PREROLL_ACT    (1U << 1)
#define MPEG_STAT_BUSY           (1U << 2)
#define MPEG_STAT_DMA_BUSY       (1U << 3)
#define MPEG_STAT_VIDEO_LIVE     (1U << 4)
#define MPEG_STAT_DMA_EOF        (1U << 5)
#define MPEG_STAT_DISP_QUIESCED  (1U << 6)   /* display scan paused at a field boundary, no read in flight */
#define MPEG_PAUSE_FW            (1U << 0)
#define MPEG_PAUSE_AUTO_LINEAR   (1U << 1)
#define MPEG_PAUSE_QUIESCE       (1U << 2)   /* seek hold: stop starting display field scans */
#define MPEG_PAUSE_KEEP          (1U << 3)   /* seek hold: soft flush spares the display path */

#define MPEG_CMD_SOFT_FLUSH      (1U << 0)
#define MPEG_CMD_VBUF_FLUSH      (1U << 1)
#define MPEG_CMD_CDC_FLUSH       (1U << 2)
#define MPEG_CMD_PREROLL_LOAD    (1U << 3)
#define MPEG_CMD_DMA_START       (1U << 4)
#define MPEG_CMD_DMA_STOP        (1U << 5)
#define MPEG_CMD_PREROLL_SHIFT   8U
#define MPEG_CMD_DMA_INJECT_HDR  (1U << 14)
#define MPEG_CMD_DMA_APPEND_END  (1U << 15)

/* LD_BOARD_IF MMIO (0x4000_0400) */
#define LD_STAT             REG32(0x40000400UL)
#define LD_CTRL             REG32(0x40000404UL)
#define LD_SEEK_FRAME       REG32(0x40000408UL)
#define LD_LEADER_OVR       REG32(0x4000040CUL)  /* MRA disc-offset override: [16]=valid, [15:0]=frame */
#define LD_LEADER_OVR_VALID (1U << 16)
#define LD_CLIP_END         REG32(0x40000414UL)  /* last disc frame of the loaded clip (0 = unknown) */
#define SINGE_MOUSE         REG32(0x40000418UL)  /* wrapping PS/2 delta sums: [27:16] Y (up +), [11:0] X */
#define SINGE_BTN           REG32(0x4000041CUL)  /* [22:19] CRT scale k, [18:16] mouse M/R/L, [15:0] MiSTer joystick 0 */
#define OVL_CTRL            REG32(0x40000424UL)  /* w: [0] enable, [1] front buffer (0 = A, 1 = B)
                                                  * r: [15:8] field counter, [2] buffer shown, [1:0] as written */
#define OVL_PAL             REG32(0x40000428UL)
#define SINGE_BTN_LATCH     REG32(0x40000430UL)
#define LD_SQUELCH          REG32(0x40000434UL)
#define LD_DBG_OP           REG32(0x40000438UL)  /* last transport action: [31:24] count, [20:17] op, [16:0] arg */
#define LD_DBG_HOST         REG32(0x4000043CUL)  /* last non-FF byte the game sent: [31:24] count, [7:0] byte */  /* LD-V1000 firmware {video, audio[1:0]} squelch */  /* r: buttons pressed since the last read (read clears) */
#define SAVE_REQ            REG32(0x4000042CUL)  /* w: ask MiSTer Main to save the NVRAM now */
#define SINGE_NVRAM         ((volatile uint32_t *)0x40002000UL)  /* 4 KB save area (MRA nvram index 4) */  /* w: [31:24] palette index, [23:0] RGB */
#define SINGE_ANALOG        REG32(0x40000420UL)  /* joystick 0 left stick: Y [15:8], X [7:0], -127..127 */
#define TGT_BUF             ((volatile uint32_t *)0x40003000UL)  /* w: M.A.C.H. 3 target buffer, 2 banks x 256 words */
#define TGT_CTRL            REG32(0x40000440UL)  /* w: [1] bank, [0] 1 = a new packet is in that bank */
#define LD_DIRECT           REG32(0x40000410UL)  /* Singe: [20:17] transport op, [16:0] arg */
#define LDX_OP_SEARCH       1U
#define LDX_OP_PLAY         2U
#define LDX_OP_STOP         4U

#define LD_STAT_SEEK_PEND   (1U << 17)
#define LD_STAT_PLAYING     (1U << 18)
#define LD_STAT_PAUSE_CPU   (1U << 19)
#define LD_STAT_SEEK_HOLD   (1U << 20)

#define LD_CTRL_CLR_SEEK    (1U << 0)
#define LD_CTRL_SET_VRDY    (1U << 1)
#define LD_CTRL_CLR_VRDY    (1U << 2)
#define LD_CTRL_SET_FPS     (1U << 3)
#define LD_CTRL_FPS_2997    (1U << 4)
#define LD_CTRL_SET_LEADER  (1U << 5)
#define LD_CTRL_LEADER_SH   8U

/* AUDIO_PCM_FIFO MMIO (0x4000_0500) */
#define AUD_STAT            REG32(0x40000500UL)
#define AUD_CTRL            REG32(0x40000504UL)
#define AUD_DATA            REG32(0x40000508UL)
#define SFX_DATA            REG32(0x4000050CUL)  /* Singe effects: push one stereo sample, [31:16] R [15:0] L */
#define SFX_LEVEL           REG32(0x40000510UL)  /* samples queued in the effects FIFO (0..2047) */

#define AUD_STAT_FULL       (1U << 13)
#define AUD_STAT_PRIMED     (1U << 14)
#define AUD_STAT_UNDERRUN   (1U << 15)
#define AUD_CTRL_FLUSH      (1U << 0)
#define AUD_CTRL_CLR_UR     (1U << 1)

/* IOCTL Injector MMIO (0x4000_0600) — self-contained .tar ROM/DIP loader */
#define IOCTL_CTRL          REG32(0x40000600UL)
#define IOCTL_ADDR          REG32(0x40000604UL)
#define IOCTL_DATA          REG32(0x40000608UL)
#define IOCTL_STAT          REG32(0x4000060CUL)

#define IOCTL_DL            (1U << 0)
#define IOCTL_SELF_RST      (1U << 16)
#define IOCTL_BUSY          (1U << 0)
#define IOCTL_HPS_DIP_VALID (1U << 1)
#define IOCTL_HPS_DL        (1U << 2)
#define IOCTL_MRA_PROG      (1U << 3)

#endif /* MMIO_H */

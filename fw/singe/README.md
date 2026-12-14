# Singe engine (work in progress)

Runs Singe 1 games, such as the American Laser Games set (Mad Dog McCree and others, as
RDG2010's "ALG Collection for SINGE"), on the LaserdiscGames core. The game's Lua scripts drive
the core's existing m2v/ogg disc player and draw an 8-bit 360x240 overlay on top of the video.

| File | What it is |
|------|------------|
| `singe_hal.h` | The boundary to the platform: a table of function pointers (tar access, disc, overlay, sound, input, clock, log, heap). The core's ROM fills it in and calls `singe_main(hal)`. |
| `singe_engine.c` | The engine: Lua 5.1 bindings for the Singe API, manifest, sprite, font and sound loading, the blitter and text drawing, `io`/`os` stand-ins, a heap allocator and the main loop. No platform code. |
| `host/` | A PC harness (`make`): runs a packed game `.tar` with a simulated disc and scripted input, and writes the overlay as PNG files plus a log of disc commands. |

Lua comes from `fw/lua-5.1.5`, built with `-DLUA_FLOAT32` (single-precision numbers, as on the
core's RV32, which has no FPU).

## Data

The game `.tar` holds the framefile first, then the converted Singe data under `singe/`
(written by `releases/scripts/convert_singe.py`), then the clips:

- `singe/manifest.txt`: `entry=`, `overlay=`, `sprite=`, `font=`, `sound=` lines
- `singe/pal.bin`: 256 RGB888 colours; index 0 is transparent
- `singe/spr/*.spr`, `singe/fnt/*.fnt`, `singe/snd/*.pcm`: sprites, 1-bpp font atlases, 44.1 kHz stereo sounds
- `singe/lua/*`: the scripts, plus any settings file they read (Mad Dog reads `maddog.cfg`)

Scripts name files by their Daphne path (`singe/ALG/maddog/shot.wav`); the engine matches by
file name only.

## Status

Tested on a PC with Mad Dog McCree:

- Its disc commands match the reference run of the original scripts (`tools/singe_host.lua`) exactly: 300 s of attract, coin, start and play.
- Attract loops fully. The overlay draws the crosshair, lives, score and bullets, the credits text and the high-score table.
- The engine runs clean under AddressSanitizer and UBSan.
- Memory: 4.3 MB after loading, 4.7 MB peak, including 1.5 MB of sounds.

Not yet on hardware: the core needs the I-cache, the stage-2 loader, the overlay plane and the
sound mixer before the engine can run there.

Behaviour that copies Singe 1:

- API calls with non-number arguments are ignored. Mad Dog selects one font through a misspelt variable.
- `discPause()` only reaches the player when the disc is moving. Scripts call it every frame while paused.
- If a frame does not call `overlayClear()`, it draws on top of the last frame shown.

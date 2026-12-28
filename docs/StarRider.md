# Star Rider (Williams, 1984)

Core `StarRider.sv`, revision StarRider. It uses the Freedom Fighter boards (`rtl/boards/freedomfighter`, see ARCHITECTURE.md) with `star_rider` / `EXT_ROM` set, and its own parts in `rtl/boards/starrider`.
Sources: the schematics and manual in `schematics/` and `manuals/`, and the program ROMs. No address or connection comes from an emulator.

## What differs from Freedom Fighter

| Part | Star Rider |
|---|---|
| CPU board | same board; U8 (0000), U26 (4000), U45 (8000) on page 0, U15 on page 4, U52 E000 |
| VGG | same board, plus the biphase decoder of sheet 5 at CB00-CB7F; zoom limit line B4 |
| Image ROMs | U4-U13 and U19-U27, pages 0-9; text ROM U46 when CS TOP is selected |
| Sound | U11 only; four level controls: C380, C400 (channel 1 front, rear), C480, C500 (channel 2), mixed to stereo |
| PIF | 16-8887: 6809E, 2K RAM, 4K ROM, one 6821, a 4 ms interrupt |
| Player | Pioneer PR-8210-A: serial commands and direct track jumps |

## Biphase codes

- One bit is 2 us, 1 = dark then bright. 24 bits per line go to three bytes, first bit first.
- Bytes 0-2 are the player's picture number (`F8` + five digits) from line 11 of VGG field 0. The hardware reads it in that field only, so a disc frame starts with field 0, the upper lines.
- Bytes 3-44 come from the last 14 picture lines (VGG lines F1-FE, disc rows 226-239). They describe the track.
- The program (U8 0036-01D2) wants bit 7 set in the first byte of each line, inverts bit 7 of 8 bytes, and wants the sum of the 42 bytes to end in AA. Bytes 3-4 are an index to the road's centre (01D4). The names of the other fields are not known.

## PIF

- Memory: 0000 RAM, 2000 interrupt enable, 4000 interrupt acknowledge, 8000 6821, E000-FFFF ROM.
- Port B: 0 jump, 1 direction, 2 jump control, 3 remote control enable, 4 remote pulse, 5 STAND BY, 6 field, 7 VREF; CB1 squelch.
- Commands from the main CPU: 02 = restart (needed once: only then does the board acknowledge each byte), 03 + 16-bit number = search, 04 + signed 16-bit speed in hundredths (at most 4x either way), 0D-10 = move the still picture once by +1 to +4 frames, 11 and 12 = by -1 and -2. The main program corrects a search that ends a few frames off with those. All motion is jumps while the disc keeps playing.
- In a race the main program does not use the speed command: the PIF's speed word stays 0. Once a turn it adds a step (A137, from a table at 0750, at most 4 frames) to its position (A130-A132, 8 bits after the point) and sends the PIF the whole frames to jump (0701-074C, sent through 1C1F).

## Loading the film at speed

At top speed the film passes at up to 120 frames a second, but only 30 are shown, and MiSTer delivers 45 to 50. `sr_ahead.sv` therefore watches the writes to A132, A137 and A138 and works out which frames come next; `ff_disc_stream` loads only those. A skipping read takes about 32 ms per frame (22 in sequence), hardly less than the 33 ms a turn lasts. So in this mode the loader leaves out a frame that is due at once, finishes half-loaded frames that are still ahead, and shows the nearest loaded frame if the right one is missing (yellow in the status bar). Logged on the MiSTer over 693 turns of a race at speed: every forecast right, also 20 turns ahead, and no picture missed. (Screenshots use the same card and processor; while many are being taken, pictures are missed.) The number of turns between the sum and the jump is found by comparing guesses with what happens.

## ROM download (index 0)

04000 U52, 06000 PROMs U74, 06400 U10, 06800 U11, 06C00 U114, 08000 PIF U3, 1A000 sound U11, 20000 image pages 0-9 (32K each), 6C000 U46, 6E000 U45, 70000 U8, 74000 U26, 78000 U15, four fill bytes.

## Best guesses

| Point | Choice | What would change it |
|---|---|---|
| SR-01 Player spin-up | 6 s | service manual or a video of a machine |
| SR-02 Search time | 600 ms + distance / 16 ms (4 s across the disc); the PIF needs to see the lamp lit 150, 300 or 450 ms after the last key | the same |
| SR-08 VREF pulse | the vertical blanking, lines 1-20; it must last past line 14, because the PIF is busy with the jump until line 12 | a trace of a real player |
| SR-03 STAND BY lamp | flashes 4 times a second; the PIF only needs less than 0.4 s between flashes | the same |
| SR-04 Picture during a search | black, SQUELCH low | the same |
| SR-05 Biphase decoder | behaviour, not the single gates of sheet 5 | codes misread on the real film |
| SR-06 Upright jumper W7 | open | cabinet-dependent behaviour |
| SR-07 HI/LO input | high (open) | the manual's wiring list |
| SR-09 Film position | left edge at pixel 17 of 720, so the middle of the film lies where NTSC has it | a photo of a machine: the mirror between the panels |
| SR-10 Lowest lines | black from line 224: they show the track codes and scratch text of the game. Menu "Lowest Lines" shows them | a photo of a machine without bezel |

## The film

No film is included. `tools/sr/make_disc.py` converts the 760x488 capture in the MAME CHD (`chdman extractld`); disc frame = picture + 1. The first field is the upper one; the capture does not say so, and until 2026-12-24 the converter had the two fields swapped, which made edges jagged on a CRT. After disc frame 4000, 99.8 % of the pictures have a track code with a good sum.
`tools/sr/make_test_disc.py` draws a road with frame numbers and valid codes. It is only for tests: the road does not match the game.

## Set up with the script

**1. Copy the release onto the MiSTer's SD card**, so that `_Arcade` and `Scripts` merge with the folders already there: the core (`_Arcade/cores`), the launcher (`_Arcade`), and `ff_starrider_setup.py`, `ff_starrider_setup.sh` and the folder `ff_starrider_tools` (`Scripts`).

**2. Add your own files.** ROMs and film are not included.

| Copy | To |
|---|---|
| `starrider.zip`, still zipped | `games/mame` |
| the film, `starrider.chd` (MAME's) | `games/LaserdiscGames` |

**3. Run the script on a computer** with the card in it (or over the network). It needs [Python](https://www.python.org/downloads/) 3.7 or newer and [ffmpeg](https://ffmpeg.org/download.html) 5.1 or newer, and `chdman`, which comes with MAME. Both programs may lie next to the script. Unpacking the film takes 28 GB of temporary space; the script looks for a drive with room, or takes `--temp DIR`.

    python ff_starrider_setup.py                        looks for the card, or asks for it
    python ff_starrider_setup.py --sd E:\               name it yourself, also \\MiSTer\sdcard or /Volumes/MiSTer_Data

It checks the ROMs, converts the film, packs both into `games/StarRider/Star Rider.tar` and puts the launcher into **Arcade > _Laserdisc Games**. Running it again does only what is new. `--dry-run` only checks. If the film is somewhere else, name its folder with `--games DIR`.

The MiSTer itself is too slow to convert the film. From its Scripts menu the script can only pack a film that is already converted (`StarRider.ffd`).

If the game starts but the screen stays black, pick the `.tar` by hand with "Load Game (.tar)" in the menu (F12).

### By hand

    python tools/sr/make_mra.py roms/starrider/extracted idx0.bin
    python tools/sr/make_disc.py film.avi StarRider.ffd
    python tools/ff/pack_tar.py "Star Rider.tar" idx0.bin StarRider.ffd starrider.zip

## Checked on a MiSTer (2026-12-24)

Attract mode, coins, start, countdown and the first part of a race with the real film: opponents follow the road, the mirror, score and speed work. By screenshots.

**Sound.** The sound program takes commands through FIRQ and refills its FIFOs through IRQ, unlike Freedom Fighter's. All 24 commands (00-17) are read; about 15 make a sound, the rest control running sounds. A race recorded on the MiSTer has the start sounds, the countdown and the engine, whose pitch follows the speed (command 03), without clipping. The film is silent for about four fifths of its length: sound comes in 18 short passages between frames 7920 and 31680, none before. So most of what is heard in a race comes from the sound board. Not yet judged by ear.

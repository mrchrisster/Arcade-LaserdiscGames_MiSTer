# Open points and best guesses

On 2026-12-23 the user decided that unclear points are settled by best guess. Each entry gives the choice made, its basis, and what would show that it is wrong. None of them stops Phase 2.

## Open

### B-01 Jumps every 4 to 6 frames (works on hardware)

- **Problem:** the scenes are interleaved on the disc, with 6,434 jumps between runs. The player hides a jump in the vertical blank. `ffr.m2v` has a keyframe only every 15 pictures.
- **Choice (Phase 5):** a new file with every field compressed on its own, 96 KB per frame with its sound (first 48 KB), read ahead through the scene table into DDR3 and decoded while it is drawn (ARCHITECTURE 7.1, 7.2). This replaces the earlier plan with all-keyframe MPEG-2.
- **Needed from the card:** about 2.5 MB/s on average (1.5 with the first format). Inside a scene the loader is many frames ahead. A new scene has at least 32 ms warning, and a frame takes up to 6 requests of 16 KB.
- **Simulated:** 3 ms per request and 2.3 MB/s is enough.
- **Measured on the test MiSTer (2026-12-24):** the card gives 21 MB/s by itself, but MiSTer's own program hands the core only about 5.1 MB/s; attract mode and several minutes of play ran on. Missed pictures were not counted. The OSD item "Show Read-Ahead" draws a green bar for the frames in memory; it turns red when a picture came too late.
- **If it is too slow:** smaller slots, or loading the first frames of all 532 scenes when the core starts.
- **Quality:** the pictures are compressed a second time, from the MPEG-2 file. A better source would only need a new `.ffd`.

### B-02 Player commands `01 00 FF` and `03 FF 03` (answered)

- The player's own firmware (`roms/at-6-1_a.bin`, CRC E11B3C8D, disassembled with `tools/ff/dis8049.py`) decodes them. `01 00 FF` pulses port line P17 and restarts the main program (014D, 0161). `03 FF 03` is not a known command and only sets an error flag (011E).

### B-03 Audio commands, group `02` (answered)

- `02 mask value` (0170): the mask picks bits of output port 0, the value sets them. Bit 0 = video on, bit 1 = audio 1 on, bit 2 = audio 2 on.
- `02 07 00` mutes picture and sound, `02 06 00` mutes both sound channels, `02 07 03` is picture and channel 1, `02 07 05` is picture and channel 2.

### B-04 Main CPU cycles per line
- **Problem:** 61, 62 or 63 cycles, depending on the width of the disc's sync pulse after the VGG input filter.
- **Choice:** 4.7 us, the NTSC standard, which gives 61. It is a parameter.
- **Basis:** both filter capacitors as drawn (2 nF with 2.4K) pass a full 4.7 us pulse. With only one fitted the pulse would be about 3.2 us, giving 62.
- **Effect:** at most 3% in CPU speed. The game is paced by PIF messages, not by cycle counts.

### B-05 SC2 blitter speed (answered)
- 1 us per byte, 2 us with the slow bit, as sheets 1 and 2 require (ARCHITECTURE 4.5).
- **Still a guess:** the start adds 1 to 2 us, and a width or height of 0 counts as 1, as in MAME.

### B-06 Disc picture while the expander is off
- **Problem:** the output latch path with the counters stopped was not traced gate by gate.
- **Choice:** the disc passes through at normal size without the one-line delay.
- **Basis:** the write counter's enable is off, and the hardware switches the expander off for the bottom of every screen, where the picture must still be shown.
- **Seen on hardware (2026-12-24):** in the steering scenes the picture is zoomed above line 180 and normal below, so figures are cut in two. The limit is on the Star Rider schematic (U61, U77: line > B4h, S), where the dashboard began.
- **Choice (2026-12-24):** the zoom covers the full height; the OSD item "Zoomed Scenes" brings back the limit at B4.
- **Basis:** the film of these scenes is squeezed to half width over its full height (seen in the screenshots: the hero's legs below the line are half as wide as the body above). The program also moves its graphics with the stretched picture at any height while the zoom is on (E6FA-E726), without a test for line B4. One of the makers says the Star Rider boards were modified (http://my-cool-projects.blogspot.com/2021/09/freedom-fighter-information-from-david.html), but not how.
- **Confirmed (2026-12-25):** a video of the real prototype (California Extreme 2007, https://www.youtube.com/watch?v=PMUfE1RkXio) shows picture 5873 of `ffr.m2v` at 40.0 s. The hero's legs cross line B4 whole and at double width, and the ground below fits the zoomed film, not the normal one. Landmarks in the same street at 37.8 s give 1.56 across and 0.75 down against the film, a ratio of 2.1.
- **Still a guess:** the exact limit, F4, just below the picture. Some limit must remain, because the pan position is latched when the zoom switches on (section 5 of ARCHITECTURE).

### B-07 Analog levels
- **Problem:** the scan gives resistor values, not the real loudness or colour levels.
- **Choice:** compute both from the resistor networks. The colour formula is `colour * luminance`, linear.
- **Sound mix:** the sound board amplifies the disc 3.3 times (330K / 100K). The player gives 0.65 V rms at full modulation (service manual), so the disc can reach 6.1 V peak to peak against 3.8 V from a DAC: up to 1.6 times as loud. The film files peak at only 26 % of full scale, so the disc is doubled and the boards are halved, which makes their peaks about equal. The real balance depends on two level pots (VR2, VR3) and on how loud the film was captured, so this stays a guess. The OSD can change both.
- **Attenuators:** the table in `ff_sound` comes from `tools/ff/attenuator.py` and includes a load of 5.8K for the mixer.

### B-08 Joystick direction (answered)
- **Y axis (Phase 2):** 0 is the top. The setup menu lists its answers from top to bottom and picks the upper one for low values.
- **X axis (Phase 4):** 0 is the left. The program puts the sight at column `7 + X * 92h / 100h` and line `20h + Y * C0h / 100h` (E29A-E2AA). The expander's pan falls as X grows (E2C1-E2D4), which moves the window to the right, so both agree.
- **Seen running:** with X = DC (`boards_play` with `+sx=2c`), the sight stands on the right side of the level menu. Each axis still gets an "invert" option.

### B-09 No watchdog write found
- **Problem:** neither the traced code nor a byte scan of U8 and U52 shows an access to C900. The real board would reset.
- **Choice:** the watchdog is built, but off by default, like the "watch dog disable" jumper on the CPU board.
- **Not excluded:** a write through an index register.

### B-10 ROMs the dumper could not verify
- ROM board U30 (font), sound U9 and U11, PIF U3. The second set could not be read or was blank.
- **Choice:** use them. The PIF code and its scene table decode cleanly and match the disc.
- **Checked in Phase 4 (2026-12-24):** all four fonts drawn from U15/U30 have clean letters and digits. Only `>` of the third font is garbage: its entry in the CPU ROM (FA53) points at 15E0, outside that font, and the CPU ROM is verified, so this looks like the original. All sound effects, those in U9 and U11 included, plot as plausible waveforms without stray spikes. Nobody has listened to them yet.
- The dumper's text gives U21 as `6DE98F5E`; the file is `6de09f5e`. Taken as a typing error.

### B-11 PIF frame codes on the second field (answered)

- F form on the first field, A form on the second, both with the correct ten-thousands digit. With codes on the first field only, the PIF finds no code in every other field, reports a player fault and never starts a scene. With both, attract mode runs.

### B-12 Schematics not proofread
- The netlist check found every planted wrong pin but only 108 of 197 planted wrong connections. Only VGG sheet 3 and the PIF exist as netlists.
- **Choice:** go on without proofreading. Every module is tested by running the original ROMs, and sheet 3 also passed a timing simulation.

### B-13 No Verilator lint yet

- **Problem:** the brief asks for `verilator --lint-only -Wall`, and Verilator is not installed on this PC.
- **Checked instead:** Icarus and ModelSim compile the new modules, and Quartus 17 synthesises them without inferred latches.
- **Needed:** a Verilator installation, for example inside WSL.

### B-14 A disc frame starts on the lower field

- **Finding (2026-12-24):** the scene table's 322 run boundaries in video pictures 1801-4800 were compared with the changes between fields. Disc frame D begins on the lower field of video picture D + 15 (cut in 87% of cases; every other position 22% or less) and ends with the upper field of picture D + 16.
- **So:** the lower field carries the F code and starts the frame, the upper field carries the A code. With that, the real player ROM shows exactly the runs of the scene table: 1811-1822, then 1833.
- **Correction:** the benches of Phase 3 gave the player the wrong field label at the moment the frame advances. That made jumps appear to fall inside a frame ("1811-1823, then 1833"). The benches are fixed.
- **To do:** the video conversion must build a picture from the lower field of n and the upper field of n + 1.

### B-15 Clean video source

- **Checked:** the fan version (`Freedom Fighter.tar`, Singe). It shows the disc's pictures, but zoomed, with about 2% cut off left and right and 8% at the bottom (partly black border). It is encoded at 5 Mbit/s against 10, holds about 60% of the disc's fields in a different order, and looks softer, with faint ghosts of neighbouring pictures.
- **Not settled:** whether both files come from the same capture. No real dropout was found to compare.
- **Choice:** keep `ffr.m2v`.
- **Better source:** a capture of the raw disc signal (CHD or ld-decode). None found so far.

### B-16 Player mechanics

- **Problem:** track step times (60 and 10 us per half track), scan speeds (67 and 133 tracks per field) and the time of the code strobes in a line are not in the documents.
- **Choice:** MAME's estimates for the steps and scans; code strobes at 25, 41 and 56 us, because the program is not ready before 23 us.
- **Wrong if:** a jump ends after line 15 of the next field, or a search takes much longer or shorter than on video of the real machine.

### B-17 Factory settings of the operator menu

- **Problem:** the ROM has no defaults. With an empty NVRAM the setup menu takes the answer the gun points at.
- **Mistake until 2026-12-24:** the package used the block of the boot test, with 2 for every answer. The checksum was right, but the values were not menu answers: 2 ticks of slow motion (the menu offers 60 to 240), 2 lives (3 to 6). The slow motion button did nothing.
- **Choice:** answers from the menu's own tables (F151-F428), listed in `tools/ff/make_mra.py`.
- **Still a guess:** which answers an arcade would have used. Since 2026-12-25 the defaults are the easiest answers, at the owner's wish: targets 2 X, 6 lives. DEMO mode sets 127 lives itself (script at 0051), whatever the lives answer is; ARCADE keeps it.

### B-18 Searches that never arrived (fixed 2026-12-25)

- **Seen on the test MiSTer:** the highway scene sometimes ended in about 4 seconds of full-screen orange, blue and purple flashing before the crash film. The flashing itself is the original program's search effect; it should last a fraction of a second.
- **Cause:** a bug in the T48 core. `DA A` ignored a carry that was already set, so 169 - 100 gave 9 instead of 69. The player's program jumped the wrong way and gave up, and the PIF started the search again after its timeout. It needs a scan that stops just right (14100 on the way to 14169, 15313 to 15399), so most searches were fine.
- **Fix:** one local change in `rtl/cpu/T48/decoder.vhd`: the high nibble is also corrected when C is set, and C stays set. MAME's 8049 follows the same rule. Star Rider is not affected: its PR-8210-A is a model without a T48. Test: `player_search_carry`.

### B-19 A second fault in the same instruction (fixed 2026-12-27)

- **Seen on the test MiSTer:** in Firefox a search from frame 11,885 to 19,141 hung near frame 13,000 for several seconds and slipped 67 frames to and fro. The player's program in ModelSim does the same (`sim/fx/run.py search`).
- **Cause:** B-18 repaired only half of `DA A`. When adding 06 to the low digit gives a carry (99 + 61 = FAh, + 06 = 100h), the T48 core lost that carry: 00 with C = 0 instead of 60 with C = 1. 12 of the 1024 combinations of value, C and AC were still wrong.
- **Fix:** `rtl/cpu/T48/decoder.vhd` keeps the carry of the first step for the second. Test: `sim/ff/run.py t48_da`, all 1024 combinations. Freedom Fighter uses the same player; Star Rider has no T48.
- **Freedom Fighter on the test MiSTer:** `FreedomFighter_20261227a` = commit 2fb7cbf plus this one file, seed 2, all clocks meet timing (worst slack 0.078 ns; seeds 1, 3-8 and 11 miss on the HDMI clock by 0.03 to 0.48 ns). Two games of about two minutes by script: picture right, no search hung. The film reader changing between frames 3313 and 3996 for half a second is the same in the version before the fix.

### Firefox (FX-01 to FX-10)

- Best guesses for the Firefox boards are listed at the end of [docs/Firefox.md](docs/Firefox.md). None of them stops the core.

## Settled

| Point | Result | Basis |
|---|---|---|
| U102 type | 74x244 | a 74x240 would make E equal its own complement |
| VA11 / VA12 | 4MS / 8MS | periods 4.07 and 8.13 ms |
| Joystick code | 6-bit Gray code | all 64 values checked against the ROM |
| Expander factor | 2x, pan = {CA2, PA} | write 24 MHz, read 12 MHz, 1024 points; fixed point at mid-screen |
| PIF ROM version | FFPIFU03.BIN | base frame 1801 matches the video |
| Video offset | disc frame D = lower field of picture D + 15, upper field of D + 16 | cuts in the video (B-14) |
| Disc stop in target practice | none | the PIF only sends "go to frame and play", jumps and mute; rounds are scenes 5+4, 7+6 or 9+8 (script at 02A5), 10 to 11.5 s |
| High score page | empty after the operator setup, plain blue background | the setup writes 0 points and `___` to every place (EE54-EE65), and the ROM holds no names; the routine that draws the page first sets palette entry 0 to 00FF, blue (F007) |
| Phase 2 self-test | replaced | these ROMs have none; the manual with a self-test is for the later 68000 board |

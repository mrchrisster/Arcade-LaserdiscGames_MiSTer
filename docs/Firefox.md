# Firefox (Atari Games, 1984)

Core `Firefox.sv`, revision Firefox. Boards: `rtl/boards/firefox`. Player, film reader and `.tar` handling are shared with Freedom Fighter.
Source for every address and connection: Atari's schematic package SP-253, 2nd printing (sheet numbers below). MAME was used only to test the result.

## Clocks and sync (sheets 9A, 9B; `fx_sync.sv`)

- 14.318181 MHz = 80 MHz x 63 / 352. 910 clocks make a line, 525 half lines a field.
- The disc's sync restarts both counters while LOCK is set. The board locks a few pixels behind the disc's sync edge.
- The 68B09E runs at 1.79 MHz. One cycle per line is stretched from 4 to 7 clocks of 7.16 MHz: 113 cycles per line.
- 1V is the field: 0 = upper lines. The disc's frame pulse sets it to 0 in the player's first field.
- Horizontal sync for the logic: a one-shot of 40 us hides the half-line pulses, 4.5 us pulse. Vertical: 200 us from the second broad pulse on.
- Not on the board: `fx_crt_sync.sv` makes the sync fit for a television and for MiSTer's composite sync (FX-10). Horizontal pulse 4.7 us instead of 8.9 us, vertical pulse 5.7 us later in both fields alike.

## Main CPU map (sheet 5B; `fx_main.sv`)

| Address | Use |
|---|---|
| 0000-0FFF | RAM |
| 1000-1FFF | tile RAM, 64 x 64 |
| 2000-27FF | motion object RAM, four banks of 32 objects |
| 2800-2AFF, 2C00-2EFF | colour RAM: red, green, blue; objects, then tiles |
| 2B00 | motion object bank |
| 3000-3FFF | table ROMs; bank from WRTREG: bits 1:0 = A13:A12, bits 4:2 = ROM T0-T7 (T0, T4, T5 fitted) |
| 4000-40FF | NOVRAM, two X2212 |
| 4100-4107 | read: RDIN0, RDIN1, RDIN2, OPT0, OPT1, player, sound, ADC |
| 4200-423F | write, by A5:3: RSTIRQ, RSTFIRQ, WDCLR, DSKREAD, ADCSTART, -, AMUCK |
| 4280-42A7 | write: LATCH0 and LATCH1 (data bit 7 to bit A2:0), WRTREG, WRSOUND, DSKLATCH |
| 4400-FFFF | program ROM |

- LATCH0: 0 NOVRAM recall, 1 sound reset, 2 NOVRAM store, 3 lock (low), 4 and 5 disc sound right and left (low), 6 player reset (low), 7 player write (low; the player takes the byte when it goes high again, or the first `00 F0 01` after a reset would lose its first byte).
- LATCH1: 0 and 1 coin counters, 4-7 lamps (low).
- RDIN0, all low when pressed: 7 left fire, 6 right fire, 5 left thumb, 4 right thumb, 3 slam, 2 self-test.
- RDIN1: 7 MAINFLAG, 6 SOUNDFLAG, 5 vertical blanking, 4 /DIAG, 2 aux coin, 1 left coin, 0 right coin.
- RDIN2: 7 no byte from the player, 6 player ready for a byte.
- IRQ comes from the line counter (G32V and G64V), FIRQ from a new byte of the player. The watchdog bites after about 18 ms and resets for 36 ms.
- ADC0809: input 0 pitch, 1 roll.

## Graphics (sheets 10A-12B, 14A, 14B; `fx_gfx.sv`)

- Tiles 8 x 8 with 15 colours, always on top. Objects: 8 pictures of 16 x 16 above each other, 31 colours, both flips. Two line buffers, one shown while the other is drawn.
- The two lowest bits of blue give the share of the disc's picture, in thirds.

## Sound (sheets 7B-8B; `fx_sound.sv`, `riot6532.sv`, `pokey.sv`, `tms5220.sv`)

- 6502A at 1.79 MHz: 0000 RAM 2K, 0800 6532, 1000 command latch, 1800 answer latch, 2000-3FFF four POKEYs, 8000 and C000 ROM. A command raises NMI, the 6532's timer IRQ.
- 6532 port B: speech data. Port A: 0 /WS, 1 /RS, 2 /READY, 4 test, 5 speech power (low = on), 6 SOUNDFLAG, 7 MAINFLAG.
- TMS5220 with 7.159 MHz / 11. POKEYs 3 + 2 left, 1 + 0 right, speech on both; low-pass 3.5 kHz; the disc joins there; each side reaches the other through a bucket-brigade delay and 22K against 10K.

## ROM image (index 0, 48000h bytes; `tools/fx/image.py`)

00000 .209, 04000 .210, 08000 .211 (program), 0C000 .201 (T0), 10000 .205 (T4), 14000 .127 (T5), 16000 .125 (tiles), 18000 .128 and 1C000 .214 (sound), 1A000 player ROM `at-6-1_a.bin`, 20000 + 8000 n object plane n: .115/.119, .116/.120, .117/.121, .118/.122, .124/.123.

## Film (`tools/fx/make_disc.py`)

From the MAME CHD. The Philips codes in lines 17 and 18 were read in 900 pictures from start to end: disc frame D is the lower field of picture D, then the upper field of picture D + 1.
Scenes lie side by side in pieces: 30 frames and +91 (frames 5401-11940 and 22441-23040), 20 frames and +81 (19141-22300), 15 frames and +106 (4501-5265). The jumps were recorded in MAME over eight random games of 25 minutes. Frames 11941-19034 were never played there.
Besides these the game may change to the scene next to it (+31 or -29) at any frame. The film reader cannot know that in advance, so the old picture stays for one or two frames.

## Checks

| What | How | Result (2026-12-26) |
|---|---|---|
| Pictures | six moments of a MAME game, video memory drawn by `gfx_tb` and by MAME's rules | every pixel equal, apart from FX-01 |
| Main CPU | addresses of the first 122,457 instructions after power-up against MAME's trace | all equal |
| Sound CPU | the same, 163,904 instructions | equal except where interrupts fall in the waiting loop |
| Speech, POKEYs | register writes recorded in MAME, loudness every 40 ms | speech 0.96 to 0.99 alike, total level within 5% |
| Sync | `sync_tb` | lock, 113 cycles in every line, graphics and disc fields half a line apart in the same order |
| Small modules | `sim/fx/run.py` | pass |
| Player alone | `sim/fx/run.py player`: real player program with an imitation of the game's two interrupt handlers, released at ten lines of the field | pass; steady frame codes 4 to 26 fields after the start, but about 270 fields (4.5 s) when released between lines 104 and 156 |
| Player with the main board | `sim/fx/run.py link` | commands and status arrive from the start, frame codes from field 317 on; the game then sends the disc to its first scene |
| Sync for a CRT | `fx_crt_sync_tb` with the real `csync` from `sys/sys_top.v` | pass: field 1 lies 0.500 lines below field 0; without `fx_crt_sync` -0.498, the fields change places on a composite or sync-on-green CRT |
| MiSTer's menu on a CRT | `fx_osd_tb` with the real `sys/osd.v` | pass: its lines start within one clk of 80 MHz. With the picture 752 pixels wide they jumped by 8 clks and the menu looked wavy; now 756 |
| LOCK during a search | `lock_tb`: LOCK switched on and off at random, one seed, 12 fields | the interrupts stay at disc lines 65, 129, 193 and 257, within one line |
| Searches, fast emulator | `tools/ldp/player.js` with the game's own command logic, 480 searches between seven pairs of places | all arrive: 4 to 209 fields |
| Searches, real player core | `run.py search`: the same command logic, in ModelSim | all eight arrive: 20 to 107 fields. With the old `DA A` (BLOCKERS B-19) the five to 19,141 hung near frame 13,000 |
| When the game sends | MAME, 31,500 fields of play | within 3 lines of the usual one, apart from about 22 fields |
| Film larger than 4 GB | `sim/fx/run.py disc_size` | pass; the reader used to stop at frame 10,311 |
| Link on a MiSTer | debug build with `FX_LINK_LOG`, two games of 100 s, still with the old `DA A` | every search went straight there, commands at lines 140 to 142 |
| On a MiSTer | `Firefox_20261226.rbf`, attract mode against MAME, then a game with coins, mission choice, steering and fire | same scenes and texts as MAME, film and graphics together, right after each of five loads; game plays and scores |
| Release `Firefox_20261227b` on a MiSTer | two test games of about 90 s by script, logging how far the film file is read | eight screenshots looked at: map, flight, bonus and end of the game as they should be. When the fuel is gone the program hides the film and gives the background a random bright colour in every field, for 19 and 32 fields in two MAME games (5558-5573), in the middle of the picture; so does MAME. Steady film reads: in the second game no gap over 0.21 s during flight. In the first game, while films were being copied to the same SD card, 31 gaps of 0.25 to 1.4 s: do not copy to the card while playing. Two longer gaps (1.9 s, 4 to 6 s) around mission choice in both games, not looked into |

## Best guesses

| Point | Choice | What would change it |
|---|---|---|
| FX-01 Object position | as the schematics count: 2 pixels further right and one field line higher than MAME | a photo of a machine with an object beside a tile |
| FX-02 Delay chips R5106 | 256 stages | a data sheet |
| FX-03 Level of speech, POKEYs and disc | the ratios MAME uses; the board has pots | a recording of a machine |
| FX-04 Disc against graphics, sideways | no extra delay in the video path | a photo of a machine |
| FX-05 Player reset | also returns the disc to its first position | a trace of a real player |
| FX-06 Object bank register | cleared at power-up only | not visible, the program sets it |
| FX-07 POKEY output | the four channels add up linearly | a recording at full volume |
| FX-08 Missing plane | the sixth object plane has no ROM: always 0 | a board with ROMs there |
| FX-09 Player's write strobe | the byte is taken when /WRDSK goes high again; with the falling edge the first byte after a reset is lost | the player's interface schematic |
| FX-10 Sync at the output | pulses as a television expects them; the board's own are longer and start together in one field | a scope picture of a machine's sync |

## Open points

- To look into the link between game and player, build with the macro `FX_LINK_LOG`: lines 228-235 then show frame, command and reply of every field, and `tools/fx/link_log.py SECONDS` reads them on the MiSTer.
- The player's program finds the field rhythm with its own timer. That can take about 5 s once after a reset; whether a real player is as slow is not known. On the MiSTer the film was there in time in five of five loads.
- Sound was compared in simulation only, not by ear on a MiSTer.

# Interstellar Laser Fantasy (Funai / Gakken, 1983)

The original program (MAME set `istellar`, Daphne `interstellar`) runs on `rtl/boards/interstellar/Interstellar.sv`. Sources: the three
programs themselves (disassembled), MAME's `istellar.cpp`, Hypseus' `interstellar.cpp`, and Esh's Aurunmilla, which according to MAME's
notes uses the same sound and video boards ([`eshs_aurunmilla_board.md`](eshs_aurunmilla_board.md)).

## What the board does

- Three Z80s: main (game), sound (two SN76489), disc (talks to the Pioneer LD-V1000). They pass single bytes through latches; each
  write raises an NMI on the other side.
- One 32x32 tile plane (3 bits, 16 colour groups) and sprites of 16x16 from the same graphics ROMs, four bytes each: `240 - y`, number,
  colour (bits 0-4) with flips (bit 6 left-right, bit 7 up-down), x. The game uses the first 48. Colours come from three 4-bit PROMs.
- **The disc CPU decides whether the film shows** (its port 3): it hides it while the player searches. The main CPU's port 4 gives the
  colour behind the tiles meanwhile: `80` blue, `00` black.
- The disc CPU sends each player command for three fields and `FF` for two, checks the answer, and counts the film's pictures itself.
- Main interrupt: bottom of the picture. Disc interrupt: the player's status strobe. Coins raise the main CPU's NMI.

## In the core

- The core has one spare Z80 for all games. Interstellar adds a second (sound) and borrows the one that runs the LD-V1000's firmware for
  the disc CPU, so this game always uses the built-in player.
- No memory is added: the CPUs, line buffers and colours use the shared RAM blocks.

## Differences between the sources

- **Sprites over tiles** as in MAME (which cites the PCB); Hypseus draws them the other way round. Up-down flip as in Hypseus; MAME ignores
  the bit, but the game sets it.
- MAME has no sound.
- Coin 2 uses DSW1 bit 7 and DSW2 bits 0-1, with the same table as coin 1 (read from the program).

## Inter Stellar: Zangus

The second game (title screen: presented by Funai, produced by Gakken; the disc program is dated 1984/10/18). MAME and Hypseus were not consulted; everything
here was read from the programs of the archive.org set `istellar2`. GAME-ID 0x12 (`zangus` = 1 on the board).

- Same main and sound boards: memory, tiles, sprites, colours, latches, interrupts. Main ports 08 and 01 only appear in its test screens.
- The disc CPU has four ROMs instead of one: 0000-1BFF program, **1C00-1FFF RAM** (half of Interstellar's), 2000-7FFF tables. The bytes at
  1800-1812 are settings and checksums in ROM.
- **The disc CPU decides the hits on film objects.** The tables list, for disc pictures in BCD, the boxes of the targets on the film; the main CPU
  sends the shots and the ship over the latch and reads back flags. So the film must be exact to the picture.
- **Its CPUs run at 4 MHz in the core, Interstellar's at 3.072 MHz.** The main loop waits for the vertical interrupt (1B9E). In a PC model of the
  programs it misses every other one during play at 3.072 MHz (half speed, slow controls), up to 29% in places at 3.58 MHz, almost none at
  4 MHz. Interstellar serves every interrupt at 3.072 MHz. The real clock is still not known.
- Before each pass of its main loop it sets port 2 to 1 and reads 2000, 4000 ... E000 without using the values. The core ignores this.
- It switches the disc's two sound channels with LD-V1000 commands F4 and FC, so the attract mode is silent with Demo Sounds off.
- The 24K of tables lie in the graphics ROM (image 18000, graphics ROM A000), read through its second port: no memory was added.
- Switches (port 2): 0-1 coin 1, 2-3 coin 2, 4-5 lives, 7 demo sounds; port 3 bits 1-2 bonus. Port 2 bit 6 and port 3 bit 0 are not used.

The film: the CHD's Philips codes give picture n at fields 2n and 2n+1, so the `.m2v` starts at disc picture 0. It is encoded at 720x480,
interlaced as on the disc. From the CHD (the setup script cannot read a CHD):

```
chdman extractld -i istellar2.chd -o zangus.avi
ffmpeg -i zangus.avi -map 0:v -vf setfield=tff,scale=interl=1 -aspect 4:3 -fps_mode passthrough -c:v mpeg2video -profile:v 4 -level:v 8
  -pix_fmt yuv420p -b:v 6800k -maxrate 7500k -bufsize 1835008 -g 15 -bf 2 -sc_threshold 1000000000 -flags +cgop+ildct -top 1 -dc 10
  -non_linear_quant 1 -qmax 28 -alternate_scan 1 -intra_vlc 1 -f mpeg2video zangus.m2v
ffmpeg -i zangus.avi -map 0:a -c:a libvorbis -q:a 7 zangus.ogg
```

with the framefile `0 zangus.m2v`. The setup script then makes the `.tar`.

On the MiSTer (20261225): attract mode, coins, a whole game to the name entry. Open: sound by ear, later stages, whether the shots at the film's
own targets score (the score rose, but not checked for them alone), the red and blue flash when the ship is hit, the best scores are not saved.

## Open

- **Clocks.** The boards have one crystal; its frequency is not noted anywhere. The CPUs (Zangus: see above) and the sound chips run at 3.072 MHz as on Esh. The
  sound program's note table is exactly in tune (A = 440 Hz) at 3.579545 MHz, so effects may be about two thirds of a semitone low.
- **Picture width.** The tile picture is as wide as on Esh (80% of the line, film on both sides). Not compared with a cabinet.
- The best score is not saved.
- Main port 2 (lamps, and perhaps gates for the disc's sound) is not used.

- **Room.** The core is 97% full with this game; what was done to fit it is in `AI_ARCHITECTURE_AND_DECISIONS.md`, section H.

## Tests

- `sim/interstellar_ovl.py`: the renderer against a plain Python one.
- `sim/run_interstellar_sim.py`: the three programs on the board in ModelSim (Interstellar or Zangus, by the image's size).

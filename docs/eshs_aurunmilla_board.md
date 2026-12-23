# Esh's Aurunmilla (Funai / Gakken, 1984)

The original program (MAME and Daphne set `esh`) runs on `rtl/boards/esh/EshsAurunmilla.sv`: a Z80, one tile plane, a
tone, battery RAM and a Pioneer LD-V1000. The board follows the schematics on the
[Dragon's Lair Project](https://www.dragons-lair-project.com/tech/pages/ea.asp) (rev 3, 2021; original PCB supplied by Antonio Nati, reverse engineered
by Matt Ownby with help from Warren Ondras, RuleCity LLC), its PROMs and the program itself.

## What the board does

- 18.432 MHz crystal: Z80 at 3.072 MHz, pixels at 6.144 MHz. Video RAM is open to the Z80 once every 8 pixels.
- `0000` program (16K), `E000` work RAM (2K, battery), `F000` tile numbers, `F400` attributes.
- Ports: in `F0` coins, starts, test; `F1` stick and buttons; `F4` player status. Out `F4` player command; `F5` tone, hide disc,
  four blink lines; `F8`-`FD` lamps; `FE` clears INT, `FF` clears NMI.
- **NMI is the player's status strobe, INT comes from the vertical PROM**, about 255 lines after the disc's vertical sync.
- Tiles blink because the attribute picks which of the four blink lines selects the half of the colour PROM; one half is see-through.
- The sound is a single 492 Hz tone. It is wired to one CPU audio pin only; here it plays on both channels.
- The 32x32 tile picture (256 pixels wide) does not fill the line; the disc shows left and right of it.

## Differences from MAME and Daphne

- MAME takes NMI from the command strobe. With that the game reports "LD TROUBLE".
- **Colours** come from the resistors on the schematic. The game's own colour test (white, red, orange, yellow, green, blue,
  magenta, cyan) comes out right.
- **Text position** is derived from the sync counters, not compared with a cabinet; vertically it may be a line or two off.

## Stage 7

The table of "game over" clips holds the pictures 23253 to 23247 for stage 7: an end before its start. 23437 is right (184 pictures, like
every other entry), and is what the replacement ROM published for this game holds. The core corrects the two bytes as they
are read. **Stage 7 Game Over: Original** in the OSD's DIP switches gives the program as shipped.

## Settings and scores

There are no DIP switches: coinage, lives and sound are in the operator menu. **Hold Test Menu (Y, or key 9) for two
seconds**: the game restarts in it (the board reads the switch at power-on only). They live in the battery RAM with the scores. MiSTer saves that RAM as `/config/nvram/<launcher name>.nvm` (1 KB: `E400`-`E7FF`, `ESH1` in the
last four bytes) when the OSD is opened. Without a file the game starts with 1 coin per credit, 5 lives and attract sound on.

## The video

Use the Daphne set (`esh.m2v`, 39,540 pictures, all of the disc). It is complete, and the program's clip limits fall on its
cuts. Three groups of pictures are damaged as published, but they are the black pictures between scenes, so there is nothing to repair.

The 1440x1080 "Maximi1ium Remix" for Singe was compared picture by picture. It is the same transfer, smoothed and sharpened: a little
less noise, and also fewer faint stars and less rock texture. **White star marks that show the next move are painted into its picture**, while the
original program draws its own; it is about 4,600 pictures shorter than the disc and in a different order. It is not used.

## Tested

On a MiSTer with a 15 kHz CRT, build 20261222e: attract, coins, level select, stage 0, losing lives, game over, name entry, scores kept
after a reload, and the operator menu (patterns, colours, I/O, settings). The game's own LD test showed the opening pictures of the later stages.
Not checked: sound by ear, playing stages past 0, the stage 7 correction in play.

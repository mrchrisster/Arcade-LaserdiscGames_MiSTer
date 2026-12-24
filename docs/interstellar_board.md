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

## Open

- **Clocks.** The boards have one crystal; its frequency is not noted anywhere. The CPUs and the sound chips run at 3.072 MHz as on Esh. The
  sound program's note table is exactly in tune (A = 440 Hz) at 3.579545 MHz, so effects may be about two thirds of a semitone low.
- **Picture width.** The tile picture is as wide as on Esh (80% of the line, film on both sides). Not compared with a cabinet.
- The best score is not saved.
- Main port 2 (lamps, and perhaps gates for the disc's sound) is not used.

- **Room.** The core is 97% full with this game; what was done to fit it is in `AI_ARCHITECTURE_AND_DECISIONS.md`, section H.

## Tests

- `sim/interstellar_ovl.py`: the renderer against a plain Python one.
- `sim/run_interstellar_sim.py`: the three programs on the board in ModelSim.

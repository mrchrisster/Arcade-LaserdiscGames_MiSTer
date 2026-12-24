# High scores in the arcade games

MiSTer keeps one save file per launcher, `/config/nvram/<launcher name>.nvm`. The launcher's `<nvram index="4" size="…"/>` line turns it on; it must stand
**after** `<rom index="1">`, because MiSTer sends the file at that place and the core has to know the game by then. The file is
written when the OSD is opened, not when the score is made. Delete the file to get the game's own table back.

The OSD line **Autosave Scores** (shown for games with a save file, on by default) stops the save requests when it is off. A change made
while it is off is remembered and saved once it is switched on again. Loading the file is not affected.

| Game | On the original board | File |
|------|-----------------------|------|
| Cliff Hanger, Goal To Go | battery RAM, E000-E7FF | the battery RAM, 2048 bytes |
| M.A.C.H. 3, Us vs Them | battery RAM, 0000-0FFF | the battery RAM, 4096 bytes |
| Esh's Aurunmilla | battery RAM | the battery RAM, 1024 bytes ([details](eshs_aurunmilla_board.md)) |
| Super Don Quix-ote | lost at power-off | the table, 64 bytes ([details](sdq_high_scores.md)) |
| Road Blaster | lost at power-off | 5 entries, 54 bytes |
| Bega's Battle | lost at power-off | best score and 9 entries, 61 bytes |
| Badlands | lost at power-off | 16 entries, 132 bytes |
| GP World | lost at power-off | 99 entries, 598 bytes |
| Cobra Command (M.A.C.H. 3 hardware) | lost at power-off | 5 entries, 54 bytes |

Dragon's Lair, Space Ace and Thayer's Quest have no score table. Dragon's Lair II has none either; its EEPROM holds operator settings, which are not saved yet.

## Battery RAM

The file is written into the RAM while the board is in reset, and read back through the RAM's second port.

- `rtl/cliff/CliffHanger.sv` asks for a save one second after E000-E0AF changes: the all-time table (E000-E04F), today's table (E050-E09F, which the
  program itself resets at start) and the bytes after them. The program clears the rest at every start.
- `rtl/mach3/Mach3.sv` asks four seconds after any change. These games change some battery bytes all the time, so it cannot wait for a quiet moment.

## Score tables in ordinary RAM: `rtl/score_keeper.sv`

These programs write their default table at every start. The core lets them, then stops the CPU for a moment and puts the saved table over the defaults. The
program is not changed. A second copy sits at 2000 (hex) of the same pooled RAM block, where the board does not decode it, so it also survives a reset and
Badlands' habit of restarting itself. One second after the last write to the table the CPU is stopped again, the table goes to the copy, and a save is
requested. The CPU stands still for less than 0.1 ms each time.

The file is the table, then `H`, `S`, the game number (index 1 of the launcher) and the sum of the table bytes. A file that does not fit is ignored.

| Game | Table | The defaults are there when |
|------|-------|-----------------------------|
| Road Blaster | main CPU 0270-02A1: 5 x (name 8, score 2, high byte first); best score at B2 (low), B3 | the program gets to C02F, after the call to D770 |
| Bega's Battle | main CPU 0233-026B: best score (3 BCD bytes, low first), 9 x score, 9 x name (3) | the program gets to 4427, the end of the routine that writes the defaults |
| Badlands | 4920-499F: 16 x (score 3 BCD, name 3, rank 2) | the RTS at E9E6 after 499F was written |
| GP World | F800-FA51: 99 x (score 3, initials 3); the program takes the best score from the first entry | the program gets to 009C, after the calls to 179A and 17AF |
| Cobra Command | 1140-1171: 5 x (name 8, score 2, high byte first); best score at 113A (low), 113B | 0188 is written to 113A |

## Tests

    python sim/run_score_keeper_sim.py --rb DIR --bl DIR --gp IDX0.BIN --co IDX0.BIN

runs the four boards side by side: no file, a saved file, a new score and its file, a reset, a damaged file. Road Blaster, Badlands and GP World run their
real programs (Badlands without its self test); Cobra Command runs a short program that starts the way the real one does.

# Galaxy Ranger

Galaxy Ranger (Sega, 1983) runs on Astron Belt's boards. Memory map, disc player, characters and colour PROMs are the same; only the
program and the sprites differ. The core needs nothing new for it: `releases/Galaxy Ranger.mra` loads its ROMs into the Astron Belt board
(game id `0B`). The hardware facts come from MAME's `segald.cpp` and Hypseus Singe's `astron.cpp`.

| Part | Astron Belt | Galaxy Ranger |
|---|---|---|
| Program 0000-7FFF | 5282, 5283 | epr-5613, epr-5614 |
| Banks at 8000 | 5284, 5285 | gr5592, gr5593 |
| Sprites, low / high bytes | 5286 / 5338, 16K each | gr5594 + gr5611 / gr5595 + gr5612, 32K each |
| Characters, colour PROM | 5280, 5281, 5279 | the same chips |

**ROMs.** The set with epr-5613 and epr-5614 is used (MAME `galaxyrp`, Daphne `galaxyp`). The other set (gr5633, gr5634; MAME `galaxyr`,
Daphne `galaxy`) has not been tried on the core.

**Sound.** The program pulses effect codes FF, FE, FD, FC (alarms), FA (enemy shot) and F8 at port A of the 8255, and 0B (player shot).
`astron_sound.sv` plays all of them except F8, which Hypseus calls "mineon"; Astron Belt's board has nothing there. No circuit diagram of
Galaxy Ranger's sound board is known here, so the others play with Astron Belt's sounds. They have not been compared with a real cabinet.

**Checked on a MiSTer (2026-12-23, core 20261223d):** title, coins, start, steering, shots, enemies, the explosion after a hit, score and
timer, in one game of about a minute. Not checked: later stages, the end of the game and how the sound compares.

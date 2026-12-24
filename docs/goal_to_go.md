# Goal To Go: "WAITING FOR DISC TO COME UP TO SPEED"

Goal To Go (Stern, 1983) runs on the Cliff Hanger board. Up to build 20261223c it never got past this message.

## Cause

The program reads the picture number that the player sends in the vertical blank, and reads it **twice per field**: the interrupt
at $0176 stores two codes, at $E11C and $E11F. The NMI at $0300 takes a picture number only when both agree, and only then does the
wait loop at $07BA end. The disc carries the same code on lines 17 and 18, so the real board interrupts the CPU twice.

Our board gave one interrupt per field, at the same moment as the video chip's NMI. The two codes never agreed. Cliff Hanger's
program is content with one, which is why it always worked.

## Fix (20261223d, `rtl/cliff/CliffHanger.sv`)

Only for Goal To Go (`is_gtg`); Cliff Hanger is unchanged.

- Two interrupts per field, 2796 and 2923 us after the vertical blank starts. They must come after the NMI has finished, which
  takes up to 1.23 ms.
- The second field of each frame carries the chapter code instead: 881DDD on side 1, 8F7DDD on side 2. The program uses it to tell
  the sides apart. The side comes from **Disc Side** in the OSD.

## Tests

- `sim/run_gtg_sim.py` runs the original program on the real board source in ModelSim (it needs your own ROMs, joined into one file).
  New board: both sides recognised, title film starts. Old board: stuck, as on the MiSTer.
- A separate Z80 emulator with the same timing played a whole game, from the self-test to game over.
- **On hardware (23 Dec 2026):** the program starts, plays its opening film and loops through it with correct disc jumps. A game has not been played through yet.

## Black screen for minutes at the first start

The game's `.tar` held no picture index (`gtg.m2v.dat`), so the core read through the whole 1.2 GB film before showing
anything. `laserdisc_setup` now makes the index when it packs a game, and adds it to a game packed earlier without one.

The common Daphne video (`gtg.m2v`, 28:52) is disc side 1, which is a complete game.

## How to play

A wrong or missed move turns the screen green, shows the tackle and returns to the play menu. That is the game, not a fault:
the program's move lists were read out with a Z80 emulator, which completed plays of all six types with them. Each move has a window
of about 0.4 to 0.9 seconds, and an early Hand press counts as wrong.

| Play | Moves, in order |
|---|---|
| Kickoff | Up, once he has the ball |
| Pass | Down (drop back), Hand (throw), Hand (catch), then the way he runs |
| Rollout pass | Down, Left or Right (roll out), Hand (throw), Hand (catch), then the way he runs |
| Handoff | Down, Hand (hand off), then the way he runs |
| Pitch out | Down, Hand (pitch), then the way he runs |
| Quarterback sneak | Up |
| Flea flicker | Down, Hand, Left, Hand (four times), Up |

There are several films per play, so the last moves differ. The quarterback sneak needs a single move and is the easiest.

The launcher switches two factory options on (factory setting: off). Both are in the OSD under DIP Switches:
**Action/Stick Hints** shows STICK, HANDS or FEET while a move is due, and **Should Have Hint** says afterwards what was missed.

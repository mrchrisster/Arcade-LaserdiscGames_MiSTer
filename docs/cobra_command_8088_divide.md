# Cobra Command: the cockpit breaks up after firing (fixed 2026-12-22)

## What was seen

On the original arcade program (`cobram3`, M.A.C.H. 3 hardware), the helicopter cockpit fell apart: parts of the
dashboard moved, others disappeared, the gunsight froze and no life was ever lost, while the disc video played on.
On hardware it happened with the first shot. Steering alone, or no input at all, never caused it.

## Cause: two faults in the 8088 (MCL86)

Moving a shot uses `DIV byte [BP+1072h]`.

1. **False divide error.** `eu.v` has a flag, `idiv_opcode`, that adds the signed overflow check to IDIV. It was set
   when the microcode address was `0E54`, the first step of IDIV byte. The unsigned DIV byte jumps away from `0E53`,
   and the address passes `0E54` for one clock during that jump. So every unsigned byte divide counted as signed, and
   any quotient of 80h or more (for example 88h / 1) raised a divide error.
   Fix: the flag is set at `0E55`, which only IDIV reaches.
2. **Wrong return address.** The interrupt microcode pushes IP-1 when a prefix or segment-override bit is set, so that
   an interrupted `REP` instruction restarts. `[BP+x]` operands set the same override bit. A divide error after such an
   operand therefore returned one byte too early (`D4A0` instead of `D4A1`) and the program ran garbage, which wrote
   over the cockpit's tile table.
   Fix: microcode `0F11`-`0F13` clears the override and prefix bits before the divide error is taken.

Dragon's Lair II, M.A.C.H. 3 and Us vs Them use the same CPU and get the same fixes.

## How it was checked

- A C model of the 8088 and the board ran the real program and showed the intended picture.
- The core's CPU ran in ModelSim from snapshots of that model, and every instruction, register and memory byte was
  compared. The first difference was the divide above.
- 1,040 random MUL, IMUL, DIV and IDIV operations (byte and word; register, `[BP+x]`, direct and prefixed operands):
  the old CPU failed within the first few in each of four sets, the new one has no register or flow errors. Flags that
  the 8088 leaves undefined after these instructions were not compared.
- Random video interrupts inside block copies: no errors before or after the change.
- On hardware (build 20261222f, MiSTer on a 15 kHz CRT): 4.5 minutes of steady firing over several one- and two-player
  games. The cockpit stayed whole in every picture; losing lives, player changes and game over work. Before the fix, the
  cockpit broke up in both runs in which the fire button was used.

## Lettering (fixed 2026-12-22)

The M.A.C.H. 3 board's 256-pixel overlay was sampled through the 320-pixel overlay position (`* 205 / 256`), so every
fourth pixel came out twice as wide and small letters looked uneven. The overlay now uses the 512-column raster directly:
every game pixel is exactly two columns wide.

## Mission 2 shown after dying in mission 1: pausing

Seen on 2026-12-22 and traced on 2026-12-23. The core was paused (menu open or pause button) during the mission 1 death
scene. The disc player stopped at frame 9609, but the board's 8088 and its sound processors had no pause input and ran on.
The game sent "stop", "search" and "play" to a player that was standing still and ignored them. After the pause the disc
played on from the death scene into mission 2 (up to frame 10526), until the game's next command.

M.A.C.H. 3, Us vs Them and Cobra Command share this board; all other boards already stopped. Now `Mach3.sv` holds the 8088
at its next memory access and drops the fields (NMI, watchdog) while paused, and `mach3_sound.sv` stops its clocks.
Checks: `sim/run_score_keeper_sim.py --co` (400 random pauses, no step of the program lost or repeated) and
`sim/mach3_sound_tb.sv` with `+PAUSE`.

On hardware (20261223b): seven minutes of Cobra Command with the menu opened 27 times at random moments. The disc never
passed frame 7882, and a pause in the middle of the game's search command went on at the next step 6.6 seconds later.

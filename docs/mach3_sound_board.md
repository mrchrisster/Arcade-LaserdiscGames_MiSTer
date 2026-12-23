# M.A.C.H. 3, Us vs Them, Cobra Command: the sound board

`rtl/mach3/mach3_sound.sv` runs the original sound board's own two programs. Before it, only the disc's sound played.

| Part | Job |
|------|-----|
| 6502 "T3", 1 MHz | music on two AY-3-8913 (2 MHz) and speech on an SP0250 (3.12 MHz) |
| 6502 "N1", 1 MHz | explosions, engines, guns: writes samples to an AD7528 converter, whose second half is the volume |

**Sources.** The wiring, clocks, resistors and filters come from the Mylstar schematic. MAME (`gottlieb_a.cpp`) emulates the same board and
was used as a cross-check; the core's SP0250 is a port of MAME's. Daphne and Hypseus run the two CPUs, the converter and the AYs, but
have no speech chip. MAME mixes the parts with fixed gains; the core uses the schematic's mixer resistors and filters.

**Two things are estimates**, because the schematic does not give them: how far one AY channel swings into its 68 ohm load, and the AY's
volume steps (measured AY-3-8910 curve). They set how loud the music is against the effects and the speech.

**Cobra Command** is a conversion of the M.A.C.H. 3 board in which N1 does not run (as in MAME), so only T3's music and effects play.

## Checks

- `sim/run_mach3_sound_sim.py` runs both programs in ModelSim and writes one WAV per sound code.
- `sim/mach3_sound_cmp.py` compares every write to the sound chips with a separate PC model of the board. The writes were identical, in the same
  order, for M.A.C.H. 3 codes 28, 39 and 24, Us vs Them 27 and 33, and Cobra Command 3 and 5.
- No recording of a real cabinet was available to compare the balance with.

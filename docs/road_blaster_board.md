# Road Blaster (Data East, 1985)

The original program (Ver 2.0 ROMs) runs on `rtl/boards/roadblaster/RoadBlaster.sv`: two 6502s, two AY-3-8910s,
an MC68B50 serial link and a Sony LDP-1000. The HD video set replaces only the disc picture and sound.

## How it was checked

| Part | Check |
|---|---|
| `rtl/cpu/cpu6502.sv` | 40,000 random single instructions, with NMI and IRQ, against Daphne's nes6502: registers and cycle counts agree. Left out: indirect modes with the pointer at $FF, and the extra cycle nes6502 charges indexed stores and read-modify-writes that cross a page (a real 6502 does neither) |
| Boot and start | `sim/run_road_blaster_sim.py`: the real ROMs clear the player, turn both audio channels on, search frame 00301 and play attract mode; after coin and start they search 04326 and play stage 1 |
| Renderer | `sim/road_blaster_ovl_tb.sv`: five pictures (text, dashboard, crosshair, turn arrow, full-screen flash) match a separate C++ model pixel for pixel; the worst line takes 2,260 of 5,080 clocks |

ModelSim Starter manages about a second of game time per minute, so the rest of the game flow (crash, retry, game over,
back to attract) was followed in that C++ model, not in the RTL simulation.

## What the program does

- Every disc action is `43 <5 digits> 40` (search) followed by `44 <5 digits> 40 40` (play to this frame, once). The
  player answers `0A` per byte and `01` when it lands or finishes; `60` asks for the frame number.
- Attract mode is frames 00301-04320, stage 1 starts at 04326, game over is 23881-24030. The scene table is at `EB27`.
- `1003` reads vertical blank in bit 7. Writes are `08`, and `09` around every search (picture blanking?): not modelled.
- `1005` is never read. The palette loads the same 8 colours in every group and animates group 5 only.

## Guesses

- **CPU clock, 1.5 MHz.** Daphne uses 2.5 MHz, MAME 4 MHz; neither is measured. The program is paced by vertical blank.
- **Music tick, every 32 lines (492 Hz).** Daphne uses 500 Hz, set by ear, MAME 640 Hz.
- **Colour groups** (tiles 5, sprites 6) and the drawing order follow MAME.
- **AY 1 right, AY 2 left**, as in Daphne.

## The HD picture

The HD (Hypseus Singe) video has its scenes in another order, runs at 30 fps and has a dashboard, a score and turn arrows
painted in. `tools/roadblaster_hd` rebuilds it on the disc's frame numbers and takes the painted dashboard out.
In the dissolves in and out of driving scenes the disc picture is used, because the painted dashboard shows there before
the disc has gone black.

## Checked on a MiSTer (2026-12-22)

Attract mode, coin, start, stage 1, crash, retry and game over. With nothing, turbo or brake held the gauges read the same
as in the C++ model. Later stages and the sound effects have not been checked by ear or eye.

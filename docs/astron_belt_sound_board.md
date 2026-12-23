# Astron Belt: the analog sound board (834-5195)

Astron Belt has no sound chip. Its effects come from a separate board of 555 timers, op amps and a noise chip.
`rtl/boards/astron/astron_sound.sv` rebuilds that board from its circuit diagram (Bally Midway drawing M051-00A30-A044,
in `Useful Information/schematics/AstronBelt.sch.pdf`). No sample files are needed.

## How the game drives it

8255 port A (`D800`) goes through an inverting LS240:

| Bits | Use |
|---|---|
| PA3-0 | inverted effect code: F alarm 0, E alarm 1, D alarm 2, C alarm 3, B player shot, A enemy shot |
| PA4 | flying noise on |
| PA5 | disc sound on (fades in within about 70 ms, out within about 330 ms) |
| PA6 | all sound on |
| PA7 | body sonic (seat shaker, not used here) |

The game's sound routines are at `141E` (all off), `1423` (set bits), `142B` (clear bits) and `1436` (pulse an effect code).

## What comes from the drawing and what from recordings

Hypseus Singe's `ab_*.wav` samples served as the reference for a real board.

| Sound | Parts give | Recording | Core |
|---|---|---|---|
| Alarm 0 | 528 Hz | 527 Hz | 529 Hz |
| Alarm 1 | 1161 Hz | 1202 Hz | 1162 Hz |
| Alarm 2 | 1708 Hz with 6800 pF | 1694 Hz | 1709 Hz |
| Alarm 3 | 2471 Hz | 2442 Hz | 2470 Hz |
| Enemy shot | 267 ms, 19 Hz sweep | 270 ms, 19 Hz | 267 ms, 19 Hz |
| Flying noise | 354 Hz band | peak 335 Hz | 342 Hz band |

- **Alarm 2:** the drawing prints 680 PF, which would be 17 kHz. The recording shows that it is 6800 pF.
- **Enemy shot:** the parts alone give a sweep up to 8 kHz; the recording stops at 3.8 kHz, probably because of the slow
  op amps. The core follows the recording.
- **Player shot:** the drawing leaves out R72, R73 and C54, so its pitch curve and fade follow the recording. The recording
  has two tones falling side by side; the core has one.
- **Levels** of the effects against each other follow the recordings. Their level against the disc is an estimate
  (**Beep Volume** in the OSD changes it).

## Test

    python sim/run_astron_sound_sim.py --ref <folder with ab_*.wav>

It writes one WAV per effect and checks the pitch of the alarms and the length of the enemy shot.

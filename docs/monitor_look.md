# Monitor Look and Composite Effects

On the OSD Video page. Both are off unless changed. They touch the film only; game graphics, text and the LED bar stay sharp.

| Option | Status bits | What it does |
|---|---|---|
| Monitor Look | 63:62 | Off, Electrohome or Wells-Gardner: the 3.58 MHz colour trap of that monitor on the brightness |
| Composite Effects | 10 | with a monitor chosen: the film is turned into a composite signal first and decoded again like the monitor did |

Leave both off on a TV connected over composite: it has its own filter, and the picture would be softened twice.

## What the cabinet had

From the schematics in the Dragon's Lair / Space Ace manual (1983). Nothing here was measured on a real monitor.

- The player's composite output went straight to an NTSC decoder board on the monitor: Electrohome G07 (19MON/NTSC) or Wells-Gardner (P371 board).
- Neither has a comb filter. Both take the colour carrier out of the brightness with one tuned trap: Electrohome L101 with 470 pF, Wells-Gardner
  33 uH with 4 + 56 pF behind 270 ohm.
- Both decoder chips (Philips TDA3570, Hitachi HA11431) set the colour strength from the colour burst. The TDA3570 data sheet of October 1979
  shows the "A.C.C. detector" and gives 30 dB of range. So weak colour on the disc was brought back up. Our films are corrected the same way,
  and the option does not change the colour strength.

## How it is done

`rtl/video/monitor_look.sv`, between the mixer and the RGB converter of the decoder, at the film's 13.5 MHz sample rate.

1. Composite Effects only: Y + U sin + V cos on a carrier of 35/132 turn per sample. 858 samples a line make 227.5 turns, so lines and
   frames alternate as in real NTSC.
2. A 17-tap symmetric filter in 64ths, fitted to the trap with an exact zero at the carrier.
3. Composite Effects only: the same signal times the carrier, averaged over 4 and then 8 samples (0.65 MHz wide, like both boards).

| Brightness left | 2 MHz | 2.5 MHz | 3 MHz | 3.58 MHz |
|---|---|---|---|---|
| Electrohome, schematic | 0.89 | 0.76 | 0.49 | 0 |
| Electrohome, core | 0.92 | 0.85 | 0.40 | 0 |
| Wells-Gardner, schematic | 0.96 | 0.90 | 0.70 | 0 |
| Wells-Gardner, core | 0.94 | 0.97 | 0.51 | 0.01 |

Every setting has the same delay, so Off gives the untouched picture.

## Compared with the disc signal

The same frames decoded from the raw capture through a model of each board. Stripe height in bright yellow, in IRE:

| | film, off | Electrohome | from the raw disc | Wells-Gardner | from the raw disc |
|---|---|---|---|---|---|
| castle logo | 10.3 | 0.5 | 0.5 | 0.7 | 0.8 |
| fire scene | 7.9 | 0.2 | 0.1 | 0.3 | 0.2 |

The colour faults (line-to-line yellow and green in those places, coloured edges) are about half as strong as from the raw disc, because
the film has already been separated cleanly. Not modelled: the player, the tube's colours and glow.

Test: `python sim/run_monitor_look_sim.py <work folder>` compares every setting on both rasters with the formulas.

## Room for it

The original Badlands board moved to [its own core](badlands_core.md).

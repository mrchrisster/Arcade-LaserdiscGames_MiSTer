# Thayer's Quest: the voice chip

The game speaks through a Silicon Systems SSI-263 (Votrax SC-02). `rtl/sound/sc02/` models it.

## What was wrong (up to 20261230)

| | Before | Now |
|---|---|---|
| Chip clock | 860 kHz (from MAME) | 1.0 MHz |
| Phoneme table | guessed values | read from the chip's die |
| B D P T K | silent gaps, no burst | closure, then a burst when the next sound opens |
| Transitions between sounds | almost instant | glide over a frame or so, as on the chip |

## The clock

The game writes the pitch for each phoneme. The pitch is clock / (8 x (4096 - I)). For "press any key to continue":

| Value from the program at 860 kHz | Real cabinet | Ratio |
|---|---|---|
| 112 Hz | 130 Hz | 1.16 |
| 93 Hz | 108 Hz | 1.16 |
| 80 Hz | 93 Hz | 1.16 |
| 70 Hz | 82 Hz | 1.17 |

860 kHz x 1.163 = 1.00 MHz. The speed fits too: the chip counts time with the same clock. Source: <https://www.youtube.com/watch?v=5Y76TYLW7UA> from 7:08, measured in the player (pitch and band levels only).

## Where the data come from

- Register behaviour: the data sheet, `sc02_regs.v` (Ian).
- Phoneme table, filter tuning, transitions, closures, noise paths: the [ssi263-speech](https://github.com/tgeczy/ssi263-speech) project (MIT License, Copyright (c) 2026 Tamas Geczy and contributors). It read the table from the [Visual6502 die photographs](http://www.visual6502.org/images/pages/Silicon_Systems_SSI_263P_die_shots.html), checked it against Rob Elmer's Casso, and measured real chips. Our core is a fixed-point rewrite, not a copy of its code.
- `gen_tables.py` writes the three table files.

## Differences from that model

- The noise (S, T, K, F) is twice as loud. The S in the real cabinet's recording is about 6 dB stronger against the vowels than the model gives. This is one recording through a speaker and a microphone, so it is the least certain number here.
- A stop's burst comes when the next phoneme is loaded, not a third of a phoneme earlier. The HFC hold also releases with a burst; the recording shows one at the K of "continue".
- No swell of the noise in Z, V and voiced TH, and no 0.2 share of the rounded voice pulse.
- The board's own output filter is not modelled.

## Checks

- `sim/run_sc02_sim.sh`: plays a row of test sounds and compares every output sample with `sim/sc02_model.cpp`.
- Result on 2026-12-31: PASS, 4.6 % average difference; what remains is a pitch pulse about 0.1 sample off. The volume, sound codes, pitch and noise registers were compared one by one and agree.
- Build of 2026-12-31 (seed 5): 41,337 ALMs, 536 M10K, timing gate passed.
- Not yet heard on a MiSTer.

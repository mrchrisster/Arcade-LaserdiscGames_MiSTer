# LD-V1000 multi-track jumps

## Why the tracking input matters

Pioneer service manual VRT-018-0, pages 11–12 (section 2-1 and Fig. 2-12),
describes the loop opening on the falling edge of MULTI JUMP TRIG and
closing on JUMP CLR at count zero. The core uses the mechanical jump
state for PPI0 port C bit 6. A loaded counter can wait before the trigger,
and a zero preset means 256 tracks. Using the count alone would get both
cases wrong.

The VYW-053 firmware (CRC32 31ec4687) handles B1 through BA at 0x1CF3.
It loads ten times the low nibble into the counter and starts the jump.
The timer interrupt tests PC6 at 0x0EDF. With PC6 low it can progress to
the residual count check at 0x0F14. If bit 3 is set, the CPU can reverse
PB5 before the remaining steps finish. With 29 tracks left in an 80-track
jump, 51 forward and 29 reverse steps give a net 22 tracks. A normal
playback advance in that interval gives the 23 seen in the SDQ trace.

## The disc turns on during the jump

The core steps one track every 50 us, as MAME does. A real slider needs much
longer, and on every revolution meanwhile the spiral carries it one picture
further. `ldv_mech` adds this: one track outward for every 42 tracks jumped
(`MJ_SPIRAL`), which stands for about 0.8 ms a track.

The evidence is Super Don Quix-ote (trace of 2026-12-27, film with the disc's own
picture numbers). All five searches in the trace landed exactly on the first
picture of a scene (5401, 5601, 6301, 10250, 12569), so the numbering is right.
Two jumps landed short and showed the end of the failure scene for a moment:

| Command | Sent at | Landed before | New scene starts | Lands now |
|---|---|---|---|---|
| B7, 70 tracks | 11076 | 11147 | 11148 | 11148 |
| B9, 90 tracks | 10823 | 10915 | 10917 | 10917 |

A second trace the same day, with the gain in place, still showed one picture of a
failure scene: B3, 30 tracks, sent at 17026, landed at 17057; the new scene starts at
17058. A jump under 42 tracks gained nothing. A real player also needs time to settle
after the slider stops, whatever the distance. `MJ_SETTLE` adds this as the time of 36
tracks (about 29 ms), so the gain is (tracks + 36) / 42, rounded down: none for up to
5 tracks, 1 up to 47, 2 up to 89, 3 from 90.

| Command | Sent at | New scene starts | Without gain | With 1 per 42 | With settling |
|---|---|---|---|---|---|
| B9, 90 | 10823 | 10917 | 10915 | 10917 | 10918 |
| B7, 70 | 11076 | 11148 | 11147 | 11148 | 11149 |
| B3, 30 | 17026 | 17058 | 17057 | 17057 | 17058 |
| B3, 30 | 16937 | 16968 | 16969 | 16969 | 16970 |
| B4, 40 | 6300 | 6340 | 6341 | 6341 | 6342 |
| B8, 80 | 6532 | 6612 | 6613 | 6614 | 6615 |
| B7, 70 | 6738 | 6808 | 6810 | 6811 | 6812 |
| B2, 20 | 12980 | 12998 | 13002 | 13002 | 13003 |

The settling time is chosen to fit this game; at least 12 tracks are needed for B3.
When comparing with a film, mind its first picture: this one starts at disc picture 3600.

A multi-jump starting on field 0 (`!fieldnum`) has no natural `adv_now` on the next
fetch, which made `B3` at 17026 land at 17057 (1 short of 17058) when the command
arrived on field 0 instead of field 1. `ldv_mech` now adds +1 on the first spiral gain
when a multi-jump starts on field 0 of a running disc (`fpos_run && !fieldnum`), so
field 0 and field 1 jumps land on the same picture.

The other jumps in the first trace land inside the right scene with or without the gain.
With the real VYW-053 program in simulation the game's own command sequence
(CD, FD, A3, C2 repeated, then B9, B7, B5, B8) gains 2, 1, 1 and 1 pictures.
Without CD and A3 before it the program ignored B5 to B9 in that bench.
0.8 ms is deduced from this game, not taken from Pioneer's documents. The two
places allow one gained picture per 36 to 45 tracks.

## Stopping the disc

The game's stop command makes the player jump back one track every revolution. `ldv_follow` turns that into a stop of the picture.
If the picture was one off at that moment, it used to send a search at once. A search during play lets the picture run on for the
seek tail (three pictures), so Badlands could show 2848 to 2850 after the stop at 2847 before its jump back. Now the picture stops
first, and an off-by-one is corrected afterwards.

In `ldp_top`, `ldv1000_fw` is frozen during `pause | disc_hold` so its head does not run ahead during a seek. Its `field_tick`
counter (`fw_fcnt`) must freeze with it: if `field_tick` kept running during `disc_hold`, releasing the hold shortly before the next
field tick chopped the field short before VBI / jump-back, making `ldv_follow` see `C_PLAY` and loop `PLAY -> STOP -> SEARCH` on a
still frame.

## Regression checks

Run `python sim/run_ldv_skip_sim.py --full` with Icarus Verilog. The port
test drives the CPU memory bus using the firmware's 8255 mode words. It
checks the actual PC6 and counter readbacks for forward and reverse motion,
preset, pause and wrap. `sim/ldv_still_tb.sv` checks that a corrective
still-frame search across `disc_hold` settles without looping. The separate
follower test covers 112 jump/fetch alignments (both field 1 and field 0) at
both reduced and native clock rates. Neither test boots
the player ROM. The mechanical model still uses a fixed 50 us per step
and does not model analog braking over the final eight tracks. The time a real
jump takes appears only as the gained pictures.

For a hardware check, launch Super Don Quix-ote in Firmware mode, verify the
running MiSTer process names the intended RBF, and capture the seek ring
as described in tools/ldtrace_decode.py. Compare the first HOST B1–BA byte
in each command burst with the corresponding LDOP SKIP and SEEK target.
A repeated HOST sample after a seek can be the same command held by the
game. SDQ uses a 29.97 fps disc. Allow for normal playback advancing during
the jump. The previous build repeatedly moved from 11752 to 11775 on B8,
far short of the 80 tracks requested. Check both the recorded landing and
the visible branch after a successful move.

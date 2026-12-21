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

## Regression checks

Run `python sim/run_ldv_skip_sim.py --full` with Icarus Verilog. The port
test drives the CPU memory bus using the firmware's 8255 mode words. It
checks the actual PC6 and counter readbacks for forward and reverse motion,
preset, pause and wrap. The separate follower test covers 102 jump/fetch
alignments at both reduced and native clock rates. Neither test boots
the player ROM. The mechanical model still uses a fixed 50 us per step
and does not model analog braking over the final eight tracks.

For a hardware check, launch Super Don Quix-ote in Firmware mode, verify the
running MiSTer process names the intended RBF, and capture the seek ring
as described in tools/ldtrace_decode.py. Compare the first HOST B1–BA byte
in each command burst with the corresponding LDOP SKIP and SEEK target.
A repeated HOST sample after a seek can be the same command held by the
game. SDQ uses a 29.97 fps disc. Allow for normal playback advancing during
the jump. The previous build repeatedly moved from 11752 to 11775 on B8,
far short of the 80 tracks requested. Check both the recorded landing and
the visible branch after a successful move.

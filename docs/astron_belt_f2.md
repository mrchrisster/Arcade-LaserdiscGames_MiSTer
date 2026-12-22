# Astron Belt and the LD-V1000 command F2

Astron Belt stopped on the real Pioneer firmware (VYW-053, CRC32 31ec4687): it repeated command `F2` for ever.
It ran past that point only on the HLE player. GP World uses the same handshake.

## Cause (from both ROMs)

Astron Belt exchanges one byte with the player per field, in its NMI (0066 -> 0FAD). It keeps a command in the
latch until the player's READY bit (status bit 7) goes **low** (0FB8), and only then writes `FF`. It sends the
next command once READY is high again (0FCA).

The firmware does know `F2`. It sets bit 1 of 847E (10AD); `FA` clears it (10B3). In that mode it accepts a byte
every field with no `FF` in between, and the status routine takes 0399 -> 03C4, which never lowers READY. The
mode is set before the next status goes out, so even `F2` itself gets no READY low. The game waits for ever.

Answering only the first `F2` would not help: the firmware would stay in the mode and the next command would hang.

## Fix

`ldv1000_fw.sv`, input `f2_ack_en`, on for Astron Belt only (`ldv_f2_ack` in `ldp_top.sv`):

- when the firmware reads its command port and the host is sending `F2`, the firmware gets `FF`, so it never
  enters the mode;
- READY reads low to the host from that poll until the first poll that sees another byte.

The game always sends `FF` between commands, so it does not need the mode. Everything else still goes through
the firmware. This is a deliberate difference from a real player: how the original cabinet got past `F2` is not
known. Other games are unaffected. GP World stays on the HLE until this has been tried with it.

## Check

`python sim/run_ldv_f2_sim.py --player <VYW-053 ROM>` runs the real firmware on the core's Z80 against a host
that follows the game's handshake. It needs ModelSim and the ROM, which is not in the repository. Without the
answer it must hang at `F2`; with it, the following search for frame 328 must finish.

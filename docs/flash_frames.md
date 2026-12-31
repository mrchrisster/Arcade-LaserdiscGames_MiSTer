# Flash frames: a wrong picture for a moment at a scene change

Started 2026-12-31. This is the one place to track the problem: add every new sighting, measurement and attempt here.

**Status: open.** Two causes are fixed, one fix is being built, and the cause of the flash at the end of a scene is not known.

## Rule for this problem

"A real player would do that too" is **not an accepted explanation** unless it was measured on a real player or seen in footage of
one. It was given for Badlands on 2026-12-30 from a simulation only. The user doubts it, above all for Dragon's Lair Enhanced, and
the timing below supports the doubt: that game asks for the jump at the exact end of the scene, which leaves a real player
no time to show the next picture either. Our own model of the player is not evidence about a real one.

## The kinds of flash

| | What is seen | Where | State |
|---|---|---|---|
| A | Black flash at every jump | all games, MPEG-2 core | fixed 2026-12-15 (`2b02ecd`) |
| B | Last picture of the **old** (failure) scene after a jump | Super Don Quix-ote | fixed for the recorded jumps (`0040667`, `fc1fd75`, `1b5682a`), by a fitted number |
| C | First picture of the **next scene on the disc** at the end of a scene | Dragon's Lair Enhanced (CHD core), Badlands (MPEG-2 core) | **open** |
| D | Picture runs on, or stays, while the player searches | MPEG-2 core with player firmware | fix being built, not tested |
| E | A still that hops between two pictures | Super Don Quix-ote | changed in `1b5682a`; not confirmed by the user |

## C: the open one

### Dragon's Lair Enhanced, CHD core `36f6391`, 2026-12-31

Seen by the user on "mister van". The core's jump record was saved right after it (18 jumps).

- Death scene: pictures 19872 to 19925, then the next scene from 19926. **The disc stopped at 19926.** Which jump the user saw is not
  known; this was the last one.
- The other scene ends in the record that were compared with the film stopped on the very last picture (10600, 19053) or one before
  the end (27048, scene ends at 27049).

![pictures 19923 to 19926](images/flash_dle_19926.png)

Times after the disc starts to play:

| | Scene length | Game sends the last byte (F7) | Player stops, picture off |
|---|---|---|---|
| 19872 to 19925 | 54 pictures = 2.252 s | 2.252 s | 2.269 s (**17 ms too late**) |
| 10565 to 10600 | 36 pictures = 1.502 s | 1.484 s | 1.500 s (1 ms to spare) |

So the game sends F7 at the end of the scene, and a flash depends on a few milliseconds. On a machine without the flash, the disc must
start later, the picture must go off sooner, or the game must run slightly faster than in our core.

### Badlands, MPEG-2 core 20261228, 2026-12-30

- The game sends "stop" on the scene's last picture. The player firmware, in simulation, holds one or two pictures later, depending on
  the field in which the byte arrives (sent on 182, held 183 or 184).
- The scene table leaves one spare picture between neighbours (4114-4276, 4278-4440), so two late is the flash. It stays for
  about 0.1 s, until the search bytes are in.
- The film numbering is right: ten scene starts checked.
- In our film the spare picture is a blend of both scenes. What the original disc has there is not known.

### Ruled out

| Idea | Why not |
|---|---|
| Held picture during the jump (MPEG-2) | The CHD core shows C too, and it blanks during jumps |
| Film numbering off by one | Searches land on the first picture of the scene (Super Don Quix-ote 5 of 5, Badlands 10 of 10) |
| Wrong player firmware | VYW-053, the same bytes as the dumped Badlands chip |
| Slow storage | No missed pictures in the CHD log of that game (`miss=0`) |
| Transport ahead of the modelled head after PLAY | Simulated 2026-12-31 for all four pulldown positions: the transport is level with the head or one picture **behind** it, never ahead |

That last test also gives the time from the PLAY byte (FD) to the next picture: 50 to 67 ms for the modelled head and 83 to 84 ms for
the transport (one of seven runs: 116 ms for both). The CHD core shows the head's picture, so it changes earlier than the MPEG-2 core.

### Ideas still open, none proven

1. **The disc starts too early after a still.** Our head moves on at once. The transport, 17 to 33 ms later, would already be late enough for the
   19872 scene. Cheap to try in the CHD core.
2. **The picture goes off too late.** 13 to 17 ms pass from F7 to picture off in the record. Check that delay in the firmware and the schematics.
3. **The game's clock.** Compare our Dragon's Lair interrupt rate with the board's crystal. An error of 0.8 % is enough here.
4. **Pulldown phase.** `FILM_PHASE = 2` is assumed. The raw disc captures hold the real position of every picture number, so this can be measured.

### Next steps

1. Read the scene lengths from the Dragon's Lair Enhanced program and compare all of them with the scene ends in the film. This shows
   how much delay the authors counted on.
2. Check ideas 3 and 4 against the schematics and the captures.
3. Only then change the player model. Test every change against **all** jumps recorded so far, in Dragon's Lair, Super Don Quix-ote and
   Badlands, not just the one that flashed.
4. Look for footage of a real Dragon's Lair or Badlands cabinet that can be stepped picture by picture.

## D: the picture during the search, MPEG-2 core

The firmware switches the picture off for a search. The MPEG-2 core only logged that signal, while the CHD core obeys it. In Dragon's Lair and
Space Ace there is more: after a stop the picture runs on for up to **four** pictures (`stop_tail_eff`, `596ef8c`). That was added because the
picture trailed the disc and death scenes froze half closed. It can carry the picture into the next scene, and would explain why the
CHD core, which has no such run-on, looks cleaner. It has been marked "on hold, awaiting a decision" since December 15.

Being built (2026-12-31): black from the firmware's picture-off until the new picture is ready. Not tested. It hides D, not C.
Open: is the run-on still needed now that seeks no longer reset the decoder?

## B: relative jumps in Super Don Quix-ote

The game says "jump 70 pictures on" instead of naming a picture. The disc turns during a real jump and gains pictures; ours gained none.
Now one picture per 42 tracks, plus a settling time worth 36 tracks, plus one for a jump that starts on the first field. **These numbers
were fitted to this game**, not taken from Pioneer. Details and all jumps: [ldv1000_multi_jump.md](ldv1000_multi_jump.md).

## History

| Date | Commit | What | Result |
|---|---|---|---|
| 12-14 | `596ef8c` | Dragon's Lair: picture runs on 4 pictures after a stop; no new search within 2 pictures of a stop | death scenes close; may cause D |
| 12-15 | `2b02ecd` | Seek without resetting the decoder | A gone |
| 12-21 | `da050b4` | Late pictures from the search before (rapid searches) | in place |
| 12-27 | `0040667` | Disc turns during a jump | B better, short jumps not |
| 12-27 | `fc1fd75` | Settling time; the picture stops before a still is corrected | B at 17026 landed one short again when the command came on the other field |
| 12-28 | `1b5682a` | Same landing on both fields; field clock frozen during a seek | released as v20261228; B and E not confirmed by the user |
| 12-29 | `36f6391` | CHD core: wait for the new picture before moving on (HLE player only) | not checked live |
| 12-30 | - | Badlands on the office MiSTer: C found, nothing changed | "real machine" explanation, not proven |
| 12-31 | - | Dragon's Lair Enhanced on the CHD core: C recorded and measured | this document |

## How to record one

1. Leave the game loaded: loading another one overwrites the record.
2. Save the ring from the MiSTer with the command at the top of `tools/ldtrace_decode.py`, and decode it with that script.
3. For each jump note: target, time of `LDOP PLAY`, time of the F7 byte, time and picture of `LDOP STOP`, time of picture off.
4. Compare the stop picture with the film, five pictures before and after. Mind the film's first picture: disc 1 for Dragon's Lair
   Enhanced, 3600 for Super Don Quix-ote, 151 for Badlands.
5. Add it here, with core version, player mode (firmware or HLE) and film.

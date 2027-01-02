# Flash frames: a wrong picture for a moment at a scene change

Started 2026-12-31. This is the one place to track the problem: add every new sighting, measurement and attempt here.

**Status: open.** Two causes are fixed, one fix is being built. The flash at the end of a scene in Dragon's Lair Enhanced is measured in
26 of 78 jumps (v1.1). Way out for now: program **v2.1 with "LD Player" on LD-PR7820**, no overrun in the test. The fault in our player is not found.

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
| D | Picture runs on, or stays, while the player searches | MPEG-2 core with player firmware | black since 20261231b (Dragon's Lair, Space Ace); user has not judged it yet |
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

### 81 jumps from one evening (CHD core `LaserdiscGamesCHD_20261229`, 2026-12-31)

The user saw "lots of flash frames". The whole record was saved (ldtr2.bin, md5 `743814d483beab1dc7e42f3232ba7aaa`, on the Mac). 78 jumps have a stop record.
For each, the picture on which the player stopped was compared with the cut in the film (largest picture change nearby):

| The player stopped | Jumps |
|---|---|
| on the second picture of the next scene | 3 |
| on the first picture of the next scene | 23 |
| on the last picture of the old scene | 19 |
| one or two pictures earlier | 2 |
| no clear cut near the stop | 31 |

So 26 jumps ran into the next scene, by one or two pictures.

**The program was v1.1** (launcher "CHD Dragon's Lair Enhanced", `dle11.zip`): its scenes match v1.1 to a few milliseconds.

**The game runs at the right speed in our core.** The original program was run on a PC against an ideal player (Z80 emulator, strobes every
field). Digits also come 33 to 67 ms apart there, and the same scene ends at the same time (PLAY to first digit):

| Scene | PC | mister van |
|---|---|---|
| 1823 | 2.386 to 2.453 s | 2.436 s |
| 9149 | 5.189 to 5.272 s | 5.189 and 5.239 s |
| 10565 | 1.268 to 1.301 s | 1.285 s |

How fast the player answers PLAY, and joystick moves, change nothing.
*Corrections: earlier versions of this page blamed a slow byte exchange, and then took the program for v2.1. Both were wrong. The first scene table was
read from the 1983 program, the one packed in the MPEG-2 film.*

**The author knew the effect.** From the notes that come with v2.1 (`readme21.txt`): DLE 2.x adapts to the player chosen with switch B3. Set to
PR-7820, scenes stop 3 pictures sooner than with LD-V1000, and if scenes play too long on other hardware, B3 should be set to PR-7820.
v1.1 does not do this.

Pictures left between the picture under the head when F7 arrives and the cut in the film (scenes without a clear cut near the stop left out):

| Program and switch | Where | Scenes with a cut | Into the next scene | Spare pictures otherwise |
|---|---|---|---|---|
| v2.1, LD-V1000 | office MiSTer, CHD core, simple player | 7 | 2 | 0 to 1 |
| **v2.1, LD-PR7820** | office MiSTer, CHD core, simple player | 7 | **0** | **2 to 4** |
| v2.1, LD-V1000 | PC | 123 | 43 | mostly 0 to 5 |
| v2.1, LD-PR7820 | PC | 60 | 4 (always 40594, by one picture) | 2 to 4 |
| v1.1, LD-V1000 | PC | 38 | 19 | mostly 0 to 1 |
| v1.1, LD-PR7820 | PC | 51 | 12 | mostly 0 to 1 |

| 1983 original, LD-V1000 | PC | 69 | 5 | mostly 1 to 3 |
| 1983 original, LD-PR7820 | PC | 71 | 10 | mostly 2 to 3 |

The 1983 program keeps one to three pictures in reserve with either player, so the LD-V1000 stays its default. Its few "into the next scene" cases (3963, 10021,
10565, 18486, 18662) were not looked at one by one. The MPEG-2 "Enhanced" film also carries this 1983 program (CRC32 `d3595eaf`).

The PC runs repeat scenes, and some of their "cuts" are movement inside a scene, so only the comparison between rows counts, not the exact numbers.
The office run had no moves on the stick (Dirk always dies).

What this says about our player: with LD-V1000 chosen, both programs leave next to nothing, even for a player that answers at once. The author would hardly have
accepted a flash in a third of all jumps, so a real LD-V1000 most likely starts the disc one or two pictures later than we do. Not proven.

### v2.1 on the MPEG-2 core: one flash, from the film (2026-12-31)

mister van, `LaserdiscGames_20261231`, v2.1 with LD-PR7820, film `lair_HD.tar`. The user saw one flash, at the drawbridge. The record (ldtr3.bin, md5
`09a37e148307c12b937653557a954ff5`, on the Mac) has one overrun in 24 seeks: F7 on picture 2045.

- `lair_HD.txt` starts the next clip (dls01d1) at 2044. On the real disc (Disc Capture film) the old scene lasts until 2048 and the next one starts
  at 2049, the number the game searches for. So 4 pictures are to spare there, and the flash comes from that film, not from game or core.
- Remedy: the Disc Capture film with the v2.1 program. The .tar carries the 1983 program, so the launcher has to override it (MRA index 1, byte 2 bit 3).

### Timing-corrected Blu-ray film: wrong scene starts in our list (2027-01-01)

mister van, core 20270101, v2.1 with LD-PR7820. Flash frames, and a death chime after which the game went on. Found by the MacBook session in the seek
record: the game searches 18226, the list started that clip at 18227, so the core opened the clip before, which has no such picture.

- Cause: the list had been made by matching whole clips against the disc, which leaves an error of one picture.
- Fix: starts now come from the scene tables in the programs themselves (Rev F2, v1.1, v2.1; number in two bytes, low byte first). 49 starts changed, 48 by one picture,
  one (dls31b) by two. File md5 `71f33b18ed2a8e162cc12997467ad464`. Not played yet.
- Rule for every film: a clip must start on the number the game searches for, never one later.

### v2.1 in prototype mode: clapperboards between scenes (2027-01-01)

Measured by the MacBook session: mister van, core 20270101, LD-PR7820, Game Mode Prototype (DIPs 23,40), film `Dragon's Lair Enhanced.tar`. Record tr.bin,
md5 `a3b01c6800f8bd28f512b6e69bf71412`, on the MacBook, 57 different jumps. The user saw "some slates and flash frames in between".

- The film has clapperboards right before many scenes. At least 7 jumps end on or next to the wrong picture: F7 is already on the next take at 37120, 43040, 43093, 43843;
  the cut comes one picture after F7 at 38410, 42998, 43791.
- The search then takes 0.2 to 0.5 s, and the core held that wrong picture all the time, so it is seen as a slate and not as a flicker (from source and record, not captured).
- The same scene ended on 38409 once and on 38410 the next time.
- Black during searches should hide the long hold. A single picture can still show when F7 is already late, or through byte 1 of the launcher (one picture of run-on).
  To be tested: run-on 0 for v2.1 with LD-PR7820 (menu: Segment Tail 0).

**Prototype mode only on a film that has the scenes.** With the Blu-ray film (ends at 31606) the game searched 31715, 32759 and 32911; all opened the last clip, a
death scene (mister van, core 20270101d). The launcher decides now: "Enhanced v2.1" has no Game Mode and stays Standard, "Enhanced v2.1, Prototype Scenes" has it.
Switches saved under an old launcher stay in force even when the menu no longer shows them.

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

1. **Our LD-V1000 starts the disc one or two pictures too early after a still**, or blanks too late. Fits the numbers above.
2. **Pulldown phase.** `FILM_PHASE = 2` is assumed. The raw disc captures hold the real position of every picture number. At most one field.
3. The game's clock is unlikely: 30.518 Hz is the 4 MHz CPU clock divided by 2^17, as in MAME.

### Next steps

1. v2.1 with "LD Player" on LD-PR7820 is on mister van. First tests by the user, 2026-12-31: no flash frames so far (relayed by the MacBook session).
   If it stays clean, make it the default in the v2.1 launcher.
2. Find the missing one or two pictures in the LD-V1000 model; test a change against **all** recorded jumps (Dragon's Lair, Super Don Quix-ote, Badlands).
3. Footage of a real cabinet: found for the PR-7820, 9 scene changes looked at, no flash of the next scene at 1/15 s steps
   ([menu_defaults.md](menu_defaults.md)). Still to do: every picture (1/30 s), and a cabinet that surely has an LD-V1000.

## D: the picture during the search, MPEG-2 core

The firmware switches the picture off for a search. The MPEG-2 core only logged that signal, while the CHD core obeys it. In Dragon's Lair and
Space Ace there is more: after a stop the picture runs on for up to **four** pictures (`stop_tail_eff`, `596ef8c`). That was added because the
picture trailed the disc and death scenes froze half closed. It can carry the picture into the next scene, and would explain why the
CHD core, which has no such run-on, looks cleaner. It has been marked "on hold, awaiting a decision" since December 15.

In `LaserdiscGames_20261231b`: black from the firmware's picture-off until the new picture is ready, **only for Dragon's Lair and Space Ace**. The
other games keep the last picture. Seen black between scenes on the office MiSTer. It hides D, not C. With LD-PR7820 the last picture stays.
Open: is the run-on still needed now that seeks no longer reset the decoder?

### Slow jumps with the Disc Capture films (fixed in 20261231b)

To show a picture the decoder has to work through up to 12 pictures before it. At 14 Mbit that takes 300-430 ms. The firmware gave up after
300 ms and started over, so 7 of 15 jumps took 0.92-1.02 s (v2.1, film `Dragon's Lair Enhanced (Disc Capture).tar`, office MiSTer). Now it waits as
long as pictures keep coming (`wait_preroll` in `fw/main.c`): the same jumps take 0.51-0.63 s, no restart in 39 jumps of three games.

Scene ends in the same test: v2.1 with LD-PR7820 0 of 13 into the next scene (2-4 pictures to spare); 1983 program with LD-V1000 3 of 18,
up to 5 pictures. **C is still open for the 1983 program.**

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
| 12-31 | 20261231b | Black during the search; no restart of slow jumps; launcher can bring its own program (v2.1 + Disc Capture film) | office test passed |

## How to record one

1. Leave the game loaded: loading another one overwrites the record.
2. Save the ring from the MiSTer with the command at the top of `tools/ldtrace_decode.py`, and decode it with that script.
3. For each jump note: target, time of `LDOP PLAY`, time of the F7 byte, time and picture of `LDOP STOP`, time of picture off.
4. Compare the stop picture with the film, five pictures before and after. Mind the film's first picture: disc 1 for Dragon's Lair
   Enhanced, 3600 for Super Don Quix-ote, 151 for Badlands.
5. Add it here, with core version, player mode (firmware or HLE) and film.

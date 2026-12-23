# M.A.C.H. 3: DISC ERROR after losing a life (fixed 2026-12-22)

**Seen.** Build 20261222h on a MiSTer: "DISC ERROR  STAY PUT" while the disc stood still after a lost life; the game then went on
from the start of the current target data block.

**Cause.** The program looks at "target buffer ready" (5807 bit 3) once per field and gives up on the disc after 240 fields without it
(counter 0FD5, routine 8336). While the disc plays, a data block comes every 53 disc frames. While it is paused none comes, but
the real board's break-in-transmission detector keeps the bit set. Daphne sets it on the pause command and leaves it until
the next block. The core cleared it after one field, so every pause longer than four seconds ended in the error. The disc log
showed it: pause command, 3.97 s, second pause command, then a search to frame 2318 + n x 53.

**Fix.** `rtl/mach3/Mach3.sv`, `tgt_hold`: the bit stays set after a pause until a search, a play command or a new block.

**Check.** The original program in a PC model of the board, with the real target data: with the old behaviour DISC ERROR
comes 242 fields after the pause; with the new one it does not come at all in the same run.

On a MiSTer with the fix, a game ran from the coin to the high score entry with lost planes on the way and no DISC ERROR.

**The canyon flight between games** is the attract mode, not a game that failed to start: the title, "CHOOSE YOUR GAME", then disc frames
181 to about 2270 (70 seconds: fighter, bomber, both side by side), and again from the title. The plane weaves by itself. Holding the stick
left or right during it changed nothing, in the PC model and on a MiSTer.

Sound effects, music and speech: [`mach3_sound_board.md`](mach3_sound_board.md).

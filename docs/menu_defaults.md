# The OSD menu: defaults and why

Rule (2027-01-01): **every default is what the cabinet did**, with one exception: Quick Start is on, because most people do not want to wait (decided 2027-01-01). Operator settings are under DIP Switches. Our own additions that change the game or the player are on
the page "Hacks (not original)". When we do not know what the original did, this page says so.

## Hacks (not original)

| Option | Default | Basis | Sure? |
|---|---|---|---|
| Picture in Search | Black | LD-V1000: its own program switches the picture off and on again. PR-8210: its program controls the picture too (MAME runs it). Sony LDP-1450: MAME's model, not the real program. PR-7820: the screen goes empty in footage of an original cabinet (see below). The picture stays black until the search is over. Before September 2026's option the original core held the picture, and it stayed the default until 20270101. Singe games always hold the picture (black flashes there were judged wrong) | LD-V1000 and PR-7820 yes, PR-8210 and Sony likely |
| Fast Search (CHD core only) | Off | Players without their own program search for 0.5 s, the value Daphne and the core of October 2026 use. It lies within what footage of original cabinets shows (see below). On = 0.07 s, which the CHD core did until 20261229 | that it is not instant: yes; the 0.5 s: about right, a PR-7820 was often slower |
| LD-V1000 Player | Firmware | The player's original program. HLE is our imitation | yes |
| Seek Delay | 0 | Adds nothing to the modelled search time. That time itself is partly estimated | medium |
| Scene Run-On | Launcher (0 to 3) | Pictures the disc runs on after the game asked for the next search (only if it was still playing). Came in as a tunable number (`f5d6052`); **no measurement behind it**. Our picture trails the disc, so 0 may cut a scene short, more may show the next scene | **no** |
| Quick Start | **On** | The exception to the rule above; Off = like the cabinet. Dragon's Lair Rev F and F2, Enhanced 1.1 and 2.1, Space Ace A to A3: two waits of 7.9 s in the program, and 3.5 s of self test before them. On = 0 and 0.13 s, self test 0.1 s. Off also undoes the patch in films packed by older setup scripts (`rtl/dl_quick_start.sv`) | yes |
| Training (Arrows) | Off | Dragon's Lair, Space Ace; ours. On the main page of the menu, not under Hacks (user's choice) | yes |
| Skip Name Entry | Off | Thayer's Quest; ours | yes |
| Steering | Normal | GP World; the other values widen the dead zone | yes |
| Up/Down | Normal | Cobra Command; the program steers like an aircraft | yes |

Not in the menu, same for everybody: in Dragon's Lair and Space Ace the picture runs on for up to 4 pictures after a **stop**, because our picture trails the disc and death
scenes froze half closed (see [flash_frames.md](flash_frames.md)). Not measured against a real player.

## What original cabinets show (footage, 2027-01-01)

Measured in YouTube clips in steps of 1/15 s: how long the screen stays empty. Fades in the film and camera movement are in the numbers, so they are
good to about 0.1 to 0.2 s and single values may not be searches.

| Clip | Player | Empty screens | Typical (median) | Range |
|---|---|---|---|---|
| [Showbiz Pizza Dragon's Lair](https://www.youtube.com/watch?v=WKfx2x-W3ik) | PR-7820 (named in the clip) | 11 | 0.7 s | 0.5 to 1.7 s |
| [Atari Dragon's Lair](https://www.youtube.com/watch?v=pLGqlAe6utI) | Philips 22VP932 (owner's statement) | 12 | 0.6 s | 0.2 to 0.9 s, once 3 s |
| [Original Space Ace](https://www.youtube.com/watch?v=9PKmCrULJb8) | not named | 22 | 0.6 s | 0.1 to 1.1 s |

The PR-7820 clip was also checked by eye (9 gaps): an empty, glowing screen, no picture of the next scene at 1/15 s steps. Shorter flashes could be missed.

**Start-up cards.** The disc begins with test and coin cards. A [cabinet with a real LD-V1000](https://www.youtube.com/watch?v=KQnssshUWGY) (1:32 to 1:40) shows
"ROM checksum failed", then the coin cards, then the attract mode; the PR-7820 clip also begins with the cards. So the cards running past are original.
Until 20270101 the MPEG-2 core showed nothing there, because it waited for the first search; now the film starts with the disc (`fw/main.c`). Whether the
clips begin at power-on is not known.

**Start-up of an original Space Ace** ([Dragon's Lair (and Space Ace) boot-up explained](https://www.youtube.com/watch?v=IGCc-JU4_FQ); player not named). Times
after the click of the power switch, from sound and picture:

| Time | What |
|---|---|
| 3.7 s | first beep, about 590 Hz, 0.1 s; numbers on the score board (the maker: a speed test of the board's interrupt) |
| 19.9 s | second beep, score board cleared. Only now the disc player is used (the maker: with a dead player the game hangs here) |
| about 26 s | the disc is heard, pictures of the attract mode |
| 36.5 to 37 s | sound off, screen empty, then the attract mode begins again with the logo |
| by about 39 s | the maker reports the third beep; not separable from the other sound |

So the attract mode **starts twice on the original too**, with about 10 s of it before the restart. The short waits in packed films cut that to 2 s. The
16.3 s between the first two beeps fit the program's two waits of 7.9 s (Quick Start off).

## Video

| Option | Default | Basis |
|---|---|---|
| Monitor Look, Composite Effects | Off | A look, not a behaviour. Useful on HDMI. On a CRT it depends on the cable: over composite the effect would come twice, and we cannot see how a CRT is connected |
| Video Timing | Auto | CRT 480i when MiSTer.ini is set up for a CRT, else HDMI 480p |
| LED Bar | On | Dragon's Lair and Space Ace had a score display next to the monitor |
| CRT offset and scale, Flip, Scanlines, Aspect Ratio | neutral | |

## Main page

Autosave Scores is on for the boards listed in [high_scores.md](high_scores.md). Disc Side stands for turning the disc over.

## Where the start of Dragon's Lair goes

Measured on a MiSTer on 2027-01-01 (Rev F2, packed film of 589 members on a USB drive), from "load core" to the attract mode:

| Part | Original | Quick Start until now | Core 20270101d, measured |
|---|---|---|---|
| Loading the core | 0.7 s | 0.7 s | 0.7 s |
| MiSTer hands over the film: `delay="1"` in the launcher | about 1 s | about 1 s | 0 (`delay="0"`; without `delay` MiSTer ignores the line) |
| The core looks up every clip in the film | 2.5 s | 2.5 s | under 1 s: a hash per clip name instead of comparing the names |
| The program's self test: an empty loop 1.9 s, 50 timer ticks 1.6 s | 3.5 s | 3.5 s | 0.1 s |
| The player's firmware starts the disc | 1.2 s | 1.2 s | 1.2 s |
| The program's two waits | 15.8 s | 1.6 s | 0.13 s |
| Commands, first search, first picture | about 1.3 s | about 1.3 s | about 1.3 s |

These rows are not every step: the original start took 42 to 43 s in all, the former Quick Start about 14 s. Core 20270101c: picture after about 5 s, 20270101d: about 3.5 s.

Fault in 20270101c to e: the shortened self test sometimes measured the timer wrongly, and Enhanced 2.1 then stood still in its first scene. Fixed in 20270102; the test takes one tick (0.03 s) longer.

A launcher that lists ROM zips which are not in `games/mame` costs 8 s more: MiSTer shows an error and waits. Launchers made by
`laserdisc_setup.sh` do not list them when the ROMs are in the film.

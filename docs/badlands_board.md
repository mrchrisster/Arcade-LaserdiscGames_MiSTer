# Badlands (Konami, 1984)

The original program (MAME set `konblands`) runs on `rtl/boards/badlands/Badlands.sv`: a 6809, an SN76489, one
character layer and a Pioneer LD-V1000. The board follows the schematics in the operator manual.
MAME's `badlands.zip` is a different game (Atari, 1989).

## How it was checked

| Part | Check |
|---|---|
| Program and board | `sim/run_badlands_sim.py`, 900 fields (15 s): the real ROMs start up, set the player up, search 151, play attract mode; after a coin and PASS they search 2814 and play the first scene. All 26,651 sound writes, gun shots included, equal those of a separate C++ model of the board |
| Rest of the game | followed in that C++ model: both kinds of start, scenes, shooting, scores, lives, game over, service mode. Not in the RTL simulation |
| Player | `sim/run_ldv_f2_sim.py --seq`: the bytes the game sends, on the LD-V1000's real firmware: searches to 151 and 2814, reverse skip of 20, single steps, play |
| Renderer | `sim/badlands_ovl.py`: a dumped picture matches a separate drawing pixel for pixel; a line takes 1,728 of 5,080 clocks |

## What the board does

- Crystal 14.31818 MHz, pixel clock half of it; the 6809 and the SN76489 both run at 1.79 MHz.
- `0000` read SW2, write sound data (bits reversed); `0800` read SW1, write player command; `1000` read player status;
  `1000-1007` write switches (lamp, counters, 3 overlay opaque, 4 NMI on, 5 sound on, 6 IRQ on, 7 FIRQ on);
  `1800` read controls, write sound strobe; `4000` video RAM; `4800` work RAM; `5800` watchdog; `C000` program.
- NMI is the player's command strobe, IRQ its status strobe (the game runs in it), FIRQ 8 times a field (music).
- **Switch 3 makes colour 0 black instead of transparent.** The game sets it at power-on and clears it at the first search. It does not
  set it at a scene change (simulated coin start: switches stay `B0`/`B1` from the stop through the search). The black there is the player's own.
- **The picture after a stop.** The scene table (`C500` on) holds first and last picture, with one spare between neighbours (4114-4276,
  4278-4440). The game sends `FB` on the last picture; the player firmware (identical to the dumped Badlands EPROM) then holds one or two
  pictures later, depending on the field the byte arrives in (`sim/ldv_f2_tb.sv`: sent on 182, held 183 or 184), and stays visible until
  the search bytes are in, about 0.1 s. The core shows the picture the modelled head holds. Not compared with a real player.
- The game writes the sound data after the strobe; the chip is still waiting (READY) and takes the new byte.
- START (`1800` bit 3) plays the opening dialogue, PASS (bit 4) skips it. Holding both at power-on enters service mode.

## The player's F2 mode

The game sends `F2`, after which the LD-V1000 takes a byte in every field without a pause byte between and READY stays up;
`FA` ends it. The firmware does this itself; the built-in model does it for this board only (`ldv_f2_mode`).
Scenes repeat with a reverse skip: `20` (reverse, stopped) and then `31`-`3A` for 10-100 frames back.

## Differences from Daphne and MAME

- **Text position.** The board restarts its counters at the end of the disc's sync. That puts the text about two
  characters from where Daphne draws it. Derived from the schematic, not compared with a cabinet.
- **Switch 5 of SW2 sets the second bonus** (off 60000, on 70000): the service screen and the code at `E16D` agree.
  Switches 3, 4, 6 and 7 are not used.
- The sound goes through the board's 4.8 kHz low-pass (1K, 0.033 uF).

## The video

Use the Daphne set (`badlands-pc.m2v`, 44,408 pictures, all of the disc). The 1440x1080 Singe set was compared with it picture
by picture: it is an upscale of the same transfer (same dust, same blended frames), with less background texture and added
grain, and it has no match for about 7,000 of the disc's 43,382 pictures with content. It is not worth rebuilding as was done for Road Blaster.
It even carries the same damage: 20 groups of pictures (0.8 %) in the Daphne file are broken as published and show as stray
blocks for a fraction of a second. `tools/badlands_repair/repair.py` replaces just those, nine from clean copies of the same scene
elsewhere on the disc, the rest from ffmpeg's error concealment. The game plays without the repair too.

## Checked on a MiSTer (2026-12-22)

With the real player firmware, over screenshots: attract mode, coin, both starts (with the opening dialogue and with PASS), scenes, captions, score, lost lives, game over,
high-score entry, back to attract mode; all repaired groups. Not checked: sound by ear, scenes after the second stage, service mode.

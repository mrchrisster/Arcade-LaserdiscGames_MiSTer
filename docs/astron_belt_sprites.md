# Astron Belt: ships and shots

Until 2026-12-23 the core drew only Astron Belt's text layer, so the game looked like a film with a score: the player's ship, its shots
and explosions are sprites, and those were missing. (The enemy ships are part of the film.)

- **Engine.** `rtl/gpworld/gpw_sprites.sv`, GP World's line renderer, now draws both Sega games (`astron` input). The formats are nearly the
  same: Astron Belt has 32 entries of 16 bytes instead of 64 of 8, 8 bits per pixel instead of 4, and a row ends at a word of FFFF.
  There is one copy in the core, wired in `Arcade-LaserdiscGames.sv`.
- **Graphics.** ROMs 5286 and 5338 were already in the launcher's download. They go to DDR through GP World's loader.
- **Colours.** The pixel is an index into the 256 x 12-bit colour RAM at E000. Text is drawn over the sprites, as in Daphne.

**Checks.** `sim/run_sega_sprites_sim.py` compares whole pictures, made with the games' real graphics, with Daphne's drawing routine: six
pictures per game, no wrong pixel. On a MiSTer: ship, steering, shots, the explosion after a hit, "EXTENDED PLAY". GP World was tried again too.

The analog sound board (834-5195) is described in [`astron_belt_sound_board.md`](astron_belt_sound_board.md).

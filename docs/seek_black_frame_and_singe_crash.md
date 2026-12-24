# Seek black frame, flush-only seek, and the Singe save crash

Working notes from 14–15 December 2026, branch `blackfix`. They cover:

1. why every seek showed a black frame, and the two designs tried to remove it;
2. the design that shipped to `blackfix` (commit `2b02ecd`): a seek without a decoder reset;
3. the Singe crash that looked tied to save files (found: the frame catch-up loop);
4. smaller findings from the same sessions (Thayer's Quest frame file, timing, saves, tooling).

Status at the time of writing is in [section 8](#8-status).

## 1. The black frame

On every seek, `vldp_search()` in `fw/main.c` issued

```
MPEG_CMD = CDC_FLUSH | SOFT_FLUSH | VBUF_FLUSH | PREROLL_LOAD | skip
```

`SOFT_FLUSH` is the decoder's soft reset. It has been in the seek path since native
playback was added (`b6ee0e0`, 12 December), because it gave exact landings: the picture
slot allocator and the parser restart cold, so the preroll counter's count of pictures to
skip matches what the decoder emits.

The reset also clears the display path (`resample`, `disp_hstretch`, `pixel_queue`, the
display reader, the mixer). The screen therefore shows nothing until the target picture is
decoded, about 130 ms later. That is the black frame between scenes. It is in every core
built since 12 December, including the ones tested at the time as "old".

## 2. Approach A, dropped: reset the decoder, spare the display

Commit `63aa1cd` on `blackfix`. Kept for reference; do not build on it.

Idea: keep the soft reset, but exclude the display path from it, and restart the decoder on
picture slots the display is not showing.

- `MPEG_PAUSE_CTRL` bit 2 `QUIESCE`, bit 3 `KEEP`; `MPEG_STAT` bit 6 `DISP_QUIESCED`.
- `disp_rst = sync_rst | disp_keep` for the display modules; `dot_disp_rst` on the dot side.
- A fifth picture slot (slot 5) in the unused OSD area, `0x60000..0x78000` words
  (`mem_codes.v`, `mem_addr.v`), so the decoder has four slots besides the one on screen.
- `framestore_request` skips its full memory clear on such a reset (`keep_frames`).

What went wrong, in order:

| Problem | Cause |
|---|---|
| Partial frames in simulation | Stalling `resample` to wait for quiesce. Changed to gating only the frame store's display reads. |
| Picture dead after the first seek on hardware | `framestore_response` discards every memory response for 65536 cycles (0.8 ms) after a reset. The shortened clear let new reads start inside that window; their data was lost and the decoder hung. The simulation uses 128/256 cycles for both, so it passed. |
| A torn "half frame" at the end of each scene | With the clear lengthened to outlast the flush, the frame store serves nothing for 1–2 ms. The display keeps scanning, the pixel queue runs dry mid-field, and the mixer resynchronises on a later row. |
| Mad Dog: options key froze the game on a black screen; tutorial failed after two bottles | Never root-caused on this design. |

A fix for the torn field was written but never built: close the display-read gate at the
start of a vertical blank and shorten the keep-mode flush to 8192 cycles with a
`0x3000`-word clear. It is parked in `git stash` ("reset-sparing: vblank-aligned short
reset + HAL progress markers").

**Lesson:** this design keeps half of a pipeline alive through a reset of the other half.
Every fix exposed another coupling. The decoder's own source project had already rejected
it; see the next section.

## 3. Approach B, shipped: seek without a decoder reset

Commit `2b02ecd` on `blackfix`. Test core `releases/LaserdiscGames_20261215a.rbf`
(md5 `135a1727a131c8a002983bc4b057e46a`, fitter seed 7).

The decoder is a fork of MiSTer_DVD's. That project's `docs/seek_realign.md`
(`C:\code\MiSTer_DVD\docs\seek_realign.md`) describes its seek: flush the bitstream buffer
only, let `vld.v`'s two-anchor realign drop what cannot decode cleanly, and leave the
display alone. It explicitly rejects a soft reset on a seek because it "trades a glitch for
a black cut on every chapter skip". The realign logic was already present in this core's
`vld.v`; the firmware simply reset on top of it.

A laserdisc game needs two things a DVD seek does not: an exact landing frame, and no
stale picture on screen. Four changes provide them.

### 3.1 Firmware (`fw/main.c`)

```
MPEG_CMD = CDC_FLUSH | VBUF_FLUSH | PREROLL_LOAD | skip      // no SOFT_FLUSH
```

No quiesce, no keep.

### 3.2 Stale pictures are discarded, not counted (`mpeg2video.v`)

Without a reset, pictures from before the flush still leave the slot allocator afterwards:
the one in flight and the held I/P anchor. The preroll counter counted each as one of the
frames to skip, so landings were early by a varying amount. This is the "up to 12 frames
off" seen when the reset was first removed.

- `pic_fresh` is cleared by the flush and set by the parser's `update_picture_buffers`.
- It rides picbuf's existing per-slot PTS-valid bit (`vld_pic_pts_valid` → `output_pts_valid`),
  which the flush already clears on every slot. That path was tied to 0 in this core.
- `stale_out = preroll_armed && output_frame_valid && ~output_fresh`. The preroll controller
  consumes a stale output without decrementing `preroll_cnt` and without showing it.

### 3.3 The parser window is flushed (`mpeg2video.v`)

`getbits_fifo` is now reset by `vbuf_rst` instead of `sync_rst`, as in MiSTer_DVD. Otherwise
its 129-bit window keeps bytes from before the flush, and a pre-flush picture header can be
parsed after it and marked fresh. One of four seeks in the M3 simulation landed a frame
early for this reason.

### 3.4 The picture on screen is never overwritten (`motcomp_picbuf.v`, `mpeg2video.v`)

Without a reset the allocator keeps rotating its four slots, one of which the display is
scanning. In the tar simulation the first B picture of the new scene was written into the
slot on screen.

- `slot_init_r` tracks the display's slot (`disp_slot`) whenever no flush is under way and
  holds the four slots of {0,1,2,3,5} that the display is not on.
- On every VBUF flush (and on reset), picbuf reloads its four roles
  (forward, backward, aux, prev_aux) from it.

Slot 5 is the one piece of approach A that approach B still needs.

### 3.5 Results

Simulation (`sim/run_m2_sim.py`, `run_m3_sim.py`, `run_m5_sim.py`): all pass, every landing
exact, no blank or torn frame after the first landing.

- The M5 testbench needed one change: it now lets one frame go by before checking a landing,
  as M3 already did. The display is no longer reset, and on the tiny simulation raster its
  FIFOs still hold the previous scan when `video_ready` rises.
- M4 (audio) was not completed; it timed out before checking anything. None of these changes
  touch audio.

Office MiSTer:

- Dragon's Lair attract: seeks complete in 114–172 ms, no preroll timeouts.
- Mad Dog McCree: intro, tutorial and first level play; the options menu opens (without a
  save file, see section 4).
- User report on approach A's core at home: no black frames. Approach B has not yet been
  judged by eye on a real display.

### 3.6 Deadlock after a seek into a busy decoder (fixed in `LaserdiscGames_20261215b.rbf`)

**Symptom.** In Mad Dog (home, then office: 2 of 18 seeks), a seek issued while the disc was playing
never landed (`preroll 500 ms TIMEOUT`), and with `20261215a` no later seek landed either. Audio and
the engine carried on; the picture froze.

**Diagnosis.** A decoder debug word (`mpeg2video` `dbg_seek`, MMIO `0x21C`, trace record `SEEKDBG`)
at the timeout showed:

- `stale_out`, `armed`, `out_valid` with the count unchanged: a pre-seek picture waiting to be discarded;
- `drained = 0`, `recon_idle = 0`, `motcomp_busy`: reconstruction not drained;
- `wait_state`, `vld_en = 0`: the parser frozen at the next picture header.

That is a deadlock:

1. `do_stale_skip` required `recon_drained`.
2. Reconstruction held work it only finishes once the parser moves on.
3. The parser waited for picbuf, which waited for the stale picture to be read.

The reset seek never met it because the reset emptied the pipeline.

**Fix.** `do_stale_skip` no longer waits for `recon_drained`; fresh skips and the landing still do.
A stale picture is never shown, and its slot is only reused through a picbuf rotation that travels
the mvec FIFO behind the stale picture's own macroblocks. So the new owner's writes always queue
behind the stale picture's.

**Safety net.** If a preroll still times out, `vldp_search` traces `SEEKDBG` and redoes the seek with
the full soft reset: one blank frame instead of a frozen decoder. On the office MiSTer the retry
landed in 86 ms.

**Result.** Office MiSTer, two Mad Dog tutorial runs: 40 seeks, 0 timeouts, clean picture.

## 4. Solved: Singe engine crash (looked save-related; was the frame catch-up)

**Symptom.** Mad Dog's Singe engine stopped on the MiSTer with Lua errors such as:

- `error in onOverlayUpdate: attempt to call a nil value`, or
- `error in onInputPressed: attempt to call a number value`.

It happened on the options key, a few seconds into the intro, or during the tutorial (the
home report: "two bottles work, the next scenes play on their own, then black"). It looked
tied to the save file, because the save load shifted the timing, but that was coincidence.

**Cause.** `fw/singe/singe_engine.c`, the frame catch-up loop added in `9dc867a`:

```c
if (... && f - last_frame <= 8 && has_fn("onOverlayUpdate")) {   // pushes the function ONCE
    for (g = last_frame + 1; g < f && ...; g++)
        if (call_cb("onOverlayUpdate", 0, &dummy)) return;        // each call consumes one
```

`has_fn()` pushes the global onto the Lua stack and `call_cb()` consumes it. When the engine
fell two or more disc frames behind, the second and later calls had no function under them.
Lua called whatever was on the stack, and the stack stayed unbalanced until it grew into the
next heap block.

The heap check showed that block's header overwritten with `{pointer, 6}` pairs: Lua stack
values of type function. The PC harness steps frames exactly, so it never falls behind and
never ran into this.

**Fix.** Look the callback up once per call, inside the loop
(`for (...; g < f && disc_cmds == last_cmds && has_fn("onOverlayUpdate"); g++)`).

Verified on the office MiSTer with the save file and the committed core
(`LaserdiscGames_20261215a.rbf`):

- the options menu opens;
- a game starts and plays;
- no errors after 3,400 frames;
- with the debug checks still in (constant catch-up), it also ran clean.

**How it was found.** Each check was added to the engine temporarily; none of them stayed.

| Check | Result |
|---|---|
| Script checksums, MiSTer vs PC | Identical (rules out SD corruption) |
| Function fingerprints, re-hashed every second | Never changed |
| Heap walk at every phase of the frame loop | Finally caught the overwrite |
| Error handler logging function addresses | Showed a callback started with no function on the stack |
| A build keeping the save download out of the core's reset | Refuted that theory |
| Harness runs with the heap pre-filled with garbage | Still clean |

The crash point was deterministic for a given engine build (always frame 92), which pointed
away from random hardware corruption.

Harness option kept: `HEAP_FILL=<byte>` fills the PC harness's heap before the engine
starts (`fw/singe/host/host_main.c`), since the hardware heap is not zeroed.

## 5. Saves

Committed in `63aa1cd`.

- 4 KB NVRAM in the RV32 subsystem (`rv32_subsys.sv` section 6b): ioctl index 4 on
  `clk_core`, RV32 window `0x4000_2000` on `clk_rv`. Each BRAM port writes or reads in a
  cycle, never both (Quartus 17 refuses same-port read-during-write on M10K).
- `SAVE_REQ` (MMIO `0x42C`) raises `ioctl_upload_req` for about 1 ms.
- The seven ALG launchers carry `<nvram index="4" size="4096"/>`.
- The engine stores script files written with `io.output` in an `SGS1` container and reads
  them back before the tar's copy.

Verified on the office MiSTer: changing an option logs `singe: saved maddog.cfg (230 bytes)`;
the file `config/nvram/<launcher name>.nvm` (4096 bytes) appears; after a reload the engine
logs `save area loaded, 255 bytes`.

MiSTer Main writes the file when the OSD is opened, not at the moment of the request. After
changing options or setting a high score, open and close the OSD once.

## 6. Other findings

### 6.1 Thayer's Quest frame file

The stock Daphne frame file says `-16 tq.m2v`. Daphne (`ldp-vldp.cpp`) and this core read
the number the same way: picture = disc frame + 16. Decoding `tq.m2v` around the game's
attract seek targets shows the video is aligned to an offset of about 1:

| Disc frame sought | Picture with offset 1 | Picture with −16 |
|---|---|---|
| 696 | 695: first frame of a dark scene (cut at 693–694) | 712: 18 frames into it |
| 49361 | 49360: first black frame at a cut | 49377: 17 frames into the black |

So the frame file does not match this capture; the video starts about 17 frames later on
the disc than `-16` assumes. Offset 1 was confirmed on the home MiSTer on seven stops.
Daphne 1.0.10 could not be driven past its name prompt on the office PC, so Daphne's own
behaviour with this pair is unverified.

Daphne's Thayer's Quest keys (`thayers.cpp`): F5/F6 coin, F1–F4 the four blue buttons,
letters and digits pass through, F9 subtitles (only drawn with `-useoverlaysb 0`), Esc
quits at once. Enter and Space are not handled.

### 6.2 Timing

- The CLK_CORE limiter was `game_mod → ldp_0 input mux → ldp_transport.curr_frame`.
  The board-select one-hot `brd` is now a register (`2b02ecd`); `game_mod` only changes
  while a game loads.
- After that the build still depends on the fitter seed: seed 3 missed by 0.18 ns in the
  −40 °C corner on an unrelated Dragon's Lair II text-overlay path; seed 7 passes
  (82.3 / 80.7 MHz).
- `sim/check_quartus_gate.py` checks four clocks by Fmax. The report's setup summary also
  lists negative slack on `clk_mem`, `clk_dec` and the HDMI PLL clock (cross-domain paths);
  the gate does not look at those.
- Run `quartus_map` after every firmware rebuild: `$readmemh` files are not tracked by
  smart recompile.

### 6.3 Tooling

- `tools/ldtrace_decode.py` decodes three new trace records: `SQUELCH` (8), `LDOP` (9),
  `HOST` (10). The trace timestamp wraps at about 107 s (32-bit counter at 40 MHz).
- The RV32 data cache writes through, so the engine log (`0x31F40000`) and stats
  (`0x31F30000`) are readable from the HPS while the engine runs or after it stops.
- `releases/scripts/laserdisc_setup.sh` run on Windows writes game paths with a backslash
  (`LaserdiscGames\maddog.tar`), which MiSTer cannot open. Not fixed; the script documents
  Linux and macOS only.
- The engine sits at a fixed offset in a packed tar and is padded to 256 KB, so a rebuilt
  `singe_engine.bin` can be patched in place with `dd conv=notrunc` instead of repacking
  (Mad Dog: sector 9; Johnny Rock: sector 12, for the tars built on 14 December).
- The Mad Dog launcher's comment still says the overlay and input are not done. Stale.

## 7. Files

| Area | Files |
|---|---|
| Seek firmware | `fw/main.c` (`vldp_search`) |
| Fresh/stale marking, preroll, slot tracking | `rtl/mpeg2/mpeg2video.v` |
| Slot roles on a flush | `rtl/mpeg2/motcomp_picbuf.v` |
| Slot 5 | `rtl/mpeg2/mem_codes.v`, `mem_override/mem_codes.v`, `mem_addr.v` |
| Approach A leftovers (unused by the firmware now) | `disp_keep`/`disp_quiesce` in `mpeg2video.v`, `resample*.v`, `framestore*.v`, `rv32_subsys.sv` |
| Saves, latch, traces | `rtl/rv32/rv32_subsys.sv`, `fw/singe/rv32/hal_rv32.c`, `fw/singe/singe_engine.c` |
| Board select register | `Arcade-LaserdiscGames.sv` |

## 8. Status

- `blackfix` at `2b02ecd` (pushed): flush-only seek, saves, click latch, traces, test core
  `LaserdiscGames_20261215a.rbf`. `main` is unchanged.
- The Singe crash fix (engine catch-up loop) is committed with a rebuilt `singe_engine.bin`.
- To do:
  2. Judge approach B on a real display (black frame gone, no torn field).
  3. Re-test the Mad Dog tutorial with real aiming on the home MiSTer.
  4. Remove approach A's unused keep/quiesce logic once approach B is accepted.
  5. Run M4 to completion.
  6. Decide the Thayer's Quest frame-file handling in the setup tooling.
  7. The Dragon's Lair stop-tail revert is still on hold, awaiting a decision.

## Singe: instant death on every retry (2026-12-22)

**Seen.** Ninja Hayate, level 2: every retry died at once. Trace: search to 2022, then the search to the death clip 0.15 s later, four times in
a row, each with `singe: disc went back 37553 frames while playing (39575 -> 2022)` in the engine log.

**Cause.** The engine reads the disc frame at the start of a pass, runs catch-up updates for missed frames, then the normal update with
that frame. When a catch-up update itself jumped the disc, the normal update still got the frame from before the jump. The script saw
39575, past the end of its first move, and counted it as missed.

**Fix.** `fw/singe/singe_engine.c` reads the frame again after a catch-up update that issued a disc command. Reproduced and checked with
the PC harness and the game's own scripts (`SKIP=2` and `SKIP=3`): the old engine died at once 1 and 2 times, the new one never; without skipped
frames both logs are the same. On hardware the retries now last the whole move window (1.4 s) and the move is accepted.

The engine is inside every Singe `.tar` (`singe/engine.bin`), so each game needs the new `singe_engine.bin`.

## Remastered Badlands name entry, remastered Esh hold moves (2026-12-22)

**Name entry** ran at one update per second with stuttering music, so no letter could be picked. The framework's `hscore.singe` draws
every letter in Lua; one drawn update took ~190 ms on the hardware, the engine then ran catch-up updates for the missed disc frames, and
each of those did the same drawing work for nothing (20 ms), so it never caught up. Now the colour search remembers its last answers, text
is drawn a byte at a time, and the framework's pure drawing functions are skipped in catch-up updates (`skip_draw`). Measured on hardware
with the real video: 12-19 updates per second in the name entry, 23-25 in the rankings, no audio underrun. The entry still ends after the
10 s the script gives it.

**Hold moves** ("action hold") failed for a rule in the script, not for speed: the hold had to start within 0.4 s of the prompt, and
letting go when the prompt vanished and the chime played was a death, because RELEASE appears 7 frames later. `karis_hold` accepts a hold
of half the move's length and an early release. Never pressing, pressing far too late, letting go early in the hold and never letting go
still fail. The sprites of a hold or mash prompt were also read from the card again on every frame until the engine ran out of sprite
slots; the same picture is now loaded once.

`os.clock` jumped back to 0 every 107 s (counter wrap), which could freeze the framework's timers; it now keeps counting.

## Brain Dead 13: black after a decision, options not readable (2026-12-23)

**Black.** Recorded on the hardware: all jumps landed in 0.2-0.3 s with no timeout, and every target picture is a normal one. The
black is in the film: it is black from 1 to 3 frames after a scene's last frame. The Kimmy framework ends a scene in several steps, one
per update, so the jump was issued 2 to 7 film frames after the scene end, on a black picture, and the player holds that picture until
the target lands. `karis_cut` (`singe_engine.c`) ends scenes and death clips five script frames (0.2 s) earlier (three still left on the first black frame at times, measured on the hardware), and `_karis_step` runs
the remaining steps in the same pass. On the PC harness the jumps now leave 3-5 frames before the scene end instead of 1-4 after it,
over the same routes. The seven other loadable Singe games use older frameworks without these functions: same log and pictures as before.
The user finds it much better on the CRT. The jump itself still holds the last picture for 0.2-0.3 s.

**Options.** They were drawn in the game's ornamental font at 6-8 pixels. The option screens now use the framework's plain font
(`karis_font`). The small texts over the film (FREE PLAY, INSERT COIN, SKIP, SCENE, the
death count, the numbers) use it too, and sit 12 pixels from the edge instead of 3. Fonts are also loaded once only: the framework loads its four again on every visit, and there are 32 slots.

**Direction arrows** are the option "Show Moves" ("Normal"); the `game.cfg` in the game's own zip has it on "Nothing".

`singe_host` has a new `PRESS="switch seconds,..."` for menus.

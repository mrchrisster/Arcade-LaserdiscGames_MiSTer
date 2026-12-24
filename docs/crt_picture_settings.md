# CRT H offset, CRT V offset and CRT scale

On the OSD Video page, only shown with `CRT 480i` or `CRT 240p`. HDMI timings ignore them. All are at zero / 100% unless changed.

| Option | Status bits | What it does |
|---|---|---|
| CRT H offset | 49:46 | moves the sync, 2 dots per step; + is right |
| CRT V offset | 53:50 | moves the sync, 1 line per step; + is down, at most +3 |
| CRT scale | 45:43 | shrinks film and game graphics together inside a black border |

**Scale.** The picture is (120 - k) / 120 of full size, with k = 2 x the menu position (0 to 14). `rtl/mpeg2/disp_vscale.sv` scales the
film; `rtl/video/ovl_line_cdc.sv` reads the overlay with the same steps, so text and film stay lined up. The crosshair of the light gun
games is scaled by the firmware the same way (`fw/mmio.h`), because a light gun aims at the raster and not at the picture.

**Tests.** `sim/run_crt_size_ovl_sim.sh` (overlay, every size, both modes, normal and flipped), `sim/run_crt_size_sim.py` (film and
overlay together) and `sim/run_crt_offset_sim.sh`. They also found that every overlay stood one raster line too low; fixed in 20261223d.

## Which picture the core starts with

`rtl/video/vid_timing_pick.sv`. Menu entry "Video Timing", status bits 55:54: 0 CRT 480i (default), 1 HDMI 480p, 2 CRT 240p, 3 Film 24Hz.

- Cores up to 20261224b used bits 22:21 with HDMI 480p as 0. A saved CRT 480i, CRT 240p or Film 24Hz keeps working; for the last two
  the core asks MiSTer to move the setting to the new bits. A saved HDMI 480p looks the same as "never changed" and becomes CRT 480i:
  choose it once more and save.
- A setting saved by the new core is not understood by an older core, which then starts in HDMI 480p.
- With `forced_scandoubler=1`, or `vga_scaler=1` without `direct_video=1`, CRT 480i runs as 480p. The menu still says CRT 480i.
- `sys/hps_io.sv` has one extra output for this, `vga_scaler`. Keep it when updating `sys`.

Test: `sim/run_vid_timing_pick_sim.sh`.

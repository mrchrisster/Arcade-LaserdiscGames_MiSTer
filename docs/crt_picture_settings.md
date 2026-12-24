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

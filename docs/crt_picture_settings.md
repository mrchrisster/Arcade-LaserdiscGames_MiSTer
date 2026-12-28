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

`rtl/video/vid_timing_pick.sv`. Menu entry "Video Timing", status bits 58:57: 0 Auto (default), 1 HDMI 480p, 2 CRT 480i, 3 CRT 240p.

- **Auto** goes by `MiSTer.ini`, as in the MiSTer DVD core: CRT 480i with `composite_sync`, `ypbpr` or `vga_sog` (without `vga_scaler`
  and `forced_scandoubler`) or with `direct_video`; HDMI 480p otherwise. Until these settings have arrived it is CRT 480i.
- Not recognised: a 15 kHz CRT on separate syncs with none of these lines. It needs CRT 480i chosen and saved.
- An entry other than Auto is used as chosen, whatever `MiSTer.ini` says.
- Settings saved by older cores are used, and the core asks MiSTer to move them to the new bits. 20261224c to 20261227b had bits
  55:54 with CRT 480i as 0, cores before that bits 22:21 with HDMI 480p as 0. Those defaults look like "never changed" and become Auto.
- Film 24Hz was removed on 2026-12-27: no CRT shows it and many HDMI screens refuse it. A saved Film 24Hz becomes Auto.
- A setting saved by the new core is not understood by an older core.
- `sys/hps_io.sv` has extra outputs for this: `vga_scaler`, `ini_ok`, `ini_csync`, `ini_ypbpr`, `ini_sog`. Keep them when updating `sys`.

Test: `sim/run_vid_timing_pick_sim.sh`.

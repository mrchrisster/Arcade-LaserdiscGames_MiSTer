# Super Don Quix-ote: where the text sits on the film

## Before

The text layer (32 x 28 characters, 256 x 224) was stretched over the whole picture, 224 rows onto 240 lines. The top
lines sat too high, and 16 rows were drawn twice.

## Measurement (2026-12-23)

Source: a photo of a real cabinet's screen, taken by the project's maintainer, during the scene in which the hero raises
his fist. The same film frame is in the disc image (picture 3239 of `sdq.m2v`, counted from 0).

1. The photo was mapped onto the film frame: a perspective fit on ten points of the drawing, then about 300 small patches
   matched one by one, with a second-order correction for the curved tube. Median misfit of the patches: about 2 of
   512 x 480 film pixels.
2. Seven words were then located on the straightened photo with the game's own character ROM. Their cells are known from
   the text table in the program (`HIGH-SCORE` row 1 column 5, `1ST` row 3 column 1, `2ND` row 3 column 15, `LIVES`
   row 26 column 3, `CREDIT` row 26 column 19).

| | Fit | Used in the core |
|---|---|---|
| Vertical | 2.05 film rows (of 480) per text row, first row at 24 of 480 | one picture line per text row, first row on line 15 of 240 |
| Horizontal | 2.02 film columns (of 512) per text pixel, starting at column 5 | 2 columns per text pixel, starting at column 5 |

On the board one text row is one picture line, so exactly 1:1 was used. The 2 % left over is probably the scaling of the
film transfer; it leaves an error of about 2 lines at the top and 1 to 2 lines at the bottom.

The cabinet's monitor cuts off the left edge of the film: the "1" of `1ST` is not visible on it, and the last digit of
`CREDIT 97` touches the right edge. That is the monitor's overscan, not the position of the text.

## Check

`sim/run_sdq_ovl_sim.py <rom index 0 file>` fills the whole screen with characters, runs the renderer at the raster speed
of `ovl_line_cdc.sv` and compares every pixel.

Build 20261223c has this position, but its `ovl_line_cdc.sv` put every overlay one raster line too low (found with `sim/crt_size_ovl_tb.sv`).
20261223d fixes that, for all games with an overlay, so the numbers above are exact from that build on.

## Open: INSERT COIN on the UNIVERSAL screen

The program always writes `INSERT COIN` into text row 16, column 8. With the measured position it touches the bottom edge of the
UNIVERSAL logo. The gap between the logo and the copyright line (film rows 296 to 315) would hold it if the whole text layer stood
about 4 lines lower. That is an assumption only: there is no cabinet photo of this screen, and the photo used above does not show
such a shift, so the position was not changed. A cabinet photo or video of the UNIVERSAL screen without credits would settle it.

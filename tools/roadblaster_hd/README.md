# Road Blaster: HD picture on the arcade disc's frames

The HD (Hypseus Singe) video cannot simply replace the disc: its scenes are in another order, its rate is 30 fps,
and a dashboard with its own score and turn arrows is painted over the area the arcade game draws its gauges in.
These scripts rebuild it as a 54,000-picture, 29.97 fps, 720x480 video that matches the arcade disc frame by frame:
HD above the bonnet line, the disc's own black area below it, and disc pictures where the HD set has none (title
card, credits, a few flashes). The disc's `.ogg` is used unchanged.

Needs numpy and ffmpeg. In a work folder with the disc set in `o/` and the HD set in `h/`:

    python thumbs.py o/roadblaster.m2v orig.npy -      # 32x24 thumbnails of every picture
    python thumbs.py h/roadblaster.m2v hd.npy -
    python map.py                                      # disc frame -> HD frame (use2.npy), painted dashboard (dash.npy)
    python render.py 0 13500 p0.m2v                    # four pieces side by side: 13500, 27000, 40500, 54000
    cat p0.m2v p1.m2v p2.m2v p3.m2v > roadblaster.m2v

Then index it with `releases/scripts/make_dat.py`. Check: against the disc's thumbnails the correlation is 0.98 at
zero shift (upper part of the picture) and falls off evenly to both sides.

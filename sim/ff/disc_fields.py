#!/usr/bin/env python3
"""Raw 720x240 RGB fields of disc frames for boards_tb.  usage: disc_fields.py VIDEO.m2v FIRST LAST OUTDIR"""
import subprocess, sys
from pathlib import Path
import numpy as np

video, first, last, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), Path(sys.argv[4])
out.mkdir(parents=True, exist_ok=True)
raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', video, '-vf', f'select=between(n\\,{first + 15}\\,{last + 16})', '-fps_mode', 'passthrough',
                      '-frames:v', str(last - first + 2), '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], capture_output=True, check=True).stdout
pics = np.frombuffer(raw, np.uint8).reshape(-1, 480, 720, 3)
for i in range(last - first + 1):               # a disc frame is a lower field and the next picture's upper field (BLOCKERS.md B-14)
    pics[i][1::2].tofile(out / f'{first + i:05d}_1.rgb')
    pics[i + 1][0::2].tofile(out / f'{first + i:05d}_0.rgb')
print(len(pics), 'pictures')

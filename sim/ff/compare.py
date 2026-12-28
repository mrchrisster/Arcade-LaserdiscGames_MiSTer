#!/usr/bin/env python3
"""The shared boards (ld_boards) must do exactly what each game's own boards do.  usage: compare.py
Compares the logs, pictures and sounds that run.py left for a test NAME and for ld_NAME."""
import re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def newest(base, name):             # run.py adds the time when a stopped simulator still holds the plain folder
    return max((p for p in (ROOT / base).iterdir() if re.fullmatch(re.escape(name) + r'(_\d{10})?', p.name)), key=lambda p: (p / 'work').stat().st_mtime if (p / 'work').exists() else 0)


bad = 0
for base, names in (('sim/ff/build', ('boards_menu', 'boards_attract', 'boards_play', 'reset_again')), ('sim/sr/build', ('boot',))):
    for n in names:
        a, b = newest(base, n), newest(base, f'ld_{n}')
        files = [p.name for p in sorted(a.glob('*.txt')) if p.name not in ('out.txt', 'transcript.txt', 'nvram_out.txt')]
        diff = [f for f in files if not (b / f).exists() or (a / f).read_bytes() != (b / f).read_bytes()]
        ok = files and not diff
        bad += not ok
        print('PASS' if ok else 'FAIL', n, f'{len(files)} files, {sum((a / f).stat().st_size for f in files)} bytes', 'differ: ' + ', '.join(diff) if diff else 'identical')
sys.exit(bad)

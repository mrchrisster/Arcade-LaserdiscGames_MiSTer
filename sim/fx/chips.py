#!/usr/bin/env python3
"""chips.py MAMEDIR OUTDIR RUN:SECOND ... : replay 1.5 s of a recorded sound command (snd.lua) and compare with MAME's sound."""
import array, re, subprocess, sys, wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
import fast                                                 # noqa: E402

MAME, OUT, F, LEN = Path(sys.argv[1]), Path(sys.argv[2]), 14318181 / 8, 1.5


def wav(path):
    w = wave.open(str(path))
    a = array.array('h', w.readframes(w.getnframes()))
    return a[::2]


def one(job, quiet):
    run, sec = job.split(':')
    sec = float(sec)
    d = OUT / f'{run}{int(sec)}'
    d.mkdir(parents=True, exist_ok=True)
    # everything set before, in one go, then the 3 seconds
    regs, last, cmd = [], {}, '?'
    for l in open(MAME / f'snd_{run}.reg'):
        p = l.split()
        if len(p) < 3:
            continue
        t = float(p[0])
        if p[1] == 'M' and abs(t - sec) < .5:
            cmd = p[2]
        if p[1] not in 'PR':
            continue
        if t < sec:
            last[p[1], int(p[2], 16)] = p[3]
        elif t < sec + LEN:
            regs.append((int((t - sec) * F) + 200, p[1], p[2], p[3]))
    pre = [(i, k, f'{a:04x}', v) for i, ((k, a), v) in enumerate(last.items()) if (a & 15) not in (9, 10, 11, 13, 14)]
    (d / 'regs.txt').write_text(''.join('%d %s %s %s\n' % r for r in pre + regs))
    with open(d / 'out.txt', 'w') as f:
        fast.run(['vvp', '../c.vvp', f'+cycles={int(LEN * F)}'], 1500, cwd=d, stdout=f, stderr=f)
    raw = (d / 'chips.raw').read_bytes()
    n = len(raw) // 8
    sp = [int.from_bytes(raw[i * 8 + 4:i * 8 + 6], 'little', signed=True) for i in range(n)]
    pk = [sum(raw[i * 8:i * 8 + 4]) for i in range(n)]
    ref = wav(MAME / f'snd_{run}.wav')
    ref = [ref[i] - quiet[i] for i in range(int(sec * 48000), int((sec + LEN) * 48000))]
    ours = [pk[min(n - 1, int(i * F / 8 / 48000))] * 140 + sp[min(n - 1, int(i * F / 8 / 48000))] * 12 for i in range(len(ref))]
    with wave.open(str(d / 'both.wav'), 'w') as w:         # left ours, right MAME
        w.setparams((2, 2, 48000, 0, 'NONE', ''))
        w.writeframes(array.array('h', [max(-32768, min(32767, int(v))) for p in zip(ours, ref) for v in p]).tobytes())

    def env(x):
        o = []
        for i in range(0, len(x) - 2400, 2400):
            c = x[i:i + 2400]
            m = sum(c) / 2400
            o.append((sum((v - m) ** 2 for v in c) / 2400) ** .5)
        return o
    a, b = env(ours), env(ref)
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    cov = sum((p - ma) * (q - mb) for p, q in zip(a, b))
    r = cov / ((sum((p - ma) ** 2 for p in a) * sum((q - mb) ** 2 for q in b)) ** .5 or 1)
    return f'{job} cmd {cmd}: {len(regs)} writes, level ours {ma:.0f} MAME {mb:.0f}, envelope match {r:.3f}, speech peak {max(map(abs, sp))}'


if __name__ == '__main__':
    q = wav(MAME / 'snd_z.wav')
    with ThreadPoolExecutor(8) as ex:
        for l in ex.map(lambda j: one(j, q), sys.argv[3:]):
            print(l, flush=True)

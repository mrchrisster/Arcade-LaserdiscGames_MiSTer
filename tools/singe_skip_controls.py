"""Karis-engine Singe games: skip the keyboard/Xbox controls card in the attract mode.

python singe_skip_controls.py check|apply|undo "Game.tar" ["Game 2.tar" ...]

The card is a still in the disc video. This changes only singe/lua/main.singe inside the .tar, in place and at
the same size, so the video is not re-encoded and the big file is not rewritten. A game with a second card
(story, flyer, special moves) shows that one instead; one without goes straight on to the second intro clip.
"""
import hashlib, os, re, sys, tarfile

NAME = 'singe/lua/main.singe'
# No second card (frameSpecial == frameControls)
OLD = (b'\t\t\tdiscSkipToFrame(frameControls)\r\n\t\t\tdiscPause()\r\n\t\t\tbShowLCD = false\r\n\t\t\tbShowCredits = false\t\t\t\r\n\t\t\ttimerON(10)\r\n\r\n'
       b'\t\t\tif frameSpecial ~= frameControls then\r\n\r\n\t\t\t\tlvlState = branch02\r\n\r\n\t\t\telse\r\n\r\n\t\t\t\tlvlState = branch03\r\n\r\n\t\t\tend\r\n')
NEW = (b'\t\t\t-- controls card skipped (MiSTer)\r\n\t\t\tinitLCD()\r\n\t\t\tbShowLCD = true\r\n\t\t\tbShowCredits = true\r\n'
       b'\t\t\tsetupClip(offsetIntro02, offsetIntro02end)\r\n\t\t\tlvlState = branch04\r\n')
NEW = NEW + b' ' * (len(OLD) - len(NEW) - 2) + b'\r\n'
# Second card: show it in place of the first, then go on
SEEK, SEEK2 = b'discSkipToFrame(frameControls)', b'discSkipToFrame(frameSpecial )'
B2, B3 = b'lvlState = branch02', b'lvlState = branch03'


def swap(b, seek_from, seek_to, st_from, st_to):
    assert b.count(seek_from) == 1, 'attract code not recognised'
    i = b.index(seek_from); j = b.index(b'elseif', i); k = b[i:j]
    return b[:i] + k.replace(seek_from, seek_to).replace(st_from, st_to, 1) + b[j:]


def apply(b, one_card):
    if one_card:
        assert b.count(OLD) == 1, 'attract code not recognised'
        return b.replace(OLD, NEW)
    return swap(b, SEEK, SEEK2, B2, B3)


def undo(b):
    return b.replace(NEW, OLD) if NEW in b else swap(b, SEEK2, SEEK, B3, B2)


def run(mode, p):
    with tarfile.open(p) as t:
        m = b = None; g = {}
        for x in t:
            if x.name == NAME: m, b = x, t.extractfile(x).read()
            elif x.name.startswith('singe/lua/') and x.name.endswith('.singe'):
                s = t.extractfile(x).read().decode('latin-1')
                for k, v in re.findall(r'^[ \t]*(frameControls|frameSpecial)[ \t]*=[ \t]*([^\r\n]+?)[ \t]*(?:--.*)?\r?$', s, re.M): g.setdefault(k, v)
            elif b and len(g) == 2: break
    assert b and len(g) == 2, 'not a Karis-engine game'
    done = NEW in b or SEEK2 in b
    one = g['frameControls'] == g['frameSpecial'] or g['frameSpecial'] == 'frameControls'
    if mode == 'check': return 'skipped already' if done else 'controls card shown (%s)' % ('no second card' if one else 'has a second card')
    if done == (mode == 'apply'): return 'nothing to do'
    c = undo(b) if mode == 'undo' else apply(b, one)
    assert len(c) == len(b) and (apply(c, one) if mode == 'undo' else undo(c)) == b, 'edit is not reversible'
    with open(p, 'r+b') as f: f.seek(m.offset_data); f.write(c)
    with tarfile.open(p) as t: ok = next(t.extractfile(x).read() for x in t if x.name == NAME) == c
    return '%s, %s -> %s, read back %s' % (mode, hashlib.md5(b).hexdigest()[:8], hashlib.md5(c).hexdigest()[:8], 'ok' if ok else 'BAD')


if __name__ == '__main__':
    if len(sys.argv) < 3 or sys.argv[1] not in ('check', 'apply', 'undo'): sys.exit(__doc__)
    for p in sys.argv[2:]:
        try: r = run(sys.argv[1], p)
        except (AssertionError, OSError) as e: r = 'SKIPPED: %s' % e
        print('%-40s %s' % (os.path.basename(p)[:-4], r), flush=True)

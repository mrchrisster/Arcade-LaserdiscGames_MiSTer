#!/usr/bin/env python3
"""Pack one game for the MiSTer: ROMs and disc in one .tar (rtl/boards/freedomfighter/ff_tar.sv).
usage: pack_tar.py OUT.tar IDX0.bin DISC.ffd [ROM.zip ...]
The first two members must keep their places: rom/idx0.bin, then the disc. The original ROM zips go to rom/raw."""
import io, os, sys, tarfile

SLOT = 0x18000         # bytes per picture, as the core expects them (make_disc.py)


class Progress:
    """A file that reports how far it has been read."""
    def __init__(self, f, size, report):
        self.f, self.size, self.report, self.done, self.last = f, max(size, 1), report, 0, -1

    def read(self, n=-1):
        d = self.f.read(n)
        self.done += len(d)
        pct = self.done * 100 // self.size
        if self.report and pct // 5 != self.last:
            self.last = pct // 5
            self.report(pct)
        return d


def pack(out, roms, disc, raw=(), report=None):
    """roms: the bytes of index 0. Writes OUT.part first, so a stopped run leaves no broken game behind."""
    part = out + '.part'
    try:
        with tarfile.open(part, 'w', format=tarfile.USTAR_FORMAT, copybufsize=1 << 20) as t:
            info = tarfile.TarInfo('rom/idx0.bin')
            info.size = len(roms)
            t.addfile(info, io.BytesIO(roms))
            for path, name in [(disc, os.path.basename(disc))] + [(p, 'rom/raw/' + os.path.basename(p)) for p in raw]:
                info = t.gettarinfo(path, name)
                info.uid = info.gid = 0
                info.uname = info.gname = ''
                with open(path, 'rb') as f:
                    t.addfile(info, Progress(f, info.size, report if path == disc else None))
        members = check(part, len(roms))
        os.replace(part, out)
    finally:
        if os.path.exists(part):
            os.remove(part)
    return members


def check(path, size=None):
    """The members of a packed game. ValueError if the core could not read it."""
    try:
        with tarfile.open(path) as t:
            m = t.getmembers()
    except tarfile.TarError as e:
        raise ValueError(str(e))
    if len(m) < 2 or m[0].name != 'rom/idx0.bin' or (size is not None and m[0].size != size):
        raise ValueError('it does not start with the right ROMs')
    if m[0].offset_data != 512 or m[1].offset_data != 512 + (m[0].size + 511) // 512 * 512 + 512:
        raise ValueError('unexpected layout')
    with open(path, 'rb') as f:
        f.seek(m[1].offset_data)
        head = f.read(16)
        if head[:8] != b'FFDISC01':
            raise ValueError('the disc is not where the core looks for it')
        if int.from_bytes(head[12:16], 'little') != SLOT:
            raise ValueError('its film was made for an older version of the core')
        f.seek(0, 2)
        if f.tell() < m[-1].offset_data + m[-1].size:
            raise ValueError('it is cut off')
    return [(x.name, x.size) for x in m]


if __name__ == '__main__':
    out, idx0, disc, *raw = sys.argv[1:]
    with open(idx0, 'rb') as f:
        roms = f.read()
    print('PASS', out, *('%s (%d)' % m for m in pack(out, roms, disc, raw)))

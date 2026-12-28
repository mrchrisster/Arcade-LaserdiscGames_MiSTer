#!/usr/bin/env python3
"""Run a command at full speed: Windows slows down programs started from a background window (efficiency mode), which
makes simulators and Quartus up to 12 times slower. usage: fast.py [-t SECONDS] COMMAND ...
Turns the throttling off for the command and everything it starts; -t ends the whole tree after that time."""
import ctypes, subprocess, sys, time
from ctypes import wintypes as w


class Throttle(ctypes.Structure):
    _fields_ = [('version', w.ULONG), ('control', w.ULONG), ('state', w.ULONG)]


class Entry(ctypes.Structure):
    _fields_ = [('size', w.DWORD), ('usage', w.DWORD), ('pid', w.DWORD), ('heap', ctypes.c_size_t), ('module', w.DWORD), ('threads', w.DWORD),
                ('parent', w.DWORD), ('prio', w.LONG), ('flags', w.DWORD), ('exe', ctypes.c_char * 260)]


def tree(k, root):
    """The process ids below root, root included."""
    snap = k.CreateToolhelp32Snapshot(2, 0)
    e, kids = Entry(size=ctypes.sizeof(Entry)), {}
    ok = k.Process32First(snap, ctypes.byref(e))
    while ok:
        kids.setdefault(e.parent, []).append(e.pid)
        ok = k.Process32Next(snap, ctypes.byref(e))
    k.CloseHandle(snap)
    out = [root]
    for p in out:
        out += [c for c in kids.get(p, []) if c not in out]
    return out


def run(cmd, timeout=None, **kw):
    """subprocess.run without the throttling. Returns the exit code, or None after the time limit."""
    p = subprocess.Popen(cmd, **kw)
    if sys.platform != 'win32':
        try:
            return p.wait(timeout)
        except subprocess.TimeoutExpired:
            p.kill()
            return None
    k = ctypes.WinDLL('kernel32')
    k.OpenProcess.restype = k.CreateToolhelp32Snapshot.restype = w.HANDLE
    k.CloseHandle.argtypes = [w.HANDLE]
    k.Process32First.argtypes = k.Process32Next.argtypes = [w.HANDLE, ctypes.c_void_p]
    k.SetProcessInformation.argtypes = [w.HANDLE, ctypes.c_int, ctypes.c_void_p, w.DWORD]
    seen, t0, wait = set(), time.time(), 0.05
    while p.poll() is None:
        for pid in tree(k, p.pid):
            if pid not in seen:
                seen.add(pid)
                h = k.OpenProcess(0x0200, False, pid)
                if h:
                    k.SetProcessInformation(h, 4, ctypes.byref(Throttle(1, 1, 0)), ctypes.sizeof(Throttle))
                    k.CloseHandle(h)
        if timeout and time.time() - t0 > timeout:
            subprocess.run(['taskkill', '/F', '/T', '/PID', str(p.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return None
        time.sleep(wait)
        wait = min(wait * 1.5, 1.0)
    return p.returncode


if __name__ == '__main__':
    a, limit = sys.argv[1:], None
    if a[:1] == ['-t']:
        limit, a = float(a[1]), a[2:]
    r = run(a, limit)
    sys.exit(124 if r is None else r)

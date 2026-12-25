#!/usr/bin/env python3
"""Recursive-descent MC6809 disassembler for the Freedom Fighter ROMs.

usage: dis6809.py {main|pif|pifalt|sound|srmain|srpif|srsound} [-e HEX ...] [-l] [-x HEX]
  -e  extra entry points      -l  linear sweep of the whole image
  -x  only list instructions whose operand resolves to this address

The PIF U3 data lines are scrambled on the board (FreedomFighterPif.sch):
O0..O7 -> D2,D6,D5,D4,D3,D7,D1,D0. The image is unscrambled on load.
"""
import argparse
import os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'roms')
PIF_MAP = (2, 6, 5, 4, 3, 7, 1, 0)


def unscramble(data):
    t = [sum(((b >> o) & 1) << d for o, d in enumerate(PIF_MAP)) for b in range(256)]
    return bytes(t[b] for b in data)


def load(which):
    """Return ({addr: byte}, [vector table address])."""
    def rd(*p):
        with open(os.path.join(ROOT, *p), 'rb') as f:
            return f.read()
    c = ('ffr_conv', 'extracted')
    if which == 'main':
        parts = [(0x0000, rd(*c, 'FFCPUU08.BIN')), (0xE000, rd(*c, 'FFCPUU52.BIN'))]
    elif which == 'pif':
        parts = [(0xC000, unscramble(rd(*c, 'FFPIFU03.BIN')))]
    elif which == 'pifalt':
        parts = [(0xC000, unscramble(rd('ffr_pif_u3', 'extracted', 'ffr_pif_u3_rev_8_4_86.bin')))]
    elif which == 'srpif':
        parts = [(0xF000, rd('starrider', 'extracted', 'PIF26U3.bin'))]
    elif which == 'srsound':
        parts = [(0xE000, rd('starrider', 'extracted', 'SND27U11.bin'))]
    elif which == 'srmain':                     # page 0; U15 is page 4
        parts = [(a, rd('starrider', 'extracted', f'CPU{n}.bin')) for a, n in ((0, '30U8'), (0x4000, '32U26'), (0x8000, '34U45'), (0xE000, '35U52'))]
    else:
        parts = [(0x4000 * i, rd(*c, f'FFSNDU{n}.BIN')) for i, n in enumerate(('08', '09', '10'))]
        parts.append((0xE000, rd(*c, 'FFSNDU11.BIN')[0x2000:]))
    return {b + i: v for b, d in parts for i, v in enumerate(d)}


INH, IMM8, IMM16, DIR, IDX, EXT, REL8, REL16, RR, STK = range(10)
OPS = {}


def _build():
    rmw = {0: 'NEG', 3: 'COM', 4: 'LSR', 6: 'ROR', 7: 'ASR', 8: 'ASL', 9: 'ROL',
           0xA: 'DEC', 0xC: 'INC', 0xD: 'TST', 0xE: 'JMP', 0xF: 'CLR'}
    for lo, n in rmw.items():
        OPS[lo], OPS[0x60 | lo], OPS[0x70 | lo] = (n, DIR), (n, IDX), (n, EXT)
        if n != 'JMP':
            OPS[0x40 | lo], OPS[0x50 | lo] = (n + 'A', INH), (n + 'B', INH)
    for op, n in {0x12: 'NOP', 0x13: 'SYNC', 0x19: 'DAA', 0x1D: 'SEX', 0x39: 'RTS', 0x3A: 'ABX',
                  0x3B: 'RTI', 0x3D: 'MUL', 0x3F: 'SWI', 0x103F: 'SWI2', 0x113F: 'SWI3'}.items():
        OPS[op] = (n, INH)
    for op, n in {0x1A: 'ORCC', 0x1C: 'ANDCC', 0x3C: 'CWAI'}.items():
        OPS[op] = (n, IMM8)
    OPS[0x16], OPS[0x17], OPS[0x8D] = ('LBRA', REL16), ('LBSR', REL16), ('BSR', REL8)
    OPS[0x1E], OPS[0x1F] = ('EXG', RR), ('TFR', RR)
    for i, n in enumerate(('LEAX', 'LEAY', 'LEAS', 'LEAU')):
        OPS[0x30 + i] = (n, IDX)
    for i, n in enumerate(('PSHS', 'PULS', 'PSHU', 'PULU')):
        OPS[0x34 + i] = (n, STK)
    for i, n in enumerate('RA RN HI LS CC CS NE EQ VC VS PL MI GE LT GT LE'.split()):
        OPS[0x20 + i] = ('B' + n, REL8)
        if i:
            OPS[0x1020 + i] = ('LB' + n, REL16)
    a = ['SUBA', 'CMPA', 'SBCA', 'SUBD', 'ANDA', 'BITA', 'LDA', 'STA', 'EORA', 'ADCA', 'ORA', 'ADDA',
         'CMPX', 'JSR', 'LDX', 'STX']
    b = ['SUBB', 'CMPB', 'SBCB', 'ADDD', 'ANDB', 'BITB', 'LDB', 'STB', 'EORB', 'ADCB', 'ORB', 'ADDB',
         'LDD', 'STD', 'LDU', 'STU']
    wide = {'SUBD', 'CMPX', 'LDX', 'ADDD', 'LDD', 'LDU'}
    for base, names in ((0x80, a), (0xC0, b)):
        for lo, n in enumerate(names):
            for m, mode in enumerate((None, DIR, IDX, EXT)):
                if mode is None:
                    if n[:2] in ('ST', 'JS'):
                        continue
                    mode = IMM16 if n in wide else IMM8
                OPS[base + 0x10 * m + lo] = (n, mode)
    for op, n in {0x1083: 'CMPD', 0x108C: 'CMPY', 0x108E: 'LDY', 0x10CE: 'LDS',
                  0x1183: 'CMPU', 0x118C: 'CMPS'}.items():
        for m, mode in enumerate((IMM16, DIR, IDX, EXT)):
            OPS[op + 0x10 * m] = (n, mode)
    for op, n in {0x108F: 'STY', 0x10CF: 'STS'}.items():
        for m, mode in ((1, DIR), (2, IDX), (3, EXT)):
            OPS[op + 0x10 * m] = (n, mode)


_build()
R16 = 'XYUS'
RN = {0: 'D', 1: 'X', 2: 'Y', 3: 'U', 4: 'S', 5: 'PC', 8: 'A', 9: 'B', 10: 'CC', 11: 'DP'}
STKN = ('CC', 'A', 'B', 'DP', 'X', 'Y', 'S/U', 'PC')


def sx(v, bits):
    return v - (1 << bits) if v >> (bits - 1) else v


def decode(mem, pc):
    """Return (length, mnemonic, operand text, target address or None) or None."""
    p = pc

    def b():
        nonlocal p
        v = mem[p]
        p += 1
        return v

    def w():
        return b() << 8 | b()
    try:
        op = b()
        if op in (0x10, 0x11):
            op = op << 8 | b()
        if op not in OPS:
            return None
        n, m = OPS[op]
        t, s = None, ''
        if m == IMM8:
            s = f'#${b():02X}'
        elif m == IMM16:
            t = w()
            s = f'#${t:04X}'
        elif m == DIR:
            s = f'<${b():02X}'
        elif m == EXT:
            t = w()
            s = f'${t:04X}'
        elif m == REL8:
            o = sx(b(), 8)
            t = p + o & 0xFFFF
            s = f'${t:04X}'
        elif m == REL16:
            o = w()
            t = p + o & 0xFFFF
            s = f'${t:04X}'
        elif m == RR:
            v = b()
            s = f'{RN.get(v >> 4, "?")},{RN.get(v & 15, "?")}'
        elif m == STK:
            v = b()
            s = ','.join(STKN[i] for i in range(8) if v >> i & 1)
        elif m == IDX:
            v = b()
            r = R16[v >> 5 & 3]
            if not v & 0x80:
                s = f'{sx(v & 31, 5)},{r}'
            else:
                k, ind = v & 15, v & 16
                if k == 8:
                    s = f'{sx(b(), 8)},{r}'
                elif k == 9:
                    t = w()
                    s = f'${t:04X},{r}'
                elif k == 12:
                    o = sx(b(), 8)
                    t = p + o & 0xFFFF
                    s = f'${t:04X},PCR'
                elif k == 13:
                    o = w()
                    t = p + o & 0xFFFF
                    s = f'${t:04X},PCR'
                elif k == 15 and ind:
                    t = w()
                    s = f'${t:04X}'
                else:
                    f = {0: ',{}+', 1: ',{}++', 2: ',-{}', 3: ',--{}', 4: ',{}', 5: 'B,{}', 6: 'A,{}', 11: 'D,{}'}
                    if k not in f:
                        return None
                    s = f[k].format(r)
                if ind:
                    s = f'[{s}]'
        return p - pc, n, s, t
    except KeyError:
        return None


STOP = {'BRA', 'LBRA', 'JMP', 'RTS', 'RTI'}


def is_code_ref(n, s):
    if n in ('JMP', 'JSR'):
        return not s.startswith('[') and ',' not in s or s.endswith('PCR')
    return n in ('BSR', 'LBSR', 'BRA', 'LBRA') or n[0] == 'B' and n[:3] != 'BIT' or n[:2] == 'LB'


def trace(mem, entries):
    code, refs, todo = {}, {}, list(entries)
    while todo:
        pc = todo.pop()
        while pc not in code:
            d = decode(mem, pc)
            if not d:
                break
            code[pc] = d
            ln, n, s, t = d
            if t is not None and is_code_ref(n, s):
                refs.setdefault(t, set()).add(pc)
                todo.append(t)
            if n in STOP or n == 'PULS' and 'PC' in s:
                break
            pc += ln
    return code, refs


def vectors(mem):
    names = ('SWI3', 'SWI2', 'FIRQ', 'IRQ', 'SWI', 'NMI', 'RESET')
    return {n: mem[0xFFF2 + 2 * i] << 8 | mem[0xFFF3 + 2 * i] for i, n in enumerate(names)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('rom', choices=('main', 'pif', 'pifalt', 'sound', 'srmain', 'srpif', 'srsound'))
    ap.add_argument('-e', nargs='*', default=[])
    ap.add_argument('-l', action='store_true')
    ap.add_argument('-x')
    a = ap.parse_args()
    mem = load(a.rom)
    vec = vectors(mem)
    print('; vectors: ' + ' '.join(f'{k}={v:04X}' for k, v in vec.items()))
    if a.l:
        code, refs, pc = {}, {}, min(mem)
        while pc <= max(mem):
            d = decode(mem, pc) if pc in mem else None
            if d:
                code[pc] = d
            pc += d[0] if d else 1
    else:
        code, refs = trace(mem, list(vec.values()) + [int(x, 16) for x in a.e])
    print(f'; {len(code)} instructions, {sum(d[0] for d in code.values())} bytes')
    want = int(a.x, 16) if a.x else None
    prev = None
    for pc in sorted(code):
        ln, n, s, t = code[pc]
        if want is not None and t != want:
            continue
        if want is None and prev is not None and pc != prev:
            print(f'; ---- gap {prev:04X}-{pc - 1:04X}')
        lab = '' if pc not in refs else ' ; <- ' + ' '.join(f'{r:04X}' for r in sorted(refs[pc])[:6])
        raw = ''.join(f'{mem[pc + i]:02X}' for i in range(ln))
        print(f'{pc:04X}  {raw:<10} {n:<6}{s}{lab}')
        prev = pc + ln


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""MCS-48 disassembler with code tracing.  usage: dis8049.py ROM [extra entry points in hex]"""
import sys

rom = open(sys.argv[1], 'rb').read()
N = len(rom)
R = ['@R0', '@R1'] + [f'R{i}' for i in range(8)]
ALU = {0x40: 'ORL', 0x50: 'ANL', 0x60: 'ADD', 0x70: 'ADDC', 0xD0: 'XRL', 0xF0: 'MOV'}
ONE = {0x00: 'NOP', 0x02: 'OUTL BUS,A', 0x05: 'EN I', 0x07: 'DEC A', 0x08: 'INS A,BUS', 0x09: 'IN A,P1', 0x0A: 'IN A,P2',
       0x15: 'DIS I', 0x17: 'INC A', 0x25: 'EN TCNTI', 0x27: 'CLR A', 0x35: 'DIS TCNTI', 0x37: 'CPL A', 0x39: 'OUTL P1,A',
       0x3A: 'OUTL P2,A', 0x42: 'MOV A,T', 0x45: 'STRT CNT', 0x47: 'SWAP A', 0x55: 'STRT T', 0x57: 'DA A', 0x62: 'MOV T,A',
       0x65: 'STOP TCNT', 0x67: 'RRC A', 0x75: 'ENT0 CLK', 0x77: 'RR A', 0x83: 'RET', 0x85: 'CLR F0', 0x93: 'RETR',
       0x95: 'CPL F0', 0x97: 'CLR C', 0xA3: 'MOVP A,@A', 0xA5: 'CLR F1', 0xA7: 'CPL C', 0xB3: 'JMPP @A', 0xB5: 'CPL F1',
       0xC5: 'SEL RB0', 0xC7: 'MOV A,PSW', 0xD5: 'SEL RB1', 0xD7: 'MOV PSW,A', 0xE3: 'MOVP3 A,@A', 0xE5: 'SEL MB0',
       0xE7: 'RL A', 0xF5: 'SEL MB1', 0xF7: 'RLC A'}
IMM = {0x03: 'ADD A,', 0x13: 'ADDC A,', 0x23: 'MOV A,', 0x43: 'ORL A,', 0x53: 'ANL A,', 0xD3: 'XRL A,', 0x88: 'ORL BUS,',
       0x89: 'ORL P1,', 0x8A: 'ORL P2,', 0x98: 'ANL BUS,', 0x99: 'ANL P1,', 0x9A: 'ANL P2,'}
JCC = {0x16: 'JTF', 0x26: 'JNT0', 0x36: 'JT0', 0x46: 'JNT1', 0x56: 'JT1', 0x76: 'JF1', 0x86: 'JNI', 0x96: 'JNZ', 0xB6: 'JF0',
       0xC6: 'JZ', 0xE6: 'JNC', 0xF6: 'JC'}


def dec(a):
    """length, text, branch target, falls through"""
    o = rom[a]; b = rom[(a + 1) % N]; h, l = o & 0xF0, o & 15; pg = (a + 1) & 0xF00
    if o in ONE: return 1, ONE[o], None, o not in (0x83, 0x93, 0xB3)
    if o in IMM: return 2, IMM[o] + f'#{b:02X}', None, True
    if l == 4: return 2, f'{"CALL" if o & 16 else "JMP"} {(o >> 5) << 8 | b:03X}', (o >> 5) << 8 | b, bool(o & 16)
    if o in JCC: return 2, f'{JCC[o]} {pg | b:03X}', pg | b, True
    if l == 2 and o & 16: return 2, f'JB{o >> 5} {pg | b:03X}', pg | b, True
    if 0xE8 <= o < 0xF0: return 2, f'DJNZ R{o & 7},{pg | b:03X}', pg | b, True
    if l in (0, 1) or l >= 8:
        r = R[l] if l < 2 else R[l - 6]
        if h in ALU: return 1, f'{ALU[h]} A,{r}', None, True
        if h == 0x10: return 1, f'INC {r}', None, True
        if h == 0x20: return 1, f'XCH A,{r}', None, True
        if h == 0xA0: return 1, f'MOV {r},A', None, True
        if h == 0xB0: return 2, f'MOV {r},#{b:02X}', None, True
        if h == 0xC0 and l >= 8: return 1, f'DEC {r}', None, True
        if l < 2 and h in (0x30, 0x80, 0x90): return 1, {0x30: f'XCHD A,{r}', 0x80: f'MOVX A,{r}', 0x90: f'MOVX {r},A'}[h], None, True
    if 0x0C <= o <= 0x0F: return 1, f'MOVD A,P{o - 8}', None, True
    if l >= 12 and h in (0x30, 0x80, 0x90): return 1, f'{dict(zip((0x30, 0x80, 0x90), ("MOVD", "ORLD", "ANLD")))[h]} P{l - 8},A', None, True
    return 1, f'DB {o:02X}', None, False


refs, seen, todo = {}, {}, [0, 3, 7] + [int(x, 16) for x in sys.argv[2:]]
while todo:
    a = todo.pop()
    while a < N and a not in seen:
        n, t, tgt, go = dec(a); seen[a] = (n, t)
        if tgt is not None and tgt < N: refs.setdefault(tgt, []).append(a); todo.append(tgt)
        if rom[a] == 0xB3:                       # JMPP: the table is not known here
            seen[a] = (n, t + '      ; table jump')
        if not go: break
        a += n
a = 0
while a < N:
    if a in seen:
        n, t = seen[a]
        r = ' '.join(f'{x:03X}' for x in sorted(refs.get(a, [])))
        print(f'{a:03X}  {rom[a:a + n].hex():5} {t:22}' + (f'; <- {r}' if r else '')); a += n
    else:
        b = a
        while b < N and b not in seen and b - a < 16: b += 1
        print(f'{a:03X}  .. {rom[a:b].hex(" ")}  |{"".join(chr(c) if 32 <= c < 127 else "." for c in rom[a:b])}|'); a = b

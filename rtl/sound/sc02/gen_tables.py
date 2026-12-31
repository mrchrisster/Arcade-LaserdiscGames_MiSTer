#!/usr/bin/env python3
"""Tables for the SSI-263 / SC-02 speech chip (sc02_core.v): run it in this folder.

The phoneme ROM is the one read from the Visual6502 die photographs, and the
filter, timing and noise constants were measured on real chips, both by the
ssi263-speech project (https://github.com/tgeczy/ssi263-speech, MIT License,
Copyright (c) 2026 Tamas Geczy; ROM cross-checked there with Rob Elmer's Casso).
See docs/thayers_quest_voice.md.
"""
import math

# code: F1 F2 F3 VA FA | nasal, open (0 = closes the tract), stop (b01), b02 (noise enters at F2)
PH = """
 7  9 12  0  0 0 1 0 1  PA
 2 14 14 12  0 0 1 1 1  E
 5 14 13 10  0 0 1 1 1  E1
 1 13 14 11  0 0 1 1 1  Y
 2 12 11  6  0 0 1 1 1  YI
 3 14 14 12  0 0 1 1 1  AY
 1 15 15  9  0 0 1 1 1  IE
 5 10 12  8  0 0 1 1 1  I
 6 11 11  8  0 0 1 1 1  A
 6  9 10  8  0 0 1 1 1  AI
 9  8 11  8  0 0 1 1 1  EH
10  9 11  8  0 0 1 1 1  EH1
13  9 11  6  0 0 1 1 1  AE
15  7 11  6  0 0 1 1 1  AE1
15  3 11  6  0 0 1 1 1  AH
15  4 11  7  0 0 1 1 1  AH1
13  2 10  6  0 0 1 1 1  AW
 7  1 11  8  0 0 1 1 1  O
 5  1 11  9  0 0 1 1 1  OU
 8  2 10  8  0 0 1 1 1  OO
 3  6 10 10  0 0 1 1 1  IU
 4  4 10  9  0 0 1 1 1  IU1
 3  1  8 10  0 0 1 1 1  U
 1  0  7 10  0 0 1 1 1  U1
 8  4 11 10  0 0 1 1 1  UH
10  3 11  8  0 0 1 1 1  UH1
12  3 11  6  0 0 1 1 1  UH2
12  5 11  7  0 0 1 1 1  UH3
 6  4  3  8  0 0 1 1 1  ER
 3  1  1  8  0 0 1 1 1  R
 2  3  4  8  0 0 1 1 1  R1
 7  6  9  6  0 0 1 1 1  R2
 3  3 14  7  0 0 1 1 1  L
 1  5 15  8  0 0 1 1 1  L1
 5  1 14  9  0 0 1 1 1  LF
 3  0  9  8  0 0 1 1 1  W
 1  3 12  8  0 0 0 1 1  B
 1  9 14  8  0 0 0 1 1  D
 3 10  8 10  0 0 1 1 1  KV
 4  2  8  0 15 0 0 1 1  P
 4  9 14  0 15 0 0 1 0  T
 3 10  8  0  4 0 0 1 1  K
 7  9 12  6  0 0 1 0 1  HV
 7  9 12 15  0 0 0 0 1  HVC
 7  9 12  0  8 0 1 0 1  HF
 7  9 12  0  8 0 0 0 1  HFC
 7  9 12  4  0 1 1 0 1  HN
 3  2 13  1 10 0 1 1 0  Z
 0  7 12  0 15 0 1 1 0  S
 2 11 14  1 10 0 1 1 1  J
 2 11 14  0  6 0 1 1 1  SCH
 2  3  9  3  4 0 1 1 1  V
 2  3  9  0  4 0 1 1 1  F
 3  7 14  1  2 0 1 1 0  THV
 5  8 10  0  2 0 1 1 0  TH
 0  3  9 10  0 1 1 1 1  M
 0  8 13  8  0 1 1 1 1  N
 2 12 14  4  0 1 1 1 1  NG
 7  9 10  8  0 0 1 1 1  :A
 2  8  9  6  0 0 1 1 1  :OH
 1  7  9 10  0 0 1 1 1  :U
 0  9 10 10  0 0 1 1 1  :UH
 6  7 10  7  0 0 1 1 1  E2
 1  1 14  8  0 0 1 1 1  LB
"""
rows = [[int(v) for v in l.split()[:9]] for l in PH.strip().splitlines()]
assert len(rows) == 64
with open("sc02_phoneme_rom.bin", "w") as f:
    for f1, f2, f3, va, fa, nas, opn, stop, b02 in rows:
        f.write("".join(format(v, "04b") for v in (f1, f2, f3, va, fa)) + "%d%d%d%d\n" % (nas, opn, stop, b02))

# ---- coefficients, Q22, 24-bit two's complement: address {section, code, type} ----
A4, B, C, A = range(4)          # A/4 (section with (1+z)^2 numerator), B, -C, A (all-pole section)
rom = [0] * 512


def put(sec, code, typ, v):
    q = int(round(v * (1 << 22)))
    assert -(1 << 23) <= q < (1 << 23), (sec, code, typ, v)
    rom[sec << 6 | code << 2 | typ] = q & 0xFFFFFF


def section(sec, code, theta, bw):
    r = math.exp(-math.pi * bw)
    b, c = 2 * r * math.cos(theta), r * r
    a = 1 - b + c
    for t, v in ((A4, a / 4), (B, b), (C, -c), (A, a)):
        put(sec, code, t, v)


def bank(K, C0, w, code):       # the switched capacitors: (2 sin(theta/2))^2 = K (C0 + sum of the code's weights)
    return 2 * math.asin(min(.999, math.sqrt(K * (C0 + sum(x for i, x in enumerate(w) if code >> i & 1))) / 2))


BIN = (1, 2, 4, 8)
for k in range(16):
    section(0, k, bank(0.0032919482808173167, 1.5534412035140888, BIN, k), 0.0027834165999045335)   # F1
    f2 = bank(0.02837, 1.75, BIN, k)
    section(1, k, f2, 0.004)                                                                       # F2
    section(2, k, f2, 0.004 * 2.5)                                                                 # F2, nasal
    section(3, k, bank(0.03795, 4.07, BIN, k), 0.006)                                              # F3
    section(4, k, bank(0.0495, 8.35, (1, 2, 4.1, 8.1), k), 0.0076)                                 # F4, by the F3 code
FIX = 5
section(FIX, 0, 2 * math.pi * 0.24, 0.06)                               # F5, voice
section(FIX, 1, 2 * math.pi * 0.1668963689066801, 0.004919565254015397)   # F4, noise
section(FIX, 2, 2 * math.pi * 0.2346452558731321, 0.012556299128582488)   # F5, noise
put(FIX, 3, 0, 1.0), put(FIX, 3, 1, 1 - 2 * math.pi * 0.004), put(FIX, 3, 2, -1.0)                 # high-pass
with open("sc02_coef.bin", "w") as f:
    for v in rom:
        f.write(format(v, "024b") + "\n")

# ---- the filter program: section, code slot, type, node, delay, last step of a section, end ----
# nodes: 0 voice in, 1-5 voice F1..F5, 6 noise in, 7-9 noise F2..F4, 10 noise into F5, 11 noise F5, 12 high-pass
prog = []


def step(sec, slot, typ, node, dly, last=0, end=0):
    prog.append(sec << 13 | slot << 10 | typ << 8 | node << 4 | dly << 2 | last << 1 | end)


for sec, slot, i, o in ((0, 0, 0, 1), (1, 0, 1, 2), (3, 0, 2, 3), (4, 0, 3, 4), (FIX, 0, 4, 5)):
    for d in (0, 1, 1, 2):
        step(sec, slot, A4, i, d)
    step(sec, slot, B, o, 1), step(sec, slot, C, o, 2, 1)
for sec, slot, i, o in ((1, 0, 6, 7), (3, 0, 7, 8), (FIX, 1, 8, 9), (FIX, 2, 9, 11)):
    step(sec, slot, A, i, 0)
    if o == 11:
        step(sec, slot, A, 10, 0)
    step(sec, slot, B, o, 1), step(sec, slot, C, o, 2, 1)
step(FIX, 3, 0, 5, 0), step(FIX, 3, 0, 11, 0), step(FIX, 3, 2, 5, 1), step(FIX, 3, 2, 11, 1), step(FIX, 3, 1, 12, 1, 1, 1)
assert len(prog) <= 64
with open("sc02_prog.bin", "w") as f:
    for v in prog + [1] * (64 - len(prog)):
        f.write(format(v, "016b") + "\n")

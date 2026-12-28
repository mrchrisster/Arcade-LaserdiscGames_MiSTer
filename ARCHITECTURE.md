# Freedom Fighter (Star Rider conversion): architecture

Phase 1 document. RTL is written from this file, the netlists in `docs/netlist/` and the ROM listings.

Every fact carries its source:

| Tag | Source |
|---|---|
| S | Williams Star Rider schematic, or the Freedom Fighter PIF board file |
| R | Disassembly of the Freedom Fighter ROMs (`tools/ff/dis6809.py`) |
| M | MAME driver or device source |
| V | Simulation of a transcribed netlist |
| T | Test in simulation with the real ROMs |
| G | Best guess. The reason and the test for it are in `BLOCKERS.md` under the given number |

All addresses are hexadecimal. `_n` means active low. `tools/ff/check_arch.py` recomputes the main figures from the ROMs.

## 1. System

```
 disc sync and RGB                       8-bit data + 2 strobes
 +--------------+   +-----------------+   +-------------+   +----------+
 | 22VP931      |-->| VGG board       |<->| PIF board   |<->| 22VP931  |
 | (video out)  |   | video, blitters |   | 68A09E 1MHz |   | (control)|
 +--------------+   +-----------------+   +-------------+   +----------+
        |              |          ^ bus
        v              v          v
 +--------------+  RGB + key   +-------------+  8-bit cmd  +--------------+
 | Expander     |------------->| CPU board   |------------>| Sound board  |
 | 2x line zoom |              | 6809E ~1MHz |             | 68B09E 2 MHz |
 +--------------+              +-------------+             +--------------+
```

The main CPU never talks to the player. It sends scene numbers to the PIF, and the PIF drives the disc. (R)

## 2. Clocks and resets

One domain, `CLK_CORE` = 80 MHz, as in the base core. Everything else is a clock enable.

| Enable | Rate | Made from 80 MHz | Used by |
|---|---|---|---|
| `ce_12m` | 12 MHz | add 3 modulo 20 | VGG clock PROM loop |
| `ce_6m` | 6 MHz | every second `ce_12m` | VGG pixels |
| `ce_e`, `ce_q` | ~1 MHz | decoded from PROM U114 | main CPU, blitters, main and VGG PIAs |
| `ce_pif_e`, `ce_pif_q` | 1 MHz | /80 | PIF CPU and PIA |
| `ce_snd_e`, `ce_snd_q` | 2 MHz | /40 | sound CPU, PTM, PIAs |

Oscillators on the real boards: 24 MHz (VGG), 4 MHz (PIF), 8 MHz (sound), 48 MHz (expander). (S)

**PROM U114** steps through 12 states at 12 MHz: `04 8c 88 28 aa b6 35 fd f9 59 db 87`. Address A4 is the 6 MHz toggle and A3..A0 are the last Q3..Q0. (S, R) Outputs:

| Bit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| Signal | E | RAS_n | CAS_n | MUX0 | MUX1 | Q | LATCH | to U103B, makes 4 MHz |

**Genlock.** The VGG stops its clock while the disc's horizontal sync pulse lasts, so one E cycle per line is stretched. Main CPU cycles per line depend on that pulse: 63, 62 and 61 cycles for 2.5, 3.5 and 4.7 us. (V) The core uses 4.7 us as a parameter. (G, B-04)

**Reset.** The main reset also resets the PIF through its connector. The sound board is reset by PIA2 CA2. (S)

The oscillators run on during a reset, as on the real boards. The 6809 cores take their reset on the fall of E, so a reset without clocks would not reach them.

## 3. CPU board

MC6809E. Vectors: RESET E04C, IRQ FCDB. All others go to FF1F, which halts and flashes the LED. (R)

### 3.1 Memory map

| Range | Read | Write | Source |
|---|---|---|---|
| 0000-9FFF | page latch bank, see below | screen RAM when page is 0-7 | S M |
| A000-BFFF | work RAM 8K | same | S |
| C000-C7FF | palette RAM | same | S |
| C800 | - | page latch, 4 bits | S |
| C880 | - | LED digit | S |
| C900 | - | watchdog, clears when `data & 3E == 14` | S |
| C980-C983 | PIA1 (U10) | same | S |
| C984-C987 | PIA2 (U20) | same | S |
| CB00-CB7F | biphase RAM | - | S |
| CB80-CB83 | VGG PIA (U7) | same | S |
| CB90 | D7 = inverted FIELD | - | S |
| CBA0 | vertical counter VA13..VA6 | - | S |
| CBB8-CBBF | - | blitter | S |
| CBC0 | - | image ROM page | S |
| CBC1 | - | XLATE | S |
| CBD0 | - | bit 0 background disable, bit 1 expand disable | S |
| CBE0 | - | palette bank, 6 bits | S |
| CC00-CFFF | NVRAM 1K x 4 | same | S |
| D000-D7FF | RAM 2K | same | S |
| E000-FFFF | ROM U52 | - | S |

Read banks: page 0 and 8 select U8 (0000), U26 (4000) and U45 (8000). Page 4 and C select U15 and U37. This game fits only U8 and U52; empty sockets read FF. When page bits 1:0 are 1 or 2, reads go to the VGG (section 4.2).

### 3.2 PIAs

| Pin | PIA1 C980 | PIA2 C984 |
|---|---|---|
| PA | 0 auto, 1 advance, 2 score reset, 3 left coin, 4 centre coin, 5 right coin, 6 slam tilt, 7 upright jumper | 0-5 X axis, 6 trigger (active low), 7 slow motion (active low) |
| PB | sound command, output | 0-5 Y axis, 6 turbo, 7 hi/lo (not read by this game) |
| CA1 | END_SCREEN_n | ground |
| CA2 | 4MS | sound reset, output |
| CB1 | sound acknowledge | ground |
| CB2 | sound strobe | - |

PIA1 IRQA and IRQB drive main IRQ. PIA2 interrupts are not connected. (S)

This program leaves the PIA1 CA1 and CB1 interrupts off, so its only interrupt is the PIF handshake on VGG PIA CB1. (R)

### 3.3 Joystick code

The routine at E80C turns each 6-bit code into a position. Table E000 plus the bit-5 mirror is exactly a 6-bit Gray code: `code = p ^ (p >> 1)` for p = 0..63 is read back as 4*p. Checked for all 64 values. (R)

The core therefore drives C984 and C986 bits 5:0 with the Gray code of a 6-bit position, 32 being centre. On the Y axis 0 is the top: the setup menu picks its upper answers for low values. The X direction is B-08.

### 3.4 Program flow

1. The NVRAM checksum (seed 5AA5 over 3E bytes) is tested. On a mismatch, or with coin mask 28 held at C980, the operator setup menu runs and waits for the trigger. There is no RAM or ROM self-test. (R)
2. PIF interrupts are enabled at E13C-E149.
3. The main loop waits at E247 until the IRQ handler writes A101: FF for normal play, 7F while the disc seeks. **Without PIF messages the game stops here.**
4. At E326 it waits for the beam by comparing A with CBA0.
5. The setup menu's own wait loops (EEC2) need no interrupt.

## 4. VGG board

### 4.1 Timing

Video address counter bits: VA0 = 1 us, line count from VA6. (V, sheet 3)

| Item | Value |
|---|---|
| Pixels | 6 per us, 312 visible |
| Visible part of the line | counts 5 to 57, 52 us |
| Vertical blank | lines 0-15 |
| CL window (colour RAM reload) | lines 8-9 |
| Biphase window | lines F1-FE, and line 11 when FIELD = 0 |
| Expander on | Star Rider: lines up to B4 (180). Here up to F4 (B-06). Only when CBD0 bit 1 = 0 |
| 4MS / 8MS | VA11 / VA12, periods 4.07 and 8.13 ms |
| Locked to disc | 63.54 us lines, 262 and 263 lines |
| Free running | 65 us lines, 264 lines |

U102 is a 74x244. An inverting 74x240 would make E equal to its own complement. (S)

### 4.2 Reads in 0000-BFFF with page bits 1:0 = 1 or 2

Screen RAM answers when any of these holds, provided A15:14 is not 11 and the access is not to a blitter register:

- page bits 1:0 = 01 and image page = 1E
- image page = 1F
- page bits 1:0 = 10 and the CPU owns the bus

Otherwise image ROM answers. Image page n selects U(4+n) for A14 = 0 and U(19+n) for A14 = 1. Fitted: n = 0..6 (U19 empty) and n = 0B (the font, U15 and U30). Text ROM U46 is not fitted. A15 is inverted for writes with page 3, and for reads and writes with page 1 and image page 1E. (S)

- **Colour translation:** PROMs U10/U11 (`{XLATE[5:0], nibble}`) sit only in the image ROM path. They change ROM reads by the blitter and by the CPU, never screen RAM reads. (S)
- **Write lock:** CPU writes to screen RAM need page bit 3 = 0. They are also blocked at 8000-9FFF while the image page is 1E. (S)
- **During a blit** the CPU is cut off from this bus: reads of 0000-9FFF give FF and writes are lost. The registers and the palette stay reachable. (S)

### 4.3 Screen RAM

48K. Two 4-bit pixels per byte, high nibble on the left (confirmed: the setup menu's text is readable that way). The CPU address passes through PROM U74:

```
pa   = U74[((a >> 7) & 1C0) | ((a >> 8) & 1F)]
h    = pa[5:0]   p = pa[7:6]   v = a[7:0]
dram = (p << 14) | ((v & 3) << 12) | (h << 6) | (v >> 2)      16-bit result
```

`v` is the screen line and `h` the column. RTL stores bytes at `{p, v, h}`, which is the same mapping without the DRAM row order.

### 4.4 Palette and key

1024 entries of 16 bits, index `{CBE0[5:0], pixel[3:0]}`. The even byte holds green (high) and red (low), the odd byte luminance (high) and blue (low). The DAC resistors are 1K, 2K, 3.9K and 8.2K. (S)

**Overlay key:** pixel value 0 shows the disc, unless CBD0 bit 0 is set. The core outputs `ovl_rgb` and `ovl_key`.

### 4.5 Blitter (two SC2)

| Address | Register |
|---|---|
| CBB8 | control, write starts the blit |
| CBB9 | solid colour |
| CBBA-CBBB | source |
| CBBC-CBBD | destination |
| CBBE | width |
| CBBF | height |

Control bits: 0 source stride 256, 1 destination stride 256, 2 slow, 3 foreground only, 4 solid, 5 shift right one pixel, 6 no odd pixels, 7 no even pixels. The sizes are used as written, without the XOR 4 of the older SC1. (S M)

**The CPU keeps running during a blit.** The end of a blit sets VGG PIA CA1; the program polls CB81 bit 7 and then reads CB80 (E7C9). (R) The RAM gives one access per us to the CPU or blitter and one to the picture, and the ROM is separate. So a byte from ROM takes 1 us, and a byte from the screen needs the slow bit and 2 us. (S)

A blit with image page 1F and control 07 copies screen to screen, which is how the game scrolls. (R)

### 4.6 VGG PIA

PA and CA2 go to the expander. PB, CB1 and CB2 go to the PIF. CA1 is HALT_n. IRQA drives FIRQ and IRQB drives IRQ. (S)

## 5. Expander

A horizontal 2x zoom of the disc picture with a pan position. (S, traced on both sheets and the VGG connector)

- Disc RGB is digitised at 24 MHz and stored with 5 bits per colour (the converters' lowest bit is not connected). Two memories of 1024 x 15 take the samples in turn: IC 48 pins 3 and 6 clock their input latches in opposite phases, IC 47 pins 8 and 9 switch their outputs. Address bit 9 (WSEL, RDSEL) picks the line, so each line has **1024 samples**. One line is written while the other is read, so the picture is one line late.
- `pan[8:0] = {CA2, PA[7:0]}`. It is latched once per field, when the expander switches on.
- At line load the write counter starts at `C00 + 2*pan` and counts at 24 MHz to 1000. Then 512 addresses are written at 12 MHz in both memories: 1024 samples at **24 MHz**.
- The read counter starts at 0 at line load and runs at 6 MHz; the memories' outputs alternate, which gives **12 MHz**. That gives the factor of 2.
- Corrected on 2026-12-24: the two memories were first read as one line each, which gave 512 samples and half the detail.
- Not modelled: 100 pF at each colour output, across a 1K trimmer. It rounds the steps by at most 100 ns; the trimmer's setting is not known.
- Input time shown at output time t: `(1024 - 2*pan) / 24 + t / 2` us.

The game's centred value is pan = 144 hex. Sampling then starts 15.67 us after line load and the point that does not move is at 31.33 us. The visible part of the line is centred on 31 us, which confirms the bit order.

When the expander is off (CBD0 bit 1, or lines past the limit), the disc passes at normal size. (G, B-06)

## 6. PIF board

Source: `FreedomFighterPif.sch`, transcribed to `docs/netlist/pif.net`, and ROM U3.

| Range | Use |
|---|---|
| 0000-1FFF | RAM (6116, 2K, repeats) |
| 2000 | read: D7 = DAK, D6 = DAV |
| 6000 | VP931 data, read and write |
| 8000-8003 | PIA U1 |
| C000-FFFF | ROM U3 |

ROM data lines are swapped on the board: O0..O7 go to D2, D6, D5, D4, D3, D7, D1, D0. The RTL applies this at the ROM output, so the MRA holds the plain dump. All vectors point to FFC0; the program polls. (S R)

### 6.1 Link to the main CPU

Data is PB of the VGG PIA to the PIF PIA. VGG CB2 drives PIF CA1 and PIF CA2 drives VGG CB1.

| Direction | Bytes |
|---|---|
| Main to PIF, new scene | `C0 + scene[9:6]` (plus flags 10, 20), `40 + scene[5:0]`, `20 + frame[9:6]`, `80 + frame[5:0]` |
| Main to PIF, continue | `1B` |
| PIF to main, each frame | `C0 + status + scene[9:6]`, `40 + scene[5:0]`, `30 + frame[9:6]`, `80 + frame[5:0]` |
| PIF to main, error | a code from 01 to 1F |
| PIF to main, ready | `FF` asks the main CPU to send; `00` ends the exchange |

Status 20 means the disc is searching. The main program then sets CBD0 = 3, which hides the disc, and answers 1B. (R)

The bit positions come from the main ROM: send code FDD3-FE0E, receive code FD07-FD4F. The core only moves these bytes, so no RTL depends on them; the Phase 3 test does.

### 6.2 Scene table (used by tests and by the disc bridge)

Word `C680 + 2*(scene-1)` is an offset from C680. A scene is a start word, `frame = (2*word + 1801) mod 65536`, then pairs A, B:

- A bit 7 = 0: one run of `(A+1)*2` frames
- A bit 7 = 1: `((A>>4)&7)+1` runs of `((A&15)+1)*2` frames
- after each run, signed `B*2` frames are skipped. B = FF ends the scene.

532 scenes, 6,982 runs, disc frames 1771 to 40201. The scenes are interleaved on the disc:

| Figure | Value |
|---|---|
| Runs of 4 frames | 3,471 |
| Runs of 6 frames | 2,227 |
| Jumps between runs | 6,434 |
| Median / longest jump | 50 / 252 frames |
| Jumps of 200 frames or more | 47 |

So in play the player jumps about **every 4 to 6 frames**, and each jump has to be invisible.

## 7. 22VP931 interface

The core runs the player's own control program (8049, `at-6-1_a.bin`) in `rtl/ldp/ldp_22vp931.sv`. The 8049 is the T48 core (`rtl/cpu/T48`, https://github.com/devsaurus/t48, commit 837bd24f, with one fix to `DA A`: B-18). The hardware around it follows MAME's `ldvp931.cpp`. The facts below come from the disassembly (`tools/ff/dis8049.py`; addresses in brackets) and the tests.

Order in every field [0DE]:

1. Read the frame code of lines 17 and 18.
2. Send 6 bytes to the PIF, lines 22-25: 3 code bytes, state [1F] (04 = normal, 08 = searching), R6 and 77, event flags.
3. Take up to 3 command bytes.
4. Make a track jump, timed so that it ends just before or just after the end of the picture. Measured: 199 tracks on lines 171-250, 50 tracks from line 233 to line 1, 4 tracks on lines 254-259.

DAK is busy for about 15 us per byte. The PIF gives up after 960 us. (M R)

The first code byte, masked with F8, must be F8 or A8, and its low 3 bits are the ten-thousands digit of the frame. Both fields of a frame carry a code: F8 first, A8 second. With codes on one field only, the PIF reports a player fault. Daphne's F0/A0 values would be rejected. (R T)

| Bytes | Meaning |
|---|---|
| `Fx xx xx` / `Dx xx xx` | go to frame (BCD), then play / still |
| `00 Ed dd` / `00 Fd dd` | jump forward / back, 1 to 199 tracks |
| `00 2x xx` | still |
| `00 0x xx` | play |
| `02 mm vv` | outputs: mask, value. Bit 0 video on, bit 1 audio 1 on, bit 2 audio 2 on |
| `01 00 FF` | restart |
| `03 xx xx` | rejected, sets an error flag |

- While searching, the player scans and keeps sending the codes it passes. If it goes silent, the PIF starts over.
- **Jumps fall between disc frames.** The player shows whole runs of the scene table, for example 1811-1822 and then 1833. A disc frame starts on the lower field, so in the video file it is spread over two pictures (B-14).
- Attract mode starts with `F0 18 10`, then `00 E0 01`, then scene 1: 1811-1823, `00 E0 10`, 1833-1845, `00 E0 12`, 1857 and on.

### 7.1 The disc file

`tools/ff/make_disc.py` turns `ffr.m2v` and `ffr.ogg` into one `.ffd` file. Disc frame D is the lower field of video picture D + 15 followed by the upper field of picture D + 16 (B-14). Each field becomes a JPEG-type picture of its own (720x240, 4:2:0, standard Huffman tables, stuffing bytes removed), so any field can follow any other. Quality is chosen per frame, as high as fits. `tools/ff/check_disc.py` checks a finished file: every slot, the field order, and the decoder's time for the fullest rows.

**Why not MPEG-2 with keyframes only?** Measured on 30 frames of each film at equal size, with MPEG-2's interlace tools on: MPEG-2 is about 1 dB better, or 10 % (Star Rider) to 16 % (Freedom Fighter) smaller at the same quality. That does not pay for a decoder with whole-picture buffers. For the picture on a CRT there is no difference: both formats keep the two fields apart, and what counts is that each one is shown on its own lines.

96 KB per disc frame (48 KB until 2026-12-24; the header's slot size tells them apart). Slot 0 is the header (`FFDISC01`, frame count, slot size); frame D is slot D + 1. Little endian.

| Offset | Content |
|---|---|
| 0000 | `FFDV`, frame number, usual next frame (from the PIF's scene table, 0 = unknown) |
| 0008 | start and length in 8-byte words: first field, second field |
| 0010 | sound samples (1602) |
| 0040, 0080 | quantiser tables: first field, second field |
| 00C0 | sound, 48 kHz, 16 bits, left and right |
| 1A00 | picture data |

### 7.2 `ff_disc_stream`: making the jumps invisible

1. `ff_pif` brings out a copy of RAM 000C/000D, the frame its program wants next, two fields before it is shown.
2. The loader starts there and follows the "usual next frame" numbers, up to 63 frames ahead, across the jumps. It keeps 2048 frames in 256 MB of DDR3 (30000000-3FFFFFFF).
   A still picture or the end of a search has no forecast: when the reader is idle and the player has stood on one frame for two checks (line 14), it loads that frame. A jump under way does not count, since Star Rider's player passes through the frames between.
3. At line 261 the next field is started from the forecast. At line 14 the player has settled: if it stands somewhere else, the right field is started again.
4. A field that is not in memory in time is replaced by the last good frame.
5. A game that shows only some of the frames gives a `step` (frames per turn, 8 bits after the point) and a `phase` (the fraction at the forecast frame). With a step above 1.0 the loader fetches just the frames that will be shown, up to 20 ahead; it leaves out one that is due at once, and a missing one is replaced by the nearest loaded frame. `DEEP` limits the read-ahead in normal play (62; Star Rider 1500). Freedom Fighter passes 0.

MiSTer's own program hands the core about 5.1 MB/s (measured 2026-12-24), which is 45 to 50 frames a second in practice. Normal play needs 30.

`ff_field_decoder` decodes while the picture is drawn, with a buffer of 32 lines. There is no frame buffer and no MPEG-2 decoder. The player's own program still decides every jump, still and mute; the file only supplies the picture and sound of the frame it stands on.

**Other games.** Star Rider uses them too (docs/StarRider.md); Firefox is planned. `ff_disc_stream` and `ff_field_decoder` know nothing about Freedom Fighter: they need a frame number, a field and, if there is one, a forecast. `make_disc.py` does: its picture offset (D + 15) and its next-frame table belong to this disc and must become options. The base core's MPEG-2 decoder stays in the repository and in the LaserdiscGames revision.

### 7.3 The MiSTer top level (`FreedomFighter.sv`)

- Pictures go out at 12 MHz (624 per line), twice the overlay's pixel rate, for the finer disc picture.
- The displays get one sync pulse per line. Vertical sync keeps its half-line shift, so a CRT shows real 480i. The scaler gets the field on `VGA_F1`.
- Sound: disc x2, boards x1/2 (B-07).
- **The player joins the sound tracks.** Each output has a switch: if its own track is muted, it takes the other one (service manual, diagram B, 6221-2B and 6222-2B; `ldp_22vp931_audio`). So one track alone comes from both speakers. The game relies on it. Its film is mono: both tracks are equal (correlation 0.9 and more), except in the last two frames of every run, where they belong to different scenes. The PIF plays track 1 in the last three frames of a run and track 2 in the rest. Heard on the MiSTer at exactly those frames. (S M)
- Settings: 1024 bytes `A0`-`AF`, one NVRAM digit each. Index 3 has valid factory settings, index 4 the saved ones. Bytes with another upper half are ignored.
- "Operator Menu" resets the game with both coin switches held for 3 seconds.

## 8. Sound board

68B09E at 2 MHz. In Freedom Fighter all vectors point to EFFF; the program polls. Star Rider's program needs both interrupts: FIRQ takes a command (E34E), IRQ refills the FIFOs (E2D5). PIA U34 drives FIRQ, U15 drives IRQ. (R)

| Range | Use |
|---|---|
| 0000-3FFF, 4000-7FFF, 8000-BFFF | ROM U8, U9, U10 (samples) |
| C000-C007 | 6840 PTM |
| C080-C083 | PIA U34: PA = command, CA1 = strobe, CA2 = acknowledge |
| C200 / C280 | shift out FIFO 0 / 1 |
| C380, C400 | attenuators for DAC 1 |
| C480, C500 | attenuators for DAC 2 |
| C580-C583 | PIA U15: FIFO flags |
| C780 / C700 | load FIFO 0 / 1 |
| D000-D7FF | RAM |
| E000-FFFF | ROM U11, upper half |

- Two 2812 FIFOs (32 x 8) feed two MC1408 DACs. PTM outputs 1 and 2 clock the samples out: one byte per output period, `2 * (N + 1)` cycles of 2 MHz, about 10 kHz for most effects. The third channel and the speech chip are not fitted. (S M)
- The FIFO's half-full flag (14 or more bytes) reaches U15 PB0 (C780's FIFO, DAC 1) and PB1 (C700's FIFO, DAC 2), ORed with mask bits PA0 and PA1. The program loads up to 16 bytes when the bit is 0. (S R)
- Samples are 4-bit levels, two per byte. Level 8 starts a run: count, then level, 4 longer than the count. (R)
- DAC 1 is mixed with the disc's right channel, DAC 2 with the left. The rear attenuators always get the front values. (S R)
- Valid commands are 00-1A: the program adds 1 and ignores results of 1C or more. (R)
- Attenuators have 6 active-low bits. Each 0 bit loads the node with its resistor (20K, 10K, 4.7K, 2.2K, 1K, 470) to +5 V and the same value to ground. So 3F, the value at start-up, is loudest: effect 0D fades out by counting from 37 down to 1F. (S R)
- Disc audio is added after the attenuators. Absolute levels are B-07.
- Capacitors C22 and C25 keep DC out of the mix. `ff_dc_block` does the same (19 Hz); without it a silent Star Rider channel rests at the lowest level and clips half of the disc's sound. (S)

## 9. ROM files

MRA index 0. Offsets are hexadecimal.

| Offset | Content |
|---|---|
| 00000 | CPU U8 |
| 04000 | CPU U52 |
| 06000 | PROM U74 (512), 06400 U10 (1K), 06800 U11 (1K), 06C00 U114 (32), rest filled |
| 08000 | PIF U3 |
| 0C000 | sound U8, U9, U10, U11 |
| 1C000 | player `at-6-1_a.bin` (2K), rest filled |
| 20000 | image ROMs, 8000 per page: U4 + filled, U5 + U20, U6 + U21, U7 + U22, U8 + U23, U9 + U24, U10 + U25, U15 + U30 |
| 60000 | end |

| File | Bytes | CRC32 |
|---|---|---|
| FFCPUU08.BIN | 16384 | 652b60e2 |
| FFCPUU52.BIN | 8192 | 8ff51efd |
| FFPIFU03.BIN | 16384 | 7f0350f0 |
| FFROMU04.BIN | 16384 | 48a89179 |
| FFROMU05.BIN | 16384 | 9df6eb3e |
| FFROMU06.BIN | 16384 | d25e094e |
| FFROMU07.BIN | 16384 | 777150ec |
| FFROMU08.BIN | 16384 | ab54d286 |
| FFROMU09.BIN | 16384 | e5d281bd |
| FFROMU10.BIN | 16384 | 7140a46c |
| FFROMU15.BIN | 16384 | 6205dca7 |
| FFROMU20.BIN | 16384 | 67a50c45 |
| FFROMU21.BIN | 16384 | 6de09f5e |
| FFROMU22.BIN | 16384 | ea325cd0 |
| FFROMU23.BIN | 16384 | dd5d14fd |
| FFROMU24.BIN | 16384 | 8a5616b9 |
| FFROMU25.BIN | 16384 | 7e1d057c |
| FFROMU30.BIN | 16384 | e8c6e0ea |
| FFSNDU08.BIN | 16384 | 4de2c0bc |
| FFSNDU09.BIN | 16384 | 78afd704 |
| FFSNDU10.BIN | 16384 | a332ccac |
| FFSNDU11.BIN | 16384 | c6f541b3 |
| SRPRU10.BIN | 1024 | 917e35ca |
| SRPRU11.BIN | 1024 | 917e35ca |
| SRPRU74.BIN | 512 | 362ec0f9 |
| SRPRU114.BIN | 32 | 27a6d555 |
| at-6-1_a.bin | 2048 | e11b3c8d |

The PIF ROM is `FFPIFU03.BIN` (base frame 1801), which matches the video. The 8/4/86 ROM has base 2101 and does not.

## 10. FPGA memory

| Memory | Size | Place | M10K |
|---|---|---|---|
| CPU U8, U52, PIF U3 | 40K | M10K | 40 |
| Screen RAM | 48K | M10K, dual port | 48 |
| Work RAM A000, D000 | 10K | M10K | 10 |
| Palette, NVRAM, PROMs | 5K | M10K | 7 |
| PIF RAM, sound RAM | 4K | M10K | 4 |
| Expander line buffers | 2 x 1024 x 15 | M10K | 4 |
| Sound ROMs | 56K | M10K | 56 |
| Player ROM and RAM | 2K | M10K | 3 |
| Image ROMs | 240K | M10K, five bytes per word | 192 |

The boards alone take 171 M10K. The whole core (seed 4, 2026-12-24): 508 of 553 M10K, 42% of the ALMs, 55 DSP; setup slack 0.85 ns on the 80 MHz clock and 0.15 ns on the HDMI clock. The scaler's built-in bob must stay off: it costs 2 ns there. The image ROMs must answer within half a microsecond. Freedom Fighter has its own Quartus revision (`FreedomFighter`), without the other game boards, SDRAM or MPEG-2 decoder.

## 11. Modules and tests

| Module | Content | Test |
|---|---|---|
| `ff_clocks` | enables, PROM loop, genlock stop | compare with the sheet 3 netlist simulation |
| `ff_cpu_board` | 6809E, decode, RAM, page latch, watchdog, 2 PIAs | boot ROM in simulation (Phase 2) |
| `pia6821`, `ptm6840`, `fifo2812` | chips | unit tests |
| `ff_vgg_timing` | counters, blanking, FIELD | compare with the netlist |
| `ff_vgg_mem` | screen RAM, SC2 pair, ROM path | reference model: CPU access rules, 400 random blits with all control bits |
| `ff_vgg` | registers, PIA, palette, key | frame dump |
| `ff_expander` | 2x zoom | ramp input, formula in section 5 |
| `ldp_22vp931` | player: 8049 with its ROM, code reader, track counter | all commands, jumps to the exact frame |
| `ff_pif` | 68A09E, PIA, ROM swap | with the mock player |
| `ld_mock_player` | stand-in for the player (simulation) | byte protocol, all jump commands |
| `ff_sound` | section 8 | samples compared with a decoder in Python, WAV |
| `ff_disc_sync` | the disc's sync, field and pixel position | field and line times |
| `ff_boards` | all boards wired together | setup menu and attract mode frame dumps |
| `ff_field_decoder`, `ff_disc_stream` | section 7.2 | real frames, compared with ffmpeg; card and DDR3 models |
| `ff_gun`, `ff_image_rom` | mouse, stick and pad to Gray code; ROM board | unit test |
| `FreedomFighter` | section 7.3 | ROM download, settings, controls, sync |

CPU cores come from the base repository (`rtl/cpu/MC6809`, `mc6809is`). RTL is in `rtl/boards/freedomfighter`, tests in `sim/ff`; `python sim/ff/run.py` runs them all.

**Phase 2 pass condition.** The brief asked for the self-test, but these ROMs have none. Instead: with blank NVRAM the CPU reaches the setup menu's trigger loop at EEC2, accepts all settings, writes the NVRAM with a correct checksum, and reaches the wait at E247 without touching FF1F.

**Phase 2 results (2026-12-23).**

| Test | Result |
|---|---|
| `pia` | 90 checks, 0 wrong |
| `clocks` | same E cycle counts as the sheet 3 netlist for four sync widths; pixel count within 1 |
| `cpu_board` | 22 memory map steps, sound port, NVRAM protect, watchdog: 0 wrong |
| `boot_blank` | 7 prompts answered, NVRAM checksum 672D = stored 672D, E247 reached |
| `boot_warm` | valid NVRAM: no prompts, straight to E247 |
| `boot_badsum` | one wrong NVRAM digit: 7 prompts again, then E247 |
| `boot_delay` (`--slow`) | unpatched ROM passes one real key delay and draws the second prompt |

Limits of these tests:

- `boot_blank` and `boot_badsum` patch two bytes of U52 in simulation (EEE9 and EEEC, BNE to BRN) to skip the 2 s key delay. The full menu has not been run unpatched.
- The VGG board is a behavioural model with an instant blitter, and nothing drives the interrupts. Interrupt handling is not covered until Phase 3.
- The boot tests use a short bus cycle of 6 clocks. The real strobe spacing is covered by `clocks` only.

**Synthesis check.** Quartus 17.0 maps `ff_clocks` and `ff_cpu_board` for the DE10-Nano chip (5CSEBA6U23I7) with no errors and no inferred latches: 758 registers and 282,624 memory bits, including the test wrapper. Timing estimated before placement: 4.7 ns worst setup slack and 0.05 ns worst hold slack at 80 MHz, with the 6809 paths relaxed to 4 clocks by `ff_cpu.sdc`. After placement and routing (2026-12-24): worst setup slack 5.1 ns, worst hold slack 0.18 ns, 1,594 ALMs.

**Phase 3 pass condition.** Main CPU, PIF and player start from reset, with valid NVRAM, and play scene 1 of the PIF's scene table with the right frame in every field.

**Phase 3 results (2026-12-24).**

| Test | Result |
|---|---|
| `player_jumps`, `player_long_jumps` | real player ROM: +50, -50, +1, +199, -120, +4 all land on the exact frame |
| `player_mute_still` | mute, unmute, still, play |
| `player_search` | search from 875 to 2500 lands on 2500 |
| `player_search_carry` | search from 13230 to 14169, whose last distance needs a decimal carry: lands after 8 fields |
| `attract_mock` | attract mode with the behavioural player: 28 of 28 fields right |
| `video_jumps_a`, `video_jumps_b` (`--slow`) | base core's decoder shows disc keyframes in jump order, whole and in order |
| `attract_real` (`--slow`) | the same with the real player ROM: 28 of 28 fields right |
| `attract_disc_start` (`--slow`) | the same from disc frame 1: 28 of 28 |
| `player_full_clock` (`--slow`) | jump test with the 8049 at its real 11 MHz with divider |

Limits of these tests:

- The VGG board is still a behavioural model, and the sound board is absent.
- The PIF's start-up delay is shortened in simulation (one ROM byte).
- Track step and scan speeds are MAME's estimates. The time of the code strobes in a line is mine: 25, 41 and 56 us. MAME's 16 us is too early for the program, which needs about 23 us.
- The picture itself is not shown yet; only frame numbers are checked.

**Synthesis check.** Quartus 17.0 maps `ff_pif` and `ldp_22vp931` with no errors and no inferred latches: 769 registers and 164,864 memory bits. After placement and routing, on their own at 80 MHz: worst setup slack 2.2 ns, worst hold slack 0.18 ns, 1,914 ALMs. The T48 is timed without exceptions. Both checks use a small test wrapper; the full core with the video decoder will be tighter.

**Phase 4 pass condition.** The original ROMs run on the real VGG, sound, PIF, expander and player modules and draw correct pictures: the setup menu, and the overlay on the disc picture.

**Phase 4 results (2026-12-24).**

| Test | Result |
|---|---|
| `vgg_timing` | 1,158 comparisons with the sheet 3 netlist: line, blanking and FIELD all equal; 61 lines in 4 ms without a disc |
| `vgg_mem` | 4,000 CPU accesses on all pages, 400 random blits, 2,000 video reads: 0 wrong |
| `disc_video` | 1,028 checks of field length, picture position and the expander's formula: 0 wrong |
| `stream_jump`, `_miss`, `_slow`, `_fast`, `_over`, `_idle` | the film reader and decoder against an independent decoder: forecast and unforecast jumps, a slow card, top speed, a card that is too slow, a fast card (no frame may be read for nothing) |
| `player_audio` | the player's output switches: 4,000 cases, 0 wrong |
| `sound_a`, `sound_b` | the FIFOs receive exactly the samples decoded from the ROMs in Python, no underruns |
| `attract_mock`, `attract_real` | repeated with the corrected field order (B-14): 28 of 28 |
| `boards_menu` (`--slow`) | setup menu, first question drawn correctly |
| `boards_attract` (`--slow`) | scene 1: 28 of 28 fields right; GAME OVER page, then the disc picture through the key |
| `boards_play` (`--slow`) | two coins and the trigger: scene 1 28 of 28; level menu with text and sight over the disc picture; trigger picks a level, the player jumps and the level's opening scene (frame 3448 on) plays |

Limits of these tests:

- The full-board tests run at 12 MHz instead of 80 MHz and patch four ROM bytes (setup key delay, PIF start-up delay). `boards_attract` and `boards_play` also shorten the opening GAME OVER page from 420 ticks to 4.
- The 6840 has only what the sound program uses. Snow from CPU writes to the colour RAM is not modelled.
- No run has reached the shooting yet: targets, hits and score over the video are not seen. The expander was off (EX 0) in every frame dumped, so it is proven by `disc_video` only, not by the game.
- Without a disc the counters were only checked for line count, not compared field by field.

**Synthesis check (2026-12-24).** Quartus 17.0 places and routes `ff_boards` alone (all boards, image ROMs outside) with no errors and no inferred latches: 5,914 ALMs (14%), 171 M10K (31%), 8 DSP blocks. Worst setup slack 1.8 ns, worst hold slack 0.1 ns at 80 MHz, over all four timing models. The full core with the video decoder will be tighter.

**Phase 5 results (2026-12-24).**

| Test | Result |
|---|---|
| `gun` | 262,157 checks: aiming, limits, inversion, every image ROM byte; also with Intel's RAM model |
| `stream_jump` | 7 fields across the jump 1822 to 1833: mean error 0.25 of 255 against ffmpeg, no field missed |
| `stream_slow` | the same with a card that needs 3 ms to answer and gives 2.3 MB/s: no field missed |
| `stream_miss` | a jump the PIF did not forecast: two fields of the old frame, then right again |
| sound | the 7 frames up to the unforecast jump equal the file sample for sample |
| forecast (`attract_real`) | with the real ROMs, the PIF's next frame was right for every frame of the first scene, jump included |
| `make_mra.py` | all ROMs found by CRC, at their documented offsets |
| `emu` | 94,737 checks: download of all ROMs, settings load and save, damaged settings refused, mouse, coin, operator menu, CPU running; 525 line pulses per two fields, vertical sync 2541 clks (half a line) apart between the fields |

**First run on a MiSTer (2026-12-24).** The picture froze after 20 frames. MiSTer resets the boards again after the ROM load, and `ff_clocks` stopped during reset, so the main 6809 kept running from the middle of its program while the PIAs and latches around it were cleared. The player then ran alone until its first search was due. `reset_again` reproduces it (zoom left on, no overlay) and passes with the fix. A second fault was found by reading: a header still on its way from DDR3 when the streamer changed its mind was taken for the new field's header.

**Second build on a MiSTer (2026-12-24, `FreedomFighter_20261224b`, seed 5).** All clocks meet timing (worst setup 0.009 ns, HDMI; worst hold 0.056 ns). Attract mode, coins, level menu, sight, shooting, deaths and the newspaper page ran for several minutes with a simulated mouse, checked with screenshots. Sound, timing by eye and a real mouse were not checked. The zoomed scenes show a split at line 180 (B-06).

**Third build on a MiSTer (2026-12-24, `FreedomFighter_20261224c`, seed 7).** The zoom covers the full height; the steering scenes are whole in the screenshots. All clocks meet timing, worst slack 0.102 ns. `vgg_timing`, `disc_video`, `reset_again` and `emu` pass again; `boards_play` and `boards_real` last ran before this change.

Verilator is not installed, so its lint has not been run.

## 12. Both games in one core (`LaserdiscArcade.sv`)

Star Rider and Freedom Fighter share the CPU, VGG, sound and PIF boards, so one bitstream holds both. `rtl/boards/laserdisc`:

| Module | Contents |
|---|---|
| `ld_boards` | the boards of both games; `star_rider` selects. Each game keeps its own player (PR-8210A or 22VP931); the other one is held in reset |
| `ld_pif` | both PIF boards around one 6809 |
| `ld_rom` | one ROM store for whichever game is loaded: 37 banks of 2048 x 40, four readers in turn |

- **Which game:** a byte written to ROM address 0 selects Star Rider; a byte other than FF in 1C000-1C7FF, the 22VP931's program, selects Freedom Fighter. The files of the separate cores work unchanged.
- **ROM store:** Star Rider as in `sr_rom`. Freedom Fighter: image ROMs at 00000, CPU U8 at 40001, PIF U3 at 44002, sound U8-U10 at 48003. A ROM must start at a multiple of five.
- **Menu:** lines for one game only are hidden in the other. A status bit keeps the meaning it had in each separate core.

**Results (2026-12-26, seed 1).** 19,264 ALMs (46%), 532 of 553 M10K, 56 DSP; no inferred latches; all clocks meet timing, worst slack 0.108 ns. Seeds 2 and 3 also pass, the seed of the Freedom Fighter project misses by 0.09 ns on the HDMI clock.
`sim/ff/compare.py` compares each game's own boards with `ld_boards`: `boards_menu`, `boards_attract`, `boards_play`, `reset_again` and Star Rider's `boot` give identical logs, pictures and sound.
`ld_rom`: 480,000 reads through four ports at once, 0 wrong, also after one game is loaded over the other.
`ld_emu_1`, `_2`, `_3` (the whole top level, each game loaded over the other, controls, save file, video): 163,600 checks, 0 wrong.
On a MiSTer both games start from their existing files and play: level choice and target practice in Freedom Fighter, a race with steering in Star Rider.

## 13. Firefox (`Firefox.sv`)

A core of its own, revision Firefox; boards, memory maps, checks and best guesses are in [docs/Firefox.md](docs/Firefox.md). It shares the player (`ldp_22vp931`), `ff_disc_stream`, `ff_field_decoder`, `ff_disc_sync` and `ff_tar` with Freedom Fighter, unchanged.
Size: 16,756 ALMs (40%), 443 M10K (80%), 51 DSP blocks (46%).

<p align="center">
  <img src="Useful Information/DragonsLair.png" width="800">
  <img src="Useful Information/SpaceAce.png" width="800">
</p>

<h1 align="center">Laserdisc Games FPGA Core</h1>

<p align="center">
  Arcade hardware implementation for MiSTer FPGA
</p>

---

## Overview

FPGA implementation of **Dragon's Lair (1983)** and **Space Ace (1983)**, originally developed and released by Cinematronics.

This core targets MiSTer FPGA and aims for accurate gameplay behavior, video timing, and sound reproduction.

---

## Core Information

| Field        | Value |
|--------------|--------|
| Core Name    | LaserdiscGames |
| Year         | 1983 |
| Developer    | Cinematronics |
| Genre        | LaserDisc |
| Players      | 1–2 alternating |

---

## Controls

Default MiSTer gamepad mapping:

| Dragon's Lair |
| Input | Action |
|-------|--------|
| D-Pad / Joystick | Move |
| A | Sword |
| B | Not Used |
| X | Not Used |
| Y | Not Used |
| Select | Insert Coin |
| Start | 1 Player Start |
| Right Shoulder | 2 Player Start |
| Left Shoulder | Pause |

| Space Ace |
| Input | Action |
|-------|--------|
| D-Pad / Joystick | Move |
| A | Fire / Energize |
| B | Cadet Level Select |
| X | Captian Level Select |
| Y | Space Ace Level Select |
| Select | Insert Coin |
| Start | 1 Player Start |
| Right Shoulder | 2 Player Start |
| Left Shoulder | Pause |

---

## Features

- Arcade-accurate CPU timing
- LaserDisc Simulated, but not fully accurate
- MiSTer-compatible .mra provided
- Verified ROM definitions with checksums

---

## ROM Requirements

ROM files are **not included**.

To use this arcade core, you must provide legally obtained ROM files.

To simplify setup:

- `.mra` files are provided in the **Releases** section.
- The `.mra` specifies all required ROM files along with checksums.
- The ROM `.zip` filename corresponds to the naming convention used by the MAME project.

For setup instructions and environment configuration, refer to:

MiSTer Arcade ROM guide:  
https://github.com/MiSTer-devel/Main_MiSTer/wiki/Arcade-Roms

---

## Installation

1. Copy the core `.rbf` file to your MiSTer `/_Arcade/cores` folder.
2. Copy the `.mra` file to your MiSTer `/_Arcade` folder.
3. Place the appropriate ROM `.zip` files in your `/games/mame` directory.
4. Place your native Daphne `.m2v` + `.ogg` (+ optional `.dat`) files — or an uncompressed POSIX `.tar` containing `<game>.txt` and multi-file `.m2v`/`.ogg` segments (for Dragon's Lair II) — in `/games/LaserdiscGames`.
5. Launch the core from the MiSTer Arcade menu and mount media via the OSD:
   - **Load Video (.m2v/.tar)** (`SC0`): Single `.m2v` elementary stream, or uncompressed POSIX `.tar` archive with embedded Daphne `.txt` framefile.
   - **Load Audio (.ogg)** (`SC1`): Matching Ogg Vorbis stereo audio track (automatic for `.tar` archives).
   - **Load Index (.dat)** (`SC2`, optional): Pre-built Daphne `.m2v.dat` I-frame index (if omitted, the in-FPGA RISC-V controller automatically runs `mpegscan` on mount).
   - **Disc offset:** a standalone `.m2v` is assumed to start at disc frame 150 for Dragon's Lair and 0 for every other game. If your Daphne framefile (`<game>.txt`) gives a different number, put it in the MRA as bytes 3–4 of `<rom index="1">`, little-endian. For example, `<part>00 03 00 96 00</part>` sets 150 (`0x0096`). A `.tar` reads it from its own framefile.

---

## Native `.m2v` + `.ogg` Architecture

This core decodes standard Daphne `.m2v` (MPEG-2 elementary stream) and `.ogg` (Ogg Vorbis) files **100% inside the FPGA `.rbf` on stock MiSTer Main**, with zero `.dlv` transcoding required:

- **Stripped Hardware MPEG-2 Video Decoder** (`rtl/mpeg2/`): Vendored from `owenb321/MiSTer_DVD` (`mpeg2fpga`), running at `81 MHz` compute / `90 MHz` exclusive DDR3 `ram1` / `27 MHz` pixel output, with a 6-bit hardware **Preroll Skip** controller (`preroll_skip_cnt`) for frame-accurate open-GOP seeks.
- **RV32IMC Soft-Core Controller** (`rtl/rv32/`, `fw/`): Hazard3 RV32IMC (`40 MHz` phase-aligned `/2` of `CLK_CORE`, single-cycle `MUL`/`MULH`) on dedicated DDR3 `ram2` (`0x3100_0000+`, completely isolated from `ram1`), running:
  - Daphne's `mpegscan` + `.dat` loader + open-GOP safeguard (`skipped_I < 2 && s_frames_to_skip < 3`)
  - Integer **Tremor** (`libvorbisidec` + `libogg`) feeding a 4096-word 44.1 kHz stereo hardware PCM ring buffer mixed with the arcade board audio
  - Uncompressed POSIX `.tar` (`ustar`) + Daphne `.txt` multi-file framefile parser (Dragon's Lair II)
  - Hardware `m2v_es_streamer` DMA with Sequence Header replay (`hdr_ram`)
- **All 7 Arcade Boards Enabled**: Dragon's Lair / Space Ace / Thayer's Quest, Cliff Hanger / Goal To Go (TMS9928A overlay), Super Don Quix-ote, Dragon's Lair II (8088 + SDRAM + LDP-1450 text overlay), M.A.C.H. 3 / Cobra Command / Us vs Them, GP World (sprite ROM arbitrated onto `ram2`), and Astron Belt.
- **OSD Video Timing**: `HDMI 480p` (59.94 Hz), `CRT 480i` (15.734 kHz interlaced), `CRT 240p` (15.734 kHz progressive), and `Film 24Hz` (23.976 Hz exact).

### Building from Source

Run `python build_release.py` to rebuild the RV32IMC firmware (`fw/build_fw.py` -> `rtl/rv32/fw_rom.hex`), compile the full 7-board Quartus 17.0 project, verify the two-corner (`100C` / `-40C`) TimeQuest Fmax gate (`sim/check_quartus_gate.py`), and generate the compressed `.rbf` and release zip under `releases/`.

---

## Legal Notice

This project contains **no copyrighted game data**.

Users are responsible for obtaining and using ROM files in accordance with applicable laws.

Do not request ROM files in issues or discussions.

---

## Credits & Third-Party Licenses

- FPGA core development: RodimusFVC
- MPEG-2 FPGA decoder & `mem_shim_burst`: `owenb321/MiSTer_DVD` / `mpeg2fpga` (BSD license, see `rtl/LICENSE-MPEG2`)
- Hazard3 RV32IMC soft-core: Luke Wren (Apache-2.0 license, see `rtl/rv32/hazard3/LICENSE`)
- Tremor (`libvorbisidec`) & `libogg`: Xiph.Org Foundation (BSD license, see `fw/tremor/COPYING`, `fw/ogg/COPYING`)
- Original arcade games © Cinematronics / respective rights holders

---

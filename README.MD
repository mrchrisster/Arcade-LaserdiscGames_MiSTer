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

### Quick setup

1. Copy the core `.rbf` to `/_Arcade/cores` and the `.mra` files to `/_Arcade`.
2. Put the ROM `.zip` files in `/games/mame` (see the table below).
3. Copy each Daphne game, as you have it, into `/games/LaserdiscGames/`: either its folder (any folder name) or the `.zip` it came in. The script unpacks zips itself.
4. Copy [`releases/scripts/laserdisc_setup.sh`](releases/scripts/laserdisc_setup.sh) to `/Scripts` and run **laserdisc_setup** from the MiSTer **Scripts** menu.
5. Play from **Arcade → _Laserdisc Games**.

The script:

- finds each game folder or `.zip` and works out which game it is;
- checks the video will play on the core;
- packs the folder into one `.tar` next to it (the core reads one file per game; see below why);
- writes a ready-to-play launcher to `/_Arcade/_Laserdisc Games/`.

Run it again whenever you add a game: games that are already packed are skipped. A `.tar` you made yourself can go straight into `/games/LaserdiscGames/` and gets a launcher too.

Packing copies the game once, so you need free space for one extra copy (for a `.zip`, room for the unpacked files as well while it works; those are removed afterwards). On the MiSTer it takes about 4 minutes per GB (measured: a 1.1 GB game took 3 min 42 s), or run it on a PC (Linux or macOS with Python 3) against the SD card:

```bash
bash laserdisc_setup.sh --sd /Volumes/MiSTer_Data
```

Options:

| Option | What it does |
|--------|--------------|
| `--dry-run` | Check and report only; nothing is written. |
| `--delete-source` | Delete each game folder (or `.zip`) after its `.tar` is packed and verified. You can also set `DELETE_SOURCE=yes` at the top of the script. |
| `--no-quick-boot` | Keep the original ~30 s start-up wait. |
| `--games DIR` | Scan this folder instead of `games/LaserdiscGames` and `games/Laser`. |

**Quick boot:** Dragon's Lair and Space Ace normally spend about 30 seconds starting up before the attract mode plays. The launchers the script writes shorten two waits in the game's own start-up code, so the attract starts after about 5 seconds. The change is applied as the ROM loads: your ROM files are never modified. It is only applied when your ROM is the exact version the launcher expects.

### What files you need

For each game you need **the ROM zip(s)** and **a Daphne video set**.

| Game | ROM zips in `/games/mame` | Tested with the setup script |
|------|---------------------------|------------------------------|
| Dragon's Lair | `dlair.zip`, `ldv1000.zip` | yes |
| Space Ace | `spaceace.zip`, `ldv1000.zip` | yes |
| Dragon's Lair II - Time Warp | `dlair2.zip` | yes |
| Thayer's Quest | `thayers.zip`, `ldv1000.zip` | packs and loads; gameplay not yet checked |
| Cliff Hanger | `cliffhgr.zip` | not yet |
| Super Don Quix-ote | `superdq.zip`, `ldv1000.zip` | not yet |

`ldv1000.zip` is the Pioneer LD-V1000 player's own firmware. Without it the core uses a built-in model of the player; the quick-boot timings above were measured with it.

A Daphne video set is the folder you use with Daphne or Hypseus:

- **A framefile** (`.txt`). It lists each clip and the disc frame it starts at, for example `151  dl-slates.m2v`. It must be inside the game folder. Some sets ship it separately in Daphne's framefile folder (for example `lair_HD_FRAMEFILE.txt` or `ace_hd.txt`); copy it in.
- **The video clips** (`.m2v`), every one the framefile lists. One big file or hundreds of clips both work.
- **The audio** (`.ogg`), one per clip, same name as the clip (`dls00.vob.m2v` → `dls00.vob.ogg`). A clip without one plays silent; that is normal for the title slates.
- **The index** (`.dat`, optional), as Daphne writes it (`dls00.vob.dat`). Without it the core scans the clip when it loads it, which is slower.

The video must be standard definition: MPEG-2, at most 720×576, at NTSC rates (23.976 or 29.97 fps). The common "HD" Daphne sets at 720×480 work. 1440×1080 or 1920×1080 sets do not; the script tells you and skips them. A packed game must be under 4 GB.

### Why a `.tar`?

A MiSTer core only sees the files the MiSTer hands it through its file slots, and a launcher can name one file per slot. A set like Dragon's Lair HD has 195 clips with three files each, so the script stores them all in one uncompressed `.tar`. The core reads the framefile inside it and jumps straight to each clip; nothing is compressed or converted.

### Manual setup

You can still mount media by hand. Launch the core from the MiSTer Arcade menu and use the OSD:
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

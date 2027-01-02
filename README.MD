<p align="center">
  <img src="Useful Information/DragonsLair.png" width="49%">
  <img src="Useful Information/SpaceAce.png" width="49%">
</p>

<h1 align="center">Laserdisc Games FPGA Core</h1>

<p align="center">
  Laserdisc arcade games on MiSTer FPGA: Dragon's Lair, Space Ace, Dragon's Lair II, Thayer's Quest, Cliff Hanger, Super Don Quix-ote, GP World, Road Blaster, Bega's Battle, Badlands, Esh's Aurunmilla, M.A.C.H. 3, Astron Belt, Galaxy Ranger, Interstellar, Inter Stellar: Zangus, Us vs Them and Cobra Command.
</p>

<p align="center">
  <b>Setup takes minutes. Copy your Daphne games onto the SD card, run one script, and play.</b>
</p>

> [!WARNING]
> **720p, 1080p and other HD video is not supported.** The core decodes standard-definition MPEG-2: **720×576 at most**, which is DVD resolution (for example 720×480 for NTSC). That is *not* "720p": a 1280×720 file is over the decoder's limit. Many Daphne "HD" sets are really 720×480 and work fine (Dragon's Lair HD and Space Ace HD in 720×480 are tested). 1440×1080 and 1920×1080 sets do not work. The setup script checks every game and tells you if a set is too big. Look for a 720×480 or 640×480 version of the game, or shrink an HD set on a PC with the [HD converter](#converting-hd-sets).

---

## Install

**[⬇ Download the latest release](https://github.com/mrchrisster/Arcade-LaserdiscGames_MiSTer/releases/latest)** (the `.zip` file). You also need your own game ROMs and Daphne video sets; they are not included.

**1. Unpack the zip and copy everything in it to the top of the MiSTer's SD card**, so that `_Arcade`, `Scripts` and `games` merge with the folders of the same name already there.

**2. Add your games.**

| Copy | To |
|---|---|
| your ROM `.zip` files, still zipped ([which ones](#what-you-need)) | `games/mame` |
| each Daphne video set, as a folder or `.zip` | `games/LaserdiscGames` |

**3. Run the setup script.** On the MiSTer, open **Scripts** and start **laserdisc_setup**. It prepares each game and tells you if a file is missing. Allow about 4 minutes per GB, or [run it on a computer](#on-a-windows-or-mac-computer), which is much faster.

**4. Play.** Go to **Arcade → _Laserdisc Games** and pick a game. **Select** inserts a coin, **Start** begins.

> [!CAUTION]
> **On a Mac**, don't drag the folders onto the card and choose *Replace*: Finder would delete what is already in them. Unpack the zip, then run this in Terminal (use your file and card names); it merges the folders: `ditto ~/Downloads/LaserdiscGames_20261227c /Volumes/MiSTer_Data`

### Later

- **Add a game:** repeat steps 2 and 3. Games already set up are skipped.
- **Update:** unpack the new zip over the old files and run the script again. Your games and high scores are kept.
- **Goal To Go and the light gun games** (Mad Dog McCree and others): also copy their `.mra` from the zip's **Launchers in progress** folder to `_Arcade` before step 3. The light gun games are described under [Singe games](#singe-games-american-laser-games).
- **A game is skipped or a file is missing:** see [If the script skips a game](#if-the-script-skips-a-game) and [Missing files](#missing-files).
- **Picture:** **Video Timing** on the OSD Video page is `Auto`. If a CRT is set up in `MiSTer.ini` (`composite_sync=1`, `ypbpr`, `vga_sog=1` or `direct_video=1`), the core starts in `CRT 480i`, otherwise in `HDMI 480p`. With `forced_scandoubler=1` or `vga_scaler=1` it is `HDMI 480p`. If your 15 kHz CRT shows no stable picture, choose `CRT 480i` there and then "Save settings".
- **A game started from the main Arcade list has no picture:** start it from **_Laserdisc Games** instead.

### What the script does for you

```
Laserdisc Games setup
=====================
Scanning: /media/fat/games/LaserdiscGames

Thayer's Quest.zip  (zip)
    1 clips, 709.5 MB; unpacked

Thayer's Quest/  ->  Thayer's Quest
    1 clips, 709.5 MB
    packing Thayer's Quest.tar ...
    launcher: _Arcade/_Laserdisc Games/Thayer's Quest (1984).mra (quick boot off)

lair_HD/  ->  Dragon's Lair
    195 clips, 1.0 GB
    note: 1 clip(s) have no .ogg audio and play silent (normal for the title slates)
    packing lair_HD.tar ...
    launcher: _Arcade/_Laserdisc Games/Dragon's Lair (1983).mra (quick boot off)
```

- **Keeps your launcher names.** New launchers are named with the release year. If you rename one, or move it to a folder starting with `_` inside `_Laserdisc Games`, the script updates it there. Rename its `/config/nvram/<launcher name>.nvm` too, or the game starts with an empty high-score table.
- **Recognises your games** from the folder name, the framefile and the clip names. Folders or `.zip` files both work.
- **Checks before it copies.** If a set will not play, for example a 1080p encode, it says so and why, instead of leaving you with a black screen.
- **Packs each game** into one self-contained uncompressed `.tar` ([why](#why-a-tar)) containing the video, audio, index, ROMs, board config, and default DIP switches. Nothing is converted or re-encoded.
- **Writes ROM-less launchers** into `/_Arcade/_Laserdisc Games/`, built from the official `.mra` files you installed — once packed, the `.tar` runs with no files needed in `/games/mame`. You can also launch `LaserdiscGames.rbf` directly and pick any self-contained `.tar` from the OSD (**Load Game (.tar)**) or switch games live without reloading the core.
- **Leaves everything else alone.** Your ROMs, your Daphne folders and the core are never modified.

### Good to know

- **Free space:** packing makes one extra copy of each game. For a `.zip`, the unpacked files need room too while it works; they are removed afterwards. Use `--delete-source` to get the originals' space back.
- **Speed:** on the MiSTer, about 4 minutes per GB (a 1.1 GB game took 3 min 42 s), and more for a video that comes without a `.dat` index, because the script makes one. A PC is much faster.
- **Packing a game again:** delete its `.tar` and run the script.

### On a Windows or Mac computer

1. Install [Python](https://www.python.org/downloads/) 3.7 or newer. On Windows, tick **Add python.exe to PATH** in its installer. Nothing else is required.
2. Only for HD video: install [ffmpeg](https://ffmpeg.org/download.html), or put `ffmpeg.exe` next to the script.
3. Connect the MiSTer's SD card or USB drive to the computer.
4. In the `Scripts` folder on the card (or in the unpacked zip), double-click `laserdisc_setup.py` (Windows), or open a terminal there:

```bash
python laserdisc_setup.py                                # finds the drive with the _Arcade folder, or asks for it
python laserdisc_setup.py --sd E:\                       # Windows: name the drive yourself
python laserdisc_setup.py --sd \\MiSTer\sdcard           # over the network
python3 laserdisc_setup.py --sd /Volumes/MiSTer_Data     # Mac
```

It is the same program as on the MiSTer, with the same options:

| Option | What it does |
|--------|--------------|
| `--dry-run` | Check everything and report; write nothing. |
| `--delete-source` | After a game is packed and verified, delete its folder (or `.zip`). Also settable as `DELETE_SOURCE=yes` at the top of the script. |
| `--quick-boot` | Short start-up for cores before 2027. Newer cores have it in the OSD instead ([Quick Start](#quick-start)). |
| `--games DIR` | Scan this folder instead of `games/LaserdiscGames` and `games/Laser`. |

A `.tar` you made yourself can go straight into `/games/LaserdiscGames/` and gets a launcher too.

---

## Games

| Game | Year | Maker | Status |
|------|------|-------|--------|
| Dragon's Lair | 1983 | Cinematronics | tested on hardware |
| Space Ace | 1983 | Cinematronics | tested on hardware |
| Dragon's Lair II: Time Warp | 1991 | Leland | tested on hardware |
| Thayer's Quest | 1984 | RDI Video Systems | works; **needs a keyboard and sound**: the game speaks its prompts (press a key, type your name, answer Yes with F1) while the screen still shows "Insert additional quarters". To start without the name, set **Hacks > Skip Name Entry** in the OSD to On: see [`docs/thayers_quest_name_skip.md`](docs/thayers_quest_name_skip.md) |
| Cliff Hanger | 1983 | Stern | tested on hardware |
| M.A.C.H. 3 | 1983 | Mylstar | original arcade program with its complete sound board (effects, music, speech); new; see [`docs/mach3_sound_board.md`](docs/mach3_sound_board.md) and [`docs/mach3_disc_error.md`](docs/mach3_disc_error.md) |
| Astron Belt | 1983 | Sega | original arcade program with ship, shots and explosions, and its analog sound board rebuilt from the circuit diagram; new; see [`docs/astron_belt_sound_board.md`](docs/astron_belt_sound_board.md) and [`docs/astron_belt_sprites.md`](docs/astron_belt_sprites.md) |
| Galaxy Ranger | 1983 | Sega | original arcade program on Astron Belt's boards; new; one sound effect missing; see [`docs/galaxy_ranger.md`](docs/galaxy_ranger.md) |
| Bega's Battle | 1983 | Data East | original arcade program on Road Blaster's board; new, see [`docs/begas_battle.md`](docs/begas_battle.md) |
| Interstellar | 1983 | Funai / Gakken | original arcade program with its sound effects; new, see [`docs/interstellar_board.md`](docs/interstellar_board.md) |
| Inter Stellar - Zangus | 1984 | Funai / Gakken | original arcade program with its sound effects; new, see [`docs/interstellar_board.md`](docs/interstellar_board.md#inter-stellar-zangus) |
| Super Don Quix-ote | 1984 | Universal | tested on hardware; short black frames before some scenes |
| GP World | 1984 | Sega | tested on hardware; variable-speed road, analog steering and pedals; race sounds included (Hypseus samples, see below) |
| Road Blaster | 1985 | Data East | original arcade program; new, see [`docs/road_blaster_board.md`](docs/road_blaster_board.md) |
| Badlands | 1984 | Konami | original arcade program; has its own core, `LaserdiscGames2`, from 2027 on ([why](docs/badlands_core.md)). The remake runs in the main core |
| Esh's Aurunmilla | 1984 | Funai / Gakken | original arcade program; new, see [`docs/eshs_aurunmilla_board.md`](docs/eshs_aurunmilla_board.md) |
| Us vs Them | 1984 | Mylstar | original arcade program with its complete sound board; new; see [`docs/mach3_sound_board.md`](docs/mach3_sound_board.md) |
| Cobra Command | 1984 | Data East | original arcade program (M.A.C.H. 3 hardware version) with its sound board; new, later missions untested; OSD option to swap up and down; see [`docs/cobra_command_8088_divide.md`](docs/cobra_command_8088_divide.md) |

Not finished yet; its launcher is in the release zip's **Launchers in progress** folder:

- **Goal To Go** (Stern, 1983): from 20261223d on the board gets past "waiting for disc", which stopped it before. It starts and plays on hardware; a completed play is not confirmed there yet. On-screen move hints are on by default (OSD, **DIP Switches**: Action/Stick Hints and Should Have Hint); [how to play](docs/goal_to_go.md#how-to-play). ROMs: `goaltogo.zip` in `/games/mame`. A disc has two sides; if yours is side 2, set **Disc Side** in the OSD. See [`docs/goal_to_go.md`](docs/goal_to_go.md).

### High scores

High scores survive switching off in Cliff Hanger, Super Don Quix-ote, GP World, Road Blaster, Bega's Battle, Badlands, Esh's Aurunmilla and Cobra Command, also where the original cabinet forgot them. **After entering your name, open and close the OSD once** (F12 or the menu button): that is when MiSTer writes the file, `/config/nvram/<launcher name>.nvm`. Delete that file to get the original table back. To play without changing the saved scores, set **Autosave Scores** in the OSD to Off.

This needs the current launchers, which have an `<nvram>` line: after updating the core, copy the new `.mra` files and run `laserdisc_setup.sh` again. Dragon's Lair, Dragon's Lair II, Space Ace and Thayer's Quest have no score table. How it works: [`docs/high_scores.md`](docs/high_scores.md).

### GP World

GP World plays on the core: it boots, takes coins and races, and its launcher is in [`releases/`](releases). The road follows the car's speed, and the core always runs it on its built-in LD-V1000 model (the launcher sets this).

**Sound.** The cabinet made its race sounds with an analog sound board that no emulator reproduces. Like [Hypseus](https://github.com/DirtBagXon/hypseus-singe), the core plays samples on the same game events instead: the engine (a different note in LO and HI gear), the start roar, tires, crashes and bumps, the countdown and start signal, coins and the gear shift. The samples ship with the core as [`releases/gpworld/gpwsound.bin`](releases/gpworld), so no Hypseus install is needed:

1. Copy `gpwsound.bin` to `games/LaserdiscGames` on the SD card (or next to `laserdisc_setup.sh`).
2. Run `laserdisc_setup.sh`. It adds `gpwsound.bin` to GP World's `.tar`, also to one packed earlier, and says `added gpwsound.bin`.

The samples follow the OSD board-sound volume and speaker settings. The disc's own audio still plays, but the player mutes it whenever the disc is not running at exactly 1x, so at racing speed you mostly hear the samples.

The samples are Hypseus Singe's, by DirtBagXon, under the GPL-3 (see [`NOTICE.txt`](releases/gpworld/NOTICE.txt)). Hypseus describes them as non-authentic: they are not recordings of the cabinet. `dl_credit`, `dl2_bad` and `gr_alarm4` come from the Daphne/Hypseus sound set used for other games, and their original source is unclear.

*Rebuilding it yourself:* if the ten `.wav` files (`gp_engine1.wav`, `gp_engine2.wav`, `gp_crash.wav`, `gp_count.wav`, `gp_signal.wav`, `gp_tires.wav`, `gp_roar.wav`, `dl_credit.wav`, `dl2_bad.wav`, `gr_alarm4.wav`) are in `games/LaserdiscGames/sound` or the GP World game folder, the script builds `gpwsound.bin` from them instead of using the bundled one.

**Controls.** Steer with the D-pad or the left stick (the stick turns harder the further you push it; if it feels too twitchy, set **Hacks > Steering** in the OSD to Soft or Softer, which widen the dead zone and save full lock for a stick pushed all the way; the D-pad is not affected). A is gas and B is brake, or use the right stick: up for gas, down for brake, both proportional. X shifts between LO and HI gear (shown at the bottom left).

### Cobra Command

The original program steers like an aircraft: pull down to go up. To make down go down, set **Hacks > Up/Down** in the OSD to Swapped. It only affects Cobra Command.

**Some targets can only be destroyed with a missile.** The first is the car on the cliff in mission 2: the gun would need 240 hits, and it shoots back in under a second. Put the sight inside the target box, then press Missile once. Missiles do not steer themselves, and only one can fly at a time, so firing too early usually costs the life.

**Singe games (American Laser Games), in progress:** Mad Dog McCree, Mad Dog II, Crime Patrol, Crime Patrol 2: Drug Wars, The Last Bounty Hunter, Space Pirates and Who Shot Johnny Rock? run from their Daphne Singe sets. See [Singe games](#singe-games-american-laser-games) for setup, controls and status.

---

## Singe games (American Laser Games)

The American Laser Games titles run from their **Daphne Singe** versions. These games have no arcade ROM: in Daphne, a Lua script ("Singe") drives the disc and draws the crosshair, score and text over the video. On MiSTer the core does the same. Its RISC-V processor runs the game's own scripts, plays the video and audio from the disc, draws the overlay on top and mixes the gunshots and other sound effects.

| Game | Folder name in Daphne Singe | Status |
|------|-----------------------------|--------|
| Mad Dog McCree | `maddog` | plays: tutorial, options menu, levels, high scores |
| Who Shot Johnny Rock? | `johnnyrock` | plays: a first session on hardware went well; not played through yet |
| Mad Dog II: The Lost Gold | `maddog2` | not tested yet |
| Crime Patrol | `crimepatrol` | not tested yet |
| Crime Patrol 2: Drug Wars | `drugwars` | not tested yet |
| The Last Bounty Hunter | `lastbountyhunter` | not tested yet |
| Space Pirates | `spacepirates` | not tested yet |

The launchers for these games are in the release zip's **Launchers in progress** folder until each one has been played through.

### What you need

- **The Daphne Singe game folders**, for example from the "ALG Collection for SINGE". Each game is one folder (`maddog`, `johnnyrock`, ...) holding:
  - its `.singe` scripts;
  - its pictures (`.png`), font (`.ttf`) and sound effects (`.wav`);
  - a `cdrom` folder with the video (`.m2v`), audio (`.ogg`) and index (`.dat`) for every clip.
- **No ROM zips.** The launcher carries everything the core needs besides the game folder.
- **The release zip**, unpacked onto the card ([Install](#install), step 1). `singe_engine.bin` in `Scripts` is the program the core runs; the setup script packs it into each game's `.tar`.

### Setup

| | Step |
|---|------|
| **1** | **Core and scripts.** Unpack the [release zip](https://github.com/mrchrisster/Arcade-LaserdiscGames_MiSTer/releases/latest) onto the SD card. |
| **2** | **Launchers.** Copy the `.mra` of each Singe game you have from the zip's **Launchers in progress** folder to `/_Arcade`. The script needs it to recognise the game. |
| **3** | **Your games.** Copy each game folder (for example `maddog`) from Daphne's `singe/ALG/` into `/games/LaserdiscGames/` on the SD card or USB drive. |
| **4** | **Run the script.** On the MiSTer, open **Scripts** and run **laserdisc_setup**. For a Singe game it converts the scripts, pictures, font and sounds for the core, then packs the game, the converted files and the engine into one `.tar`. About 4 minutes per GB. |
| **5** | **Play.** Start the game from **Arcade → _Laserdisc Games**. |

**Updating the engine.** Unpack the new release zip over the old files and run the script again. It puts the new engine into every Singe game you have packed, also in folders inside `games/LaserdiscGames`.

### Brain Dead 13 and other Hypseus games

The script also prepares games made for [Hypseus Singe](https://github.com/DirtBagXon/hypseus-singe) with the Kimmy framework, such as Brain Dead 13 and the remakes of Badlands, Esh's Aurunmilla and Road Blaster. No launcher file is needed for these.

1. Unpack the `.rar` it came in. The game folder must hold the framefile (for example `BD13.txt`), the scripts (`BD13.zip`, leave it zipped), and the `.m2v` and `.ogg`.
2. Copy that folder into `/games/LaserdiscGames/`.
3. Run the script **on a computer with ffmpeg**: these games come with HD video, which has to be converted to 720×480.

The direction arrows are switched on. To turn them off, open the game's options (Y) and change **Show Moves**.

### Controls

Aim with any of:

- **a mouse;**
- **a MiSTer lightgun** (GunCon 2, Sinden, Wiimote): MiSTer delivers these as the left analog stick, already calibrated;
- **a gamepad**, using the left stick or the D-pad.

| Action | Gamepad | Mouse | Keyboard |
|--------|---------|-------|----------|
| Fire | A | left button | Ctrl |
| Reload | B | right button | Left Shift |
| Options menu | Y | | 9 |
| Insert coin | Select | | 5 |
| 1 Player start | Start | | 1 |
| 2 Player start | Right shoulder | | 2 |
| Pause | Left shoulder | | P |
| Aim | left stick or D-pad | move | arrow keys |

In the options menu (Mad Dog: aim at a line and fire to change it, Reload to leave), **"Reload: On Borders"** lets a lightgun reload by aiming off screen.

**Playing with a real lightgun (GunCon 2, Sinden)? Turn the crosshair off.** Every Singe game has a **Crosshair** setting in its options menu:

1. Press **Y** (or **9** on a keyboard) to open the options menu.
2. Aim at the **Crosshair** line and fire until it reads **"TRIGGER ACTIVATED"** where the crosshair picture was. That is choice 5, the games' own lightgun mode: no crosshair is drawn. Some games, Crime Patrol for example, flash the screen on each shot instead.
3. Press **Reload** to leave the menu, then open and close the OSD once so the setting is saved ([see below](#settings-and-high-scores)).

The other four choices are crosshair styles; keep one of those for a mouse or gamepad.

### Settings and high scores

Each game's option settings and high-score table are kept in `/config/nvram/<launcher name>.nvm`, and loaded again the next time you start the game. MiSTer writes the file when you **open the OSD** (F12 or the menu button), not the moment the game saves. After changing options or setting a high score, open and close the OSD once.

---

## What you need

For each game: **the ROM zip(s)** and **a Daphne video set**.

| Game | ROM zips in `/games/mame` |
|------|---------------------------|
| Dragon's Lair | `dlair.zip`, `ldv1000.zip` |
| Space Ace | `spaceace.zip`, `ldv1000.zip` |
| Dragon's Lair II | `dlair2.zip` |
| Thayer's Quest | `thayers.zip`, `ldv1000.zip` |
| Cliff Hanger | `cliffhgr.zip` |
| Super Don Quix-ote | `superdq.zip`, `ldv1000.zip` |
| Road Blaster | `rblaster.zip` (MAME) or `roadblaster.zip` (Daphne) |
| Bega's Battle | `begas.zip` (MAME) or `bega.zip` (Daphne). The sound program `an06` is missing from some copies |
| Badlands | `konblands.zip` (or Daphne's `badlands.zip`), `ldv1000.zip`. MAME's own `badlands.zip` is a different game, Atari's 1989 racer |
| Esh's Aurunmilla | `esh.zip`, `ldv1000.zip` |
| Interstellar | `istellar.zip` (MAME) or `interstellar.zip` (Daphne) |
| Inter Stellar - Zangus | `istellar2.zip` |
| M.A.C.H. 3 | `mach3.zip`, and `m3target.bin` ([why](#missing-files)) |
| Astron Belt | `astron.zip`, `ldv1000.zip` |
| Galaxy Ranger | `galaxyrp.zip` or `galaxyp.zip`, `ldv1000.zip` |
| GP World | `gpworld.zip`, `ldv1000.zip` |
| Us vs Them | `usvsthem.zip` |
| Cobra Command | `cobra.zip` (MAME merged set, it must include the M.A.C.H. 3 version's `bh..` files) |

ROM files are **not included**. The `.mra` files list every ROM and its checksum, and the zip names follow MAME naming (see the [MiSTer Arcade ROM guide](https://github.com/MiSTer-devel/Main_MiSTer/wiki/Arcade-Roms)). `ldv1000.zip` is the Pioneer LD-V1000 player's own firmware; without it the core uses a built-in model of the player. GP World always uses the built-in model: at boot it sends the player a command the real firmware never takes, and would stop before its coin check. Its launcher says so (`<rom index="1">` byte 2 = `04`), and the setup script writes it into every GP World launcher, so the OSD **LD-V1000 Player** option can stay on Firmware for the other games.

A **Daphne video set** is the folder you already use with Daphne or Hypseus:

- **A framefile** (`.txt`) listing each clip and the disc frame it starts at, for example `151  dl-slates.m2v`. It must be inside the game folder. Some sets ship it separately (for example `lair_HD_FRAMEFILE.txt`, `ace_hd.txt` or `dlcdrom.TXT` in Daphne's `framefile` folder); copy it in.
- **The video clips** (`.m2v`), every one the framefile lists. One big file or hundreds of clips both work.
- **The audio** (`.ogg`), one per clip with the same name (`dls00.vob.m2v` → `dls00.vob.ogg`). A clip without one plays silent; that is normal for the title slates.
- **The index** (`.dat`, optional), as Daphne writes it. Without it the core scans each clip when it loads it, which is slower.

**Video limits.** MPEG-2, **at most 720×576** (not 720p, which is 1280×720 and too big), at NTSC rates (23.976 or 29.97 fps). Sets at 720×480 or 640×480 work, including the common "HD" Daphne sets that are really 720×480. 1280×720, 1440×1080 and 1920×1080 sets do not; the script tells you and skips them. You can shrink such a set to 720×480 on a PC first: see [Converting HD sets](#converting-hd-sets). A packed game must be under 4 GB.

### If the script skips a game

| It says | What to do |
|---------|-----------|
| `video is 1440x1080 ... the core plays up to 720x576` | Too big (720p and 1080p are not supported). Use a standard-definition Daphne set, for example 720×480, or [convert this one on a PC](#converting-hd-sets). |
| `has .m2v files but no Daphne framefile` | Copy the set's framefile `.txt` into the game folder. |
| `clip(s) listed in ... are missing` | The folder is incomplete; copy the missing clips. |
| `could not tell which game this is` | Rename the folder after the game, for example `Space Ace`. |
| `no ... launcher in _Arcade` | Install the core's `.mra` files first (step 1). |
| `not enough free space` | Free some space, or run the script on a PC with `--sd`. |

### Missing files

The script still installs a game when something it needs to play fully is missing, but it lists each such file under the game as `MISSING:` and again at the end:

| It says | What to do |
|---------|-----------|
| `m3target.bin ... was not found` | M.A.C.H. 3 only. The game's target data, which the real board reads from the disc's audio track. Without it the attract mode plays, but after a coin the game stops at the CHECKLIST screen. Copy `m3target.bin` (971,776 bytes, from Daphne's `mach3` ROM set) into the game folder, or put Daphne's `mach3.zip` that contains it in `games/mame`, and run the script again. It adds the file to the game's `.tar`, also to one packed earlier. |
| `gpwsound.bin was not found` | GP World only: the race sound samples. It is in the release zip; copy `gpwsound.bin` into `games/LaserdiscGames` (or next to the script) and run the script again. Without it the race has disc audio only, which the player mutes whenever the disc is not at 1x. |
| `ldv1000.zip was not found` | The disc player's own firmware. The game still runs, with the core's built-in player. To use the real firmware, put `ldv1000.zip` in `games/mame` and run the script again; it adds the file to the game's `.tar`. |
| `ROM zip ... is not in games/mame` | The launcher can't start the game without its ROMs. Put the zip the `.mra` names in `games/mame`. |

### Converting HD sets

Have only a 1280×720, 1440×1080 or 1920×1080 set? The easiest way is to run the [setup script on a computer with ffmpeg](#on-a-windows-or-mac-computer): it converts such a set while packing it. To convert a set by itself, [`convert_hd_set.py`](releases/scripts/convert_hd_set.py) shrinks it to 720×480 so the core can play it. **It runs on your PC (Windows, macOS or Linux), not on the MiSTer.** It keeps every clip's frame rate and exact frame count, so the set's framefile still lines up. It writes a fresh `.dat` index for each converted clip and copies the framefile and `.ogg` audio unchanged. Clips that are already 720×576 or smaller are copied as they are. Your original folder is not changed.

**1. Install Python 3 and ffmpeg** (once):

| PC | Commands |
|----|----------|
| Windows | `winget install Python.Python.3.12` and `winget install Gyan.FFmpeg`, then open a new terminal |
| macOS | `brew install python ffmpeg` |
| Linux (Debian/Ubuntu) | `sudo apt install python3 ffmpeg` |

**2. Download the script** into the folder that holds your game set:

```
curl -LO https://raw.githubusercontent.com/mrchrisster/Arcade-LaserdiscGames_MiSTer/main/releases/scripts/convert_hd_set.py
```

**3. Convert.** Give it the HD game folder and a name for the new folder (on macOS and Linux, type `python3` instead of `python`):

```
python convert_hd_set.py "Dragon's Lair HD" "Dragon's Lair SD"
```

It prints one line per clip; a large set takes a while. If a clip ever comes out with a different frame count, it says so, copies that clip unconverted and ends with an error, so nothing plays out of step.

**4. Copy the new folder** (here `Dragon's Lair SD`) to `games/LaserdiscGames` on the MiSTer's SD card or USB drive, and run the setup script as usual.

Options: `--bitrate` (average video bitrate, default `6M`), `--maxrate` (peak, `8M`), `--size` (`720x480`, at most `720x576`) and `--jobs` (clips encoded at once, `2`).

---

## Controls

Default MiSTer gamepad mapping. **Select** is always Insert Coin.

| Game | A | B | X | Y | Start | Right shoulder | Left shoulder |
|------|---|---|---|---|-------|----------------|---------------|
| Dragon's Lair | Sword | | | | 1 Player Start | 2 Player Start | Pause |
| Space Ace | Fire / Energize | Cadet level | Captain level | Space Ace level | 1 Player Start | 2 Player Start | Pause |
| Dragon's Lair II | Sword | | | Service | 1 Player Start | 2 Player Start | Pause |
| Thayer's Quest | Choice 1 | Choice 2 | Choice 3 | Choice 4 | Items | Drop Item | Pause |
| Cliff Hanger | Hand | Foot | | | 1 Player Start | 2 Player Start | Pause |
| Super Don Quix-ote | Action | | | | 1 Player Start | 2 Player Start | Pause |
| GP World | Gas | Brake | Gear LO/HI | Test | 1 Player Start | 2 Player Start | Pause |
| Road Blaster | Turbo | Brake | | | 1 Player Start | 2 Player Start | Pause |
| Bega's Battle | Fire | Barrier | Teleport | | 1 Player Start | 2 Player Start | Pause |
| Badlands | Shoot | Shoot | | Service | Start | Start, skipping the opening dialogue | Pause |
| Esh's Aurunmilla | Action | Action | | Test menu | 1 Player Start | 2 Player Start | Pause |
| Interstellar | Fire | Button 2 | | Test switch | 1 Player Start | 2 Player Start | Pause |
| Inter Stellar - Zangus | Fire | Button 2 | | Test switch | 1 Player Start | 2 Player Start | Pause |
| Cobra Command | Gun | Missile | | | 1 Player Start | 2 Player Start | Pause |
| M.A.C.H. 3 | Fire | Bomb | | | 1 Player Start | 2 Player Start | Pause |
| Astron Belt | Fire | Continue | | | 1 Player Start | 2 Player Start | Pause |
| Galaxy Ranger | Fire | Continue | | | 1 Player Start | 2 Player Start | Pause |
| Us vs Them | Fire | Missile | Button 3 | | 1 Player Start | 2 Player Start | Pause |

The D-Pad or joystick moves. On a keyboard, Road Blaster uses the arrow keys, Ctrl (turbo), Left Shift (brake), 5 (coin) and 1 (start). Thayer's Quest is played with a **USB keyboard**: the real machine has a full keypad, and the four pad buttons above only cover the numbered choice keys. Keep the sound on: the game asks its questions by voice. After coins, wait for "Press any key to continue", type your name a letter at a time and press Enter, then answer Yes with **F1** (No is **F10**). Keys pressed while it is speaking are ignored.

---

## Quick start

On the real machine, Dragon's Lair and Space Ace wait about 16 seconds in their own program before they start the disc, and about 30 seconds in all before the attract mode plays. The core skips nearly all of that waiting. For a start like the original cabinet, set **Hacks > Quick Start** in the OSD to Off and reset the game; this also works with a film packed with the former "quick boot".

---

## Why a `.tar`?

A MiSTer core only sees the files the MiSTer hands it through its file slots, and a launcher can name one file per slot. A set like Dragon's Lair HD has 195 clips with three files each, so the script stores them all in one uncompressed `.tar`. The core reads the framefile inside it and jumps straight to each clip. Nothing is compressed or converted, so the video is exactly what Daphne would play.

Zips as downloaded are compressed, and a compressed file cannot be jumped around in, so the script unpacks them first.

---

## Manual setup

You do not need the script. Launch the core from the MiSTer Arcade menu and mount media from the OSD:

- **Load Game (.tar)** (`SC0`): an uncompressed POSIX `.tar` with the Daphne framefile as its first `.txt` file, and the video, audio (`.ogg`) and index (`.dat`) of every clip. The disc offset comes from the framefile.

To make a launcher that loads a game on start, add a line like this to an `.mra`:

```xml
<file type="s" index="0" delay="0" root="games" path="LaserdiscGames/Dragons Lair.tar"/>
```

---

## How it works

This core decodes standard Daphne `.m2v` (MPEG-2 elementary stream) and `.ogg` (Ogg Vorbis) files **100% inside the FPGA `.rbf` on stock MiSTer Main**, with zero transcoding:

- **Stripped Hardware MPEG-2 Video Decoder** (`rtl/mpeg2/`): vendored from `owenb321/MiSTer_DVD` (`mpeg2fpga`), running at `81 MHz` compute / `90 MHz` exclusive DDR3 `ram1` / `27 MHz` pixel output, with a 6-bit hardware **Preroll Skip** controller (`preroll_skip_cnt`) for frame-accurate open-GOP seeks.
- **RV32IMC Soft-Core Controller** (`rtl/rv32/`, `fw/`): Hazard3 RV32IMC (`40 MHz` phase-aligned `/2` of `CLK_CORE`, single-cycle `MUL`/`MULH`) on dedicated DDR3 `ram2` (`0x3100_0000+`, completely isolated from `ram1`), running:
  - Daphne's `mpegscan` + `.dat` loader + open-GOP safeguard (`skipped_I < 2 && s_frames_to_skip < 3`)
  - Integer **Tremor** (`libvorbisidec` + `libogg`) feeding a 4096-word 44.1 kHz stereo hardware PCM ring buffer mixed with the arcade board audio
  - Uncompressed POSIX `.tar` (`ustar`) + Daphne `.txt` multi-file framefile parser
  - Hardware `m2v_es_streamer` DMA with Sequence Header replay (`hdr_ram`)
- **All 11 Arcade Boards Enabled**: Dragon's Lair / Space Ace / Thayer's Quest, Cliff Hanger / Goal To Go (TMS9928A overlay), Super Don Quix-ote, Dragon's Lair II (8088 + SDRAM + LDP-1450 text overlay), M.A.C.H. 3 / Cobra Command / Us vs Them, GP World (sprite ROM arbitrated onto `ram2`), Astron Belt, Road Blaster (two 6502, two AY-3-8910, LDP-1000), Badlands (6809, SN76489, LD-V1000; in the second core, `LaserdiscGames2`), Esh's Aurunmilla (Z80, battery RAM, LD-V1000), Interstellar / Zangus (three Z80, two SN76489, LD-V1000). Galaxy Ranger uses Astron Belt's boards, Bega's Battle Road Blaster's.
- **Original first:** every option starts at the behaviour of the cabinet. What an operator could set is under **DIP Switches**; what we added is on a page of its own, **Hacks (not original)**. [Why each default was chosen, and how sure we are](docs/menu_defaults.md).
- **Black during a search**, as the players did; **Hacks > Picture in Search** holds the last picture instead.
- **CRT H offset / CRT V offset** (Video page, `CRT 480i` and `CRT 240p` only): move the picture, as in other arcade cores. + is right and down; down ends at +3.
- **CRT scale** (same page, same modes): shrinks film and game graphics together, 100% to 88%, so that a TV set up for consoles does not cut off the edges. The launcher remembers all three with "Save settings".
- **Monitor Look** and **Composite Effects** (Video page): the picture of the two monitors Dragon's Lair shipped with, Electrohome or Wells-Gardner. Off by default; leave them off on a TV connected over composite ([details](docs/monitor_look.md)).
- **OSD Video Timing**: `Auto` (the default: `CRT 480i` for a CRT set up in `MiSTer.ini`, else `HDMI 480p`), `HDMI 480p` (59.94 Hz), `CRT 480i` (15.734 kHz interlaced) and `CRT 240p` (15.734 kHz progressive).
- **A different game program with a packed film:** a `.tar` normally brings its own program. A launcher whose index 1, third byte has bit 3 set (for example `00 01 0C`) keeps its own ROMs and DIP switches instead, as long as the film is for the same game. Example: [Dragon's Lair (Enhanced v2.1)](releases/_alternatives/_Dragon's%20Lair/) with the Disc Capture film.
- **Disc player:** with `ldv1000.zip` the Pioneer LD-V1000's own program runs on a model of its mechanics, including the time a long jump takes ([details](docs/ldv1000_multi_jump.md)). The other players are simulated without their own program. Not everything is fully accurate.
- **Films made from raw disc captures:** [how it is done](docs/disc_captures.md).

### Building from Source

The CHD core and the Badlands core are built from the same source: [one source, three cores](docs/one_source.md). Run `python build_release.py` to rebuild the RV32IMC firmware (`fw/build_fw.py` -> `rtl/rv32/fw_rom.hex`), compile the Quartus 17.0 project with all boards, verify the two-corner (`100C` / `-40C`) TimeQuest Fmax gate (`sim/check_quartus_gate.py`), and generate the compressed `.rbf` and release zip under `releases/`.

---

## Legal Notice

This project contains **no game ROMs or disc video**. The one sound file it ships, GP World's `gpwsound.bin`, holds Hypseus Singe's GPL-3 samples (see [`NOTICE.txt`](releases/gpworld/NOTICE.txt)).

Users are responsible for obtaining and using ROM files and video in accordance with applicable laws.

Do not request ROM files in issues or discussions.

---

## Credits & Third-Party Licenses

- FPGA core development: RodimusFVC
- MPEG-2 FPGA decoder & `mem_shim_burst`: `owenb321/MiSTer_DVD` / `mpeg2fpga` (BSD license, see `rtl/LICENSE-MPEG2`)
- Hazard3 RV32IMC soft-core: Luke Wren (Apache-2.0 license, see `rtl/rv32/hazard3/LICENSE`)
- Tremor (`libvorbisidec`) & `libogg`: Xiph.Org Foundation (BSD license, see `fw/tremor/COPYING`, `fw/ogg/COPYING`)
- GP World race sound samples: [Hypseus Singe](https://github.com/DirtBagXon/hypseus-singe) by DirtBagXon (GPL-3.0, see `releases/gpworld/NOTICE.txt`)
- Raw laserdisc captures used for development and testing: ArcadeHacker
- Original arcade games © Cinematronics and the other respective rights holders

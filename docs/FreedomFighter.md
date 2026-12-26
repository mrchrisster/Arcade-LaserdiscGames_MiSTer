# Freedom Fighter on the MiSTer

## Set up with the script

**1. Copy the release onto the MiSTer's SD card**, so that `_Arcade` and `Scripts` merge with the folders already there: the core (`_Arcade/cores`), the launcher (`_Arcade`), and `ff_starrider_setup.py`, `ff_starrider_setup.sh` and the folder `ff_starrider_tools` (`Scripts`).

**2. Add your own files.** ROMs and film are not included.

| Copy | To |
|---|---|
| `ffr_conv.zip`, `ffr_player.zip` (the player's `at-6-1_a.bin`) and `starrider.zip` (its PROMs are used too), still zipped | `games/mame` |
| the Daphne video, `ffr.m2v` and `ffr.ogg` | `games/LaserdiscGames/ffr` |

**3. Run the script on a computer** with the card in it (or over the network). It needs [Python](https://www.python.org/downloads/) 3.7 or newer and [ffmpeg](https://ffmpeg.org/download.html) 5.1 or newer.

    python ff_starrider_setup.py                        looks for the card, or asks for it
    python ff_starrider_setup.py --sd E:\               name it yourself, also \\MiSTer\sdcard or /Volumes/MiSTer_Data

It checks the ROMs, converts the film, packs both into `games/FreedomFighter/Freedom Fighter (1987).tar` and puts the launcher into **Arcade > _Laserdisc Games**. Running it again does only what is new. `--dry-run` only checks. If the film is somewhere else, name its folder with `--games DIR`.

The MiSTer itself is too slow to convert the film. From its Scripts menu the script can only pack a film that is already converted (`FreedomFighter.ffd`).

If the game starts but the screen stays black, pick the `.tar` by hand with "Load Game (.tar)" in the menu (F12).

## Controls

| | Mouse | Pad | Keyboard |
|---|---|---|---|
| Aim | move | left stick or d-pad | arrows |
| Fire, start | left button | A | Ctrl |
| Slow motion | right button | B | Alt |
| Turbo | - | X | Space |
| Coin | - | Select | 5 |
| Coin 2 | - | Start | 6 |

There is no start button. Insert a coin, then fire starts the game and picks the level.

**Slow motion** is part of the original game. Hold the button and the film runs at half speed while targets are on screen, until your 8 seconds per game are used up. A red number at the top left counts them down.

Target practice is short by design: one of three rounds of 10 to 12 seconds, picked at random. The film shows most window targets for only 0.6 seconds. The disc never stops there.

## Menu (F12)

- Aiming: mouse speed, swap left/right or up/down.
- Video: "Deinterlacing" only affects HDMI: Weave shows both fields together, Bob one at a time. "Scandoubler Fx: None" gives a CRT the original 480i.
- Video: "Zoomed Scenes" sets how far the 2x zoom of the steering scenes reaches. "Full Height" shows them whole, as a video of the real cabinet does. "Star Rider Board" stops at line 180, as on the unmodified board, and cuts the picture in two.
- Audio: "Original" plays the disc at twice and the game at half its file level (BLOCKERS B-07). The film is mono on two tracks; as in the real player, the track that is on comes from both speakers.
- Operator Menu: the game's own setup: slow motion (when, how slow, how long), target size, lives, coins, arcade or demo. Settings are saved when you open the menu.

Factory settings: slow motion only while targets are up, at half speed, 8 seconds; targets twice normal size; 6 lives; 1 coin; arcade. These are the easiest answers. In demo mode the game gives 127 lives, whatever number you choose. Settings saved before 2026-12-25 hold wrong values (no slow motion, 2 lives, 2 coins). Set them once in the Operator Menu.
- Show Read-Ahead: a bar at the bottom. Green = frames loaded ahead, red = a picture came too late, yellow = the decoder was late, blue = no disc file.

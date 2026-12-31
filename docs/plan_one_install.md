# Plan: one way to install the laserdisc games

Draft, 2026-12-31. Nothing here has been built or changed yet.

## Goal

A user should only need to know which files they have, not which core or format plays them.

- **Daphne files (MPEG-2)** are the standard: small, and good enough for most people.
- **MAME CHD files** are the option for full quality.

**First priority: Super Attract Mode (SAM) plays whatever laserdisc games the user has**, on every core, including the original DLV core. This comes before the rest and does not wait for it.

## SAM

SAM plays every launcher in `_Arcade/_Laserdisc Games` and its subfolders, whichever core it runs. It does not check for the film; setting the games up is the user's part.

Before, SAM dropped every launcher that did not run the MPEG-2 core with a `.tar` it could find. The change is on `main` and `test` of the SAM project (2026-12-31), tested on the office MiSTer with one MPEG-2 and one CHD game; not yet released to update_all users. It also lets SAM recognise `MiSTer_LD`, the program that runs CHD games; without that, SAM would take a started CHD game for a failed one.

DLV: the user puts the launchers into the same folder. MiSTer starts the newest core of a name, and the DLV and MPEG-2 cores are both called `LaserdiscGames`, so only one of the two can be installed.

## Today

| | MPEG-2 games | CHD games | Freedom Fighter, Star Rider, Firefox |
|---|---|---|---|
| Download | release `v20261228` | separate release `v20261229-chd` | no release of their own; in the `laserdisc-arcade` branch |
| Setup | `laserdisc_setup` | `install_mister_ld` | `ff_starrider_setup` (not Firefox) |
| Film folder | `games/LaserdiscGames`, `games/Laser` | the program searches 11 folders | the same, plus one folder per game |
| Launcher name | `Badlands (1984)` | `CHD Badlands (1984)` | `Freedom Fighter` |
| Special needs | none | changes `MiSTer.ini` to use its own main program | a computer to convert the film |

## What the user will do

1. Unpack **one download** onto the card.
2. Copy ROM zips to `games/mame`.
3. Copy films, Daphne sets or `.chd`, to `games/LaserdiscGames`.
4. Run **`laserdisc_setup`**, on the MiSTer or on a computer.
5. Play from **Arcade > _Laserdisc Games**.

## Rules

**Folder.** Everything goes in `games/LaserdiscGames`. The other folders keep working for people who already use them, but the instructions no longer mention them.

**Launchers.** One per game you own, always `Title (Year)`.

| Films found | Launchers |
|---|---|
| Daphne only | `Badlands (1984)` |
| CHD only | `Badlands (1984)` |
| Both | `Badlands (1984)` for Daphne, `Badlands (1984) (CHD)` for the disc image |

A launcher the user has renamed or moved is updated where it is, as now.

**Setup script.** One program that:
- recognises Daphne sets, `.tar` and `.chd` by content or name
- packs Daphne sets, as now
- offers to install the CHD main program only if it finds a `.chd`. That step edits `MiSTer.ini`, so it asks first, keeps a backup and can be undone
- converts Freedom Fighter from its Daphne files. On the MiSTer it says that this game needs a computer, and carries on with the rest
- ends with one list: ready, skipped, and what is missing

**README.** One install section and one table: "You have / Put it here / You get". Formats move to a technical page.

## Formats

| Format | Decision |
|---|---|
| Daphne MPEG-2 | standard |
| CHD | option |
| `.tar` | stays, made by the script; not something the user has to choose |
| FFD | stays inside Freedom Fighter, Star Rider and Firefox; not mentioned in the install steps |
| DLV | not offered to new users, but people who have it keep it, and SAM plays it. The packing scripts move to an "old" folder; unused chip code can go |

## Exceptions we can't hide

- Freedom Fighter's film must be converted on a computer.
- Star Rider and Firefox have no Daphne route at the moment: their films are made from the CHD, also on a computer.
- Singe games stay on the MPEG-2 core.

## Steps

Each step can be released by itself.

| Step | Work | Risk |
|---|---|---|
| 0 | **SAM:** play every launcher in the folder. Tested and on SAM `main`; update_all release still to do | low |
| 1 | README: one install page. Move the DLV scripts to "old" | low |
| 2 | Script: find `.chd` files, write their launchers, one naming rule | medium: people who have `CHD ...` launchers must not end up with two, or lose saved scores |
| 3 | Script: the CHD main program, with a question, a backup and undo | medium: edits `MiSTer.ini` |
| 4 | One download with the MPEG-2 and CHD cores | low |
| 5 | Add Freedom Fighter and Star Rider to the script and the download, then Firefox | medium: Freedom Fighter and Star Rider need their separate script merged; Firefox needs a new one |

The cores stay separate, and no chip change is needed. Removing the unused DLV chip code is optional and needs a rebuild to check.

## Tests before each release

- An empty card with Daphne files only, with CHD only, and with both.
- An existing installation: launchers, settings and scores are kept.
- Windows, Mac and the MiSTer itself.
- SAM: an MPEG-2 game, a CHD game, then a normal core.
- A MiSTer without `MiSTer.ini`, and one with the user's own settings in it. Undo restores the original.

## To check first

- How the CHD launchers save scores and settings, and whether a Daphne and a CHD version of a game can share them.
- That MiSTer picks the right core for `LaserdiscGames` when `LaserdiscGamesCHD` is in the same folder.
- With the sessions that work on the CHD and Freedom Fighter cores: who changes which file.

## Decisions for you

1. The name when both versions exist: `Badlands (1984) (CHD)`, as above, or something else.
2. Freedom Fighter, Star Rider and Firefox in the same download (step 5), or kept separate for now.

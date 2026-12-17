# Home MiSTer test findings, 13–15 December 2026

Results of testing on the home MiSTer (cores `LaserdiscGames_20261212` to `_20261215g`,
Singe engines up to `0f37a480`). Each finding is marked:

- **Verified**: seen in a trace dump, a screenshot, a checksum, or reported by the player.
- **Inferred**: a conclusion drawn from that evidence, not checked directly.

Status at the time of writing is in [section 7](#7-open-items).

## 1. Install state on the home MiSTer

All of this is verified (files listed and checksummed on the MiSTer, 15 December).

| Item | Value |
|---|---|
| Default core | `LaserdiscGames_20261215g.rbf` (md5 `012acdfa…`); `<rbf>LaserdiscGames</rbf>` picks the newest |
| Singe engine | `0f37a480b53359c94fdee425e094f7da`, in all six Singe tars and `Scripts/singe_engine.bin` |
| Launchers (`_Arcade/_Laserdisc Games`) | Astron Belt, Cliff Hanger, Crime Patrol, Crime Patrol 2, DL BRD, DL lair_HD, Dragon's Lair Enhanced, DL II, GP World, M.A.C.H. 3, Mad Dog McCree, Mad Dog II, Space Ace, Super Don Quix-ote, Thayer's Quest, Last Bounty Hunter, Us vs Them, Who Shot Johnny Rock? |
| Parked launchers | `games/LaserdiscGames/hold/Cobra Command.mra` (no ROMs); `games/LaserdiscGames/old_launchers/Dragon's Lair (DLV, October core).mra` |
| New disc tars (`games/Laser`) | Astron Belt, GP World, M.A.C.H. 3, Us vs Them (repacked with its `.m2v.dat`), Cobra Command |
| New ROM zips (`games/mame`) | `astron.zip`, `gpworld.zip`, `mach3.zip`, `usvsthem.zip`, `dle11.zip`, built by CRC from the user's sets |

## 2. Per-game results

| Game | Board | Result | Evidence |
|---|---|---|---|
| Dragon's Lair (BRD, lair_HD) | Cinematronics | Plays. Open: green-room glimpse after the rapids death; coin jingle | Player |
| Dragon's Lair Enhanced (`dle11`) | Cinematronics | Attract and play start | Screenshot |
| Dragon's Lair (DLV launcher) | October core | Garbled screen; launcher retired to `old_launchers` | Player, screenshot |
| Space Ace, DL II, Cliff Hanger, SDQ, Thayer's | various | Unchanged from earlier tests | — |
| Astron Belt | Sega | Attract works: text over starfield video | Screenshot |
| M.A.C.H. 3 (15g) | Gottlieb | Full attract: disc video with jet sprites; searches frame 1, then 181, plays | Screenshot, trace |
| Us vs Them (15g) | Gottlieb | Passes DISC INITIALIZATION (SEARCH 1, SEEK 31, play to 510), reaches the MONSTER SCORES page | Screenshot, trace |
| GP World (15f) | Sega | Loads in about 200 s; attract shows disc video and the SEGA 1984 text, then runs off the end of the clip and never searches back. Coin/start do nothing. Car sprites missing | Screenshot, trace |
| GP World (15d, 15e) | Sega | MiSTer main hangs during ROM load; only a reboot recovers | Process state, reboot |
| Cobra Command | Gottlieb | Not testable: no `cobram3` ROMs (the `cobra.zip` on hand is the Data East original) | File check |
| Mad Dog McCree | Singe | Plays through all levels; see section 3 | Player, traces |
| Mad Dog II, Crime Patrol, Crime Patrol 2, Last Bounty Hunter | Singe | Boot and play the first scenes | Screenshots |
| Who Shot Johnny Rock? | Singe | Player: "seemed to work well" | Player |
| Space Pirates | Singe | Not installed: the disc set is missing `z_levelselect.m2v` | File check |

## 3. Mad Dog McCree

### 3.1 Audio lag in the Bank scene (barrel guy)

- **Verified (player):** one voice line in the Bank, the man behind the barrel, lagged the
  video, every time, while later scenes were in sync. The same files played in sync on the
  Daphne side, so it is a core/engine problem, not the source files.
- **Verified (trace):** the script overran its frame budget in that scene, so the engine fell
  behind the disc and audio drifted.
- **Fix 1, core 15d + engine `6691c9ba` (AVLOCK):** keeps audio locked to video.
  Player confirmed "Audio fix works". Pushed to `main` at `726d2c2` (core 20261215d, engine
  `6691c9ba`). Bank underruns about 100.
- **Engine `96f3d33a`:** underruns down to about 40; each catch-up still about 20 ms.
- **Engine `f9f87d60` (profiling build):** about 80% of samples land on `civillianHit`'s line
  (`maddog.singe:510`), but the Lua VM itself was only about 1% of CPU. So the time is spent
  outside the VM, most likely in garbage collection (**inferred**).
- **Engine `0f37a480`:** GC is stopped while the scripts run. After each pass it does at most
  4 ms of incremental steps, plus a full collect if the Lua heap goes over 8 MB. In a 240 s
  host-harness run the heap peaked at 4.4 MB (Mad Dog) and 3.8 MB (Johnny Rock) with no
  errors, so the full collect never ran. Installed, **not yet tested** on a Bank run.

### 3.2 Jump back to the town select mid-scene

- **Verified (player):** in the Bank, the game returned to the town select mid-scene.
- **Cause, verified in the script:** `dip_Undertaker=1` in `maddog.cfg` (the original game's
  default). Any death, including shooting a civilian, returns to the town select. Not a bug.
  The user chose to keep the setting on.

### 3.3 Long black screen before the town select

- **Verified (player, trace):** after clearing a level there are about 10 s of black after
  `MOUNT` / `SEEK 41090`, then the town select appears.
- **Verified (decoded by the Daphne session):** frame 41090 is not black in the source; it
  is `menus.m2v` picture 0, luma 65–87.
- **Inferred:** the core shows black where it should show video. A screenshot during the wait, plus the SGST
  frame/state at that moment, is still needed.

### 3.4 Earlier crashes (resolved)

- Crash after the second bottle in the tutorial, black screen, auto-smashed bottles: traced
  to the frame catch-up loop. Details in
  [seek_black_frame_and_singe_crash.md](seek_black_frame_and_singe_crash.md).
- Engine "went back" log lines on seeks are benign.

## 4. Gottlieb board (M.A.C.H. 3, Us vs Them)

- PR-8210 command bytes seen: `0x3a` SEEK, `0x21` digit 0, `0x31` digit 1, `0x34` PLAY
  (**verified** in traces).
- The status at `0x5807` now matches Daphne, including 60 frames of disc signal loss after
  each search (15g).
- Not yet tested: coin up and actual play.
- Target data is not implemented (**verified** in the core: `Mach3.sv` returns target data
  `0xFF` with target-ready held at 0), so expect gaps once play starts.

## 5. Setup and tooling findings

- **Missing `.dat` index:** without it the firmware scans the disc file byte by byte, far
  too slow to be usable. `releases/scripts/make_dat.py` (on `test`, `f4b75e1`) builds it.
- **Copying tars to the MiSTer:** plain `tar` fails on `chown` (FAT) and leaves macOS `._`
  files. Use `COPYFILE_DISABLE=1` and `tar xof -`, then remove any `._` files.
- **Setup script coverage:** `laserdisc_setup.sh` has no table entries for `astronp`,
  `gpworld`, `mach3`, `usvsthem`, `cobram3`. Local entries exist in a test copy, not pushed.
- **ROM zips:** the new boards need zips built by CRC from MAME sets (and the Daphne
  `astronp`, `dle` folders); names on disk do not match MAME names.
- **Hang detection:** a hung load shows MiSTer main in state R still holding the `.mra`
  open long after `load_core`. Writes to `/dev/MiSTer_cmd` then block, so wrap them in
  `timeout`. Recovery needs a full reboot; SAM starts again on boot.
- **Scripted input:** a uinput virtual keyboard works for coin (`5`), start (`1`).

## 6. SAM (Super Attract Mode)

- A laserdisc-only setup works: `corelist="arcade"`, `arcadepathfilter="_Laserdisc Games"`,
  `mode="normal"`, `rating="no"` (backup: `MiSTer_SAM.ini.before-laserdisc-only`).
- **Verified:** the user later switched SAM back to their own configuration (goat mode, all
  cores). SAM is running with that configuration.
- GP World with a 15d/15e core in rotation hangs the MiSTer (section 2); with 15g as the
  default this no longer applies to loads, but GP World takes about 200 s to load, too
  long for an attract rotation.

## 7. Open items

1. M.A.C.H. 3 or Us vs Them: coin up and play; report what is missing.
2. Mad Dog Bank replay on engine `0f37a480`: underrun and AVLOCK counts, slow-pass lines,
   and the player's view of the barrel guy's sync.
3. Mad Dog town-select black: two screenshots 2 s apart during the wait, plus SGST state.
4. GP World: on hold until the Daphne session ships a new build (end-of-clip search, coin,
   car sprites, load time).
5. Add the five new boards and `make_dat.py` to `laserdisc_setup.sh`.
6. Dragon's Lair: green-room glimpse after the rapids death; coin jingle.
7. Thayer's Quest frame-file offset decision.
8. Space Pirates: needs `z_levelselect.m2v`.
9. Cobra Command: needs the `cobram3` ROM set.
10. Whole-file integrity check of the Singe tars on the MiSTer.

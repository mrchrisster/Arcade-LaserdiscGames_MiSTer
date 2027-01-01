# The Badlands core

`LaserdiscBadlands` plays the original 1984 Badlands (Konami) and nothing else. The main core no longer contains this board: it is the
largest one (1,700 ALMs) and made room for the [monitor look](monitor_look.md). The Badlands remake is a Singe game and stays in the main core.

- Same source as the main core, built with the macro `BADLANDS_CORE`: `quartus_map Arcade-LaserdiscGames --verilog_macro="BADLANDS_CORE=1"`,
  then fit, assemble and rename the `.rbf` to `LaserdiscBadlands_<date>.rbf`.
- Both cores go into `_Arcade/cores`. Films, ROMs and settings stay where they are (`games/LaserdiscGames`).
- The launcher `Badlands.mra` names the new core. An older Badlands launcher with a 2027 main core does not work: run
  `laserdisc_setup.sh` again or replace the launcher.
- The board itself: [badlands_board.md](badlands_board.md).

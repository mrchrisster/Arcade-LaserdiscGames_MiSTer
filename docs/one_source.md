# One source, three cores

Since 2027-01-02 all cores are built from this one source. Before that the CHD core lived on a branch of its own and every fix had to be copied.

| Core | Plays | Project (Quartus 17.0) | Macro |
|---|---|---|---|
| `LaserdiscGames` | Daphne MPEG-2 films (`.tar`) | `Arcade-LaserdiscGames` | |
| `LaserdiscGamesCHD` | MAME CHDs, needs `MiSTer_LD` | `Arcade-LaserdiscGames-CHD` | `CHD_VIDEO` (in the .qsf) |
| `LaserdiscGames2` | the original Badlands, MPEG-2 | `Arcade-LaserdiscGames` | `BADLANDS_CORE` ([how](badlands_core.md)) |

Each project has its own file list: `files.qip` and `files_chd.qip`. A new file that both need goes into both.

What differs between the first two, all in `Arcade-LaserdiscGames.sv` unless noted:

| | MPEG-2 | CHD | Why |
|---|---|---|---|
| Video Timing | `status[58:57]` | `status[59:58]` | both cores are public, moving them would change saved settings |
| Training | `status[60:59]` | `status[57:56]` | the same |
| Monitor Look, Composite Effects | yes | no | part of the MPEG-2 display path |
| Fast Search | no | `status[30]` | |
| Badlands | own core | yes | the MPEG-2 core has no room for its board |
| PAL text scaling (`ovl_line_cdc.sv`) | no | yes | only CHDs can be PAL (Marbella Vice) |
| Black during a search | player squelch, and until the first picture | the CHD reader and the player's firmware | |

The firmware (`fw/`) is the same. MiSTer announces a `.chd` in slot 0 like any film, so `handle_video_mount()` looks for `MComprHD` at its start and leaves it alone.

A test bench that uses `ldp_top` has to connect the CHD inputs (`avld_*`, `ext_field_tick`, `chd_pal_mode`, `fast_search`) to 0, otherwise the player's field clock is undefined.

Timing: the gate (`sim/check_quartus_gate.py`) covers every clock in both corners, HDMI included. First builds: CHD passed with 3 of 3 seeds, MPEG-2 with 2 of 3.

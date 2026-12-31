# Thayer's Quest: Skip Name Entry

The game asks for a name before every game, by voice only, and expects it on a keyboard. With **Skip Name Entry** set to On in the OSD, one key press at "press any key to continue" goes straight to the first scene. Off (the default) is the original behaviour.

## What the program does

Start of a game in `tq_u33.bin` (set 1), main state 1 at 0868:

| Address | Step |
|---|---|
| 176C | name entry: asks, reads the keys, checks for swear words, asks "did I say your name right?"; name length at A64A, text from A64B |
| 0976 | compares the name with the ten saved games (A800, 0200 bytes each) |
| 08C6 | name found: "nice to have you here again"; if lives are left: last score and "do you want to continue your game?" |
| 1711 | name not found: asks for a short name if the name has a space |
| 08B3 | makes a new saved game |

## What the option changes

`rtl/tq_name_skip.sv` changes 24 bytes on their way to the CPU. The ROM stays as it is.

- **178B**: the name entry stores `TRAYDOR` (the hero of the game) and leaves by its normal way out at 17F4. The game speaks this name.
- **08EA**: `JR 091D`, the program's own path for the answer Yes. The question needs the keyboard's Yes and No keys, which no gamepad button has. With the same name every time it would come up on every credit after the time ran out.

So a game whose time ran out goes on with the next coin, as a continue. After the last life the game starts over.

The option is read when the program enters 176C, so it never changes under running code: a change in the OSD counts from the next game.

## Checks

- The real program ran in a Z80 emulator, with the name TRAYDOR typed by hand and with the option on. The new saved game is the same except for two kinds of leftover bytes in the speech text buffer. The first time unit is about 3.5 seconds shorter with the option (the typed start gets part of a name-entry bonus).
- Also run there: time running out and the next coin, free play, and Reset in the middle of a game.
- `sim/run_tq_name_skip_sim.sh`: only these 24 bytes change, only in this game, and only from the next game on.

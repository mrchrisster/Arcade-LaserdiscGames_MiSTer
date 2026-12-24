# Bega's Battle

Bega's Battle (Data East, 1983) runs on Road Blaster's board, `rtl/boards/roadblaster/RoadBlaster.sv` with `bega` = 1 (game id `10`).
See [`road_blaster_board.md`](road_blaster_board.md) for the board itself. The program (Rev. 3) was disassembled; other facts come from
MAME's `deco_ld.cpp` and Daphne's `bega.cpp`.

## What differs from Road Blaster

| | Road Blaster | Bega's Battle |
|---|---|---|
| Main program | 16K at C000 | 48K at 4000 |
| Graphics | one set, 3 x 8K | two sets: an0c, an0b, an0a for plane B (3000), an09, an08, an07 for plane A (2000) |
| Buttons (port 1000) | bit 4 turbo, bit 5 brake | bit 4 teleport, bit 5 barrier, bit 6 fire (the trigger on the stick) |

The rest is the same: sound board, serial link, Sony LDP-1000 commands, sprite lists, drawing order.

The labels of the cabinet's control panel name the buttons; which bit is which follows from the code that draws PK-BARRIER (6932, bit 5)
and TELEPORT (6D99, bit 4).

## What the program does

- After power-on it waits 16 seconds. Attract mode is frames 43901-46343, then 46344-46735 (title and the best scores).
- A coin leads to 46344, the start button to 05365-05567 (introduction), 05130-05363 and the first stage, 06798-07697.
- The film file starts at disc frame 299.

## Switches (port 1002, a bit is 0 when on)

Neither MAME nor Daphne lists them. Read from the program:

| Bits | Use |
|---|---|
| 1-0 | lives: 3, 4, 5 or 6 |
| 2 | continue after game over |
| 4-3 | extra life every 20000, 50000 or 30000; both on: none, and fire repeats while held |
| 5 | adds 4 to the stage's difficulty |
| 6 | another text on the start screen, not looked into |
| 7 | test mode |

## Open

- **Colours.** The program loads one palette into groups 1-3 (with green and skin colour) and another into 4-6 (with blue and grey). As in
  MAME and Daphne, everything is drawn with 4-6, which gives Bega the grey and blue of the film. Whether the board uses 1-3 for some
  sprites, for example the monsters in plane A's graphics, is not known.
- CPU clock and music tick are Road Blaster's guesses.

## Tests

- Picture: `sim/road_blaster_ovl_tb.sv` with `+BEGA`, six pictures against a separate C++ model: no wrong pixel.
- Program: `sim/run_road_blaster_sim.py --bega IDX0.BIN`.
- High scores: `sim/run_score_keeper_sim.py --bg IDX0.BIN`.

# External scoreboard

**Status 2027-01-01: simulated only (`sim/scoreboard_tx_tb.sv`). Not tried with a real scoreboard.**

Dragon's Lair and Space Ace can show score, lives and credits on a real LED scoreboard. The core speaks the language of Hypseus Singe's
`-usbscoreboard`: 19200 baud, 8N1, three bytes for each digit. Switch it on with **Video > External Scoreboard**. It is off by default.

| Hardware | Connection | Script |
|---|---|---|
| [DL-USB Adapter](https://github.com/songofsixpence/DL-USB-Adapter) (That Old Pinball) with an original or replacement scoreboard | USB | `laserdisc_scoreboard.sh` |
| [Homemade Hypseus scoreboard](https://github.com/DirtBagXon/hypseus_scoreboard), Arduino or ESP32 | USB | `laserdisc_scoreboard.sh` |
| The same, homemade | SNAC | none |

## USB

Put `releases/scripts/laserdisc_scoreboard.sh` in `/media/fat/Scripts`, plug the adapter in and run the script once after each start of the MiSTer.
Run it again to stop it. It takes the first `ttyACM` port, else the first `ttyUSB` port; if another device such as a small OLED display uses one of
these, name the port of the scoreboard. The path is core > `/dev/ttyS1` > script > adapter.

## SNAC

The signal is on USER_IO 1, ground on the ground pin. **The port is a 3.3 V port.** Do not connect it directly to a 5 V Arduino: the RX pin of common
boards is pulled to 5 V. Use a level shifter, or a 3.3 V board such as an ESP32. The pin only pulls low and relies on a pull-up, so if the signal is weak add
about 2.2 kOhm to 3.3 V. The board has to read at 19200 baud (the ESP32 sketch uses 115200; change it).

An original scoreboard cannot be connected to SNAC without a board in between: it needs nine signals, the port has seven.

## Messages

`unit, digit, value`. Unit 0: digit 0-5 player 1, 6-11 player 2, 12/13 lives, 14/15 credits; value `0-9 - e h l p` or space in ASCII. Unit 1: Space Ace's skill
lamps, 0 none, 1 ace, 2 cadet, 4 captain. Only changes are sent, and everything again every two seconds, so a display connected later fills up.
In Space Ace the program writes C to digits only to set the lamps; like Hypseus, the core does not send those. Thayer's Quest is not included: the
places of its digits are not proven.

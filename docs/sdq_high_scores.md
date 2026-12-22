# Super Don Quix-ote high scores

Use the Super Don Quix-ote MRA with NVRAM index 4 and the matching core. Finish entering the initials, then open and close the OSD once (F12 or menu). MiSTer Main writes the file in config/nvram when the OSD opens. Check for a 64-byte file before switching off. The game should display the saved entries when launched again. Options, credits, lives, and current game progress are excluded.

## Scope

The supported program is sdq-prog.bin, CRC32 96b931e2. See Useful Information/disassembly/superdq.dasm. Startup clears 4000–47FF at 0220. The call at 079C runs 18E7 to construct the defaults. The RET at 1908 enables the score read path, after the game has finished writing the defaults. The score comparator and insertion routines at 1A9C and 1AAD use 10 rows of 8 bytes. The display code at 1AFF reads six digits (three packed BCD bytes), three initials, and skips the final two bytes per row.

The FPGA mirrors only offsets 0 to 5 per row at 4200–424F. Normal RAM reads remain in effect through initialization. With a valid save, startup writes do not replace the mirror. After initialization each score read comes from the mirror, and writes go to both work RAM and the mirror. The mirror survives a soft reset. All other addresses, including the two extra bytes in each row, retain their ordinary work RAM behavior.

The MRA declares a 64-byte upload at index 4. Bytes 0–59 hold ten six-byte entries. Bytes 60–62 are ASCII SD1. Byte 63 is the payload sum modulo 256. An incomplete, oversized, out-of-order, unrecognized or checksum-failing download falls back to the game's defaults. A 10 ms quiet interval after the last score write precedes publishing a new snapshot and pulsing the save request. The snapshot stays stable throughout an upload. Singe's 4096-byte store and upload request remain separate.

## Simulation from the project root

    iverilog -g2012 -s sdq_hiscore_tb -o scores.vvp rtl/superdon/sdq_hiscore.sv sim/sdq_hiscore_tb.sv
    vvp scores.vvp
    iverilog -g2012 -D__IVERILOG__ -s sdq_save_bus_tb -o bus.vvp rtl/chip_pool_pkg.sv rtl/superdon/sdq_hiscore.sv rtl/superdon/SuperDon.sv sim/ovl_align_tb.sv sim/sdq_save_bus_tb.sv
    vvp bus.vvp
    python sim/run_ovl_align_sim.py

## Hardware validation

Record the original save if one exists. Set a score, enter initials and open and close the OSD. Check the file and compare its first 60 bytes with the displayed leaderboard. Check a soft reset and a full core reload, then power-cycle after a completed save. Confirm a second score shifts existing entries while retaining their initials. Check an existing Singe title still loads its own save. Preserve prior launchers and saves until validation is complete.

/* Engine entry: called by the ROM as entry(const struct singe_rom_api *rom) on the ROM stack. */
    .section .text.entry, "ax"
    .global _engine_entry
_engine_entry:
    mv      s0, a0
    la      t1, _sbss
    la      t2, _ebss
1:  bgeu    t1, t2, 2f
    sw      zero, 0(t1)
    addi    t1, t1, 4
    j       1b
2:  mv      a0, s0
    call    rv32_main
3:  j       3b

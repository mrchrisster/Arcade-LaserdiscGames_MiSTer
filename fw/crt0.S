    .section .text.start, "ax"
    .global _start
_start:
    la      sp, _stack_top

    /* Copy .data from ROM (_etext) to TCM (_sdata.._edata) */
    la      t0, _etext
    la      t1, _sdata
    la      t2, _edata
1:
    bgeu    t1, t2, 2f
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    j       1b

2:
    /* Zero .bss (_sbss.._ebss) */
    la      t1, _sbss
    la      t2, _ebss
3:
    bgeu    t1, t2, 4f
    sw      zero, 0(t1)
    addi    t1, t1, 4
    j       3b

4:
    call    main
5:
    j       5b

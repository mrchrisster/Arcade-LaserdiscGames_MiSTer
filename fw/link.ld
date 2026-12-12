ENTRY(_start)

MEMORY
{
    ROM (rx)  : ORIGIN = 0x00000000, LENGTH = 64K
    TCM (rwx) : ORIGIN = 0x10000000, LENGTH = 8K
}

SECTIONS
{
    .text : {
        *(.text.start)
        *(.text*)
        *(.rodata*)
        *(.srodata*)
        . = ALIGN(4);
        _etext = .;
    } > ROM

    .data : AT(_etext) {
        _sdata = .;
        *(.data*)
        *(.sdata*)
        . = ALIGN(4);
        _edata = .;
    } > TCM

    .bss (NOLOAD) : {
        _sbss = .;
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > TCM

    /* 512 KB stack in DDR3 ram2 (0x2000_0000..0x2007_FFFF), cached by 8 KB D-cache.
     * Prevents Tremor's 4 KB alloca() in mdct_backward() from overflowing 8 KB TCM. */
    _stack_top = 0x20080000;
}

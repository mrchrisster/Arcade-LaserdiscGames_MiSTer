MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 64K
         TCM (rw) : ORIGIN = 0x10000000, LENGTH = 8K
         DDR1 (rwx): ORIGIN = 0x20100000, LENGTH = 8K
         DDR2 (rwx): ORIGIN = 0x20102000, LENGTH = 8K
         DDRD (rw) : ORIGIN = 0x20200000, LENGTH = 64K }
ENTRY(_start)
SECTIONS {
  .text : { *(.init) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(8); } > ROM
  .ddr1 : { __ddr1_vma = .; *(.ddr1) . = ALIGN(8); __ddr1_end = .; } > DDR1 AT > ROM
  __ddr1_lma = LOADADDR(.ddr1);
  .ddr2 : { __ddr2_vma = .; *(.ddr2) . = ALIGN(8); __ddr2_end = .; } > DDR2 AT > ROM
  __ddr2_lma = LOADADDR(.ddr2);
  .bss (NOLOAD) : { *(.sbss*) *(.bss*) *(COMMON) } > TCM
  __stack_top = ORIGIN(TCM) + LENGTH(TCM);
  .ddrdata (NOLOAD) : { *(.ddrdata) } > DDRD
}

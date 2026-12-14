/* engine.bin: loaded by the ROM at 0x20480000 and entered at its first byte. */
ENTRY(_engine_entry)
MEMORY { ENG (rwx) : ORIGIN = 0x20480000, LENGTH = 512K }
SECTIONS {
  .text : { KEEP(*(.text.entry)) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(8); } > ENG
  .data : { *(.data*) *(.sdata*) . = ALIGN(8); } > ENG
  _bin_end = .;
  .bss (NOLOAD) : { _sbss = .; *(.sbss*) *(.bss*) *(COMMON) . = ALIGN(8); _ebss = .; } > ENG
  _end = .;
}

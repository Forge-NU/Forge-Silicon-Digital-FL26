/* link_asic.ld -- memory map of the ASIC build (asic/rtl/serv_btle_asic.v):
 * program and constants in a 4 KB ROM at 0, bss and stack in 256 bytes of RAM at 0x1000.
 * There is no .data section to copy: the firmware keeps its tables const (in ROM). */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  ROM (rx) : ORIGIN = 0x00000000, LENGTH = 0x1000
  RAM (rw) : ORIGIN = 0x00001000, LENGTH = 0x100
}

SECTIONS
{
  .text : {
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.* .srodata .srodata.*)
  } > ROM
  .data : {
    *(.data .data.* .sdata .sdata.*)
  } > RAM
  ASSERT(SIZEOF(.data) == 0, "initialised data needs a copy loop in start.S; make it const")
  .bss (NOLOAD) : {
    . = ALIGN(4);
    __bss_start = .;
    *(.bss .bss.* .sbss .sbss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > RAM
  __stack_top = ORIGIN(RAM) + LENGTH(RAM);
  ASSERT(__bss_end + 160 <= __stack_top, "less than 160 bytes left for the stack")
}

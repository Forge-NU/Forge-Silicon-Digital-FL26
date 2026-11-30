/* link.ld -- 8 KB RAM at 0.  The top 256 bytes hold SERV's registers (serving puts the
 * register file at the end of its RAM), so the stack starts below them. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 0x1F00
}

SECTIONS
{
  .text : {
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.* .srodata .srodata.*)
  } > RAM
  .data : {
    *(.data .data.* .sdata .sdata.*)
  } > RAM
  .bss (NOLOAD) : {
    . = ALIGN(4);
    __bss_start = .;
    *(.bss .bss.* .sbss .sbss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > RAM
  __stack_top = ORIGIN(RAM) + LENGTH(RAM);
  ASSERT(__bss_end + 512 <= __stack_top, "less than 512 bytes left for the stack")
}

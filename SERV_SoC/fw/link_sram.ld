/* link_sram.ld -- memory map of the SRAM ASIC build (asic/rtl/serv_btle_asic_sram.v):
 * everything in the 2 KB OpenRAM SRAM at 0, loaded from SPI flash by spi_boot at reset.
 * The whole image is copied, so .data would work, but the firmware has none. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 0x800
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
  ASSERT(__bss_end + 160 <= __stack_top, "less than 160 bytes left for the stack")
}

# Build the SERV firmware into firmware.hex (loaded into block RAM at synthesis).
# Needs a RISC-V GCC.  The xPack build is riscv-none-elf-; distro builds are often
# riscv64-unknown-elf-.  Either works:  make CROSS=riscv64-unknown-elf-
CROSS   ?= riscv-none-elf-
# Lab machines: make CROSS=/COEnet/Linux/riscv/bin/riscv32-unknown-elf-
CC       = $(CROSS)gcc
OBJCOPY  = $(CROSS)objcopy
SIZE     = $(CROSS)size

CFLAGS  = -march=rv32i_zicsr -mabi=ilp32 -Os -ffreestanding -nostdlib -nostartfiles \
          -fno-builtin -Wall -Wextra -ffunction-sections
LDFLAGS = -T link.ld -Wl,--gc-sections

all: firmware.hex

# ASIC build: program in ROM at 0, RAM at 0x1000 (asic/rtl/serv_btle_asic.v)
asic: ../asic/rtl/fw_rom.v

firmware_asic.elf: start.S main.c soc.h link_asic.ld
	$(CC) $(CFLAGS) -T link_asic.ld -Wl,--gc-sections -o $@ start.S main.c -lgcc
	$(SIZE) $@

firmware_asic.bin: firmware_asic.elf
	$(OBJCOPY) -O binary $< $@

# SRAM ASIC build: whole program in the 2 KB SRAM at 0, loaded from SPI flash at reset.
# firmware_sram.bin goes into the flash at address 0; firmware_sram.hex is for simulation.
sram: firmware_sram.bin firmware_sram.hex

firmware_sram.elf: start.S main.c soc.h link_sram.ld
	$(CC) $(CFLAGS) -T link_sram.ld -Wl,--gc-sections -o $@ start.S main.c -lgcc
	$(SIZE) $@

firmware_sram.bin: firmware_sram.elf
	$(OBJCOPY) -O binary $< $@

firmware_sram.hex: firmware_sram.bin
	python3 makehex.py $< 2048 0 > $@

../asic/rtl/fw_rom.v: firmware_asic.bin makerom.py
	python3 makerom.py $< > $@

firmware.elf: start.S main.c soc.h link.ld
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ start.S main.c -lgcc
	$(SIZE) $@

firmware.bin: firmware.elf
	$(OBJCOPY) -O binary $< $@

firmware.hex: firmware.bin
	python3 makehex.py $< 8192 > $@

clean:
	rm -f firmware.elf firmware.bin firmware.hex firmware_asic.elf firmware_asic.bin firmware_sram.elf firmware_sram.bin firmware_sram.hex

.PHONY: all asic sram clean

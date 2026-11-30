# SERV SoC: SAR ADC → RISC-V → BLE

A SERV RISC-V CPU on the iCE40UP5K that reads the SAR ADC, puts the reading into a BLE
advertisement, and sends it through the AT86RF215 every 100 ms.

```
SAR ADC ──► SERV firmware ──► PDU RAM ──► btle_tx_buf ─► msk_modulator ─► lvds_tx ──► radio I/Q
                 │
                 └──► SPI ──► AT86RF215 (reset, configure, TXPREP / TX commands)
```

The CPU does the radio control that the RP2350 (`SPI Interface/spi_communication`) and the
hardware sequencer (`BTLE Hardware Adaptation/rf215_init.v`) did before. The fast I/Q path
stays in logic. This design is **transmit only**: the receive chain is left out, which
frees all 8 DSP blocks and removes the 64 MHz `lvds_rx` timing failure.

## Folders

| Path | What |
|---|---|
| `rtl/serv_btle_soc.v` | Top level: clock, power-on reset, SERV (`serving`), peripherals, RGB LED |
| `rtl/soc_periph.v` | Address decoder and all peripherals (register map in its header) |
| `rtl/btle_tx_buf.v` | `btle_tx_min` with the packet read from a RAM the CPU writes |
| `fw/` | Firmware (C): radio bring-up ported from `spi_communication/main.c`, ADC, packet loop |
| `sim/` | Testbenches and `run_sim.sh` |
| `fpga/` | `build.sh` (yosys + nextpnr + icepack) and the pin file |
| `asic/` | sky130 chip version: Genus, Innovus, GDS, Pegasus DRC; flip-flop and OpenRAM SRAM variants. See [asic/README.md](asic/README.md) |

Reused in place (not copied): `BTLE Hardware Adaptation/` `spi_master.v`, `sync_cells.v`,
`bb_clkgen.v`, `ddr_io.v`, `msk_modulator.v`, `lvds_tx.v`, `btle_mvp_config.vh`;
`sar_adc_digital/rtl/*.sv`; and the SERV repo, expected next to this repo (`../serv`).

## Register map

| Address | Block | Registers |
|---|---|---|
| `0x4000_0000` | GPIO | +0 OUT (bit0 RF_RSTN, bits 1–3 LED R/G/B), +4 IN (bit0 RF_IRQ) |
| `0x4100_0000` | SPI | +0 DATA (24-bit transaction / last byte read), +4 STAT, +8 ARM |
| `0x4200_0000` | UART | +0 DATA, +4 STAT (115200 8N1) |
| `0x4300_0000` | Timer | +0 microseconds |
| `0x5000_0000` | BTLE | +0 CTRL (stream on), +4 GO, +8 STAT (data done, done), +C LEN, +0x100 PDU bytes |
| `0x6000_0000` | ADC | +0 CTRL (start), +4 CFG (div, strobe_at), +8 RESULT (bit31 = new) |

**SPI ARM.** SERV runs about 0.3–0.4 million instructions per second, too slow to send
"CMD=TXPREP" within the 24 µs of padding after a packet. Firmware therefore arms that SPI
transaction before GO, and the hardware sends it the moment the packet data ends.

**Packet rule.** Firmware must not write the PDU bytes or LEN between GO and DONE.

## Status (2026-11-22)

| Check | Result |
|---|---|
| `sim/tb_periph.v`: SPI to the radio model, ADC, PDU RAM, TX bits, SPI ARM, UART, timer | **PASS**. All 248 transmitted bits match `btle_tx_min` with the same packet; radio back in TXPREP before padding ends |
| `sim/tb_cpu.v`: SERV boots from the SoC's RAM and reaches the peripherals | **PASS** with SERV's prebuilt `hello_uart` program |
| `sim/tb_fw.v`: the real firmware (`fw/firmware.hex`) on the whole SoC, with the radio SPI model and an ideal comparator | **PASS**. UART prints `RF_PN=34`, `radio ready`, `ADC=A5C` per packet; 2 packets 100 ms apart, all 496 bits match `btle_tx_min`; radio back in TXPREP each time; green LED toggles per packet (about 2 minutes to run) |
| UP5K place and route (with the real firmware) | 1557 logic cells (29%), 18 of 30 block RAMs, 0 DSPs, 6 of 8 global buffers. clk_local 12 MHz ✓ (28 MHz max), bb_clk 16 MHz ✓ (41 MHz max), rxclk 64 MHz ✓ (**65 MHz max: only 2% margin**) |
| `fw/main.c` | Compiles with xPack `riscv-none-elf-gcc` 14.2.0-3: 1655 bytes of 7936 |
| Hardware | Not tried |

## Build

Firmware (needs a RISC-V GCC, e.g. the xPack `riscv-none-elf-gcc`):

```bash
cd fw && make            # or: make CROSS=riscv64-unknown-elf-
```

Simulation (Icarus Verilog 12+):

```bash
cd sim && ./run_sim.sh      # tb_periph, tb_cpu (hello_uart), tb_fw (needs fw/firmware.hex)
```

Bitstream:

```bash
cd fpga && ./build.sh ../fw/firmware.hex
cd fpga && YOSYS_DEFS=-DUSE_HFOSC ./build.sh ../fw/firmware.hex   # internal oscillator, no RP2350 clock
```

## Left to do

1. Assign real pins for `rf_irq`, `uart_txd` and the 15 ADC pins in `fpga/serv_btle_pico2ice.pcf`,
   and check every pin against the pico2-ice schematic.
2. The 64 MHz `rxclk` domain passes with only 2% margin; recheck after the pins are final.
3. On hardware: confirm `RF_PN` over UART, then the green LED toggling every packet, then the
   advertisement in nRF Connect (name "BTLE", manufacturer data `FFFF` + ADC low, high byte).
4. Add the receiver back behind a define if needed (and fix `lvds_rx` timing first).

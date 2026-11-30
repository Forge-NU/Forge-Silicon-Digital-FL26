# SERV SoC on sky130: Genus → Innovus → GDS → fill → Pegasus DRC

The same SoC as the FPGA build (SERV + `soc_periph` + BLE transmit chain + SAR ADC logic),
taken through an ASIC flow on the Forge sky130 kit (SCL 9-track cells, Cadence tools).
Two versions differ only in the memory:

| | `ff`: `serv_btle_asic` | `sram`: `serv_btle_asic_sram` |
|---|---|---|
| Program | ROM made of logic (`rtl/fw_rom.v`, generated) — fixed at manufacture | 2 KB OpenRAM SRAM, copied from an external SPI flash at reset (`rtl/spi_boot.v`, ~2.7 ms) — changeable |
| Data / stack | 256 B of flip-flops | in the SRAM |
| CPU registers | `serv_rf_ram` in flip-flops (both) | same |
| Extra pins | — | `flash_csn/sck/mosi/miso` (any 25-series SPI NOR flash) |
| Firmware | `cd ../fw && make asic` → `rtl/fw_rom.v` | `cd ../fw && make sram` → `fw/firmware_sram.bin` for the flash |

The design is a **core block**: pins on the edge, no I/O pads, no analog. A chip still needs
a pad ring and the SAR ADC's comparator and DAC.

## Results (2026-11-30, typical corner tt 1.8 V 25 °C)

| | `ff` | `sram` |
|---|---|---|
| RTL simulation, firmware end to end (Xcelium) | PASS | PASS (boot from flash model, SRAM matches flash) |
| Genus cells / flip-flops | 13,503 / 4,469 | 8,864 / 2,452 |
| Die | 0.81 × 0.81 mm (45 % utilisation) | 0.80 × 0.83 mm, SRAM along the top |
| Cell area after P&R | 0.340 mm² | 0.476 mm² (0.285 mm² of it the SRAM) |
| Setup / hold slack | +4.80 / +0.40 ns | +4.79 / +0.37 ns |
| Innovus routing / antenna violations | 0 / 0 | 0 / 2 |
| Power (Innovus estimate) | 4.7 mW | 3.7 mW |
| **Pegasus DRC, final GDS with fill** | **6: chip-level density warnings only** | ~1,650 inside the OpenRAM SRAM + 3 density warnings |

Final layouts: `pnr/outputs_<variant>/<top>.wFill.gds.gz` (design + fill). Worst setup path in
both is in the 64 MHz `rxclk` domain; CPU (12 MHz) paths have > 7 ns.

### What is left in DRC

* **`CDRW.*.global.min`** (both): whole-die density "inside seal ring", a chip-level
  warning. After fill the `ff` block has met1 31 %, met2 23 %, met3 21 %, met4 27 %,
  met5 32 %, li 28 % (min 33 %, met5 43 %); `sram` passes met1/met2/li. Checked again on the
  full chip with its pad ring and seal ring.
* **Inside the OpenRAM SRAM** (`difftap.5b` 1000+, `licon.4a/4b`, `mcon.cover.1`,
  `licon.14b`, `hvtp.4`, `difftap.2c/7`, `licon.6/8a`, `nwell.6`, `prBndry`). These come
  with the macro: DRC of `sky130_sram_2kbyte_1rw1r_32x512_8.gds` on its own gives the same
  list. The deck's `SRAM` switch (`DEFINES=SRAM ./signoff/run_drc.sh ...`) clears
  `licon.4a/4b` and `mcon.cover.1`; the rest are foundry SRAM bit-cell rules this deck does
  not waive. **They need a waiver** (course staff / foundry); the macro's layout cannot be
  changed here.

### Fixed along the way

| Problem | Fix |
|---|---|
| SRAM power: `route_special -connect block_pin` stacked via3 onto the macro's ring corners (64 errors) | met5 straps across the macro, via4 only (`innovus.tcl`) |
| Pin shapes at the die edge not on drawn metal (`x.5`, 34) | stream map also writes pins as metal (`pnr/sky130_stream_pins.map`) |
| `ff` routing congestion at 60 % utilisation (76 shorts, ~1 h) | 45 % (0 violations, 20 min) |
| Implant past the left edge of some cells at row ends (`psd.1a`, 6 / 17) | `FILL2` end caps on every row (rows cut around the SRAM) |
| Density (local rules) | `signoff/run_fill.sh`: the kit's `Sky130_FILLGEN` v08 |
| fillgen v08 diff fill > 25 µm over long filler runs (`diff.fill.3`, 170) | local copy of the deck limits its "alt" diff fill to 25 µm |
| fillgen v08 poly fill off the 5 nm grid (`x.1b`, 64) | `signoff/gds_snap.py` |
| fillgen v08 met5 fill pair 1.2 µm apart (`m5.fill.8`), invalid < 4-point boundaries | `signoff/gds_fillfix.py` |

## How to run

Tools come from the Forge launcher (`eda.sh` wraps `~/forge/Silicon-Design-FL26/bin/forge-eda`
with `~/forge-projects/sky130-9t/.forge-sky130/env.sh`). Run from inside your home folder.
RISC-V GCC on the lab machines: `make CROSS=/COEnet/Linux/riscv/bin/riscv32-unknown-elf- ...`.
OpenRAM macro: `git clone` of `VLSIDA/sky130_sram_macros` (only
`sky130_sram_2kbyte_1rw1r_32x512_8` is needed) at `~/sky130_sram_macros`, or set `SRAM_DIR`.

```bash
cd ../fw && make CROSS=... asic sram      # ROM for ff, flash image for sram
sim/run_xrun.sh ff                        # RTL simulation (seconds)
sim/run_xrun.sh sram
synth/run_genus.sh ff                     # ~30 min (sram ~12 min)
synth/run_genus.sh sram
./run_flow.sh sram                        # Innovus -> GDS -> DRC -> fill -> DRC, ~25 min each
./run_flow.sh ff
```

`run_flow.sh` writes progress to `flow_<variant>.status`. To keep it running after logging
out: `setsid nohup ./run_flow.sh sram > flow_sram.out 2>&1 < /dev/null &`.
Restart points: `RESUME=cts` / `RESUME=route` (Innovus checkpoints), `START=gds` (skip Innovus).
Open a layout: `pnr/run_innovus.sh sram -gui`.

| Path | What |
|---|---|
| `rtl/` | chip tops, `spi_boot.v`, generated `fw_rom.v` |
| `sim/` | `tb_asic.v`, `tb_asic_sram.v`, `spi_flash_model.v`, `run_xrun.sh` |
| `synth/` | `genus.tcl`, `constraints.sdc` (+ `constraints_sram.sdc`), reports/outputs per variant |
| `pnr/` | `innovus.tcl`, `mmmc.tcl`, `gds.tcl`, stream map; reports/outputs per variant (`*.db`, `.def`, `.gds`, netlists, `.sdf`) |
| `signoff/` | `run_drc.sh`, `run_fill.sh`, `gds_snap.py`, `gds_fillfix.py`; `drc_<variant>[_fill]/` results (`*.sum` kept in git) |

Paths must not contain spaces: Genus and Innovus split them (why this folder is `SERV_SoC`).

#!/usr/bin/env bash
# RTL simulation of an ASIC top running the firmware, with Cadence Xcelium.
#   ./run_xrun.sh [ff|sram] [build_dir]
#     ff   : serv_btle_asic (ROM + flip-flop RAM).        First: cd ../../fw && make asic
#     sram : serv_btle_asic_sram (OpenRAM + flash boot).  First: cd ../../fw && make sram
# Runs xrun through ../eda.sh (the Forge Cadence setup).  SRAM macro location: $SRAM_DIR,
# default ~/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VARIANT="${1:-ff}"
BUILD="${2:-$HERE/build_$VARIANT}"
SOC="$HERE/../.."
BTLE="$SOC/../BTLE Hardware Adaptation"
SAR="$SOC/../sar_adc_digital/rtl"
SERV="${SERV:-$SOC/../../serv}"
SRAM_DIR="${SRAM_DIR:-$HOME/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8}"
EDA="$HERE/../eda.sh"
mkdir -p "$BUILD"
cp "$BTLE/btle_mvp_config.vh" "$BUILD/"      # include path without spaces

COMMON=( "$SOC/rtl/soc_periph.v" "$SOC/rtl/btle_tx_buf.v"
         "$BTLE/spi_master.v" "$BTLE/sync_cells.v" "$BTLE/bb_clkgen.v" "$BTLE/ddr_io.v"
         "$BTLE/msk_modulator.v" "$BTLE/lvds_tx.v" "$BTLE/rf215_model.v" "$BTLE/btle_tx_min.v"
         "$SAR/bit_timer.sv" "$SAR/fsm_code.sv" "$SAR/sar_adc_digital.sv"
         "$SERV"/servile/*.v )
for f in "$SERV"/rtl/serv_*.v; do
    case "$f" in *serv_synth_wrapper*) ;; *) COMMON+=( "$f" );; esac
done

case "$VARIANT" in
  ff)   TOP=tb_asic
        FILES=( "$HERE/tb_asic.v" "$SOC/asic/rtl/serv_btle_asic.v" "$SOC/asic/rtl/fw_rom.v" ) ;;
  sram) TOP=tb_asic_sram
        cp "$SOC/fw/firmware_sram.hex" "$BUILD/"
        FILES=( "$HERE/tb_asic_sram.v" "$HERE/spi_flash_model.v"
                "$SOC/asic/rtl/serv_btle_asic_sram.v" "$SOC/asic/rtl/spi_boot.v"
                "$SRAM_DIR/sky130_sram_2kbyte_1rw1r_32x512_8.v" ) ;;
  *) echo "usage: $0 [ff|sram] [build_dir]"; exit 2 ;;
esac

cd "$BUILD"
"$EDA" xrun -64bit -sv -timescale 1ns/1ps -incdir . -top "$TOP" \
    -nowarn DSEM2009 -l xrun.log "${FILES[@]}" "${COMMON[@]}" > /dev/null || true
grep -E "uart:|packet|boot done|ERROR|PASS|FAIL|\*E," xrun.log

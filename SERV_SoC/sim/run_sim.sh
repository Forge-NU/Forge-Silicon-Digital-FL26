#!/usr/bin/env bash
# Run both testbenches with Icarus Verilog (12 or newer; the OSS CAD Suite one works).
#   ./run_sim.sh [build_dir]
# Expects the SERV repo next to this repo (../../../serv from here), as on the lab machine.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="${1:-$HERE/build}"
BTLE="$HERE/../../BTLE Hardware Adaptation"
SAR="$HERE/../../sar_adc_digital/rtl"
SERV="${SERV:-$HERE/../../../serv}"
RTL="$HERE/../rtl"
mkdir -p "$BUILD"

PERIPH=( "$RTL/soc_periph.v" "$RTL/btle_tx_buf.v"
         "$BTLE/spi_master.v" "$BTLE/sync_cells.v" "$BTLE/bb_clkgen.v" "$BTLE/ddr_io.v"
         "$BTLE/msk_modulator.v" "$BTLE/lvds_tx.v"
         "$SAR/bit_timer.sv" "$SAR/fsm_code.sv" "$SAR/sar_adc_digital.sv" )
CPU=( "$RTL/serv_btle_soc.v" "$SERV"/rtl/serv_*.v "$SERV"/servile/*.v
      "$SERV/serving/serving.v" "$SERV/serving/serving_ram.v" )

echo "== tb_periph"
iverilog -g2012 -I "$BTLE" -o "$BUILD/tb_periph" "$HERE/tb_periph.v" "${PERIPH[@]}" \
    "$BTLE/rf215_model.v" "$BTLE/btle_tx_min.v"
(cd "$BUILD" && vvp -n tb_periph | grep -E "ok |ERROR|PASS|FAIL|done at")

echo "== tb_cpu"
MEM="${MEMFILE:-}"
if [ -z "$MEM" ]; then
    python3 "$HERE/words2bytes.py" "$SERV/sw/hello_uart.hex" > "$BUILD/hello_uart_bytes.hex"
    MEM=hello_uart_bytes.hex
fi
iverilog -g2012 -I "$BTLE" -P tb_cpu.MEMFILE="\"$MEM\"" -o "$BUILD/tb_cpu" \
    "$HERE/tb_cpu.v" "${CPU[@]}" "${PERIPH[@]}"
(cd "$BUILD" && vvp -n tb_cpu)

echo "== tb_fw (fw/firmware.hex)"
FW="$HERE/../fw/firmware.hex"
if [ ! -f "$FW" ]; then
    echo "skipped: build fw/ first (cd ../fw && make)"
    exit 0
fi
cp "$FW" "$BUILD/firmware.hex"
iverilog -g2012 -I "$BTLE" -o "$BUILD/tb_fw" \
    "$HERE/tb_fw.v" "${CPU[@]}" "${PERIPH[@]}" "$BTLE/rf215_model.v" "$BTLE/btle_tx_min.v"
(cd "$BUILD" && vvp -n tb_fw | grep -E "uart:|packet|ERROR|PASS|FAIL")

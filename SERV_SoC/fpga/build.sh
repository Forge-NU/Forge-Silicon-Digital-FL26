#!/usr/bin/env bash
# Synthesise, place and route serv_btle_soc for the iCE40UP5K and make a bitstream.
#   ./build.sh <firmware.hex> [build_dir]
# Needs yosys, nextpnr-ice40 and icepack (OSS CAD Suite).  firmware.hex comes from
# ../fw (make).  For a fit check without firmware, pass any byte-per-line hex.
# Extra yosys defines: YOSYS_DEFS="-DUSE_HFOSC" ./build.sh ...
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HEX="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
BUILD="${2:-$HERE/build}"
BTLE="$HERE/../../BTLE Hardware Adaptation"
SAR="$HERE/../../sar_adc_digital/rtl"
SERV="${SERV:-$HERE/../../../serv}"
RTL="$HERE/../rtl"
DEFS="-DICE40 ${YOSYS_DEFS:-}"
mkdir -p "$BUILD"
cd "$BUILD"
cp "$BTLE/btle_mvp_config.vh" .   # yosys -I does not take a path with spaces

SERV_FILES=$(ls "$SERV"/rtl/serv_*.v "$SERV"/servile/*.v | grep -vE "serv_synth_wrapper|serv_rf_ram\.v" | sed 's/.*/"&"/' | tr '\n' ' ')

cat > synth.ys <<EOF
read_verilog $DEFS -I . "$RTL/serv_btle_soc.v" "$RTL/soc_periph.v" "$RTL/btle_tx_buf.v"
read_verilog $DEFS -I . "$BTLE/spi_master.v" "$BTLE/sync_cells.v" "$BTLE/bb_clkgen.v" "$BTLE/ddr_io.v" "$BTLE/msk_modulator.v" "$BTLE/lvds_tx.v"
read_verilog $SERV_FILES "$SERV/serving/serving.v" "$SERV/serving/serving_ram.v"
read_verilog -sv "$SAR/bit_timer.sv" "$SAR/fsm_code.sv" "$SAR/sar_adc_digital.sv"
chparam -set MEMFILE "$HEX" serv_btle_soc
synth_ice40 -top serv_btle_soc -json serv_btle_soc.json
tee -o utilization_synth.txt stat
EOF
yosys -q -l synth.log synth.ys

cat > clocks.py <<'EOF'
ctx.addClock("clk_local", 12)
ctx.addClock("rxclk_in", 64)
EOF
nextpnr-ice40 --up5k --package sg48 --json serv_btle_soc.json \
    --pcf "$HERE/serv_btle_pico2ice.pcf" --pcf-allow-unconstrained \
    --pre-pack clocks.py --asc serv_btle_soc.asc -l pnr.log -q
icepack serv_btle_soc.asc serv_btle_soc.bin
grep -E "ICESTORM_LC:|ICESTORM_RAM:|SB_GB:|ICESTORM_DSP:|SB_IO:|Max frequency" pnr.log | tail -9
echo "bitstream: $BUILD/serv_btle_soc.bin"

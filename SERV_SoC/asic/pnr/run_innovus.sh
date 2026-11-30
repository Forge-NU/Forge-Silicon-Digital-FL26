#!/usr/bin/env bash
# Place and route the chip top with Innovus.  Run ../synth/run_genus.sh <variant> first.
#   ./run_innovus.sh [ff|sram]          batch run, exits at the end
#   ./run_innovus.sh [ff|sram] -gui     open the saved layout in the GUI
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export VARIANT="${1:-ff}"
TOP=serv_btle_asic; [ "$VARIANT" = sram ] && TOP=serv_btle_asic_sram
mkdir -p "$HERE/work_$VARIANT"
cd "$HERE/work_$VARIANT"
# relative paths: the Cadence launchers split arguments that contain spaces
if [ "${2:-}" = "-gui" ]; then
    exec ../../eda.sh innovus -stylus -execute "read_db ../outputs_$VARIANT/$TOP.db"
fi
../../eda.sh innovus -stylus -batch -no_gui -files ../innovus.tcl -log innovus \
    > innovus.stdout 2>&1 < /dev/null || true
grep -E "^\*\*ERROR|Done:" innovus.log | head -20

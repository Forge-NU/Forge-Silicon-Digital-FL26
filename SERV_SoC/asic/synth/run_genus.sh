#!/usr/bin/env bash
# Synthesize the chip top with Genus (batch).
#   ./run_genus.sh [ff|sram]
#     ff   : program ROM + flip-flop RAM.        Build the ROM first: cd ../../fw && make asic
#     sram : OpenRAM SRAM macro + flash boot.    SRAM_DIR = macro folder (see genus.tcl)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export VARIANT="${1:-ff}"
mkdir -p "$HERE/work_$VARIANT"
cd "$HERE/work_$VARIANT"
# relative paths: the Cadence launchers split arguments that contain spaces
../../eda.sh genus -batch -files ../genus.tcl -log genus > genus.stdout 2>&1 || true
grep -E "^Error|^\*\*ERROR|Done:" genus.log | head -20

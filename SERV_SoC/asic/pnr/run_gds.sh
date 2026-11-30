#!/usr/bin/env bash
# Write the final GDS (cell layouts merged in) from outputs_<variant>/<top>.db.
#   ./run_gds.sh [ff|sram]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export VARIANT="${1:-ff}"
mkdir -p "$HERE/work_$VARIANT"
cd "$HERE/work_$VARIANT"
../../eda.sh innovus -stylus -batch -no_gui -files ../gds.tcl -log gds > gds.stdout 2>&1 < /dev/null || true
grep -E "^\*\*ERROR|Done:" gds.log | head -20

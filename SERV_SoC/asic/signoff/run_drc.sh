#!/usr/bin/env bash
# Pegasus DRC of the final GDS with the kit's sky130 deck (density rules on).
#   ./run_drc.sh [ff|sram]          results in signoff/drc_<variant>/
# The deck's batch section names ./mycell.gds; a copy with our file and top cell is used.
# Other GDS:  GDS=file.gds TOP=cell ./run_drc.sh <run_name>
# Deck switches (#DEFINE): DEFINES="SRAM NODEN" ./run_drc.sh ...
#   SRAM  = the deck's alternate SRAM rules (licon.4a/4b, mcon.cover.1 in areaid.ce)
#   NODEN = density rules off
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
V="${1:-ff}"
if [ -z "${GDS:-}" ]; then
    TOP=serv_btle_asic; [ "$V" = sram ] && TOP=serv_btle_asic_sram
    GDS="$HERE/../pnr/outputs_$V/$TOP.gds"
fi
source "$HOME/forge-projects/sky130-9t/.forge-sky130/env.sh"     # PEGASUS_DRC, FORGE_SKY130_DRC
RUN="$HERE/drc_$V"
rm -rf "$RUN"; mkdir -p "$RUN"; cd "$RUN"
sed -e "s|^layout_path .*|layout_path \"$GDS\"|" \
    -e "s|^layout_primary .*|layout_primary $TOP|" \
    -e "s|^report_summary -drc .*|report_summary -drc \"$TOP.sum\" -replace|" \
    -e "s|^results_db -drc .*|results_db -drc \"$TOP.drc_errors.ascii\" -ascii|" \
    "$FORGE_SKY130_DRC" > drc_rules.body
: > drc_rules.pvl
for d in ${DEFINES:-}; do echo "#DEFINE $d" >> drc_rules.pvl; done
cat drc_rules.body >> drc_rules.pvl; rm drc_rules.body
"$HERE/../eda.sh" pegasus -drc -dp 8 -license_dp_continue drc_rules.pvl > pegasus.log 2>&1 || true
echo "summary: $RUN/$TOP.sum"
grep -iE "total.*(result|violation)|error" "$TOP.sum" pegasus.log 2>/dev/null | head -10

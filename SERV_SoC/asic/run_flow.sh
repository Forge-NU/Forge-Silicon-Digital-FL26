#!/usr/bin/env bash
# Layout flow for one chip version, from the Genus netlist to DRC:
#   Innovus place and route -> GDS export (cell layouts merged) -> Pegasus DRC
#   -> density fill (Sky130_FILLGEN) -> Pegasus DRC of the filled GDS
#   ./run_flow.sh [ff|sram]
# Genus must have run first (synth/run_genus.sh <variant>).  Progress is appended to
# asic/flow_<variant>.status (one line per step); each tool's log stays in its own folder.
#
# To keep running after you log out or close Claude Code, start it detached:
#   setsid nohup ./run_flow.sh sram > flow_sram.out 2>&1 < /dev/null &
# Restart from an Innovus checkpoint:  RESUME=cts ./run_flow.sh sram   (or RESUME=route)
# Skip Innovus (layout already saved):  START=gds ./run_flow.sh sram
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
V="${1:-ff}"
TOP=serv_btle_asic; [ "$V" = sram ] && TOP=serv_btle_asic_sram
STATUS="$HERE/flow_$V.status"
note() { echo "$(date '+%Y-%m-%d %H:%M:%S')  $*" | tee -a "$STATUS"; }

: > "$STATUS"
note "start $V (pid $$)"

if [ "${START:-}" != gds ]; then
note "innovus: running"
# RESUME=cts or RESUME=route (environment) restarts Innovus from that checkpoint
if [ -z "${RESUME:-}" ]; then
    rm -rf "$HERE/pnr/work_$V" "$HERE/pnr/reports_$V" "$HERE/pnr/outputs_$V"
else
    note "innovus: resuming from ${RESUME}.db"
    mv "$HERE/pnr/work_$V/innovus.log" "$HERE/pnr/work_$V/innovus_before_resume.log" 2>/dev/null || true
fi
"$HERE/pnr/run_innovus.sh" "$V" >> "$STATUS" 2>&1
if [ ! -e "$HERE/pnr/outputs_$V/$TOP.db" ]; then      # Innovus saves a .db folder
    note "innovus: FAILED (no $TOP.db); see pnr/work_$V/innovus.log"
    exit 1
fi
note "innovus: done"
fi

note "gds: running"
"$HERE/pnr/run_gds.sh" "$V" >> "$STATUS" 2>&1
if [ ! -f "$HERE/pnr/outputs_$V/$TOP.gds" ]; then
    note "gds: FAILED; see pnr/work_$V/gds.log"
    exit 1
fi
note "gds: done"

note "drc: running"
"$HERE/signoff/run_drc.sh" "$V" >> "$STATUS" 2>&1
note "drc: done; summary in signoff/drc_$V/$TOP.sum"

note "fill: running"
"$HERE/signoff/run_fill.sh" "$V" >> "$STATUS" 2>&1 || true
if [ -f "$HERE/pnr/outputs_$V/$TOP.wFill.gds.gz" ]; then
    note "fill: done; final GDS pnr/outputs_$V/$TOP.wFill.gds.gz, DRC in signoff/drc_${V}_fill/"
else
    note "fill: FAILED; see signoff/fill_$V/"
fi
note "finished $V"

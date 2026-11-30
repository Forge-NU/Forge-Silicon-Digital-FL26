#!/usr/bin/env bash
# Run a Cadence tool (genus, innovus, xrun, ...) in the CURRENT folder with the Forge sky130
# setup.  ~/forge-projects/sky130-9t/launch.sh does the same but first changes into the
# project folder, so relative paths and outputs would end up there.
#   ./eda.sh genus -batch -files synth.tcl
# Must run from a folder inside your home (the Forge launcher checks).
set -euo pipefail
export FORGE_PDK_ENV="${FORGE_PDK_ENV:-$HOME/forge-projects/sky130-9t/.forge-sky130/env.sh}"
FORGE_EDA="${FORGE_EDA:-$HOME/forge/Silicon-Design-FL26/bin/forge-eda}"
exec bash "$FORGE_EDA" "$@"

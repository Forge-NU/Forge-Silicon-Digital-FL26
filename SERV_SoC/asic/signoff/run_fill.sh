#!/usr/bin/env bash
# Density fill with the kit's Sky130_FILLGEN (v08), then DRC of the filled layout.
#   ./run_fill.sh [ff|sram]        work folder: signoff/fill_<variant>/
# Steps (as in Sky130_FILLGEN/GDS_flow/step2..step5, with CELLNAME = our top cell):
#   2  Pegasus fillgen.v08.pvl   -> <top>.fill.gds.gz       (diff, poly, li, met1-met5 fill)
#      (local fixes to the beta deck/output: diff fill max 25 um, snap to 5 nm grid,
#       drop invalid boundaries and too-close met5 fill: gds_snap.py, gds_fillfix.py)
#   3a pegasusDesignReview       -> <top>.fill_aref.gds.gz  (poly/diff fill cells inserted)
#   3b pegasusDesignReview       -> <top>.wFill.gds.gz      (design + fill: the final GDS)
#   5  run_drc.sh on <top>.wFill.gds.gz -> signoff/drc_<variant>_fill/
# Input: pnr/outputs_<variant>/<top>.gds (pnr/run_gds.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
V="${1:-ff}"
TOP=serv_btle_asic; [ "$V" = sram ] && TOP=serv_btle_asic_sram
GDS="$HERE/../pnr/outputs_$V/$TOP.gds"
source "$HOME/forge-projects/sky130-9t/.forge-sky130/env.sh"        # SKY130_ROOT, PEGASUS_DRC
FG="$SKY130_ROOT/Sky130_FILLGEN"
# pegasusDesignReview is not one of the Forge launcher's tools; run it with the same licence
# server and Cadence install the launcher uses.
source "$HOME/forge/Silicon-Design-FL26/lib/common.sh"
PDR="$FORGE_CADENCE_ROOT/PEGASUS251/bin/pegasusDesignReview"

RUN="$HERE/fill_$V"
rm -rf "$RUN"; mkdir -p "$RUN"; cd "$RUN"
gzip -c "$GDS" > "$TOP.gds.gz"
cp "$FG/GDS_flow/poly_diff_3_10_25.gds.gz" .
# Local fix to fillgen.v08: its "alt" diff fill (v07, inside filler cells) keeps whole
# regions with no maximum length, so a long run of filler cells gives diff fill > 25 um
# (diff.fill.3).  Limit those to 25 um; the deck's 3rd pass refills what they leave.
sed -e 's|^rect_chk diff_fillgen_alt1_i2 -ge 0.5 -by -ge 0.5 -outputlayer diff_fillgen_alt1\b|rect_chk diff_fillgen_alt1_i2 -ge 0.5 -by -ge 0.5 -outputlayer diff_fillgen_alt1_r\nrect_chk diff_fillgen_alt1_r -le 25.0 -by -le 25.0 -outputlayer diff_fillgen_alt1|' \
    -e 's|^rect_chk diff_fillgen_alt2_i3 -ge 0.5 -by -ge 0.5 -outputlayer diff_fillgen_alt2\b|rect_chk diff_fillgen_alt2_i3 -ge 0.5 -by -ge 0.5 -outputlayer diff_fillgen_alt2_r\nrect_chk diff_fillgen_alt2_r -le 25.0 -by -le 25.0 -outputlayer diff_fillgen_alt2|' \
    "$FG/fillgen.v08.pvl" > fillgen.v08.pvl
[ "$(grep -c -- '-le 25.0 -by -le 25.0' fillgen.v08.pvl)" = 2 ] || { echo "fill: deck patch did not apply"; exit 1; }
for f in fill_CTL.pvl pdr_CTL_aref pdr_CTL; do
    sed "s/CELLNAME/$TOP/g" "$FG/GDS_flow/$f" > "$f"
done

echo "fill: generating"
"$HERE/../eda.sh" pegasus --dp 8 --log_dir LOGS -top_cell "$TOP" -ui_data \
    --control ./fill_CTL.pvl ./fillgen.v08.pvl > fillgen.log 2>&1 < /dev/null || true
[ -s "$TOP.fill.gds.gz" ] || { echo "fill: FAILED (no $TOP.fill.gds.gz); see $RUN/fillgen.log"; exit 1; }
# fillgen.v08 puts a few poly fill squares off the 5 nm grid (x.1b): snap them
python3 -I "$HERE/gds_snap.py" "$TOP.fill.gds.gz" "$TOP.fill.snap.gds.gz" 5
mv "$TOP.fill.snap.gds.gz" "$TOP.fill.gds.gz"
# ...and a few invalid (< 4 point) boundaries and too-close met5 fill pairs (m5.fill.8)
python3 -I "$HERE/gds_fillfix.py" "$TOP.fill.gds.gz" "$TOP.fill.fix.gds.gz"
mv "$TOP.fill.fix.gds.gz" "$TOP.fill.gds.gz"

echo "fill: merging"
(
    unset OA_HOME
    export LM_LICENSE_FILE="$FORGE_CADENCE_LICENSE" CDS_LIC_FILE="$FORGE_CADENCE_LICENSE"
    export CDS_SKIP_OS_CHECK_ON_STARTUP=1
    "$PDR" -batch dbmerge pdr_CTL_aref "$TOP.fill_aref.gds.gz" > merge_aref.log 2>&1 < /dev/null
    "$PDR" -batch dbmerge pdr_CTL      "$TOP.wFill.gds.gz"     > merge.log      2>&1 < /dev/null
) || true
[ -s "$TOP.wFill.gds.gz" ] || { echo "fill: FAILED (no $TOP.wFill.gds.gz); see $RUN/merge*.log"; exit 1; }
cp "$TOP.wFill.gds.gz" "$HERE/../pnr/outputs_$V/"
echo "fill: done -> pnr/outputs_$V/$TOP.wFill.gds.gz"

GDS="$RUN/$TOP.wFill.gds.gz" TOP="$TOP" "$HERE/run_drc.sh" "${V}_fill"

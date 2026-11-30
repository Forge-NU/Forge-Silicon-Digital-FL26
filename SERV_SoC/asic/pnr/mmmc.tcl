# mmmc.tcl: one typical corner (tt 1.8 V 25 C) and the constraints Genus wrote
# VARIANT (ff | sram) comes from run_innovus.sh.  Paths are relative to pnr/work_<variant>.
source $env(HOME)/forge-projects/sky130-9t/.forge-sky130/pdk.tcl
set V [expr {[info exists env(VARIANT)] ? $env(VARIANT) : "ff"}]
set libs $liberty_typical
if {$V eq "sram"} {
    set SRAM_DIR [expr {[info exists env(SRAM_DIR)] ? $env(SRAM_DIR) : \
        "$env(HOME)/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8"}]
    lappend libs $SRAM_DIR/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib
}

create_library_set      -name typ_libs   -timing $libs
create_rc_corner        -name typ_rc     -qrc_tech $qrc_typical
create_timing_condition -name typ_cond   -library_sets typ_libs
create_delay_corner     -name typ_corner -timing_condition typ_cond -rc_corner typ_rc
create_constraint_mode  -name func       -sdc_files ../../synth/outputs_$V/serv_btle_asic.sdc
create_analysis_view    -name typ_view   -constraint_mode func -delay_corner typ_corner

set_analysis_view -setup typ_view -hold typ_view

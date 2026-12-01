if {![namespace exists ::IMEX]} { namespace eval ::IMEX {} }
set ::IMEX::dataVar [file dirname [file normalize [info script]]]
set ::IMEX::libVar ${::IMEX::dataVar}/libs

create_library_set -name typ_libs\
   -timing\
    [list ${::IMEX::libVar}/mmmc/sky130_tt_1.8_25_nldm.lib.gz\
    ${::IMEX::libVar}/mmmc/sky130_sram_2kbyte_1rw1r_32x512_8_TT_1p8V_25C.lib]
create_timing_condition -name typ_cond\
   -library_sets [list typ_libs]
create_rc_corner -name typ_rc\
   -pre_route_res 1\
   -post_route_res 1\
   -pre_route_cap 1\
   -post_route_cap 1\
   -post_route_cross_cap 1\
   -pre_route_clock_res 0\
   -pre_route_clock_cap 0\
   -qrc_tech ${::IMEX::libVar}/mmmc/typ_rc/qrcTechFile
create_delay_corner -name typ_corner\
   -timing_condition {typ_cond}\
   -rc_corner typ_rc
create_constraint_mode -name func\
   -sdc_files\
    [list ${::IMEX::dataVar}/mmmc/modes/func/func.sdc]
create_analysis_view -name typ_view -constraint_mode func -delay_corner typ_corner -latency_file ${::IMEX::dataVar}/mmmc/views/typ_view/latency.sdc
set_analysis_view -setup [list typ_view] -hold [list typ_view]

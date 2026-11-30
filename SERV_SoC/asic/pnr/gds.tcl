# gds.tcl: write the final GDS from the saved Innovus layout, with the real cell layouts
# (standard cells, filler/physical cells and, for the SRAM version, the OpenRAM macro) merged in.
# Run from asic/pnr:  ./run_gds.sh [ff|sram]
source $env(HOME)/forge-projects/sky130-9t/.forge-sky130/pdk.tcl
set V [expr {[info exists env(VARIANT)] ? $env(VARIANT) : "ff"}]
set TOP [expr {$V eq "sram" ? "serv_btle_asic_sram" : "serv_btle_asic"}]
set O ../outputs_$V
set SCL $env(SKY130_SCL_ROOT)
set merge [list $SCL/sky130_scl_9T/gds/sky130_scl_9T.gds $SCL/sky130_scl_9T_tech/gds/sky130_scl_9T_phyCells.gds]
if {$V eq "sram"} {
    set SRAM_DIR [expr {[info exists env(SRAM_DIR)] ? $env(SRAM_DIR) : \
        "$env(HOME)/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8"}]
    lappend merge $SRAM_DIR/sky130_sram_2kbyte_1rw1r_32x512_8.gds
}
read_db $O/$TOP.db
write_stream $O/$TOP.gds -map_file ../sky130_stream_pins.map \
    -merge $merge -unit 1000 -mode all -lib_name $TOP -report_file $O/stream_out.rpt
puts "Done: $O/$TOP.gds"
exit

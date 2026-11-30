# genus.tcl: synthesize the SERV SoC chip top to sky130 9-track cells
# Run from asic/synth:  ./run_genus.sh [ff|sram]
#   ff   : serv_btle_asic       (program ROM + flip-flop RAM)
#   sram : serv_btle_asic_sram  (OpenRAM 2 KB SRAM macro + SPI flash boot loader)
# Outputs go to reports_<variant>/ and outputs_<variant>/.

# ---- PDK paths (library, LEFs) --------------------------------------
source $env(HOME)/forge-projects/sky130-9t/.forge-sky130/pdk.tcl
set LIB_FILE $liberty_typical   ;# sky130_tt_1.8_25

# ---- paths ----------------------------------------------------------
set SYN   [file normalize [file dirname [info script]]]
set ASIC  [file dirname $SYN]
set SOC   [file dirname $ASIC]
set REPO  [file dirname $SOC]
set BTLE  "$REPO/BTLE Hardware Adaptation"
set SAR   "$REPO/sar_adc_digital/rtl"
set SERV  [expr {[info exists env(SERV)] ? $env(SERV) : "[file dirname $REPO]/serv"}]
set V     [expr {[info exists env(VARIANT)] ? $env(VARIANT) : "ff"}]
set SRAM_DIR [expr {[info exists env(SRAM_DIR)] ? $env(SRAM_DIR) : \
    "$env(HOME)/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8"}]
set SRAM  sky130_sram_2kbyte_1rw1r_32x512_8
if {$V eq "sram"} { set TOP serv_btle_asic_sram } else { set TOP serv_btle_asic }
set RPT ../reports_$V
set OUT ../outputs_$V
file mkdir $SYN/reports_$V $SYN/outputs_$V $SYN/work_$V
# Genus redirects ("> file") split paths at spaces, so they are relative to work/ (run_genus.sh)
file copy -force "$BTLE/btle_mvp_config.vh" $SYN/work_$V/   ;# include dir without spaces

set_db init_hdl_search_path [list $SYN/work_$V]
set_db hdl_unconnected_value 0      ;# servile's unused simulation-only ack reg
set_db information_level 2

# ---- 1. library -----------------------------------------------------
if {$V eq "sram"} {
    read_libs [concat $LIB_FILE $SRAM_DIR/${SRAM}_TT_1p8V_25C.lib]
    set_db lef_library [concat $tech_lef $cell_lefs $SRAM_DIR/$SRAM.lef]
} else {
    read_libs $LIB_FILE
    set_db lef_library [concat $tech_lef $cell_lefs]   ;# physical data for area/wire estimates
}

# ---- 2. RTL ---------------------------------------------------------
set serv_rtl {}
foreach f [glob $SERV/rtl/serv_*.v] {
    if {![string match *serv_synth_wrapper* $f]} { lappend serv_rtl $f }
}
read_hdl -v2001 [concat \
    [expr {$V eq "sram" ? [list $ASIC/rtl/serv_btle_asic_sram.v $ASIC/rtl/spi_boot.v] \
                         : [list $ASIC/rtl/serv_btle_asic.v $ASIC/rtl/fw_rom.v]}] \
    [list $SOC/rtl/soc_periph.v $SOC/rtl/btle_tx_buf.v \
          "$BTLE/spi_master.v" "$BTLE/sync_cells.v" "$BTLE/bb_clkgen.v" "$BTLE/ddr_io.v" \
          "$BTLE/msk_modulator.v" "$BTLE/lvds_tx.v"] \
    [glob $SERV/servile/*.v] $serv_rtl]
read_hdl -sv [list $SAR/bit_timer.sv $SAR/fsm_code.sv $SAR/sar_adc_digital.sv]
elaborate $TOP
check_design -unresolved > $RPT/check_design.rpt
check_design -unresolved

# ---- 3. constraints -------------------------------------------------
read_sdc ../constraints.sdc     ;# relative: read_sdc also splits at spaces
if {$V eq "sram"} { read_sdc ../constraints_sram.sdc }
report_clocks > $RPT/clocks.rpt

# ---- 4. synthesize --------------------------------------------------
syn_generic
syn_map
syn_opt

# ---- 5. reports -----------------------------------------------------
report_qor                         > $RPT/qor.rpt
report_timing -max_paths 20        > $RPT/timing.rpt
report_area                        > $RPT/area.rpt
report_area -depth 3               > $RPT/area_hier.rpt
report_gates                       > $RPT/gates.rpt
report_power                       > $RPT/power.rpt
check_timing_intent                > $RPT/check_timing.rpt

# ---- 6. outputs for Innovus -----------------------------------------
write_hdl > $OUT/serv_btle_asic.v
write_sdc > $OUT/serv_btle_asic.sdc

puts "Done: reports in synth/reports_$V, netlist in synth/outputs_$V"
exit

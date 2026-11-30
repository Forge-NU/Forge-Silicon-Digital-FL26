# innovus.tcl: place and route the SERV SoC chip top (sky130 9-track), from the Genus netlist
# Run from asic/pnr:  ./run_innovus.sh [ff|sram]     (GUI afterwards: ./run_innovus.sh sram -gui)
#   ff   : serv_btle_asic       (ROM + flip-flop RAM): square core at 60 % utilisation
#   sram : serv_btle_asic_sram  (OpenRAM 2 KB macro): macro along the top edge of the core,
#          its port-0 pins (bottom edge) facing the logic below
# Innovus also needs its run folder path free of spaces (it splits its own temp paths).

source $env(HOME)/forge-projects/sky130-9t/.forge-sky130/pdk.tcl
set V [expr {[info exists env(VARIANT)] ? $env(VARIANT) : "ff"}]
set NETLIST ../../synth/outputs_$V/serv_btle_asic.v
set R ../reports_$V
set O ../outputs_$V
file mkdir $R $O
set lefs [concat $tech_lef $cell_lefs]
if {$V eq "sram"} {
    set TOP serv_btle_asic_sram
    set SRAM_DIR [expr {[info exists env(SRAM_DIR)] ? $env(SRAM_DIR) : \
        "$env(HOME)/sky130_sram_macros/sky130_sram_2kbyte_1rw1r_32x512_8"}]
    lappend lefs $SRAM_DIR/sky130_sram_2kbyte_1rw1r_32x512_8.lef
} else {
    set TOP serv_btle_asic
}

set_multi_cpu_usage -local_cpu 8

# Reports never stop the run: a failing one is logged and skipped.
proc rpt {args} {
    if {[catch {uplevel 1 $args} msg]} { puts "REPORT FAILED (skipped): $args\n  $msg" }
}

# Checkpoints: $O/place.db after placement, $O/cts.db after clock trees, $O/route.db after
# routing and post-route optimisation.
#   RESUME=cts   ./run_innovus.sh <variant>   restarts from cts.db   (routing onwards)
#   RESUME=route ./run_innovus.sh <variant>   restarts from route.db (fill, checks, save)
set RESUME [expr {[info exists env(RESUME)] ? $env(RESUME) : ""}]

if {$RESUME eq "cts"} {
    read_db $O/cts.db
} elseif {$RESUME eq "route"} {
    read_db $O/route.db
} else {

# ---- 1. read the design ---------------------------------------------
set_db init_power_nets  $power_net
set_db init_ground_nets $ground_net
read_mmmc     ../mmmc.tcl
read_physical -lef $lefs
read_netlist  $NETLIST -top $TOP
init_design

connect_global_net $power_net  -type pg_pin   -pin_base_name $power_net  -inst_base_name *
connect_global_net $ground_net -type pg_pin   -pin_base_name $ground_net -inst_base_name *
connect_global_net $power_net  -type tie_hi   -inst_base_name *
connect_global_net $ground_net -type tie_lo   -inst_base_name *
if {$V eq "sram"} {
    connect_global_net $power_net  -type pg_pin -pin_base_name vccd1 -inst_base_name *
    connect_global_net $ground_net -type pg_pin -pin_base_name vssd1 -inst_base_name *
}

set_db design_process_node 130
# Genus used some scan flip-flops as plain flops (their D-mux helped); there is no scan chain
set_db place_global_ignore_scan true
# TIEHI/TIELO have no timing model in this library, so constants tie straight to the rails
# (connect_global_net -type tie_hi / tie_lo above)

# ---- 2. floorplan ----------------------------------------------------
set M 20   ;# core-to-die margin, room for the power ring
if {$V eq "sram"} {
    # standard-cell area from the netlist, placed at 60 % below the macro
    set sc_area 0.0
    foreach a [get_db [get_db insts -if {.base_cell.class == core}] .area] { set sc_area [expr {$sc_area + $a}] }
    set mw 683.1 ; set mh 416.54 ; set side 40 ; set top 25 ; set gap 15
    set W  [expr {$mw + 2 * $side}]
    set H  [expr {$mh + $top + $gap + $sc_area / 0.60 / $W}]
    puts [format "floorplan: std cells %.0f um2, core %.0f x %.0f um" $sc_area $W $H]
    create_floorplan -site $placement_site -core_size $W $H $M $M $M $M
    set mx [expr {$M + $side}]
    set my [expr {$M + $H - $top - $mh}]
    place_inst u_sram $mx $my r0 -fixed
    create_place_halo -insts u_sram -halo_deltas 10 10 10 10
    create_route_halo -insts u_sram -bottom_layer met1 -top_layer met4 -space 2
} else {
    # 45 %: the flip-flop RAM's 64-to-1 read muxes need a lot of wiring (at 60 % the router
    # left 62 shorts)
    create_floorplan -site $placement_site -core_density_size 1.0 0.45 $M $M $M $M
}

# ---- 3. power: ring (met3 horizontal / met4 vertical), met4 stripes, met1 rails
add_rings -nets [list $power_net $ground_net] -type core_rings -follow core \
    -layer {top met3 bottom met3 left met4 right met4} \
    -width 3 -spacing 2 -offset 2
if {$V eq "sram"} {
    # met4 stripes only where the standard cells are (the macro blocks met1-met4); they
    # start at y = 8 so they reach down into the bottom core ring (y 10-18)
    set sx1 [expr {$M}] ; set sy1 8
    set sx2 [expr {$M + $W}] ; set sy2 [expr {$my - 12}]
    add_stripes -nets [list $power_net $ground_net] -layer met4 -direction vertical \
        -width 1.6 -spacing 2 -set_to_set_distance 60 -start_offset 30 \
        -area [list $sx1 $sy1 $sx2 $sy2]
    # The macro's power: horizontal met5 straps across it, via4 only, landing on the macro's
    # met4 ring (left/right sides) and on the core ring's met4 sides.  (route_special
    # -connect block_pin put via3 stacks on the macro's ring corners, overlapping the macro's
    # own vias: 64 DRC errors.)
    set dieW [expr {$W + 2 * $M}]
    set_db add_stripes_stacked_via_bottom_layer met4
    set_db add_stripes_stacked_via_top_layer    met5
    add_stripes -nets [list $power_net $ground_net] -layer met5 -direction horizontal \
        -width 1.6 -spacing 2 -set_to_set_distance 80 -start_offset 30 \
        -area [list 0 $my $dieW [expr {$my + $mh}]]
    set_db add_stripes_stacked_via_bottom_layer bottomLayer
    set_db add_stripes_stacked_via_top_layer    topLayer
} else {
    add_stripes -nets [list $power_net $ground_net] -layer met4 -direction vertical \
        -width 1.6 -spacing 2 -set_to_set_distance 60 -start_from left -start_offset 30
}
route_special -connect core_pin -nets [list $power_net $ground_net] \
    -core_pin_target {ring stripe}

# ---- 4. row-end caps, pins on all four sides, then placement --------
# Some cells (CLKBUFX2, DLY1X4, DFFX1) have nsdm/psdm implant past their left edge; at a row
# end nothing covers it and DRC psd.1a fails (0.37 um < 0.38).  The library has no end-cap
# cell, so a 2-site filler caps every row end (and the rows cut around the SRAM).
if {$V eq "sram"} { rpt cut_rows }
set_db add_endcaps_left_edge  FILL2
set_db add_endcaps_right_edge FILL2
set_db add_endcaps_prefix     ENDCAP
add_endcaps
set_db place_global_place_io_pins true
place_design
opt_design -pre_cts
rpt report_timing -max_paths 10 > $R/timing_prects.rpt
write_db $O/place.db

# ---- 5. clock trees (clk, rxclk, bb_clk) -----------------------------
set_db cts_buffer_cells   {CLKBUFX2 CLKBUFX4 CLKBUFX8}
set_db cts_inverter_cells {CLKINVX1 CLKINVX2 CLKINVX4 CLKINVX8}
clock_opt_design     ;# Innovus 26: replaces ccopt_design
opt_design -post_cts
opt_design -post_cts -hold
rpt report_clock_trees -out_file $R/clock_trees.rpt
rpt report_timing -max_paths 10 > $R/timing_postcts.rpt
write_db $O/cts.db
}   ;# end of the stages skipped by RESUME=cts

# ---- 6. routing -----------------------------------------------------
if {$RESUME ne "route"} {
# post-route optimisation (signal-integrity aware) requires on-chip-variation timing mode
set_db timing_analysis_type ocv
set_db timing_analysis_cppr both
# fix antenna violations with the kit's diode cell
rpt set_db route_design_antenna_diode_insertion true
rpt set_db route_design_antenna_cell_name ANTENNA
set_db route_design_with_timing_driven true
route_design
set_db extract_rc_engine post_route
opt_design -post_route
opt_design -post_route -hold
write_db $O/route.db
}   ;# end of the stage skipped by RESUME=route

# ---- 7. fill the empty row space ------------------------------------
add_fillers -base_cells {FILL_DECAP16 FILL_DECAP8 FILL64 FILL32 FILL16 FILL8 FILL4 FILL2 FILL1}

# ---- 8. checks and reports ------------------------------------------
rpt check_drc          -out_file $R/drc.rpt
rpt check_connectivity -out_file $R/connectivity.rpt
rpt report_timing -max_paths 20         > $R/timing_setup.rpt
rpt report_timing -early -max_paths 20  > $R/timing_hold.rpt
rpt time_design -post_route -report_dir $R/time_design_setup
rpt time_design -post_route -hold -report_dir $R/time_design_hold
rpt report_area                         > $R/area.rpt
rpt report_power                        > $R/power.rpt
rpt report_summary -out_dir $R/summary

# ---- 9. save --------------------------------------------------------
write_netlist $O/${TOP}_pnr.v
write_netlist -include_pg_ports $O/${TOP}_pnr_pg.v
write_def     $O/$TOP.def
write_sdf     $O/$TOP.sdf
write_db      $O/$TOP.db

puts "Done: reports in pnr/reports_$V, layout database in pnr/outputs_$V/$TOP.db"

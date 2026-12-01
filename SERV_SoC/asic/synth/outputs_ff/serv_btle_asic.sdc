# ####################################################################

#  Created by Genus(TM) Synthesis Solution 26.10-p002_1 on Mon Nov 23 19:55:49 EST 2026

# ####################################################################

set sdc_version 2.0

set_units -capacitance 1000fF
set_units -time 1000ps

# Set the current design
current_design serv_btle_asic

create_clock -name "clk" -period 83.333 -waveform {0.0 41.6665} [get_ports clk]
create_clock -name "rxclk" -period 15.625 -waveform {0.0 7.8125} [get_ports rxclk_in]
create_generated_clock -name "bb_clk" -divide_by 4     -source [get_ports rxclk_in]   [get_pins u_periph_u_bb/bb_clk] 
set_clock_transition 0.3 [get_clocks clk]
set_clock_transition 0.3 [get_clocks rxclk]
set_clock_transition 0.3 [get_clocks bb_clk]
set_load -pin_load 0.02 [get_ports rf_rstn]
set_load -pin_load 0.02 [get_ports rf_seln]
set_load -pin_load 0.02 [get_ports rf_sclk]
set_load -pin_load 0.02 [get_ports rf_mosi]
set_load -pin_load 0.02 [get_ports txd_out]
set_load -pin_load 0.02 [get_ports txclk_out]
set_load -pin_load 0.02 [get_ports uart_txd]
set_load -pin_load 0.02 [get_ports adc_sample]
set_load -pin_load 0.02 [get_ports adc_strobe]
set_load -pin_load 0.02 [get_ports {adc_dac[11]}]
set_load -pin_load 0.02 [get_ports {adc_dac[10]}]
set_load -pin_load 0.02 [get_ports {adc_dac[9]}]
set_load -pin_load 0.02 [get_ports {adc_dac[8]}]
set_load -pin_load 0.02 [get_ports {adc_dac[7]}]
set_load -pin_load 0.02 [get_ports {adc_dac[6]}]
set_load -pin_load 0.02 [get_ports {adc_dac[5]}]
set_load -pin_load 0.02 [get_ports {adc_dac[4]}]
set_load -pin_load 0.02 [get_ports {adc_dac[3]}]
set_load -pin_load 0.02 [get_ports {adc_dac[2]}]
set_load -pin_load 0.02 [get_ports {adc_dac[1]}]
set_load -pin_load 0.02 [get_ports {adc_dac[0]}]
set_load -pin_load 0.02 [get_ports led_r]
set_load -pin_load 0.02 [get_ports led_g]
set_load -pin_load 0.02 [get_ports led_b]
set_false_path -from [get_ports rst_n]
set_clock_groups -name "clock_groups_clk_to_rxclk_bb_clk" -asynchronous -group [get_clocks clk] -group [list \
  [get_clocks rxclk]  \
  [get_clocks bb_clk] ]
set_clock_gating_check -setup 0.0 
set_input_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_miso]
set_input_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_irq]
set_input_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports adc_comp]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_rstn]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_seln]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_sclk]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports rf_mosi]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports uart_txd]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports adc_sample]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports adc_strobe]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[11]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[10]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[9]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[8]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[7]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[6]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[5]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[4]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[3]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[2]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[1]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports {adc_dac[0]}]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports led_r]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports led_g]
set_output_delay -clock [get_clocks clk] -add_delay 5.0 [get_ports led_b]
set_output_delay -clock [get_clocks rxclk] -add_delay 2.0 [get_ports txd_out]
set_output_delay -clock [get_clocks rxclk] -add_delay 2.0 [get_ports txclk_out]
set_output_delay -clock [get_clocks rxclk] -clock_fall -add_delay 2.0 [get_ports txd_out]
set_output_delay -clock [get_clocks rxclk] -clock_fall -add_delay 2.0 [get_ports txclk_out]
set_input_transition 0.3 [get_ports rst_n]
set_input_transition 0.3 [get_ports rf_miso]
set_input_transition 0.3 [get_ports rf_irq]
set_input_transition 0.3 [get_ports adc_comp]
set_clock_uncertainty -setup 0.5 [get_clocks clk]
set_clock_uncertainty -hold 0.5 [get_clocks clk]
set_clock_uncertainty -setup 0.5 [get_clocks rxclk]
set_clock_uncertainty -hold 0.5 [get_clocks rxclk]
set_clock_uncertainty -setup 0.5 [get_clocks bb_clk]
set_clock_uncertainty -hold 0.5 [get_clocks bb_clk]

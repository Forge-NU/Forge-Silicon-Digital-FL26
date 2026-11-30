# constraints.sdc: timing constraints for serv_btle_asic (sky130, before clock-tree synthesis)

# ---- clocks ---------------------------------------------------------
# clk: 12 MHz system clock (CPU, bus, SPI, UART, timer, ADC logic)
create_clock -name clk   -period 83.333 [get_ports clk]
# rxclk: 64 MHz from the radio's LVDS clock output (lvds_tx and the DDR outputs)
create_clock -name rxclk -period 15.625 [get_ports rxclk_in]
# bb_clk: rxclk / 4 = 16 MHz, the output of bb_clkgen's 2-bit counter (BLE baseband)
create_generated_clock -name bb_clk -source [get_ports rxclk_in] -divide_by 4 \
    [get_pins u_periph/u_bb/bb_clk]

set_clock_uncertainty 0.5 [all_clocks]
set_clock_transition  0.3 [all_clocks]

# clk and the radio clocks are unrelated; every crossing goes through sync_cells.v
# (pulse2tog / tog2pulse / sync_2ff / rst_sync) or the PDU RAM, which firmware leaves alone
# while a packet is sent.
set_clock_groups -asynchronous -group {clk} -group {rxclk bb_clk}

# ---- inputs ---------------------------------------------------------
set_input_transition 0.3 [remove_from_collection [all_inputs] [get_ports {clk rxclk_in}]]
set_input_delay 5 -clock clk [get_ports {rf_miso rf_irq adc_comp}]
# rst_n is asynchronous (released through a 2-flop synchroniser)
set_false_path -from [get_ports rst_n]

# ---- outputs --------------------------------------------------------
set_load 0.02 [all_outputs]
set_output_delay 5 -clock clk [get_ports {rf_rstn rf_seln rf_sclk rf_mosi uart_txd \
    adc_sample adc_strobe adc_dac* led_r led_g led_b}]
# DDR outputs to the LVDS driver: data changes on both edges of rxclk.  2 ns budget for the
# board and the SN65LVDS049 on each half cycle.
set_output_delay 2 -clock rxclk             [get_ports {txd_out txclk_out}]
set_output_delay 2 -clock rxclk -clock_fall [get_ports {txd_out txclk_out}] -add_delay

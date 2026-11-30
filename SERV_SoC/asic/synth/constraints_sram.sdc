# constraints_sram.sdc: extra ports of serv_btle_asic_sram (read after constraints.sdc)
# Boot flash, SPI mode 0 at clk / 2.  Flash data out within ~8 ns of SCK falling.
set_input_delay  10 -clock clk [get_ports flash_miso]
set_output_delay  5 -clock clk [get_ports {flash_csn flash_sck flash_mosi}]

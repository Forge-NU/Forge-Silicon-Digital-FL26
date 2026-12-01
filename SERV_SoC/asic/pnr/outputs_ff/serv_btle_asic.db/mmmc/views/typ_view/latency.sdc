set_clock_latency -max  -rise 0.0174997  [get_clocks {bb_clk}]
set_clock_latency -source -early -max -rise  -0.634191 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -early -max -fall  -0.627305 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -late -max -rise  -0.634191 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -late -max -fall  -0.627305 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -early -max -rise  -0.456669 [get_ports {clk}] -clock clk 
set_clock_latency -source -early -max -fall  -0.426669 [get_ports {clk}] -clock clk 
set_clock_latency -source -late -max -rise  -0.456669 [get_ports {clk}] -clock clk 
set_clock_latency -source -late -max -fall  -0.426669 [get_ports {clk}] -clock clk 

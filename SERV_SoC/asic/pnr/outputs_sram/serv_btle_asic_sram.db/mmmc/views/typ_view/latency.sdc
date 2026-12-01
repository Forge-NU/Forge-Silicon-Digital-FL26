set_clock_latency -max  -rise 0.131956  [get_clocks {bb_clk}]
set_clock_latency -max  -fall 0.10744  [get_clocks {bb_clk}]
set_clock_latency -source -early -max -rise  -0.481606 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -early -max -fall  -0.49889 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -late -max -rise  -0.481606 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -late -max -fall  -0.49889 [get_ports {rxclk_in}] -clock rxclk 
set_clock_latency -source -early -max -rise  -0.394807 [get_ports {clk}] -clock clk 
set_clock_latency -source -early -max -fall  -0.382327 [get_ports {clk}] -clock clk 
set_clock_latency -source -late -max -rise  -0.394807 [get_ports {clk}] -clock clk 
set_clock_latency -source -late -max -fall  -0.382327 [get_ports {clk}] -clock clk 

# The 6809 core only changes state on the E and Q falls and its inputs are only sampled there. The two strobes are at
# least one 7.16 MHz clock = 11 clocks apart. Four clocks is a deliberately tight limit.
set_multicycle_path -from [get_keepers {*mc6809is:cpu|*}] -setup 4
set_multicycle_path -from [get_keepers {*mc6809is:cpu|*}] -hold 3
set_multicycle_path -to [get_keepers {*mc6809is:cpu|*}] -setup 4
set_multicycle_path -to [get_keepers {*mc6809is:cpu|*}] -hold 3

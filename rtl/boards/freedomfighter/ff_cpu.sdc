# The 6809 core only changes state on the E and Q falls and its inputs are only sampled there. The nearest
# two strobes (Q falls to E falls) are 3 PROM steps = 250 ns = 20 clocks apart.
# Four clocks is a deliberately tight limit.
set_multicycle_path -from [get_keepers {*mc6809is:u46|*}] -setup 4
set_multicycle_path -from [get_keepers {*mc6809is:u46|*}] -hold 3
set_multicycle_path -to [get_keepers {*mc6809is:u46|*}] -setup 4
set_multicycle_path -to [get_keepers {*mc6809is:u46|*}] -hold 3

# Same for the PIF CPU: its strobes are 250 ns apart too.
set_multicycle_path -from [get_keepers {*mc6809is:u4|*}] -setup 4
set_multicycle_path -from [get_keepers {*mc6809is:u4|*}] -hold 3
set_multicycle_path -to [get_keepers {*mc6809is:u4|*}] -setup 4
set_multicycle_path -to [get_keepers {*mc6809is:u4|*}] -hold 3

# Sound CPU: its strobes are 125 ns apart, 10 clocks.
set_multicycle_path -from [get_keepers {*mc6809is:u6|*}] -setup 4
set_multicycle_path -from [get_keepers {*mc6809is:u6|*}] -hold 3
set_multicycle_path -to [get_keepers {*mc6809is:u6|*}] -setup 4
set_multicycle_path -to [get_keepers {*mc6809is:u6|*}] -hold 3

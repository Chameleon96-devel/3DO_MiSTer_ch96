# The 50 MHz MADAM and 100 MHz DDR clocks stay timed together.
set_clock_groups -asynchronous -group [get_clocks {*|pll2|pll2_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase is selected by the dual-chip calibration sweep.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]
set_multicycle_path -to {*Hq2x*} -setup 4
set_multicycle_path -to {*Hq2x*} -hold 3

# MADAM loads DIV_Z and counts DIV_DELAY from 5 through 0 before
# consuming the combinational quotient, six CE_R ticks (12 clocks).
# Keep the matrix input and other MATH_M paths single-cycle.
set div_inputs [get_registers {*|MADAM:madam|MATH_DIV_N[*] *|MADAM:madam|MATH_DIV_Z[*]}]
set div_output [get_registers {*|MADAM:madam|MATH_M[*]}]
set_multicycle_path -from $div_inputs -to $div_output -setup 12
set_multicycle_path -from $div_inputs -to $div_output -hold 11

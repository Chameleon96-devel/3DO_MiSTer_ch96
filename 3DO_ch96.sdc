# The 50 MHz MADAM and 100 MHz DDR clocks stay timed together.
set_clock_groups -asynchronous -group [get_clocks {*|pll2|pll2_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase is selected by the dual-chip calibration sweep.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]

# The two dedicated divider operands feed only the signed quotient.
# MADAM snapshots both at MATRIX_WAIT1, then counts DIV_DELAY from 5
# down through 0 before sampling MATH_M (six CE_R ticks = 12 clocks).
# Register retiming is disabled so this boundary survives fitting.
set divide_src [get_registers {*|MADAM:madam|MATH_DIV_NUM[*]* *|MADAM:madam|MATH_DIV_Z[*]*}]
set divide_dst [get_registers {*|MADAM:madam|MATH_M[*]*}]
set_multicycle_path -from $divide_src -to $divide_dst -setup 12
set_multicycle_path -from $divide_src -to $divide_dst -hold 11

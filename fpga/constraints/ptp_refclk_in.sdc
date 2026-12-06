# The 10 MHz reference of eth0's PTP clock PLL (src/ptp_refclk.sv), on the PLL's reference input.
# Read before the PLL's own constraints (listed before ip/baseline_top/ptp_ref_pll.ip in
# baseline_a55.qsf). The reference comes from a mux in the fabric, not from a pin, so the PLL's
# IP creates no reference clock of its own; it takes this one as the master of its output
# clocks, 400 MHz among them. Without it the IP finds no master, or several (a clock a derived
# design puts on a header pin reaches the mux too), and creates no output clocks at all. A clock
# defined here also stops any such clock from going further.
create_clock -name ptp_ref_in -period 100.000 [get_pins -compatibility_mode {*ptp_ref_pll|altera_iopll_inst|tennm_ph2_iopll|ref_clk0}]

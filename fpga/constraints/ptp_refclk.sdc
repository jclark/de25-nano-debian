# Timing of the EMACs' PTP reference clock (src/ptp_refclk.sv), read after the IP constraint files
# (this file is listed last in baseline_a55.qsf). The PLL's clocks come from ptp_refclk_in.sdc and
# the PLL's IP. Nothing in the fabric is clocked by the PLL or by the 10 MHz pins: the PLL's
# output goes only through the controller's clock mux to the SoC, and the pins reach logic only
# as data, into the controller's synchronisers, and as the PLL's reference through the other mux.
if {[get_collection_size [get_clocks -nowarn {*ptp_ref_pll|altera_iopll_inst_outclk0}]] == 0} {
    post_message -type critical_warning "ptp_refclk.sdc: the PLL's 400 MHz clock was not created (see ptp_refclk_in.sdc)"
}

# The controller's asynchronous inputs, into the first stages of its synchronisers: the pins
# and the PLL's locked output.
set_false_path -to [get_registers {*u_ptp_refclk|m1[*]}]
set_false_path -to [get_registers {*u_ptp_refclk|lk[0]}]

# The returns on pins 2 and 4 are constant 0: no timing.
set_false_path -to [get_ports {jp1_2_gnd jp1_4_gnd jp2_2_gnd jp2_4_gnd}]

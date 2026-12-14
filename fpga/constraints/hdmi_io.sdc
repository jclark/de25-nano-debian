# Timing of the HDMI transmitter's inputs (ADV7513), read after the IP constraint files so that the
# pixel PLL's clock exists (see baseline_a55.qsf).
#
# The pixel clock leaves on hdmi_tx_clk, not inverted. The ADV7513 samples data, DE and the syncs
# on the rising edge of that clock and needs them stable 1.8 ns before it and 1.3 ns after it
# (datasheet: tVSU, tVHLD). These constraints make the build check that at the FPGA's pins.
# They do not know the board: the clock pin is in a 1.1 V bank and the data pins are 3.3 V, so
# the board has some extra delay in the clock line that no report shows. A build with about
# 3.8 ns before the edge and 1.9 ns after it at the pins gave a clean image (2026-11-13).
# Only the first synchroniser stage in each direction is asynchronous.
set_false_path -to [get_registers {*u_hdmi_clock|*req_meta}]
set_false_path -to [get_registers {*u_hdmi_clock|ack_meta[*]}]

# Both clocks reach the same pixel registers and pin, one at a time.
# Keep each data launch paired with its own forwarded clock.
set hdmi_video_pins [get_ports {hdmi_tx_d[*] hdmi_tx_de hdmi_tx_hs hdmi_tx_vs}]
foreach i {0 1} rate {148500 74250} {
    set pll($i) "u_baseline_top|hdmi_pll|altera_iopll_inst_outclk$i"
    set pin($i) hdmi_tx_clk_$rate
    set source [get_clocks $pll($i)]
    if {abs([get_clock_info -period $source] - 1.0e6/$rate) > 0.001} {
        error "Unexpected HDMI clock frequency on $pll($i)"
    }
    create_generated_clock -name $pin($i) -source [get_clock_info -targets $source] \
        -master_clock $pll($i) -add [get_ports {hdmi_tx_clk}]
    set_output_delay -clock $pin($i) -add_delay -max  1.8 $hdmi_video_pins
    set_output_delay -clock $pin($i) -add_delay -min -1.3 $hdmi_video_pins

    # Keep enable changes away from the sampling edge. Only the
    # register-to-pin paths are data paths. io.tcl checks both edges
    # at the AND gates themselves after routing.
    set_false_path -from [get_clock_info -targets $source] -to [get_ports {hdmi_tx_clk}]
    set_output_delay -clock $pin($i) -add_delay -min 0 [get_ports {hdmi_tx_clk}]
    set_output_delay -clock $pin($i) -add_delay -max 0 [get_ports {hdmi_tx_clk}]
}
set_clock_groups -logically_exclusive -group [list $pll(0) $pin(0)] -group [list $pll(1) $pin(1)]

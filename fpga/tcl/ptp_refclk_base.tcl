# The EMACs' PTP reference clock from the FPGA (src/ptp_refclk.sv), Platform Designer part in
# baseline_top.qsys:
#  - passes up fabric_subsys's ptp_ref_csr (the controller's registers; ptp_refclk_fabric.tcl);
#  - a PLL from 10 MHz to 400 MHz, the rate the SoC settings record for the MACs' PTP clock.
#    Its reference comes from the fabric (the controller's mux of the four header pins and
#    the board clock: pin 3 has no route to any PLL, and JP1 pin 1's only one is the system
#    PLL's), so the fitter
#    places it where a fabric-fed PLL fits. Its reset is exported: the controller holds it
#    while the mux changes and whenever the PLL is not wanted.
# Run after ptp_refclk_fabric.tcl:
#   qsys-script --quartus-project=top.qpf --system-file=baseline_top.qsys --script=ptp_refclk_base.tcl
package require qsys
proc setp {k v} { set_component_parameter_value $k $v }
proc mk {inst type} { add_component $inst ip/baseline_top/$inst.ip $type; load_component $inst }
proc done {inst} { save_component; reload_component_footprint $inst }

reload_component_footprint u_fabric_subsys
add_interface hdmi_select conduit end
set_interface_property hdmi_select EXPORT_OF u_fabric_subsys.hdmi_select
foreach {csr bus} {ptp_ref_csr avalon hdlcd_csr axi4lite} {
    add_interface $csr $bus master
    set_interface_property $csr EXPORT_OF u_fabric_subsys.$csr
}

mk ptp_ref_refclk altera_clock_bridge
setp EXPLICIT_CLOCK_RATE 10000000
setp NUM_CLOCK_OUTPUTS 1
done ptp_ref_refclk

mk ptp_ref_pll altera_iopll
setp gui_reference_clock_frequency 10.0
setp gui_operation_mode direct
setp gui_use_locked true
setp gui_number_of_clocks 1
setp gui_output_clock_frequency0 400.0
done ptp_ref_pll

add_connection ptp_ref_refclk.out_clk ptp_ref_pll.refclk

add_interface ptp_ref_in clock sink
set_interface_property ptp_ref_in EXPORT_OF ptp_ref_refclk.in_clk
add_interface ptp_ref_pll_reset reset sink
set_interface_property ptp_ref_pll_reset EXPORT_OF ptp_ref_pll.reset
add_interface ptp_ref_pll_clk clock source
set_interface_property ptp_ref_pll_clk EXPORT_OF ptp_ref_pll.outclk0
add_interface ptp_ref_pll_locked conduit end
set_interface_property ptp_ref_pll_locked EXPORT_OF ptp_ref_pll.locked
save_system
puts SAVED

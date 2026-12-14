# Platform Designer part of the HDMI video path, added to baseline_top.qsys:
#  - 148.5 and 74.25 MHz pixel clocks from one PLL fed by the board's 50 MHz CLOCK2_50;
#  - a read-only AXI4 port for the video block's reads from LPDDR4B (connected in lpddr4b.tcl).
# Run: qsys-script --quartus-project=top.qpf --system-file=baseline_top.qsys --script=hdmi_base.tcl
package require qsys
proc setp {k v} { set_component_parameter_value $k $v }
proc mk {inst type} { add_component $inst ip/baseline_top/$inst.ip $type; load_component $inst }
proc done {inst} { save_component; reload_component_footprint $inst }

mk hdmi_refclk altera_clock_bridge
setp EXPLICIT_CLOCK_RATE 50000000
setp NUM_CLOCK_OUTPUTS 1
done hdmi_refclk

mk hdmi_pll altera_iopll
setp gui_reference_clock_frequency 50.0
setp gui_operation_mode direct
setp gui_use_locked true
setp gui_number_of_clocks 2
setp gui_output_clock_frequency0 148.5
setp gui_output_clock_frequency1 74.25
done hdmi_pll

mk video_axi altera_axi_bridge
setp AXI_VERSION AXI4
setp DATA_WIDTH 256
setp ADDR_WIDTH 30
setp S0_ID_WIDTH 1
setp M0_ID_WIDTH 1
setp MAX_BURST_LENGTH_AXI4 16
setp USE_PIPELINE 1
setp ENABLE_AXI4_WRITE_ONLY_INTERFACE 0
done video_axi

add_connection hdmi_refclk.out_clk hdmi_pll.refclk
add_connection u_shell_subsys.system_reset_n hdmi_pll.reset
add_connection u_shell_subsys.system_clock video_axi.clk

add_interface hdmi_clk50 clock sink
set_interface_property hdmi_clk50 EXPORT_OF hdmi_refclk.in_clk
foreach i {0 1} {
    add_interface hdmi_pix_clk$i clock source
    set_interface_property hdmi_pix_clk$i EXPORT_OF hdmi_pll.outclk$i
}
add_interface hdmi_pll_locked conduit end
set_interface_property hdmi_pll_locked EXPORT_OF hdmi_pll.locked
add_interface hdmi_mem axi4 slave
set_interface_property hdmi_mem EXPORT_OF video_axi.s0
save_system
puts SAVED

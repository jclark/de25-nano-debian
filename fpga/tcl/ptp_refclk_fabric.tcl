# The EMACs' PTP reference clock from the FPGA (src/ptp_refclk.sv), Platform Designer part in
# fabric_subsys.qsys: an Avalon-MM bridge for the controller's registers behind the peripheral
# bridge on the SoC's lightweight HPS-to-FPGA bridge, at offset 0x10100 (32 bytes; 0x20010100
# from the SoC), beside Altera's own peripherals at 0x10000 to 0x1008f. Exported as ptp_ref_csr.
# Run: qsys-script --quartus-project=top.qpf --system-file=fabric_subsys.qsys --script=ptp_refclk_fabric.tcl
package require qsys
proc setp {k v} { set_component_parameter_value $k $v }

set bridge u_ptp_ref_bridge
add_component $bridge ip/fabric_subsys/ptp_ref_bridge.ip altera_avalon_mm_bridge
load_component $bridge
setp DATA_WIDTH 32
setp SYMBOL_WIDTH 8
setp ADDRESS_UNITS SYMBOLS
setp USE_AUTO_ADDRESS_WIDTH 0
setp ADDRESS_WIDTH 5
setp BURSTCOUNT_WIDTH 1
setp MAX_BURST_SIZE 1
setp MAX_PENDING_RESPONSES 1
setp PIPELINE_COMMAND 1
setp PIPELINE_RESPONSE 1
setp USE_RESPONSE 0
setp USE_WRITERESPONSE 0
setp LINEWRAPBURSTS 0
save_component
reload_component_footprint $bridge

add_connection u_system_clock.out_clk $bridge.clk
add_connection u_system_reset.out_reset $bridge.reset
add_connection u_peripherals_mm_bridge.m0 $bridge.s0
set_connection_parameter_value u_peripherals_mm_bridge.m0/$bridge.s0 baseAddress 0x00010100

add_interface ptp_ref_csr avalon master
set_interface_property ptp_ref_csr EXPORT_OF $bridge.m0

# HDLCD at 0x20010400, a 1 KiB AXI4-Lite register window on the same
# peripheral bus. The framebuffer uses the separate full AXI4 bridge.
add_component u_hdlcd_bridge ip/fabric_subsys/hdlcd_bridge.ip altera_axi_bridge
load_component u_hdlcd_bridge
setp AXI_VERSION AXI4-Lite
setp DATA_WIDTH 32
setp ADDR_WIDTH 10
save_component
reload_component_footprint u_hdlcd_bridge
add_connection u_system_clock.out_clk u_hdlcd_bridge.clk
add_connection u_system_reset.out_reset u_hdlcd_bridge.clk_reset
add_connection u_peripherals_mm_bridge.m0 u_hdlcd_bridge.s0
set_connection_parameter_value u_peripherals_mm_bridge.m0/u_hdlcd_bridge.s0 baseAddress 0x00010400
add_interface hdlcd_csr axi4lite master
set_interface_property hdlcd_csr EXPORT_OF u_hdlcd_bridge.m0

# One internal output for gpio-mux-clock. Only Bidir implements the
# direction register. With Output, reading GPIO debugfs makes Linux
# see an input and reject all subsequent writes to the clock select.
# Immediately after the PTP registers, before the HDLCD window.
add_component u_hdmi_select ip/fabric_subsys/hdmi_select.ip altera_avalon_pio
load_component u_hdmi_select
setp width 1
setp direction Bidir
setp generateIRQ false
setp resetValue 0
save_component
reload_component_footprint u_hdmi_select
add_connection u_system_clock.out_clk u_hdmi_select.clk
add_connection u_system_reset.out_reset u_hdmi_select.reset
add_connection u_peripherals_mm_bridge.m0 u_hdmi_select.s1
set_connection_parameter_value u_peripherals_mm_bridge.m0/u_hdmi_select.s1 baseAddress 0x00010120
add_interface hdmi_select conduit end
set_interface_property hdmi_select EXPORT_OF u_hdmi_select.external_connection
save_system
puts SAVED

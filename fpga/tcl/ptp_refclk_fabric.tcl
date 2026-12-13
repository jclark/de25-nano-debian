# eth0's PTP reference clock from the FPGA (src/ptp_refclk.sv), Platform Designer part in
# fabric_subsys.qsys: an Avalon-MM bridge for the controller's registers behind the peripheral
# bridge on the SoC's lightweight HPS-to-FPGA bridge, at offset 0x10100 (32 bytes; 0x20010100
# from the SoC), beside Altera's own peripherals at 0x10000 to 0x1008f. Exported as ptp_ref_csr.
# Run: qsys-script --quartus-project=top.qpf --system-file=fabric_subsys.qsys --script=ptp_refclk_fabric.tcl
package require qsys
proc setp {k v} { set_component_parameter_value $k $v }

# The display registers need the same bridge at 0x20010400, with a 1 KiB span.
foreach {name bits offset} {ptp_ref 5 0x00010100 hdlcd 10 0x00010400} {
    set bridge u_${name}_bridge
    add_component $bridge ip/fabric_subsys/${name}_bridge.ip altera_avalon_mm_bridge
    load_component $bridge
    setp DATA_WIDTH 32
    setp SYMBOL_WIDTH 8
    setp ADDRESS_UNITS SYMBOLS
    setp USE_AUTO_ADDRESS_WIDTH 0
    setp ADDRESS_WIDTH $bits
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
    set_connection_parameter_value u_peripherals_mm_bridge.m0/$bridge.s0 baseAddress $offset

    add_interface ${name}_csr avalon master
    set_interface_property ${name}_csr EXPORT_OF $bridge.m0
}
save_system
puts SAVED

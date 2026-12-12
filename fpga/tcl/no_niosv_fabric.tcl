# Takes out of fabric_subsys.qsys two parts of Altera's example design that nothing here uses,
# and that took 261 of the device's 358 M20K blocks between them:
#  - u_niosv_subsys: a Nios V soft processor that tests the bridges, with its own 256 KB
#    memory, a JTAG UART and a JTAG master; and its two ports to the top level, niosv_pio_in
#    and niosv_pio_out;
#  - u_onchip_memory: a 256 KB RAM, the only thing on the full HPS-to-FPGA bridge. The bridge
#    stays, with nothing on it: it is part of the SoC settings.
# The Nios V was the only thing asking on the FPGA-to-HPS bridge, which the SoC settings have
# switched on, and Quartus refuses a design that leaves it unconnected ("the interface
# fpga2hps is not connected"). So the fabric's end of that bridge, the AXI port of
# u_ace5lite_cache_coherency_translator, is exported as f2h_axi, and the top level ties it off:
# nothing ever asked, the answers kept by one register.
# The Nios V's other way into the SoC stays as it is, with nothing feeding it:
# u_f2sdram_adapter, which hdmi_base.tcl has already taken off the FPGA-to-SDRAM port.
# Run: qsys-script --quartus-project=top.qpf --system-file=fabric_subsys.qsys --script=no_niosv_fabric.tcl \
#        --search-path="custom_ip/**/*,$"
package require qsys
remove_interface niosv_pio_in
remove_interface niosv_pio_out
remove_instance u_niosv_subsys
remove_instance u_onchip_memory
add_interface f2h_axi axi4 slave
set_interface_property f2h_axi EXPORT_OF u_ace5lite_cache_coherency_translator.s_axi
save_system
puts SAVED

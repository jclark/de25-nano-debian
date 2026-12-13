# Takes the Nios V's two ports, niosv_pio_in and niosv_pio_out, out of baseline_top.qsys:
# fabric_subsys no longer has them (no_niosv_fabric.tcl). Passes up f2h_axi, the fabric's end
# of the FPGA-to-HPS bridge, and f2sdram, for the top level to tie off.
# Run after no_niosv_fabric.tcl:
#   qsys-script --quartus-project=top.qpf --system-file=baseline_top.qsys --script=no_niosv_base.tcl \
#        --search-path="custom_ip/**/*,$"
package require qsys
remove_interface niosv_pio_in
remove_interface niosv_pio_out
reload_component_footprint u_fabric_subsys
add_interface f2s_axi axi4 slave
set_interface_property f2s_axi EXPORT_OF u_shell_subsys.f2sdram
add_interface f2h_axi axi4 slave
set_interface_property f2h_axi EXPORT_OF u_fabric_subsys.f2h_axi
save_system
puts SAVED

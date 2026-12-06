# The system PLL (ip/shell_subsys/sys_pll.ip, in src/clocks_and_resets.sv) is fed from
# pll_refclk_100, which Altera's DE25-Nano port puts on PIN_V16: the board's 50 MHz CLOCK1_50.
# The PLL was left set up for a 100 MHz reference, so it multiplied by one and the "100 MHz"
# system clock (sys_clk_100, the design's MAIN_CLOCK) ran at 50 MHz. Set the reference to
# 50 MHz, keeping the output at 100 MHz: the VCO then runs at the 3200 MHz Altera's settings
# intended (50 MHz x 64), and the clock is what the design, its IP and its constraints assume.
# Run: qsys-script --quartus-project=top.qpf --system-file=ip/shell_subsys/sys_pll.ip --script=sys_pll.tcl
package require qsys
set i iopll_0
proc val {p} { global i; return [get_instance_parameter_value $i $p] }
if {![string equal [get_instances] $i]} { error "sys_pll.ip: expected one instance, $i; found [get_instances]" }
if {[val gui_reference_clock_frequency] != 100.0 || [val gui_output_clock_frequency0] != 100.0} {
    error "sys_pll.ip: expected 100 MHz in and out, found [val gui_reference_clock_frequency] in, [val gui_output_clock_frequency0] out"
}
set_instance_parameter_value $i gui_reference_clock_frequency 50.0
set_instance_parameter_value $i gui_output_clock_frequency0 100.0
if {[val gui_actual_output_clock_frequency0] != 100.0} {
    error "sys_pll.ip: output would be [val gui_actual_output_clock_frequency0] MHz, not 100"
}
save_system
puts "sys_pll: reference 50 MHz, output [val gui_actual_output_clock_frequency0] MHz"

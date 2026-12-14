# The gate must change while the PLL signal is low. Compare the two
# inputs at the AND gate. The OR and pin after it are common to both,
# so comparing early and late delays through them would count skew
# that cannot occur. For hold both paths start at the very same PLL
# edge. For setup retain the full uncertainty in the next rising edge.
proc gate_arrival {path side check index} {
    foreach_in_collection point [get_path_info -${side}_points $path] {
        set node [get_point_info -node $point]
        if {$node eq ""} continue
        set name [get_node_info -name $node]
        if {[string match "*|tennm_ph2_iopll|out_clk\\\[$index\\\]" $name]} {
            set start [get_point_info -total_delay $point]
        }
        if {[string match "*u_hdmi_clock|gated\\\[$index\\\]|data?" $name]} {
            set time [get_point_info -total_delay $point]
            if {$check eq "hold"} { return [expr {$time - $start}] }
            return $time
        }
    }
    error "Cannot locate HDMI gate $index on $side path"
}
proc check_gate {index rate check corner} {
    set latch [expr {$check eq "setup" ? "rise" : "fall"}]
    foreach edge {rise fall} {
        set paths [get_timing_paths -$check -detail full_path -npaths 1 \
            -from [get_registers {*u_hdmi_clock|*active}] \
            -${latch}_to_clock hdmi_tx_clk_$rate -${edge}_to [get_ports hdmi_tx_clk]]
        if {[get_collection_size $paths] != 1} { error "Missing HDMI gate $rate $check $edge" }
        foreach_in_collection path $paths {
            set enable [gate_arrival $path arrival $check $index]
            set clock [gate_arrival $path required $check $index]
            set margin [expr {$check eq "setup" ? $clock - $enable : $enable - $clock}]
            puts [format "HDMI gate %s %s %s %s margin %.3f ns" $rate $corner $check $edge $margin]
            if {$margin < 0.1} { error "HDMI gate margin below 100 ps" }
        }
    }
}

project_open top -revision baseline_a55
create_timing_netlist
read_sdc
# Also trace the clock's falling edge to the gate for the hold check.
foreach rate {148500 74250} {
    set_output_delay -clock hdmi_tx_clk_$rate -clock_fall -add_delay -min 0 [get_ports hdmi_tx_clk]
}
update_timing_netlist
set video [get_ports {hdmi_tx_d[*] hdmi_tx_de hdmi_tx_hs hdmi_tx_vs}]
foreach rate {148500 74250} {
  foreach check {setup hold} {
    report_timing -to_clock hdmi_tx_clk_$rate -to $video -$check -npaths 1 -detail full_path -file io_${check}_$rate.rpt
  }
}
foreach c [get_available_operating_conditions] {
  set_operating_conditions $c
  update_timing_netlist
  foreach i {0 1} rate {148500 74250} {
    foreach check {setup hold} {
      report_timing -to_clock hdmi_tx_clk_$rate -to $video -$check -npaths 27 -nworst 1 -detail summary \
          -file io_${check}_${rate}_$c.rpt
      check_gate $i $rate $check $c
    }
  }
}
project_close

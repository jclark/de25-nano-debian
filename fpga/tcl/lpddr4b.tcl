# LPDDR4B, the FPGA's 1 GiB. Terasic rev B, RTL_LPDDR4_AXI4_Test,
# EMIF_Qsys.emif_lpddr4b (despite the filename EMIF_Qsys_emif_ddr4a_0.ip),
# upgraded to Quartus 26.3. The other chip has a different DQ mapping.
package require qsys
add_component lpddr4b ip/baseline_top/lpddr4b.ip emif_io96b_lpddr4
load_component lpddr4b
foreach {key value} {
    INSTANCE_ID 1
    MEM_NUM_CHANNELS 1
    MEM_CHANNEL_DATA_DQ_WIDTH 32
    MEM_DIE_DENSITY_GBITS 4
    MEM_OPERATING_FREQ_MHZ_AUTOSET_EN false
    MEM_OPERATING_FREQ_MHZ 1066.667
    CTRL_DM_EN true
    CTRL_RD_DBI_EN true
    CTRL_SCRAMBLER_EN false
    PHY_REFCLK_FREQ_MHZ_AUTOSET_EN false
    PHY_REFCLK_ADVANCED_SELECT_EN true
    PHY_REFCLK_FREQ_MHZ 166.6667
    PHY_AC_PLACEMENT BOT
    ADV_CAL_ENABLE_REQ true
    ADV_CAL_ENABLE_WEQ true
    EX_DESIGN_GEN_SIM false
} {
    set_component_parameter_value $key $value
}
set_component_parameter_value PHY_SWIZZLE_MAP [join {
    PIN_SWIZZLE_CH0_DQS0=0,1,6,7,2,4,5,3;
    PIN_SWIZZLE_CH0_DQS1=15,14,8,9,13,12,10,11;
    PIN_SWIZZLE_CH0_DQS2=18,17,21,19,20,16,22,23;
    PIN_SWIZZLE_CH0_DQS3=26,28,27,29,25,24,31,30;
} ""]
set timing {
    MEM_TRFCPB_NS 90.0 MEM_TCCD_NS 16.0 MEM_TCMDCKE_NS 2.81
    MEM_TCKCKEH_NS 2.81 MEM_TZQCKE_NS 2.81 MEM_TESCKE_NS 2.81
    MEM_RD_POSTAMBLE_CYC 0 MEM_WR_POSTAMBLE_CYC 0 MEM_TRFCAB_NS 180.0
}
set keys {}
foreach {key value} $timing { lappend keys $key }
set_component_parameter_value JEDEC_OVERRIDE_TABLE_PARAM_NAME $keys
foreach {key value} $timing {
    set_component_parameter_value $key $value
}
save_component
reload_component_footprint lpddr4b

# The PHY has its own reference. Both AXI ports run on the system clock.
# s0_axi4_ctrl_ready is the EMIF's reset source for the memory port.
add_connection u_shell_subsys.system_clock lpddr4b.s0_axi4_clock_in
add_connection u_shell_subsys.system_clock lpddr4b.s0_axi4lite_clock
add_connection u_shell_subsys.system_reset_n lpddr4b.core_init_n
add_connection u_shell_subsys.system_reset_n lpddr4b.s0_axi4lite_reset_n

# Hold the reader and ID queues until the EMIF is ready. Synchronise
# release on the system clock. The AXI bridges and arbiter must start
# with the CPU. A bridge in reset can report ready and lose requests.
# The top level stalls all memory traffic during calibration.
add_component video_reset ip/baseline_top/video_reset.ip altera_reset_bridge
load_component video_reset
set_component_parameter_value ACTIVE_LOW_RESET 1
set_component_parameter_value SYNCHRONOUS_EDGES deassert
set_component_parameter_value NUM_RESET_OUTPUTS 1
save_component
reload_component_footprint video_reset
add_connection u_shell_subsys.system_clock video_reset.clk
add_connection u_shell_subsys.system_reset_n video_reset.in_reset
add_connection lpddr4b.s0_axi4_ctrl_ready video_reset.in_reset
add_connection u_shell_subsys.system_reset_n video_axi.clk_reset
add_interface video_reset_n reset source
set_interface_property video_reset_n EXPORT_OF video_reset.out_reset

# Platform Designer widens the CPU path and arbitrates the two AXI4
# managers. Preserve all eight CPU ID bits plus the source bit here.
# Export both ends so the top level can serialize IDs before the 7-bit
# EMIF port. The bridge pipelines commands and responses at 100 MHz.
add_component shared_axi ip/baseline_top/shared_axi.ip altera_axi_bridge
load_component shared_axi
set_component_parameter_value AXI_VERSION AXI4
set_component_parameter_value DATA_WIDTH 256
set_component_parameter_value ADDR_WIDTH 30
set_component_parameter_value S0_ID_WIDTH 9
set_component_parameter_value M0_ID_WIDTH 9
set_component_parameter_value MAX_BURST_LENGTH_AXI4 16
set_component_parameter_value USE_PIPELINE 1
save_component
reload_component_footprint shared_axi
add_connection u_shell_subsys.system_clock shared_axi.clk
add_connection u_shell_subsys.system_reset_n shared_axi.clk_reset
foreach host {u_fabric_subsys.h2f_mem video_axi.m0} {
    add_connection $host shared_axi.s0
    set_connection_parameter_value $host/shared_axi.s0 baseAddress 0x0
}
set_connection_parameter_value video_axi.m0/shared_axi.s0 arbitrationPriority 4
set_domain_assignment u_fabric_subsys.h2f_mem qsys_mm.responseFifoType EMBEDDED_MEMORY_BASED

add_interface shared axi4 master
set_interface_property shared EXPORT_OF shared_axi.m0
add_interface ram axi4 slave
set_interface_property ram EXPORT_OF lpddr4b.s0_axi4

add_interface ddrb_ref_clk clock sink
set_interface_property ddrb_ref_clk EXPORT_OF lpddr4b.ref_clk
foreach port {mem_0 mem_ck_0 mem_reset_n oct_0} {
    add_interface ddrb_$port conduit end
    set_interface_property ddrb_$port EXPORT_OF lpddr4b.$port
}
save_system

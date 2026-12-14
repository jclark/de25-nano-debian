# SoC-to-FPGA connections added to Altera's design. These are the SoC settings that the HPS
# image (phase 1, in the flash) fixes: a core image loads only on an HPS image with the same
# settings. They are the settings of the HPS image named in fpga/BOOT_NAME, and
# fpga/hps-settings.txt records them; apply.sh fails when they no longer agree.
#   EMAC0 PTP signals; UART0; I2C0 (the bus of the HDMI transmitter and the fan controller);
#   I2C_EMAC0 (header JP1); I2C_EMAC1 (header JP2); SPI masters 0 and 1 (on no pin of the
#   base's: for a derived design, through the hook, ext/logic.svh);
#   EMAC1, with nothing attached: routing it to the FPGA is what makes the SoC offer the
#   timestamp hubs' counter input from the FPGA (emac_timestamp_clk, emac_timestamp_data).
#   The base core ties both off; a derived design may drive the counter input.
#   The PTP reference clock input from the FPGA (emac_ptp_clk), for all three EMACs.
# Run: qsys-script --quartus-project=top.qpf --system-file=hps_subsys.qsys --script=hps_connections.tcl
package require qsys
load_component u_agilex_hps
set_component_parameter_value EMAC0_PTP true
set_component_parameter_value UART0_PinMuxing FPGA
set_component_parameter_value UART0_Mode No_flow_control
set_component_parameter_value I2C0_PinMuxing FPGA
set_component_parameter_value I2C0_Mode default
set_component_parameter_value I2CEMAC0_PinMuxing FPGA
set_component_parameter_value I2CEMAC0_Mode default
set_component_parameter_value SPIM0_PinMuxing FPGA
set_component_parameter_value SPIM0_Mode Single_slave_selects
set_component_parameter_value I2CEMAC1_PinMuxing FPGA
set_component_parameter_value I2CEMAC1_Mode default
set_component_parameter_value SPIM1_PinMuxing FPGA
set_component_parameter_value SPIM1_Mode Single_slave_selects
set_component_parameter_value EMAC1_PinMuxing FPGA
set_component_parameter_value EMAC1_Mode RGMII_with_MDIO
# The PTP reference clock input from the FPGA, one input for all the EMACs, offered only
# because an EMAC is routed to the FPGA. It only makes the input available: the MACs count
# their internal PTP clock until Linux sets ptp_clk_sel in the system manager's TSN_GLOBAL
# register, one bit for all of them (dwmac-socfpga does, when a MAC's device tree node has
# altr,f2h_ptp_ref_clk; it needs BL31 from de25-nano-u-boot 0.6 on). The base core gives
# the input the system clock, and its PLL's 400 MHz, made from a 10 MHz pin or the board
# clock, once U-Boot asks for it (src/ptp_refclk.sv): when "de25-fpga set emac0-clock" has
# turned it on, which also installs the overlay with the property.
set_component_parameter_value FPGA_EMAC_PTP_clk_en true
save_component
reload_component_footprint u_agilex_hps
foreach i [get_instance_interfaces u_agilex_hps] { puts "IF $i" }

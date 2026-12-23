// Hook: the declarations and logic of a derived design, included in the top-level module just
// before the system (baseline_top) is instantiated. A derived design replaces this file with
// its own, which must drive the three signals below.
//
// The file is read with `default_nettype none`: declare every wire, here, including those the
// derived design's ext/connections.svh uses. It may use the top level's ports and these signals:
//     sys_clk_100, sys_clk_100_reset_n   the 100 MHz system clock and its reset
//     jp1_14_ptp_trig                    the PPS input, which also goes to EMAC0
//     jp1_6_ptp_pps                      EMAC0's PPS output
//     jp1_1_10m, jp1_3_10m,              the 10 MHz inputs of EMAC0's PTP clock: read them,
//     jp2_1_10m, jp2_3_10m               never drive them
//     spim0_sclk, spim0_mosi,            the SoC's SPI master 0 (spi0 in the kernel's device
//     spim0_ss0_n, spim0_ss1_n           tree): its clock, data out and two chip selects
//     spim1_sclk, spim1_mosi,            (low when chosen), to put on pins of the derived
//     spim1_ss0_n, spim1_ss1_n           design's own; SPI master 1 (spi1) likewise
// The SPI masters' data inputs, spim0_miso and spim1_miso, are held high by the top level
// unless this file takes them: one that uses SPI master 0 has `define EXT_USES_SPIM0 and
// drives spim0_miso; SPI master 1 likewise, with EXT_USES_SPIM1 and spim1_miso.
// The EMACs' PTP reference clock (emac_ptp_ref_clk) is the base's: not this file's to drive.

// FPGA-to-SoC interrupt lines 0 to 30 (GIC SPI 49 + bit, level): none used. Bit 31 is reserved for HDLCD.
assign fpga2hps_interrupts = '0;

// The timestamp hubs' counter input: a running clock and a count of zero.
assign hub_cnt_clk = sys_clk_100;
assign hub_cnt     = 64'd0;

#!/bin/sh
# Exercise the HDLCD registers and the reader together at the board clocks.
set -eu
top=$(cd "$(dirname "$0")/../.." && pwd)
cd "$top"
obj=work/sim/hdlcd
mkdir -p "$obj"
verilator --lint-only -Wall fpga/src/hdlcd_regs.sv
verilator --lint-only -Wall fpga/src/hdmi_clock.sv
verilator --lint-only -Wall fpga/src/hdmi_scanout.sv fpga/sim/scanout_fixture.sv fpga/src/video_scanout.sv
verilator --binary --timing -j 4 --top-module tb_modes --Mdir "$obj" \
    fpga/sim/tb_modes.sv fpga/src/hdmi_clock.sv fpga/src/hdlcd_regs.sv fpga/src/hdmi_scanout.sv fpga/sim/scanout_fixture.sv fpga/src/video_scanout.sv
exec "$obj/Vtb_modes" "$@"

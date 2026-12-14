#!/bin/sh
# Exercise the HDLCD registers and the reader together at the board clocks.
set -eu
top=$(cd "$(dirname "$0")/../.." && pwd)
cd "$top"
obj=work/sim/hdlcd
mkdir -p "$obj"
for src in fpga/src/hdlcd_regs.sv fpga/src/hdmi_scanout.sv; do
    verilator --lint-only -Wall "$src"
done
verilator --binary --timing -j 4 --top-module tb_modes --Mdir "$obj" \
    fpga/sim/tb_modes.sv fpga/src/hdlcd_regs.sv fpga/src/hdmi_scanout.sv
exec "$obj/Vtb_modes" "$@"

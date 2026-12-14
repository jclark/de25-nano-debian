#!/bin/sh
# Optional AXI integration. Run from any directory with Verilator 5.
set -eu
cd "$(dirname "$0")/../.."
obj=work/sim/hdlcd-axi
mkdir -p "$obj"
rtl="fpga/src/hdlcd_regs.sv fpga/src/video_scanout.sv fpga/axi/axi_lite_regs.sv fpga/axi/hdlcd_axi.sv"
verilator --lint-only -Wall --top-module hdlcd_axi $rtl
# Also check reset and idle cycles with four-state signals when available.
if command -v iverilog >/dev/null && command -v vvp >/dev/null; then
    iverilog -g2012 -s tb_hdlcd_axi -o "$obj/axi.vvp" fpga/axi/tb_hdlcd_axi.sv $rtl
    vvp -n "$obj/axi.vvp" "$@"
fi
verilator --binary --timing -j 4 --top-module tb_hdlcd_axi --Mdir "$obj" fpga/axi/tb_hdlcd_axi.sv $rtl
exec "$obj/Vtb_hdlcd_axi" "$@"

#!/bin/sh
# Run in lean/. Keep the kernel tree read-only.
set -eu
linux=${LINUX_SRC:-../work/linux}
obj=.lake/driver
mkdir -p "$obj"
python3 linux/callbacks.py "$linux" "${KCONFIG:-../out/kernel/config}" > "$obj/callbacks.c"
cc -std=gnu11 -Wall -Werror -Ilinux -I"$linux/include" \
    -I"$linux/drivers/gpu/drm/arm" -c "$obj/callbacks.c" -o "$obj/callbacks.o"
# Verilator treats callbacks.o as a link flag, outside make's dependency list.
# Relink on every run so a kernel change is always exercised.
rm -f "$obj/Vhdlcd_axi"
verilator -j 4 --cc --exe --build --top-module hdlcd_axi --Mdir "$obj" \
    ../fpga/axi/axi_lite_regs.sv ../fpga/src/hdlcd_regs.sv ../fpga/axi/hdlcd_axi.sv \
    ../fpga/src/video_scanout.sv "$PWD/linux/bus.cpp" "$PWD/$obj/callbacks.o"

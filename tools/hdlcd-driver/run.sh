#!/bin/sh
# Exercise the Linux HDLCD callbacks against the portable RTL on the host.
set -eu
cd "$(dirname "$0")/../.."
src=tools/hdlcd-driver
obj=work/sim/hdlcd-driver
linux=${LINUX_SRC:-work/linux}
config=${KCONFIG:-out/kernel/config}
if [ ! -f "$linux/drivers/gpu/drm/arm/hdlcd_crtc.c" ] || [ ! -f "$config" ]; then
    echo "Run kernel/build.sh first or set LINUX_SRC and KCONFIG." >&2
    exit 1
fi
mkdir -p "$obj"
python3 "$src/callbacks.py" "$linux" "$config" > "$obj/callbacks.c"
cc -std=gnu11 -Wall -Werror -I"$src" -I"$linux/include" \
    -I"$linux/drivers/gpu/drm/arm" -c "$obj/callbacks.c" -o "$obj/callbacks.o"
# Verilator treats callbacks.o as a link flag, outside make's dependency list.
# Relink on every run so a kernel change is always exercised.
rm -f "$obj/Vhdlcd_axi"
verilator -j 4 --cc --exe --build --top-module hdlcd_axi --Mdir "$obj" \
    fpga/axi/axi_lite_regs.sv fpga/src/hdlcd_regs.sv fpga/axi/hdlcd_axi.sv \
    fpga/src/video_scanout.sv "$PWD/$src/bus.cpp" "$PWD/$obj/callbacks.o"

trace() {
    log="$obj/$1x$2-$3-$4${5:+-late}.trace"
    "$obj/Vhdlcd_axi" "$@" > "$log"
    python3 "$src/check.py" "$@" < "$log"
}
for khz in 148500 74250; do
    trace 128 7 0 "$khz"
    trace 191 8 1 "$khz"
    trace 513 3 2 "$khz"
    trace 257 5 3 "$khz"
    trace 257 5 3 "$khz" delay
done

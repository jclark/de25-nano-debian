#!/bin/sh
# Build the device tree overlay for a core image.
#
# Usage, from anywhere:  fpga/overlay/build.sh [OUT [NAME BOOT [FRAGMENT.dtso...]]]
#   OUT       the overlay (default out/fpga/base/fpga.dtbo at the top of the repository)
#   NAME      the core's name (default base)
#   BOOT      the name of the HPS image the core loads on (default: the name in
#             fpga/BOOT_NAME)
#   FRAGMENT  a derived design's device tree source, added after the base's
#
# The overlay is the base's template, the fragments, and two properties in /chosen that tell
# Linux which core is running: de25-nano,core and de25-nano,boot. U-Boot applies the overlay
# only when the core image has loaded.
#
# The frame buffer's address and size are taken from src/hdmi_scanout.sv, the logic that reads
# it, so the overlay cannot disagree with the design.
#
# Needs dtc (Debian/Ubuntu package device-tree-compiler), sed and a POSIX shell.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
top=$(dirname "$here")
sv=$top/src/hdmi_scanout.sv
out=${1:-$(dirname "$top")/out/fpga/base/fpga.dtbo}
name=${2:-base}
boot=${3:-$(cat "$top/BOOT_NAME")}
if [ $# -ge 3 ]; then shift 3; else set --; fi

fail() { echo "overlay/build.sh: $*" >&2; exit 1; }

# One value from the Verilog: the text after "NAME =" up to the next , ; or space.
sv_value() {
    v=$(sed -n "s/.*\\<$1[[:space:]]*=[[:space:]]*\\([^,; ]*\\).*/\\1/p" "$sv" | head -n 1)
    [ -n "$v" ] || fail "$1 not found in $sv"
    echo "$v"
}

# FB_BASE is the byte address on the HPS side of the bridge.
base_sv=$(sv_value FB_BASE)
case $base_sv in
    "32'h"*) base_hex=$(echo "${base_sv#32\'h}" | tr -d _ | tr A-F a-f) ;;
    *) fail "FB_BASE in $sv is '$base_sv', expected the form 32'hXXXX_XXXX" ;;
esac
width=$(sv_value H_ACTIVE)
height=$(sv_value V_ACTIVE)
case $width$height in *[!0-9]*) fail "H_ACTIVE or V_ACTIVE is not a plain number" ;; esac

# The top level must use the module's default address, or this file is wrong. The top level's
# instance of the module is in top-level.patch.
if grep -q 'hdmi_scanout[[:space:]]*#' "$top/top-level.patch"; then
    fail "the top level overrides hdmi_scanout's parameters; teach this script to read them"
fi

bytes_per_pixel=4                               # x8r8g8b8, fixed in hdmi_scanout.sv
stride=$((width * bytes_per_pixel))
frame=$((stride * height))
size=$(sv_value FB_SIZE)
case $size in *[!0-9]*) fail "FB_SIZE is not a plain number" ;; esac
# The coherent pool allocates each buffer in a power-of-two number of pages.
alloc=4096
while [ "$alloc" -lt "$frame" ]; do alloc=$((alloc * 2)); done
[ "$size" -ge $((2 * alloc)) ] && [ $((size % 4096)) -eq 0 ] &&
    [ $((0x$base_hex % 4096)) -eq 0 ] || fail "need a page-aligned pool for at least two frames"
# The memory port uses the low 30 bits. Require the entire picture to
# fit in the first bridge window, starting on a 32-byte word.
base=$((0x$base_hex))
[ $((base >> 30)) -eq 1 ] && [ $((base % 32)) -eq 0 ] &&
    [ $((base + size)) -le $((2 << 30)) ] || fail "frame buffer outside LPDDR4B or unaligned"

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
sed -e "s/@FB_UNIT@/$base_hex/g" \
    -e "s/@FB_BASE@/0x$base_hex/g" \
    -e "s/@FB_SIZE@/$(printf '0x%x' "$size")/g" \
    "$here/de25-nano-base.dtso.in" > "$tmp"
if grep -n '@[A-Z_]*@' "$tmp" >&2; then fail "a name in the template was not filled in"; fi
for f in "$@"; do
    [ -f "$f" ] || fail "no $f"
    { printf '\n/* From %s */\n' "${f##*/}"; grep -v -e '^/dts-v1/;' -e '^/plugin/;' "$f"; } >> "$tmp"
done
# Which core image this overlay belongs to, for de25-fpga.
printf '\n&{/chosen} {\n\tde25-nano,core = "%s";\n\tde25-nano,boot = "%s";\n};\n' "$name" "$boot" >> "$tmp"

mkdir -p "$(dirname "$out")"
# The two checks switched off cannot work in an overlay: dtc does not see the
# cell sizes of the nodes the fragments are applied to.
dtc -@ -W no-ranges_format -W no-avoid_default_addr_size -I dts -O dtb -o "$out" "$tmp"
echo "$out: core $name on boot $boot; HDLCD ${width}x${height} at 0x$base_hex, $size bytes in LPDDR4B"

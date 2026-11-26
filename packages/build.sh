#!/bin/sh
# Build Task P: the Debian packages for what is not in the Debian archive. See packages/README.md.
#
# Usage: packages/build.sh
# Output, in out/packages/:
#   de25-nano-fpga-tools_<version>_all.deb         de25-fpga, the fan and HDMI scripts
#   de25-nano-u-boot_<version>_arm64.deb           u-boot.itb and boot.scr, for the SD card
#   de25-nano-archive-keyring_<version>_all.deb    the APT archive's key and source
#   linux-image-de25-nano_<version>_arm64.deb      depends on the kernel of Task K
#   de25-nano-hps-image-base_<version>_arm64.deb   the HPS image for the flash
#   de25-nano-core-base_<version>_arm64.deb        the base core image and its overlay
#   de25-nano-hps-image-base_<version>.hps.jic     that HPS image, for writing over JTAG
# Needs: dpkg-deb and mkimage (Debian and Ubuntu: packages dpkg and u-boot-tools), or else
#        Docker; out/u-boot/u-boot.itb (Task B) for the second; out/kernel (Task K) for the
#        fourth; out/fpga/base (Task F) for the last three. Without Task F only the first
#        four are made. The keyring package is made only when
#        packages/archive-keyring/de25-nano-archive.asc is there.
#
# The versions are in packages/VERSIONS. An HPS image package that is already in out/packages
# with the version named there is kept, not made again: a rebuild gives an HPS image that
# differs in a few bytes, and boards whose flash holds the old one would be told to write it
# again for nothing. Raise HPS_IMAGE_VERSION when the SoC settings, the SPL or the Quartus
# version change; REBUILD_HPS_IMAGE=1 makes it again regardless. The first time after the
# boot package was split (release 0.2), the HPS image is taken from the boot package of the
# same version, de25-nano-boot-<name>_<version>_arm64.deb, if out/packages has it.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
out=$top/out/packages
fail() { echo "packages/build.sh: $*" >&2; exit 1; }
[ $# -eq 0 ] || { sed -n '2,25p' "$0"; exit 2; }
. "$top/packages/VERSIONS"
boot=$(cat "$top/fpga/BOOT_NAME")
mkdir -p "$out"
# With dpkg-deb and mkimage on this machine, run here; otherwise in Task I's container.
if command -v dpkg-deb >/dev/null && command -v mkimage >/dev/null; then
    inner() { sh "$top/packages/inner.sh" "$@"; }
else
    docker build -q -t de25-nano-sdimage "$top/sdimage" >/dev/null
    inner() {
        docker run --rm --user "$(id -u):$(id -g)" -v "$top":"$top" \
            de25-nano-sdimage sh "$top/packages/inner.sh" "$@"
    }
fi

rm -f "$out"/de25-nano-fpga-tools_*.deb
inner tools "$TOOLS_VERSION" "$out"

itb=$top/out/u-boot/u-boot.itb
[ -f "$itb" ] || fail "no $itb: build Task B first (u-boot/build.sh)"
rm -f "$out"/de25-nano-u-boot_*.deb
inner u-boot "$UBOOT_VERSION" "$itb" "$out"

key=$top/packages/archive-keyring/de25-nano-archive.asc
rm -f "$out"/de25-nano-archive-keyring_*.deb
if [ -f "$key" ]; then
    inner keyring "$KEYRING_VERSION" "$key" "$out"
else
    echo "packages/build.sh: no $key: the keyring package is not made"
fi

kdeb=$(ls "$top"/out/kernel/linux-image-*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$kdeb" ] || fail "no kernel package in out/kernel: build Task K first (kernel/build.sh)"
rm -f "$out"/linux-image-de25-nano_*.deb
inner kernel "$kdeb" "$out"

f=$top/out/fpga/base
if [ -n "${NOFPGA:-}" ] || [ ! -f "$f/hps.rpd" ] || [ ! -f "$f/fpga.rbf" ] || [ ! -f "$f/fpga.dtbo" ]; then
    echo "packages/build.sh: without Task F (NOFPGA is set, or there is no out/fpga/base): the core and HPS image packages are not made"
    ls -l "$out"
    exit 0
fi

deb=$out/de25-nano-hps-image-${boot}_${HPS_IMAGE_VERSION}_arm64.deb
jic=$out/de25-nano-hps-image-${boot}_$HPS_IMAGE_VERSION.hps.jic
old=$out/de25-nano-boot-${boot}_${HPS_IMAGE_VERSION}_arm64.deb
oldjic=$out/de25-nano-boot-${boot}_$HPS_IMAGE_VERSION.hps.jic
if [ -f "$deb" ] && [ -z "${REBUILD_HPS_IMAGE:-}" ]; then
    echo "packages/build.sh: $deb is kept (see the top of this script)"
elif [ -f "$old" ] && [ -f "$oldjic" ] && [ -z "${REBUILD_HPS_IMAGE:-}" ]; then
    echo "packages/build.sh: the HPS image is taken from $old (see the top of this script)"
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    dpkg-deb --fsys-tarfile "$old" | tar -xO "./usr/lib/de25-nano/boot/$boot/hps.rpd" > "$tmp/hps.rpd"
    [ -s "$tmp/hps.rpd" ] || fail "no hps.rpd in $old"
    rm -f "$out"/de25-nano-hps-image-"${boot}"_*.deb "$out"/de25-nano-hps-image-"${boot}"_*.hps.jic
    inner hps-image "$boot" "$HPS_IMAGE_VERSION" "$tmp/hps.rpd" "$out"
    cp "$oldjic" "$jic"
else
    rm -f "$out"/de25-nano-hps-image-"${boot}"_*.deb "$out"/de25-nano-hps-image-"${boot}"_*.hps.jic
    inner hps-image "$boot" "$HPS_IMAGE_VERSION" "$f/hps.rpd" "$out"
    # The same HPS image in the form Altera's programmer takes, kept beside the package it
    # belongs to; a release carries it (flash-jtag.md).
    cp "$f/hps.jic" "$jic"
fi

rm -f "$out"/de25-nano-core-base_*.deb
DESCRIPTION="The base core: the PTP clock's pulse-per-second input and output, a UART, two I2C
buses and two SPI masters on the GPIO headers, the fan controller, and HDMI output from a
frame buffer." "$top/packages/mkdeb-core" base "$CORE_BASE_VERSION" "$f" "$out"
ls -l "$out"

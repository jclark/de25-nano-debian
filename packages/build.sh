#!/bin/sh
# Build Task P: the Debian packages for what is not in the Debian archive. See packages/README.md.
#
# Usage: packages/build.sh [PACKAGE...]
#   PACKAGE: tools, u-boot, keyring, kernel, hps-image or core; all of them when none is named.
#   "make <package>-package" runs this for one package (Makefile).
# Output, in out/packages:
#   de25-nano-fpga-tools_<version>_all.deb         de25-fpga, the fan and HDMI scripts
#   de25-nano-u-boot_<version>_arm64.deb           u-boot.itb and boot.scr, for the SD card
#   de25-nano-archive-keyring_<version>_all.deb    the APT archive's key and source
#   linux-image-de25-nano_<version>_arm64.deb      depends on the kernel of Task K
#   linux-headers-de25-nano_<version>_arm64.deb    depends on that kernel's headers
#   de25-nano-hps-image-base_<version>_arm64.deb   the HPS image for the flash
#   de25-nano-core-base_<version>_arm64.deb        the base core image and its overlay
#   de25-nano-hps-image-base_<version>.hps.jic     that HPS image, for writing over JTAG
# Needs: dpkg-deb and mkimage (Debian and Ubuntu: packages dpkg and u-boot-tools), or else
#        Docker; out/u-boot/u-boot.itb (Task B) for the second; out/kernel (Task K) for the
#        fourth and fifth; out/fpga/base (Task F) for the last three. Without Task F only the
#        first five are made (a named hps-image or core then fails). The keyring package is made
#        only when packages/archive-keyring/de25-nano-archive.asc is there.
#
# The versions are in packages/VERSIONS. An HPS image package that is already in out/packages
# with the version named there is kept, not made again: a rebuild gives an HPS image that
# differs in a few bytes, and boards whose flash holds the old one would be told to write it
# again for nothing. Raise HPS_IMAGE_VERSION when the SoC settings, the SPL or the Quartus
# version change; REBUILD_HPS_IMAGE=1 makes it again regardless. A kept one must carry the
# HPS IO hash of the core being packaged, and have its .hps.jic beside it.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
out=$top/out/packages
fail() { echo "packages/build.sh: $*" >&2; exit 1; }
for p in "$@"; do
    case $p in tools|u-boot|keyring|kernel|hps-image|core) ;; *) sed -n '2,27p' "$0"; exit 2 ;; esac
done
only=$*
want() { [ -z "$only" ] || case " $only " in *" $1 "*) ;; *) return 1 ;; esac; }
. "$top/packages/VERSIONS"
boot=$(cat "$top/fpga/BOOT_NAME")
mkdir -p "$out"
# With dpkg-deb, mkimage and dtc on this machine, run here; otherwise in Task I's container.
if command -v dpkg-deb >/dev/null && command -v mkimage >/dev/null && command -v dtc >/dev/null; then
    inner() { sh "$top/packages/inner.sh" "$@"; }
else
    docker build -q --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" -t de25-nano-sdimage "$top/sdimage" >/dev/null
    inner() {
        docker run --rm --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" --user "$(id -u):$(id -g)" -v "$top":"$top" \
            de25-nano-sdimage sh "$top/packages/inner.sh" "$@"
    }
fi

if want tools; then
    rm -f "$out"/de25-nano-fpga-tools_*.deb
    inner tools "$TOOLS_VERSION" "$out"
fi

if want u-boot; then
    itb=$top/out/u-boot/u-boot.itb
    [ -f "$itb" ] || fail "no $itb: build Task B first (u-boot/build.sh)"
    rm -f "$out"/de25-nano-u-boot_*.deb
    inner u-boot "$UBOOT_VERSION" "$itb" "$out"
fi

if want keyring; then
    key=$top/packages/archive-keyring/de25-nano-archive.asc
    rm -f "$out"/de25-nano-archive-keyring_*.deb
    if [ -f "$key" ]; then
        inner keyring "$KEYRING_VERSION" "$key" "$out"
    else
        echo "packages/build.sh: no $key: the keyring package is not made"
    fi
fi

if want kernel; then
    kdeb=$(ls "$top"/out/kernel/linux-image-*_arm64.deb 2>/dev/null | head -n 1)
    [ -n "$kdeb" ] || fail "no kernel package in out/kernel: build Task K first (kernel/build.sh)"
    hdeb=$(ls "$top"/out/kernel/linux-headers-*_arm64.deb 2>/dev/null | head -n 1)
    [ -n "$hdeb" ] || fail "no headers package in out/kernel: build Task K again (kernel/build.sh)"
    rm -f "$out"/linux-image-de25-nano_*.deb "$out"/linux-headers-de25-nano_*.deb
    inner kernel "$kdeb" "$out"
    inner headers "$hdeb" "$out"
fi

if ! want hps-image && ! want core; then
    ls -l "$out" 2>/dev/null || :
    exit 0
fi
f=$top/out/fpga/base
if [ -n "${NOFPGA:-}" ] || [ ! -f "$f/hps.rpd" ] || [ ! -f "$f/fpga.rbf" ] || [ ! -f "$f/fpga.dtbo" ]; then
    [ -z "$only" ] || fail "without Task F (NOFPGA is set, or there is no out/fpga/base) there is no $only package"
    echo "packages/build.sh: without Task F (NOFPGA is set, or there is no out/fpga/base): the core and HPS image packages are not made"
    ls -l "$out" 2>/dev/null || :
    exit 0
fi

if want hps-image; then
    deb=$out/de25-nano-hps-image-${boot}_${HPS_IMAGE_VERSION}_arm64.deb
    jic=$out/de25-nano-hps-image-${boot}_$HPS_IMAGE_VERSION.hps.jic
    if [ -f "$deb" ] && [ -z "${REBUILD_HPS_IMAGE:-}" ]; then
        echo "packages/build.sh: $deb is kept (see the top of this script)"
        [ -f "$jic" ] || fail "no $jic beside it, which a release carries: put it there, or REBUILD_HPS_IMAGE=1"
        # The kept HPS image must be one the core being packaged loads on: if not, the SoC
        # settings have changed and HPS_IMAGE_VERSION was not raised.
        inner hps-check "$deb" "$f/fpga.rbf"
    else
        rm -f "$out"/de25-nano-hps-image-"${boot}"_*.deb "$out"/de25-nano-hps-image-"${boot}"_*.hps.jic
        inner hps-image "$boot" "$HPS_IMAGE_VERSION" "$f/hps.rpd" "$out"
        # The same HPS image in the form Altera's programmer takes, kept beside the package it
        # belongs to; a release carries it (flash-jtag.md).
        cp "$f/hps.jic" "$jic"
    fi
fi

if want core; then
    rm -f "$out"/de25-nano-core-base_*.deb
    DESCRIPTION="The base core: the PTP clock's pulse-per-second input and output, a UART and
two I2C buses on the GPIO headers, the fan controller, and HDMI output from a frame buffer." "$top/packages/mkdeb-core" base "$CORE_BASE_VERSION" "$f" "$out"
fi
# || : packages made in parallel (make -j) may come and go while this lists them.
ls -l "$out" 2>/dev/null || :

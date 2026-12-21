#!/bin/sh
# Upgrade an earlier release's card to new packages, in an arm64 chroot made from its image,
# and check the result: the way to test a release's packages on old cards without a board.
#
# Usage: sdimage/upgrade-test.sh [OLD-IMAGE [DEBS]]      (make upgrade-test)
#   OLD-IMAGE  an earlier release's card image, .img or .img.xz (default: release v0.2's,
#              from out/release-v0.2/, downloaded from the release if it is not there)
#   DEBS       a directory of the new .deb files (default: this repository's set, by name,
#              from out/packages and out/kernel, as packages/release.sh chooses them)
#
# Each way of upgrading starts from a fresh copy of the old card, with its FAT partition
# mounted at /boot/firmware, and its own /dev with no flash device:
#   documented         as install.md says: the keyring package, linux-image-de25-nano, full-upgrade;
#                      then autoremove, and the old kernel removed
#   full-upgrade-only  full-upgrade without installing linux-image-de25-nano first
#   by-hand            apt install of all the .deb files
#   selected           the base core selected first, with the old tools (if the card has it)
#   no-fpga            the FPGA packages removed first, then only linux-image-de25-nano
#   upgrade-only       apt upgrade rather than full-upgrade, then full-upgrade
# After each: dpkg has nothing half done; every boot menu entry finds the board's device
# tree under altera/ (through dtb-link's link for old kernels); the card has the U-Boot
# package's u-boot.itb and boot.scr; de25-fpga status. Ends with "RESULT: all checks passed".
#
# Needs Docker (a privileged container: it mounts in the chroot), and qemu-user binfmt for
# aarch64 on a host that is not arm64. No network: the chroot has no Debian archive, so the
# packages must need nothing from Debian that the old card does not have. A few minutes.
# Logs in work/upgrade-test/logs/.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "sdimage/upgrade-test.sh: $*" >&2; exit 1; }
[ $# -le 2 ] || { sed -n '2,27p' "$0"; exit 2; }
w=$top/work/upgrade-test
rm -rf "$w"; mkdir -p "$w/in" "$w/debs" "$w/logs"

old=${1:-$top/out/release-v0.2/de25-nano-v0.2.img.xz}
if [ ! -f "$old" ] && [ -z "${1:-}" ]; then
    mkdir -p "${old%/*}"
    gh release download v0.2 -R jclark/de25-nano-debian -p "${old##*/}" -D "${old%/*}" ||
        fail "cannot download ${old##*/}"
fi
[ -f "$old" ] || fail "no $old"
case $old in *.xz) xz -dc "$old" > "$w/in/card.img" ;; *) cp "$old" "$w/in/card.img" ;; esac

if [ -n "${2:-}" ]; then
    cp "$2"/*.deb "$w/debs/"
    # Not the headers: a card does not have them, and they need gcc from Debian's archive,
    # which the test leaves out.
    rm -f "$w"/debs/linux-headers-*.deb
else
    . "$top/packages/VERSIONS"
    o=$top/out/packages; boot=$(cat "$top/fpga/BOOT_NAME")
    for f in "$o/de25-nano-fpga-tools_${TOOLS_VERSION}_all.deb" "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" \
             "$o/de25-nano-archive-keyring_${KEYRING_VERSION}_all.deb" \
             "$o/de25-nano-hps-image-${boot}_${HPS_IMAGE_VERSION}_arm64.deb" "$o/de25-nano-core-base_${CORE_BASE_VERSION}_arm64.deb"; do
        [ -f "$f" ] || fail "no $f: make packages"
        cp "$f" "$w/debs/"
    done
    cp "$o"/linux-image-de25-nano_*_arm64.deb "$top"/out/kernel/linux-image-*_arm64.deb "$w/debs/" || fail "no kernel packages: make packages"
fi

docker build -q --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" -t de25-nano-sdimage "$top/sdimage" >/dev/null
docker run --rm --platform "linux/$(uname -m | sed -e s/x86_64/amd64/ -e s/aarch64/arm64/)" --privileged -v "$w/in":/in:ro -v "$w/debs":/debs:ro -v "$w/logs":/out \
    -v "$top/sdimage/upgrade/inner.sh":/inner.sh:ro de25-nano-sdimage sh /inner.sh

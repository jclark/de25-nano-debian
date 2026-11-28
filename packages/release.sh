#!/bin/sh
# Collect the files of a release in out/release-<version>/, from what is already built.
#
# Usage: packages/release.sh VERSION        (as in the tag: v0.2)
#
#   de25-nano-<version>.img.xz                the card image
#   linux-image-..._arm64.deb                 the kernel package
#   de25-nano-*.deb, linux-image-de25-nano_*  the packages of Task P
#   de25-nano-hps-image-<name>_<v>.hps.jic    the HPS image for Altera's programmer (flash-jtag.md)
#   config-<release>, Module.symvers-<release>   for building a module for this kernel
#   SHA256SUMS
# NOTES.md, the text of the release, is written by hand; one that is already there is kept.
#
# The files are the ones the image was made from: run it after "make test". It stops first if
# a package's sources have changed since the previous release and its version has not
# (packages/check-versions.sh).
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "packages/release.sh: $*" >&2; exit 1; }
[ $# -eq 1 ] || { sed -n '2,16p' "$0"; exit 2; }
version=$1
case $version in v[0-9]*) ;; *) fail "the version is written as in the tag: v0.2" ;; esac
# Every package whose sources have changed since the previous release has a new version.
VERSION=$version sh "$top/packages/check-versions.sh" || exit 1
img=$top/out/sdimage/de25-nano.img
[ -f "$img" ] || fail "no $img"
kdeb=$(ls "$top"/out/kernel/linux-image-*_arm64.deb | head -n 1)
krel=$(dpkg-deb -f "$kdeb" Package | sed 's/^linux-image-//')
boot=$(cat "$top/fpga/BOOT_NAME")
. "$top/packages/VERSIONS"
keyring=$top/out/packages/de25-nano-archive-keyring_${KEYRING_VERSION}_all.deb
[ -f "$keyring" ] || fail "no $keyring: the archive's key is not in packages/archive-keyring/"
kmeta=$(ls "$top"/out/packages/linux-image-de25-nano_*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$kmeta" ] || fail "no linux-image-de25-nano package in out/packages"
want="$(dpkg-deb -f "$kdeb" Package) (= $(dpkg-deb -f "$kdeb" Version))"
[ "$(dpkg-deb -f "$kmeta" Depends | sed 's/,.*//')" = "$want" ] ||
    fail "$kmeta does not depend on $want, the kernel package $kdeb"
out=$top/out/release-$version
mkdir -p "$out"
for f in "$out"/*; do
    case ${f##*/} in NOTES.md|'*') ;; *) rm -f "$f" ;; esac
done
xz -T0 -9 -c "$img" > "$out/de25-nano-$version.img.xz"
# The packages of this release, by name: nothing else that happens to be in out/packages.
# The workflow .github/workflows/apt-archive.yml makes the APT archive from them.
cp "$kdeb" "$kmeta" "$keyring" "$top/out/packages/de25-nano-fpga-tools_${TOOLS_VERSION}_all.deb" \
    "$top/out/packages/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb" \
    "$top/out/packages/de25-nano-hps-image-${boot}_${HPS_IMAGE_VERSION}_arm64.deb" \
    "$top/out/packages/de25-nano-core-base_${CORE_BASE_VERSION}_arm64.deb" "$out/"
cp "$top/out/packages/de25-nano-hps-image-${boot}_$HPS_IMAGE_VERSION.hps.jic" "$out/"
cp "$top/out/kernel/config" "$out/config-$krel"
cp "$top/out/kernel/Module.symvers" "$out/Module.symvers-$krel"
(cd "$out" && sha256sum -- *.xz *.deb *.jic config-* Module.symvers-* > SHA256SUMS)
[ -f "$out/NOTES.md" ] || echo "packages/release.sh: write $out/NOTES.md"
cat "$out/SHA256SUMS"

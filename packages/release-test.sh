#!/bin/sh
# Test packages/release.sh and apt/add end to end, off GitHub: a scratch clone with the
# working tree's files committed, a bare repository as its origin, a copy of out/, and a
# directory standing in for GitHub (DE25_APT_FAKE_GITHUB, apt/lib.sh). Nothing here, or on
# GitHub, is changed. Run it after a change to release.sh or to what it uses.
#
# Usage: packages/release-test.sh
#   v0.3      a release with a card image, with nothing listed yet: every package new; its
#             image built from the set and tested in QEMU; "published" and listed
#   v0.3.1    U-Boot alone, its version raised: everything else taken from v0.3
#   refusals  nothing new; a new package not named; a package named but not new; a tag used
#             already; a published release never listed
#   HPS       out/packages with another build of the listed HPS image: the listed one, with
#             its .hps.jic, is put back
# Ends with "RESULT: all steps as expected". Needs what make release needs, and rsync.
# About twenty minutes (the image and its QEMU test). Scratch in work/release-test/.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
[ $# -eq 0 ] || { sed -n '2,16p' "$0"; exit 2; }
S=$top/work/release-test
rm -rf "$S"; mkdir -p "$S"
git clone -q "$top" "$S/repo"
rsync -a --exclude .git --exclude /out --exclude /work "$top/" "$S/repo/"
cd "$S/repo"
gitc() { git -c user.name=t -c user.email=t@t "$@"; }
gitc add -A; gitc commit -qm "the working tree"
git clone -q --bare "$S/repo" "$S/origin.git"; git remote set-url origin "$S/origin.git"; git fetch -q origin
mkdir -p out/fpga; cp -a "$top/out/packages" "$top/out/kernel" "$top/out/u-boot" out/; cp -a "$top/out/fpga/base" out/fpga/
export DE25_APT_FAKE_GITHUB=$S/gh DE25_APT_CACHE=$S/cache
hv=$(sed -n 's/^HPS_IMAGE_VERSION=//p' packages/VERSIONS)   # the HPS image's version, as built
me=jclark/de25-nano-debian
step() { echo; echo "=== $*"; }
bad() { echo "FAILED: $*"; exit 1; }
publish() {     # publish TAG: what the procedure does on GitHub, on the stand-in
    git tag "$1"; git push -q origin "$1"
    d=$S/gh/$me/$1; mkdir -p "$d"; echo "false false true" > "$d/state"
    for f in out/release-$1/*; do [ "${f##*/}" = NOTES.md ] || cp "$f" "$d/"; done
}
change() {      # change VARIABLE VALUE: in packages/VERSIONS, committed, pushed, packages built
    sed -i "s/^$1=.*/$1=$2/" packages/VERSIONS
    gitc commit -qam "$1=$2"; git push -q origin HEAD:main
    sh packages/build.sh > /dev/null
}
refuse() {      # refuse PATTERN TAG NEW...: release.sh must refuse, saying PATTERN
    pat=$1; shift
    if sh packages/release.sh "$@" > "$S/out" 2>&1; then bad "release.sh $* was not refused"; fi
    grep -q -- "$pat" "$S/out" || { tail -5 "$S/out"; bad "release.sh $*: wanted \"$pat\""; }
    echo "refused as it should be: $(grep -- "$pat" "$S/out" | tail -1)"
}

step "v0.3: a release with a card image, nothing listed yet"
sh packages/release.sh v0.3
for f in de25-nano-v0.3.img.xz de25-nano-hps-image-base_${hv}.hps.jic SHA256SUMS; do
    [ -f out/release-v0.3/$f ] || bad "no $f in out/release-v0.3"
done
ls out/release-v0.3 | grep -q '[~+]' && bad "an asset name with ~ or +"
publish v0.3
sh apt/add v0.3
gitc commit -qm "apt: list v0.3" apt/packages; git push -q origin HEAD:main
[ "$(sed -e 's/#.*//' apt/packages | grep -c .)" = 9 ] || bad "nine packages listed"

step "v0.3.1: U-Boot alone"
change UBOOT_VERSION 9.6
sh packages/release.sh v0.3.1 de25-nano-u-boot
[ "$(ls out/release-v0.3.1 | grep -c '\.deb$')" = 1 ] || bad "v0.3.1 holds one .deb"
publish v0.3.1
sh apt/add v0.3.1
gitc commit -qm "apt: list v0.3.1" apt/packages; git push -q origin HEAD:main
grep -q '^de25-nano-u-boot  *9.6 ' apt/packages || bad "U-Boot 9.6 listed"

step "refusals"
refuse "nothing is new" v0.3.2 de25-nano-u-boot
refuse "the tag v0.3.1 is used already" v0.3.1 de25-nano-u-boot
change TOOLS_VERSION 9.5
refuse "not named among the new" v0.3.2 de25-nano-u-boot
refuse "its version is the listed one" v0.3.2 de25-nano-fpga-tools de25-nano-u-boot
d=$S/gh/$me/v0.3.9; mkdir -p "$d"; echo "false false true" > "$d/state"; cp out/packages/de25-nano-fpga-tools_9.5_all.deb "$d/"
refuse "has never listed" v0.3.2 de25-nano-fpga-tools
rm -rf "$d"

step "HPS: another build of the listed HPS image in out/packages"
sleep 1; REBUILD_HPS_IMAGE=1 sh packages/build.sh > /dev/null
listed=$(sed -e 's/#.*//' apt/packages | awk '$1 == "de25-nano-hps-image-base" { print $6 }')
[ "$(sha256sum < out/packages/de25-nano-hps-image-base_${hv}_arm64.deb | cut -d' ' -f1)" != "$listed" ] || bad "the rebuild gave the same bytes"
sh packages/release.sh v0.3.2 de25-nano-fpga-tools > "$S/out" 2>&1 || { tail -5 "$S/out"; bad "release.sh v0.3.2"; }
grep -q 'putting the listed one back' "$S/out" || bad "the listed HPS image was not put back"
[ "$(sha256sum < out/packages/de25-nano-hps-image-base_${hv}_arm64.deb | cut -d' ' -f1)" = "$listed" ] || bad "out/packages has not the listed HPS image"
cmp -s out/packages/de25-nano-hps-image-base_${hv}.hps.jic "$S/gh/$me/v0.3/de25-nano-hps-image-base_${hv}.hps.jic" || bad "the .hps.jic is not v0.3's"
echo "the listed HPS image and its .hps.jic were put back"

echo; echo "RESULT: all steps as expected"

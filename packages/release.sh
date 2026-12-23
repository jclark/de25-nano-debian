#!/bin/sh
# Make the files of a release in out/release-<version>/ (make release). See packages/README.md,
# "Releases", for the whole procedure, and apt/README.md for the APT archive.
#
# Usage: packages/release.sh VERSION            a release with a card image: v0.4
#        packages/release.sh VERSION NEW...     a release of the packages NEW only: v0.3.1
#
# The release is made from the packages of this repository, by name: de25-nano-fpga-tools,
# de25-nano-u-boot, de25-nano-archive-keyring, de25-nano-hps-image-<name>,
# de25-nano-core-base, linux-image-de25-nano and the kernel package it depends on,
# linux-headers-de25-nano and the headers package it depends on. One whose
# version in out/ is the one apt/packages lists is not new: the listed file is used, from its
# release, with the files that go with it (the HPS image's .hps.jic, the kernel's config and
# Module.symvers). One with a higher version is new. With NEW, only those may be new.
#
#   de25-nano-<version>.img.xz      the card image, made from exactly that set and tested
#                                   in QEMU (a release with an image)
#   *.deb                           every package of the set (with an image), or the new ones
#   *.hps.jic, config-*, Module.symvers-*   those of the HPS image and kernel in the set
#                                   (with an image), or of new ones
#   SHA256SUMS
# Names have no ~ or + (GitHub renames such assets). NOTES.md is written by hand; one that is
# already there is kept.
#
# It refuses unless: the tree has nothing uncommitted and its commit is on origin/main;
# apt/packages is origin/main's; the tag is not used yet; every published release of this
# repository has been listed (or is named in apt/not-listed); and packages/check-versions.sh
# and apt/check --candidate pass.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd); prog=packages/release.sh
. "$top/apt/lib.sh"
[ $# -ge 1 ] || { sed -n '2,30p' "$0"; exit 2; }
version=$1; shift
case $version in v[0-9]*) ;; *) fail "the version is written as in the tag: v0.4" ;; esac
new_only=$*
image=yes; [ -z "$new_only" ] || image=no
cd "$top"

# ---- What has to be so first.
[ -z "$(git status --porcelain)" ] || fail "the tree has changes that are not committed"
git fetch -q origin
git merge-base --is-ancestor HEAD origin/main || fail "HEAD is not on origin/main: push it first"
git diff --quiet origin/main -- apt/packages || fail "apt/packages is not origin/main's"
git rev-parse -q --verify "refs/tags/$version" >/dev/null && fail "the tag $version is used already"
release_state "$this_repo" "$version" | grep -q '^missing' || fail "$this_repo has a release $version already"
# Every published release has been listed: each of its .deb files is in apt/packages now or
# was at some time (a later release may have replaced it).
ever=$(mktemp); { cat apt/packages; git log -p --format= -- apt/packages; } > "$ever"
releases_published "$this_repo" |
while read -r tag; do
    grep -qx "$tag" apt/not-listed && continue
    release_assets "$this_repo" "$tag" | while read -r a s; do
        case $a in *.deb) ;; *) continue ;; esac
        grep -q " $s\$" "$ever" || fail "release $tag has $a, which apt/packages has never listed: apt/add $tag first"
    done
done
rm -f "$ever"
VERSION=$version sh packages/check-versions.sh

# ---- The set.
. packages/VERSIONS
boot=$(cat fpga/BOOT_NAME)
o=out/packages
kmeta=$(ls $o/linux-image-de25-nano_*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$kmeta" ] || fail "no linux-image-de25-nano in $o: make packages"
w=$top/work/release-$version; rm -rf "$w"; mkdir -p "$w/set" "$w/new"
listed() { entries apt/packages | awk -v p="$1" '$1 == p'; }   # listed PACKAGE: its line
# choose PACKAGE FILE: put the package of the set in $w/set, new or listed, and say which
choose() {
    p=$1 f=$2
    [ -f "$f" ] || fail "no $f: make packages"
    v=$(field "$f" Version); l=$(listed "$p")
    name=$(poolname "$f")
    if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" eq "$v"; then
        set -- $l
        lf=$(fetch "$3" "$4" "$5" "$6") || fail "cannot download $5 from $3 $4"
        cp "$lf" "$w/set/$name"
        echo "$p $v: listed (from $4)"
    elif [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" gt "$v"; then
        fail "$p $v in out/ is lower than the listed $(echo "$l" | awk '{print $2}')"
    else
        if [ $image = no ]; then
            case " $new_only " in
            *" $p "*) ;;
            *) fail "$p $v is new (not the listed version) but not named among the new: $new_only" ;;
            esac
        fi
        cp "$f" "$w/set/$name"; cp "$f" "$w/new/$name"
        echo "$p $v: new"
    fi
}
poolname() { echo "$(field "$1" Package)_$(field "$1" Version | sed 's/^[0-9]*://')_$(field "$1" Architecture).deb"; }

# The HPS image first: if its version is the listed one, Task P must keep exactly the listed
# file, with its .hps.jic, and check the core against it (packages/build.sh).
hps=de25-nano-hps-image-$boot
l=$(listed "$hps")
if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" eq "$HPS_IMAGE_VERSION"; then
    set -- $l
    lf=$(fetch "$3" "$4" "$5" "$6") || fail "cannot download $5 from $3 $4"
    if ! cmp -s "$lf" "$o/${hps}_${HPS_IMAGE_VERSION}_arm64.deb"; then
        say "out/packages has another build of $hps $HPS_IMAGE_VERSION: putting the listed one back, with its .hps.jic"
        jic=${hps}_$HPS_IMAGE_VERSION.hps.jic
        js=$(release_assets "$3" "$4" | awk -v a="$jic" '$1 == a { print $2 }')
        [ -n "$js" ] || fail "release $4 has no $jic"
        d=$(mktemp -d); asset_download "$3" "$4" "$jic" "$d"
        [ "$(sha_of "$d/$jic")" = "$js" ] || fail "$jic of $4 is not what GitHub says it is"
        cp "$lf" "$o/${hps}_${HPS_IMAGE_VERSION}_arm64.deb"; mv "$d/$jic" "$o/$jic"; rm -rf "$d"
        sh packages/build.sh
    fi
fi

choose de25-nano-fpga-tools "$o/de25-nano-fpga-tools_${TOOLS_VERSION}_all.deb"
choose de25-nano-u-boot "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb"
choose de25-nano-archive-keyring "$o/de25-nano-archive-keyring_${KEYRING_VERSION}_all.deb"
choose "$hps" "$o/${hps}_${HPS_IMAGE_VERSION}_arm64.deb"
choose de25-nano-core-base "$o/de25-nano-core-base_${CORE_BASE_VERSION}_arm64.deb"
choose linux-image-de25-nano "$kmeta"
hmeta=$(ls $o/linux-headers-de25-nano_*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$hmeta" ] || fail "no linux-headers-de25-nano in $o: make packages"
choose linux-headers-de25-nano "$hmeta"
# The kernel: the one the chosen linux-image-de25-nano depends on.
set -- $(kernel_of "$(ls "$w"/set/linux-image-de25-nano_*.deb)")
kpkg=$1 kver=$2
kdeb=$(ls out/kernel/linux-image-*_arm64.deb 2>/dev/null | head -n 1)
# Listed at that version: the listed file. Listed at a lower one (KERNEL_REVISION raised): new.
l=$(listed "$kpkg")
if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" gt "$kver"; then
    fail "linux-image-de25-nano wants $kpkg $kver, lower than the listed $(echo "$l" | awk '{print $2}')"
fi
if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" eq "$kver"; then
    set -- $l
    lf=$(fetch "$3" "$4" "$5" "$6") || fail "cannot download $5 from $3 $4"
    cp "$lf" "$w/set/$(poolname "$lf")"; ktag=$4; krepo=$3
    echo "$kpkg $kver: listed (from $4)"
else
    [ -n "$kdeb" ] && [ "$(field "$kdeb" Package)" = "$kpkg" ] && [ "$(field "$kdeb" Version)" = "$kver" ] ||
        fail "linux-image-de25-nano wants $kpkg $kver, which is neither listed nor in out/kernel"
    if [ $image = no ]; then
        case " $new_only " in *" linux-image-de25-nano "*) ;; *) fail "the kernel $kpkg is new but linux-image-de25-nano is not named among the new" ;; esac
    fi
    cp "$kdeb" "$w/set/$(poolname "$kdeb")"; cp "$kdeb" "$w/new/$(poolname "$kdeb")"; ktag=
    echo "$kpkg $kver: new"
fi
# The headers: those the chosen linux-headers-de25-nano depends on, which go with the kernel.
set -- $(dep_of "$(ls "$w"/set/linux-headers-de25-nano_*.deb)" linux-headers)
hpkg=$1 hver=$2
[ "${hpkg#linux-headers-}" = "${kpkg#linux-image-}" ] && [ "$hver" = "$kver" ] ||
    fail "linux-headers-de25-nano wants $hpkg $hver, not the headers of $kpkg $kver"
hdeb=$(ls out/kernel/linux-headers-*_arm64.deb 2>/dev/null | head -n 1)
l=$(listed "$hpkg")
if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" gt "$hver"; then
    fail "linux-headers-de25-nano wants $hpkg $hver, lower than the listed $(echo "$l" | awk '{print $2}')"
fi
if [ -n "$l" ] && vercmp "$(echo "$l" | awk '{print $2}')" eq "$hver"; then
    set -- $l
    lf=$(fetch "$3" "$4" "$5" "$6") || fail "cannot download $5 from $3 $4"
    cp "$lf" "$w/set/$(poolname "$lf")"
    echo "$hpkg $hver: listed (from $4)"
else
    [ -n "$hdeb" ] && [ "$(field "$hdeb" Package)" = "$hpkg" ] && [ "$(field "$hdeb" Version)" = "$hver" ] ||
        fail "linux-headers-de25-nano wants $hpkg $hver, which is neither listed nor in out/kernel"
    if [ $image = no ]; then
        case " $new_only " in *" linux-headers-de25-nano "*) ;; *) fail "the headers $hpkg are new but linux-headers-de25-nano is not named among the new" ;; esac
    fi
    cp "$hdeb" "$w/set/$(poolname "$hdeb")"; cp "$hdeb" "$w/new/$(poolname "$hdeb")"
    echo "$hpkg $hver: new"
fi
[ -n "$(ls "$w/new")" ] || fail "nothing is new: there is nothing to release"
for p in $new_only; do
    ls "$w/new/${p}_"*.deb >/dev/null 2>&1 || fail "$p is named among the new, but its version is the listed one: raise it, or leave it out"
done

# ---- The check of the list as it will be.
sh apt/check --candidate "$w/new"

# ---- The files that go with the HPS image and the kernel: from out/ when new, otherwise from
# the release that the list names (a copy for a release with an image).
krel=${kpkg#linux-image-}
side=$w/side; mkdir -p "$side"
side_from() {   # side_from REPO TAG ASSET: download an asset of a listed release into $side
    s=$(release_assets "$1" "$2" | awk -v a="$3" '$1 == a { print $2 }')
    [ -n "$s" ] || fail "release $2 has no $3"
    asset_download "$1" "$2" "$3" "$side"
    [ "$(sha_of "$side/$3")" = "$s" ] || fail "$3 of $2 is not what GitHub says it is"
}
jic=${hps}_$HPS_IMAGE_VERSION.hps.jic
if [ -e "$w/new/${hps}_${HPS_IMAGE_VERSION}_arm64.deb" ]; then cp "$o/$jic" "$side/"
elif [ $image = yes ]; then set -- $(listed "$hps"); side_from "$3" "$4" "$jic"; fi
if [ -z "$ktag" ]; then cp out/kernel/config "$side/config-$krel"; cp out/kernel/Module.symvers "$side/Module.symvers-$krel"
elif [ $image = yes ]; then side_from "$krepo" "$ktag" "config-$krel"; side_from "$krepo" "$ktag" "Module.symvers-$krel"; fi

# ---- The image, from exactly the set, and its test.
rel=$top/out/release-$version
mkdir -p "$rel"
for f in "$rel"/*; do case ${f##*/} in NOTES.md|'*') ;; *) rm -f "$f" ;; esac; done
if [ $image = yes ]; then
    mkdir -p "$w/image"
    IMAGE_NAME=de25-nano.img sdimage/build-image "$w/set" "$w/image"
    sh sdimage/qemu-test.sh "$w/image/de25-nano.img" "$w/set"
    xz -T0 -9 -c "$w/image/de25-nano.img" > "$rel/de25-nano-$version.img.xz"
    from=$w/set
else
    from=$w/new
fi
for f in "$from"/*.deb; do cp "$f" "$rel/$(asset_name "${f##*/}")"; done
cp "$side"/* "$rel/" 2>/dev/null || :
(cd "$rel" && sha256sum -- $(ls | grep -v -e '^NOTES.md$' -e '^SHA256SUMS$') > SHA256SUMS)
[ -f "$rel/NOTES.md" ] || say "write $rel/NOTES.md"
cat "$rel/SHA256SUMS"
cat <<EOF

$prog: out/release-$version is ready. Next (packages/README.md, "Releases"):
    git tag $version && git push origin $version
    gh release create $version --verify-tag --draft --latest=false --notes-file out/release-$version/NOTES.md \
        \$(ls out/release-$version/* | grep -v /NOTES.md)
    (check the draft's assets) gh release edit $version --draft=false
    apt/add $version && git commit -m "apt: list $version" apt/packages && git push
EOF
[ $image = no ] || echo "    once the archive has deployed: gh release edit $version --latest"

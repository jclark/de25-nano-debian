#!/bin/sh
# Check the versions of the packages in out/ against those apt/packages lists: a package whose
# contents have changed needs a higher version than the listed one. packages/release.sh runs it
# first; run it any time after "make packages" to see what a release would need.
#
# Usage: packages/check-versions.sh
#
# - de25-nano-fpga-tools, de25-nano-u-boot, de25-nano-archive-keyring, linux-image-de25-nano,
#   linux-headers-de25-nano: by their contents. One with the listed version is compared with the listed file: the files
#   in it, their modes, owners and sizes, and its control fields. Any difference needs a higher
#   version; none, and the release uses the listed file. The same sources give the same
#   contents: the dates in them are fixed.
# - de25-nano-core-base: by its sources, since Quartus gives a different core image at every
#   compile. If they differ from those of the release it is listed from (changes not yet
#   committed count too), its version must be higher.
# - The kernel package (and its headers package, which has the same release and version): a new
#   commit of the kernel's source gives it a new name, and needs nothing more. With the listed name, its configuration (out/kernel/config) must be the
#   listed release's, or else KERNEL_REVISION in kernel/build.sh must be raised.
# - The HPS image: not checked. Its version follows the SoC settings, the SPL and the Quartus
#   version (packages/README.md, "Versions"), and packages/build.sh keeps the listed file.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd); prog=packages/check-versions.sh
cd "$top"
. "$top/apt/lib.sh"
[ $# -eq 0 ] || { sed -n '2,20p' "$0"; exit 2; }
. packages/VERSIONS
o=out/packages
bad=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
listed() { entries apt/packages | awk -v p="$1" '$1 == p'; }   # listed PACKAGE: its line

# What is compared of a package: its files and control files, and the list of its contents
# with modes, owners and sizes (dpkg-deb -c without the dates).
contents() {    # contents DEB DIR
    mkdir -p "$2"
    debx -R "$1" "$2/tree"
    debx -c "$1" | awk '{ $4 = $5 = ""; print }' > "$2/list"
}

by_contents() { # by_contents PACKAGE FILE
    p=$1 f=$2
    [ -f "$f" ] || fail "no $f: make packages"
    v=$(field "$f" Version); l=$(listed "$p")
    if [ -z "$l" ]; then echo "$p $v: not listed"; return 0; fi
    set -- $l
    if vercmp "$v" gt "$2"; then echo "$p $v: raised from the listed $2"; return 0; fi
    if vercmp "$v" lt "$2"; then echo "$p $v: lower than the listed $2" >&2; bad=1; return 0; fi
    lf=$(fetch "$3" "$4" "$5" "$6") || fail "cannot download $5 from $3 $4"
    rm -rf "$tmp/listed" "$tmp/built"
    contents "$lf" "$tmp/listed"; contents "$f" "$tmp/built"
    if diff -r "$tmp/listed" "$tmp/built" > "$tmp/diff"; then
        echo "$p $v: as listed (from $4)"
    else
        echo "$p $v: as listed (from $4), but its contents differ: raise its version. What differs:" >&2
        diff -rq "$tmp/listed/tree" "$tmp/built/tree" | sed -e "s|$tmp/[a-z]*/tree/||g" -e 's/^/    /' | head -n 10 >&2 || :
        diff "$tmp/listed/list" "$tmp/built/list" | sed -n 's/^[<>]/    &/p' | head -n 10 >&2 || :
        bad=1
    fi
}

by_contents de25-nano-fpga-tools "$o/de25-nano-fpga-tools_${TOOLS_VERSION}_all.deb"
by_contents de25-nano-u-boot "$o/de25-nano-u-boot_${UBOOT_VERSION}_arm64.deb"
by_contents de25-nano-archive-keyring "$o/de25-nano-archive-keyring_${KEYRING_VERSION}_all.deb"
kmeta=$(ls $o/linux-image-de25-nano_*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$kmeta" ] || fail "no linux-image-de25-nano in $o: make packages"
by_contents linux-image-de25-nano "$kmeta"
hmeta=$(ls $o/linux-headers-de25-nano_*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$hmeta" ] || fail "no linux-headers-de25-nano in $o: make packages"
by_contents linux-headers-de25-nano "$hmeta"

# ---- The core, by its sources: those of the release it is listed from, with changes not yet
# committed. Pages are not sources.
l=$(listed de25-nano-core-base)
if [ -z "$l" ]; then
    echo "de25-nano-core-base $CORE_BASE_VERSION: not listed"
else
    set -- $l; was=$2; tag=$4
    git rev-parse -q --verify "refs/tags/$tag" >/dev/null || fail "no tag $tag here, which apt/packages lists de25-nano-core-base from: git fetch --tags"
    # packages/build.sh: the core package's description is there.
    set -- fpga ':(exclude)fpga/example' packages/mkdeb-core packages/inner.sh packages/build.sh LICENSE ':(exclude,glob)**/README.md'
    changed=$({ git diff --name-only "$tag" -- "$@"; git ls-files --others --exclude-standard -- "$@"; } | sort -u)
    if vercmp "$CORE_BASE_VERSION" lt "$was"; then
        echo "de25-nano-core-base $CORE_BASE_VERSION: lower than the listed $was" >&2; bad=1
    elif vercmp "$CORE_BASE_VERSION" gt "$was"; then
        echo "de25-nano-core-base $CORE_BASE_VERSION: raised from the listed $was"
    elif [ -n "$changed" ]; then
        echo "de25-nano-core-base $CORE_BASE_VERSION: as listed (from $tag), but its sources have changed since: raise CORE_BASE_VERSION. They are:" >&2
        printf '%s\n' "$changed" | sed -e 's/^/    /' -e '10q' >&2
        bad=1
    else
        echo "de25-nano-core-base $CORE_BASE_VERSION: as listed (from $tag), sources unchanged"
    fi
fi

# ---- The kernel package, by its name (the kernel's commit) and its configuration.
kdeb=$(ls out/kernel/linux-image-*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$kdeb" ] || fail "no kernel package in out/kernel: make kernel"
kpkg=$(field "$kdeb" Package); kver=$(field "$kdeb" Version)
l=$(listed "$kpkg")
if [ -z "$l" ]; then
    echo "$kpkg $kver: a new kernel"
else
    set -- $l
    if vercmp "$kver" gt "$2"; then
        echo "$kpkg $kver: raised from the listed $2"
    elif vercmp "$kver" lt "$2"; then
        echo "$kpkg $kver: lower than the listed $2" >&2; bad=1
    else
        c=config-${kpkg#linux-image-}
        s=$(release_assets "$3" "$4" | awk -v a="$c" '$1 == a { print $2 }')
        [ -n "$s" ] || fail "release $4 has no $c"
        mkdir -p "$tmp/config"; asset_download "$3" "$4" "$c" "$tmp/config"
        [ "$(sha_of "$tmp/config/$c")" = "$s" ] || fail "$c of $4 is not what GitHub says it is"
        if cmp -s "$tmp/config/$c" out/kernel/config; then
            echo "$kpkg $kver: as listed (from $4), the same configuration"
        else
            echo "$kpkg $kver: as listed (from $4), but its configuration differs: raise KERNEL_REVISION in kernel/build.sh" >&2
            bad=1
        fi
    fi
fi

[ $bad = 0 ] || fail "raise the versions above, in packages/VERSIONS or kernel/build.sh (packages/README.md, \"Versions\")"

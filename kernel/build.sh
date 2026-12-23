#!/bin/sh
# Build Task K: the kernel for the DE25-Nano as a Debian package, cross-compiled for arm64.
# See kernel/README.md.
#
# Usage: kernel/build.sh
# Output: out/kernel/linux-image-<release>_<version>_arm64.deb
#             the kernel, its modules and its device trees, as the kernel's own
#             "make bindeb-pkg" packages them
#         out/kernel/linux-headers-<release>_<version>_arm64.deb
#             what building a module for this kernel needs, on the board (dkms) or elsewhere
#         out/kernel/config    the configuration used
#         out/kernel/Module.symvers   the kernel's exported symbols; with the configuration
#             and the source at the same commit, what a module built elsewhere needs
# Needs: git, Docker and network access to github.com and Debian. About 5 GB of disk.
#
# The source is fetched into work/linux, and a later run brings that clone up to the head of
# the branch. To build another branch, set LINUX_BRANCH and delete work/linux; to build your
# own tree, put it at work/linux yourself: a tree that is not an unchanged clone of the branch
# is built as it is.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
work=$top/work; out=$top/out/kernel
mkdir -p "$work" "$out"

LINUX_REPO=${LINUX_REPO:-https://github.com/jclark/linux}
LINUX_BRANCH=${LINUX_BRANCH:-de25-nano-mainline/v7.4}
# The end of the kernel package's version. Raise it when the kernel is built again from the
# same commit of its source with another configuration (de25-nano.fragment, or another
# compiler, which the configuration records): the package then keeps its name, and only a
# higher version makes boards upgrade to it. packages/check-versions.sh checks that at a
# release, against the listed release's config.
KERNEL_REVISION=4

# --head: print the commit the branch is at, or nothing if there is no answer. The Makefile
# uses it to tell whether the kernel has to be built again.
if [ "${1:-}" = --head ]; then
    timeout 60 git ls-remote "$LINUX_REPO" "refs/heads/$LINUX_BRANCH" 2>/dev/null | cut -f1 || true
    exit 0
fi

# The commit this script last fetched is noted in the clone. Only a clone that is still at
# that commit, with nothing changed, is brought up to date: local commits are never dropped.
fetched=$work/linux/.git/de25-fetched
if [ ! -d "$work/linux/.git" ]; then
    git clone --depth 1 -b "$LINUX_BRANCH" "$LINUX_REPO" "$work/linux"
    git -C "$work/linux" rev-parse HEAD > "$fetched"
elif [ "$(git -C "$work/linux" remote get-url origin 2>/dev/null)" = "$LINUX_REPO" ] &&
     [ "$(git -C "$work/linux" rev-parse --abbrev-ref HEAD)" = "$LINUX_BRANCH" ] &&
     [ "$(git -C "$work/linux" rev-parse HEAD)" = "$(cat "$fetched" 2>/dev/null)" ] &&
     [ -z "$(git -C "$work/linux" status --porcelain --untracked-files=no)" ]; then
    # The branch moves forward (kernel/README.md): bring the clone this script made up to it.
    # A fetch that gets no answer is given up after a minute, and the clone is built as it is.
    if timeout 300 git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 -C "$work/linux" \
           fetch --depth 1 origin "$LINUX_BRANCH"; then
        git -C "$work/linux" reset -q --hard FETCH_HEAD
        git -C "$work/linux" rev-parse HEAD > "$fetched"
    else
        echo "kernel/build.sh: could not fetch $LINUX_BRANCH from $LINUX_REPO: building the source already in work/linux"
    fi
else
    echo "kernel/build.sh: work/linux is not the clone of $LINUX_REPO $LINUX_BRANCH as this script fetched it: building it as it is"
fi
git -C "$work/linux" log -1 --format='kernel source: %h %s'
# For the Makefile: the commit of the branch this script last fetched (work/kernel-head), so
# that a build run by hand is not made again by "make".
[ ! -f "$fetched" ] || cp "$fetched" "$work/kernel-head"

# The time of the source's last commit (UTC, to the minute) goes into the kernel's release
# name, before the commit id that the kernel build adds:
# 7.4.0-rc4-de25-nano-202611260601-g3101b7ce0525. Releases then sort by age, so that on the
# board the newest installed kernel is the boot menu's default. The package's version is
# made from the same: 7.4.0~rc4+202611260601-1, with KERNEL_REVISION at the end.
stamp=$(TZ=UTC git -C "$work/linux" log -1 --format=%cd --date=format-local:%Y%m%d%H%M)

# Packages of an earlier build would be picked up below.
rm -f "$work"/linux-image-*.deb "$work"/linux-headers-*.deb "$work"/linux-libc-dev_*.deb "$work"/linux-upstream_*

# What is run in the container.
build='
    obj=$top/work/linux-obj
    jobs=$(nproc)
    # KBUILD_BUILD_USER, KBUILD_BUILD_HOST: the kernel records who built it and where, and the
    # packaging wants a user name, which the user in the container does not have.
    mk() { make O="$obj" LOCALVERSION=-de25-nano-$stamp \
               KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=de25-nano-debian "$@"; }
    # Configuration: arm64 defconfig plus the options in the fragment.
    mk defconfig
    scripts/kconfig/merge_config.sh -m -O "$obj" "$obj/.config" "$top/kernel/de25-nano.fragment"
    mk olddefconfig
    # Build profile: no debug symbols package (large). The headers package is made: the
    # packaging compiles its build programs (fixdep, modpost) again for arm64.
    # The version is set here, not left to the kernel build, whose number counts the builds in
    # this work tree and starts again from 1 in a new one.
    pkgversion=$(make -s kernelversion | tr - "~")+$stamp-$rev
    DEB_BUILD_PROFILES="pkg.linux-upstream.nokerneldbg" \
    KDEB_CHANGELOG_DIST=trixie DEBFULLNAME="Local build" DEBEMAIL=nobody@localhost \
    KDEB_PKGVERSION=$pkgversion \
        mk -j"$jobs" bindeb-pkg
    cp "$obj/.config" "$top/out/kernel/config"
    cp "$obj/Module.symvers" "$top/out/kernel/Module.symvers"
    echo "kernel release: $(cat "$obj/include/config/kernel.release")"
'
# The headers package, in the container: the packaging gives it no maintainer scripts. Debian's
# headers packages run the hooks in /etc/kernel/header_postinst.d when they are installed, and
# dkms puts its hook there, to build its modules for the new kernel; so this one does too.
# Then every program in it must be for arm64: a board runs them to build a module.
headers='
    hdeb=$(ls "$top"/work/linux-headers-*_arm64.deb | head -n 1)
    rel=$(dpkg-deb -f "$hdeb" Package); rel=${rel#linux-headers-}
    d=$(mktemp -d)
    dpkg-deb -R "$hdeb" "$d/p"
    [ ! -e "$d/p/DEBIAN/postinst" ] || { echo "kernel/build.sh: the headers package has a postinst already" >&2; exit 1; }
    cat > "$d/p/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
# Added by kernel/build.sh (de25-nano-debian), as in Debian'"'"'s headers packages: the hooks
# in /etc/kernel/header_postinst.d, such as dkms'"'"'s, run when these headers are installed.
if [ -d /etc/kernel/header_postinst.d ]; then
    DEB_MAINT_PARAMS="\$*" run-parts --report --exit-on-error --arg=$rel /etc/kernel/header_postinst.d
fi
exit 0
EOF
    chmod 755 "$d/p/DEBIAN/postinst"
    dpkg-deb --root-owner-group -b "$d/p" "$d/new.deb" >/dev/null
    # Nothing else may change: the files, modes, owners and sizes as they were.
    dpkg-deb -c "$hdeb" | awk "{ \$4 = \$5 = \"\"; print }" > "$d/was"
    dpkg-deb -c "$d/new.deb" | awk "{ \$4 = \$5 = \"\"; print }" > "$d/now"
    cmp -s "$d/was" "$d/now" || { echo "kernel/build.sh: the headers package changed in the repack" >&2; diff "$d/was" "$d/now" | head >&2; exit 1; }
    mv "$d/new.deb" "$hdeb"
    find "$d/p" -type f ! -path "$d/p/DEBIAN/*" -exec file -b -N {} + | grep "^ELF" | sort | uniq -c > "$d/elf"
    [ -s "$d/elf" ] || { echo "kernel/build.sh: the headers package has no programs (fixdep, modpost)" >&2; exit 1; }
    if grep -v "ARM aarch64" "$d/elf"; then
        echo "kernel/build.sh: the headers package has programs that are not arm64 (above)" >&2; exit 1
    fi
    echo "kernel/build.sh: headers package: postinst added; its programs:"; cat "$d/elf"
    rm -rf "$d"
'
# Always in the container: Debian trixie on amd64, with trixie's cross-compiler, gcc 14, the
# compiler a board builds modules with (Debian's own kernels are built with it too). --pull:
# the newest trixie, so that the container is up to date, and the amd64 one whatever image of
# that name this machine has.
echo "kernel/build.sh: building in the container (kernel/Dockerfile)"
# Without the network --pull fails: then the trixie image this machine has, if any.
docker build -q --pull --platform linux/amd64 -t de25-nano-kernel "$top/kernel" >/dev/null 2>&1 || {
    echo "kernel/build.sh: could not fetch the newest debian:trixie: building the container from the one here"
    docker build -q --platform linux/amd64 -t de25-nano-kernel "$top/kernel" >/dev/null
}
indocker() {
    docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" -e HOME=/tmp \
        -e top="$top" -e stamp="$stamp" -e rev="$KERNEL_REVISION" \
        -v "$top":"$top" -w "$work/linux" de25-nano-kernel "$@"
}
indocker sh -c 'aarch64-linux-gnu-gcc --version | head -n 1'
indocker sh -euc "$build"
indocker sh -euc "$headers"
# dpkg-buildpackage leaves the packages beside the build directory.
rm -f "$out"/linux-image-*.deb "$out"/linux-headers-*.deb
deb=$(ls "$work"/linux-image-*_arm64.deb 2>/dev/null | grep -v -- '-dbg_' | head -n 1)
[ -n "$deb" ] || { echo "kernel/build.sh: no linux-image package in $work" >&2; exit 1; }
hdeb=$(ls "$work"/linux-headers-*_arm64.deb 2>/dev/null | head -n 1)
[ -n "$hdeb" ] || { echo "kernel/build.sh: no linux-headers package in $work" >&2; exit 1; }
cp "$deb" "$hdeb" "$out/"
for o in $(sed -n 's/^CONFIG_//p' "$top/kernel/de25-nano.fragment") DRM_FBDEV_EMULATION=y DMA_DECLARE_COHERENT=y; do
    grep -Fxq "CONFIG_$o" "$out/config" || { echo "kernel/build.sh: CONFIG_$o is not in the result" >&2; exit 1; }
done
grep -q '^CONFIG_CC_VERSION_TEXT="aarch64-linux-gnu-gcc (Debian 14\.' "$out/config" ||
    { echo "kernel/build.sh: the kernel was not built with trixie's gcc 14: $(grep ^CONFIG_CC_VERSION_TEXT "$out/config")" >&2; exit 1; }
# The board's device tree as the package installs it. boot.cmd names it (fdtfile); the core
# images' overlays need its __symbols__; and Linux has the QSPI flash, /dev/mtd0, which
# de25-fpga writes, only if the tree describes the flash under the controller that U-Boot
# enables (an rc4 build without the flash node booted fine and had no /dev/mtd0).
dtb=altera/socfpga_agilex5_de25_nano.dtb
# Always from the package itself; never a board.dtb left by an earlier build.
rm -f "$work/board.dtb"
pkg=$(indocker dpkg-deb -f "$deb" Package)
indocker dpkg-deb --fsys-tarfile "$deb" | tar -xO "./usr/lib/${pkg}/$dtb" > "$work/board.dtb" 2>/dev/null || :
[ -s "$work/board.dtb" ] || { echo "kernel/build.sh: the package has no $dtb" >&2; exit 1; }
for s in __symbols__ cdns,qspi-nor jedec,spi-nor fixed-partitions; do
    grep -q -a -F "$s" "$work/board.dtb" ||
        { echo "kernel/build.sh: the board's device tree has no $s (see the comment above this check)" >&2; exit 1; }
done
touch "$out/.built"
ls -l "$out"

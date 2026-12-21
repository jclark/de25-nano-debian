#!/bin/sh
# Build Task K: the kernel for the DE25-Nano as a Debian package, cross-compiled for arm64.
# See kernel/README.md.
#
# Usage: kernel/build.sh
# Output: out/kernel/linux-image-<release>_<version>_arm64.deb
#             the kernel, its modules and its device trees, as the kernel's own
#             "make bindeb-pkg" packages them
#         out/kernel/config    the configuration used
#         out/kernel/Module.symvers   the kernel's exported symbols; with the configuration
#             and the source at the same commit, what a module built elsewhere needs
# Needs: git and network access to github.com; the tools of kernel/Dockerfile on this machine,
#        or else Docker. About 5 GB of disk.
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
# same commit of its source with another configuration (de25-nano.fragment): the package then
# keeps its name, and only a higher version makes boards upgrade to it.
# packages/check-versions.sh checks that at a release, against the listed release's config.
KERNEL_REVISION=2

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
rm -f "$work"/linux-image-*.deb "$work"/linux-libc-dev_*.deb "$work"/linux-upstream_*

# What is run, on this machine or in the container.
build='
    obj=$top/work/linux-obj
    jobs=$(nproc)
    # KBUILD_BUILD_USER, KBUILD_BUILD_HOST: the kernel records who built it and where, and the
    # packaging wants a user name, which the user in the container does not have.
    mk() { make O="$obj" LOCALVERSION=-de25-nano-$stamp \
               KBUILD_BUILD_USER=build KBUILD_BUILD_HOST=de25-nano-debian "$@"; }
    # Configuration: arm64 defconfig plus the three options in the fragment.
    mk defconfig
    scripts/kconfig/merge_config.sh -m -O "$obj" "$obj/.config" "$top/kernel/de25-nano.fragment"
    mk olddefconfig
    # Build profiles: no linux-headers package (it would need arm64 libraries on the build
    # machine) and no debug symbols package (large).
    # The version is set here, not left to the kernel build, whose number counts the builds in
    # this work tree and starts again from 1 in a new one.
    pkgversion=$(make -s kernelversion | tr - "~")+$stamp-$rev
    DEB_BUILD_PROFILES="pkg.linux-upstream.nokernelheaders pkg.linux-upstream.nokerneldbg" \
    KDEB_CHANGELOG_DIST=trixie DEBFULLNAME="Local build" DEBEMAIL=nobody@localhost \
    KDEB_PKGVERSION=$pkgversion \
        mk -j"$jobs" bindeb-pkg
    cp "$obj/.config" "$top/out/kernel/config"
    cp "$obj/Module.symvers" "$top/out/kernel/Module.symvers"
    echo "kernel release: $(cat "$obj/include/config/kernel.release")"
'
# With the compiler and the other tools of kernel/Dockerfile on this machine, build here;
# otherwise in the container.
native=yes
case $(uname -m) in
    aarch64) cross= ;;
    *) cross=aarch64-linux-gnu-; command -v ${cross}gcc >/dev/null || native=no ;;
esac
for t in gcc make bc bison flex dpkg-buildpackage dh rsync cpio; do
    command -v $t >/dev/null || native=no
done
[ -f /usr/include/libelf.h ] && [ -f /usr/include/openssl/ssl.h ] || native=no
# The kernel installs its device trees with many "install -D" at once. GNU's install copes
# with two of them making the same directory; the one in uutils coreutils 0.10 (Ubuntu's
# default) fails. Where install is not GNU's, use gnuinstall if the machine has it.
if [ $native = yes ] && ! install --version 2>/dev/null | grep -q 'GNU coreutils'; then
    if command -v gnuinstall >/dev/null; then
        mkdir -p "$work/gnu-bin"
        ln -sf "$(command -v gnuinstall)" "$work/gnu-bin/install"
        PATH=$work/gnu-bin:$PATH
    else
        native=no
    fi
fi
if [ $native = yes ]; then
    echo "kernel/build.sh: building on this machine, with $(${cross}gcc --version | head -n 1)"
    (cd "$work/linux" && top=$top stamp=$stamp rev=$KERNEL_REVISION ARCH=arm64 CROSS_COMPILE=$cross sh -euc "$build")
else
    echo "kernel/build.sh: building in the container (not every tool of kernel/Dockerfile is on this machine)"
    docker build -q -t de25-nano-kernel "$top/kernel" >/dev/null
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e top="$top" -e stamp="$stamp" -e rev="$KERNEL_REVISION" \
        -v "$top":"$top" -w "$work/linux" de25-nano-kernel sh -euc "$build"
fi
# dpkg-buildpackage leaves the packages beside the build directory.
rm -f "$out"/linux-image-*.deb
deb=$(ls "$work"/linux-image-*_arm64.deb 2>/dev/null | grep -v -- '-dbg_' | head -n 1)
[ -n "$deb" ] || { echo "kernel/build.sh: no linux-image package in $work" >&2; exit 1; }
cp "$deb" "$out/"
for o in SENSORS_ALTERA_SOCFPGA_HWMON=y DW_AXI_DMAC=m FB_SIMPLE=y OF_CONFIGFS=y; do
    grep -q "^CONFIG_$o" "$out/config" || { echo "kernel/build.sh: CONFIG_$o is not in the result" >&2; exit 1; }
done
# The board's device tree as the package installs it. boot.cmd names it (fdtfile); the core
# images' overlays need its __symbols__; and Linux has the QSPI flash, /dev/mtd0, which
# de25-fpga writes, only if the tree describes the flash under the controller that U-Boot
# enables (an rc4 build without the flash node booted fine and had no /dev/mtd0).
dtb=altera/socfpga_agilex5_de25_nano.dtb
# Always from the package itself, with dpkg-deb from the container when this machine has none;
# never a board.dtb left by an earlier build.
rm -f "$work/board.dtb"
if command -v dpkg-deb >/dev/null; then
    debx() { dpkg-deb "$@"; }
else
    docker build -q -t de25-nano-kernel "$top/kernel" >/dev/null
    debx() { docker run --rm -i -v "$top":"$top" de25-nano-kernel dpkg-deb "$@"; }
fi
pkg=$(debx -f "$deb" Package)
debx --fsys-tarfile "$deb" | tar -xO "./usr/lib/${pkg}/$dtb" > "$work/board.dtb" 2>/dev/null || :
[ -s "$work/board.dtb" ] || { echo "kernel/build.sh: the package has no $dtb" >&2; exit 1; }
for s in __symbols__ cdns,qspi-nor jedec,spi-nor fixed-partitions; do
    grep -q -a -F "$s" "$work/board.dtb" ||
        { echo "kernel/build.sh: the board's device tree has no $s (see the comment above this check)" >&2; exit 1; }
done
touch "$out/.built"
ls -l "$out"

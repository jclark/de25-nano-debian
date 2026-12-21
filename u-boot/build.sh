#!/bin/sh
# Build Task B: TF-A and U-Boot for the DE25-Nano. See u-boot/README.md.
#
# Usage: u-boot/build.sh
# Output: out/u-boot/u-boot.itb            U-Boot with TF-A's bl31.bin inside, for the SD card
#         out/u-boot/u-boot-spl-dtb.hex    U-Boot's first stage, the SPL, for the HPS image (fpga/)
# Needs: Docker, git, and network access to github.com and Debian.
set -eu
top=$(cd "$(dirname "$0")/.." && pwd)
work=$top/work; out=$top/out/u-boot
mkdir -p "$work" "$out"

# TF-A from Altera: Terasic's de25-nano-v2.12.0 answers the kernel's SDM requests wrongly
# (README.md, Source).
TFA_REPO=https://github.com/altera-fpga/arm-trusted-firmware
TFA_BRANCH=socfpga_v2.15.0
TFA_COMMIT=09c4dc6628810d8570af69db43918d344f9e80e9
# Terasic's U-Boot, at the commit the board's factory loader was built from.
UBOOT_REPO=https://github.com/terasic/u-boot-socfpga
UBOOT_BRANCH=de25-nano-v2025.01
UBOOT_COMMIT=d0f8813fd6bf8191d49c8b8d2035ffd2ae10c413

fetch() {   # fetch DIR REPO BRANCH COMMIT
    if [ ! -d "$work/$1/.git" ]; then
        git clone --depth 1 -b "$3" "$2" "$work/$1"
    fi
    have=$(git -C "$work/$1" rev-parse HEAD)
    [ "$have" = "$4" ] || {
        echo "u-boot/build.sh: $work/$1 is at $have, expected $4 (has branch $3 moved?)" >&2
        exit 1
    }
}
fetch tf-a "$TFA_REPO" "$TFA_BRANCH" "$TFA_COMMIT"
fetch u-boot-socfpga "$UBOOT_REPO" "$UBOOT_BRANCH" "$UBOOT_COMMIT"

# The changes to the sources (README.md, Source), applied to clean files each time.
# Both are built from clean every time, a minute or two: neither build notices a change of
# compiler or of options on its own.
git -C "$work/tf-a" checkout -q -- .
git -C "$work/tf-a" clean -fdxq
git -C "$work/tf-a" apply "$top/u-boot/tf-a-cmd-desc-wrap.patch"
git -C "$work/tf-a" apply "$top/u-boot/tf-a-tsn-global.patch"
git -C "$work/u-boot-socfpga" checkout -q -- .
git -C "$work/u-boot-socfpga" clean -fdxq
git -C "$work/u-boot-socfpga" apply "$top/u-boot/qspi-flash.patch"
git -C "$work/u-boot-socfpga" apply "$top/u-boot/phy-address.patch"

# The build date U-Boot and its SPL carry: that of Terasic's commit, not the time of the
# build, so that the SPL changes only when its source or configuration does, and a change to
# U-Boot alone does not make the FPGA design again (below).
date=$(git -C "$work/u-boot-socfpga" log -1 --format=%ct)
# TF-A puts the time of its build in BL31 ("Built : ..."), so u-boot.itb would differ at every
# build of TF-A: the time of TF-A's commit instead, written as TF-A writes it.
tfa_time=$(TZ=UTC git -C "$work/tf-a" log -1 --format=%cd --date=format-local:'%H:%M:%S, %b %e %Y')

# The container: Debian trixie on amd64 with its arm64 cross-compiler (u-boot/Dockerfile).
# --pull: the newest trixie, so that the container is up to date, and the amd64 one whatever
# image of that name this machine has.
# Without the network --pull fails: then the trixie image this machine has, if any.
docker build -q --pull --platform linux/amd64 -t de25-nano-uboot "$top/u-boot" >/dev/null 2>&1 || {
    echo "u-boot/build.sh: could not fetch the newest debian:trixie: building the container from the one here"
    docker build -q --platform linux/amd64 -t de25-nano-uboot "$top/u-boot" >/dev/null
}
docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" -e HOME=/tmp -e SOURCE_DATE_EPOCH="$date" -e tfa_time="$tfa_time" \
    -v "$top":"$top" -w "$work" de25-nano-uboot sh -euc '
    jobs=$(nproc)
    # TF-A first: U-Boot packs its bl31.bin into u-boot.itb. The console of the board is
    # UART1; the Altera TF-A defaults to UART0, which is held in reset, and BL31 then hangs.
    # (No apostrophes in this block: it is inside single quotes.)
    make -C tf-a -j"$jobs" PLAT=agilex5 SOCFPGA_UART_CONFIG=1 BUILD_MESSAGE_TIMESTAMP="\"$tfa_time\"" bl31
    cd u-boot-socfpga
    ln -sf ../tf-a/build/agilex5/release/bl31.bin .
    make socfpga_agilex5_de25_nano_defconfig
    scripts/kconfig/merge_config.sh -m .config "'"$top"'/u-boot/de25-nano.fragment"
    make olddefconfig
    make -j"$jobs"
'
cp "$work/u-boot-socfpga/u-boot.itb" "$out/"
# The SPL goes into the HPS image (Task F): replaced only when it has changed, so that its date
# tells the Makefile whether the FPGA design has to be made again.
spl=$work/u-boot-socfpga/spl/u-boot-spl-dtb.hex
cmp -s "$spl" "$out/u-boot-spl-dtb.hex" || cp "$spl" "$out/"
for opt in CONFIG_OF_LIBFDT_OVERLAY CONFIG_OF_BOARD_SETUP CONFIG_OF_SYSTEM_SETUP CONFIG_LED_SW_BLINK CONFIG_CMD_LED CONFIG_CMD_HASH; do
    grep -q "^$opt=y" "$work/u-boot-socfpga/.config" || {
        echo "u-boot/build.sh: the config fragment did not take effect ($opt)" >&2; exit 1; }
done
ls -l "$out"

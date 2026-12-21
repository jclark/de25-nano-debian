#!/bin/sh
# Runs inside the packaging container (packages/build.sh, packages/mkdeb-core). Makes one
# binary package with dpkg-deb from files that are already built; there is nothing to compile.
#
#   inner.sh tools     VERSION OUTDIR
#   inner.sh u-boot    VERSION ITB OUTDIR
#   inner.sh hps-image NAME VERSION RPD OUTDIR
#   inner.sh core      NAME HPS-IMAGE VERSION INDIR OUTDIR   INDIR holds fpga.rbf and fpga.dtbo
#   inner.sh keyring   VERSION KEY OUTDIR                    KEY is the archive's public key
#   inner.sh kernel    KERNEL-DEB OUTDIR                     the package that names the kernel
#   inner.sh headers   HEADERS-DEB OUTDIR                    the package that names its headers
#   inner.sh hps-check HPS-IMAGE-DEB RBF                     no package: the core loads on that image
set -eu
umask 022       # the modes in the packages do not depend on who builds them
here=$(cd "$(dirname "$0")" && pwd)
maint="de25-nano-debian project <de25-nano-debian@users.noreply.github.com>"
home=https://github.com/jclark/de25-nano-debian
stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"; mkdir -p "$stage/DEBIAN"

installed_size() {  # in KiB, as dpkg-gencontrol counts it: a file or symlink is its size
    # rounded up to a whole KiB, each hard-linked file once; anything else (a directory) is 1.
    # Not "du", which counts the blocks of the file system the staging directory is on. The
    # control file is left out: it is being written, and dpkg-gencontrol counts before it is.
    find "$stage" ! -path "$stage/DEBIAN/control" -printf '%y %s %i %n\n' | awk '
        $1 == "f" || $1 == "l" { if (!($3 in seen)) t += int(($2 + 1023) / 1024); if ($4 > 1) seen[$3] = 1; next }
        { t += 1 }
        END { print t }'
}
control() {   # control PACKAGE VERSION ARCH DEPENDS SYNOPSIS; the long description on stdin
    # EXTRA_FIELDS, in the environment: more lines for the control file (Provides, ...)
    {
        echo "Package: $1"
        echo "Version: $2"
        echo "Architecture: $3"
        echo "Maintainer: $maint"
        echo "Installed-Size: $(installed_size)"
        [ -z "$4" ] || echo "Depends: $4"
        [ -z "${EXTRA_FIELDS:-}" ] || printf '%s\n' "$EXTRA_FIELDS"
        echo "Section: admin"
        echo "Priority: optional"
        echo "Homepage: $home"
        echo "Description: $5"
        sed -e 's/^$/./' -e 's/^/ /'
    } > "$stage/DEBIAN/control"
}
script() {    # script NAME: a maintainer script, from stdin
    { printf '#!/bin/sh\nset -e\n'; cat; } > "$stage/DEBIAN/$1"
    chmod 755 "$stage/DEBIAN/$1"
}
copyright() { # copyright PACKAGE: /usr/share/doc/PACKAGE/copyright, from stdin
    install -d "$stage/usr/share/doc/$1"
    cat > "$stage/usr/share/doc/$1/copyright"
}
finish() {    # finish PACKAGE VERSION ARCH OUTDIR
    mkdir -p "$4"
    deb=$4/$1_$2_$3.deb
    rm -f "$deb"
    dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb" >/dev/null
    echo "$deb"
}

kind=$1; shift
case $kind in
tools)
    version=$1; out=$2
    t=$here/fpga-tools
    install -d "$stage/usr/sbin" "$stage/usr/lib/udev/rules.d" \
        "$stage/usr/lib/systemd/system" "$stage/etc/default" "$stage/usr/share/man/man8"
    install -m 755 "$t/de25-fpga" "$t/de25-fan-curve" "$t/de25-hdmi-init" "$stage/usr/sbin/"
    install -m 644 "$t/60-de25-fan.rules" "$stage/usr/lib/udev/rules.d/60-de25-fan.rules"
    install -m 644 "$t/de25-hdmi-init.service" "$stage/usr/lib/systemd/system/de25-hdmi-init.service"
    install -m 644 "$t/de25-fan.default" "$stage/etc/default/de25-fan"
    gzip -9n -c "$t/man/de25-fpga.8" > "$stage/usr/share/man/man8/de25-fpga.8.gz"
    install -d "$stage/usr/lib/de25-nano"
    dtc -q -I dts -O dtb -o "$stage/usr/lib/de25-nano/emac0-fpga-clock.dtbo" "$t/emac0-fpga-clock.dtso"
    echo /etc/default/de25-fan > "$stage/DEBIAN/conffiles"
    copyright de25-nano-fpga-tools < "$here/../LICENSE"
    script postinst <<'EOF'
if [ "$1" = configure ]; then
    # Enabled when the package is first installed, not again at every upgrade: an
    # administrator who has disabled the unit keeps it disabled.
    if [ -z "$2" ]; then
        systemctl enable de25-hdmi-init.service >/dev/null 2>&1 || true
    fi
    if [ -d /run/systemd/system ]; then
        systemctl daemon-reload || true
        udevadm control --reload || true
    fi
fi
EOF
    script prerm <<'EOF'
if [ "$1" = remove ]; then
    systemctl disable de25-hdmi-init.service >/dev/null 2>&1 || true
fi
EOF
    # It cannot manage release 0.2's boot package, whose HPS image is where it does not look:
    # an upgrade that cannot remove that package (apt upgrade) keeps the old tools too. And
    # it names the PTP clock setting emac0-clock, which U-Boot's boot script reads only from
    # 0.8 on (0.7 read eth0-clock.txt).
    EXTRA_FIELDS="Breaks: de25-nano-boot-base (<< 0.3), de25-nano-u-boot (<< 0.8)" \
    control de25-nano-fpga-tools "$version" all "u-boot-menu, mtd-utils, i2c-tools, kmod" \
        "DE25-Nano: de25-fpga, for the FPGA's core image and the flash" <<'EOF'
de25-fpga chooses the core image that U-Boot loads into the FPGA at boot, and has the
board's flash written with the HPS image that core needs. It puts U-Boot on the SD
card when the U-Boot package is installed or upgraded.

Also here: the udev rule, script and settings that set the fan curve, and the script
and unit that set up the HDMI transmitter. They do nothing until a core image that
connects those chips is loaded.
EOF
    finish de25-nano-fpga-tools "$version" all "$out"
    ;;
u-boot)
    version=$1; itb=$2; out=$3
    d=$stage/usr/lib/de25-nano/u-boot
    install -d "$d"
    install -m 644 "$itb" "$d/u-boot.itb"
    # mkimage puts a date in the script's header: a fixed one, so that the same boot.cmd gives
    # the same boot.scr (check-versions.sh compares the package with the listed one).
    SOURCE_DATE_EPOCH=0 mkimage -A arm64 -T script -C none -n "DE25-Nano boot script" -d "$here/boot/boot.cmd" "$d/boot.scr" >/dev/null
    chmod 644 "$d/boot.scr"
    # The board's device tree where boot.scr looks for it, for kernels that have it elsewhere
    # (dtb-link): when this package is installed, and when a kernel is installed or removed.
    install -m 755 "$here/boot/dtb-link" "$d/dtb-link"
    install -d "$stage/etc/kernel/postinst.d" "$stage/etc/kernel/prerm.d"
    for h in postinst:add prerm:remove; do
        hook=${h%:*}
        printf '#!/bin/sh\n# From de25-nano-u-boot: see /usr/lib/de25-nano/u-boot/dtb-link.\n[ -x /usr/lib/de25-nano/u-boot/dtb-link ] || exit 0\nexec /usr/lib/de25-nano/u-boot/dtb-link %s "$1"\n' "${h#*:}" \
            > "$stage/etc/kernel/$hook.d/de25-nano-dtb-link"
        chmod 755 "$stage/etc/kernel/$hook.d/de25-nano-dtb-link"
        echo "/etc/kernel/$hook.d/de25-nano-dtb-link" >> "$stage/DEBIAN/conffiles"
    done
    copyright de25-nano-u-boot <<EOF
u-boot.itb holds U-Boot (GPL-2.0-or-later), built from Terasic's source, and TF-A
(BSD-3-Clause), built from Altera's source, at the commits named in u-boot/build.sh of
$home, with the patches and configuration fragment in that
directory (one of the patches is from nixos-fpga, MIT; its notice is in the patch file).
boot.scr is packages/boot/boot.cmd of that repository (MIT).
EOF
    script postinst <<'EOF'
# Put u-boot.itb and boot.scr on the card. The flash is never written here. First the links
# that this boot.scr needs for kernels from before 7.4-rc4. If those or the card cannot be
# written, the package is left unconfigured and the card keeps what it had.
if [ "$1" = configure ]; then
    /usr/lib/de25-nano/u-boot/dtb-link add
    de25-fpga hook u-boot
fi
EOF
    control de25-nano-u-boot "$version" arm64 "de25-nano-fpga-tools (>= 0.6)" \
        "DE25-Nano: U-Boot and its boot script, for the SD card" <<'EOF'
U-Boot (with TF-A's BL31 inside u-boot.itb) and the boot script that go on the SD
card's FAT partition. The SPL in the board's flash loads u-boot.itb; it works whatever
the flash holds, the factory contents included.

Installing or upgrading this package puts both files on the card, keeping the
u-boot.itb that was there as u-boot-previous.itb. The flash is never written by
installing a package.
EOF
    finish de25-nano-u-boot "$version" arm64 "$out"
    ;;
hps-image)
    name=$1; version=$2; rpd=$3; out=$4
    d=$stage/usr/lib/de25-nano/hps-image/$name
    install -d "$d"
    install -m 644 "$rpd" "$d/hps.rpd"
    copyright "de25-nano-hps-image-$name" <<EOF
hps.rpd holds U-Boot's SPL (GPL-2.0-or-later), built from Terasic's source as named in
u-boot/build.sh of $home, and the SoC configuration of the
FPGA design in fpga/ of that repository, which is Altera's reference design (MIT) with
the changes there (MIT), with Altera's SDM firmware as Quartus puts it in.
EOF
    script postinst <<EOF
# Say so if the board runs a core for this HPS image and the flash holds another build of it.
# The flash is never written here.
if [ "\$1" = configure ]; then
    de25-fpga hook hps-image $name || true
fi
EOF
    # It takes the place of the boot package of the same name from before the split (release
    # 0.2), which held this HPS image together with u-boot.itb and boot.scr; core packages
    # built then depend on that name.
    EXTRA_FIELDS="Provides: de25-nano-boot-$name
Conflicts: de25-nano-boot-$name
Replaces: de25-nano-boot-$name" \
    control "de25-nano-hps-image-$name" "$version" arm64 "de25-nano-fpga-tools (>= 0.3), de25-nano-u-boot" \
        "DE25-Nano: HPS image for the flash ($name)" <<EOF
The HPS image for the board's flash, Altera's phase 1 of an HPS-first boot: the SoC's
settings (its pins and memory, and which of its peripherals are routed to the FPGA) and
U-Boot's SPL.

Installing this package does not write the flash. "de25-fpga select" does when the
chosen core needs it, and "de25-fpga flash-write" does; both ask first.

Core images (packages de25-nano-core-...) built for the SoC settings named "$name"
load on this HPS image.
EOF
    finish "de25-nano-hps-image-$name" "$version" arm64 "$out"
    ;;
core)
    name=$1; boot=$2; version=$3; in=$4; out=$5
    case $boot in ''|*[!a-z0-9-]*) echo "inner.sh: \"$boot\" is not the name of an HPS image" >&2; exit 1 ;; esac
    d=$stage/usr/lib/de25-nano/core/$name
    install -d "$d"
    install -m 644 "$in/fpga.rbf" "$in/fpga.dtbo" "$d/"
    echo "$boot" > "$d/boot"
    if [ -f "$in/copyright" ]; then
        copyright "de25-nano-core-$name" < "$in/copyright"
    else
        copyright "de25-nano-core-$name" <<EOF
fpga.rbf is built with Altera's Quartus Prime Pro from Altera's reference design for the
board (MIT) with the changes in fpga/ of $home (MIT).
EOF
    fi
    script postinst <<EOF
# If this core is the selected one, put the new version where the boot uses it. If the card
# cannot be written, the package is left unconfigured and the card keeps the version it has.
if [ "\$1" = configure ]; then
    de25-fpga hook core-configure $name
fi
EOF
    script prerm <<EOF
if [ "\$1" = remove ]; then
    de25-fpga hook core-remove $name || true
fi
EOF
    {
        cat <<EOF
A core image for the DE25-Nano's FPGA, with its device tree overlay. U-Boot loads the
selected core image at boot; "de25-fpga select $name" selects this one. It loads on the
HPS image of de25-nano-hps-image-$boot.
EOF
        [ -z "${DESCRIPTION:-}" ] || printf '\n%s\n' "$DESCRIPTION"
    } | control "de25-nano-core-$name" "$version" arm64 "de25-nano-hps-image-$boot, de25-nano-fpga-tools (>= 0.3)" \
        "DE25-Nano: FPGA core image ($name)"
    finish "de25-nano-core-$name" "$version" arm64 "$out"
    ;;
keyring)
    version=$1; key=$2; out=$3
    install -d "$stage/usr/share/keyrings" "$stage/etc/apt/sources.list.d"
    install -m 644 "$key" "$stage/usr/share/keyrings/de25-nano-archive-keyring.asc"
    install -m 644 "$here/archive-keyring/de25-nano.sources" "$stage/etc/apt/sources.list.d/de25-nano.sources"
    echo /etc/apt/sources.list.d/de25-nano.sources > "$stage/DEBIAN/conffiles"
    copyright de25-nano-archive-keyring < "$here/../LICENSE"
    control de25-nano-archive-keyring "$version" all "" \
        "DE25-Nano: the key and the address of this project's APT archive" <<EOF
The public key that signs the APT archive of $home,
and the APT source for it, /etc/apt/sources.list.d/de25-nano.sources. With this package
installed, "apt update" and "apt full-upgrade" bring this project's packages up to date
together with Debian's.
EOF
    finish de25-nano-archive-keyring "$version" all "$out"
    ;;
kernel)
    kdeb=$1; out=$2
    kpkg=$(dpkg-deb -f "$kdeb" Package); kver=$(dpkg-deb -f "$kdeb" Version)
    # kernel/build.sh sets the kernel package's version: 7.4.0~rc4+202611260601-1, the
    # kernel's version, the time of its source's last commit and KERNEL_REVISION. The kernel
    # package has a new name for each commit; this one's version is the same with a dot,
    # 7.4.0~rc4+202611260601.1, so it is higher for a newer commit or a higher revision.
    case $kpkg:$kver in
    linux-image-*-de25-nano-*:*+[0-9]*-[0-9]*) ;;
    *) echo "inner.sh: $kpkg $kver is not a kernel package of kernel/build.sh" >&2; exit 1 ;;
    esac
    version=${kver%-*}.${kver##*-}
    copyright linux-image-de25-nano < "$here/../LICENSE"
    # These kernels have the board's device tree under altera/, which only the boot script of
    # de25-nano-u-boot 0.5 on looks in.
    control linux-image-de25-nano "$version" arm64 "$kpkg (= $kver), de25-nano-u-boot (>= 0.5)" \
        "DE25-Nano: the newest kernel built for the board" <<EOF
Depends on the newest kernel package built by $home,
so that upgrading this package installs it. A kernel installed that way can be removed
by "apt autoremove" once a newer one is installed; apt keeps the running kernel.
EOF
    finish linux-image-de25-nano "$version" arm64 "$out"
    ;;
headers)
    hdeb=$1; out=$2
    hpkg=$(dpkg-deb -f "$hdeb" Package); hver=$(dpkg-deb -f "$hdeb" Version)
    # The same version as linux-image-de25-nano's (above), from the headers package of the
    # same kernel.
    case $hpkg:$hver in
    linux-headers-*-de25-nano-*:*+[0-9]*-[0-9]*) ;;
    *) echo "inner.sh: $hpkg $hver is not a headers package of kernel/build.sh" >&2; exit 1 ;;
    esac
    version=${hver%-*}.${hver##*-}
    copyright linux-headers-de25-nano < "$here/../LICENSE"
    # gcc-14: the compiler the kernel was built with (trixie's), as Debian's headers packages
    # depend on theirs. A module build with these headers runs "gcc" (Debian's headers name
    # gcc-14 itself, through a change to the kernel's Makefile that mainline does not have),
    # which is the gcc package's, gcc 14 in trixie, and make.
    control linux-headers-de25-nano "$version" arm64 "$hpkg (= $hver), gcc-14, gcc (>= 4:14), make" \
        "DE25-Nano: the headers of the newest kernel built for the board" <<EOF
Depends on the headers package of the newest kernel built by $home,
the one linux-image-de25-nano depends on, so that upgrading both together installs the
headers for the new kernel. dkms builds its modules for a kernel with them.
EOF
    finish linux-headers-de25-nano "$version" arm64 "$out"
    ;;
hps-check)
    deb=$1; rbf=$2
    # The HPS IO hash, as de25-fpga reads it (core_hash and image_hash there).
    u32() { od -v -An -tu4 -j "$2" -N 4 "$1" | tr -d ' \n'; }
    hex() { od -v -An -tx1 -j "$2" -N "$3" "$1" | tr -d ' \n'; }
    dpkg-deb --fsys-tarfile "$deb" | tar -x -C "$stage" --wildcards './usr/lib/de25-nano/hps-image/*/hps.rpd'
    rpd=$(ls "$stage"/usr/lib/de25-nano/hps-image/*/hps.rpd)
    ih=; [ "$(u32 "$rpd" 2097152)" != 2539021715 ] || ih=$(hex "$rpd" 2097992 32)
    io=$(u32 "$rbf" 1032); ch=; [ "$(u32 "$rbf" "$io")" != 2539021715 ] || ch=$(hex "$rbf" $((io + 884)) 32)
    if [ -z "$ih" ] || [ "$ih" != "$ch" ]; then
        echo "inner.sh: the HPS IO hash of the HPS image in $deb (${ih:-none}) is not that of the core $rbf (${ch:-none})." >&2
        echo "The SoC settings have changed: raise HPS_IMAGE_VERSION in packages/VERSIONS (packages/README.md)." >&2
        exit 1
    fi
    echo "inner.sh: the kept HPS image has the core's HPS IO hash, ${ih%"${ih#????????}"}..."
    ;;
*)
    echo "inner.sh: unknown kind $kind" >&2; exit 2
    ;;
esac

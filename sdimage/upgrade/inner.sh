#!/bin/sh
# Run by sdimage/upgrade-test.sh, as root in a privileged container: an earlier release's
# card upgraded to new packages, in an arm64 chroot made from its image, in several ways.
# /in/card.img: the old card's image; /debs: the new .deb files; /out: the logs.
set -eu
w=/w; mkdir -p $w
# The new packages as a plain local APT repository, which the chroot's apt reads.
mkdir -p $w/archive; cp /debs/*.deb $w/archive/
(cd $w/archive && for f in *.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$f"; echo "Size: $(stat -c %s "$f")"; echo "SHA256: $(sha256sum < "$f" | cut -d' ' -f1)"; echo
done > Packages)
dtb=socfpga_agilex5_de25_nano.dtb
fails=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAILED: $1"; fails=$((fails + 1)); }

echo "# unpacking the old card's image"
part() { sfdisk -d /in/card.img | sed -n "s/^.*card.img$1 : start= *\([0-9]*\), size= *\([0-9]*\).*/\1 \2/p"; }
set -- $(part 1); dd if=/in/card.img of=$w/fat.img bs=512 skip=$1 count=$2 status=none
set -- $(part 2); dd if=/in/card.img of=$w/root.img bs=512 skip=$1 count=$2 status=none
mkdir -p $w/base $w/fat-base
debugfs -R "rdump / $w/base" $w/root.img >/dev/null 2>&1
mcopy -s -i $w/fat.img '::*' $w/fat-base/
ls $w/base | tr '\n' ' '; echo
echo "old card: $(grep -E '^(kernel|de25)' $w/base/etc/de25-nano-image | tr '\n' ' ')"
has_old() { grep -q "^$1 " $w/base/etc/de25-nano-image; }  # has_old PACKAGE: the old card has it

in_root() { chroot "$r" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 "$@"; }

setup() {     # setup NAME WHAT: a fresh copy of the old card, mounted as on a board
    name=$1; r=$w/$name
    echo; echo "### $name"
    echo "# $2"
    rm -rf "$r" "$w/fat-$name"
    cp -a $w/base "$r"; cp -a $w/fat-base "$w/fat-$name"
    mount --bind "$w/fat-$name" "$r/boot/firmware"
    mount -t proc proc "$r/proc"
    # A /dev of its own, with no flash device: never this machine's (its /dev/mtd0 can be the
    # PC's own firmware flash, which de25-fpga would try to write).
    mount -t tmpfs -o mode=755 dev "$r/dev"
    for n in null:1:3 zero:1:5 full:1:7 random:1:8 urandom:1:9 tty:5:0; do
        mknod -m 666 "$r/dev/${n%%:*}" c $(echo "${n#*:}" | tr : ' ')
    done
    if ls "$r"/dev/mtd* >/dev/null 2>&1; then
        echo "FAILED: a flash device is in the chroot's /dev; stopping"; exit 1
    fi
    mkdir -p "$r/archive" "$r/debs"; mount --bind $w/archive "$r/archive"; mount --bind /debs "$r/debs"
    # No Debian archive (no network), no services started.
    mkdir -p "$r/root/apt-off"; mv "$r"/etc/apt/sources.list.d/* "$r/root/apt-off/" 2>/dev/null || :
    [ ! -f "$r/etc/apt/sources.list" ] || mv "$r/etc/apt/sources.list" "$r/root/apt-off/"
    printf '#!/bin/sh\nexit 101\n' > "$r/usr/sbin/policy-rc.d"; chmod 755 "$r/usr/sbin/policy-rc.d"
    rel_old=$(ls "$r/boot" | sed -n 's/^vmlinuz-//p' | head -n 1)
}
teardown() { umount "$r/archive" "$r/debs" "$r/dev" "$r/proc" "$r/boot/firmware"; }
keyring() {   # the keyring package, with its source pointed at the local repository
    in_root sh -c 'dpkg -i /archive/de25-nano-archive-keyring_*_all.deb' > "$w/$name.log" 2>&1
    printf 'Types: deb\nURIs: file:/archive\nSuites: ./\nTrusted: yes\n' \
        > "$r/etc/apt/sources.list.d/de25-nano.sources"
    in_root apt-get update >> "$w/$name.log" 2>&1
}
run() {       # run DESCRIPTION COMMAND...: in the chroot, output to the log
    d=$1; shift
    if in_root "$@" >> "$w/$name.log" 2>&1; then ok "$d"; else bad "$d (exit $?)"; tail -n 15 "$w/$name.log" | sed 's/^/      /'; fi
}
check() {     # what must hold on any upgraded card
    a=$(in_root dpkg --audit); [ -z "$a" ] && ok "dpkg has nothing half done" || bad "dpkg --audit: $a"
    in_root dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'de25-nano-*' 'linux-image-*' | sed 's/^/    /'
    menu=$r/boot/extlinux/extlinux.conf
    n=0
    for d in $(sed -n 's/^[[:space:]]*fdtdir[[:space:]]*//p' "$menu"); do
        n=$((n + 1))
        if [ -f "$r$d/altera/$dtb" ]; then ok "boot menu entry $n: ${d}altera/$dtb is there$( [ -L "$r$d/altera" ] && echo ', through the link to intel/')"
        else bad "boot menu entry $n: no ${d}altera/$dtb"; fi
    done
    [ $n -gt 0 ] || bad "no fdtdir line in the boot menu"
    first=$(sed -n 's/^[[:space:]]*linux[[:space:]]*\/boot\/vmlinuz-//p' "$menu" | head -n 1)
    echo "    first boot menu entry: $first"
    for f in u-boot.itb boot.scr; do
        if cmp -s "$r/usr/lib/de25-nano/u-boot/$f" "$r/boot/firmware/$f"; then ok "$f on the card is the U-Boot package's"
        else bad "$f on the card is not the U-Boot package's"; fi
    done
    grep -a -q 'altera/' "$r/boot/firmware/boot.scr" && ok "boot.scr on the card looks under altera/" || bad "boot.scr on the card does not name altera/"
    echo "    de25-fpga status:"; in_root de25-fpga status 2>&1 | sed 's/^/      /' || :
    grep -E -i 'warning|error|not empty' "$w/$name.log" | grep -v -E '^(Get|Hit|Ign):' | sort -u | sed 's/^/    log: /' || :
}

setup documented "the order install.md gives"
keyring
run "apt install linux-image-de25-nano" apt-get install -y linux-image-de25-nano
run "apt full-upgrade" apt-get full-upgrade -y
check
run "apt autoremove" apt-get autoremove -y
echo "    the old kernel $rel_old: $(in_root dpkg-query -W -f='${db:Status-Abbrev}' "linux-image-$rel_old" 2>&1)"
run "removing the old kernel $rel_old" apt-get purge -y "linux-image-$rel_old"
[ ! -e "$r/usr/lib/linux-image-$rel_old" ] && ok "its directory is gone, link and all" || { bad "its directory is left: $(ls -la "$r/usr/lib/linux-image-$rel_old")"; }
check
teardown

setup full-upgrade-only "full-upgrade without installing the kernel metapackage first"
keyring
run "apt full-upgrade" apt-get full-upgrade -y
check
teardown

setup by-hand "the release's .deb files installed by hand"
run "apt install ./*.deb" sh -c 'apt-get install -y /debs/*.deb'
check
teardown

if has_old de25-nano-core-base; then
setup selected "a card on which the base core was selected before (its flash write still waiting)"
run "before: de25-fpga select --yes base" de25-fpga select --yes base
keyring
run "apt install linux-image-de25-nano" apt-get install -y linux-image-de25-nano
run "apt full-upgrade" apt-get full-upgrade -y
check
for f in fpga.rbf; do
    cmp -s "$r/usr/lib/de25-nano/core/base/$f" "$r/boot/firmware/$f" && ok "$f on the card is the new core's" || bad "$f on the card is not the new core's"
done
cmp -s "$r/usr/lib/de25-nano/core/base/fpga.dtbo" "$r/boot/dtbo/fpga.dtbo" && ok "the overlay is the new core's" || bad "the overlay is not the new core's"
teardown
fi

setup no-fpga "a card without the FPGA packages (as from de25-nano-nofpga.img), and an upgrade that stops after the kernel: U-Boot must have come with it"
fp=$(in_root dpkg-query -W -f='${Package}\n' 'de25-nano-core-*' 'de25-nano-boot-*' 'de25-nano-hps-image-*' 2>/dev/null | tr '\n' ' ')
[ -z "$fp" ] || run "before: removing $fp" sh -c "dpkg --purge $fp"
keyring
run "apt install linux-image-de25-nano, and nothing more" apt-get install -y linux-image-de25-nano
check
run "then apt full-upgrade" apt-get full-upgrade -y
check
teardown

setup upgrade-only "apt upgrade instead of full-upgrade: what it does must hang together"
keyring
oldtools=$(in_root dpkg-query -W -f='${Version}' de25-nano-fpga-tools)
run "apt upgrade" apt -y upgrade
tools=$(in_root dpkg-query -W -f='${Version}' de25-nano-fpga-tools)
# Release 0.2's boot package: tools from 0.3 on cannot manage it, and say so (Breaks).
boot=$(in_root dpkg-query -W -f='${db:Status-Abbrev}' de25-nano-boot-base 2>/dev/null || :)
case $tools:$boot in
"$oldtools":*) ok "the tools were held back ($tools)" ;;
*:ii*) bad "tools $tools with the old boot package still installed" ;;
*) ok "tools $tools" ;;
esac
a=$(in_root dpkg --audit); [ -z "$a" ] && ok "dpkg has nothing half done" || bad "dpkg --audit: $a"
in_root dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'de25-nano-*' 'linux-image-*' | sed 's/^/    /'
run "then apt full-upgrade" apt-get full-upgrade -y
check
teardown

echo
for l in $w/*.log; do cp "$l" /out/; done
[ $fails = 0 ] && echo "RESULT: all checks passed" || { echo "RESULT: $fails checks FAILED"; exit 1; }

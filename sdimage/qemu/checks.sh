# Run on the system in QEMU by sdimage/qemu/inner.sh: "first" after the first boot, "second"
# after a restart. KREL is the kernel release expected.
fail=0; n=0
ok() { n=$((n + 1)); echo "ok $n: $1"; }
bad() { n=$((n + 1)); fail=1; echo "FAILED $n: $1"; [ ! -s /tmp/out ] || sed 's/^/    /' /tmp/out; }
run() { desc=$1; shift; if "$@" > /tmp/out 2>&1; then ok "$desc"; else bad "$desc"; fi; }
no() { desc=$1; shift; if "$@" > /tmp/out 2>&1; then bad "$desc"; else ok "$desc"; fi; }
has() { desc=$1; pat=$2; shift 2; "$@" > /tmp/out 2>&1; if grep -q -- "$pat" /tmp/out; then ok "$desc"; else bad "$desc (wanted: $pat)"; fi; }
lib=/usr/lib/de25-nano; fat=/boot/firmware

run "the kernel is $KREL" test "$(uname -r)" = "$KREL"
state=$(systemctl is-system-running --wait 2>/dev/null)
systemctl --failed --no-legend > /tmp/out 2>&1
if [ "$state" = running ]; then ok "the system is running, no unit failed"; else bad "the system is $state"; fi
run "the host name came from the FAT partition" test "$(hostname)" = qemutest
run "the root file system grew to the card" test "$(df --output=size -BM / | tail -n 1 | tr -dc 0-9)" -gt 1500
no "the first-boot unit is switched off" systemctl is-enabled de25-firstboot.service
run "ssh accepts keys only" grep -q 'PasswordAuthentication no' /etc/ssh/sshd_config.d/10-keys-only.conf
run "dpkg has nothing half installed" sh -c '[ -z "$(dpkg --audit)" ]'
# An image made without Task F has no HPS image and no core.
if [ -d $lib/core/base ]; then full=yes; pkgs="de25-nano-hps-image-base de25-nano-core-base"; else full=no; pkgs=; fi
for p in de25-nano-fpga-tools de25-nano-u-boot $pkgs "linux-image-$KREL" linux-image-de25-nano; do
    has "package $p is installed" '^ii' dpkg-query -W -f='${db:Status-Abbrev}\n' "$p"
done
has "the kernel is marked as installed automatically" "^linux-image-$KREL\$" apt-mark showauto
has "package de25-nano-archive-keyring is installed" '^ii' dpkg-query -W -f='${db:Status-Abbrev}\n' de25-nano-archive-keyring
has "apt has the project's archive as a source" 'jclark.github.io/de25-nano-debian/dists/trixie/InRelease' \
    sudo apt-get update --print-uris
run "the man page is there" man -w de25-fpga
has "de25-hdmi-init.service is enabled" 'enabled' systemctl is-enabled de25-hdmi-init.service
has "legacy HDMI setup was skipped without a simple framebuffer" 'ConditionResult=no' systemctl show -p ConditionResult de25-hdmi-init.service
for driver in hdlcd adv7511 simplefb; do
    has "$driver is built into the kernel" "/$driver\.ko$" cat "/lib/modules/$KREL/modules.builtin"
done
no "Linux has no flash, as on a factory board" test -e /dev/mtd0
has "status: no access to the flash" 'Flash: factory contents' sudo de25-fpga status
has "status: the card has the U-Boot package's U-Boot" 'U-Boot on the SD card: de25-nano-u-boot .*, as installed' sudo de25-fpga status
has "status: nothing selected" 'Selected core: none' sudo de25-fpga status
has "status: nothing running" 'Running core: none' sudo de25-fpga status
has "a user's login shell finds de25-fpga, and status needs no root" 'Selected core: none' bash -lc 'de25-fpga status'
[ $full = no ] || has "list shows the base core" '^base .*de25-nano-hps-image-base' sudo de25-fpga list
no "no core on the FAT partition of a new card" test -e $fat/fpga.rbf

if [ "$1" = first ] && [ $full = yes ]; then
    no "select without a yes changes nothing" sh -c 'echo n | sudo de25-fpga select base'
    no "and leaves no request for a flash write" test -e $fat/write-on-boot.rpd
    has "select asks for the flash write that the core needs" 'will be reflashed at the next boot' sudo de25-fpga select --yes base
    run "write-on-boot.rpd is the package's HPS image" cmp $lib/hps-image/base/hps.rpd $fat/write-on-boot.rpd
    run "the core image is on the FAT partition" cmp $lib/core/base/fpga.rbf $fat/fpga.rbf
    run "the overlay is where the boot menu looks" cmp $lib/core/base/fpga.dtbo /boot/dtbo/fpga.dtbo
    run "the boot menu names the overlay" grep -q 'fdtoverlays .*/boot/dtbo/fpga.dtbo' /boot/extlinux/extlinux.conf
    has "status shows the waiting write" 'Reflash: at the next boot (de25-nano-hps-image-base)' sudo de25-fpga status
    run "installing the packages again on the running system works" sh -c \
        'sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall /tmp/de25-nano-fpga-tools_*.deb \
         /tmp/de25-nano-u-boot_*.deb /tmp/de25-nano-hps-image-*.deb /tmp/de25-nano-core-*.deb > /tmp/reinstall.log 2>&1'
    has "and the U-Boot package was configured again" 'Setting up de25-nano-u-boot' cat /tmp/reinstall.log
    run "and the request for the flash write is still there" cmp $lib/hps-image/base/hps.rpd $fat/write-on-boot.rpd
    run "the core is still selected after that" sh -c "sudo de25-fpga status | grep -q 'Selected core: base'"
    run "the kernel package installs again" sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall /tmp/linux-image-*.deb
    run "the boot menu has an entry for the kernel" grep -q "linux /boot/vmlinuz-$KREL" /boot/extlinux/extlinux.conf
    run "dpkg has nothing half installed afterwards" sh -c '[ -z "$(dpkg --audit)" ]'
    # Put the card back as a new one, for the second boot.
    has "disable withdraws the reflash too" 'will not be reflashed' sudo de25-fpga disable
    no "and leaves no request" test -e $fat/write-on-boot.rpd
    no "the boot menu no longer names an overlay" grep -q fdtoverlays /boot/extlinux/extlinux.conf
fi
exit $fail

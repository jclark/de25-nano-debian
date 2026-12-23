#!/bin/sh
# Test de25-fpga off the board, against a made-up card and a file standing in for the flash
# (DE25_TEST_ROOT, see de25-fpga). Usage: packages/fpga-tools/test.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export DE25_TEST_ROOT=$t
fpga() { sh "$here/de25-fpga" "$@"; }
n=0
ok() { n=$((n + 1)); echo "ok $n: $1"; }
bad() { echo "FAILED: $1" >&2; exit 1; }
expect() { # expect PATTERN DESCRIPTION -- COMMAND...
    pat=$1; what=$2; shift 3
    out=$("$@" 2>&1) || true
    echo "$out" | grep -q -- "$pat" || { echo "$out" >&2; bad "$what (wanted: $pat)"; }
    ok "$what"
}
refuse() { # refuse DESCRIPTION -- COMMAND...: it must fail
    what=$1; shift 2
    if "$@" >/dev/null 2>&1; then bad "$what"; fi
    ok "$what"
}
blob() { head -c "$2" /dev/urandom > "$1"; }
lib=$t/usr/lib/de25-nano; fat=$t/boot/firmware; dt=$t/proc/device-tree/chosen
# Stand-ins with the structure de25-fpga reads (see core_hash and image_hash there): the
# section magic 0x97566593, the section type, and an HPS IO hash of 32 times one letter.
at() { printf "$3" | dd of="$1" bs=1 seek=$(($2)) conv=notrunc status=none; }   # at FILE OFFSET BYTES
magic='\223\145\126\227'
hash32() { printf "%.0s$1" $(seq 32); }
mkimage_() {    # mkimage_ FILE LETTER: an HPS image, a new build each time
    head -c $((0x200400)) /dev/zero > "$1"; blob "$1.r" 4096; dd if="$1.r" of="$1" conv=notrunc status=none; rm "$1.r"
    at "$1" 0x200000 "$magic"; at "$1" 0x20000c 'HPIO'; at "$1" 0x200348 "$(hash32 "$2")"
}
mkrbf() {       # mkrbf FILE LETTER: a core image, a new build each time
    head -c 8192 /dev/zero > "$1"; blob "$1.r" 1024; dd if="$1.r" of="$1" seek=6 bs=1024 conv=notrunc status=none; rm "$1.r"
    at "$1" 0x408 '\000\020\000\000'; at "$1" 0x1000 "$magic"; at "$1" 0x100c 'IO\000\000'; at "$1" 0x1374 "$(hash32 "$2")"
}
letter() { case $1 in base) echo B ;; other) echo O ;; *) echo X ;; esac; }
mkboot() { d=$lib/hps-image/$1; mkdir -p "$d"; mkimage_ "$d/hps.rpd" "$(letter "$1")"; }
u=$lib/u-boot
mkuboot() { mkdir -p "$u"; blob "$u/u-boot.itb" 512; blob "$u/boot.scr" 128; echo "emac0-clock.txt" >> "$u/boot.scr"; }   # a 0.8 or later script
card_is_uboot() { cmp -s "$u/u-boot.itb" "$fat/u-boot.itb" && cmp -s "$u/boot.scr" "$fat/boot.scr"; }
mkcore() { d=$lib/core/$1; mkdir -p "$d"; mkrbf "$d/fpga.rbf" "$(letter "$2")"; blob "$d/fpga.dtbo" 256; echo "$2" > "$d/boot"; }
running() { mkdir -p "$dt"; printf '%s\0' "$1" > "$dt/de25-nano,core"; printf '%s\0' "$2" > "$dt/de25-nano,boot"; }
not_running() { rm -rf "$dt"; }
r=0
reboot_() { r=$((r + 1)); echo "boot-$r" > "$t/proc/sys/kernel/random/boot_id"; rm -rf "$t/run"; }
selected() { [ -f "$fat/fpga.rbf" ] && cmp -s "$lib/core/$1/fpga.rbf" "$fat/fpga.rbf" && cmp -s "$lib/core/$1/fpga.dtbo" "$t/boot/dtbo/fpga.dtbo" && grep -q "^core=$1\$" "$fat/fpga-core.txt"; }
flash_is() { cmp -s -n "$(stat -c %s "$lib/hps-image/$1/hps.rpd")" "$t/dev/mtd0" "$lib/hps-image/$1/hps.rpd"; }
crc() { gzip -1 -c "$1" | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n'; }
mkdir -p "$fat" "$t/boot/dtbo" "$t/dev" "$t/proc/sys/kernel/random" "$t/proc/device-tree"
printf 'terasic,de25-nano\000intel,socfpga-agilex5\000' > "$t/proc/device-tree/compatible"
reboot_
mkboot base; mkcore base base; mkcore tic base; mkboot other; mkcore odd other; mkuboot
blob "$fat/u-boot.itb" 512; blob "$fat/boot.scr" 128     # as an older image left them

echo "# A factory board: no /dev/mtd0"
expect "Selected core: none" "status with nothing selected" -- fpga status
expect "Flash: factory contents" "status: the flash on a factory board" -- fpga status
expect "base .*for de25-nano-hps-image-base" "list" -- fpga list
refuse "select without a yes changes nothing" -- sh -c "echo n | sh '$here/de25-fpga' select base"
[ ! -e "$fat/fpga.rbf" ] && [ ! -e "$fat/write-on-boot.rpd" ] || bad "a declined select left files"
ok "a declined select leaves no files"
expect "will be reflashed at the next boot" "select has the flash written and puts the core in place" -- fpga select --yes base
cmp -s "$lib/hps-image/base/hps.rpd" "$fat/write-on-boot.rpd" || bad "write-on-boot.rpd"
grep -q "^flash_new_crc=$(crc "$lib/hps-image/base/hps.rpd")\$" "$fat/write-on-boot.txt" || bad "crc32 in write-on-boot.txt"
card_is_uboot || bad "U-Boot not put on the card"
[ -f "$fat/u-boot-previous.itb" ] || bad "the previous u-boot.itb was not kept"
selected base || bad "base not selected"
ok "the request, U-Boot and the core are all on the card"
expect "Reflash: at the next boot (de25-nano-hps-image-base)" "status shows the waiting write" -- fpga status
expect "will be loaded at the next boot" "status before the reboot" -- fpga status
expect "will still be reflashed at that boot" "another core for the same HPS image is selected without more" -- fpga select tic
selected tic || bad "tic not selected"
cmp -s "$lib/hps-image/base/hps.rpd" "$fat/write-on-boot.rpd" || bad "the waiting write was disturbed"
fpga select base >/dev/null

echo "# After U-Boot wrote the flash and the power cycle: the core runs"
rm "$fat/write-on-boot.rpd" "$fat/write-on-boot.txt"; blob "$fat/saved-0badcafe.rpd" 64
head -c 16777216 /dev/zero > "$t/dev/mtd0"; dd if="$lib/hps-image/base/hps.rpd" of="$t/dev/mtd0" conv=notrunc status=none
reboot_; running base base
expect "Running core: base" "status with the core running" -- fpga status
expect "Flash: de25-nano-hps-image-base, as installed" "status: the flash" -- fpga status
expect "HPS IO hash: $(printf '42%.0s' $(seq 32))" "status: the flash's HPS IO hash" -- fpga status
expect "Cores that load on it: base tic $" "status: the cores with that hash" -- fpga status
expect "U-Boot on the SD card: de25-nano-u-boot, as installed" "status: U-Boot on the card" -- fpga status
expect "base .*selected, running" "list" -- fpga list
[ -z "$(fpga hook hps-image base)" ] || bad "the HPS image hook spoke although the flash holds it"
ok "the HPS image hook says nothing when the flash holds it"
expect "Nothing to do" "flash-write when flash and card are current" -- fpga flash-write base
refuse "flash-write needs a name when two HPS images are installed" -- fpga flash-write --yes
expect "does not need reflashing" "select another core for the same HPS image: no flash write" -- fpga select tic
selected tic || bad "tic not put in place"
flash_is base || bad "the flash was touched"

echo "# Upgrades"
mkrbf "$lib/core/tic/fpga.rbf" B
expect "the new \"tic\" FPGA core" "an upgrade of the selected core is put in place" -- fpga hook core-configure tic
selected tic || bad "upgraded tic not put in place"
mkrbf "$lib/core/base/fpga.rbf" B
[ -z "$(fpga hook core-configure base)" ] || bad "an upgrade of an unselected core did something"
ok "an upgrade of an unselected core does nothing"
cp "$fat/u-boot.itb" "$t/itb-before"; mkuboot
expect "has been updated" "a U-Boot upgrade renews U-Boot on the card" -- fpga hook u-boot
card_is_uboot || bad "U-Boot not renewed"
cmp -s "$t/itb-before" "$fat/u-boot-previous.itb" || bad "the U-Boot that was there was not kept"
[ -z "$(fpga hook u-boot)" ] || bad "the hook said something with U-Boot already current"
ok "the hook does nothing when U-Boot on the card is current"
mkboot base; mkuboot
expect "has been updated" "a U-Boot upgrade renews U-Boot whatever the flash holds" -- fpga hook u-boot
card_is_uboot || bad "U-Boot not renewed although the flash differs"
expect "another build of de25-nano-hps-image-base, with the same HPS IO hash" "status: another build of the same HPS image" -- fpga status
expect "takes effect when the board is reflashed" "an HPS image upgrade the flash does not hold says so" -- fpga hook hps-image base
flash_is base && bad "the hook wrote the flash"
[ -z "$(fpga hook hps-image other)" ] || bad "the hook spoke for an HPS image the board does not run"
ok "and says nothing for an HPS image the board does not run"
expect "does not need reflashing" "a core still fits an older build of its HPS image" -- fpga select base
flash_is base && bad "select wrote the flash although the core fits"
expect "has been reflashed" "flash-write brings the flash to the new build" -- fpga flash-write --yes base
flash_is base || bad "the flash was not written"
card_is_uboot || bad "U-Boot not on the card after the flash write"
selected base || bad "flash-write dropped a core that fits"
ok "flash-write leaves a selected core that fits"

echo "# A core for other SoC settings"
expect "has been reflashed" "select of a core for another HPS image writes the flash" -- fpga select --yes odd
flash_is other || bad "the flash does not hold the other HPS image"
selected odd || bad "odd not selected"
card_is_uboot || bad "U-Boot is not on the card"
expect "needs to be reflashed" "before the power cycle, the running core is no proof of what the flash holds" -- sh -c "echo n | sh '$here/de25-fpga' select base"
selected odd || bad "a declined select changed the selection"
reboot_; running odd other
expect "no core is selected now" "flash-write of an HPS image the selected core does not load on deselects it" -- fpga flash-write --yes base
[ ! -e "$fat/fpga.rbf" ] && [ ! -e "$t/boot/dtbo/fpga.dtbo" ] || bad "a core that does not fit was left selected"
flash_is base || bad "flash-write base"
expect "base tic" "and names the cores that do" -- sh -c "sh '$here/de25-fpga' flash-write --yes other >/dev/null; sh '$here/de25-fpga' select --yes odd >/dev/null; sh '$here/de25-fpga' flash-write --yes base"

echo "# A flash write that fails"
reboot_; not_running; fpga disable >/dev/null
dd if="$lib/hps-image/other/hps.rpd" of="$t/dev/mtd0" conv=notrunc status=none
fpga select odd >/dev/null; selected odd || bad "set-up for the failing write"
chmod a-w "$t/dev/mtd0"
refuse "select fails when the flash cannot be written" -- fpga select --yes base
chmod u+w "$t/dev/mtd0"
[ ! -e "$fat/fpga.rbf" ] || bad "a failed flash write left a core selected"
ok "and leaves no core selected"
flash_is other || bad "the flash changed"

echo "# A request that will not be carried out, and one that is withdrawn"
reboot_
cp "$lib/hps-image/base/hps.rpd" "$fat/write-on-boot.rpd"; printf 'flash_new_crc=0\nflash_new_boot=base\n' > "$fat/write-on-boot.txt"
expect "needs to be reflashed" "a request on a board that will not act on it is no proof" -- sh -c "echo n | sh '$here/de25-fpga' select base"
[ ! -e "$fat/fpga.rbf" ] || bad "select trusted a stale request"
mv "$t/dev/mtd0" "$t/mtd0.aside"
fpga select --yes base >/dev/null; [ -f "$fat/write-on-boot.rpd" ] || bad "set-up for disable"
expect "will not be reflashed" "disable withdraws a waiting reflash" -- fpga disable
[ ! -e "$fat/write-on-boot.rpd" ] && [ ! -e "$fat/write-on-boot.txt" ] || bad "disable left the request"
mkuboot
expect "has been updated" "a U-Boot upgrade renews U-Boot on a factory board too" -- fpga hook u-boot
card_is_uboot || bad "U-Boot not renewed on a factory board"
mv "$t/mtd0.aside" "$t/dev/mtd0"
: > "$lib/core/tic/boot"
refuse "a core that names no HPS image is not selected" -- fpga select --yes tic
echo base > "$lib/core/tic/boot"

echo "# A refused core"
reboot_; not_running
dd if="$lib/hps-image/base/hps.rpd" of="$t/dev/mtd0" conv=notrunc status=none
fpga select base >/dev/null; reboot_
expect "selected but was not loaded" "status after a core was not loaded" -- fpga status
expect "No FPGA core will be loaded" "disable" -- fpga disable
[ ! -e "$fat/fpga.rbf" ] && [ ! -e "$t/boot/dtbo/fpga.dtbo" ] && [ ! -e "$fat/fpga-core.txt" ] || bad "disable left files"
expect "does not need reflashing" "nothing running: select by reading the flash" -- fpga select base
running base base
expect "was the selected FPGA core" "removing the selected core's package disables it" -- fpga hook core-remove base
[ ! -e "$fat/fpga.rbf" ] || bad "remove left fpga.rbf"

echo "# A card set up by hand, as before release 0.2: a core with no name beside it"
blob "$fat/fpga.rbf" 2048; blob "$t/boot/dtbo/fpga.dtbo" 256; rm -f "$fat/fpga-core.txt"
not_running; mkdir -p "$dt/framebuffer@bf000000"
mkimage_ "$t/v6.rpd" V; dd if="$t/v6.rpd" of="$t/dev/mtd0" conv=notrunc status=none
expect "Selected core: unknown" "status: a selected core without a name" -- fpga status
expect "Running core: unknown" "status: a running core without a name" -- fpga status
expect "an HPS image that is not installed" "status: a flash with other contents" -- fpga status
expect "Cores that load on it: none installed" "status: no installed core has its hash" -- fpga status
blob "$fat/write-on-boot.rpd" 64; rm -f "$fat/write-on-boot.txt"
expect "a stale request" "status: a request file without its text file" -- fpga status
expect "has been reflashed" "select replaces the core and writes the flash, in one step" -- fpga select --yes base
selected base || bad "base not selected"
flash_is base || bad "the flash was not written"
[ ! -e "$fat/write-on-boot.rpd" ] || bad "a stale request was left"
blob "$fat/fpga.rbf" 2048; rm -f "$fat/fpga-core.txt"; dd if="$t/v6.rpd" of="$t/dev/mtd0" conv=notrunc status=none
expect "no core is selected now" "flash-write does not leave a core it cannot vouch for" -- fpga flash-write --yes base
[ ! -e "$fat/fpga.rbf" ] || bad "the unknown core was left selected"
rmdir "$dt/framebuffer@bf000000"

echo "# The HPS IO hash decides"
reboot_; not_running; fpga disable >/dev/null
dd if="$lib/hps-image/base/hps.rpd" of="$t/dev/mtd0" conv=notrunc status=none
mkcore late base; mkrbf "$lib/core/late/fpga.rbf" B
expect "does not need reflashing" "a core with the flash's hash fits, with nothing running" -- fpga select late
mkcore stray base; mkrbf "$lib/core/stray/fpga.rbf" O
expect "needs to be reflashed" "a core named for base but carrying other's hash does not fit" -- sh -c "echo n | sh '$here/de25-fpga' select stray"
expect "has been reflashed" "and the HPS image written is the one with its hash" -- fpga select --yes stray
flash_is other || bad "the image with the core's hash was not written"
mkcore lost base; mkrbf "$lib/core/lost/fpga.rbf" Z
refuse "a core whose hash no installed HPS image has is refused" -- fpga select --yes lost
mkcore broken base; blob "$lib/core/broken/fpga.rbf" 8192
refuse "a core whose hash cannot be read is refused" -- fpga select --yes broken
head -c 16777216 /dev/zero > "$t/dev/mtd0"; mkimage_ "$t/io.rpd" B; at "$t/io.rpd" 0x20000c 'IO\000\000'
dd if="$t/io.rpd" of="$t/dev/mtd0" conv=notrunc status=none
expect "no HPS image (no HPS IO hash)" "status: an FPGA-first image, as the factory contents" -- fpga status
expect "needs to be reflashed" "and no core fits it" -- sh -c "echo n | sh '$here/de25-fpga' select base"
rm -rf "$lib/core/late" "$lib/core/stray" "$lib/core/lost" "$lib/core/broken"
dd if="$lib/hps-image/base/hps.rpd" of="$t/dev/mtd0" conv=notrunc status=none; fpga disable >/dev/null

echo "# Safety"
# On another machine, /dev/mtd0 is its own flash (a PC's firmware, in a chroot made from a card).
cp "$t/dev/mtd0" "$t/mtd0.before"; mv "$t/proc/device-tree/compatible" "$t/compatible.aside"
expect "Flash: factory contents" "on another machine, its /dev/mtd0 is not taken for the board's flash" -- fpga status
refuse "flash-restore refuses on another machine" -- fpga flash-restore --yes
fpga flash-write --yes other >/dev/null 2>&1 || :
cmp -s "$t/mtd0.before" "$t/dev/mtd0" || bad "flash-write on another machine wrote its /dev/mtd0"
ok "flash-write on another machine leaves its /dev/mtd0 alone"
fpga disable >/dev/null; mv "$t/compatible.aside" "$t/proc/device-tree/compatible"
mkboot junk; printf '\000\000\000\000' > "$lib/hps-image/junk/hps.rpd"
refuse "flash-write refuses an HPS image without an HPS IO hash" -- fpga flash-write --yes junk
cmp -s "$t/mtd0.before" "$t/dev/mtd0" || bad "and the flash was written"
ok "and the flash is not written"
rm -rf "$lib/hps-image/junk"
mv "$t/dev/mtd0" "$t/mtd0.aside"; mkdir "$t/dev/mtd0"
expect "Flash: cannot be read" "status: a flash that cannot be read" -- fpga status
expect "cannot read the flash" "select: a read error is not taken for a core that does not fit" -- fpga select --yes base
[ ! -e "$fat/fpga.rbf" ] && [ ! -e "$fat/write-on-boot.rpd" ] || bad "select changed something after a read error"
ok "and nothing is changed"
rmdir "$t/dev/mtd0"; mv "$t/mtd0.aside" "$t/dev/mtd0"
cp "$lib/hps-image/other/hps.rpd" "$fat/write-on-boot.rpd"; printf 'flash_new_boot=other\n' > "$fat/write-on-boot.txt"
expect "does not need reflashing" "select of a core that fits where Linux has the flash" -- fpga select base
[ ! -e "$fat/write-on-boot.rpd" ] || bad "a stale request for a flash write was left on the card"
ok "and clears a stale request for a flash write"
fpga disable >/dev/null
mv "$t/dev/mtd0" "$t/mtd0.aside"
fpga select --yes base >/dev/null; [ -f "$fat/write-on-boot.rpd" ] || bad "no request on a factory board"
expect "will not be reflashed" "removing the selected core's package withdraws the waiting reflash" -- fpga hook core-remove base
[ ! -e "$fat/write-on-boot.rpd" ] && [ ! -e "$fat/fpga.rbf" ] || bad "the request or the core was left"
ok "and neither the request nor the core is left"
mv "$t/mtd0.aside" "$t/dev/mtd0"
mkuboot; cp "$fat/u-boot.itb" "$t/itb.before"; mkdir "$fat/boot.scr.new"
refuse "a U-Boot upgrade that cannot write the card fails" -- fpga hook u-boot
cmp -s "$t/itb.before" "$fat/u-boot.itb" && [ ! -e "$fat/u-boot.itb.new" ] || bad "a half-done U-Boot upgrade changed the card"
ok "and leaves both files on the card as they were"
rm -r "$fat/boot.scr.new"
expect "has been updated" "and works once the card can be written" -- fpga hook u-boot
card_is_uboot || bad "U-Boot not put on the card"

echo "# Restore"
refuse "flash-restore refuses a file that is not the whole flash" -- fpga flash-restore --yes
head -c 16777216 /dev/urandom > "$t/factory"
rm "$fat/saved-0badcafe.rpd"; cp "$t/factory" "$fat/saved-0badcafe.rpd"
refuse "flash-restore refuses a file that is not what its name says" -- fpga flash-restore --yes
mv "$fat/saved-0badcafe.rpd" "$fat/saved-$(crc "$t/factory").rpd"
fpga select base >/dev/null
expect "has been reflashed" "flash-restore" -- fpga flash-restore --yes
cmp -s "$t/factory" "$t/dev/mtd0" || bad "flash-restore did not write the flash"
[ ! -e "$fat/fpga.rbf" ] || bad "flash-restore left a core selected"

echo "# EMAC0's PTP clock"
gm=$t/proc/device-tree/soc@0/ethernet@10810000
mkdir -p "$t/proc/device-tree/aliases" "$gm" "$dt" "$lib"
printf '/soc@0/ethernet@10810000\000' > "$t/proc/device-tree/aliases/ethernet0"
printf 'overlay' > "$lib/emac0-fpga-clock.dtbo"
r=$fat/emac0-clock-result.txt; ov=$t/boot/dtbo/emac0-fpga-clock.dtbo
rm -f "$fat/emac0-clock.txt" "$r" "$t/kernel.log" "$ov"
expect "EMAC0 PTP clock setting: internal" "status: no setting is internal" -- fpga status
expect "EMAC0 PTP clock at this boot: its own$" "status: and EMAC0 on its own clock" -- fpga status
refuse "set: an unknown setting" -- fpga set eth1-clock jp1-3
refuse "set emac0-clock: not a clock" -- fpga set emac0-clock jp1-2
refuse "set emac0-clock: no value" -- fpga set emac0-clock
[ ! -e "$fat/emac0-clock.txt" ] && [ ! -e "$ov" ] || bad "a refused set wrote something"
ok "and nothing is written"
expect "from a 10 MHz" "set emac0-clock jp1-3" -- fpga set emac0-clock jp1-3
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=jp1-3" ] || bad "emac0-clock.txt: $(cat "$fat/emac0-clock.txt")"
ok "and emac0-clock.txt is what U-Boot reads"
cmp -s "$lib/emac0-fpga-clock.dtbo" "$ov" || bad "the overlay is not in /boot/dtbo"
ok "and the overlay is in /boot/dtbo"
expect "made by the FPGA from the 10 MHz on JP1 pin 3" "status: the setting" -- fpga status
expect "from the board clock" "set emac0-clock board" -- fpga set emac0-clock board
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=board" ] || bad "emac0-clock.txt: $(cat "$fat/emac0-clock.txt")"
ok "and emac0-clock.txt names the board clock"
fpga set emac0-clock jp1-3 >/dev/null
: > "$gm/altr,f2h_ptp_ref_clk"
printf 'emac0_clock_result=in-use jp1-3 jp1-3 in-use 0x186a0\n' > "$r"
expect "400 MHz made by the FPGA from the 10 MHz on JP1 pin 3" "status: a pin in use" -- fpga status
printf 'emac0_clock_result=in-use board jp1-1 no-signal 0x0\n' > "$r"
expect "400 MHz made by the FPGA from the board clock" "status: the board clock after a pin failed" -- fpga status
expect "no 10 MHz on JP1 pin 1: 0 edges in 10 ms" "status: and why the pin failed" -- fpga status
printf 'emac0_clock_result=in-use board jp2-3 no-lock 0x186a1\n' > "$r"
expect "the PLL did not lock on JP2 pin 3" "status: a pin the PLL did not lock on" -- fpga status
printf 'emac0_clock_result=failed none jp1-3 no-lock 0x186a0\n' > "$r"
expect "the FPGA made none" "status: nothing locked" -- fpga status
expect "not counting a proper clock" "status: and what to do" -- fpga status
printf 'emac0_clock_result=no-block none jp1-3 none\n' > "$r"
expect "the running core cannot make it" "status: a core without the block" -- fpga status
rm "$gm/altr,f2h_ptp_ref_clk"
printf 'emac0_clock_result=no-core none jp1-3 none\n' > "$r"
expect "its own: no core was loaded" "status: no core loaded" -- fpga status
rm "$ov"
expect "is missing" "status: the overlay missing" -- fpga status
fpga set emac0-clock jp1-3 >/dev/null
rm "$r"
: > "$gm/altr,f2h_ptp_ref_clk"
expect "EMAC0 uses its own PTP clock" "set emac0-clock internal while on the FPGA's clock" -- fpga set emac0-clock internal
[ ! -e "$fat/emac0-clock.txt" ] && [ ! -e "$ov" ] || bad "set internal left emac0-clock.txt or the overlay"
ok "and removes emac0-clock.txt and the overlay"
rm -f "$gm/altr,f2h_ptp_ref_clk" "$t/kernel.log"

echo "# EMAC0's interface, whatever its name"
nd=$t/sys/bus/platform/devices/10810000.ethernet/net
mkdir -p "$nd/end0"
expect "EMAC0 (end0) PTP clock setting: internal" "status: names EMAC0's interface" -- fpga status
mv "$nd/end0" "$nd/lan0"
expect "EMAC0 (lan0) PTP clock setting: internal" "status: and an interface renamed" -- fpga status
rm -rf "$t/sys"

echo "# A setting made under release 0.3.1's names"
old() {  # old SETTING|- OVERLAY(yes|no) RESULT(yes|no): the card as 0.3.1 left it
    rm -f "$fat"/eth0-clock*.txt "$t/boot/dtbo/eth0-fpga-clock.dtbo" "$fat/emac0-clock.txt" "$r" "$ov"
    [ "$1" = - ] || printf 'eth0_clock=%s\n' "$1" > "$fat/eth0-clock.txt"
    [ "$2" = no ] || printf 'old overlay' > "$t/boot/dtbo/eth0-fpga-clock.dtbo"
    [ "$3" = no ] || printf 'eth0_clock_result=in-use jp2-1 jp2-1 in-use 0x186a0\n' > "$fat/eth0-clock-result.txt"
    blob "$fat/boot.scr" 128     # the 0.3.1 boot script
}
no_old() { [ ! -e "$fat/eth0-clock.txt" ] && [ ! -e "$t/boot/dtbo/eth0-fpga-clock.dtbo" ] && [ ! -e "$fat/eth0-clock-result.txt" ]; }
old jp2-1 yes yes
expect "still has an eth0-clock setting" "status: a setting under the old name" -- fpga status
refuse "set: refused while the card has another U-Boot" -- fpga set emac0-clock board
mkdir "$fat/boot.scr.new"
refuse "a U-Boot upgrade that cannot write the card fails" -- fpga hook u-boot
[ -f "$fat/eth0-clock.txt" ] && [ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=jp2-1" ] &&
    [ -f "$t/boot/dtbo/eth0-fpga-clock.dtbo" ] && cmp -s "$lib/emac0-fpga-clock.dtbo" "$ov" ||
    bad "after a failed write, the setting is not there under both names"
ok "and leaves the setting under both names, for whichever boot script is on the card"
rm -r "$fat/boot.scr.new"
expect "has been renamed emac0-clock" "the U-Boot upgrade then takes the setting over" -- fpga hook u-boot
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=jp2-1" ] && cmp -s "$lib/emac0-fpga-clock.dtbo" "$ov" && no_old &&
    card_is_uboot || bad "the setting, its overlay or U-Boot is not in place, or the old names are left"
ok "and the setting, its overlay and U-Boot are in place, the old names gone"
expect "made by the FPGA from the 10 MHz on JP2 pin 1" "status: the setting taken over" -- fpga status
[ -z "$(fpga hook u-boot)" ] || bad "the hook spoke again"
ok "the hook says nothing once it is taken over"
old jp1-1 yes no; fpga set emac0-clock board >/dev/null 2>&1 || true
printf 'emac0_clock=board\n' > "$fat/emac0-clock.txt"; mkuboot
fpga hook u-boot >/dev/null
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=board" ] && no_old || bad "an old file overrode the setting: $(cat "$fat/emac0-clock.txt")"
ok "an old file does not override a setting made under the new name"
old - yes no; mkuboot
fpga hook u-boot >/dev/null
[ ! -e "$ov" ] && no_old || bad "an overlay without its setting was carried over"
ok "an old overlay without its setting is dropped, not carried over"
old jp1-3 no no; mkuboot
fpga hook u-boot >/dev/null
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=jp1-3" ] && [ ! -e "$ov" ] && no_old || bad "a setting without its overlay"
expect "is missing" "a setting without its overlay comes over as it was, and status says so" -- fpga status
old jp1-3 yes no
fpga flash-write --yes base </dev/null >/dev/null 2>&1 || true
card_is_uboot || bad "flash-write did not put U-Boot on the card"
[ "$(cat "$fat/emac0-clock.txt")" = "emac0_clock=jp1-3" ] && cmp -s "$lib/emac0-fpga-clock.dtbo" "$ov" && no_old ||
    bad "flash-write put U-Boot on the card without taking the setting over"
ok "flash-write, when it puts U-Boot on the card, takes the setting over too"
old jp1-3 yes no; blob "$u/boot.scr" 128     # an interrupted upgrade: the installed U-Boot is 0.7
fpga flash-write --yes base </dev/null >/dev/null 2>&1 || true
card_is_uboot || bad "flash-write did not put U-Boot on the card"
[ -f "$fat/eth0-clock.txt" ] && [ -f "$t/boot/dtbo/eth0-fpga-clock.dtbo" ] ||
    bad "the takeover finished although the boot script on the card reads only the old names"
ok "with an older U-Boot put on the card, the old names stay for its boot script"
mkuboot; fpga hook u-boot >/dev/null; no_old || bad "the takeover did not finish with the new U-Boot"
ok "and the takeover finishes once the new U-Boot is on the card"
fpga set emac0-clock internal >/dev/null
blob "$u/boot.scr" 128; cp "$u/boot.scr" "$fat/boot.scr"    # an installed 0.7, on the card too
refuse "set: refused while the boot script on the card does not read emac0-clock.txt" -- fpga set emac0-clock board
[ ! -e "$fat/emac0-clock.txt" ] || bad "the refused set wrote a setting"
mkuboot; fpga hook u-boot >/dev/null
fpga set emac0-clock board >/dev/null
chmod 555 "$t/boot/dtbo"
refuse "set internal fails when the overlay cannot be removed" -- fpga set emac0-clock internal
chmod 755 "$t/boot/dtbo"
[ -f "$fat/emac0-clock.txt" ] && [ -f "$ov" ] || bad "a failed set internal removed the setting but not the overlay"
ok "and keeps the setting with its overlay, so U-Boot still makes the clock Linux is told about"
old jp1-3 yes yes; fpga set emac0-clock internal >/dev/null
[ ! -e "$fat/emac0-clock.txt" ] && [ ! -e "$ov" ] && no_old || bad "set internal left files under the old names"
ok "set emac0-clock internal removes the old names too"
mkuboot; fpga hook u-boot >/dev/null
echo "all $n tests passed"

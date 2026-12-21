# Task B: U-Boot, with TF-A

```mermaid
flowchart LR
  s1(["altera-fpga/arm-trusted-firmware"]) --> a["Build TF-A"] --> b[/"bl31.bin"/] --> c["Build U-Boot"]
  s4(["tf-a-cmd-desc-wrap.patch,<br/>tf-a-tsn-global.patch"]) --> a
  s2(["terasic/u-boot-socfpga"]) --> c
  s3(["de25-nano.fragment,<br/>qspi-flash.patch,<br/>phy-address.patch"]) --> c
  c --> o1[/"u-boot.itb"/]
  c --> o2[/"u-boot-spl-dtb.hex"/]
```

## What it produces

| File | What it is | Where it goes |
|---|---|---|
| `out/u-boot/u-boot.itb` | U-Boot, TF-A's `bl31.bin` and U-Boot's own device tree in one file | The package `de25-nano-u-boot`, by Task P, and from there the FAT partition of the SD card. The SPL in the flash loads it. |
| `out/u-boot/u-boot-spl-dtb.hex` | U-Boot's first stage, the SPL | Into the HPS image for the flash, by Task F. Not used for stage 1: a factory board already has Terasic's SPL, built from the same source, in its flash. |

## What it needs first

Nothing.

## Tools to download

Docker. `u-boot/Dockerfile` is Debian 13 (trixie) for amd64 with trixie's arm64
cross-compiler, gcc 14 (`crossbuild-essential-arm64`), the compiler the kernel is built with
too, and the tools U-Boot's build runs (python3 with setuptools and swig, libssl, bison,
flex, dtc). The script builds it with `--pull`, so that it follows trixie's updates.

Up to U-Boot 0.8 the build used what Terasic's guide uses, Ubuntu 22.04 with Arm's GNU 11.2
toolchain. Nothing needs that: it was chosen to check that the SPL in a factory board's flash
is Terasic's source at the commit below (built that way, it is the same apart from its build
date), and that question is settled. Altera's own guide for this board uses Arm's GNU 14.3
and says other distributions may work.

## Source

- TF-A: `https://github.com/altera-fpga/arm-trusted-firmware`, branch `socfpga_v2.15.0`,
  commit `09c4dc662881`, built with `SOCFPGA_UART_CONFIG=1` and with
  `tf-a-cmd-desc-wrap.patch` and `tf-a-tsn-global.patch`. Only its BL31 is used: it stays resident at EL3, and Linux and
  U-Boot reach the chip's Secure Device Manager (SDM) through it.
  - Up to release 0.2 this was Terasic's `de25-nano-v2.12.0` (`580dcb5c4e10`). Its BL31
    answers the mainline kernel's service layer wrongly: a poll of a request the SDM has not
    finished returns an error, so the kernel reuses that request's job ID and every reading of
    the SDM's voltage and temperature sensors (`socfpga_hwmon`) is the previous channel's;
    and FPGA configuration and sensor reads take each other's replies, after which a soft
    reboot hangs until a power cycle. Both are fixed in Altera's tree. Found by nixos-fpga
    (`https://github.com/A-H-Technology/nixos-fpga`, `terasic/de25-nano/README.md`, "BL31");
    the shifted readings were seen on a board here too.
  - `SOCFPGA_UART_CONFIG=1`: the board's console is UART1. Terasic's tree has that fixed;
    Altera's defaults to UART0, which is held in reset, and BL31 then hangs silently.
  - `tf-a-cmd-desc-wrap.patch`, from nixos-fpga (MIT; the notice is in the file): BL31's
    search for a free command descriptor never wraps around, so once a scan finds the last
    two slots busy every later SDM request fails until a reboot. Still in Altera's and
    upstream TF-A.
  - `tf-a-tsn-global.patch`, added here: BL31 lets Linux and U-Boot reach the System
    Manager's registers only from a list, and on Agilex 5 the list leaves out TSN_GLOBAL
    (0x40), whose `ptp_clk_sel` bit chooses the PTP reference clock from the FPGA for the
    EMACs. The patch adds it to the list. Linux already makes this choice on earlier
    SoCs: for Cyclone V and Arria V, `dwmac-socfpga` sets the equivalent bit when the MAC's
    device tree node has `altr,f2h_ptp_ref_clk`, a property in the kernel's binding; on
    Agilex 5 the bit moved to TSN_GLOBAL, and the property can only be acted on with this
    register in the list.
- U-Boot: `https://github.com/terasic/u-boot-socfpga`, branch `de25-nano-v2025.01`, commit
  `d0f8813fd6bf`. It is U-Boot 2025.01 with Altera's and Terasic's additions.
- Added here: `de25-nano.fragment`, merged into Terasic's `socfpga_agilex5_de25_nano_defconfig`. Its
  first option is `CONFIG_OF_LIBFDT_OVERLAY=y`, which Terasic's configuration leaves off.
  Without it U-Boot has neither the `fdt apply` command nor the `fdtoverlays` line of the boot
  menu, and the device tree overlay of a core image cannot be applied.
- Added here: `qspi-flash.patch`, applied to Terasic's U-Boot source, and
  `CONFIG_OF_BOARD_SETUP=y` in the fragment. They give Linux the board's QSPI flash as
  `/dev/mtd0` in stage 2:
  - The flash belongs to the chip's Secure Device Manager (SDM), which hands it to the SoC
    only if the design in the flash says so. The SPL asks. The stage 2 flash contents hand
    it over; the factory contents do not.
  - Terasic's device tree for U-Boot turns the flash controller off; the patch turns it on,
    and makes the controller's driver refuse to start when the flash was not handed over,
    because touching the controller then stops U-Boot.
  - The patch adds `ft_board_setup()`, which U-Boot calls on Linux's device tree before it
    starts the kernel. If the flash answers, it enables the flash controller there and sets
    the controller's clock to the rate the SDM reported (500 MHz on this board). Altera's
    U-Boot does the same with a script, `linux_qspi_enable`, which cannot be used here
    because the boot menu loads the device tree.
- The patch also adds a U-Boot command, `sdmflash`, which reads, erases and writes the flash
  through the SDM's own commands. It works where the SDM keeps the flash, so it is how a
  board with the factory flash contents gets its flash written without JTAG:
  - `sdmflash info`
  - `sdmflash read <flash offset> <address> <bytes>`
  - `sdmflash erase <flash offset> <bytes>` (multiples of 0x10000)
  - `sdmflash write <flash offset> <address> <bytes>`
  - `sdmflash close`

  The whole 16 MiB takes about 75 s to read, 8 s to erase and 69 s to write.
- Four more options in the fragment, `CONFIG_LED`, `CONFIG_LED_GPIO`, `CONFIG_LED_BLINK` and
  `CONFIG_LED_SW_BLINK`, give the `led` command for the one LED wired to the SoC (`HPS_LED`
  on the board, `hps_led0` in the device tree): `led hps_led0 on`, `off`, or
  `blink <milliseconds per cycle>`. `sdmflash` gives U-Boot's
  scheduler a turn between its commands to the SDM, so that the blinking goes on while it works.
- The patch also corrects the LED's entry in Terasic's device tree for U-Boot, which has it
  lit when its pin is low: the LED lights when the pin is high.
- `CONFIG_CMD_HASH=y` in the fragment gives the `hash` command, with which the boot script
  names the saved flash contents by their crc32.
- Added here: `phy-address.patch`, and `CONFIG_OF_SYSTEM_SETUP=y` in the fragment. The
  board's Ethernet PHY, a KSZ9031, reads its MDIO address from strap pins at each reset.
  Bit 0 comes from its LED1 pin, which also drives the RJ45 socket's yellow LED, and on some
  resets that pin reads low: the PHY then answers at address 0 instead of 1, and works
  normally there. Once it has read low, it has so far gone on doing so at every warm restart,
  until the board was powered off. Linux, told address 1, finds no PHY
  (`cannot attach to PHY (error: -ENODEV)`). The patch adds
  `ft_system_setup()`, which U-Boot calls on Linux's device tree after `ft_board_setup()`:
  if nothing answers at the address the tree gives the PHY of `ethernet0`, and exactly one
  PHY answers elsewhere on that MAC's MDIO bus, it gives Linux that address and says so on
  the console: `Ethernet PHY: answers at MDIO address 0, not 1: Linux is told 0`. The
  PHY's node keeps its name, `ethernet-phy@1`, so overlays that name it by its path still
  apply.

Why Terasic's U-Boot and not mainline U-Boot: the SPL of a factory board is built from this
source at this commit, and the U-Boot on the card has to work with the SPL in the flash.

## Commands

```
u-boot/build.sh
```

It clones the two repositories into `work/` (and stops if a branch is no longer at the commit
above), builds TF-A, then U-Boot, which picks up `bl31.bin` through a link in its source
directory. Both are built from clean every time, since neither build notices a change of
compiler on its own: under a minute on a 24-thread machine.

Check the result:

- `out/u-boot/u-boot.itb` is about 1 MB and `out/u-boot/u-boot-spl-dtb.hex` about 0.7 MB.
- The script itself checks that `CONFIG_OF_LIBFDT_OVERLAY`, `CONFIG_OF_BOARD_SETUP`,
  `CONFIG_OF_SYSTEM_SETUP`, `CONFIG_LED_SW_BLINK`, `CONFIG_CMD_LED` and `CONFIG_CMD_HASH` are in the final configuration.
- On the board, U-Boot's first line on the serial console is
  `U-Boot 2025.01-gd0f8813fd6bf-dirty (Jun 27 2025 - 01:40:35 +0000)`; "dirty" because of the
  patches. The date is that of Terasic's commit, the same for every build: the build sets
  `SOURCE_DATE_EPOCH` to it, so that the same source gives the same SPL, and the script
  replaces `out/u-boot/u-boot-spl-dtb.hex` only when it has changed, so that a change to
  U-Boot alone does not make the FPGA design again. In the same way BL31's
  `Built : <time>` line on the console is the time of TF-A's commit
  (`BUILD_MESSAGE_TIMESTAMP`), so that `u-boot.itb` is the same at every build of the same
  source. Which U-Boot is on the card: `de25-fpga status`.

## How U-Boot boots the card

Nothing is compiled into U-Boot for this; it is all on the card: the script is
`packages/boot/boot.cmd`, and Task I puts it there.
[how-it-works.md](../how-it-works.md) has the whole sequence and the memory addresses. In
short:

1. U-Boot's stock boot command scans the partitions marked bootable.
2. On partition 1 (FAT) it finds the script `boot.scr` and runs it. If a flash write is
   waiting and the SDM keeps the flash, the script does the write and stops there until the
   power is unplugged ([how-it-works.md](../how-it-works.md#writing-the-flash)). Otherwise it
   names the device tree file, gives the address and size limit for unpacking a compressed
   kernel, and, if `fpga.rbf` is on the partition and the SDM has handed the flash over,
   loads the core image; if that succeeds it also sets the address overlays are loaded to.
   Then it returns; U-Boot prints
   `SCRIPT FAILED: continuing...`, which is what it prints whenever a script returns.
3. On partition 2 (ext4) it finds the boot menu `/boot/extlinux/extlinux.conf`, which names
   the kernel, the directory with that kernel's device tree, and the overlay. U-Boot applies
   the overlay only if the script set its load address, that is, only if the core image
   loaded.

U-Boot keeps its saved environment in `uboot.env` on the FAT partition. The image has none;
`saveenv` at the U-Boot prompt creates it.

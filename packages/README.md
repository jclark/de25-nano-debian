# Task P: Packages

```mermaid
flowchart LR
  t(["fpga-tools/"]) --> m["Make the packages<br/>dpkg-deb"]
  bc(["boot/boot.cmd"]) --> m
  itb[/"u-boot.itb<br/>from Task B"/] --> m
  f[/"hps.rpd, fpga.rbf, fpga.dtbo<br/>from Task F"/] --> m
  m --> p1[/"de25-nano-fpga-tools"/]
  m --> p2[/"de25-nano-u-boot"/]
  m --> p3[/"de25-nano-hps-image-base"/]
  m --> p4[/"de25-nano-core-base"/]
```

## What it produces

Four Debian packages in `out/packages/`, for what the image needs and the Debian archive
does not have. With the kernel package from Task K they are everything on a card that is
not Debian's, so a running board is brought up to date by installing newer ones.

| Package | What is in it | When it takes effect on a board |
|---|---|---|
| `de25-nano-fpga-tools` | `de25-fpga` with its man page; the fan curve's udev rule, script and settings; the HDMI transmitter's set-up script and unit | When it is installed |
| `de25-nano-u-boot` | `u-boot.itb` (U-Boot with TF-A's BL31) and `boot.scr`, in `/usr/lib/de25-nano/u-boot/`. | Installing or upgrading it puts both on the card's FAT partition, keeping the `u-boot.itb` that was there as `u-boot-previous.itb`; they are used from the next boot. They work whatever the flash holds, the factory contents included. |
| `de25-nano-hps-image-base` | `hps.rpd`, the HPS image for the flash (Altera's phase 1: the SoC's settings and U-Boot's SPL), in `/usr/lib/de25-nano/hps-image/base/`. | `sudo de25-fpga select <core>` has the flash written when the core needs it, and `sudo de25-fpga flash-write` writes it without choosing a core; both ask first. The flash is never written by installing a package. |
| `de25-nano-core-base` | The base core image and its overlay, `fpga.rbf` and `fpga.dtbo`, in `/usr/lib/de25-nano/core/base/`. Depends on `de25-nano-hps-image-base`. | `sudo de25-fpga select base`, from the next boot on. Once it is the selected core, a newer version takes effect at the next boot by itself, as a kernel does. |

How they belong together:

- **`base` in the HPS image package's name is the name of the SoC settings**
  (`fpga/BOOT_NAME`). A core image loads only on an HPS image with the same settings, so
  every core package depends on the HPS image it was built for. Several cores can depend on
  one HPS image, and be installed side by side; one of them is selected.
- **An HPS image for other SoC settings has another name** and installs beside this one.
  A core says which it needs, and `de25-fpga select` has that one written.
- **U-Boot does not depend on the SoC settings**: one `de25-nano-u-boot` serves every HPS
  image, and the factory flash contents too.
- **A core built on the base in another project** is packaged with `mkdeb-core` from here
  ([fpga/README.md](../fpga/README.md), "Building on this design") and depends on
  `de25-nano-hps-image-base` in the same way.
- **Before release 0.3** the HPS image, `u-boot.itb` and `boot.scr` were one package,
  `de25-nano-boot-base`. `de25-nano-hps-image-base` replaces it (`Provides`, `Conflicts`,
  `Replaces`), so cores built then still install, and an upgrade removes the old package.

The command is described in its man page, `de25-fpga(8)` (`fpga-tools/man/`), and how the board uses the files in
[how-it-works.md](../how-it-works.md).

## What it needs first

- Nothing for `de25-nano-fpga-tools`.
- Task B, `out/u-boot/u-boot.itb`, for `de25-nano-u-boot`.
- Task F, `out/fpga/base/`, for the other two. Without Task F they are not made.

## Tools to download

`dpkg-deb` and `mkimage` (Debian and Ubuntu: packages `dpkg` and `u-boot-tools`). Without
them on the machine, Docker: the packages are then made in the container of Task I
(`sdimage/Dockerfile`), which has both.

## Source

| | |
|---|---|
| `fpga-tools/de25-fpga` | The command |
| `fpga-tools/man/` | Its man page |
| `fpga-tools/test.sh` | A test of the command off the board, against a made-up card and a file standing in for the flash |
| `fpga-tools/60-de25-fan.rules`, `de25-fan-curve`, `de25-fan.default` | The fan curve: udev rule, script, settings (`/etc/default/de25-fan`) |
| `fpga-tools/de25-hdmi-init`, `de25-hdmi-init.service` | The HDMI transmitter's set-up |
| `boot/boot.cmd` | The U-Boot script, wrapped into `boot.scr` |
| `VERSIONS` | The packages' versions |
| `release.sh` | Collects the files of a release |
| `build.sh`, `inner.sh`, `mkdeb-core` | The build: the packages are put together with `dpkg-deb` from files that are already built |

### Versions

| In `VERSIONS` | Raise it when |
|---|---|
| `TOOLS_VERSION` | anything in `fpga-tools/` changes |
| `UBOOT_VERSION` | U-Boot or TF-A (`u-boot/`) or `boot/boot.cmd` change |
| `HPS_IMAGE_VERSION` | the SoC settings, the SPL or the Quartus version change |
| `CORE_BASE_VERSION` | the base core or its overlay changes, or what it depends on |

The HPS image package is kept from one release to the next for as long as
`HPS_IMAGE_VERSION` stands. A recompile of the FPGA design gives an HPS image that differs in
a few bytes even when nothing that matters has changed, and a board compares its flash with
the installed HPS image byte for byte: a package made again without need would have every
board told that its flash wants writing. So `build.sh` does not make it again when
`out/packages/` already has one with the version in `VERSIONS`; `REBUILD_HPS_IMAGE=1`
overrides that. For a release, start from the previous release's HPS image package in
`out/packages/` unless `HPS_IMAGE_VERSION` was raised. The first time, with only the boot
package of release 0.2 there (`de25-nano-boot-base_0.2_arm64.deb`), the HPS image is taken
from that. Beside the package the script keeps the HPS image in the form Altera's
programmer takes, `de25-nano-hps-image-base_<version>.hps.jic`, for
[flash-jtag.md](../flash-jtag.md). The U-Boot package is made again every time.

`release.sh` (`make release VERSION=v0.2`) collects the files of a release in
`out/release-<version>/`: the image compressed, the kernel package, these packages, that
`.hps.jic`, the kernel's configuration and symbols, and their checksums.

## Commands

```
packages/build.sh
```

Seconds. Check the result:

- `dpkg-deb -I` and `dpkg-deb -c` on each file in `out/packages/`.
- `packages/fpga-tools/test.sh` ends with `all 62 tests passed`. Run it after any change to
  the command.
- On a board: `sudo apt install ./de25-nano-*.deb`, then `sudo de25-fpga status`.

A core of a derived design:

```
packages/mkdeb-core <name> <version> out/fpga/<name> out/packages
```

# Task K: Kernel

```mermaid
flowchart LR
  s1(["jclark/linux<br/>de25-nano-mainline/v7.4"]) --> k["Build the kernel package<br/>make bindeb-pkg"]
  s2(["arm64 defconfig<br/>plus de25-nano.fragment"]) --> k
  k --> o1[/"linux-image-...arm64.deb"/]
  k --> h["Add the headers package's postinst,<br/>check its programs are arm64"]
  h --> o2[/"linux-headers-...arm64.deb"/]
```

## What it produces

| File | What it is | Where it goes |
|---|---|---|
| `out/kernel/linux-image-<release>_<version>_arm64.deb` | The kernel as a Debian package, made by the kernel's own `make bindeb-pkg` | Installed in the image by Task I; it can also be installed on a running board with `dpkg -i` |
| `out/kernel/linux-headers-<release>_<version>_arm64.deb` | What building a module for this kernel needs: the kernel's headers, configuration, `Module.symvers` and build programs (`fixdep`, `modpost`), compiled for arm64; also made by `make bindeb-pkg` | On a board, through `linux-headers-de25-nano` (Task P), for `dkms` and other module builds; not in the image |
| `out/kernel/config` | The configuration used | For reference; the package also installs it as `/boot/config-<release>` |
| `out/kernel/Module.symvers` | The kernel's exported symbols | With the configuration and the source at the same commit, what is needed to build a module for this kernel elsewhere; a release carries both |

What the package installs:

| Path | What it is |
|---|---|
| `/boot/vmlinuz-<release>` | The kernel, gzip-compressed, as is usual for arm64 |
| `/lib/modules/<release>/` | The modules |
| `/usr/lib/linux-image-<release>/altera/socfpga_agilex5_de25_nano.dtb` | The board's device tree, with the kernel's other arm64 device trees beside it |

The device tree describes the board as it leaves the factory: what is wired to the SoC's own
pins. It has nothing that needs a core image in the FPGA; that is in the overlay built by
Task F. It is built with symbols (`dtc -@`), so that U-Boot can apply the overlay to
it.

Installing or removing the package runs Debian's kernel hooks. In the image, the
`u-boot-menu` package uses them to rewrite the boot menu, so the kernel can be replaced on a
running board by installing a newer package.

The headers package installs `/usr/src/linux-headers-<release>/` and the link
`/lib/modules/<release>/build` to it. As Debian's headers packages do, it runs the hooks in
`/etc/kernel/header_postinst.d` when it is installed: `dkms` puts one there, so that its
modules are built for a new kernel once its headers are in. The kernel's packaging gives the
headers package no maintainer scripts, so `build.sh` adds that `postinst`, and checks that
nothing else in the package changes. A module has to be built with the compiler the kernel
was built with, at least the same major version: so the kernel is built with trixie's gcc
14, the one a board has.

## What it needs first

Nothing.

## Tools to download

Docker. The kernel is always built in the container of `kernel/Dockerfile`: Debian 13
(trixie) for amd64, cross-compiling for arm64 with trixie's compiler, gcc 14, the compiler a
board builds modules with. The script builds the container with `--pull`, so that it follows
trixie's updates; trixie keeps gcc 14. The packages in it:

| Packages | For |
|---|---|
| `build-essential` | The compiler and tools for the programs the kernel build runs on the build machine |
| `crossbuild-essential-arm64` | Debian's cross-compiler for arm64 (`gcc-aarch64-linux-gnu`) for the kernel itself, with the C library for arm64 (`libc6-dev:arm64`), which the build programs in the headers package need |
| `bc bison flex kmod libdw-dev libelf-dev libssl-dev python3 rsync` | The build dependencies that the kernel's packaging names |
| `libssl-dev:arm64` | What the packaging names for the headers package, whose build programs it compiles again for arm64 |
| `debhelper dpkg-dev` | `dpkg-buildpackage` and the debhelper commands that `make bindeb-pkg` uses |
| `cpio perl xz-utils` | Used by parts of the kernel build |
| `file` | The check that the programs in the headers package are arm64 |
| `git ca-certificates` | Fetching the source; the build also reads the source's git state for the release name |

## Source

`https://github.com/jclark/linux`, branch `de25-nano-mainline/v7.4`: Linux 7.4 plus a
short stack of patches.

Kept on this branch, not for submission upstream:

- the board: a binding entry, the SD host node for Agilex 5, and the DE25-Nano device tree;
- one commit that builds the board's device tree with symbols.

Planned for submission upstream:

- Ethernet (stmmac, the XGMAC core in this chip): external timestamps (`extts`) made to work,
  fixes around them, and the split header feature switched off on Agilex 5, where it
  gave corrupted received data on this board;
- the route for the PTP trigger from the FPGA (`altr,f2h-ptp-aux-trig`);
- a fix that lets programs request external timestamps with strict flag checking
  (`PTP_EXTTS_REQUEST2`), which SatPulse needs.

The branch only moves forward: changes to those patches, and newer 7.4 release candidates, are
added on top of it, and it is never rewritten. When the base moves to 7.5, a new branch
`de25-nano-mainline/v7.5` will be started, and this file will name it.

Configuration: arm64 `defconfig`, then `scripts/kconfig/merge_config.sh` with
`de25-nano.fragment`, which sets five options. The reasons are in the file: the chip's
temperature and voltage sensors, the DMA controller the SPI nodes name, the simple frame
buffer for HDMI, device tree overlays at run time (configfs), and the TMP117 temperature
sensor.

## Commands

```
kernel/build.sh
```

It clones the branch into `work/linux` (a shallow clone, about 300 MB), or brings that clone
up to the head of the branch if it is already there, configures, and runs
`make bindeb-pkg` for arm64. The build tree is `work/linux-obj`; a second run
reuses it. About six minutes on a 24-thread machine.

What the script sets, and why:

| Setting | Why |
|---|---|
| `ARCH=arm64`, `CROSS_COMPILE=aarch64-linux-gnu-` (in the Dockerfile) | Cross-compile |
| `LOCALVERSION=-de25-nano-<time>` | The time of the source's last commit, in UTC to the minute (`202611260601`). The release is then `7.4.0-rc4-de25-nano-<time>-g<commit>`, so releases sort by age, even two from one day, and the newest installed kernel is the boot menu's default |
| `KDEB_PKGVERSION=<version>~<rc>+<time>-<revision>` | The package's version, `7.4.0~rc4+202611260601-1`, instead of the kernel build's own, whose last number counts the builds in this work tree and starts again in a new one. `<revision>` is `KERNEL_REVISION` in `build.sh`: raise it when the kernel is built again from the same commit with another configuration (the fragment, or another compiler, which the configuration records), so that boards upgrade to it; `packages/check-versions.sh` checks this at a release, against the listed release's `config` |
| `DEB_BUILD_PROFILES="pkg.linux-upstream.nokerneldbg"` | No debug symbols package, which is large. The headers package is made |
| `KBUILD_BUILD_USER`, `KBUILD_BUILD_HOST` | The kernel records who built it and where; the packaging also needs a user name, which the user in the container does not have |
| `KDEB_CHANGELOG_DIST=trixie` | The distribution named in the package's changelog; without it the packaging wants `lsb-release` |

Check the result:

- The script checks that the options from the fragment are in the final configuration, that
  the kernel was built with trixie's gcc 14, and that every program in the headers package is
  arm64; it prints those programs.
- `dpkg-deb -c out/kernel/linux-image-*.deb | grep de25_nano` shows the board's device tree.
- On the board: `uname -r` shows the release; `dmesg` shows
  `PHY [stmmac-0:01] driver [Micrel KSZ9031 Gigabit PHY]` (`stmmac-0:00` when U-Boot has said
  `Ethernet PHY: answers at MDIO address 0`: [u-boot/README.md](../u-boot/README.md));
  `/sys/class/ptp/ptp0` exists.

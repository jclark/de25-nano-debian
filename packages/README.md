# Task P: Packages

```mermaid
flowchart LR
  t(["fpga-tools/"]) --> m["Make the packages<br/>dpkg-deb"]
  bc(["boot/boot.cmd"]) --> m
  ak(["archive-keyring/"]) --> m
  itb[/"u-boot.itb<br/>from Task B"/] --> m
  k[/"linux-image-...arm64.deb,<br/>linux-headers-...arm64.deb<br/>from Task K"/] --> m
  f[/"hps.rpd, fpga.rbf, fpga.dtbo<br/>from Task F"/] --> m
  m --> p1[/"de25-nano-fpga-tools"/]
  m --> p2[/"de25-nano-u-boot"/]
  m --> p5[/"de25-nano-archive-keyring"/]
  m --> p6[/"linux-image-de25-nano"/]
  m --> p7[/"linux-headers-de25-nano"/]
  m --> p3[/"de25-nano-hps-image-base"/]
  m --> p4[/"de25-nano-core-base"/]
```

## What it produces

Seven Debian packages in `out/packages/`, for what the image needs and the Debian archive
does not have, and the headers for building modules. With the kernel and headers packages
from Task K they are everything on a card that is
not Debian's, so a running board is brought up to date by installing newer ones. A
release's packages are also put into the APT archive ([apt/README.md](../apt/README.md)), so
a board brings them up to date with `apt`, together with Debian's.

| Package | What is in it | When it takes effect on a board |
|---|---|---|
| `de25-nano-fpga-tools` | `de25-fpga` with its man page; the fan curve's udev rule, script and settings; the HDMI transmitter's set-up script and unit | When it is installed |
| `de25-nano-u-boot` | `u-boot.itb` (U-Boot with TF-A's BL31) and `boot.scr`, in `/usr/lib/de25-nano/u-boot/`; `dtb-link` there, with its hooks in `/etc/kernel/postinst.d/` and `prerm.d/` | Installing or upgrading it puts both on the card's FAT partition, keeping the `u-boot.itb` that was there as `u-boot-previous.itb`; they are used from the next boot. They work whatever the flash holds, the factory contents included. First `dtb-link` links `altera/socfpga_agilex5_de25_nano.dtb` to `../intel/` in the directory of each kernel from before 7.4-rc4 (releases 0.1 and 0.2), which have the board's device tree only under `intel/`, where `boot.scr` would not find it; the hooks do the same for a kernel installed later, and take the link away before a kernel is removed. |
| `de25-nano-archive-keyring` | The APT archive's public key, `/usr/share/keyrings/de25-nano-archive-keyring.asc`, and its APT source, `/etc/apt/sources.list.d/de25-nano.sources` | From the next `apt update` |
| `linux-image-de25-nano` | Nothing: it depends on the kernel package of Task K, which has a new name for every build, so that `apt upgrade` installs a new kernel | When the board is restarted, as for any kernel |
| `linux-headers-de25-nano` | Nothing: it depends on the headers package of the same kernel and on `gcc-14`, as Debian's `linux-headers-arm64` does, so that `apt upgrade` installs the new kernel's headers with it. Not in the image: what needs it (a `dkms` module package) depends on it | When it is installed: the headers package runs the hooks in `/etc/kernel/header_postinst.d`, where `dkms` builds its modules for that kernel |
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
- **The kernel package is named after the kernel's release**
  (`linux-image-7.4.0-rc4-de25-nano-202611260601-g3101b7ce0525`), so a newer kernel is a
  different package and an upgrade would not install it. `linux-image-de25-nano` depends
  on the newest, as Debian's `linux-image-arm64` does, and on `de25-nano-u-boot` 0.5 or
  later, whose boot script finds these kernels' device tree (under `altera/`). Its version
  is the kernel package's with a dot, 7.4.0~rc4+202611260601.1: the kernel's version, the
  time of its source's last commit, and `KERNEL_REVISION` from `kernel/build.sh`
  ([kernel/README.md](../kernel/README.md)). The image marks the kernel as installed
  automatically, so `apt autoremove` takes away old kernels once a newer one is installed;
  a kernel installed by name, or the one a card of release 0.2 came with, stays until it
  is removed.
- **Before release 0.3** the HPS image, `u-boot.itb` and `boot.scr` were one package,
  `de25-nano-boot-base`. `de25-nano-hps-image-base` replaces it (`Provides`, `Conflicts`,
  `Replaces`), so cores built then still install, and an upgrade removes the old package.

The command is described in its man page, `de25-fpga(8)` (`fpga-tools/man/`), and how the board uses the files in
[how-it-works.md](../how-it-works.md).

## What it needs first

- Nothing for `de25-nano-fpga-tools`.
- Task B, `out/u-boot/u-boot.itb`, for `de25-nano-u-boot`.
- Task K, `out/kernel/linux-image-*_arm64.deb` and `linux-headers-*_arm64.deb`, for
  `linux-image-de25-nano` and `linux-headers-de25-nano`.
- The archive's public key, `archive-keyring/de25-nano-archive.asc`, for
  `de25-nano-archive-keyring`. Without it that package is not made.
- Task F, `out/fpga/base/`, for the other two. Without Task F they are not made.

## Tools to download

`dpkg-deb`, `mkimage` and `dtc` (Debian and Ubuntu: packages `dpkg`, `u-boot-tools` and
`device-tree-compiler`). Without all three on the machine, Docker: the packages are then made
in the container of Task I (`sdimage/Dockerfile`), which has them.

## Source

| | |
|---|---|
| `fpga-tools/de25-fpga` | The command |
| `fpga-tools/man/` | Its man page |
| `fpga-tools/test.sh` | A test of the command off the board, against a made-up card and a file standing in for the flash |
| `fpga-tools/60-de25-fan.rules`, `de25-fan-curve`, `de25-fan.default` | The fan curve: udev rule, script, settings (`/etc/default/de25-fan`) |
| `fpga-tools/de25-hdmi-init`, `de25-hdmi-init.service` | The HDMI transmitter's set-up |
| `boot/boot.cmd` | The U-Boot script, wrapped into `boot.scr` |
| `boot/dtb-link` | The device tree where `boot.scr` looks for it, for older kernels |
| `archive-keyring/de25-nano-archive.asc`, `de25-nano.sources` | The APT archive's public key and its APT source |
| `VERSIONS` | The packages' versions |
| `release.sh` | Makes the files of a release (`make release`) |
| `check-versions.sh` | Checks that a package whose contents have changed since the release it is listed from has a new version |
| `build.sh`, `inner.sh`, `mkdeb-core` | The build: the packages are put together with `dpkg-deb` from files that are already built |

### Versions

| In `VERSIONS` | Raise it when |
|---|---|
| `TOOLS_VERSION` | the package's contents change: what `fpga-tools/` installs |
| `UBOOT_VERSION` | the package's contents change: U-Boot or TF-A (`u-boot/`), or `boot/boot.cmd` |
| `HPS_IMAGE_VERSION` | the SoC settings, the SPL or the Quartus version change |
| `CORE_BASE_VERSION` | the base core's sources change (under `fpga/`), or its overlay's |
| `KEYRING_VERSION` | the package's contents change: a new key, a subkey's new expiry date |

`linux-image-de25-nano` has no entry: its version comes from the kernel package's, and that
from the kernel's source and `KERNEL_REVISION` in `kernel/build.sh`. A new commit of the
kernel's source gives a new kernel package; `KERNEL_REVISION` is raised when the same commit
is built with another configuration (`de25-nano.fragment`, or another compiler, which the
configuration records), and also when only the packaging changes, such as the `postinst`
that `kernel/build.sh` gives the headers package: `check-versions.sh` sees the configuration,
not that.

`check-versions.sh` checks the rule against the packages `apt/packages` lists; run it any time
after `make packages`. Tools, U-Boot, keyring, `linux-image-de25-nano` and
`linux-headers-de25-nano` are checked by their
contents: one with the listed version is compared with the listed file (the files in it,
their modes, owners and sizes, its control fields), and any difference needs a higher
version. A change that leaves the package as it was, a comment in a build script for
instance, needs none. This works because the same sources give the same package: the dates
in `u-boot.itb`, the SPL and `boot.scr` are fixed. The core is checked by its sources
instead, since Quartus gives a different core image at every compile: if they differ from
those of the release it is listed from, including changes not yet committed, its version must
be higher. The kernel package is checked by its name, which carries the kernel's commit, and
for the same commit by its configuration against the listed release's `config` file.
`release.sh` runs it first and stops if it fails. The HPS image is left out because its
version follows the SoC settings, the SPL and the Quartus version, not every change under
`fpga/`.

The HPS image package is kept from one release to the next for as long as
`HPS_IMAGE_VERSION` stands. A recompile of the FPGA design gives an HPS image that differs in
a few bytes even when nothing that matters has changed, and a board compares its flash with
the installed HPS image byte for byte: a package made again without need would have every
board told that its flash wants writing. So `build.sh` does not make it again when
`out/packages/` already has one with the version in `VERSIONS`; `REBUILD_HPS_IMAGE=1`
overrides that. For a release, start from the previous release's HPS image package and its
`.hps.jic` in `out/packages/` unless `HPS_IMAGE_VERSION` was raised. A kept package must
carry the HPS IO hash of the core being packaged, or the build stops: the SoC settings have
changed, and `HPS_IMAGE_VERSION` has to be raised. Beside the package the script keeps the
HPS image in the form Altera's programmer takes, `de25-nano-hps-image-base_<version>.hps.jic`,
for [flash-jtag.md](../flash-jtag.md); a kept package without it stops the build too. The
U-Boot package is made again every time.

### Releases

There are two kinds, and every release's packages go into the APT archive
([apt/README.md](../apt/README.md)) only when they are listed there, a separate step:

| Kind | Tag | Holds | "Latest" |
|---|---|---|---|
| With a card image | `v0.3`, `v0.4`, … | the image, every package in it, the HPS image's `.hps.jic`, the kernel's `config` and `Module.symvers`, `SHA256SUMS` | yes, once the archive has its packages |
| Packages only | `v0.3.1`, `v0.3.2`, … | the new packages, and the `.hps.jic` or kernel files if those are new | never |

`install.md` links to the latest release, so it always leads to an image.

`release.sh` makes the files of a release in `out/release-<version>/` from this repository's
packages, by name (never just whatever is in `out/packages/`). A package whose version in
`out/` is the listed one is not new: the listed file is used, from its release, with its
`.hps.jic` or kernel files, because a rebuild of an unchanged package (U-Boot, every time;
the HPS image and the kernel on a fresh machine) differs in its bytes. One with a higher
version is new. For a release of packages only, the new ones are named, and nothing else
may be new: a kernel rebuilt because its branch moved is not released unless
`linux-image-de25-nano` and `linux-headers-de25-nano` are named. The headers package goes
with the kernel: listed when it is, new when it is. A listed HPS image is put back into `out/packages/` with
its `.hps.jic` before anything else, so that Task P keeps exactly it and checks the core
against it. A release with an image builds the image from exactly the set of packages and
tests it in QEMU with them. Asset names have no `~` or `+`.

It refuses unless the tree has nothing uncommitted and its commit is on `origin/main`,
`apt/packages` is `origin/main`'s, the tag is not used yet, every published release is listed
(or named in `apt/not-listed`), `check-versions.sh` passes, and `apt/check --candidate`
passes on the list as it will be.

The first release after release 0.4 has to carry the kernel and its headers: the headers are
not listed yet, and `linux-headers-de25-nano` is new, so a release of packages alone names
`linux-image-de25-nano linux-headers-de25-nano` among the new.

The procedure, for a release of U-Boot alone (a release with an image is the same without
`NEW`, and ends by marking it "Latest"):

1. Change it, raise `UBOOT_VERSION`, `make test`; commit and push.
2. `make release VERSION=v0.3.1 NEW="de25-nano-u-boot"`.
3. Try `out/release-v0.3.1/de25-nano-u-boot_<version>_arm64.deb` on a board, by hand.
4. Write `out/release-v0.3.1/NOTES.md`. Then
   `git tag v0.3.1 && git push origin v0.3.1`, and
   `gh release create v0.3.1 --verify-tag --draft --latest=false --notes-file … <the files>`;
   check the draft's assets; `gh release edit v0.3.1 --draft=false`. A tag is never used
   twice: a release that went wrong leaves its number behind.
5. `apt/add v0.3.1`, commit `apt/packages`, push. A few minutes later boards get it.
6. For a release with an image only: once the archive has deployed,
   `gh release edit v0.4 --latest`.

## Commands

```
packages/build.sh
packages/build.sh u-boot kernel     # only the packages named
```

Seconds. With names (`tools`, `u-boot`, `keyring`, `kernel`, `hps-image`, `core`) only
those packages are made; `make u-boot-package` and the like do the same through the Makefile,
building first only what that package is made from. Check the result:

- `dpkg-deb -I` and `dpkg-deb -c` on each file in `out/packages/`.
- `packages/fpga-tools/test.sh` ends with `all 120 tests passed`. Run it after any change to
  the command.
- On a board: the files of one release (`out/release-<version>/`, not `out/packages/`,
  which can also hold release 0.2's boot package, which they replace):
  `sudo apt install ./*.deb`, then `sudo de25-fpga status`.
- `apt/test.sh`, for the commands of the APT archive ([apt/README.md](../apt/README.md)).
- `packages/release-test.sh`, after a change to `release.sh` or what it uses: `make release`
  and `apt/add` end to end, against a scratch clone and a stand-in for GitHub (about twenty
  minutes).

A core of a derived design:

```
packages/mkdeb-core <name> <version> out/fpga/<name> out/packages
```

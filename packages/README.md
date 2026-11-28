# Task P: Packages

```mermaid
flowchart LR
  t(["fpga-tools/"]) --> m["Make the packages<br/>dpkg-deb"]
  bc(["boot/boot.cmd"]) --> m
  ak(["archive-keyring/"]) --> m
  itb[/"u-boot.itb<br/>from Task B"/] --> m
  k[/"linux-image-...arm64.deb<br/>from Task K"/] --> m
  f[/"hps.rpd, fpga.rbf, fpga.dtbo<br/>from Task F"/] --> m
  m --> p1[/"de25-nano-fpga-tools"/]
  m --> p2[/"de25-nano-u-boot"/]
  m --> p5[/"de25-nano-archive-keyring"/]
  m --> p6[/"linux-image-de25-nano"/]
  m --> p3[/"de25-nano-hps-image-base"/]
  m --> p4[/"de25-nano-core-base"/]
```

## What it produces

Six Debian packages in `out/packages/`, for what the image needs and the Debian archive
does not have. With the kernel package from Task K they are everything on a card that is
not Debian's, so a running board is brought up to date by installing newer ones. A
release's packages are also published as an APT archive (see "The APT archive" below), so
a board brings them up to date with `apt`, together with Debian's.

| Package | What is in it | When it takes effect on a board |
|---|---|---|
| `de25-nano-fpga-tools` | `de25-fpga` with its man page; the fan curve's udev rule, script and settings; the HDMI transmitter's set-up script and unit | When it is installed |
| `de25-nano-u-boot` | `u-boot.itb` (U-Boot with TF-A's BL31) and `boot.scr`, in `/usr/lib/de25-nano/u-boot/`; `dtb-link` there, with its hooks in `/etc/kernel/postinst.d/` and `prerm.d/` | Installing or upgrading it puts both on the card's FAT partition, keeping the `u-boot.itb` that was there as `u-boot-previous.itb`; they are used from the next boot. They work whatever the flash holds, the factory contents included. First `dtb-link` links `altera/socfpga_agilex5_de25_nano.dtb` to `../intel/` in the directory of each kernel from before 7.4-rc4 (releases 0.1 and 0.2), which have the board's device tree only under `intel/`, where `boot.scr` would not find it; the hooks do the same for a kernel installed later, and take the link away before a kernel is removed. |
| `de25-nano-archive-keyring` | The APT archive's public key, `/usr/share/keyrings/de25-nano-archive-keyring.asc`, and its APT source, `/etc/apt/sources.list.d/de25-nano.sources` | From the next `apt update` |
| `linux-image-de25-nano` | Nothing: it depends on the kernel package of Task K, which has a new name for every build, so that `apt upgrade` installs a new kernel | When the board is restarted, as for any kernel |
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
- Task K, `out/kernel/linux-image-*_arm64.deb`, for `linux-image-de25-nano`.
- The archive's public key, `archive-keyring/de25-nano-archive.asc`, for
  `de25-nano-archive-keyring`. Without it that package is not made.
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
| `boot/dtb-link` | The device tree where `boot.scr` looks for it, for older kernels |
| `archive-keyring/de25-nano-archive.asc`, `de25-nano.sources` | The APT archive's public key and its APT source |
| `VERSIONS` | The packages' versions |
| `release.sh` | Collects the files of a release |
| `check-versions.sh` | Checks that a package whose sources have changed since the last release has a new version |
| `apt-archive.sh`, `../.github/workflows/apt-archive.yml` | The APT archive, made from a release's packages |
| `build.sh`, `inner.sh`, `mkdeb-core` | The build: the packages are put together with `dpkg-deb` from files that are already built |

### Versions

| In `VERSIONS` | Raise it when |
|---|---|
| `TOOLS_VERSION` | anything in `fpga-tools/` changes |
| `UBOOT_VERSION` | U-Boot or TF-A (`u-boot/`) or `boot/boot.cmd` change |
| `HPS_IMAGE_VERSION` | the SoC settings, the SPL or the Quartus version change |
| `CORE_BASE_VERSION` | the base core or its overlay changes, or what it depends on |
| `KEYRING_VERSION` | anything in `archive-keyring/` changes: a new key, a subkey's new expiry date |

`linux-image-de25-nano` has no entry: its version comes from the kernel package's, and that
from the kernel's source and `KERNEL_REVISION` in `kernel/build.sh`, which is raised when
anything under `kernel/` changes without a new commit of the source.

`check-versions.sh` checks the rule against the previous release: for each package but the
HPS image, if its sources differ from those of the newest release tag, including changes
not yet committed, its version must be higher than it was there. Its sources are its own
files (above), and `inner.sh`, `build.sh` and `LICENSE` for all of them. It checks
`KERNEL_REVISION` against what is under `kernel/` in the same way. `release.sh` runs it first
and stops if it fails. The HPS image is left out because its version follows the SoC
settings, the SPL and the Quartus version, not every change under `fpga/`.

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

`release.sh` (`make release VERSION=v0.2`) collects the files of a release in
`out/release-<version>/`: the image compressed, the kernel package, these packages, that
`.hps.jic`, the kernel's configuration and symbols, and their checksums. It stops if the
keyring package is missing.

### The APT archive

`https://jclark.github.io/de25-nano-debian/`, suite `trixie`, component `main`, served by
GitHub Pages. When a release is published on GitHub, the workflow
`.github/workflows/apt-archive.yml` downloads the `.deb` files of the latest release, makes
the archive from them with `apt-archive.sh`, signs it, and deploys it to Pages. It holds
the packages of the latest release only, about 40 MB; earlier ones stay on the releases
page. Run it again by hand with `gh workflow run apt-archive.yml`, for instance after a
release's files were replaced.

The archive is signed with a key whose public part is `archive-keyring/de25-nano-archive.asc`.
Its main key is kept offline by the maintainer, not in this repository and not on GitHub.
The workflow has only a signing subkey, without a passphrase, in the repository secret
`APT_SIGNING_KEY`, and `apt-archive.sh` checks that what it signed verifies against the
public key in the repository. To extend the subkey's expiry date or replace the subkey,
the main key is needed: export the public key again into `archive-keyring/`, raise
`KEYRING_VERSION`, and make a release before the old date passes, so that boards have the
new public key in time. Set the secret again from the changed key, too: gpg will not sign
with a subkey whose copy says it has expired.

A board that has `de25-nano-archive-keyring` is brought up to date with `sudo apt update`
and `sudo apt full-upgrade` ([install.md](../install.md), "Updating").

## Commands

```
packages/build.sh
```

Seconds. Check the result:

- `dpkg-deb -I` and `dpkg-deb -c` on each file in `out/packages/`.
- `packages/fpga-tools/test.sh` ends with `all 77 tests passed`. Run it after any change to
  the command.
- On a board: the files of one release (`out/release-<version>/`, not `out/packages/`,
  which can also hold release 0.2's boot package, which they replace):
  `sudo apt install ./*.deb`, then `sudo de25-fpga status`.

The APT archive from a release's files, unsigned, to look at before the release is
published:

```
packages/apt-archive.sh out/release-v0.3 work/apt-archive
```

It lists the packages it put in. With `--sign` it signs with the one secret key that `gpg`
has, as the workflow does.

A core of a derived design:

```
packages/mkdeb-core <name> <version> out/fpga/<name> out/packages
```

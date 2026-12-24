# Building from source

To install the released card image instead of building from source, see [install.md](install.md).

Bringing up a board happens in two stages.
Stage 1 gets Debian running from an SD card without touching the board's flash.
Stage 2 replaces the contents of the board's flash so U-Boot can load an FPGA core image from the card,
adding the GPIO header signals, fan control and HDMI output.

The two stages differ in how the FPGA design is stored.
From the factory, Terasic's entire FPGA design lives in the QSPI flash alongside the boot loader,
and the chip configures the FPGA from flash at power-on.
Changing anything in the design means rewriting the flash.
Stage 2 uses Altera's HPS boot first arrangement instead.
The flash holds only the HPS image:
the SoC settings, including which peripherals are routed to the FPGA,
and U-Boot's first stage, the SPL.
The FPGA logic lives on the card as a core image, which U-Boot loads into the FPGA on every boot.
Changing the FPGA logic does not require rewriting the flash.
Multiple core images can be installed on the card, with one selected to load.

| | Stage 1 | Stage 2 |
|---|---|---|
| What you do | Write an SD card | Also select a core, which has the board's flash written once: one command on the board, a reboot and a power cycle |
| The flash | Left at factory contents | Holds our HPS image; the core image lives on the card and is loaded at every boot |
| What you need | Docker | Also Altera's Quartus Pro 26.3, free for this FPGA, installed on the build machine (38 GB) to build the FPGA design |
| Debian, near-mainline kernel, serial console, Ethernet with its PTP clock | yes | yes |
| PPS input and output, UART and I2C on the 40-pin headers | no | yes |
| Fan control | no: the fan runs at its loud power-on speed | yes |
| HDMI console, progressive modes at 74.25 and 148.5 MHz | no | yes |
| The way back | Put the original SD card back in | One command restores the factory flash backup saved to the card before writing |

Stage 1 changes nothing on the board, so start there.
Stage 2 is optional and can follow later on the same SD card.
A single card image serves both stages, with the HPS image and base core pre-installed as packages.
Neither takes effect until you select the core on the board.
That schedules the flash write for the next boot, and after a power cycle the core loads on every boot.

Everything is built from source on one x86-64 Linux machine.

## What you need

- An x86-64 Linux machine with Docker, git, about 10 GB of free disk space and a network connection.
- For stage 2: Altera's Quartus Pro 26.3 with Agilex 5 device support installed on that machine,
  taking another 38 GB of disk space, plus `make`, `cmake`, `patch` and `device-tree-compiler`.
  Downloading the installer requires an Altera account.
  See [fpga/README.md](fpga/README.md#tools-to-download) for details.
  Installing a release needs none of this because the release packages already include the built FPGA design.
- For Task I on x86: `qemu-user` with `binfmt` support for `aarch64`,
  because assembling the Debian root filesystem runs arm64 binaries.
  On Debian and Ubuntu, install `qemu-user-static` or `qemu-user-binfmt`.
- A microSD card of 4 GB or more, and the board's USB-C cable for the serial console.

The build scripts use locally installed tools when available and fall back to Docker containers otherwise,
so Docker alone is sufficient.
On Debian or Ubuntu, installing these packages
lets the packages, overlay and QEMU test run natively without containers:
`u-boot-tools device-tree-compiler` for the packages and overlay,
and `qemu-system-arm mtools` for the QEMU test.
U-Boot and TF-A always build in their container, Debian trixie with its cross-compiler, as the kernel does.
The kernel always builds in its container, Debian trixie, because modules for it are built on the board with trixie's compiler.
The SD card image always builds in a container because it requires root.

## Tasks

The build is split into five tasks, each identified by a letter.
Four build components from source.
Task P packages their outputs.

- B: U-Boot, the boot loader, with TF-A
- K: the kernel
- F: the FPGA design
- P: the Debian packages
- I: the SD card image

In the diagram below, rectangles are tasks, parallelograms are files,
trapezoids are manual steps and cylinders are storage on the board.
Solid arrows are required for stage 1.
Dashed arrows are only needed for stage 2.

```mermaid
flowchart LR
  P1["B: U-Boot, with TF-A"]
  P2["K: Kernel"]
  P3["F: FPGA design"]
  P5["P: Packages"]
  P4["I: SD card image"]
  itb[/"u-boot.itb"/]
  spl[/"SPL<br/>u-boot-spl-dtb.hex"/]
  kpkg[/"kernel package"/]
  khdr[/"kernel headers package"/]
  hdr[/"linux-headers-de25-nano<br/>and the headers package:<br/>the APT archive, not the image"/]
  rbf[/"core image and overlay<br/>fpga.rbf, fpga.dtbo"/]
  rpd[/"HPS image<br/>hps.rpd"/]
  tools[/"de25-nano-fpga-tools,<br/>de25-nano-u-boot,<br/>linux-image-de25-nano,<br/>de25-nano-archive-keyring"/]
  bpkg[/"de25-nano-hps-image-base"/]
  cpkg[/"de25-nano-core-base"/]
  img[/"de25-nano.img"/]
  wc[/"Write the card"\]
  wf[/"Select the core, which<br/>writes the flash:<br/>de25-fpga select base"\]
  sd[("microSD card")]
  qspi[("QSPI flash")]
  P1 --> itb --> P5
  P1 --> spl -.-> P3
  P2 --> kpkg --> P4
  kpkg --> P5
  P2 --> khdr --> P5
  P5 --> hdr
  P3 -.-> rbf -.-> P5
  P3 -.-> rpd -.-> P5
  P5 --> tools --> P4
  P5 -.-> bpkg -.-> P4
  P5 -.-> cpkg -.-> P4
  P4 --> img --> wc --> sd
  sd -.-> wf -.-> qspi
```

| Task | Builds | Produces | Needs first | Tool | Instructions |
|---|---|---|---|---|---|
| B | U-Boot with TF-A | `u-boot.itb` for the card; the SPL for the HPS image | nothing | Docker | [u-boot/README.md](u-boot/README.md) |
| K | Kernel | Debian kernel package: kernel, modules and device trees | nothing | Docker | [kernel/README.md](kernel/README.md) |
| F | FPGA design | core image `fpga.rbf`, its overlay `fpga.dtbo` and the HPS image for flash | SPL from Task B, for its last step | Quartus Pro 26.3 | [fpga/README.md](fpga/README.md) |
| P | Packages | `de25-nano-fpga-tools`, `de25-nano-u-boot`, `de25-nano-archive-keyring`, `linux-image-de25-nano`, `linux-headers-de25-nano`, `de25-nano-hps-image-base`, `de25-nano-core-base` | Task B for the second, Task K for the fourth and fifth, Task F for the last two | Docker | [packages/README.md](packages/README.md) |
| I | SD card image | one card image serving both stages | Tasks K and P | Docker, qemu-user | [sdimage/README.md](sdimage/README.md) |

The build outputs are `out/sdimage/de25-nano.img` and the packages in `out/kernel/` and `out/packages/`.
Those packages can also be used to update a running board without rewriting the card.
Write the image to a card and follow [install.md](install.md) from there,
using your built file in place of the downloaded one.
[flash-jtag.md](flash-jtag.md) covers the other way of writing the flash, over JTAG.

To build your own FPGA design on top of this one in a separate repository
and install it alongside the base core as a package,
see "Building on this design" in [fpga/README.md](fpga/README.md#building-on-this-design).

## Order of work

For HDLCD, first check that the kernel branch includes the
[two display driver fixes](kernel/README.md#the-two-hdlcd-fixes).
If it lacks them, apply them to a separate checkout and set
`LINUX_REPO=file:///absolute/path/to/checkout` in the environment before the first build.

`make` runs everything in the right order and only rebuilds what is out of date:

```
make -j3            # build everything out of date, up to the SD card image
make -j3 test       # same, then boot the image in QEMU and run checks
```

Each task only reruns when one of its inputs has changed,
either its own files in this repository or the output of an upstream task.
After editing something under `packages/`, `make` rebuilds only the packages and the card image,
leaving U-Boot, the kernel and the FPGA design untouched.
Running `make` again straight away does nothing.
With `-j3`, independent tasks run in parallel:
the kernel builds alongside U-Boot and the FPGA design, while the FPGA design waits for U-Boot's SPL.
Each task logs a line when it starts and finishes and saves its full output under `work/logs/`.

| Target | What it does |
|---|---|
| `make u-boot`, `make kernel`, `make fpga`, `make packages`, `make image` | Build one task and any out-of-date prerequisites |
| `make tools-package`, `make u-boot-package`, `make keyring-package`, `make kernel-package`, `make hps-image-package`, `make core-package` | Build one package in `out/packages/`, and only what it is made from: `make u-boot-package` needs U-Boot alone, not the kernel or the FPGA design |
| `make test` | Build the image and run [the QEMU test](sdimage/README.md#testing-the-image-without-a-board), verifying everything from the kernel upwards. Boot firmware and board hardware can only be tested on a board. |
| `make example` | Build the example FPGA design on top of the base design |
| `make upgrade-test` | Test upgrading a release 0.2 card to the current packages in a chroot across six scenarios ([sdimage/README.md](sdimage/README.md#testing-an-upgrade-of-an-earlier-card)) |
| `make release VERSION=v0.4`, `make release VERSION=v0.3.1 NEW="de25-nano-u-boot"` | Assemble release files, either a full release with a card image or specific packages only, in `out/release-<version>/`; see "Releases" in [packages/README.md](packages/README.md). Packages reach boards once listed in the APT archive ([apt/README.md](apt/README.md)). |
| `make NOFPGA=1` | Build without Task F |

The Makefile handles two special cases.
First, the kernel source tracks a moving branch:
each run checks the remote branch head and rebuilds the kernel when it has moved.
Second, Altera's FPGA Makefile does not detect modified source files.
Whenever anything under `fpga/` changes, the top-level Makefile deletes the FPGA build tree and rebuilds from scratch.
A change to U-Boot alone does not rebuild the FPGA design: U-Boot carries the date of Terasic's commit,
not the time of the build, and the SPL in `out/u-boot/` is replaced only when its contents change.
A kernel built by running `kernel/build.sh` directly is not built again by `make`.
To force any task to rebuild, remove its output directory, for example `rm -rf out/kernel`.

You can also run the task scripts directly.
Tasks B, K and F are independent until the final step of Task F.
Tasks P and I run last, in order:

```
u-boot/build.sh     # Task B, a few minutes
kernel/build.sh     # Task K, about six minutes on a 24-thread machine
fpga/build.sh       # Task F, about ten minutes
packages/build.sh   # Task P, seconds; packages/build.sh u-boot for that package alone
sdimage/build.sh    # Task I, five to ten minutes
```

For stage 1 only, you can skip Task F.
Task P then builds all packages except `de25-nano-hps-image-base` and `de25-nano-core-base`,
and Task I produces `de25-nano-nofpga.img`, the same image without the HPS and core packages.

Each script fetches its sources into `work/` and writes outputs to `out/`.
Both directories are created in the repository root and ignored by git.

If an agent is running the build for you, [AGENTS.md](AGENTS.md) covers the build order,
what can run in parallel
and where it must stop and ask for confirmation: writing the card and any flash operation.

## Checking a board

The SoC's serial console is on the USB-C port labelled for the USB Blaster,
which presents two serial ports and a JTAG interface to the host PC.
On Linux the console device is:

```
/dev/serial/by-id/usb-TERASIC_DE25-Nano_<serial number>-if02-port0
```

at 115200 baud.
U-Boot counts down five seconds before booting.
Pressing any key stops at its prompt, and `boot` resumes booting.

On the board, in stage 1:

```
uname -r                        # kernel built in Task K
ip -br addr show end0           # IP address from DHCP
ls /sys/class/ptp/              # ptp0: Ethernet MAC PTP clock (ethtool -T end0 names it)
sudo ethtool -T end0            # hardware timestamping capabilities
systemctl --failed              # should be empty
```

and in stage 2, also:

```
sudo de25-fpga status           # flash holds the HPS image from de25-nano-hps-image-base,
                                # core base selected and running
ls /dev/ttyS1                   # UART0 on the GPIO header
sudo dmesg | grep -i hdlcd
cat /sys/class/drm/card*-HDMI-A-*/status    # connected, with a monitor attached
cat /sys/class/hwmon/hwmon*/name | grep amc6821    # fan controller
```

Additional tests for the GPIO header pins and HDMI output are in [tools/](tools/README.md).

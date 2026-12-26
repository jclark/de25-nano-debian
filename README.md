# Debian on the Terasic DE25-Nano

This repository provides a Debian 13 [SD card image](sdimage/README.md#what-it-produces) for the [Terasic DE25-Nano](https://www.terasic.com.tw/),
which uses an Altera Agilex 5 SoC FPGA,
along with everything needed to build it from source.
Under Linux it supports Ethernet with its PTP clock, fan control, HDMI output
and UART, I2C and PPS signals on the 40-pin GPIO headers.
Everything specific to the board is distributed as Debian packages.
A running system can be updated with `apt`,
and custom FPGA designs can be built on top of the base design and installed alongside it.

The main motivation is precise timing.
The Ethernet PTP hardware clock (PHC) can timestamp a pulse-per-second (PPS) signal in hardware.
This allows the DE25-Nano to run as a PTP grandmaster with [SatPulse](https://satpulse.net/)
or as an NTP server with chrony using a PHC refclock with `extpps`.
The PHC can also be driven from a 10 MHz reference on a header pin,
which is useful in particular for holdover.
See [EMAC0's PTP clock from the FPGA](how-it-works.md#emac0s-ptp-clock-from-the-fpga) for details.

- [install.md](install.md): install the released SD card image and keep the board updated,
  without building anything.
- [build.md](build.md): build the packages and SD card image from source.
- [how-it-works.md](how-it-works.md): how the boot sequence works,
  what hardware support the FPGA provides
  and how the flash and card are kept in step.

To build your own FPGA design on top of this one,
see [Building on this design](fpga/README.md#building-on-this-design).

This repository makes use of upstream work whose progress is tracked in
[de25-nano-upstream](https://github.com/jclark/de25-nano-upstream).

The background is covered in three blog posts:

- [DE25-Nano part 1: choosing an SoC FPGA for Linux precision timing](https://satpulse.net/2026/12/22/de25-nano-part-1-choosing-an-soc-fpga-for-linux-precision-timing.html)
- [DE25-Nano part 2: creating a Debian image](https://satpulse.net/2026/12/22/de25-nano-part-2-creating-a-debian-image.html)
- [DE25-Nano part 3: PTP grandmaster](https://satpulse.net/2026/12/22/de25-nano-part-3-ptp-grandmaster.html)

The bring-up and this repository were done with AI assistance,
mostly a mixture of Claude Fable 5.2 and Opus 5.5,
under my supervision.

## What is in the image

- Boot loader and secure firmware: Terasic's [U-Boot](u-boot/README.md#source) for the board,
  with extra configuration options including device tree overlay support
  and a patch that enables reading and writing the board's QSPI flash.
  Paired with Altera's [TF-A v2.15](u-boot/README.md#tf-a) for Agilex 5,
  patched so Linux can select the FPGA clock as the Ethernet MACs' PTP reference
  (needed to clock the PHC from a 10 MHz reference).
- Kernel: [Linux 7.4](kernel/README.md#source),
  with support for the board (using Alexandra Østermark's device tree for the mainline kernel,
  with the QSPI flash added)
  and fixes and enhancements to the Ethernet driver's PTP support.
- User space: Debian 13 (trixie) from the Debian archive.
- FPGA bitstream: built with Quartus Pro 26.3 from Altera's HPS-first reference design for the board.
  The example Nios V processor and two blocks of on-chip RAM are removed from the reference design.
  The additions include connections from the GPIO headers and fan controller to the SoC,
  a video block that drives the HDMI transmitter from a frame buffer,
  a clock controller that can generate the Ethernet PTP clock from a 10 MHz reference on a header pin
  and a device tree overlay for the added hardware.
  See the [list of changes](fpga/README.md#source).
  Following Altera's HPS boot first mode, the bitstream is split into two parts:
  the HPS image in the board's QSPI flash and the core image on the SD card.
  Multiple core images can be installed at once, with one selected to load at boot.
- Packages: the kernel, the HPS image, U-Boot and its boot script, the FPGA core image
  and the `de25-fpga` management tool are all [packaged as `.deb` files](packages/README.md#what-it-produces).
  They are published in an [APT archive](apt/README.md) on GitHub Pages,
  so a board can be kept up to date with `apt`.

Exact sources and versions are on the linked pages; [build.md](build.md) covers building them together.

## Licence

Files written for this repository are under the MIT licence ([LICENSE](LICENSE)) unless noted otherwise.
`fpga/top-level.patch` modifies files from Altera's reference design, which is also MIT-licensed.

# How it works

How the parts specific to this repository work: the boot arrangement, how the pieces are
kept in step, and the hardware support provided through the FPGA.

## Booting

Altera configures this chip in two phases, in what it calls HPS boot first mode:

- **Phase 1**, at power-on, from the flash: the settings of the SoC (the chip's ARM CPU and
  its peripherals, which Altera calls the HPS) and U-Boot's first stage, the SPL. This is the
  **HPS image**.
- **Phase 2**, later, from the SD card: U-Boot loads the FPGA's logic and pins. This is the
  **core image**.

### Storage layout

**QSPI flash, on the board.**

- Stage 1: the factory contents, Terasic's whole FPGA design with a boot loader.
- Stage 2: the HPS image (`hps.rpd`, from `de25-nano-hps-image-base`), and no FPGA logic. Written by
  `de25-fpga`, or over JTAG ([flash-jtag.md](flash-jtag.md)).

**SD card, partition 1.** FAT, 64 MB, mounted at `/boot/firmware`. This is what U-Boot uses.

| File | What it is |
|---|---|
| `u-boot.itb` | U-Boot with TF-A, from `de25-nano-u-boot` |
| `boot.scr` | The U-Boot script, from `de25-nano-u-boot` |
| `uboot.env` | U-Boot's saved settings, if any have been saved |
| `fpga.rbf`, `fpga-core.txt` | The selected core image and its name; there only after `de25-fpga select` (stage 2) |
| `write-on-boot.rpd`, `write-on-boot.txt` | The new flash contents and their crc32; there only between a flash write asked for on a board with the factory flash contents and the boot that carries it out |
| `saved-<crc32>.rpd` | What the flash held before U-Boot wrote it, the whole 16 MiB, named by its crc32 |
| `write-on-boot-failed.txt` | There only if the last flash write failed: the step it failed in, for `de25-fpga status` |
| `u-boot-previous.itb` | The `u-boot.itb` that was there before the last change |

**SD card, partition 2.** ext4, the rest of the card, mounted at `/`: Debian.

| File | What it is |
|---|---|
| `/boot/vmlinuz-<release>` | The kernel, gzip-compressed, from the kernel package |
| `/usr/lib/linux-image-<release>/altera/socfpga_agilex5_de25_nano.dtb` | The kernel's device tree for the board, from the kernel package |
| `/boot/extlinux/extlinux.conf` | The boot menu, written by Debian's `u-boot-update` from `/etc/default/u-boot` |
| `/usr/lib/de25-nano/u-boot/` | The package `de25-nano-u-boot`: `u-boot.itb` and `boot.scr`, which installing or upgrading it copies to partition 1. The boot does not look here. |
| `/usr/lib/de25-nano/hps-image/base/` | The package `de25-nano-hps-image-base`: `hps.rpd`, the HPS image for the flash. The boot does not look here. |
| `/usr/lib/de25-nano/core/<name>/` | A core package, `de25-nano-core-<name>`: `fpga.rbf`, its overlay `fpga.dtbo`, and `boot`, the name of the HPS image it was built for. The boot does not look here. |
| `/boot/dtbo/fpga.dtbo` | The selected core's overlay; there only after `de25-fpga select` (stage 2) |

### Boot sequence

1. At power-on the chip reads the flash, configures the SoC and runs the SPL from the flash.
   With the factory flash contents it configures the FPGA from the flash first.
2. The SPL sets up the memory and loads `u-boot.itb` from partition 1. TF-A starts, then
   U-Boot.
3. U-Boot scans the bootable partitions. On partition 1 it runs `boot.scr`. If a flash write
   is waiting (`write-on-boot.rpd` on partition 1) and the chip keeps the flash from the SoC,
   the script writes the flash and goes no further ([Writing the flash](#writing-the-flash)).
   Otherwise it sets three things U-Boot's own configuration for this board lacks: the name
   of the device tree file, the address overlays are loaded to, and the address and size
   limit for unpacking a compressed kernel. If `fpga.rbf` is on partition 1 and the chip has
   handed the flash to the SoC, it also loads the file into the FPGA, but only if the core
   image carries the HPS IO hash of the HPS image in the flash, which the script reads from
   the flash (the same check as `de25-fpga`'s, below; a core the chip refuses would leave
   the board unable to restart until it is power cycled). If the flash cannot be read, it
   loads the file unchecked. `de25-fpga select` puts the file there; a board with the
   factory flash contents does not accept a core image, and the script does not offer it
   one. Then, if `eth0-clock.txt` is on partition 1, it has the core make eth0's PTP clock
   ([eth0's PTP clock from the FPGA](#eth0s-ptp-clock-from-the-fpga)).
4. On partition 2 it reads the boot menu. The menu has an entry for each installed kernel; the
   first, the newest, is the default. From the entry U-Boot loads the kernel, the device tree
   from that kernel's own directory and, if the core image loaded, the overlay, which it
   applies to the device tree.
5. The kernel file is gzip-compressed. U-Boot recognises that, unpacks it to the address
   `boot.scr` gave, moves the result back to the address it loads kernels at, and starts it
   with the device tree.
6. Linux starts with partition 2 as its root. In stage 2 a udev rule sets the fan curve and a
   unit sets up the HDMI transmitter.

The addresses, all in the board's 1 GB of RAM, which starts at 0x80000000:

| Address | Use | Set in |
|---|---|---|
| 0x82000000 | The kernel file is loaded here; the unpacked kernel is moved back here before it is started | U-Boot's configuration (`kernel_addr_r`) |
| 0x86000000 | The device tree | U-Boot's configuration (`fdt_addr_r`) |
| 0x87000000 | Each overlay, while it is applied | `boot.scr` (`fdtoverlay_addr_r`) |
| 0x90000000 | The kernel is unpacked here first | `boot.scr` (`kernel_comp_addr_r`; `kernel_comp_size` limits the compressed kernel to 32 MB) |
| 0xBF000000 | The HDMI frame buffer, 8 MB, in stage 2 | The base core and its overlay |

### Keeping the pieces in step

Three things have to fit each other, and they live in two places: the flash on the board,
and the card.

| What | Must fit | How it is kept so |
|---|---|---|
| The core image, on the card | The SoC settings in the flash's HPS image: the chip refuses a core image built for other settings, and the board then cannot restart until it is power cycled | The settings have a name, `base`, which is in the name of the HPS image package, `de25-nano-hps-image-base`. Every core package depends on the HPS image it was built for, and `de25-fpga select` puts a core on the card only when it fits the flash, or has the flash written to fit. |
| `u-boot.itb` and `boot.scr`, on the card | The SPL in the flash: the same U-Boot source | `u-boot.itb` and `boot.scr` come from one package, `de25-nano-u-boot`, and are copied to the card together whenever it is installed or upgraded. They work behind any SPL built from that source, the factory flash's included, so the flash is not written for a new U-Boot. |
| The overlay, on the card | The core image | Both come from one package and are copied together. U-Boot applies the overlay only if the core image loaded. |

One command, `de25-fpga`, looks after all of it (`man de25-fpga`). What a person wants is
a core running; the flash is something the core needs. So the ordinary command is
`de25-fpga select <core>`, and the flash follows from it.

The chip compares two 32-byte values before it loads a core: the *HPS IO hash* in the core
image and the one in the HPS image in the flash (the value `quartus_pfg -i` prints as "HPS
IO hash"; found by [cramt/agilex5-re](https://github.com/cramt/agilex5-re)). They are at
fixed places: in a core image, at +0x374 in its IO section, which follows the CMF section
(whose size is at 0x408); in an HPS image as the flash holds it, at +0x348 in the HPIO
section at 0x200000. Terasic's factory contents have an IO section there instead, so no
core of ours loads on them. `de25-fpga` reads both. `select` takes a core to fit when:

- Linux has the flash, and the flash's HPS IO hash is the core's. What the flash holds is
  what the chip reads at the next power-on, so this holds even straight after a flash
  write;
- or, on a board with the factory contents, a flash write of an HPS image with the core's
  hash is waiting for the next boot.

When the core does not fit, the HPS image to write is the installed one with the core's hash.
Overlays still put the core's name in the device tree, `/chosen/de25-nano,core`, for
`status`.

If none holds, `select` says that the flash has to be written with the HPS image the core
needs, and asks. On a yes the flash is written, or left for U-Boot to write, and the core
is put in place in the same step, so the two cannot be left disagreeing. A card moved to a
board with other flash contents escapes this: the core is refused once, `de25-fpga status`
says so, and the board needs a power cycle.

Nothing writes the flash except `de25-fpga select` when the core needs it,
`de25-fpga flash-write` and `de25-fpga flash-restore`, and each asks first. Installing or
upgrading packages changes what the board runs only where that cannot leave it unable to
start:

| Package upgraded | Effect |
|---|---|
| The kernel | The next boot runs it; the previous one stays in the boot menu |
| The selected core | The next boot loads it. If the new version was built for another HPS image, the card keeps the old one and the upgrade says so. |
| U-Boot (`de25-nano-u-boot`) | `u-boot.itb` and `boot.scr` on the card are renewed, whatever the flash holds; the old `u-boot.itb` is kept as `u-boot-previous.itb`. |
| The HPS image | Nothing, until `de25-fpga flash-write`, which also deselects a core that would not load on what it writes. |

### Writing the flash

The flash belongs to the chip's Secure Device Manager (SDM), the part of the chip that
configures it at power-on. Whether the SoC gets direct access is a setting of the design in
the flash. The HPS image built here hands the flash over, and Linux then has it as
`/dev/mtd0`. Terasic's factory contents do not: there, neither U-Boot's flash driver nor
Linux can reach it. The SDM's own commands for reading, erasing and writing the flash work
all the same, and U-Boot can send them. That is how a factory board's flash is written
without JTAG.

| Part | Where it is | What it does |
|---|---|---|
| `sdmflash` | A U-Boot command, added by `u-boot/qspi-flash.patch` | Reads, erases and writes the flash through the SDM |
| `hps.rpd` | `/usr/lib/de25-nano/hps-image/base`, from `de25-nano-hps-image-base` | The new flash contents as raw bytes, from the start of the flash to the end of the data (about 2.5 MB of the 16 MiB) |
| `de25-fpga select`, `de25-fpga flash-write` | `/usr/sbin`, from `de25-nano-fpga-tools` | Make sure the installed `u-boot.itb` and `boot.scr` are on the FAT partition. On a board where Linux has no `/dev/mtd0` they then copy `hps.rpd` there as `write-on-boot.rpd`, with its crc32 in `write-on-boot.txt`. On a board where Linux has the flash they write `hps.rpd` to `/dev/mtd0` themselves. |
| `boot.scr` | The FAT partition | When `write-on-boot.rpd` is there and the SDM has kept the flash: checks the file's size and crc32 and removes it; reads the whole flash, saves it as `saved-<crc32>.rpd` unless that file is already there, and reads the save back from the card; only then erases, writes, reads back and compares; and stays there. On failure it records the failing step in `write-on-boot-failed.txt`. |
| `HPS_LED` | The one LED wired to the SoC | Shows progress: slow blinking while working, steady on when done, fast blinking on failure |
| `de25-fpga flash-restore` | `/usr/sbin` | Writes a `saved-<crc32>.rpd` back from Linux through `/dev/mtd0` |

The chip takes up new flash contents only at power-on, so a power cycle follows the write.
The script tells from U-Boot's variable `qspi_clock` whether the SDM kept the flash: the
SPL records the flash controller's clock rate when it is given the flash, and the variable
is zero when it was not.

## Stage 2 features

What the base core adds, once the flash has been written and the core selected.

### Header pins

The board has two 40-pin headers. JP1 (GPIO 0) is the one along the edge of the board with
the DC jack and the USB-C sockets; the board has "GPIO_0" printed beside it. Its pin 1 is at
the DC-jack end, in the row nearer the middle of the board: its solder pad on the underside
is the square one. JP2 (GPIO 1) is along the opposite edge, turned half a turn: its pin 1 is
at the end with the slide switches, again in the row nearer the middle of the board. On both,
the odd-numbered pins are that inner row and the even-numbered pins the row at the board's
edge. The signals are 3.3 V logic.

| Pin | JP1 | In Linux | JP2 | In Linux |
|---|---|---|---|---|
| 1 | 10 MHz in (input) | eth0's PTP clock, if set to `jp1-1` | 10 MHz in (input) | eth0's PTP clock, if set to `jp2-1` |
| 2 | 0 V (a return for pin 1) | | 0 V (a return for pin 1) | |
| 3 | 10 MHz in (input) | eth0's PTP clock, if set to `jp1-3` | 10 MHz in (input) | eth0's PTP clock, if set to `jp2-3` |
| 4 | 0 V (a return for pin 3) | | 0 V (a return for pin 3) | |
| 6 | PPS out (output) | The Ethernet PTP clock, periodic output channel 1 | | |
| 8 | UART0 TX (output) | `/dev/ttyS1` | | |
| 10 | UART0 RX (input) | `/dev/ttyS1` | | |
| 11 | 5 V (up to 1 A) | | 5 V | |
| 12 | ground | | ground | |
| 14 | PPS in (input) | The Ethernet PTP clock, external timestamp channel 1 | | |
| 29 | 3.3 V (up to 1.5 A) | | 3.3 V | |
| 30 | ground | | ground | |
| 33 | SPI SCLK (output) | SPI master 0 | SPI SCLK (output) | SPI master 1 |
| 35 | SPI MOSI (output) | SPI master 0 | SPI MOSI (output) | SPI master 1 |
| 36 | I2C SCL | I2C_EMAC0, `10c02a00.i2c` | I2C SCL | I2C_EMAC1, `10c02b00.i2c` |
| 37 | SPI MISO (input) | SPI master 0 | SPI MISO (input) | SPI master 1 |
| 38 | I2C SDA | I2C_EMAC0, `10c02a00.i2c` | I2C SDA | I2C_EMAC1, `10c02b00.i2c` |
| 39 | SPI SS0 (output) | SPI master 0 | SPI SS0 (output) | SPI master 1 |
| 40 | SPI SS1 (output) | SPI master 0 | SPI SS1 (output) | SPI master 1 |

Linux numbers PTP clocks and I2C buses in the order their drivers start, so the numbers
are not fixed. With the base core alone the Ethernet PTP clock is `/dev/ptp0`; `ethtool -T
end0` names it in any case. The bus number of an I2C controller is in
`/sys/bus/platform/devices/<address>.i2c/`, as a directory `i2c-<number>`.

The other pins are not connected by the base core. The positions leave room for a design
built on the base to put more pulse inputs and serial ports beside them.

This is not a Raspberry Pi's header. Only the UART is where a Raspberry Pi has it; the
power pins are elsewhere (here 5 V is pin 11 and ground is pin 12), so a Raspberry Pi add-on
board cannot be plugged in, and a cable wired for a Raspberry Pi's power pins must not be
used as it is.

The I2C pins have only the FPGA's weak internal pull-ups; a device on those buses may need
its own pull-up resistors.

### eth0's PTP clock from the FPGA

eth0's PTP hardware clock (the PHC, `/dev/ptp0` with the base core: the clock `ptp4l` and
`phc2sys` steer, which timestamps eth0's packets) counts a 400 MHz clock. By default that is
eth0's own, made in the SoC from the board's 25 MHz crystal, and nothing in this section
changes it until you ask.

As an advanced feature, the FPGA can make that clock instead, from a 10 MHz reference (a
GNSS-disciplined oscillator, say) on pin 1 or 3 of either header, or from the board clock.
The pins take 3.3 V logic, a square wave; pins 2 and 4 are driven low as returns beside them,
for a twisted pair or a small board's ground. The inputs have weak pull-ups and are never
driven. It needs a core built on `de25-nano-core-base` 0.6 or later (the base core is one).

One command sets it, and it takes effect at the next boot:

```
sudo de25-fpga set eth0-clock jp1-3      # or jp1-1, jp2-1, jp2-3: a 10 MHz on that pin
sudo de25-fpga set eth0-clock board      # the board clock, made by the FPGA
sudo de25-fpga set eth0-clock internal   # eth0's own clock again: the default
sudo reboot
de25-fpga status
```

`set eth0-clock` with a pin or `board` installs an overlay, `/boot/dtbo/eth0-fpga-clock.dtbo`,
that tells Linux to take eth0's PTP clock from the FPGA (`altr,f2h_ptp_ref_clk`; Linux then
says `PTP reference clock of all EMACs now from the FPGA`), and writes
`/boot/firmware/eth0-clock.txt`, which tells U-Boot what the FPGA is to make it from.
`internal` removes both.

At each boot with the setting, U-Boot has the core make the clock, once. A pin is checked
first: its rate, counted over two 10 ms gates, must be within 0.25% of 10 MHz, and then the
core's PLL must lock on it and stay locked for 1.3 ms. That takes about 20 ms. If the pin
fails, the core uses the board clock instead, so eth0 always has the clock Linux is told
about; the check is not repeated until the next boot. The serial console has lines beginning
`eth0 clock:`, and `de25-fpga status` says what happened:

```
eth0 clock setting: jp1-3 (made by the FPGA from the 10 MHz on JP1 pin 3)
eth0 clock at this boot: 400 MHz made by the FPGA from the 10 MHz on JP1 pin 3
```

or, for instance:

```
eth0 clock at this boot: 400 MHz made by the FPGA from the board clock
  (no 10 MHz on JP1 pin 3: 0 edges in 10 ms, 10 MHz gives 100000)
```

Once in use the clock is not checked again. If the reference stops while Linux runs, eth0's
PTP clock stops with it; the core records that its PLL lost its lock (bit 17 of its STATUS
register, [fpga/README.md](fpga/README.md)), and nothing changes back until the next boot.
Without a core loaded the overlay is not applied, and eth0 uses its own clock.

To go back: `sudo de25-fpga set eth0-clock internal`, and reboot. One bit in the SoC,
`ptp_clk_sel`, chooses the FPGA's clock for all its Ethernet MACs at once; Linux sets it, and a
cold reset of the SoC clears it. An ordinary reboot is one on this board (U-Boot's first stage
says `Reset state: Cold`), as is a power cycle. Only after a warm reset (asked for with the
kernel's `reboot=warm`, say) would the bit still choose the FPGA's clock while Linux takes
eth0's own clock for granted, and the PHC run at the wrong rate (a quarter of it with the base
core, which then gives the 100 MHz system clock); `sudo de25-fpga status` says so, from the
kernel's warning `PTP reference clock is from the FPGA, but altr,f2h_ptp_ref_clk is not set`.

On derby (7 December 2026) the board clock and eth0's own clock ran at the same rate to better
than 0.1 ppm: both seem to come from one oscillator on the board. So `board` is not a
different clock from `internal` there, only the path a 10 MHz pin falls back to.

### HDMI

HDMI output is a scan-out of a frame buffer in system RAM: logic in the FPGA reads the frame
buffer and drives the board's HDMI transmitter. Linux uses it as a `simple-framebuffer`
(`/dev/fb0`); there is no DRM driver. The mode is fixed at 1920x1080, 60 Hz.

```mermaid
flowchart LR
  con["Linux console,<br/>programs using /dev/fb0"] --> fb[("frame buffer:<br/>8 MB of system RAM<br/>at 0xBF000000")]
  fb --> vb["video block<br/>in the FPGA"] --> tx["HDMI transmitter<br/>chip, ADV7513"] --> mon["monitor"]
  ov["device tree overlay"] -. "reserves and describes" .-> fb
  init["de25-hdmi-init,<br/>at boot"] -. "sets up, over I2C" .-> tx
```

| Part | Where it is | What it does |
|---|---|---|
| Frame buffer | 8 MB of system RAM at 0xBF000000, reserved | Holds one frame: 1920x1080 pixels, 32 bits per pixel (`x8r8g8b8`) |
| Video block, `fpga/src/hdmi_scanout.sv` | In the base core (`fpga.rbf`) | Generates the 1080p60 video timing from a 148.5 MHz pixel clock, and reads the frame buffer from system RAM once per frame through the SoC's FPGA-to-SDRAM bridge. It has no registers: it runs as soon as the core image is loaded. |
| HDMI transmitter, ADV7513 | A chip on the board | Converts the FPGA's parallel RGB, sync and clock signals to HDMI |
| `de25-hdmi-init` and its systemd unit | `/usr/sbin`, from `de25-nano-fpga-tools` | Configures the transmitter over I2C at every boot; the I2C bus reaches the chip through the FPGA, and the unit runs only when the core's overlay has enabled that bus's controller. The output is always enabled and the monitor's EDID is not read. |
| Device tree overlay, `fpga.dtbo` | On the card | Reserves the 8 MB, and describes the frame buffer in a `simple-framebuffer` node |
| Kernel | `CONFIG_FB_SIMPLE`, from the config fragment | Provides `/dev/fb0` from that node |
| Boot menu | `console=tty0` | Puts the text console on the frame buffer |

The frame buffer's address and the resolution are defined in one place, the video block's
source; the overlay's build takes them from there.

### Fan

The fan is driven by a fan controller chip on the board (AMC6821). Linux can only reach it
through the core image, so in stage 1 the fan runs at the chip's power-on speed, which is loud.

| Part | Where it is | What it does |
|---|---|---|
| Fan controller, AMC6821 | A chip on the board, on the same I2C bus as the HDMI transmitter | Drives the fan's PWM input and measures its speed; has its own temperature sensor (the board) and reads the FPGA's temperature diode |
| I2C route | In the base core | Connects that I2C bus to the SoC's I2C0 controller |
| Device tree overlay, `fpga.dtbo` | On the card | Enables I2C0 and declares the controller, with the fan's PWM polarity inverted, as it is on this board |
| Kernel | The `amc6821` hwmon driver (a module in arm64 defconfig) | Provides the controller under `/sys/class/hwmon` |
| `60-de25-fan.rules` and `de25-fan-curve` | From `de25-nano-fpga-tools`: `/usr/lib/udev/rules.d`, `/usr/sbin` | The udev rule runs the script when the hwmon device appears; the script sets the fan curve |
| `/etc/default/de25-fan` | From `de25-nano-fpga-tools` | The settings for the curve, read by the script |

The curve is held in the controller, which then follows the FPGA's temperature by itself; no
daemon is involved. The settings in `/etc/default/de25-fan`:

| Setting | Default | Meaning |
|---|---|---|
| `FAN_MIN_PWM` | 90 | The fan drive at its minimum, of 255: about 5,200 rpm |
| `FAN_MIN_TEMP` | 64 | The FPGA temperature, in °C, up to which the fan stays at the minimum |
| `FAN_FULL_TEMP` | 76 | The FPGA temperature at which the fan reaches full speed. The controller supports only certain slopes; with these defaults it settles on 74 °C. |

After changing them, reboot, or apply them at once with
`sudo udevadm trigger --action=add --subsystem-match=hwmon`. With the defaults, on one board
with Linux idle, the FPGA sits near 58 °C and the board sensor near 37 °C.

# Task F: FPGA design

```mermaid
flowchart LR
  a0(["Altera's reference design<br/>at ALTERA_TAG"]) --> ap["Apply the changes<br/>apply.sh"]
  s1(["tcl/, top-level.patch, ext/,<br/>src/, axi/, constraints/"]) --> ap
  d0(["a derived design's<br/>directory, if any"]) -.-> ap
  ap --> d[/"the applied design"/] --> q["Compile<br/>Quartus"] --> sof[/".sof"/] --> pfg["Split<br/>Quartus"]
  spl[/"u-boot-spl-dtb.hex<br/>from Task B"/] --> pfg
  pfg --> rpd[/"hps.rpd"/]
  pfg --> jic[/"hps.jic"/]
  pfg --> rbf[/"fpga.rbf"/]
  s2(["overlay/ template"]) --> dtc["Build the overlay<br/>dtc"] --> dtbo[/"fpga.dtbo"/]
  s1 -. "frame buffer address and size" .-> dtc
```

Altera configures this chip in two phases, in what it calls HPS boot first mode. Phase 1 is
at power-on, from the flash: the SoC's settings and U-Boot's first stage, the SPL. This
repository calls that file the **HPS image**. Phase 2 is later, when U-Boot loads the FPGA's
logic and pins from the SD card: the **core image**. One compile gives both.

## What it produces

In `out/fpga/base/`:

| File | What it is | Where it goes | Changes when |
|---|---|---|---|
| `fpga.rbf` | The core image (phase 2): the logic in the FPGA, and its pins | Package `de25-nano-core-base`, by Task P. `de25-fpga select base` copies it to the FAT partition, and U-Boot then loads it at every boot. | the logic changes |
| `fpga.dtbo` | The device tree overlay: what Linux must be told when the core is loaded. It also carries the core's name. | The same package. `de25-fpga select base` copies it to `/boot/dtbo/`. Goes with `fpga.rbf`: both or neither. | the core's interface to Linux changes |
| `hps.rpd` | The HPS image (phase 1): the SoC's settings (its pins and memory, and which of its peripherals are routed to the FPGA) and the SPL. Raw bytes as the flash holds them (Altera's Raw Programming Data), from the start of the flash to the end of the data. | Package `de25-nano-hps-image-base`, by Task P. `de25-fpga select` has it written to the board's QSPI flash ([install.md](../install.md)). | the SoC's settings, the SPL or the Quartus version change; a few bytes also differ after any recompile, which does not matter (see below) |
| `hps.jic` | The same flash contents in the form Altera's programmer takes | Only for writing the flash over JTAG ([flash-jtag.md](../flash-jtag.md)) | with `hps.rpd` |
| `boot-name` | `base`: the name of the SoC settings, and so of the HPS image | Read by Task P | |

A core image loads only on an HPS image with the same SoC settings, made with the same
Quartus version. It need not be from the same compile: a design recompiled with the settings
unchanged loads on the HPS image already in the flash. The chip refuses a core image that
does not fit, and the board then cannot restart until it has been power cycled.

What the base core gives Linux:

| On the board | In Linux |
|---|---|
| JP1 and JP2 pins 1 and 3, inputs; pins 2 and 4, driven low | When set up (`de25-fpga set eth0-clock`), eth0's PTP clock made by the FPGA from a 10 MHz reference on one of the inputs (below, "eth0's PTP clock from the FPGA"); by default eth0 uses its own |
| JP1 pin 14, input | PTP clock external timestamp, channel 1 (`extts`): a GNSS receiver's pulse per second |
| JP1 pin 6, output | PTP clock periodic output, channel 1 (`perout`) |
| JP1 pin 8 TX, pin 10 RX | UART0, `/dev/ttyS1` |
| JP1 pins 36 SCL, 38 SDA | an I2C bus (the SoC's I2C_EMAC0, `i2c@10c02a00`) |
| JP2 pins 36 SCL, 38 SDA | an I2C bus (the SoC's I2C_EMAC1, `i2c@10c02b00`) |
| the board's I2C bus with the fan controller and the HDMI transmitter | I2C bus 0: the fan controller gets its kernel driver (`amc6821`); the ADV7511 driver handles the HDMI transmitter |
| HDMI socket | Progressive video from LPDDR4B at a pixel clock of 74.25 or 148.5 MHz |
| user LEDs 0 to 2 (they light on a low level) | diagnostics: 0 pixel clock PLL locked, 1 PLL lost lock since load, 2 the video block ran out of data in the last half second at 148.5 MHz or second at 74.25 MHz. Healthy: LED 0 off, 1 and 2 on. |

The header signals are 3.3 V logic. On both headers pin 11 is 5 V and pin 12 is ground;
pin 29 is 3.3 V and pin 30 is ground. [how-it-works.md](../how-it-works.md) has the full pin
table, and where the headers and their pins 1 are.

## What it needs first

`out/u-boot/u-boot-spl-dtb.hex` from Task B, for the last step only. The compile and the
overlay need nothing, so start this task at the same time as Tasks B and K.

## Tools to download

- Altera's Quartus Pro, the version in `QUARTUS_VERSION` (26.3), installed on the build
  machine with Agilex 5 device support. The software is free for this FPGA family. (Up to
  base 0.6 the build also needed RiscFree, for the firmware of the Nios V processor in
  Altera's example, which is taken out.)
  Altera's installer is downloaded from Altera's site, which asks for an account; the
  installer then fetches its parts itself, about 17 GB, and the installation takes 38 GB.
  Altera publishes containers of Quartus Pro on Docker Hub, which need no account, but none
  yet for 26.3.
- `fpga/q COMMAND` runs a command with that Quartus on the PATH; the build script uses it.
  It looks in the directory named by `DE25_QUARTUS`, then in `~/altera/26.3` and
  `/opt/altera/26.3`, where the installer puts it, then on the PATH, and checks the version.
- The licence: the family is free but licensed. Quartus fetches the licence by itself over
  HTTPS the first time the fitter runs.
- `make`, `cmake`, `patch`, `git` and `dtc` (Debian and Ubuntu: packages `make cmake patch
  git device-tree-compiler`).

The version is not a matter of taste: a core image loads only on an HPS image made with the
same Quartus version, so everything built on this design uses the version named here.

## Source

Altera's reference design for this board, MIT-licensed:
`https://github.com/altera-fpga/agilex5-ed-hps-baseline`, the tag named in `ALTERA_TAG`
(`QPDS26.1.1_REL_GSRD_PR`), directory `terasic-de25-nano-devkit/baseline-a55`. That is the
design as Altera released it for Quartus 26.1.1, built here with Quartus 26.3. Altera's
release for 26.3 keeps the Platform Designer systems in a new form (`.vds`) that cannot be
changed by script, and all the changes here to those systems are scripts; the 26.1.1 release
has them as `.qsys` files, which Quartus 26.3 still builds. It already
loads the core image from U-Boot. Altera calls that "HPS boot first", HPS being its name for
the SoC part of the chip: the ARM CPU and its peripherals.

In this directory, applied to a clean copy of that design by `apply.sh`:

| | |
|---|---|
| `tcl/hps_connections.tcl` | Routes SoC peripherals to the FPGA: EMAC0's PTP signals, UART0, I2C0, I2C_EMAC0 (JP1), I2C_EMAC1 (JP2), SPI masters 0 and 1 (on no pin of the base's: for a derived design), and EMAC1, which makes the SoC offer the timestamp hubs' counter input. These are the SoC settings. |
| `tcl/export_connections.tcl` | Passes those connections up the three levels of the design |
| `tcl/hps_settings.tcl`, `hps-settings.txt`, `BOOT_NAME` | The SoC settings as Platform Designer reports them, the record of them, and their name (`base`): see "The SoC settings" below |
| `tcl/sys_pll.tcl` | Sets the system PLL's reference to the 50 MHz the board gives it (Altera's port of the design left it at 100 MHz, so the "100 MHz" system clock ran at 50 MHz) |
| `tcl/hdmi_base.tcl` | Adds 148.5 and 74.25 MHz outputs on one PLL and a read-only AXI4 port for the video block |
| `tcl/lpddr4b.tcl` | Configures the FPGA memory controller and connects the full HPS-to-FPGA bridge and the video reader to it |
| `tcl/ptp_refclk_fabric.tcl`, `tcl/ptp_refclk_base.tcl` | The lightweight bridge registers for HDLCD, its pixel clock PIO and eth0's PTP clock controller, and the PTP PLL, 10 MHz to 400 MHz, whose reference comes from the fabric |
| `tcl/no_niosv_fabric.tcl`, `tcl/no_niosv_base.tcl` | Remove Altera's Nios V processor and on-chip test memory. Export the full HPS-to-FPGA bridge to the memory controller. The top level ties off the unused FPGA-to-HPS and FPGA-to-SDRAM ports. |
| `top-level.patch` | The changes to the four files of Altera's that are edited by hand: the top level, the pins and project settings, the timing constraints, and the makefile fragment that built the Nios V's firmware |
| `ext/` | The base's files for the three hooks in the top level ("Building on this design" below) |
| `src/hdlcd_regs.sv` | HDLCD registers and interrupt on the lightweight bridge |
| `src/hdmi_clock.sv` | Switches both the reader and the transmitter between the two pixel clocks |
| `src/video_scanout.sv` | Reads XRGB8888 rows and generates progressive RGB video on a separate pixel clock |
| `src/hdmi_scanout.sv` | DE25-Nano DMA pool and address translation |
| `axi/hdlcd_axi.sv`, `axi/axi_lite_regs.sv` | Portable AXI4 framebuffer reader and AXI4-Lite control interface |
| `axi/axi_id_queue.sv` | AXI transaction IDs for the shared LPDDR4B port |
| `cosim/` | Verilator traffic test for the Quartus-generated AXI memory path |
| `src/ptp_refclk.sv` | eth0's PTP clock controller: checks the 10 MHz input asked for, runs the PLL on it or on the board clock, and gives eth0 its output. Its header comment describes it and its registers. |
| `constraints/hdmi_io.sdc` | Timing constraints for the HDMI pins |
| `constraints/ptp_refclk_in.sdc`, `constraints/ptp_refclk.sdc` | The PLL's 10 MHz reference clock, read before the PLL's own constraints so that they make its 400 MHz clock from it; the controller's synchronisers |
| `sim/` | Test benches for the video block and for eth0's PTP clock controller, and their runners |
| `formal/` | Formal checks of eth0's PTP clock controller and of the video block (not copied into the design) |
| `reports/` | Timing analyser scripts: the HDMI pin timing at every corner (`io.tcl`), a datasheet report, and the paths that a false-path exception hides |
| `overlay/` | The overlay template and its build script |
| `example/` | A small design built on the base |

The scripts in `tcl/` are run by Quartus's `qsys-script`; they change the Platform Designer
files (`.qsys`, `.ip`), which are machine-written and not meant to be edited by hand.
`qsys-script` fails with `Can't connect to X11 window server` if `DISPLAY` names a display
it may not use (an ssh session, an agent's shell), though it opens no window: `apply.sh` and
`build.sh` unset `DISPLAY` for that reason; run it by hand as `env -u DISPLAY fpga/q qsys-script ...`.

### The SoC settings

The SoC settings decide which core images load on which HPS image, and changing them means
that every board has to have its flash written again. So they have a name, in `BOOT_NAME`,
and a record, `hps-settings.txt`: the settings of the SoC component as Platform Designer
reports them, and the Quartus version. The name is in the name of the HPS image package,
`de25-nano-hps-image-base`, and every core package depends on the HPS image it was built for.

`apply.sh` compares the design's settings with the record and fails when they differ. For a
derived design that means it changed the SoC settings, which it must not. For the base it
means a decision:

- if core images built before the change still load on an HPS image built after it, and
  the other way round, replace `hps-settings.txt` with the `hps-settings.txt` that the
  failed run left in the design's directory, and raise `HPS_IMAGE_VERSION` in `packages/VERSIONS`;
- if not, which is the case whenever a peripheral's routing or the Quartus version changes,
  also choose a new name in `BOOT_NAME`. The new HPS image package then installs beside the old
  one, and cores built for the old one are not offered the new HPS image.

What decides it is the *HPS IO hash*, which the chip compares between a core image and the
HPS image in the flash (`quartus_pfg -i` prints it; `de25-fpga` and `boot.scr` read it, see
[how-it-works.md](../how-it-works.md)). Compare the new HPS image's with the old one's: the
same hash means the old cores load on it. Turning on `FPGA_EMAC_PTP_clk_en` (HPS image 0.3)
left it unchanged (df9589f2...), so 0.3 kept the name `base`.

### Building on this design

Another design can be built on this one without changing anything here, from a directory
of its own, which may be in another repository. Its core image loads on the base's HPS
image, so a board changes over to it with `de25-fpga select` and a reboot, without a flash
write. `example/` is a small one.

The derived design's directory holds:

| File | What it is |
|---|---|
| `core.conf` | `NAME=<name>`: lower-case letters, digits and hyphens. The name of the core, of its output directory and of its package, `de25-nano-core-<name>`. |
| `platform-designer.txt` | Optional. Its Platform Designer scripts, one run a line, `SYSTEM.qsys SCRIPT [ARGS...]`, run in that order after the base's. |
| `ext/ports.svh` | Optional. Ports it adds to the top level. |
| `ext/logic.svh` | Its declarations and logic, in the top-level module. |
| `ext/connections.svh` | Optional. Connections to what its Platform Designer scripts export from the SoC system. |
| `src/` | Optional. Source files, copied into the design's `src/`. |
| `constraints/*.sdc` | Optional. Timing constraint files, copied into the design's directory. |
| `constraints/*_in.sdc` | Optional. Constraints that must be read before those of the design's own IPs, such as a clock on the reference input of a PLL fed from the fabric (the base's `constraints/ptp_refclk_in.sdc` is one): listed in the project by `apply.sh`, before the IP files its Platform Designer scripts add, so not to be named in `assignments.qsf`. Since base 0.6 (`de25-nano-core-base` 0.6). |
| `assignments.qsf` | Optional. Added to the project's settings after the base's: its pins, its source files (`SYSTEMVERILOG_FILE src/...`), its constraint files (`SDC_FILE ...`). |
| `overlay/*.dtso` | Optional. Device tree source added to the base's overlay. |

The three files in `ext/` are the hooks: the base's top level includes them at fixed
places, and a derived design's files take the place of the base's.

- `ports.svh` is included in the middle of the top level's port list, and
  `connections.svh` in the middle of the SoC system's connection list, so every line in
  them ends with a comma. The base's are empty.
- `logic.svh` is included just before the SoC system is instantiated, so that
  `connections.svh` can use what it declares. Implicit wires are switched off: declare
  everything. It must drive five signals, which the base's file ties off:
  `fpga2hps_interrupts[31:0]`, the FPGA-to-SoC interrupt lines (GIC SPI 49 + bit, level);
  **use bits 0 to 30 only**. Since base 0.9, HDLCD drives line 31 (GIC SPI 80).
  The hook still takes 32 bits and ignores the highest one. The other signals are
  `hub_cnt_clk` and `hub_cnt[63:0]`, the timestamp hubs' counter input; and `spim0_miso`
  and `spim1_miso`, the data inputs of the SoC's two SPI masters (held high when not
  used). Before
  `de25-nano-core-base` 0.6 there was a fourth, `emac_ptp_ref_clk`, eth0's PTP reference
  clock from the FPGA; the base drives it now (below), and a derived design that still
  drives it fails to build, with two drivers on one net.
- The SoC's two SPI masters (`spi0` and `spi1` in the kernel's device tree) are routed to
  the FPGA and the base puts them on no pin: a derived design may. Beside the data inputs
  above it has, for each, the clock, data out and two chip selects (low when chosen):
  `spim0_sclk`, `spim0_mosi`, `spim0_ss0_n`, `spim0_ss1_n`, and the same with `spim1`. It
  connects them to ports of its own and enables the node in its overlay. Up to base 0.6 the
  base had them on pins 33, 35, 37, 39 and 40 of JP1 and JP2, which are now free.
- It may use the top level's ports, and `sys_clk_100` and `sys_clk_100_reset_n`, the
  100 MHz system clock and its reset. Among the ports are the four 10 MHz inputs,
  `jp1_1_10m`, `jp1_3_10m`, `jp2_1_10m` and `jp2_3_10m`, which a derived design may read
  (to timestamp them, or to feed a PLL of its own through a clock mux in the fabric) but
  never drive; the returns beside them, pins 2 and 4 (`jp1_2_gnd` and so on), are the
  base's too. Up to release 0.3 of the base this clock ran at 50 MHz
  (`tcl/sys_pll.tcl` says why), so a derived design built on such a base and timed by this
  clock, a soft UART's clock frequency in its overlay say, is off by a factor of two there.

### eth0's PTP clock from the FPGA

An advanced feature, off by default: without it eth0 uses its own PTP clock and the base core
does nothing here. [how-it-works.md](../how-it-works.md) has the user's view.

The SoC settings offer the MACs a PTP reference clock from the FPGA (`FPGA_EMAC_PTP_clk_en`,
since HPS image 0.3). One bit chooses between it and the clock manager's for all three MACs:
`ptp_clk_sel` in the system manager's TSN_GLOBAL register, clear after a cold reset. Linux's
`dwmac-socfpga` sets it when a MAC's device tree node has `altr,f2h_ptp_ref_clk`, and nothing
clears it until the next cold reset of the SoC, which an ordinary reboot is on this board
(U-Boot's SPL says `Reset state: Cold`). That needs the kernel's fix (`de25-nano-mainline/v7.4`
since `b29f229c8b04`) and `de25-nano-u-boot` 0.6 or later, whose TF-A lets Linux write the
register. The rate: the SoC settings record the MACs' internal PTP clock as 400 MHz
(`Periph_emac_ptp_freq_override`) and the kernel takes the rate of `ptp_ref` from the clock
manager, so the clock from the FPGA must be 400 MHz too.

Two things turn it on, and `de25-fpga set eth0-clock` keeps them together:

- an overlay in `/boot/dtbo`, `eth0-fpga-clock.dtbo` (from `de25-nano-fpga-tools`), which puts
  `altr,f2h_ptp_ref_clk` on `&gmac0`. The boot menu applies it with the core's overlay, so
  Linux is told to use the FPGA's clock only when a core is loaded;
- `/boot/firmware/eth0-clock.txt`, `eth0_clock=board` or `eth0_clock=jp1-3` (a pin), which
  U-Boot's boot script reads to tell the core what to make the clock from.

The base core drives that input itself (`emac_ptp_ref_clk` in the top level) from
`src/ptp_refclk.sv`, on the system clock:

- Out of reset it gives the input the system clock, as the base always has, and holds its
  PLL in reset; no MAC counts it unless `ptp_clk_sel` is set. The PLL's reference mux is on the
  board clock from configuration on, so the PLL has a running reference while it waits: on
  derby, a PLL whose reference was a constant until U-Boot asked never locked.
- The boot script, when `eth0-clock.txt` is there, writes SEL once after loading the core: a
  pin, or 5 for the board clock (the system clock divided by 10). For a pin, the controller
  first counts its edges over two 10 ms gates (each must be within 0.25% of 10 MHz). Then,
  with the PLL held in reset, it sets the PLL's reference mux, releases the reset and waits
  for a lock that holds for 1.3 ms, within 21 ms of the release. A pin that fails either check
  is replaced by the board clock, the same way; then the input changes over to the PLL's
  400 MHz and stays on it until the FPGA is reset or loaded again. Only if even the board
  clock gives no lock does the input keep the system clock (FAILED). A later write to SEL is
  ignored. So whenever Linux has been told to use the FPGA's clock, it is a 400 MHz clock.
- The script waits for the outcome (1 ms for the board clock, 21 ms for a good pin, at most
  62 ms; it gives up after 200 ms), says on the console what came of it, and keeps it in
  `/boot/firmware/eth0-clock-result.txt`, rewritten only when it changes, where
  `de25-fpga status` reads it. Without `eth0-clock.txt` it writes nothing to the core and
  removes that file.

The PLL is placed by an assignment at IOPLL_X121_Y31_N846, as are the base's two others at the
sites they have been tested at (the system PLL at IOPLL_X106_Y53_N346, the pixel clock PLL at
IOPLL_X121_Y6_N846), and `build.sh` fails if the fit put any of them anywhere else: a derived
design keeps them, and cannot use those PLLs for something else. A PLL fed from the fabric does
not lock at every site, and Quartus does not say so: the timing core's fit once put this one at
IOPLL_X106_Y2_N346, the same type of PLL (HVIO fabric-feeding) with the same settings, and there
it never locked, on a 10 MHz pin or on the board clock, held in reset until asked or released
from the start; pinned at X121_Y31 the same core locked every time (derby, 7 December 2026).
The routes Quartus reports explain it. A clock from the fabric enters the periphery only at
the die's left and right edges (the REDMUX entries are at X0 and X121). At X121_Y31 the
reference enters beside its own PLL's block; at X106_Y2, one of the middle blocks (banks 6A/6B,
JP2's pins), it is carried along the edge block's wiring into the middle block, and a PLL fed
that way never locks, though data travels that way well enough. Every PLL seen to work is
either fed from the fabric in an edge block (X121_Y31, X121_Y6, X1_Y3) or fed by a dedicated pin
of its own block (the system PLL at X106_Y53, a middle block). So a PLL fed from the fabric
belongs in an edge block; Quartus 26.3 accepts one in a middle block without a word.

Pin 3 of each header has no route to any PLL, and JP1 pin 1's only one is the system PLL's,
so the reference reaches the PLL through a mux in the fabric. The mux may glitch when it
changes, so it changes only while the PLL has been held in reset; the change of
`emac_ptp_ref_clk` from the system clock to the PLL's output happens once, in U-Boot, before
Linux starts the MAC.

The registers, at 0x20010100 from the SoC (offset 0x10100 behind the lightweight bridge,
beside Altera's own peripherals); 32 bits, reads only, except SEL:

| Offset | Name | |
|---|---|---|
| 0x00 | ID | `0x30434b32` |
| 0x04 | SEL | Write 1 to 4 (JP1 pin 1, JP1 pin 3, JP2 pin 1, JP2 pin 3) or 5 (the board clock): taken only while STATE is OFF, once after each reset. Reads what was asked for, 0 for nothing. |
| 0x08 | STATUS | Bits 2:0 STATE: 0 OFF (nothing asked), 1 CHECKING, 2 IN_USE, 3 FAILED. Bits 6:4 SOURCE: the reference in use (1 to 5, as SEL), 0 if none. Bits 9:8 PIN: what became of a pin asked for: 0 nothing yet, 1 in use, 2 NO_SIGNAL (a count outside the window), 3 NO_LOCK. Bit 16: the PLL is locked now. Bit 17 LOST: the lock has dropped since IN_USE (kept until reset; the input stays on the PLL). Bit 18: the input is the PLL's output. |
| 0x0C | COUNT | The pin's edges in the last 10 ms gate counted (100,000 at 10 MHz) |
| 0x10 | EXPECT | 100,000 |
| 0x14 | LOCKS | For diagnosis, the last attempt (since the PLL's reset was last released, frozen when it is held again): bits 15:0 how often the lock rose, 31:16 how often it fell |
| 0x18 | RUN | For diagnosis, the last attempt: the longest the lock stayed high, in system clocks (saturates at 0xffffff) |
| 0x1C | FIRST | For diagnosis, the last attempt: system clocks from the release to the first lock (about 0x2c00, 114 µs, on derby) |

The bridges between the SoC and these registers carry no error responses, so reading
0x20010100 with a core that does not have them (one built on an earlier base) does no harm:
the ID is then not `0x30434b32`, and the boot script leaves the core alone and says that
Linux is being told about a clock that is not there.

A derived design reads the four inputs if it wants them, and does not drive
`emac_ptp_ref_clk` or set `altr,f2h_ptp_ref_clk` in its overlay: the base and
`de25-fpga set eth0-clock` do that.

What a derived design must not do: change the SoC settings (`apply.sh` fails if it does),
use a pin the base uses, or edit a file of the base's. If it needs something the hooks do
not give, the hook belongs in the base.

```
fpga/build.sh DIR                                  # outputs in out/fpga/<name>/
packages/mkdeb-core <name> <version> out/fpga/<name> out/packages
```

`WORK` and `OUT` in the environment put the build tree and the outputs somewhere else, for
a design in another repository. A derived build produces `fpga.rbf` and `fpga.dtbo` and no
HPS image. Its overlay is the base's with the design's fragments added, and names the core,
so that `de25-fpga` on the board can tell which core is running.

### HDLCD

The register block occupies 0x20010400 to 0x200107ff on the lightweight bridge.
Its offsets follow `drivers/gpu/drm/arm/hdlcd_regs.h` in Linux. COMMAND bit 0
starts and stops the raster. A stop drains outstanding reads, including a request
held off by the memory controller. The next start begins in vertical blanking.

Base 0.13 adds one internal Altera PIO output at 0x20010120 to 0x2001012f.
The data register reads back the requested selection. Linux's `gpio-mux-clock`
chooses between two outputs of the HDMI PLL. A zero selects 148.5 MHz
(the reset value) and a one selects 74.25 MHz. See the
[mode list and rate limits](../plan/hdlcd.md#stage-4-two-pixel-clocks).

Base 0.14 uses the bidirectional PIO variant so that Linux can read
back the direction at offset 4. The internal signal defaults low until
Linux sets the direction to output. On 0.13 the output-only variant
returned zero at offset 4. Reading GPIO debugfs made Linux cache the
line as an input and refuse subsequent clock selections.

The PLL stays locked during a change. The 100 MHz sequencer in
[`hdmi_clock.sv`](src/hdmi_clock.sv) waits for the old gate to close before
requesting the new one. Each request passes through two synchroniser stages
and reaches its gate on a falling edge. The gate state returns through two
more stages. The sequencer finishes each handshake even if the PIO changes
again. Only when the selected gate is open and the PLL locked does
`pix_ready` let the reader's five-stage reset synchroniser start. The same
clock drives the reader and the transmitter pin.

The rising edge of COMMAND bit 0 takes the eight timing fields and the two sync
polarities.
The register block converts the lengths less one to 16-bit coordinates. It holds
them steady until stop so they can cross to the pixel clock during reset. Vertical
sync changes on the leading edge of horizontal sync. The reader requests the next
frame at the start of vertical blanking, even with a one-line front porch.

The kernel writes the pitch in bytes to both LINE_LENGTH and LINE_PITCH, the
height less one to LINE_COUNT, then FB_BASE. Writing FB_BASE commits all four
values together. During vertical blanking the reader drains the old requests,
takes the committed values and raises vblank. It checks the visible row width
against the line length and pitch, the line count against the height, and the
whole picture against the DMA pool before making a request. A bad plane gives
a black frame and a bus error. The interrupt bits are DMA end, bus error, vblank
and underrun, low bit first. New events take precedence over a simultaneous
write of one to clear. Enabling vblank discards a stale masked edge.

Use XRGB8888. The other format and colour registers retain their values for
readback. Each row starts at the buffer address plus the row number times pitch.
Only the 32-byte words intersecting the visible row are fetched. The reader
splits bursts at 16-word boundaries, joins adjacent beats at the row's byte
offset and discards unused lanes at the right edge. A pitch that changes the
offset on each row works too. The kernel needs the
[HDLCD fixes](../kernel/README.md#source).

### Reusing the display controller

Two SystemVerilog modules implement the core of the display controller. They use no
vendor primitives. The DE25-Nano supplies the memory controller, clocks,
interrupt routing, pin timing and HDMI transmitter.

- [`video_scanout`](src/video_scanout.sv) can be driven directly. Supply
  the plane and timing signals described above. Each timing bus holds four
  16-bit coordinates, most significant first, in the order total, sync end,
  sync start and active length. Keep timing and polarity stable while enabled.
  The outputs are RGB888, data enable, HS and VS.
- [`hdlcd_regs`](src/hdlcd_regs.sv) supplies those signals for the Linux
  HDLCD driver. Its 32-bit register port accepts one read or write per clock,
  with a 10-bit byte address, four write strobes and a one-cycle read response.
  It shares the reader's clock and accepts the four event bits for interrupts.

Set `DMA_BASE` and `DMA_BYTES` to the permitted byte range. The default
covers the whole 32-bit address space. Both ends must be aligned to 32 bytes.
Each `req_valid && req_ready` requests `req_beats` consecutive 256-bit words
at byte address `req_word << 5`. Hold off a request by lowering `req_ready`.
Return one beat per `rsp_valid` cycle, in request order, starting no earlier
than the following clock. The reader reserves FIFO space before issuing each
burst. Set `rsp_error` on a failed beat to substitute zeros and signal a bus
error. Even a failed burst must return all its beats.

Choose a power of two from 1 through 16 for `BURST`. The FIFO has
`2**AW` words and needs room for a burst plus two spare words. Verify that
the port can keep up with the requested mode under load. Assert `pix_ready`
when the pixel clock is stable. Reset the reader and memory interconnect
together so no old responses can arrive after reset. Adapt the clock crossing
constraints in [the top-level patch](top-level.patch) to the new hierarchy.
Keep the first synchroniser stages separate from the pixel-side timing paths.

The DE25-Nano uses [`hdlcd_axi`](axi/hdlcd_axi.sv) and
[`axi_lite_regs`](axi/axi_lite_regs.sv) with these two modules. Together
they expose a 32-bit AXI4-Lite register port and a 256-bit read-only AXI4
port. Supply local register addresses and a single AXI ID for reads.
The controller issues incrementing bursts with byte addresses and keeps
RREADY high. It counts beats on issue, so RLAST and RID can be left open.
A nonzero RRESP signals an error. The existing lightweight peripheral bus
feeds the register bridge. The framebuffer path uses AXI4 throughout.

### The video block when the memory is busy

At 1080p60 the reader fetches about 500 MB/s from LPDDR4B, the FPGA's
own 1 GiB chip. Linux maps it through the first window of the full
HPS-to-FPGA bridge. [`hdmi_scanout`](src/hdmi_scanout.sv) defines the
pool for both the overlay and the controller. After the controller
checks the frame, the board takes the low 30 bits of the DMA byte address
as an offset into the chip.

`tcl/lpddr4b.tcl` reproduces the settings of Terasic's revision B demonstration
`RTL_LPDDR4_AXI4_Test`, upgraded to Quartus 26.3. The instance for chip B in
`EMIF_Qsys.qsys` uses the file named `EMIF_Qsys_emif_ddr4a_0.ip`. The data pins are
wired in a different order on each chip. The EMIF calibrates from its own reference
clock. Calibration can take several seconds. The AXI bridges and arbiter
start with the CPU. Resetting just the shared pipeline can drop requests
because it can assert ready during reset. Until the controller is ready,
the ID queues stall both address channels, the top level holds off write
data and the display stays in reset. A reset bridge synchronizes release
to the 100 MHz system clock.

Platform Designer widens the CPU path from 128 to 256 bits and arbitrates
with four shares for video and one for the CPU. Bursts are limited to
16 beats. The shared AXI4 bridge needs nine ID bits, eight from the CPU
and one for the source. The memory controller accepts seven. The top level
uses [two ID queues](axi/axi_id_queue.sv) to send every request to memory
on ID zero. This keeps replies in order, including reads of different
lengths. Separate queues hold up to 16 read IDs and 16 write IDs. A read ID
stays at the head until the last beat transfers. A write ID retires when
the write response transfers. AXI data and response codes pass through.
Use this path for ordinary framebuffer memory with no exclusive accesses.

Cores 0.8 through 0.11 used a shared Avalon bridge to enforce ordering.
Core 0.12 replaces that bridge and the video address span extender.

The reader buffers 4096 words (220 microseconds of video) in a FIFO. When the FIFO runs
empty, the words that are missing are shown black, 8 pixels each, and thrown away
when they arrive. The picture goes on
at the right place as soon as the memory has caught up, in the same frame. (Up to base 0.6
the rest of the frame was black.)

Through base 0.7 the video block read from system RAM. It ran empty while the CPU moved
a great deal of memory. On one board it ran empty in 14 of 1810 frames while `sort -S 400M`
sorted 30 million numbers,
and in 181 of 1217 with three processes copying 48 MB blocks without pause; in none while
compressing on four cores, writing to the card, reading files, or scrolling the console. In
every case the memory port kept answering (no gap between words longer than 35
microseconds): it was served too slowly, not held up, so a deeper FIFO would not cure it.
Giving the video block's reads more priority was tried and did not help. Every port into
memory has a QoS generator in the SoC's memory interconnect (HPS manual 814346, 13.4.4), and
the FPGA-to-SDRAM bridge's (`tbu2noc_I_main_QosGenerator_*` at 0x18001388, which answers only
secure accesses) comes out of reset as a regulator: its reads have urgency 2 only while it
moves less than a threshold, and 0 above it. With that generator set to fixed mode, at read
urgency 2 and at 3 (written through BL31 from the boot script and read back, 12 December
2026), the sort still starved 97 and 77 of about 5700 frames, against 112 as it comes out of
reset, and three copying processes as many as before. Not tried: lowering the urgency of the
CPU's own ports. If such a setting is ever wanted, the place for it is the SPL's device tree
(`intel,socfpga-secreg` nodes), which is in the flash.

With the frame buffer in LPDDR4B, a board test on 13 December 2026 compared the
HDMI output with the expected pixels using `tools/hdmi-capture-test.py` and an MS2109.
It samples about five of the 60 frames per second.

| Test | Result |
|---|---|
| Ten frames per test picture at the usual −0.8 ns clock delay | All 41,472,000 pixels matched |
| Sweep of all eight delays, five frames per picture | Errors at +0.8 and +1.2 ns. The other six settings passed |
| `soak 90 --load`, three processes copying 48 MiB each while another read and rewrote the frame buffer about three times a second | All 453 captured frames matched |
| `seq 30000000 \| LC_ALL=C sort -S 400M > /dev/null` while displaying the grey test picture | All 155 frames captured in 30.8 seconds matched |

### The applied design, kept in its own repository

The result of `apply.sh` is the complete design. A copy of it is kept in a copy of Altera's
repository, on a branch that starts at Altera's tag:

`https://github.com/jclark/agilex5-ed-hps-baseline`, branch `de25-nano-debian/26.1.1`

Each release of this repository adds one commit to the branch, whose contents are exactly
what `apply.sh` leaves when run on Altera's tag; the commit before it is the previous
release's design. The branch is never edited by hand, and each commit message names the
commit of this repository that made it. It is there so that the design can be built without
the apply step, so that it survives Altera's repository changing, and so that there is a
known good state to go back to when a newer Altera tag does not take the changes. A newer
tag gets a new branch.

To build from that repository instead of applying the changes yourself:

```
DESIGN_REPO=https://github.com/jclark/agilex5-ed-hps-baseline DESIGN_REF=de25-nano-debian/26.1.1 fpga/build.sh
```

To add a release's design to the branch, in a clone of that repository: run `apply.sh` on
a clean checkout of Altera's tag, and commit the result with the branch's last commit as
its parent. With a worktree, so that the branch's own checkout is left alone:

```
git worktree add --detach ../applied <Altera's tag>
cd ../applied/terasic-de25-nano-devkit/baseline-a55
<this repository>/fpga/q <this repository>/fpga/apply.sh .
cd ../..
git add -A
git commit-tree $(git write-tree) -p de25-nano-debian/26.1.1 -F <file with the message>
```

That prints the new commit; `git merge --ff-only <commit>` on the branch takes it. For a new
Altera tag, start a new branch at that tag instead and commit there in the ordinary way.

The result is the design this repository builds: compare its files with those of
`work/fpga/base` after a build, or build from it, before publishing it.

## Commands

```
fpga/build.sh
```

It clones Altera's tag into `work/fpga/base`, runs `apply.sh` on it, which ends by checking
the SoC settings (a design that fails the check is not compiled, however often the build is
run again), compiles with Altera's own `make build` (which also generates the Platform
Designer output and builds the self-test firmware), builds the overlay, and splits the
compiled design into the HPS image, with the SPL from Task B, and the core image. The
compile takes about ten minutes and stops with an error if timing is not met.

After changing a source, delete `work/fpga/base` and run it again: Altera's Makefile does
not notice changed sources.

Check the result:

- `out/fpga/base/fpga.rbf` is about 1.9 MB, `hps.rpd` about 2.5 MB, `hps.jic` about 16.8 MB.
- The compile's log ends its timing analysis with `Timing requirements were met`.
- On the board (stage 2, with the base core selected): U-Boot prints
  `FPGA reconfiguration OK!`; Linux has `/dev/ttyS1`, an HDLCD device in `/sys/class/drm`,
  and the fan slows from its loud power-on speed.

### eth0's PTP clock controller: simulation and formal checks

```
fpga/sim/run-ptp-refclk.sh
fpga/formal/run.sh
```

The simulation (Verilator 5, about three minutes, no Quartus and no board) runs eleven cases
at the parameters the design is built with: nothing asked; a good 10 MHz, then lost; no signal
and 1% low (both end on the board clock); a pin the PLL does not lock on (the board clock);
nothing locking at all (FAILED); writes to SEL that must be ignored; a reset while locking; a
lock that drops once while settling; the board clock asked for, locking and not. A good run
ends with `RESULT: 0 errors`. The formal checks (OSS CAD Suite: `sby`, `yosys` with the slang
plugin, `bitwuzla`; a few seconds) prove with small parameters, for every input sequence, that
the mux changes only while the PLL has been held in reset, at most twice, that the input
changes to the PLL only after a lasting lock and, for a pin, two good counts, that a pin that
fails is never used, that the request is taken once, that a lost lock stays reported, and, by
bounded checks, that a request always ends; they end with `formal: all passed` and every cover
statement reached. Change the controller only with both passing.

### The video block's simulation

```
fpga/sim/run.sh
fpga/sim/run-modes.sh +seed=37 +frames=2
fpga/axi/run.sh +seed=37
tools/hdlcd-driver/run.sh    # after the kernel build
```

Icarus Verilog runs locally if installed, otherwise in a small container. It checks
register reads, byte writes, masking and acknowledgement. It changes the buffer address
partway through a line and checks that the switch waits for the next frame. It checks the
raster against CEA-861, the position of every pixel, and the memory requests, with options for
a slow, stalled or bursty memory (see the top of `sim/tb_hdmi_scanout.sv`). A good run ends
with `RESULT: raster errors 0, memory errors 0, wrong pixels 0, ...`. Change the video block
only with this passing first.

The second command uses Verilator 5. In one run it programs 16 timings,
including 1080p at 24, 25, 30, 48, 50 and 60 Hz, 720p at 25, 30, 50, 60,
100 and 120 Hz, 1280×960 at 85 Hz and three custom modes. It checks pulse
widths at the mux output, changes in both directions, an immediate start
after selection, and loss and recovery of PLL lock. It checks all four sync polarity combinations,
every output pixel and every burst under random stalls, switching to a padded
buffer whose final visible byte ends the pool. It also checks invalid planes
and a stop and restart with a stalled request and delayed responses.
Add `+edges` for widths from 1 through 64, a 4095-line frame and widths
of 511, 512 and 513 pixels.

The third command uses Verilator to test the AXI ports without
board sources. With Icarus installed, it also runs the same checks in four-state
simulation. It separates write addresses and data, stalls responses and
checks a padded frame ending at the top of the 32-bit address space. It
also rejects a frame one byte too long and injects a read error.

The [driver test](../tools/hdlcd-driver/run.sh) compiles selected Linux
HDLCD callbacks on the host and connects their register accesses to
the portable AXI controller in Verilator. It needs Python 3, host C and
C++ compilers, make, Verilator 5, `work/linux` and `out/kernel/config`.
Set `LINUX_SRC` and `KCONFIG` to use a different checkout and configuration.
The test checks the register sequence, interrupts, DMA reads and every
pixel clock for all four sync polarities at both requested rates. It runs
Linux's HDLCD mode validation and mux rate comparison with two modelled
fixed parents. Its clock stub records the request. The board trial checks
actual clock changes. Traces go in `work/sim/hdlcd-driver/`.

The last run delays the plane update after the driver arms a flip. It
checks that the driver reports vblank to DRM before writing FB_BASE and
the controller displays the old buffer for another frame. The test stands
in for DRM's event queue. See the [protocol verification note](../plan/hdlcd-lean.md)
for the implications for buffer reuse.

After Quartus generates the design, check the PIO's reset and both
registers with Icarus Verilog. From the repository root run

```
pio=work/fpga/base/agilex5-ed-hps-baseline/terasic-de25-nano-devkit/baseline-a55/ip/fabric_subsys/hdmi_select
mkdir -p work/sim
iverilog -g2012 -s tb_hdmi_pio -o work/sim/hdmi-pio tools/hdlcd-driver/pio.sv "$pio"/synth/*.v "$pio"/altera*/synth/*.v
vvp work/sim/hdmi-pio
```

Run `fpga/cosim/run.sh` with the
applied design directory as its optional first argument. It defaults to
the base build. Python 3 and Verilator 5 exercise the generated AXI
bridges, arbiter, reset circuitry and both ID queues with simulated CPU,
display and memory endpoints. The test writes before calibration finishes,
varies all eight CPU ID bits and overlaps stalled CPU reads with video
bursts of different lengths. To change the stalls, pass
`+verilator+seed+37` after the directory.

### The video block's formal checks

```
fpga/formal/run.sh          # seconds
fpga/formal/run.sh all      # also the long ones, side by side
```

The pixel clock proof uses ABC PDR to check that the gates are mutually
exclusive, every output edge comes from an input edge, and a ready clock
matches the acknowledged request. Bitwuzla reaches both rates and a return
to the fast clock after loss of lock.

SymbiYosys uses the same tools as for eth0's clock controller. The AXI-Lite
proof tracks each address, payload and response through stalls, simultaneous
reads and writes, and reset. Its cover checks exercise both write orders,
contention, stalled responses and recovery from reset. The AXI ID queue
proof compares the circular queue with an independent shift register.
It covers simultaneous push and pop, stalls, wraparound, full and reset
with requests pending.

`reader` uses 1080p with any starting address. `stride` uses two rows with arbitrary width
and pitch. Both prove that bursts stay within their rows and the DMA pool,
split at the right boundary, advance to the next row and stay put during a
stall. The memory can reset at any time and the pixel side can report any
FIFO position or request a restart. `memcover` and `stridecover` exercise an
invalid plane, an unaligned buffer, stalls and reset during a request.

What the video block does when the memory is
late (a word not there in time is shown black and thrown away when it arrives, and the
picture goes on at the right place) is checked with a small raster and a small FIFO:

- The pixel side alone, cut off from the memory side so that the FIFO looks empty or not and
  a restart comes or not whenever the solver likes, and with the pixel PLL free to lose lock:
  proved for every input sequence (`prove`) that the raster never stops and does not depend
  on the memory, that a pixel not taken from the FIFO is black, that the words taken, the
  words still to be thrown away and the word being shown always add up to the words whose
  turn has come, and so that a word shown is the word of that place. `pixcover` reaches a
  word shown after another was late in the same frame, two late at once, a late word thrown
  away, and a frame's last word with none late.
- The whole block with a memory that gives every pixel its own number, holds requests off
  and answers as late as the solver likes: every pixel that comes out is black or the right
  one, and the memory port keeps its rules. On one clock for both sides for 420 clocks, about
  three frames (`same`, 15 minutes); on two unrelated clocks through the first frame (`bmc`,
  and `relock` with the pixel PLL losing lock at any time). `good`: with a memory that keeps
  up, no pixel of a started frame is black. `cover` and `samecover` reach a whole frame,
  running out and going on in the same frame, and (`samecover`) a whole frame after one that
  ran out.

`run.sh` runs the reader and pixel proofs and their cover tasks. `run.sh all` adds the whole-block
checks. For the previous reader, side by side on one machine
they took between four minutes and three hours. The whole-block checks assume no memory reset in mid-run.
A cover task that does not reach all its statements is a failure: the first versions of the
two-clock checks passed with clocks that never ran. Change the video block only with
`run.sh` and the simulation passing, and `run.sh all` before a release.

### HDMI pin timing

The HDMI transmitter (ADV7513) samples the pixel data on a clock from the FPGA. The overlay
sets `adi,clock-delay` to −800 ps, measured on one board. Check the HDMI timing
after a new fit.

```
cd work/fpga/base/agilex5-ed-hps-baseline/terasic-de25-nano-devkit/baseline-a55
../../../../../../fpga/q quartus_sta -t io.tcl        # writes io_setup*.rpt, io_hold*.rpt
```

Check setup and hold for all 27 video pins at each rate and operating
condition in `io_*.rpt`. The report names include the rate in kHz.
The clock and its enable take different routes to each AND gate.
Three logic cells delay the enable so the falling clock edge gets
there first. Their delay varies with placement and routing.
`build.sh` runs `io.tcl` after each fit. Look for `HDMI gate` in the log.
The check compares the two arrivals at the gate, before their shared
route to the pin. For either transition of the enable, it requires at
least 100 ps after the falling edge and 100 ps before the next rising
edge at every operating condition. A missing path or a smaller margin
stops the build.

Use `tools/hdmi-capture-test.py BOARD check` for a packed 1080p framebuffer.
Add `--size 1280x720` for a packed 720p framebuffer. The I2C delay sweep is
for older cores only. The driver owns the transmitter on HDLCD cores.

### The overlay alone

```
fpga/overlay/build.sh
```

It needs only `dtc`. It fills the frame buffer's address and size into the template from
`src/hdmi_scanout.sv`, adds the core's name, and compiles it. The overlay refers to the
kernel's device tree by label (`&uart0`, `&gmac0`, `&i2c0`, `&i2c2`, `&i2c3`, `&soc`,
`&intc`), which is why Task K builds that tree with symbols.

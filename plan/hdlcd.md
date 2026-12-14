# Planned: the frame buffer in the FPGA's own memory, then HDMI through the kernel's HDLCD driver

Not done. Two stages, each of which leaves a board that works. The first, the frame buffer
in the FPGA's own memory with the simple frame buffer kept, is about a week of work and by
itself ends the display running out of data. The second, HDLCD, is for monitor detection and
changing buffers without tearing, and is a separate decision.

The alternative to both is to keep the frame buffer in the SoC's memory, for which
[rgb888.md](rgb888.md) is the one improvement on offer. This plan does not build on RGB888.

## What to change

- Stage one: keep the frame buffer in the FPGA's own memory, the board's second LPDDR4, not
  in the SoC's. The video block reads it there. Linux reaches it through the full
  HPS-to-FPGA bridge, as a range of addresses, and goes on using it as a `simple-framebuffer`.
- Stage two: give the video block the registers and the interrupt of Arm's HDLCD display
  controller, so that Linux drives it with its stock `hdlcd` driver, and drives the HDMI
  transmitter with its stock `adv7511` driver, in place of a fixed 1080p60 scan-out and a
  set-up script (`de25-hdmi-init`). The same range of addresses becomes HDLCD's memory region.

## Why

- A real display driver (DRM/KMS): the monitor's EDID is read, the output goes on only when
  a monitor is there, and a program can change buffers without tearing.
- The display can no longer be starved. Today the video block reads the whole picture from
  the SoC's memory 60 times a second and runs out of data while the CPU is moving a great
  deal of memory (`fpga/README.md`, "The video block when the memory is busy"). In a memory
  of its own, behind logic that puts the display first, nothing competes with it. What Linux
  does to that memory is write the pixels that change, and a write that waits a few
  milliseconds shows nothing.
- With HDLCD in the SoC's memory the starvation would be back in full: each program chooses
  its pixel format, most choose 32 bits, and the saving of [rgb888.md](rgb888.md) could not
  be counted on. In the FPGA's memory the format does not matter.
- The display's buffers stop coming out of the board's 1 GB of system RAM: the 8 MB reserved
  today goes, and the several buffers that changing without tearing needs come from a chip
  that is otherwise idle.
- The I2C set-up script and its systemd unit go away.

## What is known

The board's memory (Terasic's user manual, 3.7.4):

- Two LPDDR4 chips, each 1 GB with a 32-bit data bus, each with its own 166.666 MHz reference
  clock pin. LPDDR4A is on the pins where the SoC's memory interface goes: it is Linux's
  memory. LPDDR4B is the FPGA's and unused here.
- It is used through Altera's memory interface IP (EMIF), which does the LPDDR4 protocol,
  timing and calibration and gives the design an AXI4 port.
- Terasic's resource package for the board (revision B) has a demonstration to start from,
  `Demonstration/FPGA/RTL_LPDDR4_AXI4_Test`: a Quartus project for this device with both
  chips, each behind that IP. In it:
  - `EMIF_Qsys.qsys` and `ip/EMIF_Qsys/`, the IP's settings for each chip. The project is
    from Quartus 25.1, so the IP files go through Quartus's IP upgrade for 26.3.
  - Each IP's port to the design is AXI4 with 256-bit data and a 32-bit address: the width
    of the port on the SoC's memory that the video block reads today.
  - `golden_top.qsf` has the pins and I/O standards of LPDDR4B, and `golden_top.v` the
    connections.
  - `axil_driver_calibration.sv`, Altera's, 244 lines: it reads the IP's status over its
    AXI4-Lite control port at start-up. Used as it is.
  - The rest of the project's own logic (`axi4_master.v`) is a test pattern generator, not
    needed.

The way from Linux to it:

- The full HPS-to-FPGA bridge is switched on in the SoC settings, 128 bits wide, and has
  nothing on it since Altera's example memory was taken out. Its first window is 1 GB at
  `0x4000_0000` (HPS manual 814346, the address map): the size of the chip, and below 4 GB.
- `simple-framebuffer` maps the range it is given as a plain range of addresses,
  write-combined (`ioremap_wc` in `drivers/video/fbdev/simplefb.c`), so it can be pointed at
  the bridge's window as well as at reserved RAM. That is stage one's Linux side: the
  overlay's node with another address, and no reserved memory.
- HDLCD takes an optional `memory-region` (its binding: "memory to be used for the
  framebuffer"), and allocates its buffers there. The kernel maps such a region, a
  `shared-dma-pool` with `no-map`, as a plain range of addresses, write-combined, not as
  RAM (`kernel/dma/coherent.c`), which is what memory behind a bridge needs; the option is on
  in our kernel (`CONFIG_DMA_DECLARE_COHERENT`). HDLCD accepts only addresses below 4 GB.
- Programs then draw straight into the display's memory through the bridge. The text
  console only writes: in our kernel it scrolls by drawing the text again, not by copying the
  screen (`CONFIG_FRAMEBUFFER_CONSOLE_LEGACY_ACCELERATION` is off).

The kernel side, in the tree this repository builds (7.4-rc6):

- Stock HDLCD cannot be used with a bridge like the ADV7511: it waits for a component
  (`component_master_add_with_match`) that the transmitter's driver never provides. Two
  commits in drm-misc-next fix it and apply to our kernel branch, one on the other:
  `2c8d0bf4de73`, "drm/arm/hdlcd: Attach the output bridge directly" (Marek Szyprowski,
  20 October 2026; it has a `Fixes:` tag), and `e388eae138aa`, a fix to its probe error path.
- The configuration already has `DRM_HDLCD=m`, `DRM_I2C_ADV7511=m` and `DRM_PANEL_BRIDGE=y`.
  Built in (`=y`), the console comes up sooner. `CONFIG_FB_SIMPLE=y` leaves the fragment.
- The driver offers six pixel formats, always (`hdlcd_crtc.c`): `RGB565`, `XRGB1555`,
  `RGB888`, `XRGB8888`, `XBGR8888`, `XRGB2101010`. It tells the hardware the bytes a pixel and
  where each colour is. The console's default is 32 bits. So 4 bytes a pixel with the
  colours picked by the registers comes first (that gives `XBGR8888` too); the others either
  get built later or show wrong colours if a program picks them.
- The registers the driver uses (`hdlcd_regs.h`):

  | Offset | Register | What the driver needs |
  |---|---|---|
  | 0x000 | VERSION | `0x1CDC` in the top 16 bits, or the driver gives up |
  | 0x010 to 0x01c | INT_RAWSTAT, INT_CLEAR, INT_MASK, INT_STATUS | bits: 0 end of frame's data, 1 bus error, 2 vertical sync, 3 underrun; cleared by writing 1 |
  | 0x100 to 0x10c | FB_BASE, LINE_LENGTH, LINE_COUNT, LINE_PITCH | a 32-bit address, bytes a line, lines less 1, bytes from one line to the next |
  | 0x110 | BUS_OPTIONS | may be taken and ignored |
  | 0x200 to 0x21c | the vertical and horizontal sync, back porch, data and front porch | each less 1 |
  | 0x220 | POLARITIES | of the syncs, data enable, data and clock |
  | 0x230 | COMMAND | bit 0 starts the raster |
  | 0x240 to 0x24c | PIXEL_FORMAT, RED_SELECT, GREEN_SELECT, BLUE_SELECT | bytes a pixel; each colour's position and width |

- Changing buffers without tearing: the driver writes FB_BASE at any time and tells the
  program on the next vertical sync interrupt. The logic takes the four frame buffer
  registers once a frame and raises the interrupt at that moment; the end-of-frame restart
  the video block already has is the place.
- The transmitter (ADV7513) takes pixel clocks up to 165 MHz, and the kernel's driver holds
  it to that: 1080p60 (148.5 MHz) is in practice the largest mode. It becomes a node on I2C0
  in the overlay, with the measured `adi,clock-delay = <(-800)>` and the input settings the
  script uses. Without its interrupt pin the kernel asks every 10 s or so whether a monitor
  is there.

## What the FPGA has to do

Stage one:

- The memory interface for LPDDR4B, from Terasic's demonstration, with its calibration block.
- Two masters on its AXI4 port: the video block's reads, and the HPS-to-FPGA bridge, which
  carries Linux's reads and writes. Platform Designer makes the interconnect between them,
  with the adapters (the video block's port is Avalon, 256 bits; the bridge is 128 bits) and
  the arbiter; the display must never wait long behind the bridge.
- The video block as it is, reading from the chip at a fixed place in place of the SoC's
  memory at `FB_BASE`. Its frame buffer's address and size stay written in one place.
- The SoC settings stay as they are: the bridge is already in `hps-settings.txt`. The HPS IO
  hash of the first compile has to be the one in the flash.

Stage two, on top:

- A reader that follows HDLCD: the address in FB_BASE, less the bridge window's base, is a
  place in the chip; each line starts at its own address (base plus line times pitch), which
  need not be a multiple of a word. This is the large piece of logic of stage two.
- The register block behind the lightweight bridge, 0x250 bytes, clear of EMAC0's PTP clock
  controller at 0x20010100.
- One interrupt line from the FPGA to the SoC. Those 32 lines are part of what a derived
  design may use, so keeping one for the base changes that interface.
- What the video block does when it runs out of data stays (late words black, the picture
  going on in the same frame), and is what raises HDLCD's underrun interrupt. With a memory
  of its own it should never happen.

## The pixel clock

The transmitter's limit makes 1080p60 the largest mode, and 1080p60 needs the 148.5 MHz the
design already makes. So the clock is a `fixed-clock` at 148.5 MHz, and that is the end state,
not a first step: HDLCD asks the clock for each mode's rate and refuses a mode whose clock
would be more than 0.1% off (`hdlcd_crtc.c`), so it accepts 1080p60 and 1080p50 and nothing
else, and a monitor is offered 1080p60 from its EDID.

Smaller modes need other clocks, and matter only for a monitor that cannot show 1080p60.
Mainline has no driver that sets an Agilex 5 PLL. If they are ever wanted, without writing
one: a few fixed rates behind `gpio-mux-clock`, several outputs of one PLL and a mux that
does not glitch, chosen through a GPIO. 148.5, 74.25 and 27 MHz come from one PLL, which
gives 1080p, 720p and 480p/576p. The VESA rates (65, 40, 25.175 MHz) do not, and a second
PLL is hard to place (`fpga/README.md` on PLL sites).

## What it takes, in steps

Stage one, the frame buffer in the FPGA's memory:

1. The memory alone: the memory interface for LPDDR4B in the base design, with the
   HPS-to-FPGA bridge on it and the display left as it is. From Linux, write the whole
   gigabyte through the bridge at `0x4000_0000` and read it back, and measure how fast the
   writes go. A console needs almost nothing; a full screen of 32-bit pixels 60 times a
   second is 500 MB a second, and this is where it shows whether the bridge carries that.
   This is the step whose length depends on how the memory comes up on a board.
2. The video block reads from it, and the overlay's `simple-framebuffer` node names the
   bridge's window; the 8 MB reserved in the SoC's memory goes. Check on a board with
   `tools/hdmi-capture-test.py`: `check`, `sweep`, and `soak --load`, and under the loads
   that starve the display today (`fpga/README.md`, "The video block when the memory is
   busy"): no frame may run out, and user LED 2 must stay as it is when healthy. **This
   already ends the display running out of data. Stop here and use it for a while.**

Stage two, HDLCD:

3. The kernel alone: the two commits on the kernel branch, `DRM_HDLCD` and the ADV7511
   driver built in, a build. No change on a board.
4. The registers beside the scan-out: the register block and the interrupt, with the timing
   still fixed at 1080p60 but FB_BASE, COMMAND and the vertical sync interrupt real. The
   overlay gets the `arm,hdlcd` node with its memory region at the bridge's window, a fixed
   148.5 MHz clock, and the transmitter's node, in place of the `simple-framebuffer`. That
   gives DRM, EDID, monitor detection and changing buffers without tearing at 1080p, and
   removes the script. **Stop here and try it on a board.**
5. Timing from the registers and the reader a line at a time: the timing registers, the
   polarities, pitch and alignment, so that the block does what the driver's registers say
   and not only what 1080p60 happens to need.
6. If wanted: the transmitter's interrupt pin; the other pixel formats; smaller modes
   through a clock mux (above).

Rough sizes, as work for a person: step 1 a few days, step 2 a day or two, step 3 half a
day, step 4 about a week, step 5 one to two weeks, and a few days for the documents, tools
and tests. Each FPGA build takes about 15 minutes, the long formal checks three hours, and
every test on a board is an install and a restart.

## What else it touches

- Timing has to close at 148.5 MHz with the raster's counters set by registers in place of
  constants.
- A change of clock resets the pixel side. The video block's reset on a lost lock covers it;
  the simulation and the formal checks (`fpga/formal/hdmi_scanout.sby`) have to be redone for
  the new reader.
- From stage two on, the picture no longer appears before the display driver has started:
  the simple frame buffer is there from the first moment of the kernel.
- `tools/hdmi-test.py`, `tools/hdmi-capture-test.py` and the clock delay sweep use `/dev/fb0`
  and the script's I2C register. In stage one nothing changes for them. In stage two
  `/dev/fb0` stays, through DRM's fbdev emulation; the sweep needs another way to the delay.
- The base design has no counters or other measuring aids, and gets none: what is measured
  is measured from outside, with the capture tool, or with a test core kept off `main`.
- `AGENTS.md`, `how-it-works.md`, the overlay's template and build, and the QEMU checks all
  describe the fixed frame buffer.

## Sources

- drm-misc-next, commit 2c8d0bf4de73:
  `https://gitlab.freedesktop.org/drm/misc/kernel/-/commit/2c8d0bf4de7356bbb395d3cad435eefd8f693c93`
- `drivers/gpu/drm/arm/hdlcd_drv.c`, `hdlcd_crtc.c`, `hdlcd_regs.h`,
  `Documentation/devicetree/bindings/display/arm,hdlcd.yaml` and `kernel/dma/coherent.c` in
  the kernel tree
- Terasic's DE25-Nano user manual, 3.7.4, and its resource package's demonstrations
- Altera's Agilex 5 HPS manual, 814346, for the bridges' addresses

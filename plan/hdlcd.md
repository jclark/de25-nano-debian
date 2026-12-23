# The frame buffer in the FPGA's own memory, then HDMI through the kernel's HDLCD driver

Stage one combines steps 1 and 2 in one core. Linux and the 1080p60 reader share
LPDDR4B through the full bridge and the memory controller. The board tests are described
in [the FPGA notes](../fpga/README.md#the-video-block-when-the-memory-is-busy).
The first HDLCD implementation covers steps 3 and 4. The fixed 1080p60 core passed
its [board test](#fixed-1080p60-board-test). Base 0.10 implements step 5
and passed the [programmable timing board test](#programmable-timing-board-test)
at 148.5 MHz. Programmable pixel clocks come last.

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
- Through base 0.7 the video block read the picture from the SoC's memory 60 times a
  second. Heavy CPU traffic could starve it. In stage one ordinary Linux memory traffic
  stays on LPDDR4A. Only accesses through the full bridge compete with scan-out on
  LPDDR4B, where the arbiter gives video priority.
- With HDLCD in the SoC's memory the starvation would be back in full: each program chooses
  its pixel format, most choose 32 bits, and the saving of [rgb888.md](rgb888.md) could not
  be counted on. In the FPGA's memory the format does not matter.
- Stage one frees the 8 MiB previously reserved in system RAM. Stage two can allocate
  multiple display buffers in LPDDR4B for page flipping.
- Only older cores with a simple frame buffer run the I2C set-up unit.

## What is known

The board's memory (Terasic's user manual, 3.7.4):

- Two LPDDR4 chips, each 1 GB with a 32-bit data bus, each with its own 166.666 MHz reference
  clock pin. LPDDR4A is on the pins where the SoC's memory interface goes: it is Linux's
  memory. LPDDR4B is the FPGA's and was unused through base 0.7.
- It is used through Altera's memory interface IP (EMIF), which does the LPDDR4 protocol,
  timing and calibration and gives the design an AXI4 port.
- Terasic's resource package for the board (revision B) has a demonstration to start from,
  `Demonstration/FPGA/RTL_LPDDR4_AXI4_Test`: a Quartus project for this device with both
  chips, each behind that IP. In it:
  - `EMIF_Qsys.qsys` and `ip/EMIF_Qsys/`, the IP's settings for each chip. The project is
    from Quartus 25.1, so the IP files go through Quartus's IP upgrade for 26.3.
  - The memory port uses 256-bit AXI4 data. The generated controller for LPDDR4B
    takes a 30-bit byte address.
  - `golden_top.qsf` has the pins and I/O standards of LPDDR4B, and `golden_top.v` the
    connections.
  - `axil_driver_calibration.sv`, Altera's, 244 lines: it reads the IP's status over its
    AXI4-Lite control port at start-up for the demonstration's LEDs. The base uses
    the controller's ready signal to release the video reader after calibration.
  - The rest of the project's own logic (`axi4_master.v`) is a test pattern generator, not
    needed.

The way from Linux to it:

- The full HPS-to-FPGA bridge is 128 bits wide and was already enabled in the SoC
  settings. Its first window is 1 GB at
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
- The fragment builds in DRM, HDLCD and the ADV7511 driver so the console can start before
  modules load. Keep `CONFIG_FB_SIMPLE=y` for older cores, including the fallback core.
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

- The logic takes the four frame buffer registers together once a frame
  and raises the interrupt at that moment. The driver can arm the event
  before it writes FB_BASE. See the [page-flip race and proposed proof](hdlcd-lean.md).
- The transmitter (ADV7513) takes pixel clocks up to 165 MHz, and the kernel's driver holds
  it to that: 1080p60 (148.5 MHz) is in practice the largest mode. It becomes a node on I2C0
  in the overlay, with the measured `adi,clock-delay = <(-800)>` and the input settings the
  script uses. Without its interrupt pin the kernel asks every 10 s or so whether a monitor
  is there.

## What the FPGA has to do

Stage one:

- The memory interface for LPDDR4B, from Terasic's demonstration, with its calibration block.
- The video reader (256-bit Avalon) and the HPS-to-FPGA bridge (128-bit AXI) share
  a 256-bit Avalon bridge. Platform Designer arbitrates before the bridge, giving the
  display priority. The memory controller sees one AXI read ID so the CPU and video
  bursts finish in order.
- The video block as it is, reading from the chip at a fixed place in place of the SoC's
  memory at `FB_BASE`. Its frame buffer's address and size stay written in one place.
- The SoC settings stay as they are: the bridge is already in `hps-settings.txt`. The HPS IO
  hash of the first compile has to be the one in the flash.

Stage two, on top:

- A reader that follows HDLCD: the address in FB_BASE, less the bridge window's base, is a
  place in the chip; each line starts at its own address (base plus line times pitch), which
  need not be a multiple of a word. This is the large piece of logic of stage two.
- The HDLCD registers occupy the first 0x250 bytes of a 1 KiB window at 0x20010400
  behind the lightweight bridge, clear of EMAC0's PTP clock controller at 0x20010100.
- HDLCD takes interrupt line 31 on every core. Derived designs can use lines 0 to 30.
- What the video block does when it runs out of data stays (late words black, the picture
  going on in the same frame), and is what raises HDLCD's underrun interrupt. With a memory
  of its own it should never happen.

## The pixel clock

The design supplies a `fixed-clock` at 148.5 MHz for 1080p60. The ADV7511 driver
detects the monitor and reads its EDID. Without a transmitter interrupt, DRM polls
for connection changes. HDLCD rejects a mode if the available clock differs from
the requested rate by more than 0.1% (`hdlcd_crtc.c`). DRM applies this check both
when filtering the monitor's modes and when a program requests a mode explicitly.

Several timings share 148.5 MHz, including 1080p60, 1080p50 and 720p120.
All pass the clock check. The step 4 hardware always generated 1080p60.
Step 5 uses the timing registers for the requested progressive mode. If none
of the monitor's modes pass validation, DRM has no mode to select automatically.
At the driver's tolerance the accepted requests are 148352 through 148648 kHz.
The actual pixel rate remains 148500 kHz.

Modes such as 720p60 need other clocks. One possibility is to generate several
outputs from one PLL and select between them using a glitch-free clock mux and
the kernel's `gpio-mux-clock` driver. Each instance selects between two inputs.
148.5, 74.25 and 27 MHz come from one PLL, which
gives 1080p, 720p and 480p/576p. The VESA rates (65, 40, 25.175 MHz) do not, and a second
PLL is hard to place (`fpga/README.md` on PLL sites).

## What it takes, in steps

Stage one, the frame buffer in the FPGA's memory:

1. Add the memory interface for LPDDR4B and connect the HPS-to-FPGA bridge.
   The original plan called for a separate memory-only core to measure write speed.
   With the display connected, use `/dev/fb0` to exercise the bridge. Rewriting a full
   screen of 32-bit pixels 60 times a second would take about 500 MB/s.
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
   skips the legacy set-up script. **Stop here and try it on a board.**
5. Keep the 148.5 MHz clock. Use the timing, polarity, pitch and alignment registers
   for the progressive modes the driver accepts at that clock. Test 1080p at 48,
   50 and 60 Hz, 720p at 100 and 120 Hz, and 1280×960 at 85 Hz. The driver can
   also accept custom timings. Bound the reads to the programmed picture.
6. Add programmable pixel clocks for modes such as 720p60. The transmitter's
   interrupt pin and additional pixel formats are separate options.

Rough sizes, as work for a person: step 1 a few days, step 2 a day or two, step 3 half a
day, step 4 about a week, step 5 one to two weeks, and a few days for the documents, tools
and tests. Each FPGA build takes about 15 minutes, the long formal checks three hours, and
every test on a board is an install and a restart.

## Fixed 1080p60 board test

On 13 December 2026 a one-time boot used the base 0.9 design and the kernel
with the two upstream fixes. The boot command line masked the older HDMI
set-up service and left the mode unspecified. Linux read the MS2109's EDID,
filtered out its preferred 720p60 and selected 1080p60. The console used
XRGB8888 in LPDDR4B. Closing the capture stream disabled the output. Opening
it again brought back 1080p60 automatically.

DRM reported 240 consecutive page flips at 59.9998 Hz with no missed frames.
At five samples a second the capture device saw the same buffer on each sample.
A second test switched buffers more slowly. The 30 samples included 16 dark
and 14 light frames, with no split frame. Ten captures of each test picture
matched all 41,472,000 pixels.

With `soak 90 --load`, three processes copied memory while another rewrote the
frame buffer four times a second. All 453 captured frames matched. The HDLCD
driver counted 14,060 completed frame reads across the tests, with zero
underruns and zero bus errors.

## Programmable timing simulation

`fpga/sim/run-modes.sh` switched between all six timings in step 5 plus three
custom timings in one simulation. The custom cases included a 133-pixel
row starting 31 bytes into a word, a zero horizontal front porch and a
4096-pixel row. Across the nine modes all four sync polarity combinations
passed. With seeds 37 and 842 the test compared two and three complete frames
per mode respectively. Every pixel, sync edge and burst matched, including
after a flip to a different pitch. The 1280×960 mode has a one-line vertical
front porch. The test follows the full blanking interval and counts vblanks
independently of the sync edges.

The clean Quartus 26.3 builds met timing with the same HPS settings.
Worst HDMI output slack across the four operating conditions was positive
on both designs.

| Design | ALMs | RAM blocks | DSP blocks | Setup | Hold |
|---|---:|---:|---:|---:|---:|
| Base | 6,230 | 64 | 1 | 0.268 ns | 0.007 ns |
| Example | 6,247 | 64 | 1 | 0.243 ns | 0.006 ns |

## Programmable timing board test

On 14 December 2026 a one-time boot of base 0.10 used the same kernel and
MS2109 as the fixed timing test. Linux selected 1080p60. DRM switched to
1080p50 and back to 1080p60. The horizontal total changed from 2200 to 2640
and back, with 1125 lines and a 148.5 MHz pixel clock throughout.

| Mode | Measured rate from DRM flip events | Consecutive flips | Missed frames |
|---|---:|---:|---:|
| 1080p60 | 60.0001 Hz | 240 | 0 |
| 1080p50 | 49.9997 Hz | 240 | 0 |
| 1080p60 | 59.9998 Hz | 240 | 0 |

The dark buffer used 7680 bytes per row. The light buffer added four
white padding bytes to each row, so the start of each successive row
advanced four bytes within a 32-byte memory word. Each run started with
slow flips so the capture device could see both pictures. Allowing one
second for the input to settle after each modeset, the luma of all 106
captured frames matched, including both pictures in all three runs.

Back at 1080p60, ten captures of each test picture matched all 41,472,000
pixels. With `soak 60 --load`, three processes copied memory while another
rewrote the frame buffer six times a second. All 302 captured frames matched.
Across the trial the driver counted 9,721 completed frame reads, zero
underruns and zero bus errors.

## Separating the display controller from the board

Base 0.11 keeps the register map, clocks and external interfaces of 0.10.
The [two reusable modules](../fpga/README.md#reusing-the-display-controller)
use full DMA addresses. Only the DE25-Nano adapter translates them into
LPDDR4B offsets. The optional AXI wrapper uses the same reader.

In a side-by-side simulation against 0.10, the memory requests, events,
pixels, syncs, data enable and underrun indication matched on every clock
across 77 timings. A separate run replaced 916 potentially conflicting
dual-clock RAM reads with a fixed error pattern. The same outputs matched.
With a deliberate 600 microsecond memory stall the reader displayed 136
black pixels and no misplaced pixels, as in 0.10.

The AXI simulation passed 100 Verilator seeds. Yosys synthesized the AXI
wrapper and both modules for Xilinx 7-series and Lattice ECP5. Registering
the FIFO read data inferred 28 RAMB36E1 or 56 DP16KD blocks respectively.
These are synthesis results. Each target still needs pin assignments,
clock constraints and a timing check after routing.

## AXI4 board test

On 14 December 2026 a one-time boot of base 0.12 used AXI4 throughout
the framebuffer path to LPDDR4B. The HPS image stayed at 0.3. The kernel,
MS2109 capture device and test pictures were the same as in the
[0.10 trial](#programmable-timing-board-test).

DRM reported 240 consecutive flips at each of 1080p60, 1080p50 and
1080p60 again, with no missed frames. The two buffers used pitches of
7680 and 7684 bytes. After one second to settle at each mode change,
all 106 captured frames matched, with both pictures seen in each mode.
This test does not rule out the [page-flip race](hdlcd-lean.md).

At 1080p60 all 41,472,000 test pixels matched. During `soak 60 --load`
three processes copied memory while another rewrote the framebuffer five
times a second. All 303 sampled frames matched. The driver counted 9,110
completed frame reads across the trial, zero underruns and zero bus errors.

## What else it touches

- Timing has to close at 148.5 MHz with the raster's counters set by registers in place of
  constants.
- A change of clock resets the pixel side. The video block's reset on a lost lock covers it;
  the simulation and the formal checks (`fpga/formal/hdmi_scanout.sby`) have to be redone for
  the new reader.
- From stage two on, the picture no longer appears before the display driver has started:
  the simple frame buffer is there from the first moment of the kernel.
- Both HDMI tools use `/dev/fb0` through DRM's fbdev emulation. Use the overlay's
  `adi,clock-delay` for HDLCD. The I2C delay sweep is for older cores only.
- The base design has no counters or other measuring aids, and gets none: what is measured
  is measured from outside, with the capture tool, or with a test core kept off `main`.

## Sources

- drm-misc-next, commit 2c8d0bf4de73:
  `https://gitlab.freedesktop.org/drm/misc/kernel/-/commit/2c8d0bf4de7356bbb395d3cad435eefd8f693c93`
- `drivers/gpu/drm/arm/hdlcd_drv.c`, `hdlcd_crtc.c`, `hdlcd_regs.h`,
  `Documentation/devicetree/bindings/display/arm,hdlcd.yaml` and `kernel/dma/coherent.c` in
  the kernel tree
- Terasic's DE25-Nano user manual, 3.7.4, and its resource package's demonstrations
- Altera's Agilex 5 HPS manual, 814346, for the bridges' addresses

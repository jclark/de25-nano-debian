# The frame buffer in the FPGA's own memory, then HDMI through the kernel's HDLCD driver

All four stages have run on the board. [Stage 4](#stage-4-two-pixel-clocks)
adds 74.25 MHz for IP KVMs and other HDMI
devices that accept 720p60 or 1080p30.

The alternative is to keep the frame buffer in the SoC's memory, for which
[rgb888.md](rgb888.md) is the one improvement on offer. This plan does not build on RGB888.

## What to change

| Stage | Steps | Display support | Status |
|---|---|---|---|
| 1 | 1–2 | Linux and the fixed 1080p60 reader share LPDDR4B through the full bridge using `simple-framebuffer` | [Tested](../fpga/README.md#the-video-block-when-the-memory-is-busy) |
| 2 | 3–4 | The kernel's HDLCD and ADV7511 drivers take over at fixed 1080p60 | [Tested on base 0.9](#fixed-1080p60-board-test) |
| 3 | 5 | Programmable progressive timings at 148.5 MHz | [Tested on base 0.10](#programmable-timing-board-test) and [0.12 with AXI4](#axi4-board-test) |
| 4 | 6 | Select 148.5 or 74.25 MHz using existing Linux drivers | [Two-clock tests](#two-clock-tests) and [board trial](#two-clock-board-trial), [exact capture](#exact-capture-on-a-second-board) |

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
  commits fix it, in mainline after 7.4. They apply to our kernel branch, one on the other:
  `2c8d0bf4de73`, "drm/arm/hdlcd: Attach the output bridge directly" (Marek Szyprowski,
  20 October 2026; it has a `Fixes:` tag), and `e388eae138aa`, a fix to its probe error path.
  [kernel/README.md](../kernel/README.md#the-two-hdlcd-fixes) has them and says whether the branch does.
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

Through stage 3 the design supplies a `fixed-clock` at 148.5 MHz. The ADV7511 driver
detects the monitor and reads its EDID. Without a transmitter interrupt, DRM polls
for connection changes. HDLCD rejects a mode if the available clock differs from
the requested rate by more than 0.1% (`hdlcd_crtc.c`). DRM applies this check both
when filtering the monitor's modes and when a program requests a mode explicitly.

Several timings share 148.5 MHz, including 1080p60, 1080p50 and 720p120.
All pass the clock check. The step 4 hardware always generated 1080p60.
Step 5 uses the timing registers for the requested progressive mode. If none
of the monitor's modes pass validation, DRM has no mode to select automatically.
With the single fixed clock the accepted requests were 148352 through 148648 kHz.
The actual pixel rate stayed at 148500 kHz.

## Stage 4, two pixel clocks

Some IP KVMs limit the HDMI input rate. Stage 3 already gives them 1080p50.
Adding 74.25 MHz lets a KVM keep a full 1920×1080 desktop at 30 Hz or take
1280×720 at 60 Hz. The MS2109 used in the board tests prefers 720p60.

| Pixel clock | 1920×1080 | 1280×720 | 1280×960 |
|---|---|---|---|
| 148.5 MHz (existing) | 48, 50, 60 Hz | 100, 120 Hz | 85 Hz |
| 74.25 MHz (new) | 24, 25, 30 Hz | 25, 30, 50, 60 Hz | — |

These are standard progressive timings at integer refresh rates. DRM lists
the modes the connected device advertises and the driver accepts. Several
rates share a clock because the blanking intervals differ. For example,
720p60 has 1650 pixel periods per line and 720p30 has 3300. Both have 750
lines per frame at 74.25 MHz.

Keep the clock selection in the DE25-Nano design. Generate both clocks
continuously from the existing HDMI PLL. One internal GPIO bit selects
between them through a glitch-free clock mux. Use 148.5 MHz at reset.
Feed the same selected clock to the scan-out and the HDMI transmitter.
Keep the reusable HDLCD controller, AXI4 memory path and HPS settings unchanged.
This completes the plan with two fixed rates. It needs no 27 MHz output,
second PLL or runtime PLL reconfiguration.

**Use existing Linux drivers throughout.** Describe the two fixed clocks,
an Altera PIO on the lightweight bridge and a `gpio-mux-clock` in the
device tree overlay. Give HDLCD the mux output. Build the existing Altera
GPIO driver into the kernel for the early console. HDLCD already calls
`clk_round_rate()` to validate a mode and `clk_set_rate()` before starting
scan-out. No new driver, driver patch or userspace clock control is needed.

The PLL can stay locked during a switch. Hold the pixel side in
reset until the selected clock is stable, even if HDLCD requests a restart
immediately. Constrain both paths through the mux to the HDMI pins.

### Linux rate selection

The clock framework chooses the fastest parent at or below the request.
HDLCD then checks its 0.1% tolerance. The accepted ranges in kHz are
74250 through 74324 and 148500 through 148648. Requests just below a
parent, including 74176 and 148352 kHz for fractional refresh rates, fail.
Linux sets the internal PIO line to output. Both data and direction
must read back correctly. The kernel's Altera GPIO driver
accepts a PIO without an IRQ. Its binding schema still requires interrupt
properties, so the overlay omits those unsupported resources.

### Acceptance checks

- Simulate all seven new timings and the existing modes. Switch in both
  directions, checking pixels, syncs, DMA and restart with reads outstanding.
- Build the base and example from clean trees. Check timing at both rates,
  PLL placement, the HPS settings and the overlay with the kernel DTB.
- On the board check automatic selection of 720p60 with the MS2109 and
  switch repeatedly between 720p60 and 1080p50/60. Exercise 1080p30 with
  a suitable sink or an explicit test mode. Check flip cadence, captured
  pictures, hotplug and operation under load with no underruns or bus errors.

### Two-clock tests

On 14 December 2026 Verilator passed all 16 timings and 68 boundary cases
twice, with two and three frames per mode. The tests checked pixel data,
syncs, pulse widths, immediate enable, stalled reads across a clock change
and recovery after loss of PLL lock. The controller and the generated base
and example interconnects each passed 100 random seeds. The standard
formal checks passed, including the proof that the two
gates cannot open together and every output edge comes from an input edge.

With the two PLL outputs aligned and COMMAND following the select write
by one 100 MHz cycle, an RTL simulation swept 400 start phases in each
direction. From the select write, `pix_ready` returned after 100–110 ns.
The reader left reset five pixel edges later, within 144 ns of the write
at 148.5 MHz and 172 ns at 74.25 MHz. The hardware waits for the handshake
and counts edges, so software needs no delay.

The driver test swept requests from 27000 through 165000 kHz and checked
both clocks with all four sync polarities. Delaying the plane update still
reproduces the [page-flip race](hdlcd-lean.md). A separate arm64 QEMU test
used the built kernel's clock and GPIO drivers with RAM in place of the PIO.
Requests for 74250, 74324 and 148499 kHz selected the slow parent and set
the bit. Requests for 148500 and 148648 selected the fast parent and cleared
it. HDLCD rejects 148499 because the resulting rate is too far away.
The PIO regression test reproduced the 0.13 direction readback failure
and passed on both 0.14 designs. The routed netlists have paths from
the data and direction registers to readback. Only the data register
drives clock selection.

Both clean Quartus Pro 26.3 builds of 0.14 met timing. The HDMI PLL at
`IOPLL_X121_Y6_N846` produced 148500000 and 74250000 Hz. The table gives
the minima in ns across all four operating conditions. Video slack covers
all 24 data pins, DE and both syncs. Gate clearance covers both transitions
of the enable at the AND gate. The build requires at least 0.100 ns from
each clock edge.

| Core | MHz | Video setup | Video hold | Gate after fall | Gate before rise |
|---|---:|---:|---:|---:|---:|
| Base | 148.5 | 0.217 | 0.002 | 0.186 | 1.307 |
| Base | 74.25 | 6.954 | 0.002 | 0.353 | 4.368 |
| Example | 148.5 | 0.283 | 0.004 | 0.250 | 1.127 |
| Example | 74.25 | 7.019 | 0.004 | 0.231 | 4.644 |

The first routes let the enable change too close to the falling edge.
Three buffer cells per enable and the [post-route check](../fpga/README.md)
address this. Design Assistant reports CLK-30042 and suggests asynchronous
groups. Both outputs come from one PLL and only one drives the raster at
a time, so the constraints use logically exclusive groups.

Base uses 6328 ALMs and the example 6335. Each uses 50 RAM blocks and
one DSP. Both overlays applied to the kernel device tree. Both cores
matched the unchanged HPS image 0.3. The base 0.14 package contains the
checked core and overlay. Kernel revision 4 changes just
`CONFIG_GPIO_ALTERA` from a module to built-in. With the same QEMU device
tree, revision 3 deferred the pixel clock until `gpio-altera.ko` loaded.
Revision 4 selected 74.25 MHz before loading any modules, so the HDMI
console can start early.

The 0.13 and 0.14 SD images passed the filesystem check. The kernel, config,
device tree, core and overlay in each matched its build outputs. Each
image passed all 78 checks across two QEMU boots.

### Two-clock board trial

On 15 December 2026 a one-time boot of base 0.13 with kernel revision 4
chose the MS2109's preferred 720p60 without a video argument. The console
used a 5120-byte pitch. The sysfs mode list initially contained only 720p
entries. The framebuffer hotplug handler limits its probe to the current
buffer size. A fresh connector probe by the DRM master uses the device
limits and listed 720p50/60 and 1080p50/60.

Reading GPIO debugfs exposed a problem. The output-only Altera PIO has
no direction register. It returns zero there, so Linux marked the line
as an input and refused subsequent writes. The clock framework reported
148.5 MHz while the actual clock stayed at 74.25 MHz. Flip events came at
25 and 30 Hz for 1080p50 and 1080p60. Rebinding HDLCD and its clock driver
restored switching. Base 0.14 uses the bidirectional PIO variant for its
direction register. The line stays internal to the FPGA.

On a second one-time boot, base 0.14 again chose 720p60 automatically.
Five consecutive reads of GPIO debugfs showed an output driven high.
Reading it at every mode change left the line writable. It read low at
148.5 MHz and high at 74.25 MHz throughout the test.

Both 0.13 after rebinding and 0.14 from boot ran two cycles of
720p60 → 1080p50 → 1080p60 → 720p60, then an explicit 1080p30 mode
and a return to 720p60. Each trial gave 2160 flips with no missed
frames. Each run alternated packed and padded rows, with
pitches 5120/5124 or 7680/7684. The MS2109 omits 1080p30 from its EDID
but captured both test pictures at that input timing. The DRM flip
intervals measured 29.9999, 49.9998 and 59.9998 Hz. The capture stream
sampled only a fraction of the frames.

The capture device showed its own pattern for just over a second on
some changes. After 1.5 seconds in each trial all 188 native 1080p samples
matched and all 128 scaled 720p samples matched in the interior. Separate tests
at native capture sizes checked the edges as well.

| Native picture | Pixels compared per trial | Loaded frames on 0.13 | Loaded frames on 0.14 | Errors |
|---|---:|---:|---:|---:|
| 720p60 | 18,432,000 | 602 | 602 | 0 |
| 1080p60 | 41,472,000 | 303 | 302 | 0 |

Each loaded test ran for 60 seconds with three memory copy processes
and repeated reads and writes of the displayed buffer. HDLCD counted
zero underruns and bus errors. Closing capture disabled HDMI, and
reopening it restored the console.

A four-second gap between captures could fall between DRM's ten-second
polls. The connector still reported enabled and calibration failed.
The [capture test](../tools/hdmi-capture-test.py) now allows DRM to
notice the disconnect before reopening and gives the MS2109 two seconds
to settle before calibration. Both checks passed on repeating the
four-second gap. At the end of the 0.14 trial HDLCD had counted 25,054
completed frame reads.

### Exact capture on a second board

On 23 December 2026 base 0.15, bit for bit the same core image as 0.14, ran on a second
board installed and selected in the ordinary way. The kernel was the 7.4-rc7 package
with only `hdlcd.ko` replaced, built with the two bridge fixes. A USB 3 capture device
gave uncompressed 24-bit RGB at the full frame rate, so
[`hdmi-exact-test.py`](../tools/hdmi-exact-test.py) compared every bit of every frame it got.

| Test | Frames compared | Wrong |
|---|---:|---:|
| 1080p60, 50, 30, 25 and 720p120, 60, 50, 30, 25, random pictures | 1,799 | 0 |
| 1080p60 wire patterns: alternating, all wires, one wire at a time, black, white | 600 | 0 |
| 1080p60 after each of the 8 other modes | 480 | 0 |
| A new buffer on every frame, 10 s at each of 8 rates | 3,300 | 0 |
| The same at 1080p60 for two runs of 120 s with memory busy | 14,401 | 0 |
| 1080p60 for 300 s with memory busy and the buffer rewritten 11.7 times a second | 17,995 | 0 |

Without load every flip came on the next frame, in order. With three processes copying memory
a few flips (1 in 7,380, and 3 in 5,997 in a timed run) were late, because the kernel's flip
call itself took 20 to 33 ms. No frame was torn. The driver counted no underruns and no
bus errors.

The capture device rescales 1080p24, 1080p48 and 720p100. Its frames had the right colour at
the centre of every block of a block pattern, with interpolated edges.

At 1080p60 the transmitter's clock delays from -1.2 to 0 ns gave no errors. At +0.4 ns green
bit 2 failed first, and from +0.8 ns all wires. The overlay sets -0.8 ns.

Weston 14 with its DRM backend and software renderer chose 1080p60 and used atomic
mode setting. The captured picture was identical to its own screenshot.

## What it takes, in steps

**Stage 1.** The frame buffer in the FPGA's memory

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

**Stage 2.** HDLCD at fixed 1080p60

3. The kernel alone: the two commits on the kernel branch, `DRM_HDLCD` and the ADV7511
   driver built in, a build. No change on a board.
4. The registers beside the scan-out: the register block and the interrupt, with the timing
   still fixed at 1080p60 but FB_BASE, COMMAND and the vertical sync interrupt real. The
   overlay gets the `arm,hdlcd` node with its memory region at the bridge's window, a fixed
   148.5 MHz clock, and the transmitter's node, in place of the `simple-framebuffer`. That
   gives DRM, EDID, monitor detection and changing buffers without tearing at 1080p, and
   skips the legacy set-up script. **Stop here and try it on a board.**

**Stage 3.** Programmable timing

5. Keep the 148.5 MHz clock. Use the timing, polarity, pitch and alignment registers
   for the progressive modes the driver accepts at that clock. Test 1080p at 48,
   50 and 60 Hz, 720p at 100 and 120 Hz, and 1280×960 at 85 Hz. The driver can
   also accept custom timings. Bound the reads to the programmed picture.

**Stage 4.** Two pixel clocks

6. Add [74.25 MHz and clock selection](#stage-4-two-pixel-clocks) and test
   switching between the two rates. This is the final step.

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

- Check the pixel reset on both clock selection and loss of PLL lock.
  Include the reader's formal checks (`fpga/formal/hdmi_scanout.sby`).
- From stage two on, the picture no longer appears before the display driver has started:
  the simple frame buffer is there from the first moment of the kernel.
- Both HDMI tools use `/dev/fb0` through DRM's fbdev emulation. Use the overlay's
  `adi,clock-delay` for HDLCD. The I2C delay sweep is for older cores only.
- The base design has no counters or other measuring aids, and gets none: what is measured
  is measured from outside, with the capture tool, or with a test core kept off `main`.

## Sources

- Mainline commits 2c8d0bf4de73 and e388eae138aa ([kernel/README.md](../kernel/README.md#the-two-hdlcd-fixes))
- `drivers/gpu/drm/arm/hdlcd_drv.c`, `hdlcd_crtc.c`, `hdlcd_regs.h`,
  `Documentation/devicetree/bindings/display/arm,hdlcd.yaml` and `kernel/dma/coherent.c` in
  the kernel tree
- The kernel's `drivers/gpu/drm/drm_edid.c` timing tables, `drivers/clk/clk-gpio.c`,
  `drivers/gpio/gpio-altera.c` and `Documentation/devicetree/bindings/clock/gpio-mux-clock.yaml`
- Terasic's DE25-Nano user manual, 3.7.4, and its resource package's demonstrations
- Altera's Agilex 5 HPS manual, 814346, for the bridges' addresses

# Planned: HDMI through the kernel's HDLCD and ADV7511 drivers

Not done. A larger change than [rgb888.md](rgb888.md), which is worth doing first: its
unpacking of 3-byte pixels is needed here too.

## What to change

Give the video block the registers and the interrupt of Arm's HDLCD display controller, so
that Linux drives it with its stock `hdlcd` driver and drives the HDMI transmitter with its
stock `adv7511` driver, in place of a fixed 1080p60 scan-out described as a
`simple-framebuffer` and a set-up script (`de25-hdmi-init`).

## Why

- A real display driver (DRM/KMS): the monitor's EDID is read, the output goes on only when
  a monitor is there, a program can change buffers without tearing, and, with a pixel clock
  that can change, other video modes.
- The frame buffer comes from the kernel's memory pool at any address, so the fixed address
  and the 8 MB reserved for it go away.
- The I2C set-up script and its systemd unit go away.

## What is known

Read in the kernel tree this repository builds (7.4-rc6), 12 December 2026:

- The driver offers six pixel formats, always, and cannot be told to offer fewer
  (`drivers/gpu/drm/arm/hdlcd_crtc.c`): `RGB565`, `XRGB1555`, `RGB888`, `XRGB8888`, `XBGR8888`,
  `XRGB2101010`. It tells the hardware the bytes a pixel and where each colour is.
- Each program that takes the display chooses its format. The console's default is 32 bits;
  a bits-a-pixel in a `video=` option on the kernel's command line (`...-24`) makes it choose
  the 24-bit format. Read in the code, not run. A graphical program will most likely choose
  32 bits, and nothing here can stop it.
- So the logic needs 4 bytes a pixel and 3 at the least, with the colours picked by the
  registers (which gives `XBGR8888` for nothing); the other three formats either get built
  (2 bytes a pixel; 10-bit colours cut to 8) or show wrong colours if a program picks them.
- The memory demand of [rgb888.md](rgb888.md) comes back whenever a program picks 32 bits.
  Keep what the video block does when it runs out of data (late words black, the picture
  going on in the same frame). HDLCD has an underrun interrupt (bit 3):
  the video block's "this frame ran out of data" is its source.

From an earlier look at mainline, linux-next and drm-misc-next (not checked again here):

- Stock 7.4 HDLCD cannot be used with a bridge like the ADV7511: it waits for a component
  that never comes. `drm/arm/hdlcd: Attach the output bridge directly` (Marek Szyprowski,
  2026-10-20; `2c8d0bf4de73` in drm-misc-next) fixes that, with a follow-up for the probe
  error path (`e388eae138aa`). Both apply to 7.4-rc6; a later commit, `18becfe9b42c`, needs
  something 7.4 lacks and is to be left out. Not compiled. The patch has a `Fixes:` tag, so
  it may reach 7.4's stable releases; otherwise it comes with 7.5.
- `devm_drm_of_get_bridge` does nothing unless `CONFIG_DRM_PANEL_BRIDGE` is set: look at the
  built configuration. arm64's defconfig has `DRM_HDLCD=m` and `DRM_I2C_ADV7511=m`; built in
  (`=y`), the console comes up sooner. `CONFIG_FB_SIMPLE=y` leaves the fragment.
- The kernel's pool for such buffers (CMA) is 32 MB by default; changing buffers without
  tearing, with the console, wants about four frames: `cma=128M`, or a pool in the overlay.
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
  program on the next vertical sync interrupt. The logic has to take the four frame buffer
  registers once a frame and raise the interrupt at that moment; the end-of-frame restart the
  video block already has is the place.
- The reader has to change: today it reads one frame of 32-byte words from a fixed address.
  HDLCD gives a start address and a pitch, so each line starts at its own address, which need
  not be a multiple of 32 bytes (a mode 1366 pixels wide, say). This is the largest piece of
  logic.
- One interrupt line from the FPGA to the SoC. Those 32 lines are part of what a derived
  design may use, so keeping one for the base changes that interface.
- The SoC's bridge, interrupts and I2C0 are already in `hps-settings.txt`, so this should be a
  change to the logic alone, with no flash to write; a test compile's HPS IO hash has to show
  it.
- The transmitter becomes a node on I2C0 in the overlay, with the measured
  `adi,clock-delay = <(-800)>` and the input settings the script uses. Without its interrupt
  pin, the kernel asks about every 10 s whether a monitor is there. Whether the board wires
  that pin to the FPGA is not known.

## The pixel clock: the hard part

HDLCD asks the clock for each mode's rate and refuses a mode whose clock would be more than
0.1% off. Mainline has no driver that sets an Agilex 5 PLL. Without writing one:

1. A fixed 148.5 MHz. Only modes at that rate pass (1080p60, 1080p50). Everything else above
   works.
2. A few fixed rates behind `gpio-mux-clock`: several outputs of one PLL and a mux that does
   not glitch, chosen through a GPIO. 148.5, 74.25 and 27 MHz come from one PLL, which gives
   1080p, 720p and 480p/576p. The VESA rates (65, 40, 25.175 MHz) do not, and a second PLL is
   hard to place (`fpga/README.md` on PLL sites).
3. A clock that can be set to anything: the logic reconfigures the PLL, or behaves like a
   clock the kernel already has a driver for. Much more work; Agilex 5 PLL reconfiguration
   has not been looked at.

## What it takes, in steps

1. The kernel alone: the two patches on the kernel branch, the configuration, a build. No
   change on a board.
2. The registers beside today's scan-out: the register block and the interrupt, with the
   timing still fixed at 1080p60 but FB_BASE, COMMAND and the vertical sync interrupt real.
   The overlay gets the `arm,hdlcd` node, a fixed 148.5 MHz clock, the transmitter's node and
   the memory pool. That already gives DRM, EDID, monitor detection and changing buffers
   without tearing at 1080p, and removes the script. **Stop here and try it on a board**
   before the reader is redesigned.
   - The registers need 0x250 bytes behind the lightweight bridge. 0x20010100 has eth0's
     clock controller: choose a range clear of it.
3. Timing from the registers and the reader a line at a time: the timing registers, the
   polarities, pitch and alignment, 4 and 3 bytes a pixel. Still one clock, so still only
   the 148.5 MHz modes, but the logic shown in simulation for others.
4. Clock option 2: the CEA rates through the mux, for 720p and 480p/576p.
5. Clock option 3 only if VESA modes matter, after looking at PLL reconfiguration.
6. If wanted: the transmitter's interrupt pin; the other three pixel formats.

## What else it touches

- Timing has to close for any mode the transmitter's driver accepts, up to 165 MHz, with
  counters set by registers in place of constants.
- A change of clock resets the pixel side. The video block's reset on a lost lock covers it;
  the simulation and the formal checks (`fpga/formal/hdmi_scanout.sby`) have to be redone for
  the new reader.
- `tools/hdmi-test.py`, `tools/hdmi-capture-test.py` and the clock delay sweep use `/dev/fb0`
  and the script's I2C register. `/dev/fb0` stays, through DRM's fbdev emulation; the sweep
  needs another way to the delay.
- `AGENTS.md`, `how-it-works.md`, the overlay's template and build, and the QEMU checks all
  describe the fixed frame buffer.

## Sources

- drm-misc-next, commit 2c8d0bf4de73:
  `https://gitlab.freedesktop.org/drm/misc/kernel/-/commit/2c8d0bf4de7356bbb395d3cad435eefd8f693c93`
- `drivers/gpu/drm/arm/hdlcd_drv.c`, `hdlcd_crtc.c`, `hdlcd_regs.h` in the kernel tree

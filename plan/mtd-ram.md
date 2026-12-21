# Swap in the FPGA's LPDDR4B

Use the space after the [HDLCD](hdlcd.md) display buffers for swap.
The current HDLCD design leaves 960 MiB of the FPGA's 1 GiB free.
Keep `/tmp` on tmpfs so that temporary files and programs share the space.
Linux can swap out pages belonging to either without writing them to the SD card.
The size limit on `/tmp` stays as it is.

## What the HDLCD design provides

This needs a core image with the LPDDR4B controller and full HPS-to-FPGA bridge
connections on the `hdlcd` branch. The CPU can read and write the whole chip.
The display reader checks that each frame fits in its own pool at the start of the chip.
The two share the memory controller, with priority given to the display.
The CPU copies the data for swap through the same bridge it uses to draw on the screen.
No new FPGA logic, change to the HPS image or flash write is needed.

## Expose one block device

1. Add `CONFIG_MTD_RAM=y` to `kernel/de25-nano.fragment`. The kernel already has
   `CONFIG_SWAP`, `CONFIG_MTD_PHYSMAP`, `CONFIG_MTD_PHYSMAP_OF` and `CONFIG_MTD_BLOCK` built in.
2. In `fpga/overlay/build.sh`, derive the start of the free space from
   `FB_BASE + FB_SIZE` in `fpga/src/hdmi_scanout.sv`. End it at the end of the first
   bridge window. Check page alignment and bounds. Follow the MTD binding's
   `sram@…` naming convention for one node with `compatible = "mtd-ram"` and
   `bank-width = <4>` in the core overlay. Only describe memory the core leaves
   free. A derived design that uses some of it must shrink or omit the swap area.
3. Give the node the alias `mtd8` in the boot-time overlay. Linux uses the alias
   to assign the MTD number. This leaves `/dev/mtd0` for the boot flash when Linux
   can see it. `de25-fpga` also relies on its absence when Linux cannot see the flash.

**Split the range in the device tree.** In the 7.4 kernel,
`drivers/mtd/maps/physmap-core.c` rounds each resource's size down to a power of two.
A single 960 MiB entry in `reg` would expose only 512 MiB.
Generate consecutive power-of-two ranges in address order. For the present layout
these can be 64, 128, 256 and 512 MiB. The driver calls `mtd_concat_create()` to
join them into one device. The binding `mtd-physmap.yaml` allows up to eight ranges.
Fail the overlay build if the ranges cannot describe the whole intended area.

## Enable swap at boot

Install a systemd service with `de25-nano-fpga-tools`. Run it when the block device
appears. A board with no core, an older core or a kernel without the driver must
boot normally without waiting for the device.

Before running `mkswap`, check that `/dev/mtdblock8` belongs to the overlay's
`mtd-ram` node, that the MTD type in sysfs is `ram` and that the block device size
matches the sum of the ranges. Never pick a device by number alone.
On a mismatch, report it and leave the device untouched.

LPDDR4B is volatile. Initialise the swap header on each boot and enable it with
`swapon`. Leave active swap alone if the service runs again or the package is
upgraded. Document how to disable it. Before unloading a running core, `swapoff`
must succeed while its memory is still accessible.

## Checks

- Apply the overlay to the kernel device tree with `fdtoverlay`. Check the alias,
  the boundary with the display pool, every join and the end of the chip.
  Test the service with missing, wrong, already active and valid devices.
  Run `make -j3 test` for the image and the boot without FPGA swap.
- On a board, first leave the service disabled. Verify the flash numbering,
  MTD type and full block device size. Write address-dependent patterns across
  the swap area and read them back, including both sides of every join.
  Check that the displayed picture stays intact.
- Measure random 4 KiB reads and writes with one request outstanding, including
  median and 99th percentile latency. Measure sustained throughput and CPU time.
  Use the block device directly before enabling swap.
- Enable the service. Check `/proc/swaps` and exercise both program memory and
  `/tmp` under pressure. Verify swap traffic in both directions and check the
  data after reading it back. Repeat with HDMI at 1080p60 under capture.
  Require no wrong pixels, underruns or bus errors. Check the timing core for
  missed events under the same load.

Use these measurements to decide later whether DMA with virtio-blk or compression
would help. Neither is needed for the first implementation.

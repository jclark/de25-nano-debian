# How Lean could help verify the HDLCD driver and hardware

Start with a question the Linux driver has to answer. **When a page flip
completes, can the application safely reuse the old framebuffer?**

A useful proof would apply to any controller satisfying a small hardware
contract. It should survive a different FIFO, burst policy, memory bus or
FPGA. Keep circuit equations and internal signals out of the specification.

## First reproduce the race

The [driver simulation](../tools/hdlcd-driver/run.sh) exercises a problematic
ordering in the kernel used for the HDLCD trial (`6b875c3001b4`).

1. The controller is scanning buffer A. In `hdlcd_crtc_atomic_begin` the
   driver arms a DRM event for the next vblank.
2. The task pauses before `hdlcd_plane_atomic_update` writes the address of B.
3. At the frame boundary the controller selects A again. The interrupt
   handler calls `drm_crtc_handle_vblank`. The controller starts reading A.
4. The task resumes and writes B. The next frame boundary can now select B.

The test observes the call into DRM. It substitutes for DRM's event queue.
The proof needs to account for when DRM can actually deliver the event
and release the old buffer. See the comment on `drm_crtc_arm_vblank_event`
in `drivers/gpu/drm/drm_vblank.c` and the order of callbacks in
`drm_atomic_helper_commit_planes`.

## Model the protocol in Lean

Describe the driver's actions and the controller's obligations separately.
Use an ordered history of observable events. Allow preemption, delayed
interrupt delivery and a frame boundary between any two register writes.

* **Driver.** Follow the Linux C paths for arming, writing the plane,
  masking and acknowledging interrupts, delivering the event and releasing
  the old buffer. Distinguish a CPU write from its arrival at the device.
* **Controller.** A completed FB_BASE write publishes one coherent set of
  address, pitch, length and count. A frame boundary selects a published
  set. Specify which reads must have finished by then, what the interrupt
  reports, and what happens when an event coincides with acknowledgement.
  Software arming an event is invisible to the device.
* **Environment.** State the assumptions about MMIO ordering, DMA address
  ranges and aliasing, reset, and the service needed for progress. Allow
  arbitrary stalls when proving safety. State separately the bandwidth
  and clock assumptions needed to display every pixel on time.

Prove that after completion of the flip from A to B, no read of A is
outstanding and no new read can touch A until software submits it again.
Assume disjoint allocations and include the unused bytes of edge beats.
Also prove that a submitted flip eventually completes under the stated
progress assumptions. Otherwise a controller that never interrupts could
satisfy the safety claim.

With the current driver, first exhibit the failing history in Lean. Do
not assume that FB_BASE reaches the device before the next vblank. That
ordering is precisely what needs proof. If the claim fails, try a protocol
in which software can identify the update the controller actually selected.
Check both early and late delivery, including an old pending interrupt.

## Connect the proof to the code

For every driver assumption, identify the kernel code or API guarantee
that justifies it. For each hardware obligation, identify an assertion on
the RTL and prove it with [SymbiYosys](../fpga/README.md#the-video-blocks-formal-checks).
Record any gaps between these checks and the Lean model. Use Verilator
to replay counterexamples against the actual driver callbacks and RTL.
Passing those examples alone gives no guarantee about other interleavings.

After buffer ownership, extend the contract to scanout. For linear XRGB8888,
the pixel at `(x,y)` comes from `base + y*pitch + 4*x`, including any source
offset in the base. Define the permitted behaviour on underrun. Account for
the other formats Linux advertises before claiming full driver compatibility.

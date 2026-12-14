# The Linux HDLCD contract

[Interface.lean](Interface.lean) describes the transactions and pins that
matter to a Linux client of the portable controller. Its inputs are a
progressive mode, a linear XRGB8888 framebuffer, its DMA allocation, a byte
image and a history of completed register accesses. Any implementation
with the same observations can satisfy it.

For pixel `(x,y)`, read blue, green and red at consecutive byte addresses
starting at `base + y*pitch + 4*x`. The base includes the GEM object
address, framebuffer offset and the source rectangle's origin. Padding
does not extend active video. The driver writes the pitch to both length
and pitch. Writing FB_BASE publishes the plane. At a frame boundary the
controller selects the most recent published plane and signals VSYNC to
Linux. The electrical VSYNC pulse occurs later at its programmed position.

## What the driver can rely on

* Probe accepts product 0x1cdc with any revision. COMMAND reads back the
  enable bit. Linux programs the timing fields as durations minus one.
* The controller must finish previous DMA before the frame event. A row
  fetch covers each intersecting 32-byte beat in order, with legal AXI
  bursts. The contract allows different burst groupings.
* With a stable image and timely memory service, every active pixel and
  every sync and blanking interval must match the requested mode.
* IRQ reflects masked status. The handler reports VSYNC to DRM and
  acknowledges the status it read. New events win over a simultaneous
  clear. Unmasking VSYNC discards a stale masked edge.

The Lean theorem `recycle` gives a conditional guarantee. If the complete
plane update precedes the latch, the observed frame satisfies the contract,
and the new allocation is beat aligned and contains the visible rows,
all reads stay in it. Reusing disjoint old memory cannot change the picture.
The proof covers arbitrary pitch and alignment, including a pixel split
over two beats. The allocation may end just after the last row.

### Why an unconditional flip guarantee fails

In the tested Linux source, `hdlcd_crtc_atomic_begin` arms an event for
the next vblank. `hdlcd_plane_atomic_update` writes FB_BASE later.
An interrupt between these callbacks can report the old plane's vblank
to DRM after the event has been armed. The controller cannot observe
software arming the event. The kernel describes this race above
`drm_crtc_arm_vblank_event` in `drivers/gpu/drm/drm_vblank.c`.

The delayed test pauses the task between these callbacks. It requires the
trace checker to reject a vblank reported before FB_BASE. Inspect
`lean/.lake/driver/late` for the full trace. A fix needs coordination with
the driver so completion identifies the committed update. Review this
negative test if the driver changes.

The tested driver advertises six pixel formats. The current hardware
decodes XRGB8888 only. The contract assumes a usable pixel clock, a
working interrupt route, linear DMA in the permitted 32-bit window,
in-order replies, a stable image and timely service. The clock provider,
HDMI bridge, full DRM event queue and platform resource management are
outside the proof. Slow memory, bus errors, resets and clock crossings
have [separate RTL tests](../fpga/README.md#the-video-blocks-formal-checks).

## Running the checks

Run `lean/check.sh` from the repository root after the kernel build.
It uses `work/linux` and `out/kernel/config`. To select another checkout and
matching configuration, set `LINUX_SRC` and `KCONFIG` to absolute paths.
The driver test needs a host C compiler, C++ compiler, make and Verilator 5.
Use `lean/check.sh --rtl-only` for the proofs without a kernel checkout.
Both commands need the Lean toolchain named here, Python 3.9 or later
and Yosys with slang, from the path or `~/.local/oss-cad-suite/bin`.
No extra Lean packages are required. Quartus builds independently.

| Check | Evidence |
|---|---|
| `lake build` in this directory | General theorems in [Interface.lean](Interface.lean) and [Scanout.lean](Scanout.lean) about cropping, address bounds, beat coverage, plane publication and buffer reuse |
| [Properties.lean](Properties.lean) | Lean proofs against the elaborated SystemVerilog for the default controller, including product detection, AXI stalls, the four-write Linux update, interrupt handling, row advancement, page boundaries and display enable |
| [Trace.lean](Trace.lean) | Executable contract checked against host runs of the Linux callbacks connected to Verilated `hdlcd_axi` through its public pins |

[extract.py](extract.py) translates selected logic from Yosys JSON into
Lean functions under `.lake/rtl`. It generates state names and wiring from
the netlist. These details are local to the implementation proofs. The
proofs trust slang, Yosys, the translator and Lean's native certificate
checker for `bv_decide`. They cover selected two-state properties. A
complete refinement proof across both clocks remains open.

[callbacks.py](linux/callbacks.py) takes the MMIO parts of probe, the IRQ,
CRTC and plane callbacks, the DMA address helper and the format and register
definitions from the selected kernel. [shim.h](linux/shim.h) supplies the
surrounding DRM objects and records calls into DRM. [bus.cpp](linux/bus.cpp)
runs blocking MMIO, generates memory responses with stalls and records
observations. The test exercises four small modes covering all sync
polarities, two source offsets, two pitches, a page flip and shutdown.
These are finite executions of the selected C code. They complement the
proofs and do not establish Linux correctness for all executions.

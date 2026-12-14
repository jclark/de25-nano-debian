# Checking HDLCD against the RTL

Run `lean/check.sh` from the repository root. It needs the Lean toolchain
named here, Python 3.9 or later and Yosys with the slang plugin. The
script looks for OSS CAD Suite in `~/.local/oss-cad-suite/bin` and on
the path. No external Lean packages are needed. The FPGA build does
not invoke Lean.

[Interface.lean](Interface.lean) specifies what a clock edge does for
arbitrary input pins and current state. The interface is the four portable
SystemVerilog files in [the FPGA design](../fpga/README.md#reusing-the-display-controller).
The proof uses the default parameters of `hdlcd_axi`, including the full
32-bit DMA address space, 4096 FIFO words and 16-beat bursts.

| Step | What Lean compares against the RTL |
|---|---|
| `liteStep` | All AXI4-Lite adapter state, handshakes, response codes, register address and strobes |
| `regStep` | All register state and readback, byte enables, command and plane commits, events, interrupt mask and IRQ |
| `dmaStep` | Read address, length, size, burst type, response acceptance and response error decoding |
| `burstStep` | Request valid, word, length, beat accounting, burst splitting and event generation at the memory clock |
| `pixelStep` | Raster counters, sync polarity and edges, active video, RGB selection and diagnostics at the pixel clock |

The script elaborates the real controller with slang and writes a Yosys
netlist. [extract.py](extract.py) checks the inter-module wiring and
translates the logic driving the signals above into bit-vector expressions.
For state it takes the D input of each selected rising-edge flip-flop.
It rejects unsupported operations in those expressions. The generated
`.lake/rtl/Check.lean` contains the implementations and equality theorems.
Lean checks the equalities with `bv_decide` and then checks
[Properties.lean](Properties.lean) against the extracted functions.
A changed RTL file is re-elaborated on every run. Running `lake build`
alone checks the handwritten models and arithmetic.

For instance, `issuedBurst` uses the address and count from an actual
new request on a nonempty row, feeds them through the AXI encoder and
proves alignment, length and the 4 KiB page rule. `stalledRequest`
requires reset to stay released and makes no assumption about enable.
The register properties check IRQ against status readback and ensure that
new interrupts survive a simultaneous acknowledgement.

## Scope

The connection from SystemVerilog to Lean trusts slang, Yosys and the
small translator. Lean checks the resulting two-state equations. The
standard `bv_decide` proof mode checks SAT certificates using Lean’s
native compiler, which is also part of the trusted code.
The memory and pixel proofs each start from sampled state, including
synchronizer outputs and the current FIFO word. They do not establish
that every word fetched reaches the right pixel across the two clocks.
Use the [separate RTL proofs and simulations](../fpga/README.md#the-video-blocks-formal-checks)
for frame sequencing, FIFO behavior and reset. Physical timing still needs
the FPGA tools. The board's AXI arbiter and ID queues are outside HDLCD.

[Scanout.lean](Scanout.lean) separately proves row and pool arithmetic
for arbitrary sizes and the DE25-Nano window translation.

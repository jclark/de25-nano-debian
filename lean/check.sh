#!/bin/sh
# Design-time proofs only. No dependency on Quartus or the board.
set -eu
cd "$(dirname "$0")"
lake build -KwarningAsError=true
if [ -d "$HOME/.local/oss-cad-suite/bin" ]; then PATH=$HOME/.local/oss-cad-suite/bin:$PATH; fi
mkdir -p .lake/rtl
yosys -q -m slang -p '
    read_slang --top hdlcd_axi --keep-hierarchy ../fpga/axi/axi_lite_regs.sv ../fpga/src/hdlcd_regs.sv ../fpga/axi/hdlcd_axi.sv ../fpga/src/video_scanout.sv
    proc
    opt -full -noff
    memory_map hdlcd_regs*
    opt -full -noff
    pmuxtree
    opt_clean
    write_json .lake/rtl/controller.json
'
python3 extract.py < .lake/rtl/controller.json > .lake/rtl/Check.lean
lake env lean -DwarningAsError=true -o .lake/rtl/Check.olean .lake/rtl/Check.lean
LEAN_PATH="$PWD/.lake/rtl" lake env lean -DwarningAsError=true Properties.lean
echo "Lean RTL interface checks passed"

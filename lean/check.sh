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

case "${1:-}" in
    --rtl-only) exit 0 ;;
    "") ;;
    *) echo "usage: lean/check.sh [--rtl-only]" >&2; exit 2 ;;
esac
obj=.lake/driver
mkdir -p "$obj"
if ! sh linux/compile.sh > "$obj/build.log" 2>&1; then
    tail -30 "$obj/build.log" >&2
    exit 1
fi
trace() {
    "$obj/Vhdlcd_axi" "$@" > "$obj/trace"
    lake env lean -DwarningAsError=true --run Trace.lean "$@" < "$obj/trace"
}
trace 128 7 0
trace 191 8 1
trace 513 3 2
trace 257 5 3

# Negative control. Run the same callbacks with preemption after atomic_begin.
# Require the exact ordering violation, never treat a tool failure as evidence.
"$obj/Vhdlcd_axi" 257 5 3 delay > "$obj/late"
if lake env lean --run Trace.lean 257 5 3 < "$obj/late" > "$obj/late.log" 2>&1; then
    echo "Delayed flip no longer exposes the race. Review the driver contract." >&2
    exit 1
fi
if ! grep -q 'vblank reported before FB_BASE' "$obj/late.log"; then
    cat "$obj/late.log" >&2
    exit 1
fi
echo "Reproduced Linux flip race (expected rejection before FB_BASE)"

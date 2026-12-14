#!/bin/bash
# Run the AXI traffic test against a generated DE25-Nano design.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
cd "${1:-$root/work/fpga/base/agilex5-ed-hps-baseline/terasic-de25-nano-devkit/baseline-a55}"
if [ "$#" -gt 0 ]; then shift; fi
out=$root/work/sim/axi-bus
mkdir -p "$out"
python3 "$here/interconnect.py" > "$out/tb.sv"
find baseline_top ip/baseline_top/{video_axi,shared_axi,video_reset} -path '*/synth/*' \
    \( -name '*.v' -o -name '*.sv' \) ! -name baseline_top.v | awk -F/ '!seen[$NF]++' > "$out/files"
# Verilator 5.032 rejects clocked lock assertions inside a combinational
# process. Move those two checks to the clock edge in a simulation copy.
while read -r src; do
    case $src in
        */altera_merlin_axi_master_ni_*/synth/*.sv)
            copy=$out/${src##*/}
            sed '/This generate blocks disables the assertion/,/synthesis translate_on/ {
                s/always @(\*)/always @(posedge aclk)/
                s/if (count >= 15)/if (aresetn \&\& count >= 15)/
                s/assert property (@(posedge aclk)/assert (/
                s/disable iff (!aresetn || $isunknown(aresetn)) //
            }' "$src" > "$copy"
            echo "$copy" ;;
        *) echo "$src" ;;
    esac
done < "$out/files" > "$out/sources"
verilator --binary --timing -j 4 -Wno-fatal -Wno-lint -Wno-style --top-module tb \
    --Mdir "$out/obj" -I"$here" "$out/tb.sv" "$here/../axi/axi_id_queue.sv" -f "$out/sources"
exec "$out/obj/Vtb" "$@"

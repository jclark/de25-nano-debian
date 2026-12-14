#!/bin/sh
# Formal checks of the PTP reference clock, display, AXI-Lite registers and AXI ID serializer.
# Needs OSS CAD Suite (sby, yosys with the slang plugin, bitwuzla) on the PATH, or in
# ~/.local/oss-cad-suite. Works in work/formal/.
#
# Usage: fpga/formal/run.sh        the tasks that take seconds: PTP, AXI-Lite and the
#                                  video block's unbounded reader and pixel proofs and covers
#        fpga/formal/run.sh all    also the video block's bounded checks of the whole block,
#                                  on one clock and on two; they run side by side and take long
#                                  (the README says how long)
# A good run ends with "formal: all passed".
set -eu
here=$(cd "$(dirname "$0")" && pwd)
w=$here/../../work/formal
mkdir -p "$w"
cd "$here"
[ ! -d "$HOME/.local/oss-cad-suite/bin" ] || PATH=$HOME/.local/oss-cad-suite/bin:$PATH

one() {   # one DESIGN TASK: run a task, say how it went
    rm -rf "$w/$1_$2"
    if sby -f -d "$w/$1_$2" "$here/$1.sby" "$2" > "$w/$1_$2.log" 2>&1; then
        echo "formal: $1 $2 passed"
    else
        grep -E 'failed assertion|Assert failed|Unreached cover|ERROR' "$w/$1_$2.log" | sed 's/^/    /' || true
        echo "formal: $1 $2 FAILED (work/formal/$1_$2.log)"; return 1
    fi
}
# A cover task passes only if every cover statement is reached; say how many were.
covered() {   # covered DESIGN TASK HARNESS
    echo "formal: $1 $2: $(grep -o 'Reached cover statement.*: C_[a-z0-9_]*' "$w/$1_$2.log" | sed 's/.*: //' | sort -u | wc -l) cover statements reached"
}

for task in prove bmc cover; do one ptp_refclk $task; done
covered ptp_refclk cover
for task in prove cover; do one hdmi_clock $task; done
covered hdmi_clock cover
for task in prove cover; do one axi_lite_regs $task; done
covered axi_lite_regs cover
for task in prove cover; do one axi_id_queue $task; done
covered axi_id_queue cover
for task in reader memcover stride stridecover prove pixcover; do one hdmi_scanout $task; done
covered hdmi_scanout pixcover
covered hdmi_scanout memcover
covered hdmi_scanout stridecover

if [ "${1:-}" = all ]; then
    pids=
    for task in same samecover bmc relock good cover; do
        one hdmi_scanout $task & pids="$pids $!"
    done
    bad=0
    for p in $pids; do wait "$p" || bad=1; done
    [ $bad -eq 0 ] || exit 1
    covered hdmi_scanout samecover
    covered hdmi_scanout cover
fi
echo "formal: all passed"

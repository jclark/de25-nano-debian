#!/bin/sh
# Formal checks of src/ptp_refclk.sv: the three tasks of ptp_refclk.sby (prove, bmc, cover).
# Needs OSS CAD Suite (sby, yosys with the slang plugin, bitwuzla) on the PATH, or in
# ~/.local/oss-cad-suite. Works in work/formal/. A good run ends with "formal: all passed",
# after a few seconds.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
w=$here/../../work/formal
mkdir -p "$w"
[ ! -d "$HOME/.local/oss-cad-suite/bin" ] || PATH=$HOME/.local/oss-cad-suite/bin:$PATH
for task in prove bmc cover; do
    rm -rf "$w/ptp_refclk_$task"
    if sby -f -d "$w/ptp_refclk_$task" "$here/ptp_refclk.sby" $task > "$w/ptp_refclk_$task.log" 2>&1; then
        echo "formal: $task passed"
    else
        grep -E 'failed assertion|Unreached cover|ERROR' "$w/ptp_refclk_$task.log" | sed 's/^/    /' || true
        echo "formal: $task FAILED (work/formal/ptp_refclk_$task.log)"; exit 1
    fi
done
# A cover task passes only if every cover statement is reached; say how many were.
echo "formal: $(grep -o 'Reached cover statement.*: C_[a-z0-9_]*' "$w/ptp_refclk_cover.log" | sort -u | wc -l) of $(grep -c ' cover (' "$here/ptp_refclk_fv.sv") cover statements reached"
echo "formal: all passed"

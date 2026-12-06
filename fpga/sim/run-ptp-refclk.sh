#!/bin/sh
# Simulate src/ptp_refclk.sv (tb_ptp_refclk.sv): lint, then the eleven scenarios at the
# parameters the design is built with. Verilator 5. Builds in work/sim-ptp-refclk.
# About three minutes; a good run ends with "RESULT: 0 errors".
set -eu
here=$(cd "$(dirname "$0")" && pwd)
obj=$here/../../work/sim-ptp-refclk
mkdir -p "$obj"
cd "$here"
verilator --lint-only -Wall ../src/ptp_refclk.sv
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -j 0 --Mdir "$obj" \
    --top-module tb_ptp_refclk tb_ptp_refclk.sv ../src/ptp_refclk.sv -o tb_ptp_refclk >/dev/null
"$obj"/tb_ptp_refclk "$@" | tee "$obj"/result.txt
grep -q '^RESULT: 0 errors' "$obj"/result.txt

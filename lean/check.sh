#!/bin/sh
# Design-time proofs only. No dependency on Quartus or the board.
set -eu
cd "$(dirname "$0")"
exec lake build

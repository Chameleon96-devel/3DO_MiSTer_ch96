#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# Omit vendor-specific cache RAMs. Exercise the real bus state machine.
sed '/^module ddr_cache_ram/,$d' rtl/ddram.sv > "$work/ddram.sv"
iverilog -g2012 -i -s tb_ddr -o "$work/ddr" sim/ch96/tb_ddr.sv "$work/ddram.sv"
vvp "$work/ddr"

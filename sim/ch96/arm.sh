#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# Drop the duplicate declaration in the upstream simulation-only register bank.
awk '/reg.*GR_R15;/{if (seen++) next} {print}' rtl/ARM6/ARM6_RB.sv > "$work/ARM6_RB.sv"
verilator -DMISTER_CHAMELEON96 --binary --timing -j 2 --top-module tb_arm --Mdir "$work/obj" \
    -Wno-fatal -Wno-PINMISSING -Wno-WIDTH -Wno-TIMESCALEMOD \
    rtl/ARM6/ARM6_pkg.sv "$work/ARM6_RB.sv" rtl/ARM6/ARM6_CORE.sv \
    rtl/3DO/{3DO_pkg,MADAM_CPUIF,MADAM_AG}.sv rtl/ch96/ch96_dram.sv sim/ch96/tb_arm.sv
"$work/obj/Vtb_arm"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
iverilog -g2012 -i -s tb_video -o "$work/video" sim/ch96/tb_video.sv rtl/3DO/VE.sv
vvp "$work/video"

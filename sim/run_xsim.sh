#!/usr/bin/env bash
# Run the testbench with the Vivado simulator from the command line.
# Usage (from the repo root, with Vivado's bin directory on PATH):
#   bash sim/run_xsim.sh
set -e
mkdir -p build_xsim && cd build_xsim
xvlog -sv ../rtl/sync_debounce.sv ../rtl/timer.sv ../rtl/traffic_fsm.sv ../rtl/traffic_top.sv ../tb/traffic_top_tb.sv
xelab traffic_top_tb -s traffic_top_tb_sim
xsim traffic_top_tb_sim -R

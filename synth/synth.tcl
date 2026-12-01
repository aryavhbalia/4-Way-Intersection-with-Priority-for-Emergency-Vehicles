# Non-project Vivado synthesis + implementation for traffic_top on Artix-7.
# Usage (from the repo root):
#   vivado -mode batch -source synth/synth.tcl
# Reports are written to results/.

set part xc7a35tcpg236-1
file mkdir results

read_verilog -sv {rtl/sync_debounce.sv rtl/timer.sv rtl/traffic_fsm.sv rtl/traffic_top.sv}
read_xdc constraints/traffic_top.xdc

synth_design -top traffic_top -part $part
report_utilization -file results/utilization_synth.rpt

opt_design
place_design
route_design

report_utilization    -file results/utilization_impl.rpt
report_timing_summary -file results/timing_summary.rpt
puts "Done. See results/utilization_impl.rpt and results/timing_summary.rpt"

## Constraints for traffic_top on a Digilent Basys 3 (xc7a35tcpg236-1)
## Used for synthesis/implementation timing and utilization reports.

## 100 MHz system clock
set_property -dict { PACKAGE_PIN W5   IOSTANDARD LVCMOS33 } [get_ports clk]
create_clock -name sys_clk -period 10.000 [get_ports clk]

## Reset (active low) on switch SW15: up = run, down = reset
set_property -dict { PACKAGE_PIN R2   IOSTANDARD LVCMOS33 } [get_ports rst_n]

## Emergency inputs on push buttons
set_property -dict { PACKAGE_PIN T18  IOSTANDARD LVCMOS33 } [get_ports emerg_ns_raw]   ;# BTNU
set_property -dict { PACKAGE_PIN T17  IOSTANDARD LVCMOS33 } [get_ports emerg_ew_raw]   ;# BTNR

## Lights on LEDs LD0-LD5
set_property -dict { PACKAGE_PIN U16  IOSTANDARD LVCMOS33 } [get_ports ns_g]   ;# LD0
set_property -dict { PACKAGE_PIN E19  IOSTANDARD LVCMOS33 } [get_ports ns_y]   ;# LD1
set_property -dict { PACKAGE_PIN U19  IOSTANDARD LVCMOS33 } [get_ports ns_r]   ;# LD2
set_property -dict { PACKAGE_PIN V19  IOSTANDARD LVCMOS33 } [get_ports ew_g]   ;# LD3
set_property -dict { PACKAGE_PIN W18  IOSTANDARD LVCMOS33 } [get_ports ew_y]   ;# LD4
set_property -dict { PACKAGE_PIN U15  IOSTANDARD LVCMOS33 } [get_ports ew_r]   ;# LD5

## The emergency buttons are asynchronous to clk and go through the
## 2-flop synchronizer in sync_debounce, so they are excluded from timing.
set_false_path -from [get_ports {emerg_ns_raw emerg_ew_raw rst_n}]

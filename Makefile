# Traffic light controller - simulation with Verilator 5
#   make sim    : build and run the self-checking testbench
#   make wave   : same, and dump sim/traffic_top_tb.vcd (open with GTKWave)
#   make clean  : remove build output

RTL := rtl/sync_debounce.sv rtl/timer.sv rtl/traffic_fsm.sv rtl/traffic_top.sv
TB  := tb/traffic_top_tb.sv
VFLAGS := --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style --top-module traffic_top_tb

.PHONY: sim wave clean

sim:
	verilator $(VFLAGS) --Mdir build $(RTL) $(TB)
	./build/Vtraffic_top_tb +verilator+error+limit+1000 | tee results/sim_log.txt

wave:
	verilator $(VFLAGS) --trace -DDUMP_VCD --Mdir build_wave $(RTL) $(TB)
	./build_wave/Vtraffic_top_tb +verilator+error+limit+1000

clean:
	rm -rf build build_wave sim/*.vcd

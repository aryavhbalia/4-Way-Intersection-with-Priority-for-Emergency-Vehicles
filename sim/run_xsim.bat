@echo off
REM Run the testbench with the Vivado simulator on Windows.
REM Usage (from the repo root, in a Vivado command prompt):  sim\run_xsim.bat
if not exist build_xsim mkdir build_xsim
cd build_xsim
call xvlog -sv ..\rtl\sync_debounce.sv ..\rtl\timer.sv ..\rtl\traffic_fsm.sv ..\rtl\traffic_top.sv ..\tb\traffic_top_tb.sv
call xelab traffic_top_tb -s traffic_top_tb_sim
call xsim traffic_top_tb_sim -R
cd ..

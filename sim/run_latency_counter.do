# ModelSim: latency counter on its own (directed, self-checking)
# In ModelSim:  cd <project>/sim   then   do run_latency_counter.do
vlib work
vlog ../rtl/latency_counter.v ../tb/latency_counter_tb.v
vsim work.latency_counter_tb
add wave /latency_counter_tb/clk /latency_counter_tb/resetn /latency_counter_tb/book_ready
add wave -divider "Inputs"
add wave /latency_counter_tb/msg_start /latency_counter_tb/f_done /latency_counter_tb/order_valid /latency_counter_tb/clear
add wave -divider "Counter"
add wave -radix unsigned /latency_counter_tb/dut/state /latency_counter_tb/dut/cnt /latency_counter_tb/dut/now /latency_counter_tb/dut/armed
add wave -divider "Result"
add wave /latency_counter_tb/lat_valid -radix unsigned /latency_counter_tb/lat_last /latency_counter_tb/lat_min /latency_counter_tb/lat_max
run -all

virtual type {IDLE WAIT_DONE WAIT_ORDER} lat_state_t
virtual function -install /latency_counter_tb {(lat_state_t)/latency_counter_tb/dut/state} lat_state_name
add wave -position 10 /latency_counter_tb/lat_state_name

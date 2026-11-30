#!/bin/sh
# Runs every block test and the full-system tests with Icarus Verilog (brew install icarus-verilog).
# Same testbenches as the ModelSim .do scripts and run_m2_checks.ps1. Exits non-zero on any failure.
set -e
cd "$(dirname "$0")"
mkdir -p out
BUILD=out/build
mkdir -p "$BUILD"

run() {  # name, files...
    name=$1; shift
    iverilog -g2005 -Wno-timescale -o "$BUILD/$name.vvp" "$@"
    vvp -n "$BUILD/$name.vvp" | grep -v -E 'WARNING|\$finish' | tee "$BUILD/$name.log"
    grep -q '^PASS' "$BUILD/$name.log"
    ! grep -q 'FAIL' "$BUILD/$name.log"
}

# Market side (Parth)
python3 ../python/gen_match_vectors.py
python3 ../python/gen_entry_vectors.py
run order_book ../rtl/prio_enc64.v ../rtl/order_book.v ../tb/order_book_tb.v
iverilog -g2005 -Wno-timescale -o "$BUILD/feed_book.vvp" -Pfeed_book_tb.OUT_FILE=\"$BUILD/sim_out.txt\" \
         ../rtl/market_rom.v ../rtl/feed_handler.v ../rtl/prio_enc64.v ../rtl/order_book.v ../tb/feed_book_tb.v
vvp -n "$BUILD/feed_book.vvp" | grep -E 'processed|throughput'
python3 ../python/ref_model.py ../mem/market_data.hex "$BUILD/expected.txt"
python3 ../python/compare.py "$BUILD/expected.txt" "$BUILD/sim_out.txt"
run matching_engine ../rtl/matching_engine.v ../tb/matching_engine_tb.v
run order_arbiter ../rtl/order_arbiter.v ../tb/order_arbiter_tb.v
run order_entry ../rtl/ps2_rx.v ../rtl/kb_decoder.v ../rtl/bin2bcd_comb.v ../rtl/order_entry.v ../tb/order_entry_tb.v

# Trading side (Pierce) and the latency counter (Parth)
python3 ../python/gen_vectors.py
run strategy  ../rtl/strategy.v  ../tb/strategy_tb.v
run risk_gate ../rtl/risk_gate.v ../tb/risk_gate_tb.v
run pnl_tracker ../rtl/pnl_tracker.v ../tb/pnl_tracker_tb.v
run book_cursor ../rtl/prio_enc64.v ../rtl/book_cursor.v ../tb/book_cursor_tb.v
run latency_counter ../rtl/latency_counter.v ../tb/latency_counter_tb.v
iverilog -g2005 -Wno-timescale -o "$BUILD/dashboard.vvp" ../rtl/font_rom.v ../rtl/bin2bcd.v \
         ../rtl/dashboard.v ../tb/mocks/vga_adapter.v ../tb/dashboard_tb.v
vvp -n "$BUILD/dashboard.vvp" | grep -v -E 'WARNING|\$finish'
python3 ../python/check_dashboard.py out
run hft_top   ../rtl/market_rom.v ../rtl/feed_handler.v ../rtl/prio_enc64.v ../rtl/order_book.v \
              ../rtl/seg7.v ../rtl/sync2.v ../rtl/strategy.v ../rtl/risk_gate.v ../rtl/pnl_tracker.v \
              ../rtl/font_rom.v ../rtl/bin2bcd.v ../rtl/dashboard.v \
              ../rtl/order_arbiter.v ../rtl/matching_engine.v ../rtl/ps2_rx.v ../rtl/kb_decoder.v \
              ../rtl/bin2bcd_comb.v ../rtl/order_entry.v ../rtl/book_cursor.v ../rtl/latency_counter.v \
              ../rtl/hft_top.v ../tb/mocks/vga_adapter.v ../tb/hft_top_tb.v
python3 ../python/e2e.py ../mem/market_data.hex out

# Full system (hft_top + typed PS/2 frames) vs python/system_model.py, same runs as run_m2_checks.ps1
SYS_RTL="../rtl/market_rom.v ../rtl/feed_handler.v ../rtl/prio_enc64.v ../rtl/order_book.v ../rtl/seg7.v
         ../rtl/sync2.v ../rtl/strategy.v ../rtl/risk_gate.v ../rtl/pnl_tracker.v
         ../rtl/font_rom.v ../rtl/bin2bcd.v ../rtl/dashboard.v
         ../rtl/order_arbiter.v ../rtl/matching_engine.v ../rtl/ps2_rx.v ../rtl/kb_decoder.v
         ../rtl/bin2bcd_comb.v ../rtl/order_entry.v ../rtl/book_cursor.v ../rtl/latency_counter.v ../rtl/hft_top.v
         ../tb/mocks/vga_adapter.v ../tb/hft_system_tb.v"
system() {  # name, market hex, keyboard script, model options, testbench parameters...
    name=$1; market=$2; script=$3; opts=$4; shift 4
    kbhex=$BUILD/sys_kb_$name.hex
    python3 ../python/system_model.py "$market" "$script" "$BUILD/sys_exp_$name.txt" $opts --kb-hex "$kbhex"
    params=""
    for p in "MARKET_HEX=\"$market\"" "KB_HEX=\"$kbhex\"" "OUT_FILE=\"$BUILD/sys_out_$name.txt\"" "$@"; do
        params="$params -Phft_system_tb.$p"
    done
    iverilog -g2005 -Wno-timescale -o "$BUILD/sys_$name.vvp" $params $SYS_RTL
    vvp -n "$BUILD/sys_$name.vvp" | grep -E 'done at|FAIL|TIMEOUT'
    python3 ../python/sys_compare.py "$BUILD/sys_exp_$name.txt" "$BUILD/sys_out_$name.txt" | tee "$BUILD/sys_$name.log"
    grep -q '^PASS' "$BUILD/sys_$name.log"
}
system hs1  ../mem/market_data.hex kb_script.txt     "--hs 1"
system hs0  ../mem/market_data.hex kb_script.txt     "--hs 0" HS=0
system skew ../mem/market_data.hex kb_script.txt     "--hs 1 --skew-k 2" SKEW=1
system demo ../mem/test_small.hex  kb_demo_small.txt "--hs 1"

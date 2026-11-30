#!/bin/sh
# Runs the trading-side tests with Icarus Verilog (brew install icarus-verilog).
# Same testbenches as the ModelSim .do scripts. Exits non-zero on any failure.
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
}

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

# Tick-to-Trade on a Chip

A small electronic market maker on a DE1-SoC FPGA. A ROM holds 1000 recorded market
messages. The chip replays them through an order book, works out a two-sided quote,
checks it against risk limits, and sends it out, all in 6 to 7 clock cycles (120 to 140 ns
at 50 MHz). A simulated exchange fills our quotes, a P&L tracker follows our position, and
orders can be typed on a PS/2 keyboard. The book, our quotes, position and P&L are drawn
live on a VGA monitor, and the HEX displays show the measured tick-to-trade latency.

```
ROM -> feed handler ---\
                        order arbiter -> order book -> strategy -> risk gate -> our quotes
PS/2 -> order entry ---/                     |            ^           |
                                             +-> matching engine <----+
                                                     | fills          | position
                                                     +-> P&L tracker -+
book, quotes, position, P&L -> dashboard -> VGA     msg_start .. order_valid -> latency counter -> HEX
```

Everything in `rtl/` is Verilog that goes on the board. Everything in `python/` runs on a
laptop only: it generates the market data, computes the correct answers, and checks the
simulations against them.

## Folders

| Folder | What's in it |
|---|---|
| `rtl/` | The hardware. Plain Verilog-2001, one 50 MHz clock, no `/` or `%`. |
| `tb/` | Testbenches. `tb/mocks/` holds a simulation-only VGA stub. |
| `python/` | Data generator and reference models used to check the hardware. |
| `mem/` | ROM contents: `market_data` (1000 messages) and `test_small` (13 messages), as `.hex`, `.mif` and `.csv`. |
| `sim/` | ModelSim `.do` scripts, an Icarus script that runs the whole trading pipeline, and expected outputs. |
| `quartus/` | Quartus project folder (top level `hft_top`). `milestone1.sdc` sets the 50 MHz clock constraint. |
| `docs/` | Milestone reports (`milestone2_report.md` / `.pdf`), design notes, and `docs/figures/` with every report figure and the scripts that made them. |

## Message format

One 32-bit ROM word per message:

```
[31:30] type      00 ADD   01 CANCEL   10 TRADE   11 END
[29]    side      0 bid    1 ask
[28:23] price     0..63
[22:13] order ID  0..1023
[12:0]  qty       0..8191
```

## Hardware (`rtl/`)

**Market side**

| File | What it does |
|---|---|
| `market_rom.v` | 1024 x 32 ROM loaded from a `.hex` file. 1-cycle read. |
| `feed_handler.v` | Reads one message per `go` pulse and hands it to the book. Stops at END. |
| `order_book.v` | Keeps every resting order and the total quantity at each price level, with a 64-bit mask per side marking non-empty levels. Order IDs are `{source, id}` (ROM or keyboard), so the order table has 2048 entries and clears after reset in 2048 cycles. ADD takes 4 cycles, CANCEL and TRADE take 5. Pulses `done` when best bid/ask are up to date. Has a query port (`q_side`, `q_level` -> `q_qty`, 1-cycle latency) for reading any level. |
| `prio_enc64.v` | Finds the best bid (highest set bit) and best ask (lowest set bit) from the masks. |
| `order_arbiter.v` | 3-state FSM that merges the ROM feed and keyboard orders into the book's one input. Keyboard wins ties, nothing is lost, `done` goes back only to the message's source, 0 added cycles. |
| `matching_engine.v` | Simulated exchange. A market trade at or through our quote fills it at our price, never more than the quote's size. Fill one cycle after the trade. |
| `ps2_rx.v`, `kb_decoder.v` | PS/2 receiver (parity check, 1 ms timeout) and scan code to key decoder (F0 releases, E0 extended keys). |
| `order_entry.v` | 4-state FSM that turns typed `B`/`S`/`X`/`T` orders into ROM-format messages and rejects bad or crossing orders with `Err`. |
| `bin2bcd_comb.v` | Combinational binary to decimal (shift-and-add-3), for numbers shown without a divider. |
| `latency_counter.v` | Counts cycles from `msg_start` to `order_valid` for every market message and keeps the last, minimum and maximum for the HEX displays. |

**Trading side**

| File | What it does |
|---|---|
| `strategy.v` | Market-making quote. On each `done` it reads the top of book and our position, takes the mid, and quotes `floor(mid) - half_spread - skew` and `ceil(mid) + half_spread - skew`, clamped to 0..63. `skew = position * skew_k / 8` ticks (a multiplier, rounded toward zero), so when we are long both quotes drop and we sell more easily. Works in half-ticks (`bid + ask`) so there are no fractions. Signed 12-bit maths so a quote below 0 clamps to 0 instead of wrapping. 1 cycle: the quote is registered on `done` itself. |
| `risk_gate.v` | Checks each side of the quote in parallel: size limit, position limits, and that it doesn't cross the market. A side that fails is pulled, the other can still go out. Kill switch latches until reset and pulls both sides. Sticky reject flags for the LEDs. 1 cycle. |
| `pnl_tracker.v` | Position and P&L accumulators. Each fill adds or subtracts shares and `px * qty` cash; P&L = cash + position x mark, where the mark is the floor of the mid. Feeds position back to the strategy (skew) and `position_next` (position including a fill in this cycle) to the risk gate (limits), so the limits use the position after this message's fill. |
| `dashboard.v` | Draws the book on VGA as a ladder: one bar per price, green bars for bids, red for asks, yellow markers for our quotes, and the cursor's bar in white. Below it, a 4-line status panel: market (BOOK), our quotes (BOT), position, P&L and fills, then the typed order and the risk flags. It repaints every pixel continuously instead of erasing, so old bars and digits disappear on their own. A full frame takes 1.54 ms. |
| `book_cursor.v` | Arrow keys move a cursor to the next non-empty level up or down, using the book's masks; the dashboard shows that level's side, price and shares. |
| `font_rom.v` | 5x7 glyphs for the panel text, generated from `python/font.py`. |
| `bin2bcd.v` | Binary to decimal digits by shift-and-add-3, one bit per clock (no divider). |

**Shared and top level**

| File | What it does |
|---|---|
| `sync2.v` | Two-flop synchroniser for switches and keys. |
| `seg7.v` | 7-segment decoder (digits, dash, blank and letters). |
| `milestone1_top.v` | Market-side board top: the book on the HEX displays, with a level inspector. |
| `hft_top.v` | Full board top: the whole pipeline plus VGA, HEX and LEDs. |

## Python (`python/`)

| File | What it does |
|---|---|
| `msgfmt.py` | Packs and unpacks the 32-bit message format. |
| `gen_market.py` | Generates `mem/market_data.*` and `mem/test_small.*`. |
| `ref_model.py` | Order book model. Writes the expected best bid/ask after every message. |
| `compare.py` | Diffs the book simulation against `ref_model.py`. |
| `strategy.py`, `risk.py`, `pnl.py`, `dashboard.py` | Models of the strategy, risk gate, P&L tracker and VGA frame. |
| `check_dashboard.py` | Checks the dashboard testbench's frames (fake book, several position / P&L cases) pixel by pixel. |
| `gen_vectors.py` | Writes the random and edge-case test vectors in `sim/vectors/`. |
| `e2e.py` | Chains book -> strategy -> risk in Python, then checks every order and every VGA pixel from the full simulation. Writes `expected.png` and `sim.png` to compare by eye. |
| `matching.py`, `order_entry.py` | Models of the matching engine and the keyboard path (`gen_match_vectors.py` and `gen_entry_vectors.py` write their test vectors). |
| `system_model.py` | Every model chained like `hft_top`, replaying the ROM plus a keyboard script. `sys_compare.py` checks the system testbench against it, message by message. |
| `font.py`, `gen_font_rom.py` | The panel font; `gen_font_rom.py` rewrites `rtl/font_rom.v` from it. |
| `demo_table.py` | What the VGA panel should show at each step of the board demo. |

## Running the simulations

**Trading pipeline (Icarus Verilog)**, from the repo root:

```
sim/run_all.sh
```

This regenerates the vectors and runs every block testbench, the full-board testbench with
`e2e.py`, and the four full-system runs (`hft_system_tb` against `system_model.py`). It stops
at the first failure. Output goes to `sim/out/`. Current results:

- order book: 27/27 checks; feed + book: 1000/1000 messages match `ref_model.py`
- matching engine: 13 named checks and 500/500 random vectors
- order arbiter: 6/6 checks (371 messages sent, 371 received)
- keyboard order entry: 10/10 checks
- latency counter: 11/11 checks
- strategy: 225 vectors pass (including inventory skew at +-511/-512), 1-cycle latency checked on each
- risk gate: 244 cycles pass, every reject flag exercised
- P&L tracker: 521 cycles pass, position reaching +-510
- dashboard: 3 frames (negative, clamped, zero and -512 values) match pixel for pixel
- book cursor: 24/24 checks
- full board: 1000/1000 orders and 76,800/76,800 frame pixels match the Python chain; HEX latency and kill switch
- full system: 1010/1010 messages match at half-spread 1, half-spread 0 and with skew on, plus the 17-message board demo
- tick-to-trade: 6 to 7 cycles; the first message after reset takes 2051 because of the RAM clear

**ModelSim**, from `sim/`. On Windows, `.\run_m2_checks.ps1` runs every check below in batch mode.

| Command | What it runs |
|---|---|
| `do run_order_book.do` | The book on its own, 27 directed checks. |
| `do run_feed_book.do` | ROM -> feed -> book over all 1000 messages. Writes `sim_out.txt`. |
| `do run_top.do` | `milestone1_top`, printing the HEX displays after each key press. |
| `do run_strategy.do`, `do run_risk_gate.do`, `do run_pnl_tracker.do` | Strategy, risk gate and P&L tracker against their vectors. |
| `do run_dashboard.do` | Dashboard with a fake book. Then run `python ../python/check_dashboard.py out`. |
| `do run_hft_top.do` | Full board. Then run `python ../python/e2e.py ../mem/market_data.hex out`. |
| `do run_matching_engine.do`, `do run_order_arbiter.do`, `do run_order_entry.do` | Matching engine, arbiter and keyboard path. |
| `do run_book_cursor.do`, `do run_latency_counter.do` | Book cursor and latency counter. |
| `do run_system.do` | Full system with typed PS/2 frames. Then run `python ../python/sys_compare.py sys_expected.txt sys_out.txt`. |

To check the book against Python: `python ../python/compare.py expected.txt sim_out.txt`.

To regenerate the market data (only if the generator changes):

```
cd python
python gen_market.py
python ref_model.py ../mem/market_data.hex ../sim/expected.txt
python ref_model.py ../mem/test_small.hex ../sim/expected_small.txt
```

## Putting it on the board

1. Open or create the project in `quartus/`, device 5CSEMA5F31C6, and add `milestone1.sdc`.
2. Set the top-level entity to `hft_top` (full system) or `milestone1_top` (book only).
3. Add every file in `rtl/`, never `tb/`. For `hft_top`, also add the course VGA files
   (`vga_adapter.v`, `vga_controller.v`, `vga_address_translator.v`, `vga_pll.v`) and
   `black_320x240_3.mif`. The project in `quartus/` already lists all of them.
4. Import the course `DE1_SoC.qsf` pin assignments.
5. The ROM loads `../mem/*.hex` relative to the project folder, so keep the layout.
6. Compile, check timing at 50 MHz, program, press KEY[0].

## Controls: `hft_top`

| Input | Does |
|---|---|
| KEY[0] | Reset |
| KEY[1] | One message per press (when SW[1:0] = 00) |
| KEY[2] | Clear the latency statistics (last / min / max) without resetting the market |
| KEY[3] | Data set: 1000-message market or 13-message test (restarts, like KEY[0]) |
| PS/2 keyboard | `B<price> <qty>` Enter (bid), `S<price> <qty>` Enter (ask), `X<id>` Enter (cancel), `T<id> <qty>` Enter (trade against a typed order); Esc clears, Backspace deletes |
| Up / down arrows | Move the VGA cursor to the next bar; its side, price and shares show top right |
| SW[1:0] | 00 step, 01 auto (4 messages/s), 1x full speed |
| SW[2] | Inventory skew on (quotes shift 1 tick per 4 shares held) |
| SW[4:3] | Quote size 1 / 2 / 4 / 8 |
| SW[6:5] | Half-spread 0..3 ticks |
| SW[8:7] | Max position 4 / 8 / 16 / 32 |
| SW[9] | Kill switch (latches until reset) |

HEX shows tick-to-trade in clock cycles (1 cycle = 20 ns): HEX5-4 the last message,
HEX3-2 the minimum, HEX1-0 the maximum, e.g. `07 06 07`; `------` until the first message is
measured. LEDR[9] killed, LEDR[8] feed finished, LEDR[7]/[6] ask/bid live, LEDR[5:0] reject
flags (5 cross, 4 short limit, 3 long limit, 2 size, 1 one-sided book, 0 kill).

The VGA panel shows the market, our quotes, position, P&L, fills, the typed order and the
risk flags. Our quotes only go live with both a bid and an ask in the book, and a typed trade
only fills us if it trades at or through one of our live quotes. With the quote size bigger
than the max position (SW[4:3] = 11 with SW[8:7] = 00) the position limits block both sides.

**Fill interface** (matching engine -> `pnl_tracker`, wired in `hft_top.v`):
`fill_valid` (1-cycle pulse), `fill_side` (0 = our bid hit, we bought; 1 = our ask lifted,
we sold), `fill_px[5:0]`, `fill_qty[7:0]`.

## Controls: `milestone1_top`

| Input | Does |
|---|---|
| KEY[0] | Reset |
| KEY[1] | Process one message |
| SW[9] | Auto-play (4 messages/s) |
| SW[8] | 0 = 13-message test data, 1 = full market (press KEY[0] after switching) |
| SW[7] | 0 = market view, 1 = level view |
| SW[6] | Level view side (0 bid, 1 ask) |
| SW[5:0] | Level view price |

Market view: HEX5-4 best bid, HEX3-2 best ask, HEX1-0 message count. Level view: HEX5-4
the price, HEX3-0 the quantity there.

LEDR[9] bids exist, LEDR[8] asks exist, LEDR[7] feed finished, LEDR[6] book busy,
LEDR[5] last message was a trade, LEDR[4] last side (on = ask), LEDR[3:2] last type,
LEDR[0] auto-play.

With the test data, stepping with KEY[1] should show (bid, ask, count):

| Step | Message | HEX |
|---|---|---|
| 1 | ADD bid 100 @ 10 | `10 -- 01` |
| 2 | ADD bid 50 @ 12 | `12 -- 02` |
| 3 | ADD ask 70 @ 15 | `12 15 03` |
| 4 | ADD ask 30 @ 14 | `12 14 04` |
| 5 | ADD bid 25 @ 12 | `12 14 05` |
| 6 | CANCEL order 2 (12 still has 25) | `12 14 06` |
| 7 | TRADE 10 of order 4 @ 14 | `12 14 07` |
| 8 | TRADE 20 of order 4 (14 now empty) | `12 15 08` |
| 9 | CANCEL order 5 (12 now empty) | `10 15 09` |
| 10 | CANCEL unknown order 99 (ignored) | `10 15 10` |
| 11 | ADD bid 40 @ 13 | `13 15 11` |
| 12 | CANCEL order 6 | `10 15 12` |
| 13 | CANCEL order 1 (no bids left) | `-- 15 13` |
| 14 | END | LEDR[7] on |

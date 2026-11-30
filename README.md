# ECE 241 Final Project: Tick-to-Trade on an FPGA

A market maker in Verilog on a DE1-SoC. A ROM replays 1000 market messages into an order
book. On every book update the chip quotes a bid and an ask, checks them against risk
limits, and sends them out 6 to 7 clock cycles after the message arrives (120 to 140 ns at
50 MHz). A simulated exchange fills our quotes, a P&L tracker keeps our position, and you
can type orders on a PS/2 keyboard. The VGA monitor shows the book and our state. The HEX
displays show the measured latency.

```
ROM -> feed handler ---\
                        order arbiter -> order book -> strategy -> risk gate -> our quotes
PS/2 -> order entry ---/                     |            ^           |
                                             +-> matching engine <----+
                                                     | fills          | position
                                                     +-> P&L tracker -+
book, quotes, position, P&L -> dashboard -> VGA     msg_start .. order_valid -> latency counter -> HEX
```

## Layout

| Folder | Contents |
|---|---|
| `rtl/` | The hardware. Top level is `hft_top.v`; `milestone1_top.v` is the older book-only top. |
| `tb/` | One testbench per block, plus `hft_top_tb` and `hft_system_tb` for the whole design. |
| `python/` | Market data generator and a reference model of every block, used to check the simulations. |
| `mem/` | ROM contents: `market_data` (1000 messages) and `test_small` (13). |
| `sim/` | `run_all.sh` (Icarus), ModelSim `.do` scripts, test vectors and expected outputs. |
| `quartus/` | Quartus project for `hft_top`, the course VGA core and the 50 MHz `.sdc`. |
| `docs/` | Milestone reports and the figures, with the scripts that made them. |

## Message format

One 32-bit word per message:

```
[31:30] type      00 ADD   01 CANCEL   10 TRADE   11 END
[29]    side      0 bid    1 ask
[28:23] price     0..63
[22:13] order ID  0..1023
[12:0]  qty       0..8191
```

## How it works

- **Order book** (`order_book.v`): a quantity per price level and a 64-bit "non-empty" mask
  per side; priority encoders give best bid and best ask. ADD takes 4 cycles, CANCEL and
  TRADE take 5.
- **Strategy** (`strategy.v`): quotes `floor(mid) - half_spread - skew` and
  `ceil(mid) + half_spread - skew`, with skew proportional to our position. Registered on the
  book's `done`, so it adds 1 cycle.
- **Risk gate** (`risk_gate.v`): per side, checks size, position limits and that the quote
  doesn't cross the market. A failed side is pulled. The kill switch pulls both.
- **Matching engine and P&L** (`matching_engine.v`, `pnl_tracker.v`): a trade at or through
  our live quote fills it at our price, up to our size. P&L = cash + position x mid (rounded down).
- **Keyboard** (`ps2_rx.v`, `kb_decoder.v`, `order_entry.v`): typed orders become messages
  in the same format and share the book with the ROM feed through `order_arbiter.v`.
- **Dashboard** (`dashboard.v`): a price ladder plus a 4-line text panel, redrawn every
  1.54 ms.
- **Latency counter** (`latency_counter.v`): cycles from message start to `order_valid`,
  keeping last, min and max.

## Simulation

Needs Icarus Verilog and Python 3. From the repo root:

```bash
sim/run_all.sh
```

Runs every block testbench and the whole-design runs, comparing each against the Python
models. It stops at the first failure and writes to `sim/out/`. Every check currently passes,
including 1000/1000 messages through the book, every pixel of a VGA frame, and 1010/1010
messages through the full system at three switch settings.

ModelSim: run `do run_<block>.do` from `sim/`. On Windows, `sim/run_m2_checks.ps1` runs them
all.

## On the board

1. Open `quartus/milestone1_top.qpf`. The top level is `hft_top`, device 5CSEMA5F31C6.
2. Import the course `DE1_SoC.qsf` pin assignments.
3. Compile, program, press KEY[0].

Keep the folder layout: the ROM loads `../mem/*.hex` relative to `quartus/`.

| Input | Does |
|---|---|
| KEY[0] | Reset |
| KEY[1] | Step one message (when SW[1:0] = 00) |
| KEY[2] | Clear latency stats |
| KEY[3] | Switch between the 1000- and 13-message data sets |
| SW[1:0] | 00 step, 01 auto (4 msg/s), 1x full speed |
| SW[2] | Inventory skew on |
| SW[4:3] | Quote size 1 / 2 / 4 / 8 |
| SW[6:5] | Half-spread 0..3 ticks |
| SW[8:7] | Max position 4 / 8 / 16 / 32 |
| SW[9] | Kill switch (latches; lower SW[9] and press KEY[0] to clear) |
| Keyboard | `B<px> <qty>` buy, `S<px> <qty>` sell, `X<id>` cancel, `T<id> <qty>` trade, then Enter. Esc clears. |
| Up / Down | Move the VGA cursor between price levels |

**HEX:** latency in cycles (20 ns each), shown as last, min, max, e.g. `07 06 07`.

**LEDR:** [9] killed, [8] feed done, [7]/[6] ask/bid live, [5:0] reject flags (cross, short
limit, long limit, size, one-sided book, kill).

A typed trade only fills us if it hits one of our live quotes. Quotes are live only when the
book has both a bid and an ask.

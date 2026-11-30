// latency_counter.v  (Parth, final)
// Measures tick-to-trade on the board: clock cycles from a market message being read
// (the feed handler's msg_start) to our order leaving the risk gate (order_valid).
// Same definition as tb/hft_top_tb.v, so the board shows the number the simulation reports
// (6 or 7 cycles = 120-140 ns at 50 MHz). Keeps the last, the minimum and the maximum.
//
// How it works (3-state FSM)
//   IDLE       : wait for msg_start. Count = 0 on that cycle.
//   WAIT_DONE  : count every cycle until the order book finishes THIS feed message (f_done,
//                which the arbiter gives only to the feed, never for a keyboard message).
//   WAIT_ORDER : keep counting; the next order_valid is the order made from this message
//                (the strategy + risk gate answer 2 cycles after the book's done).
//                Store it as last, and update min / max.
// Waiting for f_done first means a typed (keyboard) order's order_valid can never stop the
// timer early. If the feed message had to wait for a keyboard message (arbiter collision),
// that wait is real latency and is counted.
//
// The first message after reset is not measured: it waits ~2050 cycles for the order book
// to clear its RAM (book_ready is 0 until then), which is a start-up effect, not latency.
// Counts saturate at 127. clear (KEY[2]) forgets last / min / max without a reset.
module latency_counter (
    input            clk,
    input            resetn,
    input            clear,          // 1-cycle pulse: forget the statistics
    input            book_ready,     // order book in_ready: 1 once its RAM clear is over
    input            msg_start,      // feed handler latched a market message
    input            f_done,         // order book finished the feed's message (from the arbiter)
    input            order_valid,    // risk gate sent our order
    output reg [6:0] lat_last,
    output reg [6:0] lat_min,
    output reg [6:0] lat_max,
    output reg       lat_valid       // at least one measurement since reset / clear
);
    localparam S_IDLE = 2'd0, S_WAIT_DONE = 2'd1, S_WAIT_ORDER = 2'd2;

    reg [1:0] state;
    reg [6:0] cnt;                   // cycles since msg_start, minus 1 (see "now" below)
    reg       armed;                 // book has been ready once since reset

    wire [6:0] now  = (cnt == 7'd127) ? 7'd127 : cnt + 1'b1;   // cycles since msg_start, this cycle
    wire       start = msg_start && armed;

    always @(posedge clk) begin
        if (!resetn) begin
            state <= S_IDLE; cnt <= 7'd0; armed <= 1'b0;
            lat_last <= 7'd0; lat_min <= 7'd0; lat_max <= 7'd0; lat_valid <= 1'b0;
        end else begin
            if (book_ready) armed <= 1'b1;
            cnt <= now;                                        // counts every cycle; restarted below

            case (state)
                S_IDLE:
                    if (start) begin cnt <= 7'd0; state <= S_WAIT_DONE; end
                S_WAIT_DONE:
                    if (f_done) state <= S_WAIT_ORDER;
                S_WAIT_ORDER:
                    if (order_valid) begin
                        lat_last  <= now;
                        lat_min   <= (!lat_valid || now < lat_min) ? now : lat_min;
                        lat_max   <= (!lat_valid || now > lat_max) ? now : lat_max;
                        lat_valid <= 1'b1;
                        if (start) begin cnt <= 7'd0; state <= S_WAIT_DONE; end   // next message already
                        else       state <= S_IDLE;
                    end
                default: state <= S_IDLE;
            endcase

            if (clear) begin                                   // KEY[2]: start the statistics again
                lat_valid <= 1'b0;
                lat_last <= 7'd0; lat_min <= 7'd0; lat_max <= 7'd0;
            end
        end
    end
endmodule

`timescale 1ns/1ps
// latency_counter_tb.v  (Parth, final)
// Directed, self-checking test of latency_counter.v. Inputs are driven on the falling edge;
// a "latency" of N means order_valid is seen N rising edges after the one that saw msg_start
// (the same count tb/hft_top_tb.v uses).
module latency_counter_tb;
    reg clk = 0;
    always #10 clk = ~clk;

    reg resetn = 0, clear = 0, book_ready = 0, msg_start = 0, f_done = 0, order_valid = 0;
    wire [6:0] lat_last, lat_min, lat_max;
    wire       lat_valid;

    latency_counter dut (
        .clk(clk), .resetn(resetn), .clear(clear), .book_ready(book_ready),
        .msg_start(msg_start), .f_done(f_done), .order_valid(order_valid),
        .lat_last(lat_last), .lat_min(lat_min), .lat_max(lat_max), .lat_valid(lat_valid)
    );

    integer pass = 0, fail = 0;

    task check(input v, input [6:0] l, input [6:0] mn, input [6:0] mx, input [8*48-1:0] what);
        begin
            if (lat_valid === v && (!v || (lat_last === l && lat_min === mn && lat_max === mx))) begin
                pass = pass + 1;
                $display("PASS  %0s : valid %0d last %0d min %0d max %0d", what, lat_valid, lat_last, lat_min, lat_max);
            end else begin
                fail = fail + 1;
                $display("FAIL  %0s : got valid %0d last %0d min %0d max %0d, expected %0d %0d %0d %0d",
                         what, lat_valid, lat_last, lat_min, lat_max, v, l, mn, mx);
            end
        end
    endtask

    // one 1-cycle pulse on a signal, n cycles from now (driven at the falling edge)
    task pulse_msg;   begin msg_start = 1;   @(negedge clk); msg_start = 0;   end endtask
    task pulse_done;  begin f_done = 1;      @(negedge clk); f_done = 0;      end endtask
    task pulse_order; begin order_valid = 1; @(negedge clk); order_valid = 0; end endtask
    task wait_cycles(input integer n); integer i; begin for (i = 0; i < n; i = i + 1) @(negedge clk); end endtask

    // a feed message: msg_start, book done after d cycles, order_valid after n cycles in total
    task message(input integer d, input integer n);
        begin
            pulse_msg;                     // edge 0 sees msg_start
            wait_cycles(d - 1);
            pulse_done;                    // edge d sees f_done
            wait_cycles(n - d - 1);
            pulse_order;                   // edge n sees order_valid
        end
    endtask

    initial begin
        @(negedge clk); @(negedge clk);
        resetn = 1;
        $display("---- latency_counter checks ----");

        // 1. book still clearing its RAM: the first message is not measured
        message(4, 7);
        check(0, 0, 0, 0, "message during the RAM clear is not measured");

        book_ready = 1; @(negedge clk);

        // 2. normal messages: 8 then 7 cycles (ADD = 4-cycle book, CANCEL/TRADE = 5)
        message(5, 8);
        check(1, 8, 8, 8, "first message: 8 cycles");
        wait_cycles(3);
        message(4, 7);
        check(1, 7, 7, 8, "ADD: 7 cycles, min 7 max 8");

        // 3. a keyboard order_valid in IDLE changes nothing
        wait_cycles(2);
        pulse_order;
        check(1, 7, 7, 8, "keyboard order with no market message: ignored");

        // 4. keyboard order_valid before the feed's done must not stop the timer;
        //    the feed waited for the keyboard message, so its latency is longer (counted)
        wait_cycles(2);
        pulse_msg;                         // edge 0
        wait_cycles(4);
        pulse_order;                       // edge 5: keyboard message's order (no f_done yet)
        wait_cycles(3);
        pulse_done;                        // edge 9: feed message done
        wait_cycles(2);
        pulse_order;                       // edge 12
        check(1, 12, 7, 12, "collision: kbd order ignored, 12 counted");

        // 5. next message starts on the same edge as this one's order_valid
        wait_cycles(2);
        pulse_msg;                         // edge 0
        wait_cycles(3);
        pulse_done;                        // edge 4
        wait_cycles(2);
        msg_start = 1; order_valid = 1;    // edge 7: order for message A + msg_start of message B
        @(negedge clk); msg_start = 0; order_valid = 0;
        check(1, 7, 7, 12, "back-to-back: A measured as 7");
        wait_cycles(4);
        pulse_done;                        // edge 5 of message B
        wait_cycles(2);
        pulse_order;                       // edge 8 of message B
        check(1, 8, 7, 12, "back-to-back: B measured as 8");

        // 6. KEY[2] clear forgets the statistics, then measuring continues
        clear = 1; @(negedge clk); clear = 0;
        check(0, 0, 0, 0, "KEY[2] clear");
        wait_cycles(2);
        message(4, 7);
        check(1, 7, 7, 7, "after clear: 7 cycles");

        // 7. a message whose order never comes in time saturates at 127
        wait_cycles(2);
        message(5, 200);
        check(1, 127, 7, 127, "saturates at 127");

        // 8. reset clears everything and needs the book ready again
        resetn = 0; book_ready = 0; @(negedge clk); resetn = 1;
        message(4, 7);
        check(0, 0, 0, 0, "after reset, RAM clear again: not measured");

        $display("----------------------------------------");
        $display("%0d checks passed, %0d failed  =>  %0s", pass, fail, fail ? "FAIL" : "ALL PASS");
        $finish;
    end
endmodule

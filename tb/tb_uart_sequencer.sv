`timescale 1ns/1ps
// Self-checking testbench for uart_sequencer.
//
// - Instantiates uart_sequencer (which contains the real binary_to_decimal).
// - Replaces uart_tx with a ready model: in stall mode, tx_ready drops after
//   every accepted byte (like uart_tx going busy) and also toggles randomly.
// - Records every byte accepted on tx_valid && tx_ready and compares each
//   whole line against an expected string built with $sformatf("%0d").
// - Immediate assertions check the handshake protocol on every clock.
//
// Run:  make sim TB=tb_uart_sequencer     (from sim/)
module tb_uart_sequencer;

    // ------------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------------
    localparam int FW       = 20;          // FIELD_WIDTH
    localparam int MAX_LINE = 64;          // capture buffer size (bytes)
    localparam int TIMEOUT  = 50_000;      // clocks allowed per line
    localparam int N_RANDOM = 300;         // random lines

    localparam logic [1:0] LT_IV   = 2'd0;
    localparam logic [1:0] LT_FIT  = 2'd1;
    localparam logic [1:0] LT_BODE = 2'd2;
    localparam logic [1:0] LT_DONE = 2'd3;

    localparam int FMAX =  (1 <<< (FW-1)) - 1;   //  524287
    localparam int FMIN = -(1 <<< (FW-1));       // -524288

    // ------------------------------------------------------------------
    // DUT signals
    // ------------------------------------------------------------------
    logic clk = 1'b0;
    logic rst = 1'b1;
    logic start = 1'b0;
    logic [1:0] line_type = '0;
    logic signed [FW-1:0] fields [0:2];
    logic busy, line_done;
    logic tx_ready, tx_valid;
    logic [7:0] byte_out;

    always #10 clk = ~clk;   // 50 MHz

    uart_sequencer #(.FIELD_WIDTH(FW)) dut (
        .clk(clk),
        .rst(rst),
        .start(start),
        .line_type(line_type),
        .fields(fields),
        .busy(busy),
        .line_done(line_done),
        .tx_ready(tx_ready),
        .tx_valid(tx_valid),
        .byte_out(byte_out)
    );

    // ------------------------------------------------------------------
    // Scoreboard counters
    // ------------------------------------------------------------------
    int errors       = 0;   // assertion failures
    int lines_pass   = 0;
    int lines_fail   = 0;
    int starts_taken = 0;   // lines the TB expects to complete
    int done_pulses  = 0;   // line_done pulses seen

    // ------------------------------------------------------------------
    // tx_ready model (stands in for uart_tx)
    //   stall_mode = 0: always ready (fastest possible back-to-back bytes)
    //   stall_mode = 1: drop for 0-6 clocks after each byte, else ready 75%
    // ------------------------------------------------------------------
    int stall_mode = 0;
    int hold = 0;

    always @(posedge clk) begin
        if (rst) begin
            tx_ready <= 1'b0;
            hold     <= 0;
        end else if (stall_mode == 0) begin
            tx_ready <= 1'b1;
        end else if (tx_valid && tx_ready) begin
            tx_ready <= 1'b0;
            hold     <= $urandom_range(0, 6);
        end else if (hold > 0) begin
            hold <= hold - 1;
        end else begin
            tx_ready <= ($urandom_range(0, 3) != 0);
        end
    end

    // ------------------------------------------------------------------
    // Byte capture
    // ------------------------------------------------------------------
    logic [7:0] rx [0:MAX_LINE-1];
    int rx_len = 0;

    always @(posedge clk) begin
        if (!rst && tx_valid && tx_ready) begin
            if (rx_len < MAX_LINE) rx[rx_len] = byte_out;
            rx_len = rx_len + 1;
        end
    end

    always @(posedge clk) if (!rst && line_done) done_pulses++;

    // ------------------------------------------------------------------
    // Protocol assertions (immediate; checked every clock outside reset)
    // Icarus 12 has no concurrent assertions (property/|->) and rejects
    // labels on immediate ones, so "previous clock" values are kept in
    // prev_* registers to express the multi-cycle rules.
    // ------------------------------------------------------------------
    logic       prev_valid = 1'b0, prev_ready = 1'b0, prev_done = 1'b0;
    logic [7:0] prev_byte  = '0;

    always @(posedge clk) begin
        if (!rst) begin
            // No X/Z on control outputs once out of reset
            // (separate $isunknown calls: Icarus 12 mis-evaluates $isunknown({a,b}))
            assert (!$isunknown(tx_valid) && !$isunknown(busy) && !$isunknown(line_done))
                else begin errors++; $error("X/Z on tx_valid/busy/line_done: %b %b %b", tx_valid, busy, line_done); end

            // A byte offered to the UART must be fully defined
            if (tx_valid)
                assert (!$isunknown(byte_out))
                    else begin errors++; $error("tx_valid high with X/Z byte_out"); end

            // Bytes are only offered while a line is in progress
            assert (!tx_valid || busy)
                else begin errors++; $error("tx_valid high while busy is low"); end

            // valid/ready rule: once offered, a byte stays put until taken
            if (prev_valid && !prev_ready)
                assert (tx_valid && byte_out == prev_byte)
                    else begin
                        errors++;
                        $error("byte withdrawn or changed before handshake (was %h, now valid=%b %h)",
                               prev_byte, tx_valid, byte_out);
                    end

            // line_done is a single-clock pulse
            assert (!(line_done && prev_done))
                else begin errors++; $error("line_done high for more than one clock"); end

            // After line_done the sequencer is idle and ready for a new start
            if (prev_done)
                assert (!busy)
                    else begin errors++; $error("busy still high the clock after line_done"); end
        end

        prev_valid <= rst ? 1'b0 : tx_valid;
        prev_ready <= rst ? 1'b0 : tx_ready;
        prev_done  <= rst ? 1'b0 : line_done;
        prev_byte  <= byte_out;
    end

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------
    // Reference model: the exact line the DUT should send
    function automatic string expected_line(input logic [1:0] lt,
                                            input int f0, input int f1, input int f2);
        string s;
        case (lt)
            LT_IV:   s = $sformatf("IV,%0d,%0d,%0d",   f0, f1, f2);
            LT_FIT:  s = $sformatf("FIT,%0d,%0d",      f0, f1);
            LT_BODE: s = $sformatf("BODE,%0d,%0d,%0d", f0, f1, f2);
            default: s = "DONE";
        endcase
        return $sformatf("%s%c%c", s, 8'd13, 8'd10);   // CR LF
    endfunction

    // Printable form: shows CR/LF/NUL/other control bytes as escapes
    function automatic string show_byte(input logic [7:0] b);
        if (b == 8'd13)                 return "\\r";
        if (b == 8'd10)                 return "\\n";
        if (b < 8'd32 || b > 8'd126)    return $sformatf("<%02h>", b);
        return $sformatf("%c", b);
    endfunction

    function automatic string show_str(input string s);
        string r = "";
        for (int i = 0; i < s.len(); i++) r = {r, show_byte(s[i])};
        return r;
    endfunction

    function automatic string show_rx();
        string r = "";
        for (int i = 0; i < rx_len && i < MAX_LINE; i++) r = {r, show_byte(rx[i])};
        return r;
    endfunction

    // Random field value: mixes small, medium and full-range numbers
    function automatic int rand_field();
        int v;
        case ($urandom_range(0, 3))
            0: v = $urandom_range(0, 9);                       // single digit
            1: v = $urandom_range(0, 9999);                    // a few digits
            2: v = -$signed($urandom_range(0, 9999));          // negative
            default: v = $signed($urandom) >>> (32 - FW);      // full 20-bit range
        endcase
        if (v < -FMAX) v = -FMAX;   // keep FMIN for its own directed test
        return v;
    endfunction

    // ------------------------------------------------------------------
    // Main task: request one line and check what comes out
    //   scramble   : change inputs right after start (proves they're latched)
    //   poke_start : pulse start again mid-line (must be ignored)
    // Called at a negedge; returns at the negedge where line_done is seen.
    // ------------------------------------------------------------------
    task automatic send_line(input string name,
                             input logic [1:0] lt,
                             input int f0, input int f1, input int f2,
                             input bit scramble   = 1'b1,
                             input bit poke_start = 1'b0);
        string exp;
        string got;
        int t;
        bit ok;
        bit abort;

        exp = expected_line(lt, f0, f1, f2);

        // Wait until the sequencer reports it is free (no extra gap: this
        // also tests a start issued the very first clock busy is low)
        abort = 1'b0;
        t = 0;
        while (busy && !abort) begin
            @(negedge clk);
            if (++t > TIMEOUT) begin
                lines_fail++;
                $error("[%s] timeout waiting for busy to drop", name);
                abort = 1'b1;
            end
        end
        if (!abort) begin

        rx_len    = 0;
        line_type = lt;
        fields[0] = f0;
        fields[1] = f1;
        fields[2] = f2;
        start     = 1'b1;
        starts_taken++;
        @(negedge clk);
        start = 1'b0;

        if (scramble) begin
            line_type = $urandom;
            fields[0] = $urandom;
            fields[1] = $urandom;
            fields[2] = $urandom;
        end

        // Wait for line_done (optionally poking start partway through)
        t = 0;
        while (!line_done && !abort) begin
            @(negedge clk);
            // one-clock start pulse a few clocks in, only while busy
            start = poke_start && (t == 3) && busy;
            if (++t > TIMEOUT) begin
                start = 1'b0;
                lines_fail++;
                $error("[%s] timeout: no line_done. expected \"%s\", got \"%s\" so far",
                       name, show_str(exp), show_rx());
                abort = 1'b1;
            end
        end

        start = 1'b0;
        end // if (!abort), busy wait

        if (!abort) begin

        // Compare the whole line
        ok =(rx_len == exp.len());
        for (int i = 0; ok && i < rx_len; i++)
            if (rx[i] != exp[i]) ok = 1'b0;

        got = show_rx();
        if (ok) begin
            lines_pass++;
            $display("  PASS  %-22s \"%s\"", name, got);
        end else begin
            lines_fail++;
            $error("[%s] line mismatch\n        expected \"%s\" (%0d bytes)\n        got      \"%s\" (%0d bytes)",
                   name, show_str(exp), exp.len(), got, rx_len);
        end
        end // if (!abort), compare
    endtask

    // Directed set of lines, used with and without stalls
    task automatic directed_set(input string tag);
        send_line({tag, " IV example"},     LT_IV,   2833, 33318, 0);
        send_line({tag, " FIT"},            LT_FIT,  1234, 98765, 0);
        send_line({tag, " BODE neg phase"}, LT_BODE, 20000, 707, -1795);
        send_line({tag, " DONE"},           LT_DONE, 0, 0, 0);
        send_line({tag, " IV zeros"},       LT_IV,   0, 0, 0);
        send_line({tag, " IV negatives"},   LT_IV,   -1, -10, -100);
        send_line({tag, " BODE low f"},     LT_BODE, 10, 1000, -1800);
        send_line({tag, " IV max/-max"},    LT_IV,   FMAX, -FMAX, 7);
    endtask

    // ------------------------------------------------------------------
    // Test sequence
    // ------------------------------------------------------------------
    logic [1:0] rand_lt;

    initial begin
        $dumpfile("tb_uart_sequencer.vcd");
        $dumpvars(0, tb_uart_sequencer);

        fields[0] = '0;
        fields[1] = '0;
        fields[2] = '0;

        // --- Reset ---
        repeat (5) @(negedge clk);
        rst = 1'b0;
        repeat (5) @(negedge clk);
        if (busy !== 1'b0 || tx_valid !== 1'b0 || line_done !== 1'b0) begin
            errors++;
            $error("after reset: busy=%b tx_valid=%b line_done=%b (expected 0 0 0)",
                   busy, tx_valid, line_done);
        end

        $display("\n== 1. Directed lines, tx always ready ==");
        stall_mode = 0;
        directed_set("ready");

        $display("\n== 2. Directed lines, random tx stalls ==");
        stall_mode = 1;
        directed_set("stall");

        $display("\n== 3. Most negative value (FMIN) ==");
        // |FMIN| does not fit in FW-bit signed; checks binary_to_decimal's
        // handling of the one value with no positive counterpart
        send_line("IV FMIN", LT_IV, FMIN, 1, 2);

        $display("\n== 4. start pulsed while busy is ignored ==");
        send_line("poke IV",   LT_IV,   55, 66, 77, 1'b1, 1'b1);
        send_line("poke DONE", LT_DONE, 0, 0, 0,    1'b1, 1'b1);

        $display("\n== 5. Back-to-back lines, start the clock busy drops ==");
        stall_mode = 0;
        for (int i = 0; i < 4; i++) send_line($sformatf("b2b ready %0d", i), LT_IV, i, -i, i*1000);
        stall_mode = 1;
        for (int i = 0; i < 4; i++) send_line($sformatf("b2b stall %0d", i), LT_BODE, i*10, i, -i);

        $display("\n== 6. Reset in the middle of a line ==");
        rx_len    = 0;
        line_type = LT_BODE;
        fields[0] = 12345; fields[1] = 678; fields[2] = -900;
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        repeat (60) @(negedge clk);              // part-way through the line
        rst = 1'b1;
        repeat (3) @(negedge clk);
        rst = 1'b0;
        @(negedge clk);
        if (busy !== 1'b0 || tx_valid !== 1'b0) begin
            errors++;
            $error("after mid-line reset: busy=%b tx_valid=%b (expected 0 0)", busy, tx_valid);
        end else
            $display("  PASS  mid-line reset returns to idle");
        send_line("after reset", LT_FIT, -42, 4200, 0);

        $display("\n== 7. %0d random lines, random stalls ==", N_RANDOM);
        stall_mode = 1;
        for (int i = 0; i < N_RANDOM; i++) begin
            rand_lt = $urandom_range(0, 3);
            send_line($sformatf("rand %0d", i), rand_lt, rand_field(), rand_field(), rand_field());
        end

        // --- Summary ---
        repeat (10) @(negedge clk);
        if (done_pulses != starts_taken) begin
            errors++;
            $error("line_done pulses = %0d, lines requested = %0d (extra or missing lines)",
                   done_pulses, starts_taken);
        end

        $display("\n==================================================");
        $display(" lines passed: %0d   lines failed: %0d   assertion errors: %0d",
                 lines_pass, lines_fail, errors);
        $display("==================================================");
        if (lines_fail == 0 && errors == 0) begin
            $display(" ALL TESTS PASSED");
            $finish;
        end else
            $fatal(1, " TESTS FAILED");
    end

    // Global watchdog
    initial begin
        #200_000_000;
        $fatal(1, "global timeout");
    end

endmodule
